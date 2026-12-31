import { update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'
import { cutOwn } from './mod-kit/hold.ts'
import { errorText } from './mod-kit/skew.ts'
import { HOLD_MAX_MS, whileHeld, type Held } from './mod-kit/held.ts'
import { allowanceLib, allowanceRun, allowanceStop, allowanceWarning, viaAllowance } from './mod-kit/ghallowance.ts'
import type { HandoffCarried, HandoffOffered } from '../types/index.d.ts'
import { ageOf, BAND_MAX, bandOf, changesOf, keyOf, MOD, namesIn, onBand, readingOf, slashOf } from './handoff.ts'
import type { Name, Reading } from './handoff.ts'

// The handoff (#613), settled with Dan on 2026-10-03 and in the design rounds of 2026-10-04
// (docs/mods-design.md, "Handoff (#613)").
//
// - /handoff, run only by Dan, asks Claude to write the next session's opening prompt and save it
//   with this mod's save tool, which refuses unless /handoff ran in this session (Claude never
//   writes one on its own).
// - A handoff is filed under the GitHub repository of the session that saved it, or under the one
//   the save names when that session is in none, and never read from the prompt's words (#4319).
//   Each saving session is a line of work with a file of its own, so a save replaces only that
//   session's earlier handoff, never another line's (#4330).
// - Only a new start of an interactive session offers any: a compaction, a resume or a reload of
//   the mod does not (#4330). The band lists every handoff saved then, newest first, each as
//   "Handoff saved 3h ago: <title>" with Use, Hide and Dismiss; it draws three at once and counts
//   the rest in one line, and one saved after the start is never added (#4441). Each issue, PR or
//   milestone a handoff names that closed, merged or changed since gets a grey line of its own,
//   re-read from GitHub before it is drawn so a handoff never reads as current when it is not (L61).
// - Use sends it as Dan's prompt, or runs the slash command it starts with (#4319); Use or Dismiss
//   archives it, never deletes it, and the archive is claimed with one atomic move, so two sessions
//   cannot both pick it up. Hide takes it off this session's band and touches nothing saved (#4441).
// - /handoff list names every saved handoff and where it stands in this session, and
//   /handoff unhide puts a hidden one back on the band (#4441).
//
// Kept per Mac (never synced) in ~/.claude/state/handoff/github/<owner>/<name>/: line-<session>.json
// for each line of work, and every handoff it replaced, used or dismissed under archive/. A handoff
// saved before #4330 sits in ~/.claude/state/handoff/<folder>/current.json, keyed on the saving
// session's folder, and is still read and offered there.

const offeredRef = { plugin: 'handoff', key: 'offered' } as const
const shownRef = { plugin: 'handoff', key: 'shown' } as const
const carriedRef = { plugin: 'handoff', key: 'carried' } as const
const armedRef = { plugin: 'handoff', key: 'armed' } as const

// What a session hid (#4441) is kept in $.store, which outlives the process, under the session's id:
// a resume or a compaction keeps the id, so the handoff stays hidden there, while every other
// session, a fork and /clear among them, has an id of its own and is offered it. One key for each
// session and handoff, so two presses never write over one another. `n` is the handoff's number on
// that session's band, which /handoff unhide names. A record is forgotten, with the session starts,
// once its handoff is no longer saved.
const HIDDEN = 'hidden:'
type Hidden = { n: number; file: string; savedAt: number; title: string; at: number }
const isHidden = (v: unknown): v is Hidden => {
  const o = v as Record<string, unknown> | null
  return !!o && typeof o === 'object' && typeof o.n === 'number' && typeof o.file === 'string' && typeof o.savedAt === 'number' && typeof o.title === 'string'
}
const hiddenKey = (session: string, file: string) => `${HIDDEN}${session}:${keyOf(file)}`
const hiddenIn = async ($: EngineInterface): Promise<Hidden[]> => {
  const prefix = `${HIDDEN}${await $.session.id()}:`
  const found: Hidden[] = []
  for (const k of await $.store.keys()) {
    if (!k.startsWith(prefix)) continue
    const v = await $.store.get(k)
    if (isHidden(v)) found.push(v)
  }
  return found.sort((a, b) => a.n - b.n)
}
// A handoff is the file it is saved in and when: a later save by the same line is another handoff.
type Saving = { file: string; savedAt: number }
const isSame = (a: Saving, b: Saving) => a.file === b.file && a.savedAt === b.savedAt
// Whether that handoff is still the one saved in its file. A file that cannot be read now is taken
// as still saved, so nothing kept about it is dropped on a passing fault.
const isSaved = async ($: EngineInterface, h: Saving): Promise<boolean> => {
  if (!(await $.fs.exists(h.file))) return false
  try {
    return (JSON.parse(await $.fs.read(h.file)) as { savedAt?: unknown } | null)?.savedAt === h.savedAt
  } catch {
    return true
  }
}

// Only a new start offers a handoff (#4330), and a new start is a session id this Mac has not
// started before: a compaction, a resume and a reload of the mod keep the id, while /clear and a fork
// start a new one. Each id is kept in $.store, which outlives the process, so a resume in a new
// process is still known, for STARTED_KEEP_MS: a resume older than that offers again. The id is kept
// before the offer runs, so an offer that fails is said in the transcript and never tried again in
// this session; the handoff stays saved for the next new start. Ids past it are
// swept at most once a day, in the background, and with them what a session hid of a handoff that
// is no longer saved.
const DAY_MS = 24 * 60 * 60_000
const STARTED_KEEP_MS = 14 * DAY_MS
const STARTED = 'started:'
const SWEPT = 'started-swept'
const isNewStart = async ($: EngineInterface): Promise<boolean> => {
  const key = `${STARTED}${await $.session.id()}`
  if ((await $.store.get(key)) !== undefined) return false
  const now = await $.clock.now()
  await $.store.set(key, now)
  const swept = await $.store.get(SWEPT)
  if (typeof swept !== 'number' || now - swept > DAY_MS) {
    $.clock.after(0, () => void sweepStarted($, now).catch(err => $.ui.log(`handoff: could not forget old session starts (${message(err)})`, { to: 'debug' })))
  }
  return true
}
const sweepStarted = async ($: EngineInterface, now: number) => {
  await $.store.set(SWEPT, now)
  for (const k of await $.store.keys()) {
    if (k.startsWith(HIDDEN)) {
      const h = await $.store.get(k)
      if (!isHidden(h) || !(await isSaved($, h))) await $.store.delete(k)
      continue
    }
    if (!k.startsWith(STARTED)) continue
    const at = await $.store.get(k)
    if (typeof at !== 'number' || now - at > STARTED_KEEP_MS) await $.store.delete(k)
  }
}

// Version 1 is the one per folder handoff written before #4330; it is never written again.
type Saved1 = { v: 1; repo: string; savedAt: number; title: string; prompt: string; baseline: Reading[] }
type Saved2 = { v: 2; repo: string; session: string; savedAt: number; title: string; prompt: string; baseline: Reading[]; typed?: unknown }
type Saved = Saved1 | Saved2

const TYPED_LONGEST = 200_000
const newestWithin = (texts: readonly string[], room: number): string[] => {
  let left = room
  const from = texts.findLastIndex(text => (left -= text.length) < 0)
  return texts.slice(from + 1)
}
const areTexts = (value: unknown): value is string[] => Array.isArray(value) && value.every(text => typeof text === 'string')
const typedHere = async ($: EngineInterface): Promise<HandoffCarried> => {
  try {
    const said = (await $.state.get({ plugin: 'picker-manners', key: 'said' } as never)).value as unknown
    const asks = (await $.state.get({ plugin: 'picker-manners', key: 'pasted' } as never)).value as unknown
    if (said === undefined && asks === undefined) return { missing: 'picker manners had kept nothing he typed in the session that saved the handoff' }
    if (!areTexts(said ?? []) || !areTexts(asks ?? [])) return { missing: 'what picker manners had kept was damaged when the handoff was saved' }
    const pasted = newestWithin((asks ?? []) as string[], TYPED_LONGEST / 2)
    const typed = { said: newestWithin((said ?? []) as string[], TYPED_LONGEST - pasted.join('').length), pasted }
    const refused = await $.modkit.screen({ tool: 'mcp__handoff__save', ...typed })
    return refused ? { missing: 'a guard would not have them written to disk with the handoff' } : typed
  } catch (err) {
    return { missing: `they could not be read when the handoff was saved (${errorText(err, MOD)})` }
  }
}
const typedIn = (rec: Saved): HandoffCarried => {
  const { typed } = rec as { typed?: unknown }
  if (typed === undefined) return { missing: 'it was saved before his words were kept with a handoff' }
  const { said, pasted, missing } = (typeof typed === 'object' && typed !== null ? typed : {}) as { said?: unknown; pasted?: unknown; missing?: unknown }
  if (areTexts(said) && areTexts(pasted)) return { said, pasted }
  return { missing: typeof missing === 'string' ? missing : 'they are damaged in its file' }
}
const setCarried = async ($: EngineInterface, next: (carried: readonly HandoffCarried[]) => readonly HandoffCarried[], failed: (why: string) => string): Promise<void> => {
  try {
    await $.state.set(carriedRef, next((await $.state.get(carriedRef)).value ?? []))
  } catch (err) {
    $.ui.log(failed(errorText(err, MOD)))
  }
}

const WRITE = (notes: string, needsRepository: boolean) =>
  [
    'Dan ran /handoff: write the opening prompt for the next session in this project, then save it.',
    'Write it as Dan would type it to start that session: what to pick up; what to read first (issues and their latest comments, discussions, memory notes, docs), named by number or path; every constraint Dan has stated for this work, in his words; and the state being left behind (open PRs, unmerged branches and worktrees, anything still running).',
    'Save it by calling mcp__handoff__save with `title`, a few words saying what to pick up (as "Continue milestone 18 design rounds"), and `prompt`, the whole opening prompt.',
    ...(needsRepository ? ['This session is in no GitHub repository, so also pass `repository`: the owner/name of the GitHub repository this work belongs to. Ask Dan if it is not clear which.'] : []),
    'Then show Dan the saved prompt exactly as saved, and say he can ask for changes, each of which you save again the same way.',
    ...(notes.trim() ? [`Dan added: ${notes.trim()}`] : []),
  ].join('\n\n')

const isReading = (r: unknown): r is Reading => {
  const o = r as Record<string, unknown>
  return !!o && typeof o.number === 'number' && typeof o.kind === 'string' && (typeof o.error === 'string' || (typeof o.state === 'string' && typeof o.updatedAt === 'string'))
}

// Where this session stands: its folder (the repository's main working tree for a worktree, so
// every worktree of it shares one), and its GitHub repository as owner/name in lower case, null
// when it is in none or the repository is not on GitHub.
type Where = { home: string; root: string; github: string | null }
const where = async ($: EngineInterface): Promise<Where> => {
  const home = await $.env.get('HOME')
  if (!home) throw new Error('HOME is not set')
  const repo = await $.session.repo().catch(() => null)
  const root = repo?.root ?? (await $.session.root())
  const github = repo ? ((await $.modkit.repo({ root: repo.root, remote: repo.remote })).github?.toLowerCase() ?? null) : null
  return { home, root, github }
}

// One saved handoff's file: the folder it sits in, and what its archived copies are tagged with
// ('' for the one per folder file of before #4330, `-<session>` for a line of work).
type Slot = { dir: string; file: string; tag: string }
const legacySlot = (w: Where): Slot => {
  const dir = `${w.home}/.claude/state/handoff/${keyOf(w.root)}`
  return { dir, file: `${dir}/current.json`, tag: '' }
}
const repoDir = (home: string, github: string) => `${home}/.claude/state/handoff/github/${github.split('/').map(keyOf).join('/')}`
const lineSlot = (dir: string, session: string): Slot => ({ dir, file: `${dir}/line-${keyOf(session)}.json`, tag: `-${keyOf(session)}` })
const slotOf = (file: string): Slot => {
  const at = file.lastIndexOf('/')
  const name = file.slice(at + 1)
  const line = /^line-(.+)\.json$/.exec(name)
  return { dir: file.slice(0, at), file, tag: line ? `-${line[1]}` : '' }
}

// A saved handoff read whole, or why it cannot be trusted: a damaged file, one in a file its own
// version is never written to, or one written for a different repository or session whose file
// name happens to match (keyOf folds every odd character to _).
const parse = (text: string, slot: Slot, w: Where): Saved | string => {
  let j: Omit<Partial<Saved2>, 'v'> & { v?: unknown }
  try {
    j = JSON.parse(text) as typeof j
  } catch (err) {
    return `not JSON (${message(err)})`
  }
  if (typeof j.savedAt !== 'number' || typeof j.title !== 'string' || typeof j.prompt !== 'string' || !Array.isArray(j.baseline) || !j.baseline.every(isReading)) return 'not a handoff this mod wrote'
  if (slot.tag === '') {
    if (j.v !== 1) return 'not a handoff this mod wrote'
    if (j.repo !== w.root) return `written for ${String(j.repo)}, not ${w.root}`
    return j as unknown as Saved1
  }
  if (j.v !== 2 || typeof j.session !== 'string') return 'not a handoff this mod wrote'
  if (`-${keyOf(j.session)}` !== slot.tag) return `written by session ${j.session}, not the one its file names`
  if (j.repo !== w.github) return `written for ${String(j.repo)}, not ${String(w.github)}`
  return j as Saved2
}

const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''

const run = async ($: EngineInterface, argv: string[], cwd?: string) => $.process.run(argv, { cwd, timeoutMs: 20_000 })

// Each name as GitHub has it now in the repository given, all at once; a failure is a reading of its
// own, never dropped. Asked of that repository by name: gh can fill {owner}/{repo} only from a
// folder's git remote, and a handoff can be saved, or offered, from a folder with none (#4319).
// The names are read as one run of the GitHub allowance floor (mod-kit's ghallowance.ts): a read the
// floor refuses is a reading of its own, in the floor's words. `unheld` is the floor's warning that
// no allowance header was read, for the caller to show where Dan sees the readings.
const readAll = async ($: EngineInterface, home: string, github: string | null, names: readonly Name[]): Promise<{ readings: Reading[]; unheld: string | null }> => {
  const floor = allowanceRun(allowanceLib(home), 'handoff', await $.clock.now())
  let warned: string | null = null
  const readings = await Promise.all(
    names.map(async (n): Promise<Reading> => {
      if (!github) return { ...n, error: 'it was saved outside a GitHub repository, so there is none to ask' }
      const path = n.kind === 'milestone' ? `repos/${github}/milestones/${n.number}` : `repos/${github}/issues/${n.number}`
      try {
        const r = await run($, viaAllowance(floor, ['api', path]))
        if (r.exitCode !== 0) return { ...n, error: allowanceStop(r) ?? (firstLine(r.stderr) || `gh exited ${r.exitCode}`) }
        warned ??= allowanceWarning(r.stderr)
        return readingOf(n, JSON.parse(r.stdout))
      } catch (err) {
        return { ...n, error: firstLine(message(err)) || 'gh could not be run' }
      }
    }),
  )
  return { readings, unheld: warned as string | null }
}

// The repository a saved handoff's names belong to: its own since #4330; for one saved before, the
// repository of the folder it was saved in, which is this session's.
const githubOf = (rec: Saved, w: Where) => (rec.v === 2 ? rec.repo : w.github)

// Moves a saved handoff into the archive: the one step that claims it, so of two sessions pressing
// at once exactly one move succeeds (assume it runs twice). Says where it went, or why not.
const archive = async ($: EngineInterface, slot: Slot, reason: 'used' | 'dismissed' | 'replaced'): Promise<{ to: string } | { error: string }> => {
  await run($, ['mkdir', '-p', `${slot.dir}/archive`])
  const to = `${slot.dir}/archive/${await $.clock.now()}-${reason}${slot.tag}.json`
  const mv = await run($, ['mv', slot.file, to])
  return mv.exitCode === 0 ? { to } : { error: firstLine(mv.stderr) || `mv exited ${mv.exitCode}` }
}

// Puts a claimed handoff back as the saved one, but never over a handoff saved since: that one is
// newer, and the claimed one stays in the archive. True when it went back.
const restore = async ($: EngineInterface, from: string, current: string): Promise<boolean> => {
  if (await $.fs.exists(current)) return false
  const mv = await run($, ['mv', '-n', from, current])
  return mv.exitCode === 0 && !(await $.fs.exists(from))
}

// What one slot holds: its handoff, nothing (its file is not there), or a file that is there and
// cannot be read or trusted, with why. The last is never taken for nothing.
type InSlot = { rec: Saved } | { absent: true } | { unreadable: string }
const look = async ($: EngineInterface, slot: Slot, w: Where): Promise<InSlot> => {
  if (!(await $.fs.exists(slot.file))) return { absent: true }
  const read = await $.fs.read(slot.file).then(
    t => parse(t, slot, w),
    err => `unreadable (${message(err)})`,
  )
  return typeof read === 'string' ? { unreadable: read } : { rec: read }
}

// One slot's handoff for a list of what is saved, or nothing when its file is not there; one that
// cannot be read is said in one dim line and left out of the list.
const readSlot = async ($: EngineInterface, slot: Slot, w: Where): Promise<Saved | undefined> => {
  const held = await look($, slot, w)
  if ('unreadable' in held) $.ui.log(`The saved handoff could not be read (${slot.file}): ${held.unreadable}.`)
  return 'rec' in held ? held.rec : undefined
}

// Every handoff saved for where this session stands: the one per folder file of before #4330, and
// each line of work's file under the session's GitHub repository.
const savedFor = async ($: EngineInterface, w: Where): Promise<{ slot: Slot; rec: Saved }[]> => {
  const slots = [legacySlot(w)]
  if (w.github) {
    const dir = repoDir(w.home, w.github)
    if (await $.fs.exists(dir)) {
      for (const entry of await $.fs.list(dir)) {
        if (entry.kind === 'file' && /^line-.+\.json$/.test(entry.name)) slots.push(slotOf(`${dir}/${entry.name}`))
      }
    }
  }
  const found: { slot: Slot; rec: Saved }[] = []
  for (const slot of slots) {
    const rec = await readSlot($, slot, w)
    if (rec) found.push({ slot, rec })
  }
  return found
}

// The handoffs still on offer in this session, newest first. A band drawn before #4441 left the
// one handoff it showed under `shown`, and its Use and Dismiss carry no number: it is taken up as
// number 1 (one drawn before #4330 named no file, having shown the one per folder handoff).
const offeredIn = async ($: EngineInterface): Promise<HandoffOffered[]> => {
  const offered = (await $.state.get(offeredRef)).value
  if (offered) return [...offered].sort((a, b) => a.n - b.n)
  const shown = (await $.state.get(shownRef)).value
  if (!shown) return []
  const list: HandoffOffered[] = [{ n: 1, file: shown.file ?? legacySlot(await where($)).file, savedAt: shown.savedAt }]
  await $.state.set(offeredRef, list)
  await $.state.set(shownRef, null)
  return list
}

// Every change to that list goes through here, applied to the list as it stands when it is written,
// so two presses close together both land.
const change = async ($: EngineInterface, fn: (list: HandoffOffered[]) => HandoffOffered[]) => {
  await offeredIn($)
  await update($, offeredRef, list => fn(list ?? []))
}
const drop = ($: EngineInterface, n: number) => change($, list => list.filter(o => o.n !== n))

// What the band draws now: the handoffs on offer that this session has not hidden, three at most,
// and how many more it counts.
const drawnIn = async ($: EngineInterface): Promise<{ shown: HandoffOffered[]; more: number }> => {
  const hidden = await hiddenIn($)
  return onBand((await offeredIn($)).filter(o => !hidden.some(h => isSame(h, o))))
}

// Reads a handoff the band is about to draw for the first time: its title, and what changed since
// it was saved, asked of GitHub only now, so one waiting behind the three costs nothing until it is
// drawn. One no longer saved leaves the offer; one its line has saved again since takes its place,
// as it does when a button finds it replaced. One whose file is there and cannot be read is not
// gone: it keeps its place, marked with why, and is read again at the next draw.
const fill = async ($: EngineInterface, w: Where, o: HandoffOffered) => {
  const held = await look($, slotOf(o.file), w)
  if ('absent' in held) return drop($, o.n)
  if ('unreadable' in held) return change($, list => list.map(x => (x.n === o.n && x.file === o.file ? unreadOf(x, held.unreadable) : x)))
  const rec = held.rec
  const read = await readAll($, w.home, githubOf(rec, w), namesIn(`${rec.title}\n${rec.prompt}`))
  const changes = [...changesOf(rec.baseline, read.readings), ...(read.unheld ? [`the allowance floor kept for merges was not checked on these reads (${read.unheld})`] : [])]
  await change($, list => list.map(x => (x.n === o.n && x.file === o.file ? { n: x.n, file: x.file, savedAt: rec.savedAt, title: rec.title, changes } : x)))
}
// An offered handoff as one whose file could not be read: what was known of it, and why.
const unreadOf = (o: HandoffOffered, why: string): HandoffOffered => ({ n: o.n, file: o.file, savedAt: o.savedAt, ...(o.title === undefined ? {} : { title: o.title }), unread: why })

const drawNow = async ($: EngineInterface) => {
  const w = await where($)
  // Each handoff with nothing read yet is read once in this draw: one that still cannot be read is
  // drawn saying so, with its buttons, rather than read for ever or left off.
  const tried = new Set<number>()
  for (;;) {
    const { shown, more } = await drawnIn($)
    const unread = shown.find(o => o.changes === undefined && !tried.has(o.n))
    if (unread) {
      tried.add(unread.n)
      await fill($, w, unread)
      continue
    }
    const now = await $.clock.now()
    const lines = bandOf(
      shown.map(o => ({ n: o.n, age: ageOf(now - o.savedAt), title: o.title ?? 'its title could not be read', changes: o.changes ?? [`could not be read: ${o.unread ?? 'its file was not read'}`] })),
      more,
    )
    if (lines.length) await $.modkit.bandRow({ mod: MOD, id: 'handoff', slot: 'handoff', lines } as never)
    else await $.modkit.clearBandRow({ mod: MOD, id: 'handoff' })
    return
  }
}

// The band, drawn again from what is on offer. One draw runs at a time, each reading the offer as
// it stands when its turn comes, so a slow one (GitHub answering) never publishes what it read
// earlier over a later one.
let drawing: Promise<void> = Promise.resolve()
const draw = ($: EngineInterface): Promise<void> => {
  const mine = drawing.then(() => drawNow($))
  drawing = mine.catch(() => undefined)
  return mine
}

// The band at a new session start: every handoff saved for where the session stands, numbered
// newest first. The list is fixed here, so one saved later is never added to this session's band.
const offer = async ($: EngineInterface) => {
  const w = await where($)
  const saved = (await savedFor($, w)).sort((a, b) => b.rec.savedAt - a.rec.savedAt)
  if (!saved.length) return
  const offered: HandoffOffered[] = saved.map((s, i) => ({ n: i + 1, file: s.slot.file, savedAt: s.rec.savedAt, title: s.rec.title }))
  // This session hid some before only when its start has since been forgotten: each takes the
  // number its handoff has now, and one whose handoff is no longer saved is forgotten. One whose
  // file could not be read just now is not in the list and stays hidden: it is not known to be gone.
  const session = await $.session.id()
  for (const h of await hiddenIn($)) {
    const now = offered.find(o => isSame(o, h))
    if (now && now.n !== h.n) await $.store.set(hiddenKey(session, h.file), { ...h, n: now.n } satisfies Hidden)
    else if (!now && !(await isSaved($, h))) await $.store.delete(hiddenKey(session, h.file))
  }
  await $.state.set(offeredRef, offered)
  await $.state.set(shownRef, null)
  await draw($)
}

// An error as words: a call to another mod's noun that failed for a member its loaded copy lacks is
// said as the two mods out of step, never as the raw TypeError (#1299, mod-kit's hooks/skew.ts).
const message = (err: unknown) => errorText(err, MOD)

const NOT_ON_BAND = 'That handoff is not on the band. Type /handoff list to see every saved one.'

// Use and Dismiss each claim the handoff drawn under their number by moving it into the archive,
// and it leaves the offer as it is claimed. A claim that finds nothing (another session took it) or
// a different handoff (its line saved again since) acts on nothing and says so; the replacement is
// put back and shown instead. A number the band no longer draws, which a press can carry when the
// band was drawn again just before it landed, acts on nothing.
const claim = async ($: EngineInterface, n: number, reason: 'used' | 'dismissed'): Promise<{ rec: Saved; entry: HandoffOffered; back: () => Promise<boolean> } | undefined> => {
  const entry = (await drawnIn($)).shown.find(o => o.n === n)
  if (!entry) {
    $.ui.toast(NOT_ON_BAND)
    return undefined
  }
  const w = await where($)
  const slot = slotOf(entry.file)
  const moved = await archive($, slot, reason)
  if ('error' in moved) {
    $.ui.toast('This handoff was already used or dismissed in another session.')
    await drop($, n)
    await draw($)
    return undefined
  }
  const taken = moved.to
  const back = async () => restore($, taken, slot.file)
  const rec = await $.fs.read(taken).then(
    t => parse(t, slot, w),
    err => `unreadable (${message(err)})`,
  )
  if (typeof rec === 'string') {
    // What was claimed cannot be read. Dismiss still takes it away: it is in the archive, like any
    // other dismissed. Use sent nothing, so it goes back where it was and stays on the band, saying why.
    if (reason === 'used') {
      const isBack = await back()
      await change($, list => list.map(o => (o.n === n ? unreadOf(o, rec) : o)))
      $.ui.toast(`This handoff could not be read (${rec}), so it was not sent. ${isBack ? 'It is still saved.' : 'A newer one was saved meanwhile, so this one stays in the archive.'}`)
    } else await drop($, n)
    await draw($)
    return undefined
  }
  if (rec.savedAt !== entry.savedAt) {
    await back()
    const now = await look($, slot, w)
    await change($, list => list.flatMap(o => (o.n !== n ? [o] : 'rec' in now ? [{ n, file: o.file, savedAt: now.rec.savedAt, title: now.rec.title }] : 'unreadable' in now ? [unreadOf(o, now.unreadable)] : [])))
    await draw($)
    $.ui.toast('The handoff was replaced since this session started; the band now shows the new one.')
    return undefined
  }
  await drop($, n)
  return { rec, entry, back }
}

// Hide takes a handoff off this session's band and nothing else: it stays saved where it is, for
// every other session and for /handoff unhide here.
const pressHide = async ($: EngineInterface, n: number) => {
  const entry = (await drawnIn($)).shown.find(o => o.n === n)
  if (!entry) return $.ui.toast(NOT_ON_BAND)
  await $.store.set(hiddenKey(await $.session.id(), entry.file), { n, file: entry.file, savedAt: entry.savedAt, title: entry.title ?? '', at: await $.clock.now() } satisfies Hidden)
  await draw($)
  $.ui.toast('Hidden in this session only.')
}

// /handoff list: every handoff saved for where the session stands, newest first, each with where it
// stands in this session. Read from the files themselves, so one saved after the start, one hidden
// and one waiting behind the three are all there.
const listText = async ($: EngineInterface): Promise<string> => {
  const w = await where($)
  const place = w.github ?? w.root
  const saved = (await savedFor($, w)).sort((a, b) => b.rec.savedAt - a.rec.savedAt)
  if (!saved.length) return `No handoff is saved for ${place}.`
  const hidden = await hiddenIn($)
  const offered = await offeredIn($)
  const { shown } = await drawnIn($)
  const now = await $.clock.now()
  const standing = (at: Saving): string => {
    const h = hidden.find(x => isSame(x, at))
    if (h) return `Hidden in this session: /handoff unhide ${h.n} offers it here again.`
    if (shown.some(o => isSame(o, at))) return 'On the band above the prompt.'
    if (offered.some(o => isSame(o, at))) return `Offered in this session, behind the ${BAND_MAX} on the band.`
    return 'Not offered in this session: a new session offers it.'
  }
  return [
    `Saved handoffs for ${place}, newest first:`,
    ...saved.map(s => `  ${firstLine(s.rec.title)} (saved ${ageOf(now - s.rec.savedAt)}). ${standing({ file: s.slot.file, savedAt: s.rec.savedAt })}`),
  ].join('\n')
}

// /handoff unhide: the hidden handoff of that number, or every hidden one when no number is given,
// goes back on the band under the number it had. After a resume in a new process the list offered
// at the start is gone with the session's state, so the handoff is put back on offer by itself.
const unhide = async ($: EngineInterface, which: string): Promise<string> => {
  const hidden = await hiddenIn($)
  if (!hidden.length) return 'No handoff is hidden in this session.'
  const chosen = which ? hidden.filter(h => String(h.n) === which) : hidden
  if (!chosen.length) return `No handoff numbered ${which} is hidden in this session. /handoff list shows each hidden one with its number.`
  const session = await $.session.id()
  const said = new Map<Hidden, string>()
  for (const h of chosen) {
    await $.store.delete(hiddenKey(session, h.file))
    if (await isSaved($, h)) {
      await change($, list => (list.some(o => isSame(o, h)) ? list : [...list.filter(o => o.n !== h.n), { n: h.n, file: h.file, savedAt: h.savedAt, title: h.title }]))
      continue
    }
    await change($, list => list.filter(o => !isSame(o, h)))
    said.set(h, `${h.title} is no longer saved: it was used, dismissed or replaced since it was hidden.`)
  }
  await draw($)
  const offered = await offeredIn($)
  const { shown } = await drawnIn($)
  return chosen
    .map(h => {
      if (said.has(h)) return said.get(h) as string
      if (shown.some(o => isSame(o, h))) return `Offered on the band again: ${h.title}.`
      if (offered.some(o => isSame(o, h))) return `Offered again, behind the ${BAND_MAX} on the band: ${h.title}.`
      return `${h.title} could not be put back on the band: its saved file could not be read.`
    })
    .join('\n')
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({ name: 'handoff', description: "Writes the next session's opening prompt for this project. /handoff list shows every saved one.", argumentHint: '[notes | list | unhide <number>]' })
    await $.tool.register({
      name: 'save',
      description: "Saves the next session's opening prompt for this repository. Only after Dan runs /handoff.",
      inputSchema: {
        type: 'object',
        properties: {
          title: { type: 'string', description: 'A few words on what to pick up, e.g. "Continue milestone 18 design rounds".' },
          prompt: { type: 'string', description: 'The whole opening prompt, as Dan would type it.' },
          repository: { type: 'string', description: 'Only when this session is in no GitHub repository: the repository this work belongs to, as owner/name.' },
        },
        required: ['title', 'prompt'],
      },
    })
    // A start that cannot be told new offers nothing, the side that cannot put another session's
    // handoff in front of this one, and says so; the session's start itself always goes on.
    const fresh = await isNewStart($).catch(err => {
      if (e.isInteractive) $.ui.log(`A saved handoff was not offered: whether this session is newly started could not be read (${message(err)}).`)
      return false
    })
    // A session with no one at the prompt has no band: it reads nothing and offers nothing.
    if (e.isInteractive && fresh) {
      $.clock.after(0, () =>
        void offer($).catch(err => $.ui.log(`The saved handoff could not be offered: ${message(err)}.`)),
      )
    }
    return next(e)
  })

  on('command.run', { command: 'handoff' }, async ($, e) => {
    // Listing and unhiding ask Claude for nothing and leave the save tool as it was: only asking
    // for a handoff lets one be written.
    const args = e.args.trim()
    const un = /^unhide(?:\s+(\S+))?$/.exec(args)
    if (args === 'list' || un) {
      const text = await (un ? unhide($, un[1] ?? '') : listText($)).catch(err => `/handoff ${args} did not finish: ${message(err)}`)
      return { text }
    }
    await $.state.set(armedRef, true)
    // One whose repository cannot be read asks for none here; the save then says what it lacks.
    const w = await where($).catch(() => null)
    const text = WRITE(e.args, w !== null && w.github === null)
    // Submitted once the command has finished: from inside command.run the prompt would wait on the
    // turn this hook holds, and the engine refuses it.
    $.clock.after(0, () => void whileHeld(held($, 'write', 'the prompt asking for the handoff'), () => $.prompt.submit({ text })).catch(err => $.ui.toast(`/handoff could not ask for the handoff: ${message(err)}`)))
    return {}
  })

  // Answered here and never passed down, so the guards beneath (the secret guard) are asked through
  // mod-kit's screen before the handoff is written to disk or offered at the next start (#707).
  on('tool.call', { tool: 'mcp__handoff__save' }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    if (!(await $.state.get(armedRef)).value) return { deny: 'A handoff is written only when Dan runs /handoff.' }
    const input = e as unknown as { title?: unknown; prompt?: unknown; repository?: unknown }
    const title = typeof input.title === 'string' ? input.title.trim() : ''
    const prompt = typeof input.prompt === 'string' ? input.prompt.trim() : ''
    if (!title || !prompt) return { deny: 'The handoff needs a title of a few words and the whole opening prompt.' }
    const w = await where($)
    // The repository is the saving session's; the save names one only when the session is in none.
    let github = w.github
    const given = typeof input.repository === 'string' ? input.repository.trim() : ''
    if (given) {
      const named = await $.modkit.ghRepo({ spelling: given })
      if (!named) return { deny: `"${given}" is not a GitHub repository written as owner/name.` }
      if (github && named !== github) return { deny: `This session is in ${github}, and a handoff is saved for the repository its session is in: leave \`repository\` out.` }
      if (!github) {
        // A misspelled repository would file the handoff where no session ever looks.
        const found = await run($, ['gh', 'api', `repos/${named}`])
        if (found.exitCode !== 0) return { deny: `The handoff could not be saved: GitHub could not find ${named} (${firstLine(found.stderr) || `gh exited ${found.exitCode}`}).` }
      }
      github = named
    }
    if (!github) return { deny: 'This session is in no GitHub repository, so the save needs `repository`: the owner/name of the repository this work belongs to.' }
    // Use runs a handoff that starts with a slash command as that command, so one this session
    // does not have is refused now rather than failing when Use is pressed (#4319).
    const slash = slashOf(prompt)
    if (slash && !(await $.command.list()).some(c => c.name === slash.command)) {
      return { deny: `The handoff starts with /${slash.command}, a command this session does not have, so Use could not run it. Start the prompt with words, or with a command this session has.` }
    }
    const session = await $.session.id()
    const slot = lineSlot(repoDir(w.home, github), session)
    const read = await readAll($, w.home, github, namesIn(`${title}\n${prompt}`))
    const record: Saved2 = { v: 2, repo: github, session, savedAt: await $.clock.now(), title, prompt, baseline: read.readings, typed: await typedHere($) }
    // Written whole beside it, then moved into place; this session's earlier one is archived first.
    // Another session's line is never touched.
    const tmp = `${slot.dir}/.line-${keyOf(session)}.json.tmp`
    await $.fs.write(tmp, JSON.stringify(record))
    if (await $.fs.exists(slot.file)) {
      const old = await archive($, slot, 'replaced')
      // Never written over: a handoff that cannot be archived keeps its place, and this save fails.
      if ('error' in old) return { deny: `The handoff could not be saved: the one it replaces could not be archived (${old.error})` }
    }
    const mv = await run($, ['mv', tmp, slot.file])
    if (mv.exitCode !== 0) return { deny: `The handoff could not be saved: ${firstLine(mv.stderr) || `mv exited ${mv.exitCode}`}` }
    // A band still offering the handoff this one replaced would offer one that is no longer saved.
    if ((await offeredIn($)).some(o => o.file === slot.file)) {
      await change($, list => list.filter(o => o.file !== slot.file))
      await draw($)
    }
    if (read.unheld) $.ui.toast(`The handoff was saved, but the allowance floor kept for merges was not checked on its reads (${read.unheld})`)
    return { result: `Saved. The next session started in ${github} offers it above the prompt.\n\n${prompt}` }
  }).catch(($, e, next) => cutOwn('the handoff mod', next))

  // Use, Hide and Dismiss, pressed by a click or by /press (#939): mod-kit raises each as
  // modkit.press, the button's id ending in its handoff's number. A band drawn before #4441 shows
  // one handoff, which is number 1, under buttons with no number.
  on('modkit.press', ($, e, next) => {
    const pressed = /^handoff:(use|hide|dismiss)(?::(\d+))?$/.exec(e.element)
    if (!pressed) return next(e)
    const n = Number(pressed[2] ?? 1)
    // Taken at once and done just after: a noun's call is cut off at 10 s (#744).
    $.clock.after(0, () => {
      void (async () => {
        if (pressed[1] === 'use') return pressUse($, n)
        if (pressed[1] === 'hide') return pressHide($, n)
        if (await claim($, n, 'dismissed')) await draw($)
      })().catch(err => $.ui.toast(`The handoff button did not finish: ${message(err)}`))
    })
    return { value: { isAnswered: true } }
  })
}

// #2132: a prompt or command handoff sends waits until the session is idle, and mod-kit's reload of
// handoff in that time would drop it, so it is held back until it is sent, for at most mod-kit's hour.
const held = ($: EngineInterface, id: string, what: string): Held => ({
  mod: MOD,
  id,
  what,
  ms: HOLD_MAX_MS,
  hold: input => $.modkit.hold(input),
  release: input => $.modkit.release(input),
  log: line => $.ui.log(line, { to: 'debug' }),
})

const pressUse = async ($: EngineInterface, n: number) => {
  const got = await claim($, n, 'used')
  if (!got) return
  const slash = slashOf(got.rec.prompt)
  const words = typedIn(got.rec)
  await setCarried($, carried => [...carried, words], why => `handoff could not give this session the words you typed in the one that saved it (${why}), so a question that quotes them may be refused here.`)
  try {
    // Off the band before it is sent: the prompt can wait a while on a busy session, and its
    // buttons would press a handoff already taken.
    await draw($)
    await whileHeld(held($, 'use', 'the handoff Use sent'), async () => {
      // Claude Code refuses a submitted prompt that starts with a slash: it is run as the command.
      if (slash) await $.command.run({ command: slash.command, args: slash.args })
      else await $.prompt.submit({ text: got.rec.prompt, asUser: true })
    })
  } catch (err) {
    await setCarried($, carried => carried.filter((_, i) => i !== carried.findLastIndex(one => JSON.stringify(one) === JSON.stringify(words))), why => `handoff could not take back the words you typed in the session that saved it, though its prompt was not sent (${why}), so a question that quotes them can still be asked here.`)
    if (await got.back()) {
      $.ui.toast(`Use did not send the handoff: ${message(err)}`)
      await change($, list => [...list.filter(o => o.n !== n), got.entry])
    } else $.ui.toast(`Use did not send the handoff: ${message(err)}. A newer one was saved meanwhile, so this one stays in the archive.`)
    await draw($)
  }
}
