// The goal a session has set with Claude Code's own /goal, read from its transcript: the one reader
// of it (#1252, moved here from scope-modes' bedtime.ts, where #1242 wrote it), so sleep mode and the
// goal tracker cannot read one transcript two ways (L83).
//
// Claude Code keeps no goal a mod can ask for, but writes it into the session's transcript as a
// goal_status attachment: `sentinel: true, met: false` with the condition when /goal sets it (and
// again after each compaction), `sentinel: true, met: true` when the goal ends, and, each time it
// judges the condition, a record without the sentinel whose `met: true` is the goal cleared as met.
// Measured on every transcript on this Mac on 2026-10-16 (Claude Code 2.1.272 to 2.1.300): 95 set
// and 45 ended sentinels, every /goal with a condition preceded by a set one. 12 of the ended ones
// came with /goal clear and 33 without it (a goal Dan paused in his own words), and after every one
// of the 45 the condition was never judged again until a goal was set anew: the goal had stopped.
// So the newest such record says whether a goal is set now, and its condition what it is. The
// command's own "Goal set:" line is not that record: it stays the last word on a goal that ended
// without /goal clear (31 of 70 transcripts measured), as do the /goal command's own arguments.

/** What the reader finds a transcript's goal records by: every one carries it, written this way. */
export const GOAL_MARK = '"type":"goal_status"'

/**
 * The judgement that cleared the newest goal as met (#1563): its condition, the judge's own reason,
 * and the record's id (its uuid, else its time), which tells one met goal from the next.
 */
export type GoalMet = { condition: string; reason: string; id: string }
export type GoalReading = { state: 'set'; condition: string } | { state: 'none'; met?: GoalMet }

/**
 * The goal set now, from the transcript lines GOAL_MARK found, oldest first. Only a whole record of
 * Claude Code's own counts: the mark inside text a tool printed, or a line cut short, is not one.
 */
export const goalIn = (lines: string): GoalReading => {
  let last: { met: boolean; condition: string } | null = null
  // #1563: the judgement that cleared the newest goal as met, kept past an ended record after it (a
  // /goal clear typed once it was met) and forgotten when a goal is set again. Only a judgement
  // carries no sentinel; measured on 2.1.310 (2026-10-24), it lands after the Stop hooks have run
  // and before the turn ends, and nothing but a new goal is recorded after it.
  let met: GoalMet | undefined
  for (const raw of lines.split('\n')) {
    if (!raw.trim()) continue
    let o: unknown
    try {
      o = JSON.parse(raw)
    } catch {
      continue
    }
    const r = o as { type?: unknown; uuid?: unknown; timestamp?: unknown; attachment?: { type?: unknown; met?: unknown; sentinel?: unknown; condition?: unknown; reason?: unknown } } | null
    const a = r && typeof r === 'object' && r.type === 'attachment' ? r.attachment : undefined
    if (!a || a.type !== 'goal_status') continue
    // A record this reader cannot read says no goal rather than one nobody can see the words of.
    last = typeof a.met === 'boolean' && typeof a.condition === 'string' ? { met: a.met, condition: a.condition.trim() } : { met: true, condition: '' }
    if (!last.met) met = undefined
    else if (a.sentinel !== true && last.condition) {
      const id = typeof r?.uuid === 'string' && r.uuid ? r.uuid : typeof r?.timestamp === 'string' ? r.timestamp : ''
      met = { condition: last.condition, reason: typeof a.reason === 'string' ? a.reason.trim() : '', id }
    }
  }
  if (last && !last.met && last.condition) return { state: 'set', condition: last.condition }
  return met ? { state: 'none', met } : { state: 'none' }
}

// What perl runs to find a transcript's goal records (#4381): it walks back from the file's end a
// chunk at a time and keeps each whole goal record it meets, newest first, until it meets one with
// met false and a condition in words, or has kept 50, or reaches the file's first byte. goalIn's
// answer depends only on the records from the newest such one onward (that record resets the met
// goal, and every later one decides the rest), so this gives the same answer as reading the whole
// file, and the 50 keeps a goal judged a thousand times a small answer. Searching the whole file
// runs past any sensible limit on a transcript of hundreds of MB on a busy Mac, while the record
// that decides is nearly always near the end; only a transcript with no goal is read to its start.
// A line longer than a chunk is skipped whole, never a goal record of Claude Code's. It prints the
// records oldest first, then the line goalReadEnd writes, which a whole answer always ends with.
// The mark and the file are its arguments, never part of its text.
const GOAL_READ = [
  'use JSON::PP ();',
  'my ($mark, $f) = @ARGV;',
  'my ($CHUNK, $LINE, $KEEP) = (1048576, 1048576, 50);',
  'open(my $h, "<:raw", $f) or die "$f: $!\\n";',
  'my $pos = -s $h;',
  'die "$f: its size could not be read\\n" unless defined $pos;',
  'my $json = JSON::PP->new->utf8;',
  'my ($read, $carry, $long, $stop, @kept) = (0, "", 0, "start");',
  'CHUNK: while ($pos > 0) {',
  '  my $n = $pos < $CHUNK ? $pos : $CHUNK;',
  '  $pos -= $n;',
  '  defined(sysseek($h, $pos, 0)) or die "reading $f: $!\\n";',
  '  my ($buf, $got) = ("", 0);',
  '  while ($got < $n) {',
  '    my $r = sysread($h, $buf, $n - $got, $got);',
  '    die "reading $f: $!\\n" unless defined $r;',
  '    die "reading $f: it ended before its size\\n" unless $r;',
  '    $got += $r;',
  '  }',
  '  $read += $n;',
  '  my $data;',
  '  if ($long) {',
  '    my $nl = rindex($buf, "\\n");',
  '    next CHUNK if $nl < 0;',
  '    $data = substr($buf, 0, $nl + 1);',
  '    $long = 0;',
  '  } else {',
  '    $data = $buf . $carry;',
  '  }',
  '  my $from = 0;',
  '  if ($pos > 0) {',
  '    my $nl = index($data, "\\n");',
  '    if ($nl < 0) {',
  '      if (length($data) > $LINE) { ($carry, $long) = ("", 1); } else { $carry = $data; }',
  '      next CHUNK;',
  '    }',
  '    $carry = substr($data, 0, $nl);',
  '    ($carry, $long) = ("", 1) if length($carry) > $LINE;',
  '    $from = $nl + 1;',
  '  } else {',
  '    $carry = "";',
  '  }',
  '  my $end = length($data);',
  '  while ($end > $from) {',
  '    my $at = rindex($data, $mark, $end - 1);',
  '    last if $at < $from;',
  '    my $s = rindex($data, "\\n", $at) + 1;',
  '    my $e = index($data, "\\n", $at);',
  '    $e = length($data) if $e < 0;',
  '    $end = $s;',
  '    next if $e - $s > $LINE;',
  '    my $line = substr($data, $s, $e - $s);',
  '    my $o = eval { $json->decode($line) };',
  '    next unless ref($o) eq "HASH" && ($o->{type} // "") eq "attachment";',
  '    my $a = $o->{attachment};',
  '    next unless ref($a) eq "HASH" && ($a->{type} // "") eq "goal_status";',
  '    push @kept, $line;',
  '    if (JSON::PP::is_bool($a->{met}) && !$a->{met} && defined($a->{condition}) && !ref($a->{condition}) && $line =~ /"condition":"/) { $stop = "goal"; last CHUNK; }',
  '    if (@kept >= $KEEP) { $stop = "cap"; last CHUNK; }',
  '  }',
  '}',
  'print "$_\\n" for reverse @kept;',
  'print qq({"goalRead":{"bytes":$read,"stop":"$stop"}}\\n);',
].join('\n')

/**
 * How long one read may run (#4381). The engine lets a mod's process run up to 600 seconds; 20 leaves
 * room for a read that walks a whole large transcript while the Mac is busy, and still answers a caller
 * that waits on it.
 */
export const GOAL_TIMEOUT_MS = 20_000

type GoalStop = 'goal' | 'cap' | 'start'
/**
 * The line a whole read ends with: how many bytes it read and where it stopped, at a goal record
 * that decides, at the records it keeps, or at the file's first byte. Without it the read is unfinished.
 */
export const goalReadEnd = (bytes: number, stop: GoalStop) => JSON.stringify({ goalRead: { bytes, stop } })
const isReadEnd = (line: string) => {
  try {
    const e = (JSON.parse(line) as { goalRead?: { bytes?: unknown; stop?: unknown } } | null)?.goalRead
    return !!e && typeof e.bytes === 'number' && (e.stop === 'goal' || e.stop === 'cap' || e.stop === 'start')
  } catch {
    return false
  }
}

export type GoalRun = (argv: string[], timeoutMs: number) => Promise<{ exitCode: number; stdout: string; stderr: string }>
/** The goal a session's transcript says is set now, or why it could not be read (never read as none). */
export type GoalAt = GoalReading | { state: 'unreadable'; why: string }

/** The goal set now in the transcript at this path, its records found by the perl `run` starts. */
export const goalAt = async (transcript: string, run: GoalRun): Promise<GoalAt> => {
  if (!transcript) return { state: 'unreadable', why: 'no transcript was given' }
  let r: Awaited<ReturnType<GoalRun>>
  try {
    r = await run(['perl', '-C0', '-e', GOAL_READ, '--', GOAL_MARK, transcript], GOAL_TIMEOUT_MS)
  } catch (err) {
    return { state: 'unreadable', why: err instanceof Error ? err.message : String(err) }
  }
  if (r.exitCode !== 0) return { state: 'unreadable', why: r.stderr.trim() || `perl exited ${r.exitCode}` }
  const lines = r.stdout.trimEnd().split('\n')
  if (!isReadEnd(lines.pop() ?? '')) return { state: 'unreadable', why: 'the read of the transcript stopped before it said it had finished' }
  return goalIn(lines.join('\n'))
}
