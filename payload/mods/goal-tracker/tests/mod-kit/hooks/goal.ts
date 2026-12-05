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
//
// $.modkit.goal answers through goalCached, which keeps what it read of each transcript
// (transcript.ts) and on the next ask takes in only what was added since: a lookup, where a search
// of a transcript of hundreds of MB on a busy Mac ran past any limit (#4381). A noun's call is cut
// off at 10 seconds by Claude Code, so a read that has to search far stops itself inside a time
// budget, keeps how far it got, and is unreadable until a later read finishes it, never no goal.

import { keepReading, keptReading, markedLines, TAIL_MAX, transcriptCacheDir, type TranscriptIo } from './transcript.ts'

/** What the reader finds a transcript's goal records by: every one carries it, written this way. */
export const GOAL_MARK = '"type":"goal_status"'

/**
 * The judgement that cleared the newest goal as met (#1563): its condition, the judge's own reason,
 * and the record's id (its uuid, else its time), which tells one met goal from the next.
 */
export type GoalMet = { condition: string; reason: string; id: string }
export type GoalReading = { state: 'set'; condition: string } | { state: 'none'; met?: GoalMet }

/** One goal record of Claude Code's own. One whose met or condition cannot be read is an ended goal with no words. */
type GoalRec = { met: boolean; sentinel: boolean; condition: string; reason: string; id: string }
/** What the records up to some point say: the newest one, and the judgement that cleared the newest goal as met. */
type GoalFold = { last: { met: boolean; condition: string } | null; met?: GoalMet }
const NO_RECORDS: GoalFold = { last: null }

// Only a whole record of Claude Code's own counts: the mark inside text a tool printed, or a line
// cut short, is not one.
const goalRecord = (raw: string): GoalRec | null => {
  if (!raw.trim()) return null
  let o: unknown
  try {
    o = JSON.parse(raw)
  } catch {
    return null
  }
  const r = o as { type?: unknown; uuid?: unknown; timestamp?: unknown; attachment?: { type?: unknown; met?: unknown; sentinel?: unknown; condition?: unknown; reason?: unknown } } | null
  const a = r && typeof r === 'object' && r.type === 'attachment' ? r.attachment : undefined
  if (!a || a.type !== 'goal_status') return null
  // A record this reader cannot read says no goal rather than one nobody can see the words of.
  const readable = typeof a.met === 'boolean' && typeof a.condition === 'string'
  return {
    met: readable ? a.met === true : true,
    condition: readable ? String(a.condition).trim() : '',
    sentinel: a.sentinel === true,
    reason: typeof a.reason === 'string' ? a.reason.trim() : '',
    id: typeof r?.uuid === 'string' && r.uuid ? r.uuid : typeof r?.timestamp === 'string' ? r.timestamp : '',
  }
}
const recordsIn = (lines: readonly string[]): GoalRec[] => lines.map(goalRecord).filter((r): r is GoalRec => r !== null)

// Each record in turn, oldest first. A record with met false sets everything anew, so what came
// before it never matters. #1563: the judgement that cleared the newest goal as met is kept past an
// ended record after it (a /goal clear typed once it was met) and forgotten when a goal is set again.
// Only a judgement carries no sentinel; measured on 2.1.310 (2026-10-24), it lands after the Stop
// hooks have run and before the turn ends, and nothing but a new goal is recorded after it.
const fold = (s: GoalFold, recs: readonly GoalRec[]): GoalFold => {
  let { last, met } = s
  for (const r of recs) {
    last = { met: r.met, condition: r.condition }
    if (!r.met) met = undefined
    else if (!r.sentinel && r.condition) met = { condition: r.condition, reason: r.reason, id: r.id }
  }
  return met ? { last, met } : { last }
}
const readingOf = (s: GoalFold): GoalReading => {
  if (s.last && !s.last.met && s.last.condition) return { state: 'set', condition: s.last.condition }
  return s.met ? { state: 'none', met: s.met } : { state: 'none' }
}

/** The goal set now, from the transcript lines GOAL_MARK found, oldest first. */
export const goalIn = (lines: string): GoalReading => readingOf(fold(NO_RECORDS, recordsIn(lines.split('\n'))))

// What perl runs to find a transcript's goal records between two points of the file, from and to (to
// -1 for the end of the file's last whole line). It walks back from to a chunk at a time and keeps
// each whole goal record it meets, newest first, until it meets one with met false and a condition in
// words, or has kept as many as it was told, or reaches from, or has run past its time budget. The
// records from the newest met false one on decide the goal (that record resets the met goal, and every
// later one decides the rest), so stopping there gives the same answer as reading on, and the count
// keeps a goal judged a thousand times a small answer. A line longer than a chunk is skipped whole,
// never a goal record of Claude Code's, and a last line not yet ended is not read. It prints the
// records oldest first, then the line goalReadEnd writes, which a whole answer always ends with: how
// many bytes it read, where it stopped, and the part of the file it read whole, lo to hi, each the
// start of a line. Every value is an argument, never part of its text.
const GOAL_READ = [
  'use JSON::PP ();',
  'use Time::HiRes ();',
  'my ($mark, $f, $from, $to, $KEEP, $budget) = @ARGV;',
  'for ($from, $to, $KEEP, $budget) { die "the read was given a bound that is not a whole number\\n" unless defined($_) && /^-?[0-9]+$/; }',
  'my ($CHUNK, $LINE) = (1048576, 1048576);',
  'my $t0 = Time::HiRes::time();',
  'open(my $h, "<:raw", $f) or die "$f: $!\\n";',
  'my $size = -s $h;',
  'die "$f: its size could not be read\\n" unless defined $size;',
  'die "$f: it is shorter than the part to read\\n" if $from < 0 || $from > $size || $to > $size || ($to >= 0 && $to < $from);',
  'sub piece { my ($at, $n) = @_; defined(sysseek($h, $at, 0)) or die "reading $f: $!\\n"; my ($buf, $got) = ("", 0); while ($got < $n) { my $r = sysread($h, $buf, $n - $got, $got); die "reading $f: $!\\n" unless defined $r; die "reading $f: it ended before its size\\n" unless $r; $got += $r; } return $buf; }',
  'my $hi = $to;',
  'if ($hi < 0) {',
  '  $hi = $from;',
  '  my $p = $size;',
  '  while ($p > $from) {',
  '    my $n = $p - $from < $CHUNK ? $p - $from : $CHUNK;',
  '    $p -= $n;',
  '    my $i = rindex(piece($p, $n), "\\n");',
  '    if ($i >= 0) { $hi = $p + $i + 1; last; }',
  '  }',
  '}',
  'my $json = JSON::PP->new->utf8;',
  'my ($read, $carry, $long, $stop, $pos, $lo, @kept) = (0, "", 0, "start", $hi, $hi);',
  'CHUNK: while ($pos > $from) {',
  '  if ($budget >= 0 && $lo < $hi && (Time::HiRes::time() - $t0) * 1000 >= $budget) { $stop = "time"; last CHUNK; }',
  '  my $n = $pos - $from < $CHUNK ? $pos - $from : $CHUNK;',
  '  $pos -= $n;',
  '  my $buf = piece($pos, $n);',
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
  '  my $begin = 0;',
  '  if ($pos > $from) {',
  '    my $nl = index($data, "\\n");',
  '    if ($nl < 0) {',
  '      if (length($data) > $LINE) { ($carry, $long) = ("", 1); } else { $carry = $data; }',
  '      next CHUNK;',
  '    }',
  '    $carry = substr($data, 0, $nl);',
  '    ($carry, $long) = ("", 1) if length($carry) > $LINE;',
  '    $begin = $nl + 1;',
  '  } else {',
  '    $carry = "";',
  '  }',
  '  my $end = length($data);',
  '  while ($end > $begin) {',
  '    my $at = rindex($data, $mark, $end - 1);',
  '    last if $at < $begin;',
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
  '  $lo = $pos + $begin;',
  '}',
  '$lo = $from if $stop eq "start";',
  'print "$_\\n" for reverse @kept;',
  'print qq({"goalRead":{"bytes":$read,"stop":"$stop","lo":$lo,"hi":$hi}}\\n);',
].join('\n')

/** The most records one read keeps: past them, a goal judged that many times is read from those alone. */
export const GOAL_KEEP = 50
/**
 * How long a read searches before it stops itself and keeps how far it got (#4381). 5 seconds walks a
 * whole transcript of hundreds of MB on a quiet Mac, and leaves room under the limit below for perl
 * to start on a busy one.
 */
export const GOAL_BUDGET_MS = 5_000
/**
 * The limit a read's process is cut at. Under the 10 seconds Claude Code gives a noun's call, which
 * keeps running while the noun waits on a process, so $.modkit.goal always answers in time.
 */
export const GOAL_TIMEOUT_MS = 8_000

type GoalStop = 'goal' | 'cap' | 'start' | 'time'
/**
 * The line a whole read ends with: how many bytes it read, where it stopped (at a goal record that
 * decides, at the records it keeps, at the point it was to read from, or at its time budget), and the
 * part of the file it read whole, lo to hi. Without it the read is unfinished.
 */
export const goalReadEnd = (bytes: number, stop: GoalStop, lo = 0, hi = bytes) => JSON.stringify({ goalRead: { bytes, stop, lo, hi } })
type ReadEnd = { bytes: number; stop: GoalStop; lo: number; hi: number }
const isWhole = (n: unknown): n is number => typeof n === 'number' && Number.isInteger(n) && n >= 0
const readEnd = (line: string): ReadEnd | undefined => {
  try {
    const e = (JSON.parse(line) as { goalRead?: { bytes?: unknown; stop?: unknown; lo?: unknown; hi?: unknown } } | null)?.goalRead
    if (!e || !isWhole(e.bytes) || !isWhole(e.lo) || !isWhole(e.hi) || e.lo > e.hi) return undefined
    const stop = e.stop
    if (stop !== 'goal' && stop !== 'cap' && stop !== 'start' && stop !== 'time') return undefined
    return { bytes: e.bytes, stop, lo: e.lo, hi: e.hi }
  } catch {
    return undefined
  }
}

/** Starts a read's process; the caller sets the limit it is cut at. */
export type GoalRun = (argv: string[]) => Promise<{ exitCode: number; stdout: string; stderr: string }>
/** The goal a session's transcript says is set now, or why it could not be read (never read as none). */
export type GoalAt = GoalReading | { state: 'unreadable'; why: string }

const perlRead = async (transcript: string, run: GoalRun, from: number, to: number, keep: number, budgetMs: number): Promise<{ recs: GoalRec[]; end: ReadEnd } | { why: string }> => {
  let r: Awaited<ReturnType<GoalRun>>
  try {
    r = await run(['perl', '-C0', '-e', GOAL_READ, '--', GOAL_MARK, transcript, String(from), String(to), String(keep), String(budgetMs)])
  } catch (err) {
    return { why: err instanceof Error ? err.message : String(err) }
  }
  if (r.exitCode !== 0) return { why: r.stderr.trim() || `perl exited ${r.exitCode}` }
  const lines = r.stdout.trimEnd().split('\n')
  const end = readEnd(lines.pop() ?? '')
  if (!end) return { why: 'the read of the transcript stopped before it said it had finished' }
  return { recs: recordsIn(lines), end }
}

const mb = (bytes: number) => `${(bytes / 1048576).toFixed(bytes < 10 * 1048576 ? 1 : 0)} MB`
const outOfTime = (known: number, size: number, budgetMs: number, isKept: boolean): GoalAt => ({
  state: 'unreadable',
  why: `only ${mb(known)} of the transcript's ${mb(size)} could be read inside the ${budgetMs / 1000} second time budget; ${isKept ? 'the next read goes on from there' : 'the next read starts again'}`,
})

/** The goal set now in the transcript at this path, read whole by the perl `run` starts, nothing kept. */
export const goalAt = async (transcript: string, run: GoalRun, budgetMs = GOAL_BUDGET_MS): Promise<GoalAt> => {
  if (!transcript) return { state: 'unreadable', why: 'no transcript was given' }
  const r = await perlRead(transcript, run, 0, -1, GOAL_KEEP, budgetMs)
  if ('why' in r) return { state: 'unreadable', why: r.why }
  if (r.end.stop === 'time') return outOfTime(r.end.hi - r.end.lo, r.end.hi, budgetMs, false)
  return readingOf(fold(NO_RECORDS, r.recs))
}

/**
 * What is kept of a transcript's goal records up to the kept point: all of them folded, or, where a
 * read ran out of time, the records from lo on, with those before base folded and base to lo still
 * to be read.
 */
type GoalKept = { done: GoalFold } | { base: number; baseFold: GoalFold; lo: number; recs: GoalRec[] }

const isText = (v: unknown): v is string => typeof v === 'string'
const isMet = (v: unknown): v is GoalMet => {
  const m = v as Partial<GoalMet> | null
  return !!m && typeof m === 'object' && isText(m.condition) && isText(m.reason) && isText(m.id)
}
const isFold = (v: unknown): v is GoalFold => {
  const f = v as { last?: unknown; met?: unknown } | null
  if (!f || typeof f !== 'object') return false
  const last = f.last as { met?: unknown; condition?: unknown } | null | undefined
  const lastOk = last === null || (!!last && typeof last === 'object' && typeof last.met === 'boolean' && isText(last.condition))
  return lastOk && (f.met === undefined || isMet(f.met))
}
const isRec = (v: unknown): v is GoalRec => {
  const r = v as Partial<GoalRec> | null
  return !!r && typeof r === 'object' && typeof r.met === 'boolean' && typeof r.sentinel === 'boolean' && isText(r.condition) && isText(r.reason) && isText(r.id)
}
const isGoalKept = (v: unknown): v is GoalKept => {
  const k = v as { done?: unknown; base?: unknown; baseFold?: unknown; lo?: unknown; recs?: unknown } | null
  if (!k || typeof k !== 'object') return false
  if ('done' in k) return isFold(k.done)
  return isWhole(k.base) && isWhole(k.lo) && k.base < k.lo && isFold(k.baseFold) && Array.isArray(k.recs) && k.recs.every(isRec)
}

// A part read that ran out of time, unless what it holds already decides the goal.
const partial = (base: number, baseFold: GoalFold, lo: number, recs: GoalRec[]): GoalKept => {
  if (recs.some(r => !r.met)) return { done: fold(NO_RECORDS, recs) }
  if (lo <= base) return { done: fold(baseFold, recs) }
  return { base, baseFold, lo, recs }
}

/** The caller's file calls, its own process starter (cut at GOAL_TIMEOUT_MS), and the home folder the readings are kept under. */
export type GoalIo = TranscriptIo & { run: GoalRun; home: string | undefined; budgetMs?: number }

type Step = { hi: number; kept: GoalKept } | { why: string }

// One read, starting at most one process: what was kept, brought up to the end of the file's last
// whole line. What was added since is read here when the engine can read it in one call, else by perl
// from the kept point. A read kept part way (out of time) goes on from where it stopped; if the file
// has also grown past one call since, it starts again from the end instead.
const goalStep = async (transcript: string, io: GoalIo, size: number, held: { hi: number; data: GoalKept } | undefined, budget: number): Promise<Step> => {
  const whole = async (): Promise<Step> => {
    const r = await perlRead(transcript, io.run, 0, -1, GOAL_KEEP, budget)
    if ('why' in r) return r
    return { hi: r.end.hi, kept: r.end.stop === 'time' ? partial(0, NO_RECORDS, r.end.lo, r.recs) : { done: fold(NO_RECORDS, r.recs) } }
  }
  const added = async (from: number) => {
    if (size - from > TAIL_MAX) return undefined
    try {
      const { lines, hi } = await markedLines(io, transcript, from, size, GOAL_MARK)
      return { recs: recordsIn(lines), hi }
    } catch {
      return undefined
    }
  }
  if (!held) return whole()
  const { hi, data } = held
  if ('done' in data) {
    const t = await added(hi)
    if (t) return { hi: t.hi, kept: { done: fold(data.done, t.recs) } }
    const r = await perlRead(transcript, io.run, hi, -1, GOAL_KEEP, budget)
    if ('why' in r) return r
    if (r.end.stop === 'time') return { hi: r.end.hi, kept: partial(hi, data.done, r.end.lo, r.recs) }
    return { hi: r.end.hi, kept: { done: fold(r.end.stop === 'start' ? data.done : NO_RECORDS, r.recs) } }
  }
  const t = await added(hi)
  if (!t) return whole()
  const recs = [...data.recs, ...t.recs]
  if (recs.some(r => !r.met) || recs.length >= GOAL_KEEP) return { hi: t.hi, kept: { done: fold(NO_RECORDS, recs) } }
  const r = await perlRead(transcript, io.run, data.base, data.lo, GOAL_KEEP - recs.length, budget)
  if ('why' in r) return r
  const all = [...r.recs, ...recs]
  if (r.end.stop === 'time') return { hi: t.hi, kept: partial(data.base, data.baseFold, r.end.lo, all) }
  return { hi: t.hi, kept: { done: fold(r.end.stop === 'start' ? data.baseFold : NO_RECORDS, all) } }
}

/**
 * The goal set now in the transcript at this path, from what was kept of it plus what was added since
 * (#4381). A transcript whose size cannot be read is read whole by perl, nothing kept; a kept reading
 * that cannot be shown to match the file is read again from the file.
 */
export const goalCached = async (transcript: string, io: GoalIo): Promise<GoalAt> => {
  if (!transcript) return { state: 'unreadable', why: 'no transcript was given' }
  const budget = io.budgetMs ?? GOAL_BUDGET_MS
  let size: number
  try {
    size = await io.size(transcript)
  } catch {
    return goalAt(transcript, io.run, budget)
  }
  const dir = io.home ? transcriptCacheDir(io.home) : undefined
  const held = dir ? await keptReading(io, dir, 'goal', transcript, size, isGoalKept) : undefined
  const step = await goalStep(transcript, io, size, held, budget)
  if ('why' in step) return { state: 'unreadable', why: step.why }
  const isSame = !!held && held.hi === step.hi && JSON.stringify(held.data) === JSON.stringify(step.kept)
  const isKept = dir !== undefined && (isSame || (await keepReading(io, dir, 'goal', transcript, step.hi, step.kept, !held)))
  const k = step.kept
  return 'done' in k ? readingOf(k.done) : outOfTime(k.base + step.hi - k.lo, size, budget, isKept)
}
