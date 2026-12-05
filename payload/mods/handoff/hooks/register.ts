import type { EngineInterface, Register } from 'claude-code'
import { cutOwn } from './mod-kit/hold.ts'
import { errorText } from './mod-kit/skew.ts'
import { HOLD_MAX_MS, whileHeld, type Held } from './mod-kit/held.ts'
import type { HandoffShown } from '../types/index.d.ts'
import { ageOf, bandLines, changesOf, keyOf, namesIn, readingOf, slashOf } from './handoff.ts'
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
// - Only a new start of an interactive session offers one: a compaction, a resume or a reload of
//   the mod does not (#4330). The band shows "Handoff saved 3h ago: <title>" with Use
//   and Dismiss, and each issue, PR or milestone it names that closed, merged or changed since gets
//   a grey line of its own, re-read from GitHub first so a handoff never reads as current when it
//   is not (L61).
// - Use sends it as Dan's prompt, or runs the slash command it starts with (#4319); Use or Dismiss
//   archives it, never deletes it, and the archive is claimed with one atomic move, so two sessions
//   cannot both pick it up.
//
// Kept per Mac (never synced) in ~/.claude/state/handoff/github/<owner>/<name>/: line-<session>.json
// for each line of work, and every handoff it replaced, used or dismissed under archive/. A handoff
// saved before #4330 sits in ~/.claude/state/handoff/<folder>/current.json, keyed on the saving
// session's folder, and is still read and offered there.

const MOD = 'handoff'
const shownRef = { plugin: 'handoff', key: 'shown' } as const
const armedRef = { plugin: 'handoff', key: 'armed' } as const

// Only a new start offers a handoff (#4330), and a new start is a session id this Mac has not
// started before: a compaction, a resume and a reload of the mod keep the id, while /clear and a fork
// start a new one. Each id is kept in $.store, which outlives the process, so a resume in a new
// process is still known, for STARTED_KEEP_MS: a resume older than that offers again. The id is kept
// before the offer runs, so an offer that fails is said in the transcript and never tried again in
// this session; the handoff stays saved for the next new start. Ids past it are
// swept at most once a day, in the background.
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
    if (!k.startsWith(STARTED)) continue
    const at = await $.store.get(k)
    if (typeof at !== 'number' || now - at > STARTED_KEEP_MS) await $.store.delete(k)
  }
}

// Version 1 is the one per folder handoff written before #4330; it is never written again.
type Saved1 = { v: 1; repo: string; savedAt: number; title: string; prompt: string; baseline: Reading[] }
// Version 2: `repo` is the GitHub repository as owner/name in lower case, `session` the saving one.
type Saved2 = { v: 2; repo: string; session: string; savedAt: number; title: string; prompt: string; baseline: Reading[] }
type Saved = Saved1 | Saved2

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
const readAll = async ($: EngineInterface, github: string | null, names: readonly Name[]): Promise<Reading[]> =>
  Promise.all(
    names.map(async (n): Promise<Reading> => {
      if (!github) return { ...n, error: 'it was saved outside a GitHub repository, so there is none to ask' }
      const path = n.kind === 'milestone' ? `repos/${github}/milestones/${n.number}` : `repos/${github}/issues/${n.number}`
      try {
        const r = await run($, ['gh', 'api', path])
        if (r.exitCode !== 0) return { ...n, error: firstLine(r.stderr) || `gh exited ${r.exitCode}` }
        return readingOf(n, JSON.parse(r.stdout))
      } catch (err) {
        return { ...n, error: firstLine(message(err)) || 'gh could not be run' }
      }
    }),
  )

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

const clearBand = async ($: EngineInterface) => {
  await $.state.set(shownRef, null)
  await $.modkit.clearBandRow({ mod: MOD, id: 'handoff' })
}

// One slot's handoff, or nothing when its file is not there; one that cannot be read is said in
// one dim line and never taken for none.
const readSlot = async ($: EngineInterface, slot: Slot, w: Where): Promise<Saved | undefined> => {
  if (!(await $.fs.exists(slot.file))) return undefined
  const read = await $.fs.read(slot.file).then(
    t => parse(t, slot, w),
    err => `unreadable (${message(err)})`,
  )
  if (typeof read === 'string') {
    $.ui.log(`The saved handoff could not be read (${slot.file}): ${read}.`)
    return undefined
  }
  return read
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

// The band for one handoff, with what changed since, once GitHub has answered.
const show = async ($: EngineInterface, w: Where, slot: Slot, rec: Saved) => {
  const now = await readAll($, githubOf(rec, w), namesIn(`${rec.title}\n${rec.prompt}`))
  const lines = bandLines({ age: ageOf((await $.clock.now()) - rec.savedAt), title: rec.title, changes: changesOf(rec.baseline, now) })
  await $.modkit.bandRow({ mod: MOD, id: 'handoff', slot: 'handoff', lines } as never)
  await $.state.set(shownRef, { key: keyOf(w.root), savedAt: rec.savedAt, file: slot.file } satisfies HandoffShown)
}

// The band at a new session start: the newest handoff saved for where the session stands. The band
// draws one handoff, so an older line's waits for a later start once the newest is used or
// dismissed; listing each with its own buttons waits on a design round (#4441).
const offer = async ($: EngineInterface) => {
  const w = await where($)
  const newest = (await savedFor($, w)).sort((a, b) => b.rec.savedAt - a.rec.savedAt)[0]
  if (newest) await show($, w, newest.slot, newest.rec)
}

// An error as words: a call to another mod's noun that failed for a member its loaded copy lacks is
// said as the two mods out of step, never as the raw TypeError (#1299, mod-kit's hooks/skew.ts).
const message = (err: unknown) => errorText(err, MOD)

// Use and Dismiss each claim the handoff on the band by moving it into the archive. A claim that
// finds nothing (another session took it) or a different handoff (its line saved again since)
// acts on nothing and says so; the replacement is put back and shown instead.
const claim = async ($: EngineInterface, reason: 'used' | 'dismissed'): Promise<{ rec: Saved; back: () => Promise<boolean> } | undefined> => {
  const shown = (await $.state.get(shownRef)).value
  if (!shown) return undefined
  const w = await where($)
  // A band drawn before #4330 named no file: it showed the one per folder handoff.
  const slot = shown.file ? slotOf(shown.file) : legacySlot(w)
  const moved = await archive($, slot, reason)
  if ('error' in moved) {
    $.ui.toast('This handoff was already used or dismissed in another session.')
    await clearBand($)
    return undefined
  }
  const taken = moved.to
  const back = async () => restore($, taken, slot.file)
  const rec = await $.fs.read(taken).then(
    t => parse(t, slot, w),
    err => `unreadable (${message(err)})`,
  )
  if (typeof rec === 'string' || rec.savedAt !== shown.savedAt) {
    await back()
    await clearBand($)
    const now = await readSlot($, slot, w)
    if (now) await show($, w, slot, now)
    if (typeof rec !== 'string') $.ui.toast('The handoff was replaced since this session started; the band now shows the new one.')
    return undefined
  }
  return { rec, back }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({ name: 'handoff', description: "Writes the next session's opening prompt for this project.", argumentHint: '[notes]' })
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
    const record: Saved2 = { v: 2, repo: github, session, savedAt: await $.clock.now(), title, prompt, baseline: await readAll($, github, namesIn(`${title}\n${prompt}`)) }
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
    // A band showing the handoff this one replaced would offer a handoff that is no longer saved.
    if ((await $.state.get(shownRef)).value?.file === slot.file) await clearBand($)
    return { result: `Saved. The next session started in ${github} offers it above the prompt.\n\n${prompt}` }
  }).catch(($, e, next) => cutOwn('the handoff mod', next))

  // Use and Dismiss, pressed by a click or by /press (#939): mod-kit raises both as modkit.press.
  on('modkit.press', ($, e, next) => {
    if (e.element !== 'handoff:use' && e.element !== 'handoff:dismiss') return next(e)
    // Taken at once and done just after: a noun's call is cut off at 10 s (#744).
    $.clock.after(0, () => {
      void (async () => {
        if (e.element === 'handoff:use') return pressUse($)
        if (await claim($, 'dismissed')) await clearBand($)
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

const pressUse = async ($: EngineInterface) => {
  const got = await claim($, 'used')
  if (!got) return
  const slash = slashOf(got.rec.prompt)
  try {
    await whileHeld(held($, 'use', 'the handoff Use sent'), async () => {
      // Claude Code refuses a submitted prompt that starts with a slash: it is run as the command.
      if (slash) await $.command.run({ command: slash.command, args: slash.args })
      else await $.prompt.submit({ text: got.rec.prompt, asUser: true })
    })
  } catch (err) {
    // Not sent, so not used: it goes back to being the saved handoff, still on the band, unless a
    // newer one was saved meanwhile, which it must not overwrite.
    if (await got.back()) $.ui.toast(`Use did not send the handoff: ${message(err)}`)
    else {
      $.ui.toast(`Use did not send the handoff: ${message(err)}. A newer one was saved meanwhile, so this one stays in the archive.`)
      await clearBand($)
    }
    return
  }
  await clearBand($)
}
