#!/usr/bin/perl
use strict;
use warnings;
use Time::HiRes ();
use Fcntl qw(:flock);

my $CAP = 262144;
my $SLOW_CAP = 16777216;
my $SLOW_SHARE = 3;
my $JUDGED_AS_SHORT_TO = 60;
my $SHORT_JUDGED_AS = 10;
my $AT_LIMIT_MARGIN_MS = 250;
my $DEFAULT_LIMIT = 600;
my $LINUX_TICKS = 100;
my $PROC = $ENV{HOOK_TIME_PROC} // '/proc';
my $mode = shift @ARGV // '';
if ($mode eq 'record') { record(@ARGV) }
elsif ($mode eq 'report') { report(@ARGV) }
else { print STDERR "usage: hook-time.pl record <hook> <home> <hook pid> | report <home>\n"; exit 2 }

sub sysctl_bytes {
  my ($len, @mib) = @_;
  my $mib = pack('i*', @mib);
  my $buf = "\0" x $len;
  my $size = pack('Q', $len);
  my $r = eval { syscall(202, $mib, scalar(@mib), $buf, $size, 0, 0) };
  return undef unless defined $r && $r == 0;
  return substr($buf, 0, unpack('Q', $size));
}

sub age_of {
  my ($pid) = @_;
  if (-d $PROC) {
    open(my $fh, '<', "$PROC/$pid/stat") or return undef;
    my $line = <$fh> // ''; close $fh;
    $line =~ s/^.*\)\s*//s;
    my $ticks = (split ' ', $line)[19];
    open(my $up, '<', "$PROC/uptime") or return undef;
    my ($since_boot) = split ' ', (<$up> // ''); close $up;
    return undef unless defined $ticks && $ticks =~ /^\d+$/ && defined $since_boot && $since_boot =~ /^\d+(\.\d+)?$/;
    return $since_boot - $ticks / $LINUX_TICKS;
  }
  my $buf = sysctl_bytes(1024, 1, 14, 1, $pid);
  return undef unless defined $buf && length($buf) >= 16;
  my ($sec, $usec) = unpack('q l', $buf);
  return undef unless $sec > 0 && $usec >= 0 && $usec < 1000000;
  return Time::HiRes::time() - ($sec + $usec / 1e6);
}

sub load_now {
  if (open(my $fh, '<', '/proc/loadavg')) { my $l = <$fh> // ''; close $fh; return $1 if $l =~ /^([\d.]+)/ }
  my $buf = sysctl_bytes(24, 2, 2);
  if (defined $buf && length($buf) >= 24) {
    my ($one, undef, undef, $scale) = unpack('L3 x4 q', $buf);
    return sprintf('%.2f', $one / $scale) if $scale;
  }
  return '?';
}

sub limits_from {
  my ($text) = @_;
  my %min;
  while ($text =~ /\{([^{}]*"command"\s*:\s*"[^"]*\/([^"\/]+)"[^{}]*)\}/g) {
    my ($obj, $name) = ($1, $2);
    my $limit = ($obj =~ /"timeout"\s*:\s*(\d+)/) ? $1 : $DEFAULT_LIMIT;
    $min{$name} = $limit if !defined $min{$name} || $limit < $min{$name};
  }
  return \%min;
}

sub limit_of {
  my ($name, $home, $dir) = @_;
  my $settings = "$home/settings.json";
  my @st = stat($settings) or return '?';
  my $sig = "$st[9]:$st[7]";
  my $cache = "$dir/hook-time-limits.tsv";
  if (open(my $fh, '<', $cache)) {
    my $first = <$fh> // '';
    chomp $first;
    if ($first eq $sig) {
      while (my $l = <$fh>) {
        chomp $l;
        my ($n, $v) = split /\t/, $l;
        if (defined $n && $n eq $name) { close $fh; return $v }
      }
      close $fh;
      return '?';
    }
    close $fh;
  }
  open(my $in, '<', $settings) or return '?';
  my $text = do { local $/; <$in> };
  close $in;
  my $min = limits_from($text);
  my $tmp = "$cache.$$";
  if (open(my $out, '>', $tmp)) {
    print $out "$sig\n";
    print $out "$_\t$min->{$_}\n" for sort keys %$min;
    close $out;
    rename $tmp, $cache or unlink $tmp;
  }
  return $min->{$name} // '?';
}

sub stamp {
  my ($t) = @_;
  my @l = localtime($t);
  my @g = gmtime($t);
  my $d = ($l[2] - $g[2]) * 60 + ($l[1] - $g[1]);
  my $day = ($l[5] * 366 + $l[7]) - ($g[5] * 366 + $g[7]);
  $d += ($day > 0 ? 1 : $day < 0 ? -1 : 0) * 1440;
  my $sign = $d < 0 ? '-' : '+';
  $d = abs $d;
  return sprintf('%04d-%02d-%02dT%02d:%02d:%02d%s%02d%02d', $l[5] + 1900, $l[4] + 1, $l[3], $l[2], $l[1], $l[0], $sign, int($d / 60), $d % 60);
}

sub record {
  my ($name, $home, $hook) = @_;
  setpgrp(0, 0);
  my $t0 = Time::HiRes::time();
  return unless defined $hook && $hook =~ /^\d+$/ && $hook > 1;
  my $age = age_of($hook);
  $t0 = Time::HiRes::time() - $age if defined $age && $age >= 0 && $age < 3600;
  while (kill 0, $hook) { Time::HiRes::sleep(0.05) }
  my $ms = int((Time::HiRes::time() - $t0) * 1000);
  my $dir = "$home/state";
  mkdir $dir unless -d $dir;
  my $limit = limit_of($name, $home, $dir);
  my $load = load_now();
  my $row = sprintf("%s\t%s\t%d\t%s\t%s\n", stamp($t0), $name, $ms, $limit, $load);
  append_row("$dir/hook-times.tsv", $CAP, $row);
  append_row("$dir/hook-times-slow.tsv", $SLOW_CAP, $row) if is_slow($ms, $limit);
}

sub is_slow {
  my ($ms, $limit) = @_;
  return '' unless $limit =~ /^\d+$/;
  my $judged = $limit > $SHORT_JUDGED_AS && $limit <= $JUDGED_AS_SHORT_TO ? $SHORT_JUDGED_AS : $limit;
  return $ms > $judged * 1000 / $SLOW_SHARE;
}

sub append_row {
  my ($file, $cap, $row) = @_;
  open(my $lock, '>>', "$file.lock") or return;
  flock($lock, LOCK_EX) or return;
  my $size = (-s $file) || 0;
  if ($size && $size + length($row) > $cap) { rename $file, "$file.1" or return }
  if (open(my $out, '>>', $file)) {
    print $out $row;
    close $out;
  }
  close $lock;
}

sub epoch_of {
  my ($stamp) = @_;
  my ($y, $mon, $d, $h, $min, $s, $sign, $oh, $om) = $stamp =~ /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)([+-])(\d\d)(\d\d)$/ or return undef;
  require Time::Local;
  my $t = eval { Time::Local::timegm($s, $min, $h, $d, $mon - 1, $y) };
  return undef unless defined $t;
  return $t - ($sign eq '-' ? -1 : 1) * ($oh * 3600 + $om * 60);
}

sub read_record {
  my ($file, $called, $take) = @_;
  require Errno;
  my $unread = sub { print "The $called cannot be read: $file: $_[0]. Nothing it holds is counted here.\n"; return 1 };
  my $fh;
  if (!open($fh, '<', $file)) { return $! == Errno::ENOENT() ? 0 : $unread->("$!") }
  return $unread->('it is a folder') if -d $fh;
  my $broken = 0;
  my $stopped;
  while (1) {
    $! = 0;
    my $line = <$fh>;
    if (!defined $line) { $stopped = "$!" if $!; last }
    my ($at, $name, $ms, $limit) = $line =~ /^(\S+)\t([^\t]+)\t(\d+)\t(\d+|\?)\t\S+\n\z/;
    my $t = defined $at ? epoch_of($at) : undef;
    if (defined $t) { $take->($line, $t, $name, $ms, $limit) } else { $broken++ }
  }
  close $fh;
  printf "%d line%s of the %s could not be read, in %s, and %s not counted here.\n", $broken, $broken == 1 ? '' : 's', $called, $file, $broken == 1 ? 'is' : 'are' if $broken;
  print "The $called could be read only in part: $file: $stopped. The rest of it is not counted here.\n" if defined $stopped;
  return $broken || defined $stopped ? 1 : 0;
}

sub report_slow {
  my ($home, $expected, $no_limit) = @_;
  my $called = 'slow record';
  print "\nSlow runs: every run past a third of its hook's limit, a limit of 10 to 60 seconds judged as 10, kept longer than the runs above and counted apart from them.\n";
  my (%day, $from, $to);
  my $faults = 0;
  for my $file ("$home/state/hook-times-slow.tsv.1", "$home/state/hook-times-slow.tsv") {
    $faults += read_record($file, $called, sub {
      my ($line, $t, $name, $ms, $limit) = @_;
      delete $expected->{$line};
      $from = $t if !defined $from || $t < $from;
      $to = $t if !defined $to || $t > $to;
      my $r = $day{ substr(stamp($t), 0, 10) }{$name} //= { runs => 0, at_limit => 0, longest => -1 };
      $r->{runs}++;
      $r->{at_limit}++ if $limit =~ /^\d+$/ && $ms >= $limit * 1000 - $AT_LIMIT_MARGIN_MS;
      ($r->{longest}, $r->{limit}) = ($ms, $limit) if $ms > $r->{longest};
    });
  }
  if (defined $from) {
    printf "The slow record reaches from %s to %s, in this Mac's time.\n", map { join ' ', split /T/, substr(stamp($_), 0, 16) } $from, $to;
    print "day\thook\tslow_runs\tat_limit\tlongest_ms\tlimit_s\n";
    for my $d (sort { $b cmp $a } keys %day) {
      my $of = $day{$d};
      for my $name (sort { $of->{$b}{at_limit} <=> $of->{$a}{at_limit} || $of->{$b}{runs} <=> $of->{$a}{runs} || $a cmp $b } keys %$of) {
        print join("\t", $d, $name, @{ $of->{$name} }{qw(runs at_limit longest limit)}), "\n";
      }
    }
  } elsif (!$faults) {
    print "The slow record holds no run.\n";
  }
  my $missing = keys %$expected;
  printf "%d slow run%s counted in the first table %s not in the slow record. Either that record was begun later, or a row could not be written to it or read back.\n", $missing, $missing == 1 ? '' : 's', $missing == 1 ? 'is' : 'are' if $missing;
  my $unjudged = 0;
  $unjudged += $_ for values %$no_limit;
  printf "%d run%s in the first table had no limit that could be read, of %s. Such a run is counted neither slow nor fast, and is not kept in the slow record.\n", $unjudged, $unjudged == 1 ? '' : 's', join(', ', sort keys %$no_limit) if $unjudged;
  return $faults;
}

sub report {
  my ($home) = @_;
  my (%ms, %limit, %longest_judged, %no_limit, %slow);
  my $faults = 0;
  for my $file ("$home/state/hook-times.tsv.1", "$home/state/hook-times.tsv") {
    $faults += read_record($file, 'record of every run', sub {
      my ($line, undef, $name, $ms, $limit) = @_;
      push @{ $ms{$name} }, $ms;
      if ($limit eq '?') { $no_limit{$name}++; return }
      $limit{$name} = $limit;
      $longest_judged{$name} = $ms if $ms > ($longest_judged{$name} // -1);
      $slow{$line} = 1 if is_slow($ms, $limit);
    });
  }
  print "hook\truns\tmedian_ms\tmax_ms\tlimit_s\tnear_limit\n";
  my @rows;
  for my $name (keys %ms) {
    my @s = sort { $a <=> $b } @{ $ms{$name} };
    my $max = $s[-1];
    my $lim = $limit{$name} // '?';
    my $near = $lim eq '?' ? '?' : is_slow($longest_judged{$name}, $lim) ? 'yes' : '';
    push @rows, [$name, scalar(@s), $s[int($#s / 2)], $max, $lim, $near];
  }
  for my $r (sort { ($b->[5] cmp $a->[5]) || ($b->[3] <=> $a->[3]) } @rows) {
    print join("\t", @$r), "\n";
  }
  $faults += report_slow($home, \%slow, \%no_limit);
  exit 1 if $faults;
}
