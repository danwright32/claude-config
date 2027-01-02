import type { ModKitCommand, ModKitGh, ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { graphqlCall, graphqlWords, operations } from './mod-kit/apimerge.ts'
import { clientRefusal, sqlRefusal } from './sql.ts'
import { runsCommand } from './commandtools.ts'
import { GIT_PUSHES } from './gitplace.ts'

// No build (#616): what Claude may and may not do while it is on, as the spec agreed with Dan.
// Allowed: reading, research, tests and checks, read only queries, scratchpad notes, and all GitHub
// issue, milestone and label work. Refused: code edits outside the scratchpad, commits, branches,
// PRs, deploys and data changing SQL, including the routes around the refusal (shell redirects,
// heredocs, sed -i). Pure: the shell is read by mod-kit's one reader and handed in, each command
// with the program it runs and what that program can do, and the files the call changes from
// mod-kit's one write reader (#712), so this keeps no reader of its own (L613).
//
// It is a guard against the usual routes Claude takes, not a sealed box (Dan, 2026-10-04, #730):
// what it reads is what Claude reaches for, and a determined route around it (a script that writes
// what no word names) is not what it is for.

/**
 * One simple command, as `$.modkit.pipeline` gives it, with `$.modkit.git`'s reading when it is git
 * and its gh readings (#961): `gh`, `$.modkit.gh`'s reading of the words it runs gh with (ghWords),
 * and `mergeHelper`, `$.modkit.mergeHelper`'s reading of the `gh pr merge` the merge helper runs,
 * which mod-kit alone finds (#1251). Each is read once per command, beside the pipeline, and absent
 * where the command runs neither. `ghRepoSet` is the repository GH_REPO, written in front of a gh
 * command, gives it (#4873), as `$.modkit.ghRepo` reads one: absent where none is written, null
 * where one is and which repository it gives gh cannot be told (ghRepoWritten).
 */
export type Cmd = ModKitCommand & { git?: { sub?: string; args: string[]; dir?: string }; gh?: ModKitGh; mergeHelper?: ModKitGh; ghRepoSet?: string | null }

/**
 * The GH_REPO a command's own settings give it, as written, for the one reader of a repository to
 * read: undefined where they give none, null where what reaches gh cannot be told. That is one
 * written GH_REPO+=, an empty value (what a variable never filled in leaves), one the shell fills in as the command
 * runs, and any setting on a command run behind a word other than rtk: the reader gives the
 * settings and the words a command stands behind with no order between them, so behind env, sudo
 * or a shell a setting that reaches gh and one that word takes away read alike.
 */
export const ghRepoWritten = (c: ModKitCommand): string | null | undefined => {
  // GH_REPO+= adds to whatever GH_REPO holds in the session, which the command does not show.
  if ((c.env ?? []).some(e => e.startsWith('GH_REPO+='))) return null
  const set = (c.env ?? []).filter(e => e.startsWith('GH_REPO=')).pop()
  if (set === undefined) return undefined
  const value = set.slice('GH_REPO='.length)
  if (!value || /[$`]/.test(value) || value.startsWith('~') || (c.behind ?? []).some(b => b !== 'rtk')) return null
  return value
}

/**
 * Whether GH_HOST+= stands among a command's own settings. It adds to whatever GH_HOST holds in the
 * session, which the command does not show, and gh sends every call that names no host of its own
 * to the host GH_HOST names, so where such a command reaches cannot be told.
 */
export const ghHostAdded = (c: ModKitCommand): boolean => (c.env ?? []).some(e => e.startsWith('GH_HOST+='))

/** The words a command runs gh with, any npx or bunx before it (and a flag of theirs) taken off; undefined when it runs no gh. */
export const ghWords = (words: readonly string[]): string[] | undefined => {
  let w = [...words]
  while (['npx', 'bunx'].includes(name(w[0]))) w = w.slice(1).filter((x, i) => i > 0 || !x.startsWith('-'))
  return name(w[0]) === 'gh' ? w : undefined
}

/** The value of a flag gh read, by any of its names (the last one given wins, as in gh); undefined when absent. */
export const flagOf = (a: ModKitGh, ...names: string[]): string | true | undefined => a.flags.filter(f => names.includes(f.name)).pop()?.value
/** Whether any of these flags was given. */
export const hasFlag = (a: ModKitGh, ...names: string[]): boolean => a.flags.some(f => names.includes(f.name))
/** What the refused call would have done, and, where there is one, how what no build allows can still be done. */
export type Refusal = { what: string; hint?: string }

// The session scratchpad Claude Code hands every session: /tmp/claude-<uid>/<project>/<session>/scratchpad.
const SCRATCH = /^(?:\/private)?\/tmp\/claude-\d+\/[^/]+\/[^/]+\/scratchpad(?:\/|$)/
export const inScratch = (p: string): boolean => !p.split('/').includes('..') && SCRATCH.test(p)
// Claude's own notes outside the project, which Claude Code itself directs it to write: the
// project's memory files and plan mode's plans, under the home folder's .claude (#702: the spec
// refuses code edits, and a memory note is none).
const NOTES = /^\/(?:Users|home)\/[^/]+\/\.claude\/(?:projects\/[^/]+\/memory|plans)\/[^/]/
const inNotes = (p: string): boolean => inScratch(p) || (!p.split('/').includes('..') && NOTES.test(p))

const base = (p: string) => p.replace(/\/+$/, '').split('/').pop() || p
const isFlag = (w: string) => w.startsWith('-') && w !== '-'
const name = (w: string | undefined) => (w ?? '').split('/').pop() ?? ''
export const packageName = (w: string | undefined): string => name(w).replace(/@[^/]*$/, '')

// Where a redirect may point and change nothing: the null device, the terminal, another descriptor.
const SINKS = new Set(['/dev/null', '/dev/stdout', '/dev/stderr', '/dev/tty'])
const harmless = (target: string) => SINKS.has(target) || /^&?\d*-?$/.test(target) || inNotes(target)

const GIT_WRITES = new Set(['add', 'am', 'apply', 'checkout', 'cherry-pick', 'clean', 'clone', 'commit', 'filter-branch', 'init', 'merge', 'mv', 'notes', 'pull', 'rebase', 'replace', 'reset', 'restore', 'revert', 'rm', 'switch', 'update-ref', ...GIT_PUSHES])
const BRANCH_WRITE_FLAGS = new Set(['-d', '-D', '-m', '-M', '-c', '-C', '-f', '-u', '--delete', '--move', '--copy', '--force', '--set-upstream-to', '--unset-upstream', '--edit-description'])
const BRANCH_LIST_FLAGS = new Set(['-l', '--list', '--merged', '--no-merged', '--contains', '--no-contains', '--points-at', '--format', '--sort'])

const gitRefusal = (g: { sub?: string; args: string[] }): boolean => {
  const sub = g.sub ?? ''
  const args = g.args
  if (GIT_WRITES.has(sub)) return true
  if (sub === 'branch' || sub === 'tag') {
    if (args.some(a => BRANCH_WRITE_FLAGS.has(a) || (sub === 'tag' && a === '-a'))) return true
    // A name with no listing flag creates one (`git branch feature`); `--merged main` only lists.
    return args.some(a => !isFlag(a)) && !args.some(a => BRANCH_LIST_FLAGS.has(a))
  }
  if (sub === 'stash') return !['list', 'show'].includes(args[0] ?? '')
  if (sub === 'worktree') return args[0] !== 'list'
  return false
}

// Issue, milestone and label work is all allowed, through GraphQL too; a pull request is not.
const ISSUE_WORK = (field: string) => /issue|label|milestone/i.test(field) && !/pullrequest/i.test(field)
const graphqlRefusal = (query: string | null): string | undefined => {
  // Read by mod-kit's one reading of gh's arguments (#834, #961): a query read from a file
  // (`-F query=@q.graphql`), sent by --input, or none at all, cannot be judged.
  if (query === null) return 'call the GitHub API with a query that could not be read'
  for (const op of operations(query)) {
    if (op.kind !== 'mutation') continue
    if (op.spreads || !op.fields.length) return 'call the GitHub API with a query that could not be read'
    const other = op.fields.find(f => !ISSUE_WORK(f))
    if (other) return `call the GitHub API to run ${other}`
  }
  return undefined
}

// gh: everything under issue and label is allowed but `issue develop`, which makes a branch.
const GH_READS: Record<string, Set<string>> = {
  pr: new Set(['view', 'list', 'status', 'checks', 'diff']),
  repo: new Set(['view', 'list']),
  release: new Set(['view', 'list', 'download']),
  workflow: new Set(['view', 'list']),
  run: new Set(['view', 'list', 'watch', 'download']),
  secret: new Set(['list']),
  variable: new Set(['list', 'get']),
}
export const ghOnlyReads = (gh: ModKitGh): boolean => !gh.unreadable && (GH_READS[gh.sub]?.has(gh.act) ?? false)
const ghRefusal = (gh: ModKitGh | undefined): string | undefined => {
  // Read by mod-kit's one reading of gh's arguments (#834, #961), asked once per command, so the
  // subcommand and action are found past gh's global flags (`gh -R o/x pr merge 5`), which a
  // reading by position took for the subcommand. A command it gave no reading for, or one whose
  // flags it cannot place, cannot be judged.
  if (!gh || gh.unreadable) return 'run gh in a way that could not be read'
  const { sub, act } = gh
  if (sub === 'issue') return act === 'develop' ? 'run gh issue develop' : undefined
  if (sub === 'api') {
    if (!gh.api) return 'call the GitHub API in a way that could not be read'
    const { method, endpoint, query } = gh.api
    // GraphQL is always a POST, so a read is told from a change by the document it sends (#702).
    const graphql = graphqlCall(gh.api)
    if (graphql) {
      const refusal = graphqlRefusal(query)
      if (refusal) return graphqlWords(graphql, endpoint)(refusal)
      if (graphql === 'sure') return undefined
    }
    if (method === 'GET') return undefined
    // Issue, milestone and label work is all allowed, through the API too.
    if (endpoint && /(?:^|\/)(?:issues|milestones|labels)(?:\/|$|\?)/.test(endpoint) && !/\/pulls(?:\/|$)/.test(endpoint)) return undefined
    return `call the GitHub API to change ${endpoint ?? 'something'}`
  }
  const reads = GH_READS[sub]
  if (reads && !reads.has(act)) return `run gh ${sub} ${act}`.trim()
  return undefined
}

// Wrangler commands that only read or run locally, named whole: a first word alone, or a group and
// its subcommand together where the group's other subcommands change a Worker (#2124: listing the
// live Worker's deployments was refused as a deploy). Any other wrangler command, one this list
// has never heard of included, is taken to deploy.
const WRANGLER_READS = new Set(['dev', 'tail', 'whoami', 'login', 'logout', 'types', 'init', 'docs', '--version', '-v'])
const WRANGLER_GROUP_READS = new Map([
  ['deployments', new Set(['list', 'status'])],
  ['versions', new Set(['list', 'view'])],
])
export const flagWords = (a: readonly string[]): string[] => {
  const end = a.indexOf('--')
  return end < 0 ? [...a] : a.slice(0, end)
}
const asksForHelp = (a: string[]): boolean => flagWords(a).some(w => w === '--help' || w === '-h')
const wranglerReads = (a: string[]): boolean =>
  WRANGLER_READS.has(a[0] ?? '') || WRANGLER_GROUP_READS.get(a[0] ?? '')?.has(a[1] ?? '') === true || asksForHelp(a)

const SUPABASE_DATABASE_CHANGES = ['db push', 'migration up']
export const SUPABASE_VALUED: ReadonlySet<string> = new Set(['--workdir', '--profile', '--output', '-o', '--output-format', '--dns-resolver', '--network-id', '--db-url', '--password', '-p', '--schema', '-s', '--project-ref', '--version', '--file', '-f'])
const supabaseFlags = (a: readonly string[]): string[] => {
  const flags: string[] = []
  let taken = -1
  for (const [i, w] of a.entries()) {
    if (i === taken) continue
    if (w === '--') break
    if (!isFlag(w)) continue
    flags.push(w)
    if (SUPABASE_VALUED.has(w)) taken = i + 1
  }
  return flags
}
type Reading = { seen: readonly string[]; skips: boolean }
const ALWAYS_TAKES_NEXT = '--workdir'
export const readEitherWay = (args: readonly string[], paths: readonly (readonly string[])[]): string | undefined => {
  let readings: Reading[] = [{ seen: [], skips: false }]
  for (const w of args) {
    const next = new Map<string, Reading>()
    const keep = (seen: readonly string[], skips: boolean) => next.set(`${skips} ${seen.join(' ')}`, { seen, skips })
    for (const { seen, skips } of readings) {
      if (skips) keep(seen, false)
      else if (isFlag(w)) {
        if (w !== ALWAYS_TAKES_NEXT) keep(seen, false)
        if (w !== '--' && !w.includes('=')) keep(seen, true)
      } else {
        const now = [...seen, w]
        const open = paths.filter(path => now.every((word, i) => path[i] === word))
        if (open.some(path => path.length === now.length)) return now.join(' ')
        if (open.length) keep(now, false)
      }
    }
    readings = [...next.values()]
  }
  return undefined
}
const dryRunIn = (flags: string[]): boolean => flags.reduce((dry, w) => (w === '--dry-run' ? true : w.startsWith('--dry-run=') ? /^(?:1|t|true)$/i.test(w.slice('--dry-run='.length)) : dry), false)
const OTHER_SUPABASE_DEPLOYS = [['db', 'reset'], ['functions', 'deploy'], ['secrets', 'set']]
const spellingsOf = (sub: string): string[][] => [sub.split(' '), sub.replace(/^migration /, 'migrations ').split(' ')]
const supabaseDatabaseChange = (a: string[]): string | undefined => {
  const flags = supabaseFlags(a)
  if (flags.some(w => w === '--help' || w === '-h')) return undefined
  const dry = dryRunIn(flagWords(a)) && dryRunIn(flags)
  return SUPABASE_DATABASE_CHANGES.find(sub => !(sub === 'db push' && dry) && readEitherWay(a, spellingsOf(sub)) !== undefined)
}
const supabaseDeploys = (a: string[]): boolean => supabaseDatabaseChange(a) !== undefined || readEitherWay(a, OTHER_SUPABASE_DEPLOYS) !== undefined

export const DEPLOYERS: Record<string, (args: string[]) => boolean> = {
  wrangler: a => !wranglerReads(a),
  vercel: a => !['dev', 'ls', 'list', 'logs', 'inspect', 'whoami', 'login', 'pull', 'env'].includes(a[0] ?? ''),
  netlify: a => ['deploy', 'build'].includes(a[0] ?? ''),
  firebase: a => a[0] === 'deploy',
  fly: a => a[0] === 'deploy',
  flyctl: a => a[0] === 'deploy',
  supabase: supabaseDeploys,
  terraform: a => ['apply', 'destroy', 'import'].includes(a[0] ?? ''),
  pulumi: a => ['up', 'destroy'].includes(a[0] ?? ''),
  kubectl: a => ['apply', 'delete', 'rollout', 'scale', 'set', 'patch', 'replace', 'create'].includes(a[0] ?? ''),
  cdk: a => ['deploy', 'destroy'].includes(a[0] ?? ''),
  serverless: a => ['deploy', 'remove'].includes(a[0] ?? ''),
  sls: a => ['deploy', 'remove'].includes(a[0] ?? ''),
  eas: a => ['submit', 'update', 'build'].includes(a[0] ?? ''),
  'claude-sync': a => ['send', 'release', 'install'].includes(a[0] ?? ''),
}
const RUNNERS = new Set(['npm', 'pnpm', 'yarn', 'bun'])
const DEPLOY_SCRIPT = /^(?:deploy|release|publish)(?:[:\-_.].*)?$/i

/** The package script a runner runs (`npm run build`, `yarn build`, `npm test`), or undefined when it runs none. */
// A package manager's own commands, which run no package script by that name (bare `npm publish`
// included: it is npm's publish, refused on its own; `npm run publish` runs the script named publish).
const RUNNER_OWN = new Set(['install', 'i', 'ci', 'add', 'remove', 'rm', 'uninstall', 'un', 'update', 'up', 'upgrade', 'ls', 'list', 'outdated', 'audit', 'init', 'create', 'exec', 'dlx', 'x', 'why', 'info', 'view', 'config', 'cache', 'link', 'unlink', 'pack', 'version', 'login', 'logout', 'whoami', 'help', 'publish', 'prune', 'dedupe', 'rebuild', 'fund', 'doctor', 'pm'])
export const runnerScript = (words: string[]): string | undefined => {
  if (!RUNNERS.has(name(words[0]))) return undefined
  if (words[1] === 'run' || words[1] === 'run-script') return words[2] && !isFlag(words[2]) ? words[2] : undefined
  const script = words[1]
  return script && !isFlag(script) && !RUNNER_OWN.has(script) ? script : undefined
}

const FETCHERS = ['npx', 'bunx', 'pnpx']

const pastFetchers = (words: string[]): string[] => {
  for (;;) {
    const rest = FETCHERS.includes(name(words[0])) ? words.slice(1) : name(words[0]) === 'pnpm' && words[1] === 'dlx' ? words.slice(2) : undefined
    if (rest === undefined) return words
    words = rest.filter((w, i) => i > 0 || !isFlag(w))
  }
}

export const databaseChange = (words: string[]): string | undefined => {
  const tool = pastFetchers(words)
  const sub = packageName(tool[0]) === 'supabase' ? supabaseDatabaseChange(tool.slice(1)) : undefined
  return sub === undefined ? undefined : `apply database changes with supabase ${sub}`
}

export const deployWith = (words: string[]): string | undefined => {
  words = pastFetchers(words)
  const cmd = packageName(words[0])
  const deployer = DEPLOYERS[cmd]
  if (deployer && deployer(words.slice(1))) return `deploy with ${cmd}`
  if (RUNNERS.has(cmd)) {
    const script = runnerScript(words)
    if (words[1] === 'publish' || (script && DEPLOY_SCRIPT.test(script))) return `run ${words.slice(0, words[1] === 'run' ? 3 : 2).join(' ')}`
  }
  if (cmd === 'make' && words.slice(1).some(w => DEPLOY_SCRIPT.test(w))) return `run make ${words.slice(1).find(w => DEPLOY_SCRIPT.test(w))}`
  return undefined
}



// The code an interpreter runs, judged where the guard can read it, and refused where it cannot: a
// pipe hands over whatever the command before it prints (#702). mod-kit reads each command's
// program and judges it in its own language (#712), so a heredoc's body is judged too, and a shell
// whose script it can read reaches here as the commands it runs.
const UNREAD_HINT = 'Code passed inline (python3 -c, node -e) or in a heredoc is read and judged, so code that only reads can run that way.'
const programRefusal = (c: Cmd): Refusal | undefined => {
  const runner = name(c.words[0])
  const p = c.program
  if (p && 'unreadable' in p) return { what: `run a ${runner} script it cannot read (${p.unreadable})`, hint: UNREAD_HINT }
  const v = c.verdict
  if (!v) return undefined
  if (v.does === 'unreadable') return { what: `run code from ${runner} it cannot read (${v.seen})`, hint: UNREAD_HINT }
  return { what: `${v.does} from ${runner} (${v.seen})` }
}

// What a call changes on the disk, from mod-kit's write reader (#712): a file content goes into, a
// file removed, stamped, emptied, made or changed in mode, each allowed only where it changes
// nothing (a sink) or is Claude's own notes; and a write whose files no word names, allowed only
// when it lands in the notes. A script file run on standard input is allowed, as one named as an
// operand is: running scripts is how tests and checks run.
const CHANGED: Record<ModKitWrites['changes'][number]['does'], string> = { remove: 'remove', touch: 'write to', truncate: 'write to', folder: 'make the folder', mode: 'change the mode of' }
const writesRefusal = (w: ModKitWrites): Refusal | undefined => {
  for (const f of w.files) {
    const p = f.path ?? f.word
    if (!harmless(p)) return { what: `${f.edits ? 'edit' : 'write to'} ${base(p)}` }
  }
  for (const c of w.changes) {
    const p = c.path ?? c.word
    if (!harmless(p)) return { what: `${CHANGED[c.does]} ${base(p)}` }
  }
  for (const u of w.unnamed) {
    if (u.script || (u.into !== undefined && harmless(u.into))) continue
    return { what: u.what === 'a patch' ? 'apply a patch' : `change files its words do not name (${u.what})` }
  }
  return undefined
}

const DB_CLIENTS = new Set(['psql', 'mysql', 'mariadb', 'sqlite3'])
// The SQL a heredoc puts on a database client's standard input (#760): undefined when none does,
// null when one does that cannot be read. The last heredoc on descriptor 0 is what the client
// reads. An unquoted body holding $ or a backtick may be expanded by the shell, so its text is not
// the SQL; a quoted delimiter (`<<'SQL'`) stops that, so its body is judged whatever it holds (#831).
const heredocSql = (c: Cmd): string | undefined | null => {
  const fed = (c.heredocs ?? []).filter(h => h.fd === undefined)
  const last = fed[fed.length - 1]
  if (!last) return undefined
  // A later redirect replaced it as standard input: what the client reads is not this body.
  if (last.replaced) return null
  return !last.quoted && /[$`]/.test(last.body) ? null : last.body
}
/**
 * A database client by every piece of SQL it runs and what it writes itself (sql.ts), MariaDB's own
 * name for its client included (#730). Without SQL given, it reads a file or stdin, which cannot be
 * read. Undefined for a command that is none of `clients`, or one that only reads.
 */
export const databaseRefusal = (c: Cmd, clients: ReadonlySet<string> = DB_CLIENTS): Refusal | undefined => {
  const cmd = name(c.words[0])
  if (!clients.has(cmd)) return undefined
  const body = heredocSql(c)
  if (body === null) return { what: 'run SQL that could not be read' }
  const what = clientRefusal(cmd, c.words.slice(1), harmless, body)
  return what === undefined ? undefined : { what }
}
const commandRefusal = (c: Cmd): Refusal | undefined => {
  let words = c.words
  // npx and bunx only fetch and run the tool named after them.
  while (['npx', 'bunx'].includes(name(words[0]))) words = words.slice(1).filter((w, i) => i > 0 || !isFlag(w))
  const why = (what: string | undefined): Refusal | undefined => (what === undefined ? undefined : { what })
  const cmd = name(words[0])
  if (c.git && gitRefusal(c.git)) return why(`run git ${c.git.sub}`)
  if (cmd === 'gh') return why(ghRefusal(c.gh))
  const deploys = deployWith(words)
  if (deploys) return why(deploys)
  if (DB_CLIENTS.has(cmd)) return databaseRefusal({ ...c, words })
  return programRefusal({ ...c, words })
}

const SQL_TOOL = /__(?:execute_sql|run_sql|query)$/
const DB_WRITE_TOOL = /__(apply_migration|deploy_edge_function|create_branch|delete_branch|merge_branch|reset_branch|rebase_branch|create_project|pause_project|restore_project)$/
export const EDITORS = new Set(['Edit', 'Write', 'MultiEdit', 'NotebookEdit'])

/**
 * A call that changes a database through a tool: the db-apply skill, an MCP tool that applies a
 * migration, deploys or branches, and an MCP SQL tool judged by its SQL. `reads` for an SQL tool
 * whose SQL only reads; undefined for any other call. Shared by no build and the overnight rules.
 */
export const dbToolRefusal = (tool: string, input: Record<string, unknown>): Refusal | 'reads' | undefined => {
  if (tool === 'Skill' && String(input.skill ?? '').replace(/^.*:/, '') === 'db-apply') return { what: 'run the db-apply skill' }
  const dbWrite = DB_WRITE_TOOL.exec(tool)
  if (tool.startsWith('mcp__') && dbWrite) return { what: dbWrite[1] as string }
  if (tool.startsWith('mcp__') && SQL_TOOL.test(tool)) {
    const sql = input.query ?? input.sql
    const why = sqlRefusal(typeof sql === 'string' ? sql : undefined, 'the SQL tool', harmless)
    return why ? { what: why } : 'reads'
  }
  return undefined
}

/**
 * Whether a call is the one edit no build lets through on an approval (#1483): a single Edit, never
 * replace_all, of the user's own lessons file, `<home>/.claude/LESSONS.md` spelled exactly so. A
 * project's LESSONS.md, a Write, a MultiEdit and every shell route are not it. Asked before the
 * approval is read, so only this call ever asks ask before saving.
 */
export const lessonsEdit = (tool: string, input: Record<string, unknown>, home: string): boolean =>
  tool === 'Edit' && /^\/./.test(home) && input.replace_all !== true && input.file_path === `${home.replace(/\/+$/, '')}/.claude/LESSONS.md`

/**
 * Why no build refuses this call, as the action it would have taken ("edit app.ts", "run git
 * commit"), or undefined when no build allows it. `lesson` is what ask before saving answered about
 * this call (#1483): whether it carries a live, unspent approval Dan gave, in the durable lesson
 * picker or by For good, for exactly this edit, and the home its lessons file is under.
 *
 * #1483, Dan's sign off of 2026-10-22 (picker answer "Let the approved lesson edit through"): "with no
 * build on, the single Edit of ~/.claude/LESSONS.md matched to an approval from the lesson check or
 * ask-before-saving is let through; every other edit stays refused."
 */
export const noBuildRefusal = (call: { tool: string; input: Record<string, unknown>; commands: Cmd[]; writes: ModKitWrites; lesson?: { home: string; approved: boolean } }): Refusal | undefined => {
  const { tool, input } = call
  if (EDITORS.has(tool)) {
    const path = String(input.file_path ?? input.notebook_path ?? '')
    if (inNotes(path)) return undefined
    if (call.lesson?.approved === true && lessonsEdit(tool, input, call.lesson.home)) return undefined
    return { what: `edit ${base(path)}` }
  }
  if (tool === 'EnterWorktree') return { what: 'enter a new worktree' }
  const db = dbToolRefusal(tool, input)
  if (db) return db === 'reads' ? undefined : db
  if (!runsCommand(tool, input)) return undefined
  for (const c of call.commands) {
    const why = commandRefusal(c)
    if (why) return why
  }
  return writesRefusal(call.writes)
}
