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

import { keepReading, keptReading, transcriptCacheDir, type TranscriptIo } from './transcript.ts'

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

// What perl runs to find a transcript's goal records. It is given parts of the file, each from one
// point to another (to -1 for the end of the file's last whole line), and walks back through each in
// turn, a chunk at a time, keeping each whole goal record it meets, newest first. It stops at a record
// with met false and a condition in words, or once it has kept as many as it was told in all, or past
// its time budget, and otherwise goes on to the next part. The records from the newest met false one
// on decide the goal (that record resets the met goal, and every later one decides the rest), so
// stopping there gives the same answer as reading on, and the count keeps a goal judged a thousand
// times a small answer. A line longer than a chunk is skipped whole, never a goal record of Claude
// Code's, and a last line not yet ended is not read.
//
// Given a kept point with the file's first bytes and the bytes before it, it first checks them, and
// where they no longer match (the file written anew, or cut short) says so and reads the whole file
// instead of the parts. For each part it prints the records oldest first, then a line saying how many
// bytes it read, where it stopped and the part it read whole, lo to hi, each the start of a line; then
// the first bytes and the bytes before the end of the first part, which a reading kept to there is
// checked by; then the line goalReadEnd ends with, which a whole answer always ends with. Every value
// is an argument, never part of its text.
const GOAL_READ = [
  'use MIME::Base64 ();',
  'use Time::HiRes ();',
  'my ($mark, $f, $keep, $budget, $khi, $khead, $knear, @parts) = @ARGV;',
  'for ($keep, $budget, $khi, @parts) { die "the read was given a bound that is not a whole number\\n" unless defined($_) && /^-?[0-9]+$/; }',
  'die "the read was given no parts to read\\n" unless @parts && @parts % 2 == 0;',
  'my ($CHUNK, $LINE, $HEAD, $NEAR) = (1048576, 1048576, 512, 1024);',
  'my $t0 = Time::HiRes::time();',
  'open(my $h, "<:raw", $f) or die "$f: $!\\n";',
  'my $size = -s $h;',
  'die "$f: its size could not be read\\n" unless defined $size;',
  'sub piece { my ($at, $n) = @_; return "" unless $n > 0; defined(sysseek($h, $at, 0)) or die "reading $f: $!\\n"; my ($buf, $got) = ("", 0); while ($got < $n) { my $r = sysread($h, $buf, $n - $got, $got); die "reading $f: $!\\n" unless defined $r; die "reading $f: it ended before its size\\n" unless $r; $got += $r; } return $buf; }',
  'sub head_at { my $at = shift; return piece(0, $at < $HEAD ? $at : $HEAD); }',
  'sub near_at { my $at = shift; my $from = $at > $NEAR ? $at - $NEAR : 0; return piece($from, $at - $from); }',
  'if ($khi >= 0 && ($khi > $size || head_at($khi) ne MIME::Base64::decode_base64($khead) || near_at($khi) ne MIME::Base64::decode_base64($knear))) {',
  '  print qq({"goalStale":true}\\n);',
  '  @parts = (0, -1);',
  '}',
  '# JSON::PP takes longer to load than a short read takes, so it is loaded at the first line holding the mark.',
  'my $json;',
  'my ($read, $first, $done) = (0, undef, 0);',
  'while (@parts && !$done) {',
  '  my ($from, $to) = splice(@parts, 0, 2);',
  '  die "$f: it is shorter than the part to read\\n" if $from < 0 || $from > $size || $to > $size || ($to >= 0 && $to < $from);',
  '  my $hi = $to;',
  '  if ($hi < 0) {',
  '    $hi = $from;',
  '    my $p = $size;',
  '    while ($p > $from) {',
  '      my $n = $p - $from < $CHUNK ? $p - $from : $CHUNK;',
  '      $p -= $n;',
  '      my $i = rindex(piece($p, $n), "\\n");',
  '      if ($i >= 0) { $hi = $p + $i + 1; last; }',
  '    }',
  '  }',
  '  $first //= $hi;',
  '  my ($bytes, $carry, $long, $stop, $pos, $lo, @kept) = (0, "", 0, "start", $hi, $hi);',
  '  CHUNK: while ($pos > $from) {',
  '    if ($budget >= 0 && $lo < $hi && (Time::HiRes::time() - $t0) * 1000 >= $budget) { $stop = "time"; last CHUNK; }',
  '    my $n = $pos - $from < $CHUNK ? $pos - $from : $CHUNK;',
  '    $pos -= $n;',
  '    my $buf = piece($pos, $n);',
  '    $bytes += $n;',
  '    my $data;',
  '    if ($long) {',
  '      my $nl = rindex($buf, "\\n");',
  '      next CHUNK if $nl < 0;',
  '      $data = substr($buf, 0, $nl + 1);',
  '      $long = 0;',
  '    } else {',
  '      $data = $buf . $carry;',
  '    }',
  '    my $begin = 0;',
  '    if ($pos > $from) {',
  '      my $nl = index($data, "\\n");',
  '      if ($nl < 0) {',
  '        if (length($data) > $LINE) { ($carry, $long) = ("", 1); } else { $carry = $data; }',
  '        next CHUNK;',
  '      }',
  '      $carry = substr($data, 0, $nl);',
  '      ($carry, $long) = ("", 1) if length($carry) > $LINE;',
  '      $begin = $nl + 1;',
  '    } else {',
  '      $carry = "";',
  '    }',
  '    my $end = length($data);',
  '    while ($end > $begin) {',
  '      my $at = rindex($data, $mark, $end - 1);',
  '      last if $at < $begin;',
  '      my $s = rindex($data, "\\n", $at) + 1;',
  '      my $e = index($data, "\\n", $at);',
  '      $e = length($data) if $e < 0;',
  '      $end = $s;',
  '      next if $e - $s > $LINE;',
  '      my $line = substr($data, $s, $e - $s);',
  '      $json //= do { require JSON::PP; JSON::PP->new->utf8 };',
  '      my $o = eval { $json->decode($line) };',
  '      next unless ref($o) eq "HASH" && ($o->{type} // "") eq "attachment";',
  '      my $a = $o->{attachment};',
  '      next unless ref($a) eq "HASH" && ($a->{type} // "") eq "goal_status";',
  '      push @kept, $line;',
  '      if (JSON::PP::is_bool($a->{met}) && !$a->{met} && defined($a->{condition}) && !ref($a->{condition}) && $line =~ /"condition":"/) { $stop = "goal"; last CHUNK; }',
  '      if (@kept >= $keep) { $stop = "cap"; last CHUNK; }',
  '    }',
  '    $lo = $pos + $begin;',
  '  }',
  '  $lo = $from if $stop eq "start";',
  '  $read += $bytes;',
  '  $keep -= @kept;',
  '  $done = 1 unless $stop eq "start";',
  '  print "$_\\n" for reverse @kept;',
  '  print qq({"goalPart":{"bytes":$bytes,"stop":"$stop","lo":$lo,"hi":$hi}}\\n);',
  '}',
  'my ($mh, $mn) = map { MIME::Base64::encode_base64($_, "") } (head_at($first), near_at($first));',
  'print qq({"goalMarks":{"at":$first,"head":"$mh","near":"$mn"}}\\n);',
  'print qq({"goalRead":{"bytes":$read}}\\n);',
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
 * The lines a read of one part ends with, as the reader prints them: how many bytes it read, where it
 * stopped (at a goal record that decides, at the records it keeps, at the start of the part, or at its
 * time budget), and the part it read whole, lo to hi; then the line every whole answer ends with.
 */
export const goalReadEnd = (bytes: number, stop: GoalStop, lo = 0, hi = bytes) =>
  `${JSON.stringify({ goalPart: { bytes, stop, lo, hi } })}\n${JSON.stringify({ goalRead: { bytes } })}`

type Part = { recs: GoalRec[]; bytes: number; stop: GoalStop; lo: number; hi: number }
type Marks = { at: number; head: string; near: string }
type Read = { stale: boolean; parts: Part[]; marks?: Marks }

const isWhole = (n: unknown): n is number => typeof n === 'number' && Number.isInteger(n) && n >= 0
const isStop = (s: unknown): s is GoalStop => s === 'goal' || s === 'cap' || s === 'start' || s === 'time'
// The reader's own lines, told from a goal record by their one key; a line that is neither is a
// record, which goalRecord reads or drops.
const readerLine = (line: string): { part?: unknown; marks?: unknown; end?: unknown; stale?: unknown } | undefined => {
  if (!line.startsWith('{"goal')) return undefined
  try {
    const o = JSON.parse(line) as Record<string, unknown> | null
    if (!o || typeof o !== 'object') return undefined
    return { part: o.goalPart, marks: o.goalMarks, end: o.goalRead, stale: o.goalStale }
  } catch {
    return undefined
  }
}
const parseRead = (stdout: string): Read | undefined => {
  const lines = stdout.trimEnd().split('\n')
  const end = readerLine(lines.pop() ?? '')?.end as { bytes?: unknown } | undefined
  if (!end || !isWhole(end.bytes)) return undefined
  const read: Read = { stale: false, parts: [] }
  let recs: string[] = []
  for (const line of lines) {
    const r = readerLine(line)
    if (r?.stale === true) read.stale = true
    else if (r?.part !== undefined) {
      const p = r.part as { bytes?: unknown; stop?: unknown; lo?: unknown; hi?: unknown } | null
      if (!p || !isWhole(p.bytes) || !isStop(p.stop) || !isWhole(p.lo) || !isWhole(p.hi) || p.lo > p.hi) return undefined
      read.parts.push({ recs: recordsIn(recs), bytes: p.bytes, stop: p.stop, lo: p.lo, hi: p.hi })
      recs = []
    } else if (r?.marks !== undefined) {
      const m = r.marks as { at?: unknown; head?: unknown; near?: unknown } | null
      if (m && isWhole(m.at) && typeof m.head === 'string' && typeof m.near === 'string') read.marks = { at: m.at, head: m.head, near: m.near }
    } else recs.push(line)
  }
  return read.parts.length ? read : undefined
}

/** Starts a read's process; the caller sets the limit it is cut at. */
export type GoalRun = (argv: string[]) => Promise<{ exitCode: number; stdout: string; stderr: string }>
/** The goal a session's transcript says is set now, or why it could not be read (never read as none). */
export type GoalAt = GoalReading | { state: 'unreadable'; why: string }

type Check = { hi: number; head: string; near: string }
const perlRead = async (transcript: string, run: GoalRun, parts: number[], keep: number, budgetMs: number, check?: Check): Promise<Read | { why: string }> => {
  let r: Awaited<ReturnType<GoalRun>>
  const kept = check ? [String(check.hi), check.head, check.near] : ['-1', '', '']
  try {
    r = await run(['perl', '-C0', '-e', GOAL_READ, '--', GOAL_MARK, transcript, String(keep), String(budgetMs), ...kept, ...parts.map(String)])
  } catch (err) {
    return { why: err instanceof Error ? err.message : String(err) }
  }
  if (r.exitCode !== 0) return { why: r.stderr.trim() || `perl exited ${r.exitCode}` }
  return parseRead(r.stdout) ?? { why: 'the read of the transcript stopped before it said it had finished' }
}

const mb = (bytes: number) => `${(bytes / 1048576).toFixed(bytes < 10 * 1048576 ? 1 : 0)} MB`
const outOfTime = (known: number, size: number, budgetMs: number, isKept: boolean): GoalAt => ({
  state: 'unreadable',
  why: `only ${mb(known)} of the transcript's ${mb(size)} could be read inside the ${budgetMs / 1000} second time budget; ${isKept ? 'the next read goes on from there' : 'the next read starts again'}`,
})

/** The goal set now in the transcript at this path, read whole by the perl `run` starts, nothing kept. */
export const goalAt = async (transcript: string, run: GoalRun, budgetMs = GOAL_BUDGET_MS): Promise<GoalAt> => {
  if (!transcript) return { state: 'unreadable', why: 'no transcript was given' }
  const r = await perlRead(transcript, run, [0, -1], GOAL_KEEP, budgetMs)
  if ('why' in r) return { state: 'unreadable', why: r.why }
  const p = r.parts[0] as Part
  if (p.stop === 'time') return outOfTime(p.hi - p.lo, p.hi, budgetMs, false)
  return readingOf(fold(NO_RECORDS, p.recs))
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
  return isWhole(k.base) && isWhole(k.lo) && k.base < k.lo && isFold(k.baseFold) && Array.isArray(k.recs) && k.recs.length < GOAL_KEEP && k.recs.every(isRec)
}

// A part read that ran out of time, unless what it holds already decides the goal.
const partial = (base: number, baseFold: GoalFold, lo: number, recs: GoalRec[]): GoalKept => {
  if (recs.some(r => !r.met)) return { done: fold(NO_RECORDS, recs) }
  if (lo <= base) return { done: fold(baseFold, recs) }
  return { base, baseFold, lo, recs }
}

// What the read's parts make of what was kept. The first part is what was added since the kept point
// (or the whole file, where nothing usable was kept); the second, where a reading was kept part way,
// goes on from where it stopped.
const keptAfter = (held: GoalKept | undefined, heldHi: number, r: Read): GoalKept => {
  const t = r.parts[0] as Part
  if (!held || r.stale) return t.stop === 'time' ? partial(0, NO_RECORDS, t.lo, t.recs) : { done: fold(NO_RECORDS, t.recs) }
  if ('done' in held) {
    if (t.stop === 'time') return partial(heldHi, held.done, t.lo, t.recs)
    return { done: fold(t.stop === 'start' ? held.done : NO_RECORDS, t.recs) }
  }
  // Out of time again before reaching the kept point: what lay between is unread, so what was kept is let go.
  if (t.stop === 'time') return partial(0, NO_RECORDS, t.lo, t.recs)
  if (t.stop !== 'start') return { done: fold(NO_RECORDS, t.recs) }
  const recs = [...held.recs, ...t.recs]
  const c = r.parts[1]
  if (!c) return partial(held.base, held.baseFold, held.lo, recs)
  const all = [...c.recs, ...recs]
  if (c.stop === 'time') return partial(held.base, held.baseFold, c.lo, all)
  return { done: fold(c.stop === 'start' ? held.baseFold : NO_RECORDS, all) }
}

/** The caller's file calls, its own process starter (cut at GOAL_TIMEOUT_MS), and the home folder the readings are kept under. */
export type GoalIo = TranscriptIo & { run: GoalRun; home: string | undefined; budgetMs?: number }

/**
 * The goal set now in the transcript at this path, from what was kept of it plus what was added since
 * (#4381). A transcript unchanged since it was kept is answered with no process; otherwise one perl
 * reads only what was added, after checking the kept reading still matches the file, and the whole
 * file where it does not. A transcript whose size cannot be read is read whole, nothing kept.
 */
export const goalCached = async (transcript: string, io: GoalIo): Promise<GoalAt> => {
  if (!transcript) return { state: 'unreadable', why: 'no transcript was given' }
  const budget = io.budgetMs ?? GOAL_BUDGET_MS
  let now: { size: number; mtimeMs: number }
  try {
    now = await io.stat(transcript)
  } catch {
    return goalAt(transcript, io.run, budget)
  }
  const dir = io.home ? transcriptCacheDir(io.home) : undefined
  const held = dir ? await keptReading(io, dir, 'goal', transcript, isGoalKept) : undefined
  if (held && 'done' in held.data && held.size === now.size && held.mtimeMs === now.mtimeMs) return readingOf(held.data.done)
  const parts = !held ? [0, -1] : 'done' in held.data ? [held.hi, -1] : [held.hi, -1, held.data.base, held.data.lo]
  const keep = held && !('done' in held.data) ? GOAL_KEEP - held.data.recs.length : GOAL_KEEP
  const r = await perlRead(transcript, io.run, parts, keep, budget, held)
  if ('why' in r) return { state: 'unreadable', why: r.why }
  const k = keptAfter(held?.data, held?.hi ?? 0, r)
  const hi = (r.parts[0] as Part).hi
  const isKept = !!dir && r.marks?.at === hi && (await keepReading(io, dir, 'goal', transcript, { hi, head: r.marks.head, near: r.marks.near, size: now.size, mtimeMs: now.mtimeMs, data: k }))
  if ('done' in k) return readingOf(k.done)
  return outOfTime(k.base + hi - k.lo, Math.max(now.size, hi), budget, isKept)
}
