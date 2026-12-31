#!/usr/bin/env bash
#
# suites-failed-note.sh: the one home of the note a red CI job carries naming why it is red
# (claude-config#4777), written by run-all-tests.sh and read back by merge-when-ready.sh, so the
# writer and the reader cannot come to disagree about its title or its lines (L370).
#
# The note is a GitHub annotation on the job, made by printing a workflow command, which GitHub
# lists on the job's check run. Its message is a first line saying what it is, then one entry a
# line: a suite that failed, as `test-x.sh`, or `test-x.sh FLAKY` where it passed when run again;
# or anything else that made the run red, under a name of its own (a check that is not a suite,
# `test-x.sh UNMEASURED`, `test-x.sh STOPPED BY THE RUN` for a suite the run's backstop stopped,
# `test-x.sh NOT STARTED` for one it never started, `no suites in <dir>`, or a last `...and N more`
# line when the list was too long to keep whole). A reader takes the first two shapes as suites and
# every other entry as not knowing why the job is red.
#
#   suites_failed_note <failed names> <flaky names> <unmeasured names> <empty dirs> [<stopped names> [<not started names>]]
#       prints the workflow command. Names are space separated; empty dirs one a line, as the runner
#       keeps them. A failed name also among the last two is written as stopped or not started.
#   suites_failed_entries <message>
#       prints each suite the message names, one a line as `test-x.sh` or `test-x.sh FLAKY`, and
#       returns 0; returns 1, printing the first entry that is not a suite, when any entry is not
#       one, and 2 when the message names nothing at all.
#
# Sourced. Only builtins and awk, so it finds nothing of its own (test-lib-self-locate.sh).

# The title on a job whose own suites failed, and the title the tests workflow's fan in carries
# when it is red only because a part of the same run was.
SUITES_FAILED_TITLE="Suites failed"
SUITES_FAILED_ELSEWHERE_TITLE="Suites failed in another job"

suites_failed_note(){
  local s lines=""
  for s in $1; do
    case " ${6:-} " in *" $s "*) lines="$lines$s NOT STARTED"$'\n'; continue ;; esac
    case " ${5:-} " in *" $s "*) lines="$lines$s STOPPED BY THE RUN"$'\n'; continue ;; esac
    case " $2 " in *" $s "*) lines="$lines$s FLAKY"$'\n' ;; *) lines="$lines$s"$'\n' ;; esac
  done
  for s in $3; do lines="$lines$s UNMEASURED"$'\n'; done
  while IFS= read -r s; do
    s="${s#"${s%%[![:space:]]*}"}"
    [ -z "$s" ] || lines="${lines}no suites in $s"$'\n'
  done <<< "$4"
  # GitHub keeps 4,096 characters of a message, so past 3,900 bytes the rest are counted on a last
  # line rather than cut mid name.
  printf '%s' "$lines" | LC_ALL=C awk -v title="$SUITES_FAILED_TITLE" '
    { line[++n] = $0 }
    END {
      msg = "Why this job is red, one a line: a suite that failed (FLAKY where it passed when run again), or anything else that failed."
      for (i = 1; i <= n; i++) {
        if (length(msg) + length(line[i]) + 1 > 3900) { msg = msg "\n...and " (n - i + 1) " more, named in the log"; break }
        msg = msg "\n" line[i]
      }
      gsub(/%/, "%25", msg); gsub(/\r/, "%0D", msg); gsub(/\n/, "%0A", msg)
      printf "::error title=%s::%s\n", title, msg
    }'
}

suites_failed_entries(){
  awk '
    NR == 1 { next }
    $0 == "" { next }
    /^test-[A-Za-z0-9._-]+\.sh( FLAKY)?$/ { out[++n] = $0; next }
    { print; bad = 1; exit }
    END {
      if (bad) exit 1
      if (!n) exit 2
      for (i = 1; i <= n; i++) print out[i]
    }' <<< "$1"
}
