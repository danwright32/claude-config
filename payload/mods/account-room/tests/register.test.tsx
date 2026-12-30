import { expect, mock } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import type { ModKitBandRow } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type {} from '../types/index.d.ts'
import { accountKey, parseNicknames } from '../hooks/store.ts'

// The account room in a session (#659): what it records, what the band shows, Switch, Dismiss, the
// nickname ask and /accounts rename. The look and words are the design rounds of 2026-10-04
// (docs/mods-design.md "Account room (#659)"); the pure judgments are tested in room.test.ts.

// mod-kit, standing in: a mod cannot import another mod's files. It keeps the rows the account room
// publishes and draws them as text and buttons so the test reads what Dan would. Its slot list
// includes 'room', as the real one does; mod-kit's own tests prove the real order.
type Part = { text?: string; color?: string; button?: string; label?: string }
type Row = { mod: string; id: string; slot: string; lines: Part[][]; frame?: unknown }
const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const rows = async () => (((await built.state.get({ plugin: 'mod-kit', key: 'band' })) as { value?: Row[] }).value ?? [])
      const modkit = {
        bandRow: async (row: ModKitBandRow) => {
          if (!['needs-a-look', 'compact', 'room', 'handoff', 'held', 'steps', 'message'].includes(row.slot)) throw new Error(`a band row's slot "${row.slot}" is not one of them`)
          const now = (await rows()).filter(r => !(r.mod === row.mod && r.id === row.id))
          await built.state.set({ plugin: 'mod-kit', key: 'band' }, [...now, row] as never)
        },
        clearBandRow: async ({ mod, id }: { mod: string; id: string }) => {
          await built.state.set({ plugin: 'mod-kit', key: 'band' }, (await rows()).filter(r => !(r.mod === mod && r.id === id)) as never)
        },
        // The kit's other members, which these tests never reach: each refuses by name if one ever is.
        blocked: async () => { throw new Error("mod-kit's blocked is not stood in by these tests") },
        card: async () => { throw new Error("mod-kit's card is not stood in by these tests") },
        commands: async () => { throw new Error("mod-kit's commands is not stood in by these tests") },
        writes: async () => { throw new Error("mod-kit's writes is not stood in by these tests") },
        git: async () => { throw new Error("mod-kit's git is not stood in by these tests") },
        pipeline: async () => { throw new Error("mod-kit's pipeline is not stood in by these tests") },
        workingTree: async () => { throw new Error("mod-kit's workingTree is not stood in by these tests") },
        repo: async () => { throw new Error("mod-kit's repo is not stood in by these tests") },
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        ghRepo: async () => { throw new Error("mod-kit's ghRepo is not stood in by these tests") },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        branch: async () => { throw new Error("mod-kit's branch is not stood in by these tests") },
        pane: async () => { throw new Error("mod-kit's pane is not stood in by these tests") },
        clearPane: async () => { throw new Error("mod-kit's clearPane is not stood in by these tests") },
        screen: async () => { throw new Error("mod-kit's screen is not stood in by these tests") },
        // #939: a press raised by the kit's Button below, and whether a click lands; every Button here is clickable.
        press: async () => ({ isAnswered: false }),
        clickable: async () => (await built.env.get("NO_CLICKS")) !== "1",
        isDans: async () => { throw new Error("mod-kit's isDans is not stood in by these tests") },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        hold: async () => { throw new Error("mod-kit's hold is not stood in by these tests") },
        release: async () => { throw new Error("mod-kit's release is not stood in by these tests") },
        pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
        // #1205: the bottom of a login mod-kit raises; the room's own hook takes it in above this.
        login: async () => undefined,
        // #1205: mod-kit's one reader of the login file, as it reads: its fields, {} for none, null unreadable.
        account: async () => {
          const path = `${'/Users'}/x/.claude.json`
          try {
            if (!(await built.fs.exists(path))) return {}
            const o = (JSON.parse(await built.fs.read(path)) as { oauthAccount?: Record<string, unknown> }).oauthAccount
            const out: Record<string, string> = {}
            for (const k of ['accountUuid', 'organizationUuid', 'displayName', 'emailAddress', 'organizationName', 'organizationType']) {
              const v = o?.[k]
              if (typeof v === 'string') out[k] = v
            }
            return out
          } catch {
            return null
          }
        },
      }
      return { ...built, modkit }
    })
    // As mod-kit does since Claude Code 2.1.323 (#2903): while it draws a row, every other row is
    // left out of the stacked band.
    on('ui.render', { component: 'AbovePromptList' } as never, (async (_$: unknown, e: { props: { rows: readonly { plugin: string }[] } }, next: (e: unknown) => Promise<unknown>) => {
      const ours = e.props.rows.filter(r => r.plugin === 'mod-kit')
      return next(ours.length === 0 || ours.length === e.props.rows.length ? e : { ...e, props: { ...e.props, rows: ours } })
    }) as never)
    on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
      const rows = ((await $.state.get({ plugin: 'mod-kit', key: 'band' })) as { value?: Row[] }).value ?? []
      if (!rows.length) return next(e)
      const { Box, Button, Text } = $.ui.resolve(e)
      return (
        <Box flexDirection="column">
          {rows.flatMap(r =>
            r.lines.map((l, n) => (
              <Box key={`${r.id}${n}`} flexDirection="row">
                {l.map((p, i) =>
                  p.button ? <Button key={`${r.mod}:${p.button}`} label={p.label as string} onPress={press => void $.modkit.press({ element: press.element, surface: String(press.surface), how: 'click' })} /> : <Text key={String(i)} color={p.color}>{p.text}</Text>,
                )}
              </Box>
            )),
          )}
        </Box>
      )
    })
  },
}
// The readings repository the tests name. The world below answers GitHub for this one name only,
// and a test runs with no network or process of its own, so nothing here can reach the real one (L2).
const REPO = 'test-owner/readings'
const REPO_OPTION = { readingsRepo: REPO }
// Every test in this file runs the room on the test clock, so none of them judges real time, and the
// only real time limit any of them had was the runner's default of 5,000 ms. That is a fixed number,
// so it measured the machine (claude-config#1541, L290): on 2026-10-23 at 04:18 ET, ten copies of
// this mod's tests at once beside 72 busy loops and 30 process launching loops (load average 160 on
// 12 cores), the slow GitHub test below took 4,069 to 5,098 ms, 494 ms on a quiet Mac, and failed
// once with nothing broken; others in the file reached 3,171 ms. #1541 set two minutes for this
// file alone, and Dan kept it (2026-10-23); since #1577 that same two minutes is every mod's, held
// once in mod-kit's tests/hang-ceiling.ts, which `test` above comes from.
const withKit = { plugins: [modKit], options: REPO_OPTION }
// The manifest's defaults carry the proven Chrome route (#659), so a test of Switch with no route
// set up empties both commands itself, as somebody blanking the settings would.
const NO_ROUTE = { plugins: [modKit], options: { ...REPO_OPTION, logoutCommand: '', signedOutCheck: '' } }

// An older mod-kit, whose slot list has no 'room' (a Mac the sync has not yet brought up to date):
// it refuses the card, so the refusal path is exercised.
const modKitToday: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const slots = ['needs-a-look', 'compact', 'handoff', 'held', 'steps', 'message']
      const modkit = {
        bandRow: async (row: { slot: string }) => {
          if (!slots.includes(row.slot)) throw new Error(`a band row's slot "${row.slot}" is not one of ${slots.join(', ')}`)
        },
        clearBandRow: async () => undefined,
        // The kit's other members, which these tests never reach: each refuses by name if one ever is.
        blocked: async () => { throw new Error("mod-kit's blocked is not stood in by these tests") },
        card: async () => { throw new Error("mod-kit's card is not stood in by these tests") },
        commands: async () => { throw new Error("mod-kit's commands is not stood in by these tests") },
        writes: async () => { throw new Error("mod-kit's writes is not stood in by these tests") },
        git: async () => { throw new Error("mod-kit's git is not stood in by these tests") },
        pipeline: async () => { throw new Error("mod-kit's pipeline is not stood in by these tests") },
        workingTree: async () => { throw new Error("mod-kit's workingTree is not stood in by these tests") },
        repo: async () => { throw new Error("mod-kit's repo is not stood in by these tests") },
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        ghRepo: async () => { throw new Error("mod-kit's ghRepo is not stood in by these tests") },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        branch: async () => { throw new Error("mod-kit's branch is not stood in by these tests") },
        pane: async () => { throw new Error("mod-kit's pane is not stood in by these tests") },
        clearPane: async () => { throw new Error("mod-kit's clearPane is not stood in by these tests") },
        screen: async () => { throw new Error("mod-kit's screen is not stood in by these tests") },
        // #939: a press raised by the kit's Button below, and whether a click lands; every Button here is clickable.
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        isDans: async () => { throw new Error("mod-kit's isDans is not stood in by these tests") },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        hold: async () => { throw new Error("mod-kit's hold is not stood in by these tests") },
        release: async () => { throw new Error("mod-kit's release is not stood in by these tests") },
        pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
        // #1205: the bottom of a login mod-kit raises; the room's own hook takes it in above this.
        login: async () => undefined,
        // #1205: mod-kit's one reader of the login file, as it reads: its fields, {} for none, null unreadable.
        account: async () => {
          const path = `${'/Users'}/x/.claude.json`
          try {
            if (!(await built.fs.exists(path))) return {}
            const o = (JSON.parse(await built.fs.read(path)) as { oauthAccount?: Record<string, unknown> }).oauthAccount
            const out: Record<string, string> = {}
            for (const k of ['accountUuid', 'organizationUuid', 'displayName', 'emailAddress', 'organizationName', 'organizationType']) {
              const v = o?.[k]
              if (typeof v === 'string') out[k] = v
            }
            return out
          } catch {
            return null
          }
        },
      }
      return { ...built, modkit }
    })
  },
}

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
// Sunday 2026-10-04 12:00 UTC, 8 AM in New York.
const T0 = Date.UTC(2026, 9, 4, 12, 0)
const DAYLIGHT_TIME_ENDS = Date.UTC(2026, 10, 1, 6, 0)
const HOME = `${'/Users'}/x`
const LOGIN = `${HOME}/.claude.json`
// Files in the readings repository are kept beside the Mac's own files under this prefix, which no
// path on disk starts with, and are served only through the GitHub fake.
const GH = 'github:'
const OWN = `${GH}readings/Daniels-MacBook-Pro-2.json`
const OTHER = `${GH}readings/Dans-MacBook-Pro.json`
const NICKNAMES = `${HOME}/.claude/mods/account-room-nicknames.json`
const PANE = 'account-room-nickname'

const login = (account: string, email: string, organizationType?: unknown) => JSON.stringify({ oauthAccount: { accountUuid: account, organizationUuid: 'org-1', emailAddress: email, organizationName: 'Acme', displayName: 'Dan', ...(organizationType === undefined ? {} : { organizationType }) } })

type Run = { exitCode: number; stdout: string; stderr: string }
type World = {
  files: Record<string, string>
  usage: { kind: string; percentUsed: number; resetsAt?: string }[]
  /** The limits each of the next reads of the session's usage finds, in order, as replies landing between them would leave. */
  usageNext?: { kind: string; percentUsed: number; resetsAt?: string }[][]
  logout: Run
  check: Run
  authLogin: Run
  /** Holds the logout command until the test releases it, so the elapsed seconds can be watched. */
  logoutGate: Promise<void> | undefined
  /** GitHub cannot be reached: gh says it could not connect. */
  ghDown: boolean
  /** gh has no login on this Mac. */
  ghLoggedOut: boolean
  /** gh is not installed, or not on the path Claude Code runs with. */
  ghMissing: boolean
  /** gh's account cannot see the repository, so GitHub answers 404 for all of it. */
  ghNoAccess: boolean
  /** The account gh is logged in to. */
  ghLogin: string
  /** How many writes GitHub refuses next as stale, each as though another session had just written. */
  ghRefuse: number
  /** How long GitHub takes to answer, on the test clock. */
  ghDelayMs: number
  /** Holds every write to GitHub until the test releases it, so the card can be read meanwhile. */
  ghWriteGate: Promise<void> | undefined
  /** A write to GitHub, once released, fails to connect ('down') or the gh run itself throws ('throws'). */
  ghWriteFails: 'down' | 'throws' | undefined
  /** A lock left behind by a session that died, last touched this long before the start. */
  staleLockMs: number
  /** Reading the session's usage fails. */
  usageFails: boolean
  /** Writing a lock's ownership token fails. */
  tokenWriteFails: boolean
  /** Opening a pane fails. */
  openFails: boolean
  /** A pane opened unasked waits undrawn, as Claude Code does below 144 terminal columns. */
  openWaits: boolean
  // #939: the surface reports no clicks (Apple Terminal, the main screen), as mod-kit answers clickable there.
  noClicks?: true
  /** The reason Claude Code gives for a waiting pane. */
  openReason: string
  /** `claude auth login` cannot even be started. */
  authLoginThrows: boolean
  /** The signed out check cannot even be started. */
  checkThrows: boolean
  /** The time limit the signed out check was last run with. */
  checkTimeoutMs: number | undefined
  /** Reading this session's live reading back from the session's state fails. */
  liveReadFails: boolean
  /** The phase a reload left stored, answered to the next read of it. */
  phaseAfterReload?: unknown
  /** The session as an earlier build stored it, answered to every read of it from then on. */
  sessionStored?: unknown
  /** This session's reading as the builds before #3979 stored it, under the key they used. */
  liveStored?: unknown
  /** How long a read of the live reading takes to answer, on the test clock. */
  liveReadDelayMs?: number
  usageRead?: (argv: string[]) => Promise<Run>
}
const ok = (stdout = ''): Run => ({ exitCode: 0, stdout, stderr: '' })

// This Mac beneath the account room: files in memory, the host commands it runs, the clock, the
// session's rate limits, and Claude Code's own band beneath mod-kit's.
const world = (on: On, init: Partial<World> = {}) => {
  const w: World = { files: {}, usage: [], logout: ok(), check: ok('signed out\n'), authLogin: ok(), logoutGate: undefined, ghDown: false, ghLoggedOut: false, ghMissing: false, ghNoAccess: false, ghLogin: 'danwright32', ghRefuse: 0, ghDelayMs: 0, ghWriteGate: undefined, ghWriteFails: undefined, staleLockMs: 0, usageFails: false, tokenWriteFails: false, openFails: false, openWaits: false, authLoginThrows: false, checkThrows: false, checkTimeoutMs: undefined, liveReadFails: false, openReason: 'the terminal is 120 columns wide; a pane opened unasked needs 144', ...init }
  // Every gh command the mod ran, and each write it asked GitHub for with the sha it gave.
  const gh: string[][] = []
  const puts: { path: string; sha?: string }[] = []
  const toasts: string[] = []
  const logs: string[] = []
  // The lines that reach the transcript, as against the debug log.
  const transcript: string[] = []
  const runs: string[][] = []
  const opened: string[] = []
  const closed: string[] = []
  mock.env(on, { HOME, ...(init.noClicks ? { NO_CLICKS: "1" } : {}) })
  const clock = mock.clock(on, { now: T0 })
  // Folders that exist: made by mkdir -p, or holding a file.
  const dirs = new Set<string>()
  const hasDir = (d: string) => dirs.has(d) || Object.keys(w.files).some(f => f.startsWith(`${d}/`))
  const missing = (p: string) => Object.assign(new Error(`ENOENT: no such file, '${p}'`), { code: 'ENOENT' })
  on('fs.read', ($, e) => {
    if (!(e.path in w.files)) throw missing(e.path)
    return { value: w.files[e.path] as string }
  })
  on('fs.write', ($, e) => {
    if (w.tokenWriteFails && /write\.lock\//.test(e.path)) throw new Error('ENOSPC: no space left on device')
    w.files[e.path] = e.text
    return { value: undefined }
  })
  on('fs.exists', ($, e) => ({ value: e.path in w.files || Object.keys(w.files).some(f => f.startsWith(`${e.path}/`)) }) as never)
  on('fs.list', ($, e) => {
    const names = Object.keys(w.files)
      .filter(f => f.startsWith(`${e.path}/`) && !f.slice(e.path.length + 1).includes('/'))
      .map(f => f.slice(e.path.length + 1))
    if (!names.length) throw missing(e.path)
    return { value: names.map(name => ({ name, kind: 'file' as const, size: 1, mtimeMs: T0, isLink: false })) } as never
  })
  let lockHeld = w.staleLockMs > 0
  let lockTouched = T0 - w.staleLockMs
  // Another session takes the lock now and keeps it, as one writing behind a slow disk would.
  const holdLock = () => {
    lockHeld = true
    lockTouched = clock.now()
  }
  on('fs.stat', () => ({ value: { kind: 'dir', size: 0, mtimeMs: lockTouched } }) as never)
  on('state.get', async ($, e, next) => {
    const at = e as unknown as { plugin?: string; key?: string }
    // The session's state answering a moment late, as it can in a busy session: the value is read,
    // then arrives later, so two pieces of work reading the live reading at once both see it as it
    // was before either wrote.
    if (w.liveReadDelayMs && at.plugin === 'account-room' && at.key === 'reading') {
      const read = await next(e)
      await clock.sleep(w.liveReadDelayMs)
      return read
    }
    // The session's state answers nothing usable for the live reading.
    if (w.liveReadFails && at.plugin === 'account-room' && at.key === 'reading') return { value: undefined } as never
    if (w.sessionStored && at.plugin === 'account-room' && at.key === 'session') return { value: { value: w.sessionStored, version: 1 } } as never
    if (w.liveStored && at.plugin === 'account-room' && at.key === 'live') return { value: { value: w.liveStored, version: 1 } } as never
    // What a reload of the mod leaves: the next read of the stored phase answers this, though
    // nothing in the module instance now loaded is running a Switch.
    if (w.phaseAfterReload && at.plugin === 'account-room' && at.key === 'phase') {
      const value = w.phaseAfterReload
      w.phaseAfterReload = undefined
      return { value: { value, version: 1 } } as never
    }
    return next(e)
  })
  // GitHub's contents API as `gh api` answers it, shaped on the real answers measured against the
  // readings repository on 2026-10-05 (L52): the body on stdout and "gh: <message> (HTTP <code>)" on
  // stderr with exit 1 for a refusal, 422 for a write with no sha over a file that exists, 409 for a
  // stale sha, "This repository is empty." for a repository with no commit, and exit 4 with no login.
  let shaSeq = 0
  const shas: Record<string, string> = {}
  const shaOf = (p: string) => (shas[p] ??= `sha${++shaSeq}`)
  const refused = (status: number, text: string): Run => ({ exitCode: 1, stdout: JSON.stringify({ message: text, status: String(status) }), stderr: `gh: ${text} (HTTP ${status})\n` })
  const b64 = (s: string) => {
    let bin = ''
    for (const b of new TextEncoder().encode(s)) bin += String.fromCharCode(b)
    // GitHub wraps the content at 60 characters a line.
    return `${btoa(bin).replace(/.{60}/g, '$&\n')}\n`
  }
  const unb64 = (s: string) => new TextDecoder().decode(Uint8Array.from(atob(s.replace(/\s/g, '')), c => c.charCodeAt(0)))
  const github = async (args: string[], stdin: string | undefined): Promise<Run> => {
    gh.push(['gh', ...args])
    if (w.ghMissing) throw new Error('spawn gh ENOENT')
    if (w.ghDelayMs) await clock.sleep(w.ghDelayMs)
    if (w.ghLoggedOut) return { exitCode: 4, stdout: '', stderr: 'To get started with GitHub CLI, please run:  gh auth login\nAlternatively, populate the GH_TOKEN environment variable with a GitHub API authentication token.\n' }
    if (w.ghDown) return { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' }
    if (args[0] !== 'api') return { exitCode: 1, stdout: '', stderr: 'unexpected' }
    const method = args[1] === '-X' ? String(args[2]) : 'GET'
    const path = String(args[1] === '-X' ? args[3] : args[1])
    if (path === 'user') return ok(JSON.stringify({ login: w.ghLogin }))
    const base = `repos/${REPO}`
    if (w.ghNoAccess || (path !== base && !path.startsWith(`${base}/`))) return refused(404, 'Not Found')
    if (path === base) return ok(JSON.stringify({ full_name: REPO, private: true }))
    if (!path.startsWith(`${base}/contents/`)) return refused(404, 'Not Found')
    const p = decodeURIComponent(path.slice(`${base}/contents/`.length))
    const key = `${GH}${p}`
    const held = Object.keys(w.files).filter(f => f.startsWith(GH))
    if (method === 'GET') {
      if (key in w.files) return ok(JSON.stringify({ type: 'file', name: p.split('/').pop(), path: p, encoding: 'base64', content: b64(w.files[key] as string), sha: shaOf(p) }))
      const kids = held.filter(f => f.startsWith(`${key}/`) && !f.slice(key.length + 1).includes('/'))
      if (kids.length) return ok(JSON.stringify(kids.map(f => ({ type: 'file', name: f.slice(key.length + 1), path: f.slice(GH.length), sha: shaOf(f.slice(GH.length)) }))))
      return refused(404, held.length ? 'Not Found' : 'This repository is empty.')
    }
    if (method === 'PUT') {
      if (w.ghWriteGate) await w.ghWriteGate
      if (w.ghWriteFails === 'throws') throw new Error('gh was killed')
      if (w.ghWriteFails === 'down') return { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com\n' }
      const body = JSON.parse(stdin ?? '{}') as { content?: string; sha?: string }
      puts.push({ path: p, ...(body.sha ? { sha: body.sha } : {}) })
      if (w.ghRefuse > 0) {
        w.ghRefuse--
        // Another session wrote first: the file moves on, and this write's sha is stale.
        if (key in w.files) shas[p] = `sha${++shaSeq}`
        return refused(409, `${p} does not match ${body.sha ?? ''}`)
      }
      if (key in w.files && !body.sha) return refused(422, 'Invalid request.\n\n"sha" wasn\'t supplied.')
      if (key in w.files && body.sha !== shaOf(p)) return refused(409, `${p} does not match ${body.sha}`)
      w.files[key] = unb64(String(body.content))
      shas[p] = `sha${++shaSeq}`
      return ok(JSON.stringify({ content: { path: p, sha: shas[p] } }))
    }
    return { exitCode: 1, stdout: '', stderr: 'unexpected' }
  }
  on('process.run', async ($, e) => {
    runs.push([...e.argv])
    if (e.argv[0] === 'gh') {
      const g = await github(e.argv.slice(1), e.init?.stdin)
      return { value: { ...g, isStdoutTruncated: false, isStderrTruncated: false } }
    }
    if (e.argv[0] === '/bin/sh' && e.argv[2] === 'LOGOUT' && w.logoutGate) await w.logoutGate
    const [cmd, ...rest] = e.argv
    const r = (x: Run) => ({ value: { ...x, isStdoutTruncated: false, isStderrTruncated: false } })
    if (cmd === 'mkdir' && rest[0] !== '-p' && lockHeld) return r({ exitCode: 1, stdout: '', stderr: 'File exists' })
    if (cmd === 'mkdir' && rest[0] === '-p') {
      let d = String(rest[1])
      while (d && d !== '/') {
        dirs.add(d)
        d = d.slice(0, d.lastIndexOf('/'))
      }
      return r(ok())
    }
    if (cmd === 'mkdir' || cmd === 'rmdir') return r(ok())
    if (cmd === 'mv' && String(rest[rest.length - 2]).endsWith('write.lock')) {
      // Taking over a stale lock moves it aside; only one session's move can succeed.
      if (!lockHeld) return r({ exitCode: 1, stdout: '', stderr: 'No such file or directory' })
      lockHeld = false
      return r(ok())
    }
    if (cmd === 'mv') {
      const [a, b] = rest.filter(x => !x.startsWith('-'))
      if (!hasDir(String(b).slice(0, String(b).lastIndexOf('/')))) return r({ exitCode: 1, stdout: '', stderr: 'No such file or directory' })
      w.files[b as string] = w.files[a as string] as string
      delete w.files[a as string]
      return r(ok())
    }
    if (cmd === 'rm' && rest[0] === '-rf') return r(ok())
    if (cmd === 'rm') {
      const targets = rest.filter(x => !x.startsWith('-'))
      if (targets.some(f => !(f in w.files))) return r({ exitCode: 1, stdout: '', stderr: 'No such file or directory' })
      for (const f of targets) delete w.files[f]
      return r(ok())
    }
    if (cmd === 'python3' && String(rest[1]).endsWith('/usage-read.py')) return r(w.usageRead ? await w.usageRead([...e.argv]) : ok(JSON.stringify({ outcome: 'not-due', last: clock.now() })))
    if (cmd === 'scutil') return r(ok('Daniels-MacBook-Pro-2\n'))
    if (cmd === 'date') return r(ok((rest[0] === '-r' ? Number(rest[1]) * 1000 : clock.now()) >= DAYLIGHT_TIME_ENDS ? '-0500\n' : '-0400\n'))
    if (cmd === '/bin/sh' && rest[1] === 'LOGOUT') return r(w.logout)
    if (cmd === '/bin/sh' && rest[1] === 'CHECK') {
      w.checkTimeoutMs = e.init?.timeoutMs
      if (w.checkThrows) throw new Error('spawn /bin/sh EAGAIN')
      return r(w.check)
    }
    if (cmd === 'claude') {
      if (w.authLoginThrows) throw new Error('spawn claude ENOENT')
      return r(w.authLogin)
    }
    return r({ exitCode: 1, stdout: '', stderr: 'unexpected' })
  })
  on('session.id', () => ({ value: 's1' }) as never)
  on('session.usage', () => {
    if (w.usageFails) throw new Error('usage unavailable')
    const next = w.usageNext?.shift()
    if (next) w.usage = next
    return { value: { startedAt: T0, context: { window: 200_000 }, rateLimits: w.usage } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.measure', ($, e) => ({ changed: e.changed }) as never)
  // A turn's start and end and the rows a conversation keeps: how the mod hears a request go and
  // its reply arrive (#3979).
  on('turn.start', ($, e) => ({ turnId: e.turnId }) as never)
  on('turn.complete', ($, e) => ({ text: e.answer }) as never)
  on('session.append', ($, e, next) => next(e))
  current = w
  on('command.register', () => ({ value: undefined }) as never)
  on('ui.open', ($, e) => {
    if (w.openFails) throw new Error('no surface to open it on')
    opened.push(e.id)
    if (w.openWaits) return { value: { isPlaced: false, reason: w.openReason } } as never
    return { value: { isPlaced: true } } as never
  })
  on('ui.close', ($, e) => {
    closed.push(e.id)
    return { value: undefined } as never
  })
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    logs.push(String(e.text))
    if (e.to !== 'debug') transcript.push(String(e.text))
    return { value: undefined } as never
  })
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine band</Text>
  })
  return { w, toasts, logs, transcript, runs, opened, closed, clock, holdLock, gh, puts }
}

type Session = { session: { start: (e: never) => Promise<unknown>; measure: (e: never) => Promise<unknown> } }
type Settles = { settle: () => Promise<void> }
// The world of the test now running, so a reply can change the limits Claude Code holds.
let current: World | undefined
type Loop = { turn: { start: (e: never) => Promise<unknown>; complete: (e: never) => Promise<unknown> }; session: { append: (e: never) => Promise<unknown> } }
// A loop's steps as Claude Code raises them, main's unless a subagent's id is given: its turn
// starting (the first request goes out with it), a row stored (a block of a response, or a tool's
// result, after which the next request goes), and its turn ending.
const turnStart = async ($: unknown, clock: Settles, agentId?: string) => {
  await ($ as Loop).turn.start({ text: '', turnId: 't', ...(agentId ? { agentId } : {}) } as never)
  await clock.settle()
}
let rowCount = 0
const row = async ($: unknown, clock: Settles, door: 'response' | 'tool-result', agentId?: string) => {
  const message = door === 'response' ? { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: 'ok' }] } : { type: 'user', role: 'user', content: [{ type: 'text', text: 'ok' }] }
  await ($ as Loop).session.append({ door, origin: { kind: 'engine' }, uuid: `row-${++rowCount}`, message, ...(agentId ? { agentId } : {}) } as never)
  await clock.settle()
}
const turnEnd = async ($: unknown, clock: Settles, agentId?: string) => {
  await ($ as Loop).turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer', ...(agentId ? { agentId } : {}) } as never)
  await clock.settle()
}
/** The limits Claude Code holds from now on, as the reply to a request under way brings them. */
const holds = (rateLimits: unknown[]) => {
  ;(current as World).usage = rateLimits as World['usage']
}
const start = async ($: Session, clock: { settle: () => Promise<void> }, isInteractive = true) => {
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive } as never)
  await clock.settle()
}
const iso = (ms: number) => new Date(ms).toISOString()
const limits = (five: number, week: number, fiveReset = T0 + 3 * HOUR, weekReset = T0 + 4 * DAY) => [
  { kind: 'five_hour', percentUsed: five, resetsAt: iso(fiveReset) },
  { kind: 'seven_day', percentUsed: week, resetsAt: iso(weekReset) },
]
// One whole turn whose reply brings these limits: the request goes, a block of the reply is stored,
// and the turn ends, which is when the mod takes the figures in (#3979).
const measure = async ($: unknown, clock: Settles, rateLimits: unknown[], agentId?: string) => {
  await turnStart($, clock, agentId)
  holds(rateLimits)
  await row($, clock, 'response', agentId)
  await turnEnd($, clock, agentId)
}
// The same, with nothing waited for once the turn has ended, so a test can watch the reading work
// that follows against the clock.
const replyEnds = async ($: unknown, clock: Settles, rateLimits: unknown[]) => {
  await turnStart($, clock)
  holds(rateLimits)
  return ($ as Loop).turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer' } as never)
}

const band = { plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false, isWorking: false, maxRows: 20, bodyColumns: 120, scroll: { offset: 0, bodyRows: 20 }, view: {} } } as never
type Ui = {
  findAll: (q: { type: string }) => Promise<{ text: string; children: unknown[]; props: Record<string, unknown> }[]>
  find: (q: object) => Promise<{ props: Record<string, unknown> } | undefined>
  press: (t: object) => Promise<unknown>
  input: (t: object) => Promise<unknown>
  unmount: () => Promise<void>
}
const FABLE_UNREAD = "This account's Fable week has not been read yet"
const shown = async (ui: Ui) => (await ui.findAll({ type: 'Text' })).filter(t => t.children.every(c => typeof c === 'string')).map(t => t.text).join('')
const mountBand = async ($: { ui: { mount: (t: never) => Promise<unknown> } }) => (await $.ui.mount(band)) as Ui
const paneOn = (surface: 'terminal' | 'mobile') => ({ plugin: 'account-room', surface, component: 'Pane', requestId: PANE, props: { title: 'Nickname', isFocused: true, bodyColumns: 80, placement: 'inline', scroll: { offset: 0, bodyRows: 10 }, view: {} } }) as never
const pane = paneOn('terminal')
// The nickname dialog drawn on a surface. Mounted is typed over every surface, and mobile's has no
// input, so the terminal drawing is read through Ui, which names the acts these tests use.
const mountPane = async ($: { ui: { mount: (t: never) => Promise<unknown> } }, surface: 'terminal' | 'mobile' = 'terminal') => (await $.ui.mount(paneOn(surface))) as Ui

// Work, read 2 hours ago on the other Mac, with plenty of room.
const otherMac = async (fiveUsed = 12, weekUsed = 30) =>
  JSON.stringify({
    v: 2,
    mac: 'Dans-MacBook-Pro',
    accounts: {
      [await accountKey('acct-work', 'org-1')]: {
        email: 'work@example.com',
        org: 'Acme',
        seenAt: T0 - 2 * HOUR,
        reading: { takenAt: T0 - 2 * HOUR, five: { used: fiveUsed, resetsAt: Date.UTC(2026, 9, 4, 22, 40) }, week: { used: weekUsed, resetsAt: Date.UTC(2026, 9, 8, 13, 0) } },
      },
    },
  })
const named = async (names: Record<string, string | null>) => {
  const out: Record<string, string | null> = {}
  for (const [acct, n] of Object.entries(names)) out[await accountKey(acct, 'org-1')] = n
  return JSON.stringify({ v: 1, names: out })
}

// R25 (#3979): a figure is filed only under the account whose own reply reported it. A login made
// in another window changes the account between two replies of one session, and the limits held
// name neither.
test('when the login file comes to name another account, a reply is filed under neither, and the session moves to the account the file names (R25)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }) } })
  await start($, clock)
  await measure($, clock, limits(40, 50))
  const home = await accountKey('acct-home', 'org-1')
  const work = await accountKey('acct-work', 'org-1')
  expect((JSON.parse(w.files[OWN] as string) as { mac: string }).mac).toBe('Daniels-MacBook-Pro-2')
  expect(savedIn(w).accounts[home]?.email).toBe('home@example.com')
  expect(savedIn(w).accounts[home]?.reading?.five?.used).toBe(40)
  // Another window logs in to Work, and mod-kit has not raised it yet: this session's next request
  // may have gone out on either account. A minute on, so a figure filed under Home now would be
  // the later one and stand.
  await clock.advance(MIN)
  w.files[LOGIN] = login('acct-work', 'work@example.com')
  await measure($, clock, limits(10, 20))
  expect(savedIn(w).accounts[home]?.reading?.five?.used).toBe(40)
  expect(savedIn(w).accounts[work]?.reading).toBeUndefined()
  // The look found Work, so the session is on it from here, and the next reply is Work's own.
  await measure($, clock, limits(11, 20))
  expect(savedIn(w).accounts[work]?.reading?.five?.used).toBe(11)
  expect(savedIn(w).accounts[home]?.reading?.five?.used).toBe(40)
  // No account or org id is ever written, only the hashed key.
  expect(w.files[OWN]).not.toContain('acct-home')
})

test('a reply in the middle of a turn, after the login file changed, is filed under neither account (R25)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }) } })
  await start($, clock)
  await turnStart($, clock)
  holds(limits(40, 50))
  await row($, clock, 'response')
  // The next request goes a minute later, so a figure it brought would be the later one and stand.
  await clock.advance(MIN)
  await row($, clock, 'tool-result')
  const home = await accountKey('acct-home', 'org-1')
  // Taken in at the tool's result, before the turn is over.
  expect(savedIn(w).accounts[home]?.reading?.five?.used).toBe(40)
  w.files[LOGIN] = login('acct-work', 'work@example.com')
  holds(limits(10, 20))
  await row($, clock, 'response')
  await turnEnd($, clock)
  expect(savedIn(w).accounts[home]?.reading?.five?.used).toBe(40)
  expect(savedIn(w).accounts[await accountKey('acct-work', 'org-1')]?.reading).toBeUndefined()
})

test('a session whose first request is refused at its limit still shows the card (#3979)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  // The request goes and is refused: Claude Code holds the limits the refusal carried, no row of a
  // reply is stored, and the turn ends.
  await turnStart($, clock)
  holds(limits(100, 50))
  await ($ as unknown as Loop).turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't', reason: 'error' } as never)
  await clock.settle()
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  expect(savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading?.five?.used).toBe(100)
  await ui.unmount()
})

test('a first request cut off before any reply files nothing: the limits held were reported before it went (R25)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  // Held since before this session looked at its account: whose they are cannot be known.
  w.usage = limits(100, 50)
  await start($, clock)
  const ui = await mountBand($ as never)
  expect(await shown(ui)).toBe('engine band')
  await turnStart($, clock)
  await ($ as unknown as Loop).turn.complete({ answer: '', durationMs: 1, isAborted: true, turnId: 't', reason: 'aborted' } as never)
  await clock.settle()
  expect(await shown(ui)).toBe('engine band')
  expect(savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading).toBeUndefined()
  await ui.unmount()
})

test('a figure is dated by when its request went, and the same figures read again keep that time (R1)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const went = clock.now()
  await turnStart($, clock)
  // A long reply: the limits it carried were reported some time before the turn is over.
  await clock.advance(5 * MIN)
  holds(limits(40, 50))
  await row($, clock, 'response')
  await turnEnd($, clock)
  const first = (await owned(w))?.reading?.takenAt as number
  expect(first).toBeGreaterThanOrEqual(went)
  expect(first).toBeLessThan(went + 5 * MIN)
  // Two hours on, a reply reports the same figures: nothing moved, so nothing claims to be newer.
  await clock.advance(2 * HOUR)
  await measure($, clock, limits(40, 50))
  expect((await owned(w))?.reading?.takenAt).toBe(first)
})

test('a reading the build before kept for this session is never shown or saved (#3979)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, liveStored: { takenAt: T0, five: { used: 99, resetsAt: T0 + 3 * HOUR } } })
  await start($, clock)
  const ui = await mountBand($ as never)
  expect(await shown(ui)).toBe('engine band')
  // A reply with nothing new to say leaves it unshown and unsaved.
  await measure($, clock, [])
  expect(await shown(ui)).toBe('engine band')
  expect(savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading).toBeUndefined()
  await ui.unmount()
})

// A readings file as the builds before version 2 wrote it, with figures filed by the old rules.
const versionOne = async (mac: string, acct: string, email: string, fiveUsed: number) =>
  JSON.stringify({ v: 1, mac, accounts: { [await accountKey(acct, 'org-1')]: { email, org: 'Acme', seenAt: T0 - HOUR, reading: { takenAt: T0 - HOUR, five: { used: fiveUsed, resetsAt: T0 + 3 * HOUR }, week: { used: 30, resetsAt: T0 + 4 * DAY } } } } })

test("this Mac's version 1 file is rewritten once at a session's start without its figures, and not again (#3979)", withKit, async ($, on) => {
  const { w, clock, puts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }), [OWN]: await versionOne('Daniels-MacBook-Pro-2', 'acct-home', 'home@example.com', 99) } })
  await start($, clock)
  const saved = JSON.parse(w.files[OWN] as string) as { v: number; accounts: Record<string, { email: string; reading?: unknown }> }
  expect(saved.v).toBe(2)
  const home = await accountKey('acct-home', 'org-1')
  expect(saved.accounts[home]?.email).toBe('home@example.com')
  expect(saved.accounts[home]?.reading).toBeUndefined()
  expect(readingsPuts(puts)).toBe(1)
  // A second start finds version 2 and drops nothing more: a figure saved since is kept.
  await measure($, clock, limits(40, 50))
  await start($, clock)
  expect(readingsPuts(puts)).toBe(2)
  expect(savedIn(w).accounts[home]?.reading?.five?.used).toBe(40)
})

test("another Mac's version 1 figures never reach the card: its accounts are known, and unread (#3979)", withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await versionOne('Dans-MacBook-Pro', 'acct-work', 'work@example.com', 12) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toBe("This account is low. No other account has room  This account's 5 hour resets first, at 11 AM · Work has no reading yet and may have room" + FABLE_UNREAD)
  await ui.unmount()
})

// #1202: a /login in THIS session changes this session's account at once, and since #1235 so does a
// login made in another window, which mod-kit raises at this session's next prompt or re-read of the
// context; either way the record follows the raised login. mod-kit follows the /login and raises the account
// it landed on (#1205; its own tests cover when); here it is raised as mod-kit would, by a mod,
// since only a loaded mod can call $.modkit.
const raiser: { name: string; register: Register } = {
  name: 'raiser',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      await $.modkit.login({ account: JSON.parse(String((e as { command?: string }).command)) as never })
      return { deny: 'raised' }
    })
  },
}
const withRaiser = { plugins: [modKit, raiser], options: REPO_OPTION }
const raiseLogin = async ($: unknown, clock: { settle: () => Promise<void> }, account: Record<string, string> | null) => {
  // mod-kit raises what the login file holds, and the room looks at that file again before it
  // files a figure, so the file says the same: this account, or nothing readable.
  ;(current as World).files[LOGIN] = account === null ? '{"oauthAcc' : JSON.stringify({ oauthAccount: account })
  await ($ as { tool: { call: (e: never) => Promise<unknown> } }).tool.call({ tool: 'Bash', command: JSON.stringify(account) } as never)
  await clock.settle()
}
const acct = (id: string, email: string) => ({ accountUuid: id, organizationUuid: 'org-1', emailAddress: email, organizationName: 'Acme', displayName: 'Dan' })
type Saved = { accounts: Record<string, { email: string; reading?: { five?: { used: number }; week?: { used: number } } }> }
const savedIn = (w: { files: Record<string, string> }) => JSON.parse(w.files[OWN] as string) as Saved

test('a request that went before the account was seen to change is never filed, and one that went after it is (R25)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }) } })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  // A subagent's request is under way when the login is raised; its reply may be Home's.
  await turnStart($, clock, 'agent-1')
  await raiseLogin($, clock, acct('acct-work', 'work@example.com'))
  const home = await accountKey('acct-home', 'org-1')
  const work = await accountKey('acct-work', 'org-1')
  // The main turn goes after the change, but the subagent's old request can still land its limits.
  await measure($, clock, limits(60, 70))
  expect(savedIn(w).accounts[work]?.reading).toBeUndefined()
  holds(limits(61, 70))
  await row($, clock, 'response', 'agent-1')
  await turnEnd($, clock, 'agent-1')
  expect(savedIn(w).accounts[work]?.reading).toBeUndefined()
  expect(savedIn(w).accounts[home]?.reading).toBeUndefined()
  // Every request under way now went after the change.
  await measure($, clock, limits(62, 70))
  expect(savedIn(w).accounts[work]?.reading?.five?.used).toBe(62)
  expect(savedIn(w).accounts[home]?.reading).toBeUndefined()
})

test('after a login raised in this session, readings are saved under the account it logged in to, and the old one keeps its own (#1202)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }) } })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  await measure($, clock, limits(40, 50))
  await raiseLogin($, clock, acct('acct-work', 'work@example.com'))
  await measure($, clock, limits(10, 20))
  const saved = savedIn(w)
  expect(saved.accounts[await accountKey('acct-work', 'org-1')]?.reading?.five?.used).toBe(10)
  expect(saved.accounts[await accountKey('acct-home', 'org-1')]?.reading?.five?.used).toBe(40)
})

test('a login raised for the account the session is already on changes nothing (#1202)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  await measure($, clock, limits(40, 50))
  await raiseLogin($, clock, acct('acct-home', 'home@example.com'))
  await measure($, clock, limits(45, 55))
  expect(savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading?.five?.used).toBe(45)
})

test('a login raised with a login file that could not be read records nothing under the old account, until one names an account (#1202)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }) } })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  await raiseLogin($, clock, null)
  await measure($, clock, limits(10, 20))
  // The start recorded the account as seen; no reading may land under it once the account is unknown.
  expect(savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading).toBeUndefined()
  await raiseLogin($, clock, acct('acct-work', 'work@example.com'))
  await measure($, clock, limits(15, 25))
  const saved = savedIn(w)
  expect(saved.accounts[await accountKey('acct-work', 'org-1')]?.reading?.five?.used).toBe(15)
  expect(saved.accounts[await accountKey('acct-home', 'org-1')]?.reading).toBeUndefined()
})

test('a login raised unreadable, then naming the account the session was on, resumes recording under it (#1202)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  await raiseLogin($, clock, null)
  // The login was cancelled: the file reads again, naming the account the session was on.
  await raiseLogin($, clock, acct('acct-home', 'home@example.com'))
  await measure($, clock, limits(30, 40))
  expect(savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading?.five?.used).toBe(30)
})

test('a login raised once the session has ended moves nothing (#1202)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }) } })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('session.end', ($, e) => ({ sessionId: e.sessionId }) as never)
  await start($, clock)
  await ($ as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'exit' } as never)
  await clock.settle()
  await raiseLogin($, clock, acct('acct-work', 'work@example.com'))
  await measure($, clock, limits(10, 20))
  expect(savedIn(w).accounts[await accountKey('acct-work', 'org-1')]).toBeUndefined()
})

test('at 95% on the 5 hour limit the boxed card names the account with room; below it there is no card', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(94, 50))
  expect(await shown(ui)).toBe('engine band')
  await measure($, clock, limits(95, 50))
  expect(await shown(ui)).toBe('This account is low. Work has room   12% of 5 hour used · 30% of week used · as of 6 AM' + FABLE_UNREAD)
  expect((await ui.find({ type: 'Button', key: 'account-room:switch' }))?.props).toMatchObject({ label: 'Switch' })
  expect((await ui.find({ type: 'Button', key: 'account-room:dismiss' }))?.props).toMatchObject({ label: 'Dismiss' })
  // A later reply reports a lower figure in the same window: the limit was raised, or the window
  // reset early. The later figure stands, so the card goes (R4, #3979).
  await clock.advance(MIN)
  await measure($, clock, limits(3, 50))
  expect(await shown(ui)).toBe('engine band')
  await ui.unmount()
})

test('at 90% weekly with no other account able to help: the no room card, soonest reset and the unread account', withKit, async ($, on) => {
  const side = await accountKey('acct-side', 'org-1')
  const files = {
    [LOGIN]: login('acct-home', 'home@example.com'),
    [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work', 'acct-side': 'Side' }),
    [OTHER]: await otherMac(12, 95),
    [OWN]: JSON.stringify({ v: 1, mac: 'Daniels-MacBook-Pro-2', accounts: { [side]: { email: 'side@example.com', org: 'Acme', seenAt: T0 - DAY } } }),
  }
  const { clock } = world(on, { files })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(64, 91, Date.UTC(2026, 9, 4, 22, 40)))
  // Work shows 12% and 95% used: it has room, and no more of it than this account on the week.
  expect(await shown(ui)).toBe("This account is low. No other account has more room  This account's 5 hour resets first, at 6:40 PM · Side has no reading yet and may have room" + FABLE_UNREAD)
  await ui.unmount()
})

test("an unreadable other Mac's file is named as unavailable, never read as no readings", withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }), [OTHER]: '{"v":1,"mac":"Dans-MacB' } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain("Dans-MacBook-Pro's readings are unavailable: not readable JSON")
  await ui.unmount()
})

test("this Mac's own readings file that cannot be read is named, and never rewritten over the readings it holds (L105)", withKit, async ($, on) => {
  const { w, clock, transcript, puts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }), [OWN]: 'garbage' } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain("Daniels-MacBook-Pro-2's readings are unavailable: not readable JSON")
  expect(w.files[OWN]).toBe('garbage')
  expect(puts).toEqual([])
  expect(transcript.filter(l => /this Mac's readings file on GitHub could not be read \(not readable JSON/.test(l))).toHaveLength(1)
  await ui.unmount()
})

test('GitHub that cannot be reached is named on the card for every other Mac, never read as no readings, and the turn still ends (#750, L215)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  w.ghDown = true
  await expect(replyEnds($, clock, limits(96, 50))).resolves.toBeDefined()
  await clock.settle()
  const card = await shown(ui)
  expect(card).toMatch(/^This account is low\. No other account has room/)
  expect(card).toContain("The other Macs' readings are unavailable: gh api failed: error connecting to api.github.com")
  expect(card).toContain("Daniels-MacBook-Pro-2's readings could not be saved to GitHub: gh api failed: error connecting to api.github.com")
  await ui.unmount()
})

test('gh with no login, or logged in to an account that cannot see the repository, is said on the card exactly (#750)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) }, ghLoggedOut: true })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain("The other Macs' readings are unavailable: gh is not logged in to GitHub (gh auth login)")
  expect(await shown(ui)).toContain("Daniels-MacBook-Pro-2's readings could not be saved to GitHub: gh is not logged in to GitHub (gh auth login)")
  await ui.unmount()
})

test('an account gh uses that cannot see the repository is named, with the repository, on the card (#750)', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) }, ghNoAccess: true, ghLogin: 'dwright-pennie' })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain(`The other Macs' readings are unavailable: ${REPO} was not found, or gh's account dwright-pennie cannot see it`)
  expect(await shown(ui)).toContain(`Daniels-MacBook-Pro-2's readings could not be saved to GitHub: ${REPO} was not found, or gh's account dwright-pennie cannot see it`)
  await ui.unmount()
})

test('gh that cannot be run at all is said on the card, never as no readings (#750)', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) }, ghMissing: true })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  // The run's own failure follows; a hook of the test that throws reaches the mod as a call nothing
  // answered, so the exact words are the kit's.
  expect(await shown(ui)).toMatch(/The other Macs' readings are unavailable: gh could not be run: \S/)
  await ui.unmount()
})

test('a readings repository setting that is not owner/name is said on the card, and gh is never run with it (#750)', { plugins: [modKit], options: { readingsRepo: '../user' } }, async ($, on) => {
  const { clock, gh } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain(`The other Macs' readings are unavailable: the readingsRepo setting "../user" is not a repository's owner/name`)
  expect(await shown(ui)).toContain(`Daniels-MacBook-Pro-2's readings could not be saved to GitHub: the readingsRepo setting "../user" is not a repository's owner/name`)
  expect(gh).toEqual([])
  await ui.unmount()
})

test('an empty repository is no readings yet, not a fault: nothing is named unavailable, and the first write creates this Mac file (#750)', withKit, async ($, on) => {
  const { clock, w, puts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toBe("This account is low. No other account has room  This account's 5 hour resets first, at 11 AM" + FABLE_UNREAD)
  expect(puts[0]).toEqual({ path: 'readings/Daniels-MacBook-Pro-2.json' })
  expect(JSON.parse(w.files[OWN] as string).mac).toBe('Daniels-MacBook-Pro-2')
  await ui.unmount()
})

test('rate limits that cannot be read are said once in the transcript, not taken as nothing having changed (L215)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) }, usageFails: true })
  await start($, clock)
  await measure($, clock, limits(96, 50))
  await measure($, clock, limits(97, 50))
  expect(transcript.filter(l => /this session's rate limits could not be read, so its figures are not recorded: \S/.test(l))).toHaveLength(1)
})

const NOT_SHOWN = /^Account room: Claude Code handed this session a limit it does not show yet: /

test('a limit of a kind the card does not place is said once per session in the transcript, not once per reading (#4404)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const example = { kind: 'seven_day_example', percentUsed: 41.6, resetsAt: iso(T0 + 4 * DAY + HOUR) }
  await measure($, clock, [...limits(20, 30), example])
  await measure($, clock, [...limits(21, 31), { ...example, percentUsed: 44 }])
  expect(transcript.filter(l => NOT_SHOWN.test(l))).toEqual(['Account room: Claude Code handed this session a limit it does not show yet: seven_day_example, 42% used, resets Thu 9 AM.'])
})

test('a second kind the card does not place is said too, each once (#4404)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, [...limits(20, 30), { kind: 'seven_day_example', percentUsed: 10, resetsAt: iso(T0 + DAY) }])
  await measure($, clock, [...limits(21, 31), { kind: 'seven_day_example', percentUsed: 11, resetsAt: iso(T0 + DAY) }, { kind: 'spend_limit', percentUsed: 3 }])
  expect(transcript.filter(l => NOT_SHOWN.test(l))).toEqual([
    'Account room: Claude Code handed this session a limit it does not show yet: seven_day_example, 10% used, resets Mon 8 AM.',
    'Account room: Claude Code handed this session a limit it does not show yet: spend_limit, 3% used, with no reset time given.',
  ])
})

test('the 5 hour and week limits are placed exactly as before and say nothing, beside a limit the card does not place (#4404)', withKit, async ($, on) => {
  const { w, clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, [...limits(96, 50), { kind: 'seven_day_example', percentUsed: 99, resetsAt: iso(T0 + DAY) }])
  const reading = savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading
  expect(reading?.five).toEqual({ used: 96, resetsAt: T0 + 3 * HOUR })
  expect(reading?.week).toEqual({ used: 50, resetsAt: T0 + 4 * DAY })
  expect(reading && 'fable' in reading).toBe(false)
  // The card is raised by the 5 hour limit alone, as it was before; the other limit adds nothing to it.
  expect(await shown(ui)).toBe("This account is low. No other account has room  This account's 5 hour resets first, at 11 AM" + FABLE_UNREAD)
  expect(transcript.filter(l => NOT_SHOWN.test(l))).toEqual(['Account room: Claude Code handed this session a limit it does not show yet: seven_day_example, 99% used, resets Mon 8 AM.'])
  await ui.unmount()
})

test('a limit whose kind is not a string or whose share is not a finite number is skipped without a word, as before (#4404)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, [...limits(20, 30), { kind: 7, percentUsed: 10 }, { kind: 'seven_day_example', percentUsed: null }, { kind: 'spend_limit', percentUsed: 'ten' }])
  expect(transcript.filter(l => NOT_SHOWN.test(l))).toEqual([])
})

// The limits Claude Code holds as a session starts were reported before the session looked at which
// account it is on, so no figure is read from them (R25, #3979).
test('a session start files none of the limits Claude Code already holds, and shows no card from them (R25)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  w.usage = limits(97, 50)
  await start($, clock)
  const ui = await mountBand($ as never)
  expect(await shown(ui)).toBe('engine band')
  const home = await accountKey('acct-home', 'org-1')
  // The account is recorded as seen, with no figure.
  expect(savedIn(w).accounts[home]?.email).toBe('home@example.com')
  expect(savedIn(w).accounts[home]?.reading).toBeUndefined()
  await ui.unmount()
})

test('Dismiss hides the card for this session only: nothing shared is written, so other sessions still show it', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  const before = { ...w.files }
  delete before[OWN]
  await ui.press({ key: 'account-room:dismiss', plugin: 'mod-kit' })
  // The press is taken at once and its work done just after, outside a noun's 10 s (#939).
  await clock.settle()
  expect(await shown(ui)).toBe('engine band')
  await measure($, clock, limits(98, 50))
  expect(await shown(ui)).toBe('engine band')
  const after = { ...w.files }
  delete after[OWN]
  expect(after).toEqual(before)
  expect(JSON.stringify(w.files)).not.toMatch(/dismiss/i)
  await ui.unmount()
})

test('Switch shows its progress with elapsed seconds, and with no logout route set up it stops red, opening no sign in page', NO_ROUTE, async ($, on) => {
  const { clock, runs } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  // Every band the card was published in: the press's work runs on a timer (#939), so the progress
  // line and the red one it gives way to both land in one advance of the clock.
  const published: string[] = []
  on('state.set', async ($, e, next) => {
    const w = e as unknown as { plugin?: string; key?: string; value?: unknown }
    if (w.plugin === 'mod-kit' && w.key === 'band') published.push(JSON.stringify(w.value))
    return next(e)
  })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.advance(1)
  expect(published.some(b => b.includes('Switching to Work: signing claude.ai out in the browser\u2026 0s') && !b.includes('"button":"switch"'))).toBe(true)
  // Nothing was attempted, so the card says that, never that claude.ai was asked (#736).
  expect(await shown(ui)).toMatch(/^No sign out was attempted: no browser logout route is set up\. Nothing was changed\./)
  expect((await ui.find({ type: 'Text', text: 'No sign out was attempted: no browser logout route is set up. Nothing was changed.' }))?.props).toMatchObject({ color: 'error' })
  expect((await ui.find({ type: 'Button', key: 'account-room:retry' }))?.props).toMatchObject({ label: 'Try again' })
  expect(runs.some(r => r[0] === 'claude')).toBe(false)
  await ui.unmount()
})

const ROUTE = { options: { ...REPO_OPTION, logoutCommand: 'LOGOUT', signedOutCheck: 'CHECK' } }

test('Switch with a logout route: elapsed seconds tick, then the sign in page opens with the account email', { ...withKit, ...ROUTE }, async ($, on) => {
  // The logout is held until the test releases it, 25 seconds into the mocked clock.
  let release: () => void = () => undefined
  const logoutGate = new Promise<void>(r => (release = r))
  const { clock, runs } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, logoutGate })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.advance(25_000)
  expect(await shown(ui)).toMatch(/^Switching to Work: signing claude\.ai out in the browser\u2026 25s/)
  expect(runs.some(r => r[0] === 'claude')).toBe(false)
  release()
  await clock.settle()
  expect(runs.find(r => r[0] === 'claude')).toEqual(['claude', 'auth', 'login', '--email=work@example.com'])
  await ui.unmount()
})

test("Switch's elapsed seconds keep counting while a reading waits on a slow GitHub (#750)", { ...withKit, ...ROUTE }, async ($, on) => {
  let release: () => void = () => undefined
  const logoutGate = new Promise<void>(r => (release = r))
  const { clock, w, runs } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, logoutGate })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  // A new figure arrives and its write waits 30 seconds on GitHub.
  w.ghDelayMs = 30_000
  await measure($, clock, limits(98, 50))
  await clock.advance(3_000)
  expect(await shown(ui)).toMatch(/^Switching to Work: signing claude\.ai out in the browser… 3s/)
  release()
  await clock.advance(30_000)
  // The sign in step ran, and the slow write landed after it, with the newer figure.
  expect(runs.find(r => r[0] === 'claude')).toEqual(['claude', 'auth', 'login', '--email=work@example.com'])
  expect(JSON.parse(w.files[OWN] as string).accounts[await accountKey('acct-home', 'org-1')].reading.five.used).toBe(98)
  await ui.unmount()
})

test("Switch's elapsed seconds keep counting while the other Macs are read from a slow GitHub (second review of #757)", { ...withKit, ...ROUTE }, async ($, on) => {
  let release: () => void = () => undefined
  const logoutGate = new Promise<void>(r => (release = r))
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, logoutGate })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  // The minute a good read is kept passes BEFORE Switch is pressed (#1789): the held sign out is a
  // stand-in Claude Code cuts off at 10,000 ms of real time, which the test clock never moves, and
  // pressed first it was held through 64 seconds of ticks, measured on 2026-10-26 at 3.7 to 4.1 s
  // of real time at load 158
  // (the whole test 7.5 s at load 237). Pressed after, it is held through 3, 0.4 to 0.6 s.
  await clock.advance(61_000)
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  // Past the minute a good read is kept, the same figures arrive: nothing to write, but the other
  // Macs are read again, and GitHub takes 30 seconds to answer.
  w.ghDelayMs = 30_000
  await measure($, clock, limits(97, 50))
  await clock.advance(3_000)
  expect(await shown(ui)).toMatch(/^Switching to Work: signing claude\.ai out in the browser… 3s/)
  release()
  w.ghDelayMs = 0
  await clock.advance(30_000)
  await ui.unmount()
})

test('two readings arriving together each keep their own window in the live reading (second review of #757, L443)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  w.liveReadDelayMs = 10
  // One response reports only the 5 hour window, at 96%; the next only the weekly one, at 50%. The
  // two steps that find them, a tool's result and the turn's end, come one straight after the other.
  const five = limits(96, 50).filter(l => l.kind === 'five_hour')
  const week = limits(96, 50).filter(l => l.kind === 'seven_day')
  await turnStart($, clock)
  w.usageNext = [five, week]
  void ($ as unknown as Loop).session.append({ door: 'tool-result', origin: { kind: 'engine' }, uuid: 'together', message: { type: 'user', role: 'user', content: [{ type: 'text', text: 'ok' }] } } as never)
  void ($ as unknown as Loop).turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer' } as never)
  await clock.advance(1_000)
  // Both windows are kept, so the 5 hour figure still triggers the card.
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  await ui.unmount()
})

test('a logout whose check does not print signed out, or that fails, stops before the sign in page', { ...withKit, ...ROUTE }, async ($, on) => {
  const { w, clock, runs } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, check: ok('still signed in\n') })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(await shown(ui)).toMatch(/^claude\.ai didn't confirm the sign out/)
  w.check = ok('signed out\n')
  w.logout = { exitCode: 1, stdout: '', stderr: 'browser not running' }
  await ui.press({ key: 'account-room:retry', plugin: 'mod-kit' })
  await clock.settle()
  // The command failed before any check ran, so that is what the card says (#736).
  expect(await shown(ui)).toMatch(/^The browser logout command failed\. Nothing else was changed\./)
  expect(runs.some(r => r[0] === 'claude')).toBe(false)
  // A check that cannot even be started is not a page that declined to confirm.
  w.logout = ok()
  w.checkThrows = true
  await ui.press({ key: 'account-room:retry', plugin: 'mod-kit' })
  await clock.settle()
  expect(await shown(ui)).toMatch(/^The signed out check could not be run\. Nothing else was changed\./)
  expect(runs.some(r => r[0] === 'claude')).toBe(false)
  w.checkThrows = false
  // Try again with a working route goes on to the sign in page.
  w.logout = ok()
  await ui.press({ key: 'account-room:retry', plugin: 'mod-kit' })
  await clock.settle()
  expect(runs.filter(r => r[0] === 'claude')).toHaveLength(1)
  await ui.unmount()
})

test("the signed out check gets a minute, because Chrome saves a cookie's removal to disk late (#659)", { ...withKit, ...ROUTE }, async ($, on) => {
  // Proven on 2026-10-05: claude.ai's session cookie left Chrome's cookie file 31 seconds after
  // the logout, and Chrome writes cookie changes about every 30 seconds, so 30 was too short.
  const { w, clock, runs } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(runs.filter(r => r[0] === 'claude')).toHaveLength(1)
  expect(w.checkTimeoutMs).toBe(60_000)
  await ui.unmount()
})

test('a signed out check that could not read the browser says so, never that claude.ai did not confirm (#773, L11)', { ...withKit, ...ROUTE }, async ($, on) => {
  // Exit 2 is the check's "could not tell", as bin/chrome-signed-out.sh gives it when Chrome's last
  // used profile or its cookies cannot be read: no answer was read, so none is claimed.
  const { clock, runs, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, check: { exitCode: 2, stdout: "could not read Chrome's last used profile\n", stderr: '' } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(await shown(ui)).toMatch(/^The signed out check could not read the browser, so whether it signed out is unknown\. Nothing else was changed\./)
  expect(toasts).toContain("Switch stopped: the signed out check could not read the browser: could not read Chrome's last used profile")
  expect(runs.some(r => r[0] === 'claude')).toBe(false)
  await ui.unmount()
})

test('an exit 2 with nothing printed is not read as the browser being unreadable: a shell error exits 2 too (#773, L11)', { ...withKit, ...ROUTE }, async ($, on) => {
  // /bin/sh exits 2 for a syntax error in a hand set signedOutCheck. With no reason printed, nothing
  // was measured about the browser, so the stop says only that the sign out was not confirmed.
  const { clock, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, check: { exitCode: 2, stdout: '', stderr: 'sh: syntax error' } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(await shown(ui)).toMatch(/^claude\.ai didn't confirm the sign out\. Nothing else was changed\./)
  expect(toasts.some(t => t.includes('could not read the browser'))).toBe(false)
  await ui.unmount()
})

test("the card's first appearance never waits on this Mac's write to GitHub, and the write still lands (#758)", withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  // Every GitHub answer now takes 20 seconds. The low reading's write is one answer (this Mac's file
  // was read at start), and reading every Mac is two (the folder, then each file at once): the card
  // is up at 40 seconds, where waiting on the write first would put it at 60.
  w.ghDelayMs = 20_000
  await replyEnds($, clock, limits(97, 50))
  await clock.advance(45_000)
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  await clock.advance(30_000)
  expect(JSON.parse(w.files[OWN] as string).accounts[await accountKey('acct-home', 'org-1')].reading.five.used).toBe(97)
  await ui.unmount()
})

for (const fails of ['down', 'throws'] as const) {
  test(`a write to GitHub that ${fails === 'down' ? 'fails' : 'throws'} lands after the card is drawn, and the card is drawn again to say so (#758)`, withKit, async ($, on) => {
    const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
    await start($, clock)
    const ui = await mountBand($ as never)
    let release = () => {}
    w.ghWriteGate = new Promise<void>(r => { release = r })
    await replyEnds($, clock, limits(97, 50))
    await clock.settle()
    // Drawn while the write is still held: low, with no word yet about the save.
    expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
    expect(await shown(ui)).not.toContain('could not be saved to GitHub')
    w.ghWriteFails = fails
    release()
    await clock.settle()
    expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
    expect(await shown(ui)).toContain("Daniels-MacBook-Pro-2's readings could not be saved to GitHub")
    await ui.unmount()
  })
}

test('a weekly reset after the clocks change reads in the offset of that day', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  // No other account, so the card gives the soonest reset: this weekly one, Monday 2 November 14:00 UTC.
  await measure($, clock, [{ kind: 'seven_day', percentUsed: 95, resetsAt: iso(Date.UTC(2026, 10, 2, 14, 0)) }])
  expect(await shown(ui)).toContain("This account's week resets first, at Mon 9 AM")
  await ui.unmount()
})

test('a Switch stopped at the sign out says why in a toast, so Try again is not the only diagnosis (L148)', NO_ROUTE, async ($, on) => {
  const { clock, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.advance(1)
  expect(toasts).toEqual(['Switch stopped: no browser logout route is set up'])
  await ui.unmount()
})

test('an account with no recorded email is never signed in to blind: Switch refuses before the sign out', { ...withKit, ...ROUTE }, async ($, on) => {
  const work = await accountKey('acct-work', 'org-1')
  const other = JSON.parse(await otherMac()) as { accounts: Record<string, { email: string }> }
  ;(other.accounts[work] as { email: string }).email = ''
  const { clock, runs, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: JSON.stringify(other) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(toasts).toEqual(['Switch did not run: no email is recorded for Work, so its sign in page could not be filled in.'])
  expect(runs.some(r => r[0] === '/bin/sh' || r[0] === 'claude')).toBe(false)
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  await ui.unmount()
})

test('an email that is not a plain address is never handed to claude auth login', { ...withKit, ...ROUTE }, async ($, on) => {
  const work = await accountKey('acct-work', 'org-1')
  const other = JSON.parse(await otherMac()) as { accounts: Record<string, { email: string }> }
  ;(other.accounts[work] as { email: string }).email = '--console'
  const { clock, runs, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: JSON.stringify(other) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(toasts).toEqual(['Switch did not run: the email recorded for Work, "--console", is not an address its sign in page could be filled in with.'])
  expect(runs.some(r => r[0] === '/bin/sh' || r[0] === 'claude')).toBe(false)
  await ui.unmount()
})

test('a failed Switch does not outlive the low spell: when the account runs low again the card offers Switch afresh', NO_ROUTE, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.advance(1)
  expect(await shown(ui)).toMatch(/^No sign out was attempted/)
  // The window resets (a later reset time, #848), then runs low again in the new one.
  await measure($, clock, limits(5, 50, T0 + 8 * HOUR))
  await measure($, clock, limits(96, 50, T0 + 8 * HOUR))
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  await ui.unmount()
})

test('a Switch that fails part way says so in a toast, never as a silent stuck card (L73)', { ...withKit, ...ROUTE }, async ($, on) => {
  const { w, clock, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  // Once the sign out is confirmed, the sign in command cannot even be started. A disk going away
  // here no longer stops a Switch: the card names the folder it could not read (review of #670).
  w.authLoginThrows = true
  await clock.advance(1)
  expect(toasts.some(t => /^Switch did not finish: \S/.test(t))).toBe(true)
  await ui.unmount()
})

test('a sign in that does not finish says why, and the card comes back', { ...withKit, ...ROUTE }, async ($, on) => {
  const { clock, toasts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, authLogin: { exitCode: 1, stdout: '', stderr: 'Login cancelled' } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  await ui.press({ key: 'account-room:switch', plugin: 'mod-kit' })
  await clock.settle()
  expect(toasts).toEqual(['Switch did not finish: Login cancelled'])
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  await ui.unmount()
})

// #939: where a click cannot land (Apple Terminal, the main screen), Save and Skip would be buttons
// that do nothing, so they are not drawn; Enter and Esc, which the dialog names, still answer it.
test('where a click cannot land the nickname dialog draws no Save or Skip, and Enter still saves', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') }, noClicks: true })
  await start($, clock)
  const ui = await mountPane($)
  expect(await ui.find({ type: 'Button', key: 'save' })).toBeUndefined()
  expect(await ui.find({ type: 'Button', key: 'skip' })).toBeUndefined()
  expect(await shown(ui)).toMatch(/Enter to save/)
  await ui.input({ key: 'nickname', text: 'Work', kind: 'submit' })
  const names = JSON.parse(w.files[NICKNAMES] as string) as { names: Record<string, { name: string | null }> }
  expect(names.names[await accountKey('acct-work', 'org-1')]?.name).toBe('Work')
  await ui.unmount()
})

test('the first session on an account the mod has not seen asks once for a nickname, and Save keeps it', withKit, async ($, on) => {
  const { w, clock, opened, closed } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  expect(opened).toEqual([PANE])
  const ui = await mountPane($)
  expect(await shown(ui)).toContain('What should this account be called?')
  expect(await shown(ui)).toContain('work@example.com, Acme')
  expect((await ui.find({ type: 'Text', text: 'work@example.com, Acme' }))?.props).toMatchObject({ dimColor: true })
  await ui.input({ key: 'nickname', text: 'Work', kind: 'change' })
  await ui.press({ key: 'save' })
  const names = JSON.parse(w.files[NICKNAMES] as string) as { v: number; names: Record<string, { name: string | null; at: number }> }
  expect(names.v).toBe(2)
  expect(names.names[await accountKey('acct-work', 'org-1')]).toEqual({ name: 'Work', at: T0 })
  // Only the hashed key is written to the shared (public) payload, never the email.
  expect(w.files[NICKNAMES]).not.toContain('work@example.com')
  expect(closed).toEqual([PANE])
  await ui.unmount()
})

test('the nickname question names the plan beside the email and org, so a Team and a personal login on one email read apart (#1156)', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com', 'claude_team') } })
  await start($, clock)
  const ui = await mountPane($)
  expect((await ui.find({ type: 'Text', text: 'work@example.com, Acme, Team plan' }))?.props).toMatchObject({ dimColor: true })
  await ui.unmount()
})

test('a plan nobody has mapped is shown as it came; a login with none shows no plan (#1156)', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com', 'claude_free') } })
  await start($, clock)
  const ui = await mountPane($)
  expect(await shown(ui)).toContain('work@example.com, Acme, claude_free plan')
  await ui.unmount()
})

test('a login record with no organizationType shows no plan, never an unknown one (#1156)', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  const ui = await mountPane($)
  expect(await shown(ui)).toContain('work@example.com, Acme')
  expect(await shown(ui)).not.toContain('plan')
  await ui.unmount()
})

test("/accounts rename names the plan for this session's account only: another Mac's account has none recorded (#1156)", withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com', 'claude_max'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  type Cmd = { command: { run: (e: never) => Promise<{ text?: string }> } }
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename home' } as never)
  let ui = await mountPane($)
  expect(await shown(ui)).toContain('home@example.com, Acme, Max plan')
  await ui.unmount()
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename work' } as never)
  ui = await mountPane($)
  expect(await shown(ui)).toContain('work@example.com, Acme')
  expect(await shown(ui)).not.toContain('plan')
  await ui.unmount()
})

test('in a window too narrow to show the nickname question, the transcript says how to answer it now (live check, 2026-10-05)', withKit, async ($, on) => {
  const { clock, transcript, opened } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') }, openWaits: true })
  await start($, clock)
  // The question still waits, so widening the window shows it; nothing is said only to the debug log.
  expect(opened).toEqual([PANE])
  const said = transcript.filter(t => /^Account room: /.test(t))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain('work@example.com')
  expect(said[0]).toContain('/accounts rename')
  // Claude Code's own reason, as it gave it, and that the account has no nickname, which is known.
  expect(said[0]).toContain('the terminal is 120 columns wide; a pane opened unasked needs 144')
  expect(said[0]).toContain('has no nickname yet')
})

test('Enter in the field saves too; an empty name saves nothing and the dialog stays', withKit, async ($, on) => {
  const { w, clock, closed } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  const ui = await mountPane($)
  await ui.input({ key: 'nickname', text: '   ', kind: 'submit' })
  expect(w.files[NICKNAMES]).toBeUndefined()
  expect(closed).toEqual([])
  await ui.input({ key: 'nickname', text: ' Work ', kind: 'submit' })
  expect(JSON.parse(w.files[NICKNAMES] as string).names[await accountKey('acct-work', 'org-1')].name).toBe('Work')
  await ui.unmount()
})

test('Skip records that the ask was answered, so it is not asked again', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  const ui = await mountPane($)
  await ui.press({ key: 'skip' })
  expect(JSON.parse(w.files[NICKNAMES] as string).names).toEqual({ [await accountKey('acct-work', 'org-1')]: { name: null, at: T0 } })
  await ui.unmount()
})

const COPY = `${NICKNAMES}.conflict-Daniels-MacBook-Pro-2`
const STATE = `${HOME}/.claude/state/account-room`
// Read through the mod's own parser, which reads both versions of the file.
const nameIn = async (text: string | undefined, acct: string) => {
  const f = parseNicknames(text as string)
  if (typeof f === 'string') throw new Error(f)
  return f.names[await accountKey(acct, 'org-1')]?.name
}

test('a skip on one Mac never replaces a name given on the other: the copy the sync set aside is merged back (#747)', withKit, async ($, on) => {
  // What the live check of 2026-10-05 left: the sync applied the other Mac's skip and set this Mac's
  // name aside beside it as a conflict copy, both in the first build's format.
  const { w, clock, opened, transcript } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: await named({ 'acct-work': null }), [COPY]: await named({ 'acct-work': 'dwright (team)' }) } })
  await start($, clock)
  expect(await nameIn(w.files[NICKNAMES], 'acct-work')).toBe('dwright (team)')
  expect(opened).toEqual([])
  // The copy leaves the mirrored mods tree, kept whole in this Mac's own state folder (L5).
  expect(w.files[COPY]).toBeUndefined()
  const kept = Object.keys(w.files).filter(f => f.startsWith(`${STATE}/`) && f.includes('account-room-nicknames.json.conflict-Daniels-MacBook-Pro-2'))
  expect(kept).toHaveLength(1)
  expect(w.files[kept[0] as string]).toBe(await named({ 'acct-work': 'dwright (team)' }))
  expect(transcript.filter(t => /^Account room: merged the nicknames claude-sync set aside/.test(t))).toHaveLength(1)
})

test('the other way round: the name the sync applied stands, and the skip it set aside changes nothing (#747)', withKit, async ($, on) => {
  const work = await accountKey('acct-work', 'org-1')
  const main = `{\n  "v": 2,\n  "names": {\n    "${work}": {"name":"dwright (team)","at":${T0 - HOUR}}\n  }\n}\n`
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: main, [COPY]: JSON.stringify({ v: 2, names: { [work]: { name: null, at: T0 } } }) } })
  await start($, clock)
  expect(w.files[NICKNAMES]).toBe(main)
  expect(w.files[COPY]).toBeUndefined()
})

test('a Skip pressed after a name arrived from the other Mac keeps the name (#747)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  const ui = await mountPane($)
  // The sync delivers the other Mac's name while the question is open here.
  w.files[NICKNAMES] = await named({ 'acct-work': 'dwright (team)' })
  await ui.press({ key: 'skip' })
  expect(await nameIn(w.files[NICKNAMES], 'acct-work')).toBe('dwright (team)')
  await ui.unmount()
})

test('a conflict copy that cannot be read is named and left where it is, and nothing is merged from it (#747)', withKit, async ($, on) => {
  const { w, clock, transcript } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: await named({ 'acct-work': null }), [COPY]: '{"v":1,"na' } })
  await start($, clock)
  expect(w.files[COPY]).toBe('{"v":1,"na')
  expect(w.files[NICKNAMES]).toBe(await named({ 'acct-work': null }))
  expect(transcript.filter(t => /account-room-nicknames\.json\.conflict-Daniels-MacBook-Pro-2 could not be read: not readable JSON/.test(t))).toHaveLength(1)
})

test('an account already named, or already skipped, is not asked about; a session with no screen never asks', withKit, async ($, on) => {
  const { clock, opened } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: await named({ 'acct-work': null }) } })
  await start($, clock)
  expect(opened).toEqual([])
})

test('a session with no screen records readings but never asks or draws', withKit, async ($, on) => {
  const { w, clock, opened } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [OTHER]: await otherMac() } })
  await start($, clock, false)
  await measure($, clock, limits(97, 50))
  expect(opened).toEqual([])
  expect(JSON.parse(w.files[OWN] as string).accounts[await accountKey('acct-work', 'org-1')].reading.five.used).toBe(97)
})

test('/accounts rename opens the dialog for this account, or for the one named, and Save renames it', withKit, async ($, on) => {
  const { w, clock, opened } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  type Cmd = { command: { run: (e: never) => Promise<{ text?: string }> } }
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename' } as never)
  expect(opened).toEqual([PANE])
  let ui = await mountPane($)
  expect(await shown(ui)).toContain('home@example.com, Acme')
  await ui.input({ key: 'nickname', text: 'Personal', kind: 'submit' })
  await ui.unmount()
  expect(JSON.parse(w.files[NICKNAMES] as string).names[await accountKey('acct-home', 'org-1')].name).toBe('Personal')
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename work' } as never)
  ui = await mountPane($)
  expect(await shown(ui)).toContain('work@example.com, Acme')
  await ui.input({ key: 'nickname', text: 'Job', kind: 'submit' })
  await ui.unmount()
  const names = JSON.parse(w.files[NICKNAMES] as string).names
  expect(names[await accountKey('acct-work', 'org-1')].name).toBe('Job')
  expect(names[await accountKey('acct-home', 'org-1')].name).toBe('Personal')
  // A name that matches no account says so, and opens nothing.
  const out = await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename nobody' } as never)
  expect(out.text).toBe('No account is called "nobody". Name one by its nickname or email.')
})

test('/accounts rename <name> with GitHub unreadable names the read that failed, not only that nothing matched (#758, L11)', withKit, async ($, on) => {
  const { w, clock, opened } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  type Cmd = { command: { run: (e: never) => Promise<{ text?: string }> } }
  w.ghDown = true
  const out = await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename work' } as never)
  expect(out.text).toMatch(/^No account that could be read is called "work"\. The other Macs' accounts could not be listed: gh api failed: error connecting to api\.github\.com/)
  expect(opened).toEqual([])
  // This session's own account is still found by name with GitHub down.
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename home' } as never)
  expect(opened).toEqual([PANE])
})

test('a nickname typed as an email address is refused with why, nothing is written, and the dialog stays (#758)', withKit, async ($, on) => {
  const { w, clock, closed, toasts } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  const ui = await mountPane($)
  await ui.input({ key: 'nickname', text: 'work@example.com', kind: 'submit' })
  expect(w.files[NICKNAMES]).toBeUndefined()
  expect(closed).toEqual([])
  expect(toasts).toContain('The nickname could not be saved: it looks like an email address, and the nicknames file is published in a public repository. Use a name instead.')
  await ui.input({ key: 'nickname', text: 'Work', kind: 'submit' })
  expect(JSON.parse(w.files[NICKNAMES] as string).names[await accountKey('acct-work', 'org-1')].name).toBe('Work')
  await ui.unmount()
})

test('on the mobile app, which draws no text field, the dialog says where to type the name and Skip still answers (#758)', withKit, async ($, on) => {
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  const ui = await mountPane($, 'mobile')
  expect(await shown(ui)).toContain('Type the name in the terminal or the desktop app.')
  expect(await ui.find({ key: 'save' })).toBeUndefined()
  await ui.press({ key: 'skip' })
  expect(JSON.parse(w.files[NICKNAMES] as string).names).toEqual({ [await accountKey('acct-work', 'org-1')]: { name: null, at: T0 } })
  await ui.unmount()
})

test('a nicknames file that cannot be read is named, and is never overwritten by a save', withKit, async ($, on) => {
  const { w, clock, logs, opened } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: '{"v":1,"names":{"x":' } })
  await start($, clock)
  // Unreadable is not the same as never seen: no ask, which would overwrite the file on Save.
  expect(opened).toEqual([])
  expect(logs.some(l => /nicknames could not be read/.test(l))).toBe(true)
  expect(w.files[NICKNAMES]).toBe('{"v":1,"names":{"x":')
})

// A nickname saved in the dialog: the write that holds this Mac's lock, now that readings are
// guarded by GitHub's own sha check rather than a lock held across the network (#750).
const saveNickname = async ($: { ui: { mount: (t: never) => Promise<unknown> } }, text: string) => {
  const ui = await mountPane($)
  await ui.input({ key: 'nickname', text, kind: 'submit' })
  await ui.unmount()
}

test('a lock left by a session that died is moved aside, never deleted from under another session', withKit, async ($, on) => {
  const { w, clock, runs } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') }, staleLockMs: 60_000 })
  await start($, clock)
  await saveNickname($ as never, 'Work')
  const takeover = runs.find(r => r[0] === 'mv' && String(r[r.length - 2]).endsWith('write.lock'))
  expect(takeover?.[takeover.length - 1]).toMatch(/write\.lock\.stale\./)
  expect(runs.some(r => r[0] === 'rmdir' && String(r[r.length - 1]).endsWith('write.lock') && runs.indexOf(r) < runs.indexOf(takeover as string[]))).toBe(false)
  expect(await nameIn(w.files[NICKNAMES], 'acct-work')).toBe('Work')
  // The moved aside lock still holds the dead session's token, so it is removed whole.
  expect(runs.some(r => r[0] === 'rm' && r[1] === '-rf' && r[2] === takeover?.[takeover.length - 1])).toBe(true)
})

test('a session releases only a lock it still owns: its own token is removed first, then the lock', withKit, async ($, on) => {
  const { clock, runs } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  await saveNickname($ as never, 'Work')
  const rm = runs.findIndex(r => r[0] === 'rm' && /write\.lock\/[0-9a-f-]+$/.test(String(r[r.length - 1])))
  const rmdir = runs.findIndex(r => r[0] === 'rmdir' && String(r[r.length - 1]).endsWith('write.lock'))
  expect(rm).toBeGreaterThan(-1)
  expect(rmdir).toBeGreaterThan(rm)
})

test('the nicknames are written whole from a temp file kept in the per Mac state folder, never in the synced mods folder', withKit, async ($, on) => {
  const { clock, runs } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') } })
  await start($, clock)
  await saveNickname($ as never, 'Work')
  const moves = runs.filter(r => r[0] === 'mv' && !String(r[r.length - 2]).endsWith('write.lock'))
  expect(moves.length).toBeGreaterThan(0)
  for (const r of moves) expect(String(r[r.length - 2]).startsWith(`${HOME}/.claude/state/account-room/`)).toBe(true)
})

test('a lock whose token cannot be written is let go at once, not held until it goes stale', withKit, async ($, on) => {
  const { clock, runs, toasts } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') }, tokenWriteFails: true })
  await start($, clock)
  await saveNickname($ as never, 'Work')
  expect(runs.some(r => r[0] === 'rmdir' && String(r[r.length - 1]).endsWith('write.lock'))).toBe(true)
  expect(toasts.some(t => /^The nickname could not be saved: \S/.test(t))).toBe(true)
})

test('a card the band refuses is said once, in the transcript, not only in the debug log (L551)', { plugins: [modKitToday], options: REPO_OPTION }, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, limits(96, 50))
  await measure($, clock, limits(97, 50))
  const refused = transcript.filter(l => /the band refused the card, so it is not shown: a band row's slot "room"/.test(l))
  expect(refused).toHaveLength(1)
})

test("a session start that fails after this Mac's write began still says the write's own failure, and the card carries it (L73, L515)", withKit, async ($, on) => {
  // The nickname dialog cannot open, so the start fails after the write to GitHub was started; the
  // write's failure must still be said, never left unawaited. A start reads no figure (#3979), so
  // the card that carries it comes with the first reply that finds the account low.
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [OTHER]: await otherMac() }, openFails: true, ghWriteFails: 'down' })
  await start($, clock)
  await clock.settle()
  expect(transcript.filter(l => /this session's account could not be set up: \S/.test(l))).toHaveLength(1)
  expect(transcript.filter(l => /readings could not be saved to GitHub/.test(l))).toHaveLength(1)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  expect(await shown(ui)).toContain("Daniels-MacBook-Pro-2's readings could not be saved to GitHub")
  await ui.unmount()
})

test('a failure in the work deferred past session start is said in the transcript, never dropped (L73)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com') }, openFails: true })
  await start($, clock)
  expect(transcript.filter(l => /this session's account could not be set up: \S/.test(l))).toHaveLength(1)
})

test("when this Mac's file cannot be read from GitHub, nothing is written over it (L105)", withKit, async ($, on) => {
  const { w, clock, puts } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: await named({ 'acct-work': 'Work' }), [OWN]: JSON.stringify({ v: 1, mac: 'Daniels-MacBook-Pro-2', accounts: {} }) } })
  w.ghDown = true
  await start($, clock)
  await measure($, clock, limits(10, 10))
  expect(puts).toEqual([])
  expect(w.files[OWN]).toBe(JSON.stringify({ v: 1, mac: 'Daniels-MacBook-Pro-2', accounts: {} }))
})

test('readings that cannot be saved are said once in the transcript, not on every reading', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-work', 'work@example.com'), [NICKNAMES]: await named({ 'acct-work': 'Work' }) }, ghDown: true })
  await start($, clock)
  await measure($, clock, limits(10, 10))
  await measure($, clock, limits(20, 10))
  expect(transcript.filter(l => l.startsWith(`Account room: readings could not be saved to GitHub (${REPO}): gh api failed: error connecting to api.github.com`))).toHaveLength(1)
})

const owned = async (w: World) => (JSON.parse(w.files[OWN] as string) as { accounts: Record<string, { reading?: { takenAt: number; five?: { used: number; takenAt?: number } } }> }).accounts[await accountKey('acct-home', 'org-1')]
const readingsPuts = (puts: { path: string }[]) => puts.filter(p => p.path === 'readings/Daniels-MacBook-Pro-2.json').length

test("repeated identical measurements write this Mac's file once, and make no GitHub call at all after it (#750)", withKit, async ($, on) => {
  const { clock, w, puts, gh } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, limits(40, 50))
  const writes = readingsPuts(puts)
  const calls = gh.length
  expect((await owned(w))?.reading?.five?.used).toBe(40)
  await clock.advance(MIN)
  await measure($, clock, limits(40, 50))
  await clock.advance(MIN)
  await measure($, clock, limits(40, 50))
  expect(readingsPuts(puts)).toBe(writes)
  expect(gh.length).toBe(calls)
})

test('a figure that moved is written, and one the card cannot show yet is not (#750)', withKit, async ($, on) => {
  const { clock, w, puts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, limits(40, 50))
  const writes = readingsPuts(puts)
  // 40% used either way: the card reads the same, so nothing is sent.
  await measure($, clock, limits(40.3, 50))
  expect(readingsPuts(puts)).toBe(writes)
  await measure($, clock, limits(41, 50))
  expect(readingsPuts(puts)).toBe(writes + 1)
  expect((await owned(w))?.reading?.five?.used).toBe(41)
  // A reset that moved is a figure that moved.
  await measure($, clock, limits(41, 50, T0 + 5 * HOUR))
  expect(readingsPuts(puts)).toBe(writes + 2)
})

test('a quiet stretch past 10 minutes writes the newest reading, so the other Mac can tell this one is alive (#750)', withKit, async ($, on) => {
  const { clock, w, puts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, limits(40, 50))
  const writes = readingsPuts(puts)
  // Each reply moves the figure by less than the card can show. The same figure again would be no
  // newer reading at all: it keeps the time it was first read (R1, #3979).
  await clock.advance(10 * MIN)
  await measure($, clock, limits(40.2, 50))
  expect(readingsPuts(puts)).toBe(writes)
  await clock.advance(1_000)
  await measure($, clock, limits(40.4, 50))
  expect(readingsPuts(puts)).toBe(writes + 1)
  expect((await owned(w))?.reading?.takenAt).toBe(T0 + 10 * MIN + 1_000)
})

test('a write GitHub refuses as stale is read again and merged, and never sent without the sha (#750)', withKit, async ($, on) => {
  const { clock, w, puts } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  await measure($, clock, limits(40, 50))
  const before = puts.length
  w.ghRefuse = 1
  await measure($, clock, limits(45, 50))
  const tries = puts.slice(before)
  expect(tries).toHaveLength(2)
  expect(tries.every(t => typeof t.sha === 'string')).toBe(true)
  expect(tries[0]?.sha).not.toBe(tries[1]?.sha)
  expect((await owned(w))?.reading?.five?.used).toBe(45)
})

test('a write refused every time is said on the card for this Mac and once in the transcript (#750, L215)', withKit, async ($, on) => {
  const { clock, w, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(40, 50))
  w.ghRefuse = 99
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain("Daniels-MacBook-Pro-2's readings could not be saved to GitHub: GitHub refused the write 3 times as stale")
  expect(transcript.filter(t => /^Account room: readings could not be saved to GitHub/.test(t))).toHaveLength(1)
  // The next write that lands takes the line off the card.
  w.ghRefuse = 0
  await measure($, clock, limits(97, 50))
  expect(await shown(ui)).not.toContain('could not be saved to GitHub')
  await ui.unmount()
})

test("another Mac's readings come from the repository, and an org beyond ASCII survives the trip both ways (#750)", withKit, async ($, on) => {
  const work = await accountKey('acct-work', 'org-1')
  const other = JSON.parse(await otherMac()) as { accounts: Record<string, { org: string }> }
  ;(other.accounts[work] as { org: string }).org = 'Café 家'
  const cafe = JSON.stringify({ oauthAccount: { accountUuid: 'acct-home', organizationUuid: 'org-1', emailAddress: 'home@example.com', organizationName: 'Café 家' } })
  const { clock, w } = world(on, { files: { [LOGIN]: cafe, [NICKNAMES]: await named({ 'acct-home': 'Home' }), [OTHER]: JSON.stringify(other) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  expect(await shown(ui)).toMatch(/^This account is low\. work@example\.com \(Café 家\) has room/)
  expect(JSON.parse(w.files[OWN] as string).accounts[await accountKey('acct-home', 'org-1')].org).toBe('Café 家')
  await ui.unmount()
})

test('a GitHub failure is not kept: once gh works again, the next measurement reads the other Macs (#750, review of #757)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, ghLoggedOut: true })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).toContain('gh is not logged in to GitHub')
  // Dan logs gh in; well inside the minute a good read is kept, the next measurement asks again.
  w.ghLoggedOut = false
  await measure($, clock, limits(97, 50))
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  expect(await shown(ui)).not.toContain('gh is not logged in')
  await ui.unmount()
})

test('a save failure leaves the card once GitHub holds this Mac figures again, even with nothing new to write (#750)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  w.ghRefuse = 99
  await measure($, clock, limits(97, 50))
  expect(await shown(ui)).toContain('could not be saved to GitHub')
  // GitHub takes writes again, and the figure is back to what it already holds: nothing to send,
  // and nothing unsaved either.
  w.ghRefuse = 0
  await measure($, clock, limits(96, 50))
  expect(await shown(ui)).not.toContain('could not be saved to GitHub')
  await ui.unmount()
})

test('a session stored by the build before #750, with an iCloud folder and no repository, still reads and writes the repository (review of #757, L1013)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  // What a hot reload can leave in the session's state: the earlier build's shape.
  const home = await accountKey('acct-home', 'org-1')
  w.sessionStored = { id: home, email: 'home@example.com', org: 'Acme', isInteractive: true, home: HOME, mac: 'Daniels-MacBook-Pro-2', folder: `${HOME}/Library/Mobile Documents/com~apple~CloudDocs/account-room` }
  await measure($, clock, limits(97, 50))
  expect(await shown(ui)).toMatch(/^This account is low\. Work has room/)
  expect(await shown(ui)).not.toContain('readingsRepo')
  expect(JSON.parse(w.files[OWN] as string).accounts[home].reading.five.used).toBe(97)
  await ui.unmount()
})

test('while the card shows, the other Macs are read from GitHub at most once a minute (#750)', withKit, async ($, on) => {
  const { clock, gh } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const listings = () => gh.filter(a => a[2] === `repos/${REPO}/contents/readings`).length
  await measure($, clock, limits(96, 50))
  await measure($, clock, limits(97, 50))
  await clock.advance(30_000)
  await measure($, clock, limits(98, 50))
  expect(listings()).toBe(1)
  await clock.advance(31_000)
  await measure($, clock, limits(99, 50))
  expect(listings()).toBe(2)
})

test('with no Claude login (an API key session) the mod does nothing and says why in the debug log', withKit, async ($, on) => {
  const { w, clock, logs, opened } = world(on, { files: { [LOGIN]: JSON.stringify({}) } })
  await start($, clock)
  await measure($, clock, limits(99, 99))
  expect(opened).toEqual([])
  expect(w.files[OWN]).toBeUndefined()
  expect(logs.some(l => /no Claude account/.test(l))).toBe(true)
})

test('a reload that cut Switch off mid sign out says so: nothing was checked (#736)', withKit, async ($, on) => {
  const { clock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(97, 50))
  // What a reload leaves: the stored phase says the sign out step was under way, and nothing in this
  // module instance is running it.
  w.phaseAfterReload = { kind: 'working', step: 'logout', since: T0 }
  await measure($, clock, limits(98, 50))
  expect(w.phaseAfterReload).toBeUndefined()
  expect(await shown(ui)).toMatch(/^A reload cut Switch off before the sign out was confirmed\. Nothing else was changed\./)
  await ui.unmount()
})

test("a turn's steps are never held up by the reading work: a held lock or a slow GitHub delays nothing (#736)", withKit, async ($, on) => {
  const { clock, holdLock, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  // Another session holds the write lock and keeps it, and GitHub takes 20 seconds to answer.
  holdLock()
  w.ghDelayMs = 20_000
  let answered = 0
  const heard = () => answered++
  void ($ as unknown as Loop).turn.start({ text: '', turnId: 't' } as never).then(heard)
  await clock.settle()
  holds(limits(40, 50))
  void ($ as unknown as Loop).session.append({ door: 'response', origin: { kind: 'engine' }, uuid: 'held-up', message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: 'ok' }] } } as never).then(heard)
  void ($ as unknown as Loop).turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer' } as never).then(heard)
  await clock.settle()
  expect(answered).toBe(3)
})

test('reading work that fails after the measurement has gone on is said once, never dropped (#736, L73)', withKit, async ($, on) => {
  const { clock, transcript, w } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home' }) } })
  await start($, clock)
  w.liveReadFails = true
  await measure($, clock, limits(40, 50))
  await measure($, clock, limits(41, 50))
  expect(transcript.filter(t => /^Account room: a rate limit reading could not be taken in: \S/.test(t))).toHaveLength(1)
})

test('the waiting question line falls back on what is known: no reason, no email (#736)', withKit, async ($, on) => {
  const noEmail = JSON.stringify({ oauthAccount: { accountUuid: 'acct-work', organizationUuid: 'org-1', emailAddress: '', organizationName: 'Acme' } })
  const { clock, transcript } = world(on, { files: { [LOGIN]: noEmail }, openWaits: true, openReason: '' })
  await start($, clock)
  const said = transcript.filter(t => /^Account room: /.test(t))
  expect(said).toEqual(['Account room: the Acme account has no nickname yet, and the question is waiting to be shown (Claude Code has not placed it). Run /accounts rename to answer it now.'])
})

test('a waiting question is said once per account, so a later ask for another one is not silenced (#736)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named({ 'acct-home': 'Home', 'acct-work': 'Work' }), [OTHER]: await otherMac() }, openWaits: true })
  await start($, clock)
  type Cmd = { command: { run: (e: never) => Promise<{ text?: string }> } }
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename' } as never)
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename work' } as never)
  await ($ as unknown as Cmd).command.run({ command: 'accounts', args: 'rename work' } as never)
  const said = transcript.filter(t => /^Account room: The nickname question for /.test(t))
  expect(said.map(t => /for (\S+)/.exec(t)?.[1])).toEqual(['home@example.com', 'work@example.com'])
})

// Accounts hidden on this Mac (#4052): the card asks the one function every surface asks.

const HIDDEN = `${HOME}/.claude/state/account-room/hidden-accounts.json`
const hiding = async (...accounts: string[]) => `${JSON.stringify({ v: 1, hidden: await Promise.all(accounts.map(a => accountKey(a, 'org-1'))) })}\n`
// Two other accounts with room, Work with more of it than Side on both limits.
const workAndSide = async () => {
  const at = (five: number, week: number) => ({ takenAt: T0 - 2 * HOUR, five: { used: five, resetsAt: Date.UTC(2026, 9, 4, 22, 40) }, week: { used: week, resetsAt: Date.UTC(2026, 9, 8, 13, 0) } })
  return JSON.stringify({
    v: 2,
    mac: 'Dans-MacBook-Pro',
    accounts: {
      [await accountKey('acct-work', 'org-1')]: { email: 'work@example.com', org: 'Acme', seenAt: T0 - 2 * HOUR, reading: at(12, 30) },
      [await accountKey('acct-side', 'org-1')]: { email: 'side@example.com', org: 'Acme', seenAt: T0 - 2 * HOUR, reading: at(20, 40) },
    },
  })
}
const THREE_NAMED = { 'acct-home': 'Home', 'acct-work': 'Work', 'acct-side': 'Side' }

test('with no account hidden the card suggests the account with the most room', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), [OTHER]: await workAndSide() } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(95, 50))
  expect(await shown(ui)).toContain('This account is low. Work has room')
  await ui.unmount()
})

test('R80: the card never suggests a deleted account, and still suggests one that is not deleted and has room', withKit, async ($, on) => {
  const note = JSON.stringify({ v: 1, mac: 'Dans-MacBook-Pro', deleted: { [await accountKey('acct-work', 'org-1')]: T0 - HOUR } })
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), [OTHER]: await workAndSide(), [`${GH}readings/.deleted-Dans-MacBook-Pro.json`]: note } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(95, 50))
  expect(await shown(ui)).toContain('This account is low. Side has room')
  expect(await shown(ui)).not.toContain('Work')
  await ui.unmount()
})

test('the card never suggests an account hidden on this Mac, and still suggests one that is shown and has room (R64)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), [OTHER]: await workAndSide(), [HIDDEN]: await hiding('acct-work') } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(95, 50))
  expect(await shown(ui)).toContain('This account is low. Side has room   20% of 5 hour used · 40% of week used')
  expect(await shown(ui)).not.toContain('Work')
  expect(transcript.filter(l => /hidden/.test(l))).toEqual([])
  await ui.unmount()
})

test('with every other account hidden the card says no other account has room and names none of them (R64)', withKit, async ($, on) => {
  const { clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), [OTHER]: await workAndSide(), [HIDDEN]: await hiding('acct-work', 'acct-side') } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(95, 50))
  const text = await shown(ui)
  expect(text).toContain("This account is low. No other account has room  This account's 5 hour resets first")
  expect(text).not.toContain('Work')
  expect(text).not.toContain('Side')
  await ui.unmount()
})

test('a hidden accounts file that cannot be read is said once in the transcript, and no account is taken as hidden (L215)', withKit, async ($, on) => {
  const { clock, transcript } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), [OTHER]: await workAndSide(), [HIDDEN]: '{"v":1,"hidden":["0a1b' } })
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(95, 50))
  expect(await shown(ui)).toContain('This account is low. Work has room')
  await clock.advance(MIN)
  await measure($, clock, limits(96, 50))
  expect(transcript.filter(l => l.includes(`Account room: this Mac's hidden accounts could not be read (${HIDDEN}): not readable JSON`) && l.endsWith('so no account is left off the card'))).toHaveLength(1)
  await ui.unmount()
})

test('an account hidden on this Mac is recorded exactly as before, and reading the hidden accounts writes nothing (R61, R63)', withKit, async ($, on) => {
  const hidden = await hiding('acct-home', 'acct-work')
  const { w, clock } = world(on, { files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), [OTHER]: await workAndSide(), [HIDDEN]: hidden } })
  const before = Object.keys(w.files).sort()
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(95, 50))
  // The session's own account is hidden, and its figures are saved as any account's are.
  expect((await owned(w))?.reading).toMatchObject({ five: { used: 95 }, week: { used: 50 } })
  // The card of the account in use still shows.
  expect(await shown(ui)).toContain('This account is low.')
  // Nothing was written but this Mac's readings, and nothing sent to GitHub says which accounts are hidden.
  expect(Object.keys(w.files).sort()).toEqual([...before, OWN].sort())
  expect(w.files[HIDDEN]).toBe(hidden)
  expect(w.files[OWN]).not.toContain('hidden')
  await ui.unmount()
})

type Reads = { at: number[]; finish: (() => void)[] }
const usageReport = (fable: number | undefined, resetsAt = T0 + 3 * DAY) =>
  JSON.stringify({
    type: 'assistant',
    usage_report: {
      rate_limits: {
        limits: [
          { kind: 'session', percent: 1, resets_at: iso(T0 + HOUR), scope: null },
          { kind: 'weekly_all', percent: 2, resets_at: iso(resetsAt), scope: null },
          ...(fable === undefined ? [] : [{ kind: 'weekly_scoped', percent: fable, resets_at: iso(resetsAt), scope: { model: { display_name: 'Fable' }, surface: null } }]),
        ],
      },
    },
  })
const usageReader = (w: World, answer: () => { code: number; stdout: string; stderr?: string }, isHeld = false): Reads => {
  const reads: Reads = { at: [], finish: [] }
  w.usageRead = async argv => {
    const given = (flag: string) => String(argv[argv.indexOf(flag) + 1])
    const started = `${given('--base')}.started`
    const now = Number(given('--now'))
    const last = Number(w.files[started] ?? NaN)
    if (Math.abs(now - last) < Number(given('--every'))) return ok(JSON.stringify({ outcome: 'not-due', last }))
    w.files[started] = String(now)
    reads.at.push(now)
    if (isHeld) await new Promise<void>(done => reads.finish.push(done))
    return ok(JSON.stringify({ outcome: 'ran', stderr: '', ...answer() }))
  }
  return reads
}
const atHome = async (more: Record<string, string> = {}) => ({ files: { [LOGIN]: login('acct-home', 'home@example.com'), [NICKNAMES]: await named(THREE_NAMED), ...more } })
const fableOf = (w: World, id: string) => (savedIn(w).accounts[id]?.reading as { fable?: unknown } | undefined)?.fable

test('while a session works the Fable week is read at its first step and then at most once in 30 minutes, and never while it is idle (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(27) }))
  await start($, clock)
  expect(reads.at).toEqual([])
  await turnStart($, clock)
  expect(reads.at).toEqual([T0])
  await clock.advance(29 * MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toEqual([T0])
  await clock.advance(MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toEqual([T0, T0 + 30 * MIN])
  await turnEnd($, clock)
  await clock.advance(5 * HOUR)
  expect(reads.at).toHaveLength(2)
  await turnEnd($, clock)
  expect(reads.at).toHaveLength(2)
})

test('the Fable figure is filed under the account it was read for, dated by when the read started, with no other limit of the report (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  usageReader(w, () => ({ code: 0, stdout: usageReport(27) }))
  await start($, clock)
  await turnStart($, clock)
  const home = await accountKey('acct-home', 'org-1')
  expect(savedIn(w).accounts[home]?.reading).toEqual({ takenAt: T0, fable: { used: 27, resetsAt: T0 + 3 * DAY } } as never)
})

test('a sign in that changes during a read throws that read away: neither account gets the figure, and the new one is read for itself (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(91) }), true)
  await start($, clock)
  await turnStart($, clock)
  expect(reads.at).toHaveLength(1)
  w.files[LOGIN] = login('acct-work', 'work@example.com')
  reads.finish[0]?.()
  await clock.settle()
  const home = await accountKey('acct-home', 'org-1')
  const work = await accountKey('acct-work', 'org-1')
  expect(fableOf(w, home)).toBeUndefined()
  expect(fableOf(w, work)).toBeUndefined()
  await row($, clock, 'tool-result')
  expect(reads.at).toHaveLength(2)
  reads.finish[1]?.()
  await clock.settle()
  expect(fableOf(w, work)).toEqual({ used: 91, resetsAt: T0 + 3 * DAY })
  expect(fableOf(w, home)).toBeUndefined()
})

test('a sign in that changes to another account and back during a read throws that read away too (#4404)', withRaiser, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(91) }), true)
  await start($, clock)
  await turnStart($, clock)
  await raiseLogin($, clock, acct('acct-work', 'work@example.com'))
  await raiseLogin($, clock, acct('acct-home', 'home@example.com'))
  reads.finish[0]?.()
  await clock.settle()
  expect(fableOf(w, await accountKey('acct-home', 'org-1'))).toBeUndefined()
  expect(fableOf(w, await accountKey('acct-work', 'org-1'))).toBeUndefined()
})

test('a read under way holds up no step of the turn, and the 5 hour and week figures are filed meanwhile (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(40) }), true)
  await start($, clock)
  await measure($, clock, limits(60, 50))
  await clock.advance(MIN)
  await measure($, clock, limits(61, 50))
  expect(reads.at).toHaveLength(1)
  expect((await owned(w))?.reading).toMatchObject({ five: { used: 61 }, week: { used: 50 } })
  expect(fableOf(w, await accountKey('acct-home', 'org-1'))).toBeUndefined()
  reads.finish[0]?.()
  await clock.settle()
  expect((await owned(w))?.reading).toMatchObject({ takenAt: T0, five: { used: 61 }, week: { used: 50 }, fable: { used: 40 } })
})

test('a read that fails files nothing, is said once in the transcript and never in a toast, and is tried again 30 minutes on (#4404)', withKit, async ($, on) => {
  const { w, clock, transcript, toasts } = world(on, await atHome())
  let answer = { code: 124, stdout: '' }
  const reads = usageReader(w, () => answer)
  const said = () => transcript.filter(t => t.startsWith('Account room: the Fable week could not be read'))
  await start($, clock)
  await turnStart($, clock)
  await clock.advance(29 * MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toHaveLength(1)
  await clock.advance(MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toHaveLength(2)
  expect(said()).toEqual(['Account room: the Fable week could not be read, so its figure is not updated: Claude Code did not answer within 3 minutes. It is read again after 30 minutes.'])
  expect(toasts).toEqual([])
  expect(fableOf(w, await accountKey('acct-home', 'org-1'))).toBeUndefined()
  answer = { code: 0, stdout: usageReport(40) }
  await clock.advance(30 * MIN)
  await row($, clock, 'tool-result')
  expect(fableOf(w, await accountKey('acct-home', 'org-1'))).toMatchObject({ used: 40 })
  answer = { code: 1, stdout: '' }
  await clock.advance(30 * MIN)
  await row($, clock, 'tool-result')
  expect(said()).toHaveLength(2)
  expect(fableOf(w, await accountKey('acct-home', 'org-1'))).toMatchObject({ used: 40 })
})

test('a read that cannot even be started is still not tried again for 30 minutes (#4404)', withKit, async ($, on) => {
  const { w, clock, runs } = world(on, await atHome())
  w.usageRead = async () => {
    throw new Error('spawn python3 ENOENT')
  }
  const tries = () => runs.filter(r => r[0] === 'python3').length
  await start($, clock)
  await turnStart($, clock)
  expect(tries()).toBe(1)
  await clock.advance(20 * MIN)
  await row($, clock, 'tool-result')
  expect(tries()).toBe(1)
  await clock.advance(10 * MIN)
  await row($, clock, 'tool-result')
  expect(tries()).toBe(2)
})

const fableFile = async (end: 'started' | 'json') => `${HOME}/.claude/state/account-room/fable-week-${await accountKey('acct-home', 'org-1')}.${end}`
const fableRowOf = async (ui: Ui) => (await ui.findAll({ type: 'Text' })).find(t => /^This account: |^This account's Fable week (?!resets first)/.test(t.text))

const fableFailures = (transcript: string[]) => transcript.filter(t => t.startsWith('Account room: the Fable week could not be read'))

test('after a login to another account, that account\'s failed Fable read is said too (#4404)', withRaiser, async ($, on) => {
  const { w, clock, transcript } = world(on, await atHome())
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const reads = usageReader(w, () => ({ code: 124, stdout: '' }))
  await start($, clock)
  await turnStart($, clock)
  expect(fableFailures(transcript)).toHaveLength(1)
  await raiseLogin($, clock, acct('acct-work', 'work@example.com'))
  await row($, clock, 'tool-result')
  expect(reads.at).toHaveLength(2)
  expect(fableFailures(transcript)).toHaveLength(2)
  await clock.advance(30 * MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toHaveLength(3)
  expect(fableFailures(transcript)).toHaveLength(2)
})

test('a failed Fable read is said again once a read in another session has worked since (#4404)', withKit, async ($, on) => {
  const { w, clock, transcript } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 124, stdout: '' }))
  await start($, clock)
  await turnStart($, clock)
  expect(fableFailures(transcript)).toHaveLength(1)
  const other = T0 + 30 * MIN
  await clock.advance(31 * MIN)
  w.files[await fableFile('started')] = String(other)
  w.files[await fableFile('json')] = JSON.stringify({ v: 1, startedAt: other, read: { used: 41, resetsAt: T0 + DAY, at: other } })
  await clock.advance(29 * MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toEqual([T0, T0 + 60 * MIN])
  expect(fableFailures(transcript)).toHaveLength(2)
})

const UNREAD_LOGIN = '{"oauthAcc'
const loginLines = (logs: string[]) => logs.filter(l => l.includes('~/.claude.json could not be read, so '))

test('a login file that cannot be read before a Fable read is logged as the usage report never asked for (#4404)', withKit, async ($, on) => {
  const { w, clock, logs } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(40) }))
  await start($, clock)
  w.files[LOGIN] = UNREAD_LOGIN
  await turnStart($, clock)
  expect(reads.at).toEqual([])
  expect(loginLines(logs)).toEqual(['account-room: ~/.claude.json could not be read, so the usage report was not asked for'])
})

test('a login file that cannot be read after a Fable read is logged as that report left out (#4404)', withKit, async ($, on) => {
  const { w, clock, logs } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(40) }), true)
  await start($, clock)
  await turnStart($, clock)
  w.files[LOGIN] = UNREAD_LOGIN
  reads.finish[0]?.()
  await clock.settle()
  expect(loginLines(logs)).toEqual(['account-room: ~/.claude.json could not be read, so what the usage report answered was not used'])
})

test('a login file that cannot be read when a rate limit reading comes is logged as that reading not recorded (#4404)', withKit, async ($, on) => {
  const { w, clock, logs } = world(on, await atHome())
  usageReader(w, () => ({ code: 0, stdout: usageReport(40) }))
  await start($, clock)
  await turnStart($, clock)
  w.files[LOGIN] = UNREAD_LOGIN
  await measure($, clock, limits(60, 50))
  expect(loginLines(logs)).toEqual(['account-room: ~/.claude.json could not be read, so a rate limit reading was not recorded'])
})

test('a session that finds the Fable week read 10 minutes ago by another reads it 30 minutes after that read (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(1) }))
  await start($, clock)
  w.files[await fableFile('started')] = String(T0 - 10 * MIN)
  await turnStart($, clock)
  await clock.advance(19 * MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toEqual([])
  await clock.advance(MIN)
  await row($, clock, 'tool-result')
  expect(reads.at).toEqual([T0 + 20 * MIN])
})

test('a Fable week at 90% raises the card with its row amber, and one at 89% raises none (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  let used = 89
  usageReader(w, () => ({ code: 0, stdout: usageReport(used) }))
  await start($, clock)
  const ui = await mountBand($ as never)
  await turnStart($, clock)
  expect(await shown(ui)).not.toContain('This account is low')
  used = 90
  await clock.advance(30 * MIN)
  await row($, clock, 'tool-result')
  expect(await shown(ui)).toContain('This account is low.')
  const drawn = await fableRowOf(ui)
  expect(drawn?.text).toBe('This account: 90% of Fable week used · as of 8:30 AM')
  expect(drawn?.props.color).toBe('warning')
  await ui.unmount()
})

test('a first read under way counts its seconds on the card, and gives way to the figure (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(40) }), true)
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect(reads.at).toHaveLength(1)
  await clock.advance(12_000)
  expect((await fableRowOf(ui))?.text).toBe("This account's Fable week is being read for the first time… 12s")
  reads.finish[0]?.()
  await clock.settle()
  expect((await fableRowOf(ui))?.text).toBe('This account: 40% of Fable week used · as of 8 AM')
  await ui.unmount()
})

test('a read that fails says why on the card, and one that cannot be started says so too (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  usageReader(w, () => ({ code: 124, stdout: '' }))
  await start($, clock)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect((await fableRowOf(ui))?.text).toBe("This account's Fable week could not be read at 8 AM: Claude Code did not answer within 3 minutes · tried again from 8:30 AM")
  w.usageRead = async () => {
    throw new Error('spawn python3 ENOENT')
  }
  await clock.advance(30 * MIN)
  await row($, clock, 'tool-result')
  expect((await fableRowOf(ui))?.text).toContain("This account's Fable week could not be read at 8:30 AM: the usage report could not be asked for: ")
  await ui.unmount()
})

test('a session raises its own card from the figure another session read, and reads and files nothing (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(1) }))
  await start($, clock)
  w.files[await fableFile('started')] = String(T0 - 10 * MIN)
  w.files[await fableFile('json')] = JSON.stringify({ v: 1, startedAt: T0 - 10 * MIN, read: { used: 93, resetsAt: T0 + DAY, at: T0 - 10 * MIN } })
  const ui = await mountBand($ as never)
  await turnStart($, clock)
  expect((await fableRowOf(ui))?.text).toBe('This account: 93% of Fable week used · as of 7:50 AM')
  expect(reads.at).toEqual([])
  expect(fableOf(w, await accountKey('acct-home', 'org-1'))).toBeUndefined()
  await ui.unmount()
})

test('a first read another session never finished turns into one that was cut off, with nobody pressing anything (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  usageReader(w, () => ({ code: 0, stdout: usageReport(1) }))
  await start($, clock)
  w.files[await fableFile('started')] = String(T0 - 1000)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  expect((await fableRowOf(ui))?.text).toBe("This account's Fable week is being read for the first time… 1s")
  await clock.advance(5 * MIN)
  expect((await fableRowOf(ui))?.text).toBe("This account's Fable week could not be read at 7:59 AM: the read was cut off before it finished · tried again from 8:29 AM")
  await ui.unmount()
})

test('a figure another session is still reading arrives on this card when that read ends (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  usageReader(w, () => ({ code: 0, stdout: usageReport(1) }))
  await start($, clock)
  w.files[await fableFile('started')] = String(T0 - 1000)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50))
  w.files[await fableFile('json')] = JSON.stringify({ v: 1, startedAt: T0 - 1000, read: { used: 41, resetsAt: T0 + DAY, at: T0 - 1000 } })
  await clock.advance(2000)
  expect((await fableRowOf(ui))?.text).toBe('This account: 41% of Fable week used · as of 7:59 AM')
  await ui.unmount()
})

test('a failed read keeps the figure read before it, said as old and never as the figure now (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  let isWorking = true
  usageReader(w, () => (isWorking ? { code: 0, stdout: usageReport(40) } : { code: 1, stdout: '', stderr: 'no network' }))
  await start($, clock)
  const ui = await mountBand($ as never)
  await turnStart($, clock)
  isWorking = false
  await clock.advance(2 * HOUR)
  await measure($, clock, limits(96, 50))
  expect((await fableRowOf(ui))?.text).toBe("This account's Fable week was last read at 8 AM, 40% used then · could not be read at 10 AM: Claude Code exited 1: no network · tried again from 10:30 AM")
  expect(JSON.parse(w.files[await fableFile('json')] as string)).toMatchObject({ failed: 'Claude Code exited 1: no network', read: { used: 40, at: T0 } })
  await ui.unmount()
})

test('a read thrown away because the sign in changed is kept as one that failed, under the account it was read for (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(91) }), true)
  await start($, clock)
  await turnStart($, clock)
  w.files[LOGIN] = login('acct-work', 'work@example.com')
  reads.finish[0]?.()
  await clock.settle()
  expect(JSON.parse(w.files[await fableFile('json')] as string)).toEqual({ v: 1, startedAt: T0, failed: 'this account could not be confirmed as still signed in after it' })
})

test('every time the Fable row gives reads in the offset in force then, on either side of a clock change (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  await start($, clock)
  await clock.advance(DAYLIGHT_TIME_ENDS + 5 * MIN - T0)
  const ui = await mountBand($ as never)
  const failedAt = DAYLIGHT_TIME_ENDS - 20 * MIN
  w.files[await fableFile('started')] = String(failedAt)
  w.files[await fableFile('json')] = JSON.stringify({ v: 1, startedAt: failedAt, read: { used: 93, resetsAt: DAYLIGHT_TIME_ENDS + DAY, at: failedAt - 30 * MIN }, failed: 'no network' })
  await turnStart($, clock)
  expect((await fableRowOf(ui))?.text).toBe("This account's Fable week was last read at 1:10 AM, 93% used then · could not be read at 1:40 AM: no network · tried again from 1:10 AM")
  await ui.unmount()
})

test('a Fable week read again with the same figure is saved with its new time, though the 5 hour and week were saved a minute before (#4404)', withKit, async ($, on) => {
  const { w, clock, puts } = world(on, await atHome())
  usageReader(w, () => ({ code: 0, stdout: usageReport(27) }))
  await start($, clock)
  await turnStart($, clock)
  await clock.advance(29 * MIN)
  await measure($, clock, limits(40, 50))
  const writes = readingsPuts(puts)
  await clock.advance(MIN)
  await row($, clock, 'tool-result')
  expect(readingsPuts(puts)).toBe(writes + 1)
  const saved = savedIn(w).accounts[await accountKey('acct-home', 'org-1')]?.reading as { takenAt: number; fable: { takenAt?: number } }
  expect(saved.fable.takenAt ?? saved.takenAt).toBe(T0 + 30 * MIN)
})

const workReadAt = async (takenAt: number, resetsAt: number) =>
  JSON.stringify({
    v: 2,
    mac: 'Dans-MacBook-Pro',
    accounts: { [await accountKey('acct-work', 'org-1')]: { email: 'work@example.com', org: 'Acme', seenAt: takenAt, reading: { takenAt, five: { used: 12, resetsAt }, week: { used: 30, resetsAt } } } },
  })

test('the time the offered account was read, and the time an account was last seen, read in the offset in force then, on either side of a clock change (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome({ [OTHER]: await workReadAt(DAYLIGHT_TIME_ENDS - 20 * MIN, DAYLIGHT_TIME_ENDS + DAY) }))
  await start($, clock)
  await clock.advance(DAYLIGHT_TIME_ENDS + 5 * MIN - T0)
  const ui = await mountBand($ as never)
  await measure($, clock, limits(96, 50, DAYLIGHT_TIME_ENDS + 2 * HOUR, DAYLIGHT_TIME_ENDS + DAY))
  expect(await shown(ui)).toContain('12% of 5 hour used · 30% of week used · as of 1:40 AM')
  w.files[OTHER] = await workReadAt(DAYLIGHT_TIME_ENDS - 9 * DAY, DAYLIGHT_TIME_ENDS - 8 * DAY)
  await clock.advance(2 * MIN)
  await measure($, clock, limits(97, 50, DAYLIGHT_TIME_ENDS + 2 * HOUR, DAYLIGHT_TIME_ENDS + DAY))
  expect(await shown(ui)).toContain('Work was last seen Oct 23, 2 AM and may have room')
  await ui.unmount()
})

test('a session with no screen reads no usage report (#4404)', withKit, async ($, on) => {
  const { w, clock } = world(on, await atHome())
  const reads = usageReader(w, () => ({ code: 0, stdout: usageReport(27) }))
  await start($, clock, false)
  await measure($, clock, limits(40, 50))
  expect(reads.at).toEqual([])
})
