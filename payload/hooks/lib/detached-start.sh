#!/usr/bin/env bash
#
# detached-start.sh: start a job the low free space warning must never wait on, one at a time.
#
# Sourced, never run. Shared by derived-data-sweep.sh's automatic sweep and claude-share.sh's measure,
# both started from the prompt hook, which has 10 seconds in all (the timeout its registration sets,
# not measured) and is killed with its process group when they run out.
#
#   detached_start <name> <lock> <mark> <record> <log> <now> <env prefix> <command...>
#     Takes an flock on <lock> BEFORE handing off, so a second start is refused from that instant
#     (returns 75). A mark left by a run that died is first turned into <record> with died=1, while
#     the lock proves nobody owns it. Then it writes <mark> (started=<now>, log=<log>), forks, and the
#     child starts a session of its own (so the hook's timeout cannot reach it) with stdin from
#     /dev/null and stdout and stderr in <log> (so it holds nothing of the hook's capture open, L235,
#     L240), and execs <command> with <prefix>_LOCKED=1, <prefix>_LOG and <prefix>_STARTED set. The
#     child inherits the lock, so it is held exactly as long as the job runs, and released however it
#     ends. Returns 0 started, 75 already running, 2 could not start (saying why, as <name>: ...).
#   detached_lock_free <lock>
#     Succeeds when nobody holds <lock>. A missing lock file is a free lock; one that cannot be opened
#     at all reads as held, so an unreadable state never reads as a run that died (L11).
#   detached_age_words <seconds>
#     How long ago, as the warning words a record's age: "less than a minute ago", "N minute(s) ago",
#     "N hour(s) ago" or "N day(s) ago", and "at a time not recorded" for anything but a number.
#
# perl, because it can take an flock and keep it across exec, which no shell builtin here can.

detached_age_words() { # <seconds>
  local s="${1:-}"
  case "$s" in ''|*[!0-9]*) printf 'at a time not recorded'; return 0 ;; esac
  if [ "$s" -lt 60 ]; then printf 'less than a minute ago'
  elif [ "$s" -lt 3600 ]; then printf '%s minute(s) ago' "$((s / 60))"
  elif [ "$s" -lt 86400 ]; then printf '%s hour(s) ago' "$((s / 3600))"
  else printf '%s day(s) ago' "$((s / 86400))"
  fi
}

detached_lock_free() { # <lock>
  [ -e "$1" ] || return 0
  perl -e 'use Fcntl qw(:flock); open(my $fh, "<", $ARGV[0]) or exit 1; flock($fh, LOCK_EX | LOCK_NB) ? exit 0 : exit 1;' "$1" 2>/dev/null
}

detached_start() { # <name> <lock> <mark> <record> <log> <now> <env prefix> <command...>
  perl -e '
    use Fcntl qw(:flock); use POSIX ();
    my ($name, $lock, $mark, $record, $log, $now, $prefix, @cmd) = @ARGV;
    $^F = 255;
    open(my $fh, ">>", $lock) or do { print "$name: could not open its lock $lock ($!), so nothing was started.\n"; exit 2 };
    flock($fh, LOCK_EX | LOCK_NB) or exit 75;
    if (open(my $old, "<", $mark)) {
      local $/; my $text = <$old>; close($old);
      if (open(my $out, ">", "$record.tmp.$$")) { print $out $text, "died=1\n"; close($out); rename("$record.tmp.$$", $record); }
      unlink($mark);
    }
    # Written BEFORE the fork: a job with nothing to do can finish, and remove its mark, before a
    # parent writing it afterwards would get there, leaving a mark that reads as a job that died.
    open(my $m, ">", "$mark.tmp.$$") or do { print "$name: could not write $mark ($!), so nothing was started.\n"; exit 2 };
    print $m "started=$now\nlog=$log\n"; close($m);
    rename("$mark.tmp.$$", $mark) or do { print "$name: could not write $mark ($!), so nothing was started.\n"; exit 2 };
    my $pid = fork();
    defined $pid or do { unlink($mark); print "$name: could not start a process ($!), so nothing was started.\n"; exit 2 };
    if ($pid == 0) {
      POSIX::setsid();
      open(STDIN, "<", "/dev/null");
      open(STDOUT, ">", $log) or POSIX::_exit(127);
      open(STDERR, ">&", \*STDOUT);
      $ENV{"${prefix}_LOCKED"} = 1;
      $ENV{"${prefix}_LOG"} = $log;
      $ENV{"${prefix}_STARTED"} = $now;
      exec(@cmd) or POSIX::_exit(127);
    }
    exit 0;' "$@"
}
