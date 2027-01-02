import { read } from 'claude-code'
import type { EngineInterface, FsEntry, On, Register, ResolveInput } from 'claude-code'
import type { ModKit, ModKitBandButton, ModKitBandLine, ModKitBandPart, ModKitBandRow, ModKitBandText, ModKitCall, ModKitCard, ModKitClickSite, ModKitPane, ModKitPress, ModKitRun } from '../types/index.d.ts'
import { appleTerminalTrusted, BUTTONS_OFF_NOTICE, clicksReach, compose, drop, fallbackOf, holdsButton, isDivider, isSlot, mostRows, paneRefusal, put, refusal, settingWouldHelp, wraps } from './band.ts'
import { blockedCard, cardRefusal } from './card.ts'
import { commands, git, pipeline } from './commands.ts'
import { dependsOn, filesRecord, holdRefusal, holdsOf, isSameManifest, judgeProviders, newestFile, reloadedUnder, withHold, withoutHold } from './dependents.ts'
import type { Hold, ManifestSeen } from './dependents.ts'
import { ghArgs, mergeHelperArgs } from './gh.ts'
import { GOAL_TIMEOUT_MS, goalCached } from './goal.ts'
import { sendTwice } from './send.ts'
import { ghRepo, githubRepo, linkRepo, repoName } from './repo.ts'
import { branchAt, branchCache } from './branch.ts'
import { workingTree } from './tree.ts'
import { callShell, commandWrites, pipelineIn } from './writes.ts'
import { pythonText } from './code.ts'
import { isDans } from './origin.ts'
import { followAccount, loginStarted, readAccount, registerLogin } from './login.ts'
import { registerRemote } from './remote.ts'
import { typedAnswerText, typedMissing, typedToast } from './typed.ts'
import { errorText, missingOf } from './skew.ts'

// What every mod draws the same way (claude-config milestone 18, docs/mods-design.md), in one
// place so no guard keeps its own copy (L613). Among it: the boxed card a tool result row is drawn
// as, the shape settled with Dan for a blocked action in design rounds 1 and 3 on 2026-10-03, and
// opened to any mod's own tool result in #663. Its border is grey, because colour is kept for what
// Dan has to act on; a run in the title may carry a colour, such as a leading state word. A card may
// name its border's colour instead (#1563), for the one box Dan settled in colour: the Goal
// accomplished box, green (design round, 2026-10-24).
//
// A card is recorded by its tool_use_id when the mod's tool.call hook runs, and its result row is
// drawn as the card. Kept in $.state, which the engine holds for the session (#2512): Claude Code
// reloads mod-kit's code mid session (a sync delivering it, at a busy session's turn end), runs it
// in a fresh module and draws every row again at the load, so a card kept in the module's memory
// was lost there, and on 2026-11-09 the Goal accomplished box fell back to Claude Code's collapsed
// text row, its goal and shipped lines hidden. One value per row, so drawing a row reads its own
// card alone; the engine offers no way to remove one, and a card is a few hundred bytes. The
// reference is written out at each use, as the engine reads a module's state there.

/** The secret guard's noun as its contract has it (#707); it may not be loaded at all. */
type SecretGuardScreen = { screen: (call: ModKitCall) => Promise<{ deny: string } | null> }

// A screen that could not ask refuses the call, with the card, rather than let input it could not
// check reach the mod answering the call (L42).
// The card is kept by the caller, in $.state (#2512): the engine reads a state write where it is
// spelled, so it cannot be made here. A call with no id has none, and is refused all the same,
// drawn as Claude Code's error row, as `blocked` does.
const screenFailedCard = (call: ModKitCall): ModKitCard | undefined =>
  call.tool_use_id ? blockedCard({ toolUseId: call.tool_use_id, guard: 'Secret guard', reason: "Couldn't check this for secrets, so it was stopped.", safeWay: 'Try it again, or ask Dan.' }) : undefined
const screenFailed = (why: string): { deny: string } => ({
  deny: `Blocked: the secret guard could not be asked about this (${why}), so it did not run. Try it again; if it fails the same way, tell Dan.`,
})

// The band's rows, in $.state so a reload of this module keeps them (a module variable would not).
const band = { plugin: 'mod-kit', key: 'band' } as const
/** The band's arrangement of its rows, one for each plugin that drew one (Claude Code 2.1.323 on, #2903). */
type BandList = { props: { rows: readonly { plugin: string }[] } }
// What each mod's side pane shows (#690), there for the same reason.
const panes = { plugin: 'mod-kit', key: 'panes' } as const
const started = { plugin: 'mod-kit', key: 'started' } as const
const startedOn = { plugin: 'mod-kit', key: 'startedOn' } as const
// The mods a pass could not ask to load again, asked again at the next one whatever their times.
const askAgain = { plugin: 'mod-kit', key: 'askAgain' } as const
const manifests = { plugin: 'mod-kit', key: 'manifests' } as const
// Where each provider other than mod-kit was last looked at, at a turn's start (#966).
const swept = { plugin: 'mod-kit', key: 'swept' } as const
// Each mod's hold on its reload while it waits on work a reload would drop (#2100).
const holdsRef = { plugin: 'mod-kit', key: 'holds' } as const
// Read, change and write the holds with ifVersion, again on a miss, so a hold taken while a pass
// drops an expired one is never lost (assume it runs twice). The engine requires $ to be spelled in
// place, so each caller hands its own read and write.
type HoldsRead = () => Promise<{ value?: Hold[]; version: number }>
type HoldsWrite = (value: Hold[], ifVersion: number) => Promise<{ isSet: boolean }>
const changeHolds = async (read: HoldsRead, write: HoldsWrite, fn: (held: Hold[]) => Hold[]) => {
  for (let attempt = 0; attempt < 10; attempt++) {
    const held = await read()
    const r = await write(fn(held.value ?? []), held.version)
    if (r.isSet) return
  }
  throw new Error('the holds changed under every one of 10 attempts to update them')
}

// #960, measured 2026-10-08 with throwaway mods in a session of its own. When one delivery changes
// mod-kit and a mod that starts using something mod-kit only now provides (the steps card hooking
// modkit.press, #946), an open session reloads the dependent first, in a busy session at its turn's
// end whatever order the files were written in. Built against the mod-kit still loaded, which lacks
// the new member, it is unloaded: its tools go ("MCP server removed from the configuration") although
// Claude Code's notice says the previous version stays loaded, and nothing retries it once mod-kit
// has reloaded. A save to its folder does, so at its own reload mod-kit touches the manifest of every
// mod that depends on it and changed since mod-kit last started in this session. A touch changes the
// time alone: the sync compares content, so it carries nothing, and nothing a delivery is writing
// can be overwritten with an older copy. A mod that had loaded is loaded once more, which is harmless.
// The session's own start loads every mod as it is on disk, so it touches nothing.
//
// #966, measured the same day (2.1.295): the same happens to a mod that depends on another provider
// (session-registry, status-bar, is-it-live, addon-notes), and nothing of mod-kit runs when that
// provider reloads: session.start is raised for the reloaded mod alone. So mod-kit also looks at each
// turn's start, by when a provider changed since the last look has reloaded (a busy session reloads
// at its turn's end, an idle one at once), and asks again for its dependents that changed since
// then. One place for every provider, present and future, none of which has to opt in. The cost: a
// look at the mods folder each turn, made once the turn has begun so it holds nothing back, and such
// a mod's tools come back at the end of the turn that looked rather than at once.
//
// From the #967 review: the next pass compares against the time this pass BEGAN, so a delivery that
// lands while it is still asking is seen then; a mod that could not be asked is kept by
// name and asked again at the next pass of either kind, so one that keeps failing holds no other
// back; a folder that could not be listed moves nothing, so every mod is looked at again; and a
// change in a folder beneath a module's hooks folder counts.
const lost = 'If its tools or commands are missing in this session, a new session brings them back.'
const reason = (err: unknown) => String((err as Error)?.message ?? err)
const modsFolder = ($: EngineInterface) => $.plugin.root.replace(/\/+[^/]+\/*$/, '')

const DEEPEST_FOLDER = 4
const filesBeneath = async ($: EngineInterface, dir: string, except?: string, within = '', depth = 0): Promise<(FsEntry & { path: string })[]> => {
  const found: (FsEntry & { path: string })[] = []
  for (const f of await $.fs.list(`${dir}${within}`)) {
    const path = `${within}/${f.name}`
    if (path === except) continue
    if (f.kind === 'dir' && !f.isLink && depth < DEEPEST_FOLDER) found.push(...(await filesBeneath($, dir, except, path, depth + 1)))
    else found.push({ ...f, path })
  }
  return found
}
const newestBeneath = async ($: EngineInterface, dir: string): Promise<number> => newestFile(await filesBeneath($, dir))

const TYPES_CLAUDE_CODE_WRITES = '/.claude-plugin/types'
type OwnFiles = { record: string } | { failure: string }
const ownFiles = async ($: EngineInterface): Promise<OwnFiles> => {
  try {
    return { record: filesRecord(await filesBeneath($, $.plugin.root.replace(/\/+$/, ''), TYPES_CLAUDE_CODE_WRITES)) }
  } catch (err) {
    return { failure: reason(err) }
  }
}

const countsAsChanged = 'so it counts as changed, and each mod that depends on it and changed since its last start is asked to load again.'
const isOnSameFiles = async ($: EngineInterface, own: OwnFiles): Promise<boolean> => {
  if ('failure' in own) {
    $.ui.log(`mod-kit could not list its own files as it started (${own.failure}), ${countsAsChanged}`)
    return false
  }
  try {
    const last: unknown = (await $.state.get(startedOn)).value ?? undefined
    if (last !== undefined && typeof last !== 'string') throw new Error('the record is not a list of files')
    return last === own.record
  } catch (err) {
    $.ui.log(`mod-kit could not read which files it last started on (${reason(err)}), ${countsAsChanged}`)
    return false
  }
}

type ModLook = { name: string; manifestPath: string; deps: string[]; newest: () => Promise<number> }
type Pass = { mods: ModLook[]; unread: { name: string; text: string }[]; retry: Set<string> }

// Every mod in the mods folder but mod-kit, in the folder's order: what it depends on and, when
// asked, its newest file. No manifest, no mod:
// nothing loads the folder. No hooks folder, no module: nothing of it is loaded, so it has no tools
// to lose. A manifest that is there but cannot be read may be a mod that is unloaded now, so it is a
// failure, said and asked about again. Its line says only that: no reload or ask was measured (#977
// review).
const beginPass = async ($: EngineInterface, home: string, entries: readonly { name: string; kind: string }[]): Promise<Pass> => {
  const pass: Pass = { mods: [], unread: [], retry: new Set((await $.state.get(askAgain)).value ?? []) }
  const recorded = (await $.state.get(manifests)).value ?? {}
  const seen: Record<string, ManifestSeen> = {}
  for (const entry of entries) {
    if (entry.kind !== 'dir' || entry.name === 'mod-kit') continue
    const dir = `${home}/${entry.name}`
    const manifestPath = `${dir}/.claude-plugin/plugin.json`
    let part = 'manifest'
    const before = recorded[entry.name]
    if (before) seen[entry.name] = before
    try {
      if (!(await $.fs.exists(manifestPath))) continue
      const text = await $.fs.read(manifestPath)
      const deps = dependsOn(text)
      const manifest = isSameManifest(before, text) ? before : { text, at: (await $.fs.stat(manifestPath)).mtimeMs }
      seen[entry.name] = manifest
      part = 'hooks folder'
      if (!(await $.fs.exists(`${dir}/hooks`))) continue
      const read = async () => Math.max(manifest.at, newestFile((await $.fs.list(`${dir}/.claude-plugin`)).filter(f => f.name !== 'plugin.json')), await newestBeneath($, `${dir}/hooks`))
      let newest: Promise<number> | undefined
      pass.mods.push({ name: entry.name, manifestPath, deps, newest: () => (newest ??= read()) })
    } catch (err) {
      pass.unread.push({ name: entry.name, text: `${entry.name}'s ${part} could not be read (${reason(err)}), so mod-kit could not tell whether it needs to load again. ${lost}` })
    }
  }
  const names = Object.keys(seen)
  if (names.length !== Object.keys(recorded).length || names.some(name => seen[name] !== recorded[name])) await $.state.set(manifests, seen)
  return pass
}

// Asks again for each mod that depends on a provider in `reloaded` (each with the time it was last
// looked at) and changed since then, and for each the last pass could not ask, then records the
// outcome. With `sayAgain` false a failure is said only the first time, so a look made every turn
// does not repeat a line the person already has.
const askDependents = async ($: EngineInterface, pass: Pass, reloaded: ReadonlyMap<string, number>, opts: { sayAgain: boolean; who: (under: string[]) => string }) => {
  const touched: string[] = []
  const failed: string[] = []
  const fail = (name: string, text: string) => {
    failed.push(name)
    if (opts.sayAgain || !pass.retry.has(name)) $.ui.log(text)
  }
  // #2100: a mod waiting on work a reload would drop holds its touch back, and is asked again at
  // the next pass, with nothing said, since holding is not a failure. A hold past its time holds
  // nothing back: the copy that took it may have been cancelled before it let go, so the touch goes
  // ahead and says which wait may have been dropped, once, as the expired hold is let go then.
  const held: string[] = []
  const holds = (await $.state.get(holdsRef)).value ?? []
  const now = await $.clock.now()
  const lapsed: Hold[] = []
  for (const u of pass.unread) fail(u.name, u.text)
  for (const mod of pass.mods) {
    let under: string[] = []
    try {
      if (mod.deps.some(p => reloaded.has(p))) under = reloadedUnder(mod.deps, await mod.newest(), reloaded)
      if (!under.length && !pass.retry.has(mod.name)) continue
      const { live, expired } = holdsOf(holds, mod.name, now)
      if (live.length) {
        held.push(mod.name)
        $.ui.log(`${mod.name} did not load again yet, as it is waiting on ${live.map(h => h.what).join(' and ')}; it is asked again once it lets go.`, { to: 'debug' })
        continue
      }
      const r = await $.process.run(['touch', '-c', mod.manifestPath])
      if (r.exitCode !== 0) throw new Error(r.stderr.trim() || `touch exited ${r.exitCode}`)
      touched.push(mod.name)
      for (const h of expired) {
        lapsed.push(h)
        $.ui.log(`${mod.name} loaded again after ${opts.who(under)} reloaded, while it was still holding that back to wait on ${h.what}, past the time it asked for. A reload drops what a mod is waiting on, so if ${h.what} never finished, do it again.`)
      }
    } catch (err) {
      fail(mod.name, `${mod.name} could not be asked to load again after ${opts.who(under)} reloaded (${reason(err)}). ${lost}`)
    }
  }
  if (touched.length) $.ui.log(`These mods load again, as a mod they depend on reloaded: ${touched.join(', ')}`, { to: 'debug' })
  if (lapsed.length)
    await changeHolds(() => $.state.get(holdsRef), (v, ifVersion) => $.state.set(holdsRef, v, { ifVersion }), kept => kept.filter(h => !lapsed.some(l => l.mod === h.mod && l.id === h.id && l.until === h.until)))
  await $.state.set(askAgain, [...failed, ...held])
}

const recordManifests = async ($: EngineInterface) => {
  const home = modsFolder($)
  await beginPass($, home, await $.fs.list(home))
}

const afterOwnStart = async ($: EngineInterface, own: OwnFiles) => {
  const before = (await $.state.get(started)).value
  const passStart = await $.clock.now()
  const recordStart = async () => {
    await $.state.set(started, passStart)
    await $.state.set(startedOn, 'record' in own ? own.record : null)
  }
  if ((await $.state.get(swept)).value === undefined) await $.state.set(swept, { from: passStart, at: {} })
  if (before === undefined) {
    await recordStart()
    if ('failure' in own) $.ui.log(`mod-kit could not list its own files as this session started (${own.failure}), so its next start counts as a change to it.`, { to: 'debug' })
    $.clock.after(0, () => void onePass(() => recordManifests($).catch(err => $.ui.log(`mod-kit could not note the manifests this session started on (${reason(err)}), so a mod touched before the next look loads again once more.`, { to: 'debug' }))))
    return
  }
  if (await isOnSameFiles($, own)) {
    $.ui.log('mod-kit started again on the files it last started on, so it asked no mod to load again.', { to: 'debug' })
    return
  }
  const home = modsFolder($)
  let entries: Awaited<ReturnType<EngineInterface['fs']['list']>>
  try {
    entries = await $.fs.list(home)
  } catch (err) {
    $.ui.log(`mod-kit reloaded, but the mods folder ${home} could not be read (${reason(err)}), so a mod that changed with it was not asked to load again. ${lost}`)
    return
  }
  const pass = await beginPass($, home, entries)
  await askDependents($, pass, new Map([['mod-kit', before]]), { sayAgain: true, who: () => 'mod-kit' })
  await recordStart()
}

// What a look at a turn's start has said and not yet seen put right, so each is said once.
const saidAtTurns = new Set<string>()
const sayOnce = ($: EngineInterface, kind: string, text: string) => {
  if (saidAtTurns.has(kind)) return
  saidAtTurns.add(kind)
  $.ui.log(text)
}

// A turn's start (#966): every provider but mod-kit that changed since the last look has reloaded.
// mod-kit asks for its own dependents when it reloads, at once, so it is not judged here.
const atTurnStart = async ($: EngineInterface, turnStart: number) => {
  const look = (await $.state.get(swept)).value
  if (look === undefined) {
    await $.state.set(swept, { from: turnStart, at: {} })
    return
  }
  const home = modsFolder($)
  let entries: Awaited<ReturnType<EngineInterface['fs']['list']>>
  try {
    entries = await $.fs.list(home)
  } catch (err) {
    sayOnce($, 'folder', `The mods folder ${home} could not be read at a turn's start (${reason(err)}), so mod-kit could not check whether a mod needs to load again. ${lost}`)
    return
  }
  saidAtTurns.delete('folder')
  const pass = await beginPass($, home, entries)
  const byName = new Map(pass.mods.map(m => [m.name, m]))
  const newest: Record<string, number> = {}
  for (const provider of new Set(pass.mods.flatMap(m => m.deps))) {
    const mod = byName.get(provider)
    if (provider === 'mod-kit' || !mod) continue
    try {
      newest[provider] = await mod.newest()
      saidAtTurns.delete(`provider:${provider}`)
    } catch (err) {
      // Not judged, so looked at from the same time at the next turn. Said once, and never kept to
      // be asked again itself: touching it would reload a mod that was never unloaded (#977 review).
      sayOnce($, `provider:${provider}`, `mod-kit could not tell at a turn's start whether ${provider} changed (${reason(err)}), so a mod that depends on it was not asked to load again. ${lost}`)
    }
  }
  const { reloaded, at } = judgeProviders(newest, look, turnStart)
  await askDependents($, pass, reloaded, { sayAgain: false, who: under => (under.length ? under.join(' and ') : 'a mod it depends on') })
  await $.state.set(swept, { from: look.from, at })
  saidAtTurns.delete('check')
}

// One pass at a time, so two never read and write the same records over each other.
let passes: Promise<void> = Promise.resolve()
const onePass = (fn: () => Promise<void>) => (passes = passes.then(fn, fn))

// Where each checkout stands, kept for as long as this module is loaded and shared by every mod's
// ask, since each mod's $ is built apart (hooks/branch.ts).
const branches = branchCache()

export const register: Register = (on, options) => {
  // Read from the options each time the module loads, never kept in a session (#1012).
  const isAppleTerminalTrusted = appleTerminalTrusted(options)
  registerBand(on, isAppleTerminalTrusted)
  // A /login in this session, and a login made elsewhere that moves it (#1235), raised as
  // modkit.login for every mod that follows the account (#1205).
  registerLogin(on)
  registerRemote(on)
  // Every mod's message to another session, tried once more when refused (hooks/send.ts). Only a
  // mod's: Claude's own SendMessage, and anything else, is left as it is.
  on('session.send', async ($, e, next) => {
    const origin = (e as unknown as { origin?: { kind?: string } }).origin
    if (origin?.kind !== 'plugin') return next(e)
    return sendTwice(() => next(e))
  })
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    // Read, change and write the band with ifVersion, again on a miss, so two mods publishing at
    // once both land (assume it runs twice). The engine requires $ to be spelled in place, so this
    // cannot be the library's update(), which takes $ as an argument.
    const change = async (fn: (rows: ModKitBandRow[]) => ModKitBandRow[]) => {
      for (let attempt = 0; attempt < 10; attempt++) {
        const held = await built.state.get(band)
        // A row stored under a slot the band no longer has (a question row from before #796) is
        // dropped on the next write, so it does not stay in the state for good (L377).
        const r = await built.state.set(band, fn((held.value ?? []).filter(row => isSlot(row.slot))), { ifVersion: held.version })
        if (r.isSet) return
      }
      throw new Error('the band changed under every one of 10 attempts to update it')
    }
    // The same for the panes. fn may throw a refusal, judged against the panes as they are now.
    const changePanes = async (fn: (held: ModKitPane[]) => ModKitPane[]) => {
      for (let attempt = 0; attempt < 10; attempt++) {
        const held = await built.state.get(panes)
        const r = await built.state.set(panes, fn(held.value ?? []), { ifVersion: held.version })
        if (r.isSet) return
      }
      throw new Error('the panes changed under every one of 10 attempts to update them')
    }
    const modkit: ModKit = {
      blocked: async input => {
        // A guard's refusal stands without its card, so a call with no id is drawn as Claude Code's error row.
        if (!input.toolUseId) return
        // Never thrown to the guard, which refuses right after this: a guard's hook that throws is
        // skipped and the call it meant to stop runs. A card not kept leaves Claude Code's error
        // row, which carries the guard's refusal in the same words (#2512 lessons review).
        await built.state.set({ plugin: 'mod-kit', key: 'cards', id: input.toolUseId }, blockedCard(input)).catch(() => undefined)
      },
      card: async input => {
        const why = cardRefusal(input)
        if (why) throw new Error(why)
        // Refused here and not in cardRefusal, which the renderer also runs over a kept blocked card.
        if (input.blockedBy !== undefined) throw new Error('a card cannot carry blockedBy, which says a guard stopped the call: a guard draws its refusal with blocked')
        await built.state.set({ plugin: 'mod-kit', key: 'cards', id: input.toolUseId }, input)
      },
      commands: async ({ command }) => commands(command),
      // Read as the shell the call runs in reads it (#1834), found from the session's environment.
      // The two reads are asked together: each is a turn on the session's one hooks worker, and
      // asked in turn the noun waits behind other mods' work twice (#4469).
      writes: async ({ command, cwd, home }) => {
        const [CLAUDE_CODE_SHELL, SHELL] = await Promise.all([built.env.get('CLAUDE_CODE_SHELL'), built.env.get('SHELL')])
        return commandWrites(command, cwd, home, callShell({ CLAUDE_CODE_SHELL, SHELL }))
      },
      git: async ({ words, env }) => git(words, env),
      gh: async ({ words }) => ghArgs(words),
      mergeHelper: async command => mergeHelperArgs(command),
      // The one reader of a transcript's /goal (#1252), answering from what it kept of the transcript
      // (#4381), its one process cut under the 10 s Claude Code gives this call.
      goal: async ({ transcript }) =>
        goalCached(transcript, {
          // Without a home folder nothing is kept, and the transcript is read whole.
          home: await built.env.get('HOME').catch(() => undefined),
          stat: path => built.fs.stat(path),
          text: path => built.fs.read(path),
          write: (path, text) => built.fs.write(path, text),
          said: line => void built.ui.log(line, { to: 'debug' }),
          run: argv => built.process.run(argv, { timeoutMs: GOAL_TIMEOUT_MS }),
        }),
      // Each command with the folder it runs in where the caller says where the call starts (#2000),
      // and the commands that only set a value where the caller asks for them (#3093), and what a
      // variable the call itself sets holds where the caller asks to follow one (#3398).
      pipeline: async ({ command, cwd, home, assignments, follow }) => {
        const opts = { ...(assignments === true ? { assignments: true } : {}), ...(follow === true ? { follow: true } : {}) }
        return cwd === undefined ? pipeline(command, opts) : pipelineIn(command, cwd, home ?? '', opts)
      },
      pythonText: async ({ code }) => pythonText(code),
      // The bottom of every login (#1205): each mod following it takes it in on its way down.
      login: async () => undefined,
      // The one reader of the login file (#1205); null when there is no home folder to find it in.
      account: async () => {
        const home = await built.env.get('HOME')
        return home
          ? readAccount({ exists: path => built.fs.exists(path), read: path => built.fs.read(path), log: text => void built.ui.log(text, { to: 'debug' }) }, home)
          : null
      },
      workingTree: async ({ path }) => (await workingTree(path, dir => built.fs.exists(`${dir === '/' ? '' : dir}/.git`))) ?? null,
      repo: async ({ root, remote }) => ({ github: githubRepo(remote), name: repoName({ root, remote }) }),
      branch: async ({ path }) =>
        branchAt(
          path,
          p => workingTree(p, dir => built.fs.exists(`${dir === '/' ? '' : dir}/.git`)),
          argv => built.process.run(argv, { timeoutMs: 3_000 }),
          { disk: { read: p => built.fs.read(p), exists: p => built.fs.exists(p), kind: async p => (await built.fs.stat(p)).kind }, cache: branches },
        ),
      ghRepo: async ({ spelling }) => ghRepo(spelling),
      linkRepo: async ({ link }) => linkRepo(link),
      bandRow: async row => {
        const why = refusal(row)
        if (why) throw new Error(why)
        await change(rows => put(rows, row))
      },
      clearBandRow: async ({ mod, id }) => {
        await change(rows => drop(rows, mod, id))
      },
      pane: async pane => {
        await changePanes(held => {
          const why = paneRefusal(pane, held)
          if (why) throw new Error(why)
          return put(held, pane)
        })
      },
      clearPane: async ({ mod, id }) => {
        await changePanes(held => drop(held, mod, id))
      },
      // Answered by this mod's own hook on the noun's event below, which has the whole $ and so can
      // ask the secret guard wherever its folder sorts; this answers only when that hook failed.
      screen: async call => {
        const card = screenFailedCard(call)
        // The refusal stands whether or not its card can be kept: without it the row is Claude
        // Code's error row, which carries the same words.
        if (card) await built.state.set({ plugin: 'mod-kit', key: 'cards', id: card.toolUseId }, card).catch(() => undefined)
        return screenFailed('the check itself failed')
      },
      // The bottom of every press (#939): reached only when no publisher's modkit.press hook took it.
      press: async () => ({ isAnswered: false }),
      // Asked by a mod about to draw its own Button, so a false answer is a button drawn as text (#1190).
      clickable: async site =>
        siteClickable(site, () => built.env.get('TERM_PROGRAM'), isAppleTerminalTrusted, {
          claim: async () => {
            const held = await built.state.get(buttonsOffClaim)
            return !held.value && (await built.state.set(buttonsOffClaim, true, { ifVersion: held.version })).isSet
          },
          told: () => built.store.get(BUTTONS_OFF_SAID),
          record: async () => built.store.set(BUTTONS_OFF_SAID, await built.clock.now()),
          say: text => built.ui.log(text),
          later: fn => built.clock.after(0, fn),
        }),
      isDans: async ({ origin }) => isDans(origin),
      // #1145: the one wording for a typed answer. The toast is shown here, $.ui being spelled only at
      // its call site. A toast the engine cannot show it drops and logs itself, never throwing here
      // (measured in tests/typed.test.ts), so Claude is told the same either way.
      typedAnswer: async input => {
        const missing = typedMissing(input)
        if (missing) throw new Error(missing)
        await built.ui.toast(typedToast(input.guard, input.kept === true))
        return typedAnswerText(input)
      },
      // #2100: a mod holding back its reload while it waits on work a reload would drop, read by the
      // dependents pass below. Kept in this mod's $.state, which a reload of either mod keeps.
      hold: async input => {
        const why = holdRefusal(input)
        if (why) throw new Error(why)
        const until = (await built.clock.now()) + input.ms
        await changeHolds(() => built.state.get(holdsRef), (v, ifVersion) => built.state.set(holdsRef, v, { ifVersion }), held => withHold(held, { mod: input.mod, id: input.id, what: input.what.trim(), until }))
      },
      release: async ({ mod, id }) => {
        await changeHolds(() => built.state.get(holdsRef), (v, ifVersion) => built.state.set(holdsRef, v, { ifVersion }), held => withoutHold(held, mod, id))
      },
    }
    return { ...built, modkit }
  })

  // #707: a mod answering a tool call itself asks here before it acts. The guards that refuse a call
  // for its input are asked by name: today the secret guard alone.
  on('modkit.screen', async ($, e) => {
    try {
      return { value: await ($ as unknown as { secretGuard: SecretGuardScreen }).secretGuard.screen(e) }
    } catch (err) {
      // The engine needs the noun called in place, so the secret guard not being loaded arrives as a
      // TypeError naming the noun, read by the one reader (#1281); whatever the noun itself throws
      // arrives wrapped as the engine's own error, and is a failure, never taken for absence. A
      // secret guard whose loaded copy lacks screen is loaded, so it refuses too (L42).
      const missing = missingOf(err)
      if (missing?.kind === 'noun' && missing.noun === 'secretGuard') return { value: null }
      const card = screenFailedCard(e)
      // As in the noun's own answer: the refusal stands whether or not its card can be kept.
      if (card) await $.state.set({ plugin: 'mod-kit', key: 'cards', id: card.toolUseId }, card).catch(() => undefined)
      return { value: screenFailed(errorText(err, 'mod-kit')) }
    }
  })

  on('ui.render', { component: 'ToolResult' }, async ($, e, next) => {
    const card = (await $.state.get({ plugin: 'mod-kit', key: 'cards', id: e.props.tool_use_id })).value
    // What an earlier copy of the module left is read as any stored value is (L50): no card, or one
    // that is not a card's shape, leaves Claude Code's own row, which carries the whole text.
    if (!card || cardRefusal(card)) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    // Each run its own Text nested in the line's, so a line wraps as one piece of text.
    const runs = (rs: ModKitRun[]) =>
      rs.map((r, i) => (
        <Text key={String(i)} color={r.color} bold={r.bold} dimColor={r.dim}>
          {r.text}
        </Text>
      ))
    return (
      <Box flexDirection="column" borderStyle="round" borderColor={card.border ?? 'gray'} paddingX={1}>
        <Text bold>{runs(card.title)}</Text>
        {card.lines.map((l, n) => (
          <Text key={String(n)}>{runs(l)}</Text>
        ))}
      </Box>
    )
  })
}


// One mod's card as the band and a side pane both draw it (#690): its lines, inside its frame.
// `columns` is how wide the site is, so a divider reaches its edge. The one drawing of a card, so
// the band and the pane cannot drift apart as cards gain shapes.
// `isClickable` is whether a click on a Button here reaches the mod (band.ts clicksReach, #939).
const drawCard = <E extends ResolveInput>($: EngineInterface, e: E, columns: number, row: ModKitPane, isClickable: boolean) => {
  const { Box, Button, Link, Text } = $.ui.resolve(e)
  // A link inside the run's own Text, so it keeps the run's style and is cut or wrapped as the
  // run says, while the address it opens and copies stays whole (#708). Where the terminal
  // draws no hyperlinks (Apple Terminal) a Link with text is drawn as the text then the
  // address, so a run whose text is its own address is a Link with neither, which shows it once.
  const run = (p: ModKitBandText, key: string) => (
    <Text key={key} color={p.color} bold={p.bold} dimColor={p.dim} strikethrough={p.strikethrough} wrap={p.wrap ? 'wrap' : 'truncate-end'}>
      {p.href === undefined ? p.text : p.text === p.href ? <Link href={p.href} /> : <Link href={p.href}>{p.text}</Link>}
    </Text>
  )
  const part = (p: ModKitBandPart, i: number) => {
    // Where a click may not land, a button that says what to draw instead is that text, never a
    // control that looks pressable and does nothing (#939).
    const instead = 'button' in p && !isClickable ? fallbackOf(row.mod, p) : undefined
    if ('button' in p && instead)
      return (
        <Box key={`instead:${row.mod}:${p.button}`} flexDirection="row" flexShrink={0} paddingLeft={p.indent}>
          {instead.map((r, k) => run(r, `${p.button}:${k}`))}
        </Box>
      )
    const drawn =
      'button' in p ? (
        // The press reaches the publisher through its modkit.press hook, as a typed /press does (#939).
        <Button key={`${row.mod}:${p.button}`} label={p.label} hotkey={p.hotkey} plain={p.plain} onPress={press => void pressed($, press.element, String(press.surface), 'click').then(why => why && $.ui.toast(why))} />
      ) : (
        run(p, String(i))
      )
    // #872: a whole run, a label, never shrinks, so a long run beside it is cut or wrapped instead
    // of taking the label with it ("Whe..." on Ink at 30 columns).
    if (!('button' in p) && p.whole)
      return (
        <Box key={`whole:${i}`} flexShrink={0} paddingLeft={p.indent}>
          {drawn}
        </Box>
      )
    return p.indent ? (
      <Box key={`indent:${i}`} paddingLeft={p.indent}>
        {drawn}
      </Box>
    ) : (
      drawn
    )
  }
  const key = `${row.mod}/${row.id}`
  // A divider is as wide as its frame leaves: the left rule and its gap take two columns, a box's
  // border and padding four (#1263). Never cut with truncate-end, which Claude Code ends with an
  // ellipsis, but drawn in a box one row high that clips it, so a site narrower than it was told
  // hides the rest rather than wrapping or ending in one.
  const inset = row.frame?.kind === 'box' ? 4 : row.frame?.kind === 'left-rule' ? 2 : 0
  const line = (l: ModKitBandLine, n: number) =>
    isDivider(l) ? (
      <Box key={`${key}:divider:${n}`} height={1} overflow="hidden" flexShrink={0}>
        <Text key={`${key}:divider:${n}:line`} color="gray" wrap="wrap">
          {'─'.repeat(Math.max(1, columns - inset))}
        </Text>
      </Box>
    ) : (
      <Box key={String(n)} flexDirection="row">
        {l.map(part)}
      </Box>
    )
  const lines = row.lines.map(line)
  const color = row.frame?.color ?? 'gray'
  if (row.frame?.kind === 'box')
    return (
      <Box key={key} flexDirection="column" borderStyle="round" borderColor={color} paddingX={1}>
        {lines}
      </Box>
    )
  if (row.frame?.kind === 'left-rule' && row.lines.some(wraps))
    // A run that wraps makes a line more than one terminal row, so the rule is one column laid over
    // the row's whole height, its marks enough for every row the lines could take and clipped to it
    // (#734). The lines stand clear of it as they do beside one mark per line.
    return (
      <Box key={key} flexDirection="column">
        <Box key={`${key}:rule`} position="absolute" top={0} bottom={0} left={0} width={1} overflow="hidden" flexDirection="column">
          <Text color={color}>{Array.from({ length: mostRows(row.lines, row.mod) }, () => '│').join('\n')}</Text>
        </Box>
        <Box key={`${key}:lines`} flexDirection="column" paddingLeft={2} flexGrow={1}>
          {lines}
        </Box>
      </Box>
    )
  if (row.frame?.kind === 'left-rule')
    // One rule mark per line, since every line here is one terminal line.
    return (
      <Box key={key} flexDirection="row">
        <Box key={`${key}:rule`} flexDirection="column">
          {row.lines.map((_, n) => (
            <Text key={String(n)} color={color}>
              {'│'}
            </Text>
          ))}
        </Box>
        <Box flexDirection="column" paddingLeft={1} flexGrow={1}>
          {lines}
        </Box>
      </Box>
    )
  return (
    <Box key={key} flexDirection="column">
      {lines}
    </Box>
  )
}

// The band above the prompt: every mod's rows, in the settled order (hooks/band.ts). The one
// AbovePrompt hook in any mod (tools/check-mod-shared-parts.sh), with the AbovePromptList hook
// below it, which that guard does not yet look for (#2903). A survey holds the band, and the rows yield to it.
// A side pane a mod published through $.modkit.pane is drawn here too, as the same card; one it did
// not publish is left to whoever draws it.
// Whether a click on a Button drawn at `site` reaches the mod (#939), for mod-kit's own drawing and
// for any mod drawing its own Button ($.modkit.clickable). The terminal's name is read from the
// session's environment; one that cannot be read is taken as unknown, which draws the text.
// `isAppleTerminalTrusted` is this Mac's appleTerminalMouseReporting setting (band.ts
// appleTerminalTrusted, #1012), read once from the options the module loaded with, so a redraw costs
// nothing more.
// `teller` is given only where a button is drawn there: where one is drawn as text that the setting
// would draw as a button, this Mac is told why, once (#1190).
const siteClickable = async (site: ModKitClickSite, terminalName: () => Promise<string | undefined>, isAppleTerminalTrusted: boolean, teller: Teller | undefined) => {
  const terminal = site.surface === 'terminal' ? await terminalName().catch(() => undefined) : undefined
  const at = { surface: site.surface, isFullscreen: site.viewport?.isFullscreen, terminal, isAppleTerminalTrusted }
  if (teller && settingWouldHelp(at)) sayButtonsOffLater(teller)
  return clicksReach(at)
}
const clickable = ($: EngineInterface, e: ModKitClickSite, isAppleTerminalTrusted: boolean, isDrawingButton: boolean) =>
  siteClickable(e, () => $.env.get('TERM_PROGRAM'), isAppleTerminalTrusted, isDrawingButton ? tellerOf($) : undefined)

// #1190, 2026-10-14: the work MacBook drew "type: step 1 done" where the personal MacBook drew a Done
// button, and nothing said why. The setting is each Mac's own (pluginConfigs in its settings.json,
// which the sync never carries), so the first time a Mac draws a button as text that the setting
// would draw as a button, mod-kit says so in the transcript, where the command can be copied and the
// line stays, and records it in its own store (~/.claude/plugins/store, which the sync never carries
// either), so the Mac is told once. Never said where the setting would not help (the main screen, an
// unmeasured layout, tmux or screen, an unnamed terminal): band.ts settingWouldHelp.
//
// Each session takes the one saying in $.state first, by version, so redraws at once say it once and
// a store that fails cannot make it repeat at every redraw. A store that cannot be read or written is
// said, and the notice is shown all the same: a later session saying it again costs less than a Mac
// never told. Done once the drawing has returned, so a store on the disk never holds a redraw back.
//
// What the saying needs from the engine, as closures: the engine refuses engine.create's own
// interface passed as an argument, so $.modkit.clickable spells its own (`built`) in place, and the
// drawings bind theirs through tellerOf. The logic is written once, below, over either.
type Teller = {
  /** Takes this session's one saying; false when it is already taken. */
  claim: () => Promise<boolean>
  told: () => Promise<unknown>
  record: () => Promise<void>
  say: (text: string) => void
  later: (fn: () => void) => void
}
const buttonsOffClaim = { plugin: 'mod-kit', key: 'buttonsOff' } as const
const BUTTONS_OFF_SAID = 'buttonsOffSaid'
const tellerOf = ($: EngineInterface): Teller => ({
  claim: async () => {
    const held = await $.state.get(buttonsOffClaim)
    return !held.value && (await $.state.set(buttonsOffClaim, true, { ifVersion: held.version })).isSet
  },
  told: () => $.store.get(BUTTONS_OFF_SAID),
  record: async () => $.store.set(BUTTONS_OFF_SAID, await $.clock.now()),
  say: text => $.ui.log(text),
  later: fn => $.clock.after(0, fn),
})
const sayButtonsOff = async (t: Teller) => {
  if (!(await t.claim())) return
  try {
    if ((await t.told()) !== undefined) return
  } catch (err) {
    t.say(`mod-kit could not read whether this Mac was told why buttons show as text (${reason(err)}), so it says it now, and a later session may say it again.`)
  }
  t.say(BUTTONS_OFF_NOTICE)
  try {
    await t.record()
  } catch (err) {
    t.say(`mod-kit could not record that this Mac was told why buttons show as text (${reason(err)}), so the next session will say it again.`)
  }
}
// A failure before the claim (the session's state itself) is said once in this module's life, so it
// cannot repeat at every redraw either.
let saidButtonsOffFailure = false
const sayButtonsOffLater = (t: Teller) => {
  const failed = (err: unknown) => {
    if (saidButtonsOffFailure) return
    saidButtonsOffFailure = true
    t.say(`mod-kit could not tell whether to say why buttons show as text on this Mac (${reason(err)}).`)
  }
  try {
    t.later(() => void sayButtonsOff(t).catch(failed))
  } catch (err) {
    failed(err)
  }
}

// A press on one of mod-kit's buttons, clicked or typed: raised as modkit.press for the publisher to
// answer. Nothing answering, or the press failing, is said rather than left as a dead control.
const pressed = async ($: EngineInterface, element: string, surface: string, how: ModKitPress['how']): Promise<string | undefined> => {
  try {
    const r = await $.modkit.press({ element, surface, how })
    if (r?.isAnswered) return undefined
    return `Nothing answered the button ${element}; its mod may not be loaded.`
  } catch (err) {
    return `The button ${element} failed: ${String((err as Error)?.message ?? err)}`
  }
}

// The buttons showing now, in the band and in every pane, by their `<mod>:<button>` key (#939).
const showing = async ($: EngineInterface): Promise<Map<string, ModKitBandButton>> => {
  const out = new Map<string, ModKitBandButton>()
  for (const r of [...((await read($, band)) ?? []), ...((await read($, panes)) ?? [])])
    for (const l of r.lines) if (Array.isArray(l)) for (const p of l) if ('button' in p) out.set(`${r.mod}:${p.button}`, p)
  return out
}

const registerBand = (on: On, isAppleTerminalTrusted: boolean) => {
  // #939: where a click cannot land, a button is drawn as "type: /press <mod> <button>", and this is
  // that command. Only a button showing now is pressed, so an old line typed again presses nothing.
  on('session.start', async ($, e, next) => {
    const own = await ownFiles($)
    try {
      await loginStarted($)
    } catch (err) {
      $.ui.log(`mod-kit could not note the login this session starts on: ${reason(err)}`, { to: 'debug' })
    }
    if (e.isInteractive) await $.command.register({ name: 'press', description: 'Press a button in the band or a pane: /press <mod> <button>, as the band shows it', argumentHint: '<mod> <button>' })
    await onePass(async () => {
      try {
        await afterOwnStart($, own)
      } catch (err) {
        $.ui.log(`mod-kit could not check which mods to load again after it started (${reason(err)}). ${lost}`)
      }
    })
    return next(e)
  })
  // #966: at each turn's start, the mods whose provider reloaded since the last look. Looked at once
  // the turn has begun, so it never holds the turn back, judged by the time the turn began.
  on('turn.start', async ($, e, next) => {
    const r = await next(e)
    const failed = (err: unknown) => sayOnce($, 'check', `mod-kit could not check at a turn's start which mods to load again (${reason(err)}). ${lost}`)
    try {
      const turnStart = await $.clock.now()
      $.clock.after(0, () => void onePass(() => atTurnStart($, turnStart).catch(failed)))
    } catch (err) {
      failed(err)
    }
    // A login made in another session, or by a Switch, moves this session too (#1235).
    try {
      $.clock.after(0, () => void followAccount($))
    } catch (err) {
      $.ui.log(`mod-kit could not read the login file again at this prompt: ${reason(err)}`, { to: 'debug' })
    }
    return r
  })
  on('command.run', { command: 'press' }, async ($, e) => {
    const [mod = '', ...rest] = e.args.trim().split(/\s+/)
    const element = `${mod}:${rest.join(' ')}`
    const button = (await showing($)).get(element)
    if (!mod || !rest.length || !button) return { text: `No button "${e.args.trim()}" is showing in the band or a pane, so nothing was pressed.` }
    // Pressed once this command has returned: a press that sends a prompt (Done, Use) cannot send it
    // from inside command.run, which holds the turn. Nothing answering, or a failure, is a toast.
    try {
      $.clock.after(0, () => {
        void pressed($, element, 'terminal', 'typed').then(why => why && $.ui.toast(why))
      })
    } catch (err) {
      return { text: `${button.label} could not be pressed: ${String((err as Error)?.message ?? err)}` }
    }
    return { text: `Pressing ${button.label}.` }
  })
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const rows = compose((await read($, band)) ?? [])
    if (e.props.hasSurvey || rows.length === 0) return next(e)
    const isClickable = await clickable($, e, isAppleTerminalTrusted, rows.some(r => holdsButton(r.lines)))
    const { Box } = $.ui.resolve(e)
    return <Box flexDirection="column">{rows.map(row => drawCard($, e, e.props.bodyColumns, row, isClickable))}</Box>
  })
  // #2903: since Claude Code 2.1.323 the band asks every plugin that hooks AbovePrompt for a row of
  // its own and stacks the rows, so a row drawn beside mod-kit's no longer depends on the hook above
  // passing. Dan, 2026-11-14: while mod-kit draws a row, every other row is left out, so the mods'
  // band looks as it did; with no row of mod-kit's the band is left as it came. The rows kept are
  // the ones handed in, since the engine fails a hook that passes on a changed copy. The types the
  // mods are checked against (tools/typescript, 2.1.310) predate AbovePromptList, so its event is
  // typed here as BandList.
  on('ui.render', { component: 'AbovePromptList' } as never, (async (_$: unknown, e: BandList, next: (e: BandList) => Promise<unknown>) => {
    const ours = e.props.rows.filter(r => r.plugin === 'mod-kit')
    if (ours.length === 0 || ours.length === e.props.rows.length) return next(e)
    return next({ ...e, props: { ...e.props, rows: ours } })
  }) as never)
  // #3285: the pane is opened by the mod publishing it (manual steps opens its own with $.ui.open),
  // and Claude Code names that mod as the pane's owner. A Pane hook naming no owner hears its own
  // mod's panes alone (some Claude Code between 2.1.310 and 2.1.323), so this one names every owner
  // and draws only a pane held in mod-kit's record, passing every other mod's pane on untouched.
  // The types the mods are checked against (2.1.310) predate the owner key, hence the cast.
  on('ui.render', { component: 'Pane', plugin: '*' } as { component: 'Pane' }, async ($, e, next) => {
    const pane = ((await read($, panes)) ?? []).find(p => p.id === e.requestId)
    if (!pane) return next(e)
    return drawCard($, e, e.props.bodyColumns, pane, await clickable($, e, isAppleTerminalTrusted, holdsButton(pane.lines)))
  })
}
