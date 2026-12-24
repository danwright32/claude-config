#!/usr/bin/perl
use strict;
use warnings;
use Time::HiRes qw(time);
use POSIX qw(strftime);

my $CAP = 262144;
my $mode = shift @ARGV // '';
if ($mode eq 'record') { record(@ARGV) }
elsif ($mode eq 'report') { report(@ARGV) }
else { print STDERR "usage: hook-time.pl record <hook> <home> | report <home>\n"; exit 2 }

sub timeout_of {
  my ($name, $settings) = @_;
  open(my $fh, '<', $settings) or return '?';
  local $/; my $text = <$fh>; close $fh;
  my @limits;
  while ($text =~ /\{([^{}]*"command"\s*:\s*"[^"]*\/\Q$name\E"[^{}]*)\}/g) {
    my $obj = $1;
    push @limits, ($obj =~ /"timeout"\s*:\s*(\d+)/) ? $1 : 60;
  }
  return '?' unless @limits;
  my ($min) = sort { $a <=> $b } @limits;
  return $min;
}

sub started_at {
  my ($pid) = @_;
  my $mib = pack('i4', 1, 14, 1, $pid);
  my $buf = "\0" x 1024;
  my $len = pack('Q', length $buf);
  my $r = eval { syscall(202, $mib, 4, $buf, $len, 0, 0) };
  return undef unless defined $r && $r == 0 && unpack('Q', $len) >= 16;
  my ($sec, $usec) = unpack('q l', $buf);
  return undef unless $sec > 0 && $usec >= 0 && $usec < 1000000;
  return $sec + $usec / 1e6;
}

sub record {
  my ($name, $home, $hook) = @_;
  my $t0 = time;
  $hook = getppid() unless defined $hook && $hook =~ /^\d+$/;
  my $born = started_at($hook);
  $t0 = $born if defined $born && $born <= $t0 && $t0 - $born < 3600;
  my $rin = '';
  vec($rin, fileno(STDIN), 1) = 1;
  while (1) {
    my $n = select(my $rout = $rin, undef, undef, 0.05);
    if ($n > 0) {
      my $got = sysread(STDIN, my $buf, 4096);
      last if !$got;
    }
    last unless kill 0, $hook;
  }
  my $ms = int((time - $t0) * 1000);
  my $load = (split ' ', (`/usr/sbin/sysctl -n vm.loadavg 2>/dev/null` // ''))[1] // '?';
  my $limit = timeout_of($name, "$home/settings.json");
  my $dir = "$home/state";
  mkdir $dir unless -d $dir;
  my $file = "$dir/hook-times.tsv";
  rename $file, "$file.1" if (-s $file // 0) > $CAP;
  open(my $out, '>>', $file) or exit 0;
  printf $out "%s\t%s\t%d\t%s\t%s\n", strftime('%Y-%m-%dT%H:%M:%S%z', localtime($t0)), $name, $ms, $limit, $load;
  close $out;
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
