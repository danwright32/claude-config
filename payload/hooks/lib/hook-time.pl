#!/usr/bin/perl
use strict;
use warnings;
use Time::HiRes ();
use Fcntl qw(:flock);

my $CAP = 262144;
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
  my $file = "$dir/hook-times.tsv";
  open(my $lock, '>>', "$file.lock") or return;
  flock($lock, LOCK_EX) or return;
  rename $file, "$file.1" if (-s $file // 0) > $CAP;
  if (open(my $out, '>>', $file)) {
    printf $out "%s\t%s\t%d\t%s\t%s\n", stamp($t0), $name, $ms, $limit, $load;
    close $out;
  }
  close $lock;
}

sub report {
  my ($home) = @_;
  my %ms; my %limit;
  for my $file ("$home/state/hook-times.tsv.1", "$home/state/hook-times.tsv") {
    open(my $fh, '<', $file) or next;
    while (my $line = <$fh>) {
      chomp $line;
      my (undef, $name, $ms, $lim) = split /\t/, $line;
      next unless defined $lim && $ms =~ /^\d+$/;
      push @{ $ms{$name} }, $ms;
      $limit{$name} = $lim;
    }
  }
  print "hook\truns\tmedian_ms\tmax_ms\tlimit_s\tnear_limit\n";
  my @rows;
  for my $name (keys %ms) {
    my @s = sort { $a <=> $b } @{ $ms{$name} };
    my $max = $s[-1];
    my $lim = $limit{$name};
    my $near = ($lim =~ /^\d+$/ && $max > $lim * 1000 / 3) ? 'yes' : '';
    push @rows, [$name, scalar(@s), $s[int($#s / 2)], $max, $lim, $near];
  }
  for my $r (sort { ($b->[5] cmp $a->[5]) || ($b->[3] <=> $a->[3]) } @rows) {
    print join("\t", @$r), "\n";
  }
}
