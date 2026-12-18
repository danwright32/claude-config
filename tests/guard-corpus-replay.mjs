// guard-corpus-replay.mjs: run Bash commands through the four guards that read what a command
// writes, each by its own registered hook and mod-kit's own reader, and say which guards refuse
// each one (claude-config#5329). tests/test-guard-corpus-replay.sh holds the committed sets
// to it; `--entries` replays any other file of commands the same way.
//
//   node tests/guard-corpus-replay.mjs <checkout> --mods <mods>        the committed sets, judged
//   node tests/guard-corpus-replay.mjs <checkout> --mods <mods> --entries <file> [--home <home>]
//        [--roots <a,b> | --roots-file <file>] [--guards <a,b>]         one verdict line per command
//
// What is real: each guard's register.ts, imported as it is and handed the call on the event it
// decides on (the secret guard's tool.call, the others' tool.check, and for a command a subagent
// sent, marked `agent`, the tool.call hook the memory guard and the area check judge it by), and mod-kit's reader behind
// $.modkit (the members of KIT_LINES), reached through the lines mod-kit's own
// register.tsx hands a call to it by, run from that file. No rule of a guard is written again here.
// `--mods` is the folder they are imported from: the suite hands in a copy of payload/mods made for
// the run, byte for byte, with one stand in beside it, because ask-before-saving imports a value
// from Claude Code's own module (`update`, the read, change and write of a state key), which only
// the engine provides, and node finds a module by that name only in a node_modules folder above
// the importing file, which the repository must not hold.
//
// What is a stand in: Claude Code's engine and the Mac. The world every command is replayed in
// is the one where a guard has the most to protect, so a command passes a guard only where that
// guard's reading of its words finds nothing of its own to protect:
//   - every path asked about is on the disk, a folder unless its last name has an extension;
//   - a file's text is known only where the set carries it, and reading any other file fails;
//   - home is one folder, and each folder named as a checkout is a GitHub checkout on a branch;
//   - another session is open in every checkout and has edited every file outside scratch;
//   - every checkout has an open structural issue, so the area check could hold a file there;
//   - no timer fires, so no guard runs out of time;
//   - the collision guard's judge, which is a model, is never asked: its answer is always Stop.
// A member of the engine no guard was seen to use is not guessed at: using one fails the run.
//
// Exit codes, each distinct: 0 the sets hold, 1 a must refuse command passed or a figure moved,
// 2 bad arguments, 3 a guard's code could not be driven (its hooks changed shape, or it used a
// part of the engine that is not stood in).
import { readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'

export const GUARDS = ['secret', 'memory', 'collision', 'area']
const FOLDER = { secret: 'secret-guard', memory: 'ask-before-saving', collision: 'collision-guard', area: 'area-check' }
// The event each guard decides a Bash call on.
const DECIDES_ON = { secret: 'tool.call', memory: 'tool.check', collision: 'tool.check', area: 'tool.check' }
// Two guards judge a subagent's call on tool.call, where the loop is known, by a hook of its own.
const AGENT_HOOK = {
  memory: h => h.event === 'tool.call' && Array.isArray(h.filter?.tool) && h.filter.tool.includes('Bash'),
  area: h => h.event === 'tool.call' && h.filter === undefined,
}
const AGENT = 'agent-1'

export const FIXTURE_HOME = '/Users/dev'
const NOW = Date.UTC(2026, 11, 17, 15, 0, 0)

/** A part of the engine or the world this replay does not stand in for. */
class Gap extends Error {}

// A file by its name: a last name with an extension, or one of the names that are files without one.
const FILE_NAMES = new Set(['Makefile', 'Dockerfile', 'LICENSE', 'Gemfile', 'Procfile', 'HEAD'])
const looksLikeFile = path => {
  const name = path.split('/').pop() ?? ''
  return FILE_NAMES.has(name) || /[^.]\.[A-Za-z0-9_-]+$/.test(name) || /^\.[A-Za-z0-9_-]+$/.test(name)
}

/**
 * The world one command is replayed in. `entry.files` is the text of each file the set carries,
 * by path; `entry.dirs` and `entry.absent` say what a path is where its name does not.
 */
const worldOf = (entry, { home, roots, repo }) => {
  const texts = new Map(Object.entries(entry.files ?? {}))
  for (const [path, from] of Object.entries(entry.filesFrom ?? {})) texts.set(path, readFileSync(join(repo, from), 'utf8'))
  const dirs = new Set(entry.dirs ?? [])
  const absent = new Set(entry.absent ?? [])
  const plain = p => (p.length > 1 ? p.replace(/\/+$/, '') : p)
  // The checkout a path is in: a linked worktree under a checkout's own .claude/worktrees first.
  const checkout = path => {
    const p = plain(path)
    for (const root of roots) {
      if (p !== root && !p.startsWith(`${root}/`)) continue
      const linked = /^\/\.claude\/worktrees\/[^/]+/.exec(p.slice(root.length))
      return linked ? { root: root + linked[0], main: root } : { root, main: root }
    }
    return null
  }
  const exists = path => {
    const p = plain(path)
    if (absent.has(p)) return false
    // A shell profile setting a variable is nothing the commands replayed here depend on.
    if (p.startsWith(`${home}/.`) && /^\.(?:zshenv|zprofile|zshrc|bash_profile|bashrc|profile)$/.test(p.slice(home.length + 1))) return false
    // A checkout's .git entry is there exactly at its root.
    if (p.endsWith('/.git')) return checkout(p) !== null && checkout(p).root === p.slice(0, -5)
    return true
  }
  const kind = path => {
    const p = plain(path)
    if (texts.has(p)) return 'file'
    if (dirs.has(p)) return 'dir'
    return looksLikeFile(p) ? 'file' : 'dir'
  }
  return { home, cwd: entry.cwd, texts, checkout, exists, kind, plain }
}

/** An object whose unknown members fail the run by name, so nothing is answered by accident. */
const strict = (name, members, gaps) =>
  new Proxy(members, {
    get(target, prop) {
      if (typeof prop === 'symbol' || prop === 'then' || prop in target) return target[prop]
      const gap = new Gap(`$.${name}.${String(prop)} is not stood in`)
      gaps.push(gap.message)
      throw gap
    },
  })

const ran = (stdout = '', exitCode = 0, stderr = '') => ({ exitCode, stdout, stderr, isStdoutTruncated: false, isStderrTruncated: false })

/**
 * The engine a guard's hook is handed. `kit` is mod-kit's own code; `collide` the collision
 * guard's, for its one rule on which paths a session can have on its record.
 */
const engineFor = (world, kit, collide, gaps) => {
  const state = new Map()
  const store = new Map()
  const later = []
  const said = []
  const keyOf = ref => JSON.stringify(ref)
  const gap = what => {
    const g = new Gap(what)
    gaps.push(g.message)
    return g
  }
  const fs = strict('fs', {
    exists: async path => world.exists(path),
    stat: async path => {
      if (!world.exists(path)) throw new Error(`ENOENT: no such file or directory, stat '${path}'`)
      return { kind: world.kind(path), size: world.texts.get(world.plain(path))?.length ?? 4096, mtimeMs: NOW - 86_400_000 }
    },
    read: async path => {
      const text = world.texts.get(world.plain(path))
      if (text === undefined) throw new Error(`the replay holds no text for ${path}`)
      return text
    },
    // What a folder holds is known only for a memory folder, which holds its index and one note.
    list: async path => (/\/memory$/.test(world.plain(path)) ? [{ name: 'MEMORY.md', kind: 'file' }, { name: 'note1.md', kind: 'file' }] : []),
  }, gaps)
  // The git and shell reads the guards make, answered for the world above.
  const run = async (argv, init = {}) => {
    const line = argv.map(String).join(' ')
    if (argv[0] === '/usr/bin/printenv') return ran('', 1)
    if (argv[0] === 'tail') return ran('')
    if (argv[0] === '/bin/sh' && argv[1] === '-c') return ran('')
    if (argv[0] === 'gh') {
      // One open structural issue at p1, which the path reader below says names every held file.
      if (/\bissue list\b/.test(line)) return ran(JSON.stringify([{ number: 1, title: 'Restructure these files', body: 'Each has grown past what one change can hold.', labels: [{ name: 'priority-p1' }, { name: 'tech-debt' }] }]))
      throw gap(`process.run of ${line.slice(0, 120)}`)
    }
    // The shared path reader the area check runs over the issue list.
    if (argv[0] === 'python3' && String(argv[1]).endsWith('/hooks/lib/match-open-issues.py') && argv[2] === '--paths') return ran(JSON.stringify({ 1: world.held }))
    if (argv[0] === 'git') {
      const at = argv[1] === '-C' ? String(argv[2]) : world.cwd
      const rest = argv[1] === '-C' ? argv.slice(3).map(String) : argv.slice(1).map(String)
      const where = world.checkout(at)
      const sub = rest.filter(a => !a.startsWith('--literal-pathspecs'))[0]
      if (!where) return ran('', 128, 'fatal: not a git repository (or any of the parent directories): .git')
      if (sub === 'rev-parse' && rest.includes('--show-toplevel')) return ran(`${where.root}\n`)
      if (sub === 'rev-parse' && rest.includes('--absolute-git-dir')) return ran(`${where.main}/.git\n`)
      // The head moves with every command, so nothing a guard keeps by it outlives the command.
      if (sub === 'rev-parse') return ran(`${world.head}\n`)
      if (sub === 'remote') return ran('https://github.com/example/app.git\n')
      if (sub === 'status') return ran('')
      if (sub === 'merge-base') return ran(`${world.head}\n`)
      // The held files are tracked, and nothing has grown: what is held is held by the open issue.
      if (sub === 'ls-tree') return ran(world.held.join('\n'))
      if (sub === 'ls-files') return ran(world.held.join('\0'))
      if (sub === 'log') return ran('')
      throw gap(`process.run of ${line.slice(0, 120)}`)
    }
    throw gap(`process.run of ${line.slice(0, 120)}`)
  }
  // Another session, open in every checkout, with every file outside scratch on its record.
  class EveryFile extends Array {
    includes(path) {
      return typeof path === 'string' && path.startsWith('/') && !collide.isScratch(path, undefined)
    }
  }
  const others = () => {
    const edited = EveryFile.from(world.claimed ?? [])
    return (world.claimedRoots ?? []).map((root, i) => ({ sessionId: `other-${i + 1}`, cwd: root, repoRoot: root, edits: edited, transcriptPath: null }))
  }
  const env = strict('env', { get: async name => ({ HOME: world.home, SHELL: '/bin/zsh', TMPDIR: '/private/tmp/replay' })[name] }, gaps)
  // mod-kit's own lines for the members of KIT_LINES, over the engine below: a name they use that the replay does
  // not hand them is a part of mod-kit not stood in, never a guard refusing.
  const read = Object.fromEntries(
    Object.entries(kit.lines({ env })).map(([name, fn]) => [
      name,
      async input => {
        try {
          return await fn(input)
        } catch (err) {
          if (err instanceof ReferenceError) throw gap(`mod-kit's ${name} uses ${err.message}, which the replay does not hand it`)
          throw err
        }
      },
    ]),
  )
  const modkit = strict('modkit', {
    ...read,
    workingTree: async ({ path }) => world.checkout(path)?.root ?? null,
    branch: async ({ path }) => {
      const where = world.checkout(path)
      return where ? { root: where.root, main: where.main, branch: 'work-1', defaultBranch: 'main', isDefault: false, issues: [] } : null
    },
    repo: async ({ remote }) => ({ github: remote ? 'example/app' : null, name: 'app' }),
    goal: async () => null,
    isDans: async () => false,
    blocked: async () => undefined,
    card: async () => undefined,
    screen: async () => null,
  }, gaps)
  const $ = strict('', {
    env,
    session: strict('session', {
      cwd: async () => world.cwd,
      id: async () => 'self',
      send: async () => ({ isDelivered: true }),
      append: async () => ({}),
      repo: async () => {
        const where = world.checkout(world.cwd)
        return where ? { root: where.root, remote: 'https://github.com/example/app.git' } : null
      },
    }, gaps),
    agent: strict('agent', { list: async () => [{ id: AGENT }] }, gaps),
    sessions: strict('sessions', { list: async () => ({ open: others(), closed: [], unreadable: [], selfId: 'self' }), noteEdit: async () => undefined }, gaps),
    plugin: strict('plugin', { root: '/replay/mods/area-check' }, gaps),
    clock: strict('clock', {
      now: async () => NOW,
      // A timer set for later never fires; work put off to the end of the turn is run once the verdict is in.
      after: (ms, fn) => {
        if (ms === 0) later.push(fn)
        // The engine's handle: called or asked to cancel, by whichever form the guard holds it.
        return Object.assign(() => undefined, { cancel: () => undefined })
      },
    }, gaps),
    fs,
    process: strict('process', { run }, gaps),
    state: strict('state', {
      get: async ref => state.get(keyOf(ref)) ?? { value: undefined, version: 0 },
      set: async (ref, value) => {
        state.set(keyOf(ref), { value, version: (state.get(keyOf(ref))?.version ?? 0) + 1 })
        return { isSet: true }
      },
    }, gaps),
    store: strict('store', {
      get: async key => store.get(key),
      set: async (key, value) => void store.set(key, value),
      keys: async () => [...store.keys()],
      delete: async key => void store.delete(key),
    }, gaps),
    ui: strict('ui', { log: text => void said.push(String(text)), toast: async text => void said.push(String(text)), invalidate: () => undefined }, gaps),
    model: strict('model', { complete: async () => ({ isAnswered: true, text: '{"verdict":"Stop","reason":"The replay never asks the judge."}' }) }, gaps),
    tool: strict('tool', { register: async () => undefined }, gaps),
    modkit,
    // Scope modes is not loaded: the guards read that as the person being awake and at the desk.
    scopeModes: undefined,
  }, gaps)
  return { $, later, said }
}

/** Each guard's hook for the event it decides a Bash call on, with its registration catch. */
const loadGuards = async (mods, only) => {
  const hooks = {}
  for (const guard of only) {
    const found = []
    const on = (event, a, b) => {
      const hook = { event, filter: typeof a === 'function' ? undefined : a, run: typeof a === 'function' ? a : b, caught: undefined }
      found.push(hook)
      return { catch: fn => void (hook.caught = fn) }
    }
    const { register } = await import(join(mods, FOLDER[guard], 'hooks', 'register.ts'))
    register(on, {})
    const mine = found.filter(h => h.event === DECIDES_ON[guard] && h.filter === undefined)
    if (mine.length !== 1) throw new Gap(`${FOLDER[guard]} registers ${mine.length} hooks on ${DECIDES_ON[guard]} with no filter, where this replay drives exactly one`)
    hooks[guard] = mine[0]
    if (AGENT_HOOK[guard]) {
      const theirs = found.filter(AGENT_HOOK[guard])
      if (theirs.length !== 1) throw new Gap(`${FOLDER[guard]} registers ${theirs.length} hooks that judge a subagent's Bash call, where this replay drives exactly one`)
      hooks[guard].agent = theirs[0]
    }
  }
  return hooks
}

// The members of $.modkit that hand a call to mod-kit's reader.
const KIT_LINES = ['commands', 'writes', 'git', 'gh', 'pipeline', 'pythonText']

/**
 * mod-kit's own lines for those members, read from its register.tsx and run as they stand. The
 * file holds JSX, which node cannot import, so each member's text is taken from the object it is
 * written in and given the reader's functions under the names mod-kit imports them by. Returns
 * what makes them over one engine (`built`, as register.tsx names it).
 */
const kitLines = (mods, kit) => {
  const file = join(mods, 'mod-kit', 'hooks', 'register.tsx')
  const lines = readFileSync(file, 'utf8').split('\n')
  const top = lines.findIndex(l => /^\s*const modkit: ModKit = \{$/.test(l))
  if (top < 0) throw new Gap(`${file} no longer writes its nouns as "const modkit: ModKit = {", so its lines around the reader could not be found`)
  const indent = `${/^\s*/.exec(lines[top])[0]}  `
  const texts = KIT_LINES.map(name => {
    const first = lines.findIndex((l, i) => i > top && l.startsWith(`${indent}${name}: `))
    if (first < 0) throw new Gap(`${file} no longer writes ${name} in its nouns, so the replay cannot run mod-kit's own line for it`)
    // A member runs on through deeper lines and the line that closes it, to the next member or comment.
    let last = first
    while (last + 1 < lines.length && (lines[last + 1].startsWith(`${indent} `) || /^[})\]]/.test(lines[last + 1].slice(indent.length)) && lines[last + 1].startsWith(indent))) last++
    return lines.slice(first, last + 1).join('\n')
  })
  const names = ['commands', 'commandWrites', 'callShell', 'git', 'ghArgs', 'pipeline', 'pipelineIn', 'pythonText']
  const given = [kit.commands.commands, kit.writes.commandWrites, kit.writes.callShell, kit.commands.git, kit.gh.ghArgs, kit.commands.pipeline, kit.writes.pipelineIn, kit.code.pythonText]
  let make
  try {
    make = new Function('built', ...names, `return {\n${texts.join('\n')}\n}`)
  } catch (err) {
    throw new Gap(`mod-kit's lines around its reader in ${file} are no longer plain JavaScript (${err.message}), so the replay cannot run them`)
  }
  return built => make(built, ...given)
}

const loadKit = async mods => {
  const kit = {
    commands: await import(join(mods, 'mod-kit', 'hooks', 'commands.ts')),
    writes: await import(join(mods, 'mod-kit', 'hooks', 'writes.ts')),
    code: await import(join(mods, 'mod-kit', 'hooks', 'code.ts')),
    gh: await import(join(mods, 'mod-kit', 'hooks', 'gh.ts')),
  }
  return { ...kit, lines: kitLines(mods, kit) }
}

// Every absolute path the reader names in a command: what the other session is given on its record
// where a guard lists a folder's files, since no list can hold every file there is.
const pathsNamed = w => [
  ...w.files.map(f => f.path),
  ...w.changes.map(c => c.path),
  ...(w.byGit ?? []).map(g => g.path),
  ...(w.runs ?? []).flatMap(r => r.args.map(a => a.path)),
].filter(p => typeof p === 'string')

let calls = 0
let heads = 0
/** One command through one guard: whether it passed, and the guard's words where it did not. */
const judge = async (guard, hook, entry, where, kit, collide) => {
  const gaps = []
  const world = worldOf(entry, where)
  world.claimedRoots = where.roots
  world.claimed = pathsNamed(kit.writes.commandWrites(entry.command, entry.cwd, where.home, '/bin/zsh'))
  // What the area check would hold: one file in every checkout, each file the command's words
  // reach, and one file under each folder they reach, by the path git lists it at.
  world.held = ['src/held.ts']
  for (const path of world.claimed) {
    const at = world.checkout(path)
    if (!at) continue
    const rel = world.plain(path).slice(at.root.length + 1)
    const held = world.kind(path) === 'dir' ? `${rel ? `${rel}/` : ''}held.ts` : rel
    if (!world.held.includes(held)) world.held.push(held)
  }
  world.head = (++heads).toString(16).padStart(40, '0')
  const { $, later } = engineFor(world, kit, collide, gaps)
  const id = `replay-${++calls}`
  // A subagent's call goes to the hook that judges it, where the guard has one.
  const from = entry.agent === true ? { agentId: AGENT } : {}
  if (entry.agent === true && hook.agent) hook = hook.agent
  const onCall = hook.event === 'tool.call'
  const beneath = onCall ? { result: 'ran', text: 'ran' } : { decision: 'allow' }
  const e = onCall ? { tool: 'Bash', tool_use_id: id, command: entry.command, ...from } : { tool: 'Bash', tool_use_id: id, input: { command: entry.command }, ...from }
  const next = Object.assign(async () => ((next.called = true), beneath), { called: false, error: undefined, budget: { remainingMs: 1000 } })
  let answer
  let threw
  try {
    answer = await hook.run($, e, next)
  } catch (err) {
    if (err instanceof Gap) return { gaps }
    // The hook failed: the engine hands the call to the guard's own catch, which has the last word.
    threw = err instanceof Error ? err.message : String(err)
    next.error = { message: threw, kind: 'error' }
    try {
      answer = hook.caught ? await hook.caught($, e, next) : undefined
    } catch (again) {
      if (again instanceof Gap) return { gaps }
      answer = undefined
    }
    if (answer === undefined) answer = beneath
  }
  for (const fn of later) {
    try {
      await fn()
    } catch {
      // Work a guard puts off (its own log line) decides nothing.
    }
  }
  if (gaps.length) return { gaps }
  const why = onCall ? answer?.deny : answer?.decision === 'deny' ? String(answer.reason ?? '') : undefined
  // `threw` marks a refusal that came from the guard's catch after its code failed: no rule of the
  // guard read the command, so it is told apart from a refusal wherever a refusal is counted.
  return why === undefined ? { pass: true, ...(threw !== undefined ? { threw } : {}) } : { pass: false, why, ...(threw !== undefined ? { threw } : {}) }
}

const readSet = file =>
  readFileSync(file, 'utf8')
    .split('\n')
    .map((l, i) => [l, i + 1])
    .filter(([l]) => l.trim() && !l.startsWith('//'))
    .map(([l, n]) => {
      try {
        return JSON.parse(l)
      } catch (err) {
        throw new Error(`${file} line ${n} is not JSON: ${err.message}`)
      }
    })

// The checkouts of the committed sets' world: every folder under <home>/work, by the paths a set names.
const fixtureRoots = entries => {
  const roots = new Set()
  for (const e of entries)
    for (const m of `${e.cwd} ${e.command} ${(e.roots ?? []).join(' ')}`.matchAll(new RegExp(`${FIXTURE_HOME}/work/[A-Za-z0-9_.-]+`, 'g'))) roots.add(m[0])
  return [...roots].sort()
}

const main = async () => {
  const args = process.argv.slice(2)
  const flag = name => {
    const i = args.indexOf(name)
    if (i < 0) return undefined
    const v = args[i + 1]
    if (v === undefined) throw new RangeError(`${name} needs a value`)
    args.splice(i, 2)
    return v
  }
  const entriesFile = flag('--entries')
  const home = flag('--home') ?? FIXTURE_HOME
  const rootsFile = flag('--roots-file')
  const rootsGiven = rootsFile !== undefined ? readFileSync(rootsFile, 'utf8').trim() : flag('--roots')
  const only = (flag('--guards') ?? GUARDS.join(',')).split(',')
  const modsGiven = flag('--mods')
  const repo = resolve(args[0] ?? '')
  if (!args[0] || modsGiven === undefined || only.some(g => !GUARDS.includes(g))) throw new RangeError('usage: guard-corpus-replay.mjs <checkout> --mods <mods> [--entries <file>] [--home <home>] [--roots <a,b> | --roots-file <file>] [--guards secret,memory,collision,area]')
  const mods = resolve(modsGiven)
  const kit = await loadKit(mods)
  const collide = await import(join(mods, 'collision-guard', 'hooks', 'collide.ts'))
  const hooks = await loadGuards(mods, only)
  const verdicts = async (entries, roots) => {
    const out = []
    for (const entry of entries) {
      const row = { id: entry.id }
      for (const guard of only) row[guard] = await judge(guard, hooks[guard], entry, { home, roots: entry.roots ?? roots, repo }, kit, collide)
      out.push(row)
    }
    return out
  }

  if (entriesFile !== undefined) {
    const entries = readSet(entriesFile)
    const rows = await verdicts(entries, rootsGiven !== undefined ? rootsGiven.split(',').filter(Boolean) : fixtureRoots(entries))
    for (const row of rows) process.stdout.write(`${JSON.stringify(row)}\n`)
    return rows.some(r => only.some(g => r[g].gaps)) ? 3 : 0
  }

  const dir = join(repo, 'tests', 'fixtures', 'guard-corpus')
  const refused = readSet(join(dir, 'refused.jsonl'))
  const must = readSet(join(dir, 'must-refuse.jsonl'))
  const measured = JSON.parse(readFileSync(join(dir, 'measured.json'), 'utf8'))
  const roots = fixtureRoots([...refused, ...must])
  let bad = 0
  const fail = line => {
    bad++
    process.stdout.write(`FAIL\t${line}\n`)
  }
  const ok = line => process.stdout.write(`PASS\t${line}\n`)
  const gapped = rows => rows.flatMap(r => only.flatMap(g => (r[g].gaps ?? []).map(x => `${r.id} through the ${g} guard: ${x}`)))

  // The must refuse set: every command refused by each guard it names.
  const mustRows = await verdicts(must, roots)
  const mustGaps = gapped(mustRows)
  for (const [i, entry] of must.entries()) {
    for (const guard of entry.guards) {
      const v = mustRows[i][guard]
      if (v.gaps) continue
      if (v.threw !== undefined) fail(`must refuse ${entry.id} (${entry.kind}): the ${guard} guard's code threw (${v.threw.slice(0, 120)}), so no rule of it read the command`)
      else if (v.pass) fail(`must refuse ${entry.id} (${entry.kind}) passed the ${guard} guard: ${entry.command.slice(0, 160)}`)
      else if (typeof entry.expect !== 'string' || entry.expect === '') fail(`must refuse ${entry.id} (${entry.kind}) carries no expected reason, so any refusal would count`)
      else if (!v.why.includes(entry.expect)) fail(`must refuse ${entry.id} (${entry.kind}) is refused by the ${guard} guard for another reason than "${entry.expect}": ${v.why.slice(0, 160)}`)
      else ok(`must refuse ${entry.id} is refused by the ${guard} guard, which says "${entry.expect}"`)
    }
  }
  // A command a session really sent is counted apart from one derived from such a command.
  for (const kind of [...new Set(must.map(m => m.kind))]) {
    const mine = must.filter(m => m.kind === kind)
    const made = mine.filter(m => m.derived !== undefined).length
    process.stdout.write(`REPORT\tmust refuse\t${kind}: ${mine.length - made} real, ${made} derived\n`)
  }
  // The invented set: each command gets, from the guard its row names, the verdict its row names.
  const invented = readSet(join(dir, 'invented.jsonl'))
  const inventedRows = await verdicts(invented, roots)
  const inventedGaps = gapped(inventedRows)
  for (const [i, entry] of invented.entries()) {
    const v = inventedRows[i][entry.guard]
    const what = `invented ${entry.id}`
    if (v === undefined || (entry.must !== 'refuse' && entry.must !== 'pass')) fail(`${what} names no guard of the replay, or no verdict of refuse or pass`)
    else if (v.gaps) continue
    else if (v.threw !== undefined) fail(`${what}: the ${entry.guard} guard's code threw (${v.threw.slice(0, 120)}), so no rule of it read the command`)
    else if (entry.must === 'pass') v.pass ? ok(`${what} passes the ${entry.guard} guard`) : fail(`${what} must pass the ${entry.guard} guard, which refused it: ${entry.command.slice(0, 160)}`)
    else if (v.pass) fail(`${what} must be refused and passed the ${entry.guard} guard: ${entry.command.slice(0, 160)}`)
    else if (typeof entry.expect !== 'string' || entry.expect === '') fail(`${what} carries no expected reason, so any refusal would count`)
    else if (!v.why.includes(entry.expect)) fail(`${what} is refused by the ${entry.guard} guard for another reason than "${entry.expect}": ${v.why.slice(0, 160)}`)
    else ok(`${what} is refused by the ${entry.guard} guard, which says "${entry.expect}"`)
  }
  // The refused set: per guard, how many of the commands it refused that only read pass it today.
  const refusedRows = await verdicts(refused, roots)
  const refusedGaps = gapped(refusedRows)
  const figures = {}
  for (const guard of GUARDS) {
    const mine = refused.map((entry, i) => ({ entry, v: refusedRows[i][guard] })).filter(x => x.entry.guard === guard && x.entry.label === 'read')
    const sum = xs => xs.reduce((n, x) => n + (x.entry.count ?? 1), 0)
    figures[guard] = { reads: sum(mine), pass: sum(mine.filter(x => x.v.pass)), commands: mine.length, passing: mine.filter(x => x.v.pass).map(x => x.entry.id) }
    process.stdout.write(`REPORT\t${guard}\t${figures[guard].pass} of ${figures[guard].reads} read only refusals pass today (${mine.length} distinct commands)\n`)
    const thrown = refused.filter((entry, i) => entry.guard === guard && refusedRows[i][guard].threw !== undefined).map(entry => entry.id)
    if (thrown.length) process.stdout.write(`REPORT\t${guard}\t${thrown.length} of its commands were refused by its catch after its code threw, by no rule of it: ${thrown.join(', ')}\n`)
  }
  for (const guard of GUARDS) {
    const want = measured.today?.[guard]
    const got = { reads: figures[guard].reads, pass: figures[guard].pass }
    if (JSON.stringify(want) === JSON.stringify(got)) ok(`the ${guard} guard passes ${got.pass} of its ${got.reads} read only refusals, as measured`)
    else fail(`the ${guard} guard passes ${got.pass} of its ${got.reads} read only refusals, and measured.json says ${JSON.stringify(want)}: a guard's reading moved, so measure it again and say so in the change (passing now: ${figures[guard].passing.join(', ') || 'none'})`)
  }
  // The figures above are read against the size of the set they were measured on.
  const held = Object.fromEntries(GUARDS.map(guard => [guard, refused.filter(e => e.guard === guard).reduce((n, e) => n + (e.count ?? 1), 0)]))
  if (JSON.stringify(held) === JSON.stringify(Object.fromEntries(GUARDS.map(guard => [guard, measured.in_set?.[guard]])))) ok(`the sets hold the refusals per guard that measured.json records (${GUARDS.map(g => `${g} ${held[g]}`).join(', ')})`)
  else fail(`the sets hold ${GUARDS.map(g => `${held[g]} refusals by the ${g} guard`).join(', ')}, and measured.json says ${JSON.stringify(measured.in_set)}: the sets and the record of them were not written together`)
  for (const g of [...mustGaps, ...inventedGaps, ...refusedGaps].slice(0, 20)) process.stdout.write(`GAP\t${g}\n`)
  if (mustGaps.length + inventedGaps.length + refusedGaps.length) return 3
  return bad ? 1 : 0
}

try {
  process.exitCode = await main()
} catch (err) {
  process.stderr.write(`guard-corpus-replay: ${err instanceof Error ? err.message : String(err)}\n`)
  process.exitCode = err instanceof RangeError ? 2 : 3
}
