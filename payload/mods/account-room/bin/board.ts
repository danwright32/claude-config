// The board helper's entry point: `node bin/board.ts --out <board.json> --board-version <n> --repo <owner/name>`.
// It builds the real collaborators (gh through a child process, the disk, the clock, mod-kit's
// readAccount) and runs one figures run of bin/board-core.ts, which takes every one of them.
//
// This file is written in plain JavaScript, which a node too old to run TypeScript still parses, so
// such a node is refused here by name rather than failing on the first type in the core.
//
// Exit codes, each its own outcome so the app can tell them apart:
//   0  the board was written and the run found no problem
//   3  the board was written, with the problems this run found recorded in it
//   1  the board could not be written (or the run failed), so the last one stands
//   2  refused before anything was read: arguments that cannot be used, or a board version this
//      helper does not write
//   4  refused: this node cannot run TypeScript
//   5  refused: started by a test runner. Loaded by another module rather than run, it throws on
//      loading instead, so it never sets the exit code of the process that loaded it.

const MIN_NODE = '22.18'
const say = line => process.stderr.write(`board helper: ${line}\n`)

const refusal = () => {
  if (!(process.features && process.features.typescript)) {
    return [4, `node ${process.version} at ${process.execPath} cannot run TypeScript, which this helper is written in; it needs node ${MIN_NODE} or newer`]
  }
  const runner = ['NODE_TEST_CONTEXT', 'JEST_WORKER_ID', 'VITEST'].find(name => process.env[name] !== undefined)
  if (runner) return [5, `it was started under a test runner (${runner} is set), and a test must pass its own collaborators to the core instead`]
  return undefined
}

// Loaded by another module (a test importing it, say), the import fails here, before any real
// collaborator is built or any exit code set for the process that loaded it.
if (typeof module === 'undefined' || typeof require === 'undefined' || require.main !== module) {
  throw new Error('board helper: it was loaded by another module rather than run, and only a run builds the real collaborators; a test passes its own to bin/board-core.ts')
}

const argsOf = argv => {
  const out = {}
  for (let i = 0; i < argv.length; i += 2) {
    const flag = argv[i]
    const value = argv[i + 1]
    if (!['--out', '--board-version', '--repo'].includes(flag) || value === undefined || flag.slice(2) in out) return `the arguments ${JSON.stringify(argv)} are not --out <path> --board-version <n> --repo <owner/name>`
    out[flag.slice(2)] = value
  }
  if (!out.out || !out['board-version'] || !out.repo) return 'each of --out, --board-version and --repo is needed'
  if (!out.out.startsWith('/')) return `--out ${out.out} is not an absolute path`
  return { out: out.out, version: Number(out['board-version']), repo: out.repo }
}

const main = async () => {
  const refused = refusal()
  if (refused) {
    say(refused[1])
    return refused[0]
  }
  const ask = argsOf(process.argv.slice(2))
  if (typeof ask === 'string') {
    say(ask)
    return 2
  }
  const path = require('node:path')
  const fs = require('node:fs/promises')
  const { spawn } = require('node:child_process')
  const home = process.env.HOME
  if (!home) {
    say('HOME is not set, so the login file and the nicknames cannot be found')
    return 2
  }
  const { figuresRun } = await import(path.join(__dirname, 'board-core.ts'))
  const { isRepoName, notRepoName } = await import(path.join(__dirname, '..', 'hooks', 'github.ts'))
  const { readAccount } = await import(path.join(__dirname, '..', '..', 'mod-kit', 'hooks', 'login.ts'))
  if (!isRepoName(ask.repo)) {
    say(notRepoName(ask.repo))
    return 2
  }

  const run = (argv, init) =>
    new Promise((resolve, reject) => {
      const child = spawn(argv[0], argv.slice(1), { stdio: ['pipe', 'pipe', 'pipe'] })
      let stdout = ''
      let stderr = ''
      const timer = setTimeout(() => {
        child.kill('SIGKILL')
        reject(new Error(`${argv[0]} did not finish within ${init.timeoutMs} ms`))
      }, init.timeoutMs)
      child.stdout.on('data', d => (stdout += d))
      child.stderr.on('data', d => (stderr += d))
      child.on('error', err => {
        clearTimeout(timer)
        reject(err)
      })
      child.on('close', code => {
        clearTimeout(timer)
        resolve({ exitCode: code === null ? 1 : code, stdout, stderr })
      })
      child.stdin.on('error', () => {})
      child.stdin.end(init.stdin === undefined ? '' : init.stdin)
    })
  const read = async p => {
    try {
      return await fs.readFile(p, 'utf8')
    } catch (err) {
      if (err && err.code === 'ENOENT') return undefined
      throw err
    }
  }
  const helper = {
    io: { run, sleep: ms => new Promise(r => setTimeout(r, ms)), now: () => Date.now() },
    files: {
      read,
      write: (p, text) => fs.writeFile(p, text, 'utf8'),
      rename: (from, to) => fs.rename(from, to),
      remove: p => fs.rm(p, { force: true }),
      list: dir => fs.readdir(dir),
    },
    account: () =>
      readAccount(
        {
          exists: p => fs.access(p).then(() => true, () => false),
          read: p => fs.readFile(p, 'utf8'),
          log: text => say(text),
        },
        home,
      ),
    home,
    offset: at => -new Date(at).getTimezoneOffset(),
    pid: process.pid,
    alive: pid => {
      try {
        process.kill(pid, 0)
        return true
      } catch (err) {
        return !!err && err.code === 'EPERM'
      }
    },
  }
  const outcome = await figuresRun(helper, ask)
  if (outcome.refused) {
    say(outcome.refused)
    return 2
  }
  for (const p of outcome.problems) say(`${p.kind}${p.mac ? ` (${p.mac})` : ''}: ${p.why}`)
  if (!outcome.wrote) return 1
  return outcome.problems.length ? 3 : 0
}

main().then(
  code => {
    process.exitCode = code
  },
  err => {
    say(`the run failed: ${err && err.stack ? err.stack : err}`)
    process.exitCode = 1
  },
)
