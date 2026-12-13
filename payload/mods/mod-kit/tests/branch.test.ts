import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { KEPT_MAX, branchAt, branchCache, isDefaultBranch, issuesOfBranch, mainOf, readBranch, type Run } from '../hooks/branch.ts'

// Where a checkout stands (#978), read once by the kit for every mod: its main working tree, branch,
// default branch and the issues the branch names. Each git read is the test's.

const ok = (stdout: string) => ({ exitCode: 0, stdout, stderr: '' })
const failed = (stderr: string) => ({ exitCode: 128, stdout: '', stderr })

// A git that answers each of the three reads as the test says; every other command is a failure of the test.
// `rebasing` is the branch a rebase in progress names in its notes, as git keeps them under the
// checkout's git folder (rebase-merge for an interactive or merge rebase, rebase-apply for the rest).
const gitSays = (says: { branch?: ReturnType<typeof ok>; worktrees?: ReturnType<typeof ok>; head?: ReturnType<typeof ok> | 'throws'; rebasing?: { kind: 'rebase-merge' | 'rebase-apply'; headName: string; inWorktree?: boolean } }): { run: Run; asked: string[] } => {
  const asked: string[] = []
  const run: Run = async argv => {
    asked.push(argv.join(' '))
    if (argv[0] === 'cat') {
      // A worktree's notes sit under the main checkout's git folder, named by an absolute path.
      const want = says.rebasing ? (says.rebasing.inWorktree ? `/main/.git/worktrees/r/${says.rebasing.kind}/head-name` : `/r/.git/${says.rebasing.kind}/head-name`) : ''
      return argv[1] === want ? ok(`${(says.rebasing as { headName: string }).headName}\n`) : { exitCode: 1, stdout: '', stderr: `cat: ${argv[1]}: No such file or directory` }
    }
    const sub = argv.slice(3).join(' ')
    if (argv[0] !== 'git' || argv[1] !== '-C') throw new Error(`not a git read in the checkout: ${argv.join(' ')}`)
    if (sub === 'branch --show-current') return says.branch ?? ok('978-design-round-guard\n')
    if (sub === 'worktree list --porcelain') return says.worktrees ?? ok(`worktree ${'/Users'}/x/Apps/slate\nHEAD abc\nbranch refs/heads/main\n\nworktree ${'/Users'}/x/Apps/slate/.claude/worktrees/a1\nHEAD def\nbranch refs/heads/978-design-round-guard\n`)
    if (sub === 'rev-parse --git-path rebase-merge/head-name --git-path rebase-apply/head-name')
      return says.rebasing?.inWorktree ? ok('/main/.git/worktrees/r/rebase-merge/head-name\n/main/.git/worktrees/r/rebase-apply/head-name\n') : ok('.git/rebase-merge/head-name\n.git/rebase-apply/head-name\n')
    if (sub === 'symbolic-ref --short refs/remotes/origin/HEAD') {
      if (says.head === 'throws') throw new Error('git could not be started')
      return says.head ?? ok('origin/main\n')
    }
    throw new Error(`unexpected git read: ${sub}`)
  }
  return { run, asked }
}

// #985 review, three times: the walk for a checkout answers undefined for none, and a null from it
// must read the same way, never reach git as `git -C null`.
test('a walk that finds no checkout, as undefined or as null, answers null and asks git nothing', async () => {
  for (const none of [undefined, null]) {
    const g = gitSays({})
    expect(await branchAt('/tmp/backup/page.tsx', async () => none, g.run)).toBe(null)
    expect(g.asked).toEqual([])
  }
  const g = gitSays({})
  expect(await branchAt('/r/app/page.tsx', async () => '/r', g.run)).toMatchObject({ root: '/r', branch: '978-design-round-guard' })
  expect(g.asked.length).toBe(3)
})

test('the issues a branch names: each part of it that is 2 to 6 digits, with at most one letter after', () => {
  expect(issuesOfBranch('978-design-round-guard')).toEqual([978])
  expect(issuesOfBranch('fix/issue-41-and-52')).toEqual([41, 52])
  expect(issuesOfBranch('fix/1282-stale-agent-locks')).toEqual([1282])
  expect(issuesOfBranch('feat/1279-ask-before-sleep')).toEqual([1279])
  expect(issuesOfBranch('issue-1282')).toEqual([1282])
  expect(issuesOfBranch('sleep/1015')).toEqual([1015])
  expect(issuesOfBranch('fix_1282.stale')).toEqual([1282])
  // A part of an issue split across branches, as 961a to 961d were for #961.
  expect(issuesOfBranch('961a-mod-kit-gh-reader')).toEqual([961])
  expect(issuesOfBranch('polish-header')).toEqual([])
  expect(issuesOfBranch('v2-header')).toEqual([])
  expect(issuesOfBranch('claude/issue-1234567')).toEqual([])
  // #1306: digits inside a word are not an issue. An agent worktree's random hex id named #7831, #26
  // and #84, and Dan's answers were kept under them for every later agent whose id held them too.
  expect(issuesOfBranch('worktree-agent-ad4e7831d26de84f8')).toEqual([])
  expect(issuesOfBranch('worktree-agent-a2551c61a359a761d')).toEqual([])
  expect(issuesOfBranch('fix/ab12cd-x')).toEqual([])
  expect(issuesOfBranch('fix/12ab-x')).toEqual([])
})

// #1475: a Bidspoke builder on connections-pr10-form-2338, step 10 of #2338's plan, was refused
// every screen edit because the design round guard read pr10 as #10. A step of a plan, a date or a
// version is never an issue, however it is joined to the rest of the name.
test('a plan step, a date or a version in a branch name is never read as an issue', () => {
  expect(issuesOfBranch('connections-pr10-form-2338')).toEqual([2338])
  expect(issuesOfBranch('connections-pr-10-form-2338')).toEqual([2338])
  for (const step of ['phase', 'step', 'stage', 'part', 'slice', 'wave', 'batch', 'round', 'pass', 'milestone', 'p', 'v', 'version']) {
    expect(issuesOfBranch(`${step}10-form-2338`)).toEqual([2338])
    expect(issuesOfBranch(`${step}-10-form-2338`)).toEqual([2338])
  }
  // Real names (claude-config, overture and postroll branches, 2026-10-22).
  expect(issuesOfBranch('faster-pr-testing-milestone-60')).toEqual([])
  expect(issuesOfBranch('record-milestone-61-decisions')).toEqual([])
  expect(issuesOfBranch('guard-costs/2026-09-03')).toEqual([])
  expect(issuesOfBranch('suite-count/2026-10-03')).toEqual([])
  expect(issuesOfBranch('dependabot/npm_and_yarn/tsx-4.23.12')).toEqual([])
  expect(issuesOfBranch('dependabot/npm_and_yarn/types/node-26.2.0')).toEqual([])
  expect(issuesOfBranch('dependabot/npm_and_yarn/vitest-4.1.11')).toEqual([])
  expect(issuesOfBranch('fix/1185-bypassed-routes-2-1-299')).toEqual([1185])
})

test('an issue a step word stands beside, glued to an i, or among several is still read', () => {
  // A step word before a number of three digits or more: each of these is the issue it names.
  expect(issuesOfBranch('faster-pr-989-daily-guard-sweep')).toEqual([989])
  expect(issuesOfBranch('reprep-listing-phase-1880')).toEqual([1880])
  expect(issuesOfBranch('downbeat-export-minimum-version-3193')).toEqual([3193])
  expect(issuesOfBranch('lint-each-body-once-per-pass-3498')).toEqual([3498])
  expect(issuesOfBranch('fix-docs-batch-2502-2532-2312-1820')).toEqual([2502, 2532, 2312, 1820])
  // overture names an issue i2968; a plan's slice i2 is one digit and stays none.
  expect(issuesOfBranch('i2968-dismissed-followup-render')).toEqual([2968])
  expect(issuesOfBranch('issue1475-x')).toEqual([1475])
  expect(issuesOfBranch('m80-4357-slice-i2-resolver')).toEqual([4357])
  expect(issuesOfBranch('i1-qb-parse')).toEqual([])
  expect(issuesOfBranch('fix/1015-1057-1085-mod-guards')).toEqual([1015, 1057, 1085])
  expect(issuesOfBranch('2232-2193-suite-stats')).toEqual([2232, 2193])
  expect(issuesOfBranch('m80-4356-phase2-parts45')).toEqual([4356])
  expect(issuesOfBranch('probe-4106-phase0c-rows')).toEqual([4106])
  expect(issuesOfBranch('collapse-4030-phase-2')).toEqual([4030])
  expect(issuesOfBranch('fix-99-phase5-backlog')).toEqual([99])
  expect(issuesOfBranch('ci-p0-594-595-597-689')).toEqual([594, 595, 597, 689])
  expect(issuesOfBranch('fix_1282.stale')).toEqual([1282])
})

test('the main working tree is the first git lists', () => {
  expect(mainOf('worktree /a/b\nHEAD x\n\nworktree /a/b/.claude/worktrees/c\n')).toBe('/a/b')
  expect(mainOf(`worktree ${'/Users'}/x/Documents/Documents - Dan’s MacBook Pro/Bidspoke\nHEAD x\n`)).toBe(`${'/Users'}/x/Documents/Documents - Dan’s MacBook Pro/Bidspoke`)
  expect(mainOf('')).toBe(null)
})

test('the default branch is the one origin/HEAD names, else main or master', () => {
  expect(isDefaultBranch('main', 'main')).toBe(true)
  expect(isDefaultBranch('trunk', 'trunk')).toBe(true)
  expect(isDefaultBranch('main', 'trunk')).toBe(false)
  expect(isDefaultBranch('master', null)).toBe(true)
  expect(isDefaultBranch('978-x', null)).toBe(false)
})

test('a worktree on an issue branch: its project, branch, default and issues, from three reads at once', async () => {
  const g = gitSays({})
  expect(await readBranch(`${'/Users'}/x/Apps/slate/.claude/worktrees/a1`, g.run)).toEqual({
    root: `${'/Users'}/x/Apps/slate/.claude/worktrees/a1`,
    main: `${'/Users'}/x/Apps/slate`,
    branch: '978-design-round-guard',
    defaultBranch: 'main',
    isDefault: false,
    issues: [978],
  })
  expect(g.asked.length).toBe(3)
})

test('the default branch with origin/HEAD unset, or unreadable, falls back to main and master', async () => {
  const unset = await readBranch('/r', gitSays({ branch: ok('master\n'), head: failed('fatal: ref refs/remotes/origin/HEAD is not a symbolic ref') }).run)
  expect(unset).toMatchObject({ branch: 'master', defaultBranch: null, isDefault: true, issues: [] })
  const broken = await readBranch('/r', gitSays({ branch: ok('main\n'), head: 'throws' }).run)
  expect(broken).toMatchObject({ branch: 'main', defaultBranch: null, isDefault: true })
})

test('a branch git cannot read, a detached head, or no main working tree is unreadable, saying which', async () => {
  expect(await readBranch('/r', gitSays({ branch: failed('fatal: not a git repository') }).run)).toEqual({ root: '/r', main: `${'/Users'}/x/Apps/slate`, unreadable: 'git could not read the branch: fatal: not a git repository' })
  expect(await readBranch('/r', gitSays({ branch: ok('\n') }).run)).toEqual({ root: '/r', main: `${'/Users'}/x/Apps/slate`, unreadable: 'a detached head names no branch', isDetached: true })
  expect(await readBranch('/r', gitSays({ worktrees: failed('fatal: bad config') }).run)).toEqual({ root: '/r', main: null, unreadable: 'git could not list its worktrees: fatal: bad config' })
  expect(await readBranch('/r', gitSays({ worktrees: ok('') }).run)).toEqual({ root: '/r', main: null, unreadable: 'git named no main working tree' })
  // A git that cannot be started at all is unreadable too, never an empty branch.
  const dead: Run = async () => {
    throw new Error('spawn git ENOENT')
  }
  expect(await readBranch('/r', dead)).toEqual({ root: '/r', main: null, unreadable: 'git could not list its worktrees: spawn git ENOENT' })
})

// #1210: a rebase in progress leaves the head detached, and the design round guard then refused an
// edit for "a detached head names no branch" though the worktree's branch named its issue. git
// records the branch being rebased, so that is the branch, for either kind of rebase.
test('a rebase in progress reads as the branch being rebased, for either kind of rebase', async () => {
  for (const kind of ['rebase-merge', 'rebase-apply'] as const) {
    const g = gitSays({ branch: ok('\n'), rebasing: { kind, headName: 'refs/heads/fix/1205-shared-login-follower' } })
    expect(await readBranch('/r', g.run)).toMatchObject({ root: '/r', branch: 'fix/1205-shared-login-follower', isDefault: false, issues: [1205] })
  }
})

// In a worktree git names the notes by an absolute path under the main checkout (measured on a real
// conflicted rebase), which is the case #1210 was found in.
test('a rebase in progress in a worktree reads as its branch, from notes named by an absolute path', async () => {
  for (const kind of ['rebase-merge', 'rebase-apply'] as const) {
    const g = gitSays({ branch: ok('\n'), rebasing: { kind, headName: 'refs/heads/fix/1205-shared-login-follower', inWorktree: true } })
    expect(await readBranch('/r', g.run)).toMatchObject({ branch: 'fix/1205-shared-login-follower', issues: [1205] })
  }
})

test('a detached head with no rebase in progress, or notes naming no branch, is still unreadable', async () => {
  expect(await readBranch('/r', gitSays({ branch: ok('\n') }).run)).toMatchObject({ unreadable: 'a detached head names no branch' })
  expect(await readBranch('/r', gitSays({ branch: ok('\n'), rebasing: { kind: 'rebase-merge', headName: 'detached HEAD' } }).run)).toMatchObject({ unreadable: 'a detached head names no branch' })
})

// The area check passes an edit in a checkout with a detached head, said in its log, and holds one
// whose branch git failed to read, so the two must not be told apart by their words (#4469).
test('a detached head is marked as one, and a read git failed is not', async () => {
  expect(await readBranch('/r', gitSays({ branch: ok('\n') }).run)).toMatchObject({ isDetached: true })
  expect(await readBranch('/r', gitSays({ branch: failed('fatal: not a git repository') }).run)).not.toHaveProperty('isDetached')
  expect(await readBranch('/r', gitSays({ worktrees: failed('fatal: bad config') }).run)).not.toHaveProperty('isDetached')
})

// #4469: the answer for a checkout is kept, and stands for as long as the files it was read from say
// what they said. On a busy Mac every git start and every look at the disk waits its turn behind the
// session's other work, and a lookup of several of them, one after another, ran past the 10 seconds a
// call to the kit is given. A repeat ask starts no process: it reads the kept files, all at once.
const MAIN = `${'/Users'}/x/Apps/slate`
const TREE = `${MAIN}/.claude/worktrees/a1`
const HEAD = `${MAIN}/.git/worktrees/a1/HEAD`
const ORIGIN = `${MAIN}/.git/refs/remotes/origin/HEAD`
// A reftable checkout's HEAD file, and the lists of tables its refs are kept in: the worktree's own,
// which holds its HEAD, and the repository's, which holds every branch and origin/HEAD.
const STAND_IN = 'ref: refs/heads/.invalid\n'
const LIST = `${MAIN}/.git/worktrees/a1/reftable/tables.list`
const SHARED = `${MAIN}/.git/reftable/tables.list`
const NAMES = 'rev-parse --path-format=absolute --git-path HEAD --git-path refs/remotes/origin/HEAD --git-path reftable/tables.list --git-common-dir'
/**
 * `reftable` keeps the refs in tables: HEAD holds the stand-in, no file names origin/HEAD, and the
 * default branch is `state.origin`. `names` is a git that cannot name the files, or names only the
 * first two. `rebasing` is the branch a rebase's notes name while git itself names none.
 */
const keptWorld = (init: { files?: Record<string, string>; branch?: string; names?: 'fails' | 'two'; reftable?: boolean; rebasing?: string } = {}) => {
  const files: Record<string, string> = {
    [`${TREE}/.git`]: `gitdir: ${MAIN}/.git/worktrees/a1\n`,
    [HEAD]: 'ref: refs/heads/978-design-round-guard\n',
    [ORIGIN]: 'ref: refs/remotes/origin/main\n',
    ...(init.reftable ? { [HEAD]: STAND_IN, [LIST]: '0x000000000001-0x000000000003-65c1bbfd.ref\n', [SHARED]: '0x000000000001-0x000000000006-36b52ac0.ref\n' } : {}),
    ...init.files,
  }
  if (init.reftable) delete files[ORIGIN]
  const dirs = new Set([`${MAIN}/.git`])
  const state: { branch: string; failing: boolean; origin: string | null } = { branch: init.branch ?? '978-design-round-guard', failing: false, origin: 'main' }
  // What happens once git has read the branch and before it answers: a ref written meanwhile.
  const ctl: { after?: () => void } = {}
  const asked: string[] = []
  const reads: string[] = []
  const run: Run = async argv => {
    if (argv[0] === 'cat') return init.rebasing !== undefined && argv[1] === `${TREE}/.git/rebase-merge/head-name` ? ok(`refs/heads/${init.rebasing}\n`) : failed(`cat: ${argv[1]}: No such file or directory`)
    const sub = argv.slice(3).join(' ')
    asked.push(sub)
    if (sub === 'branch --show-current') {
      const said = ok(`${state.branch}\n`)
      const after = ctl.after
      ctl.after = undefined
      after?.()
      return said
    }
    if (sub === 'worktree list --porcelain') return ok(`worktree ${MAIN}\nHEAD abc\nbranch refs/heads/main\n`)
    if (sub === 'symbolic-ref --short refs/remotes/origin/HEAD') {
      if (init.reftable) return state.origin === null ? failed('fatal: ref refs/remotes/origin/HEAD is not a symbolic ref') : ok(`origin/${state.origin}\n`)
      const text = files[ORIGIN]
      return text === undefined ? failed('fatal: ref refs/remotes/origin/HEAD is not a symbolic ref') : ok(`${text.trim().replace('ref: refs/remotes/', '')}\n`)
    }
    if (sub === NAMES) {
      if (init.names === 'fails') return failed('fatal: unknown option --path-format=absolute')
      const folder = argv[2] === MAIN ? `${MAIN}/.git` : `${MAIN}/.git/worktrees/a1`
      if (init.names === 'two') return ok(`${folder}/HEAD\n${ORIGIN}\n`)
      return ok(`${folder}/HEAD\n${ORIGIN}\n${folder}/reftable/tables.list\n${MAIN}/.git\n`)
    }
    if (sub.startsWith('rev-parse --git-path rebase-merge')) return ok('.git/rebase-merge/head-name\n.git/rebase-apply/head-name\n')
    return failed(`unexpected: ${argv.join(' ')}`)
  }
  const disk = {
    read: async (path: string) => {
      reads.push(path)
      if (state.failing) throw new Error(`EIO: ${path}`)
      const text = files[path]
      if (text === undefined) throw new Error(`ENOENT: ${path}`)
      return text
    },
    exists: async (path: string) => {
      reads.push(path)
      if (state.failing) throw new Error(`EIO: ${path}`)
      return files[path] !== undefined || dirs.has(path)
    },
    kind: async (path: string) => {
      if (state.failing) throw new Error(`EIO: ${path}`)
      return dirs.has(path) ? 'dir' : files[path] !== undefined ? 'file' : 'none'
    },
  }
  const kept = { disk, cache: branchCache() }
  const at = (root = TREE) => branchAt(`${root}/src/page.tsx`, async () => root, run, kept)
  return { files, state, ctl, asked, reads, kept, at }
}
const ANSWER = { root: TREE, main: MAIN, branch: '978-design-round-guard', defaultBranch: 'main', isDefault: false, issues: [978] }

test('a checkout asked about again is answered from what was kept, and git is asked nothing', async () => {
  const w = keptWorld()
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked.length).toBe(4)
  w.asked.length = 0
  w.reads.length = 0
  expect(await w.at()).toEqual(ANSWER)
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked).toEqual([])
  // Each repeat ask reads the three files the answer stands on, and nothing else.
  expect(w.reads.sort()).toEqual([`${TREE}/.git`, `${TREE}/.git`, HEAD, HEAD, ORIGIN, ORIGIN].sort())
})

test('a kept answer handed out is a copy, so a caller changing it changes no later answer', async () => {
  const w = keptWorld()
  await w.at()
  const first = await w.at()
  if (first && 'issues' in first) first.issues.push(1)
  expect(await w.at()).toEqual(ANSWER)
})

test('a branch switched since, HEAD naming another ref, is asked of git again and the new answer kept', async () => {
  const w = keptWorld()
  await w.at()
  w.files[HEAD] = 'ref: refs/heads/fix/1205-login\n'
  w.state.branch = 'fix/1205-login'
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ branch: 'fix/1205-login', issues: [1205] })
  expect(w.asked.length).toBe(4)
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ branch: 'fix/1205-login' })
  expect(w.asked).toEqual([])
})

test('a default branch named since, or renamed, is asked of git again', async () => {
  const w = keptWorld()
  delete w.files[ORIGIN]
  expect(await w.at()).toMatchObject({ defaultBranch: null })
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ defaultBranch: null })
  expect(w.asked).toEqual([])
  w.files[ORIGIN] = 'ref: refs/remotes/origin/trunk\n'
  expect(await w.at()).toMatchObject({ defaultBranch: 'trunk' })
  expect(w.asked.length).toBe(4)
  w.files[ORIGIN] = 'ref: refs/remotes/origin/main\n'
  expect(await w.at()).toMatchObject({ defaultBranch: 'main' })
})

test('a worktree folder pointed at another git folder since is asked of git again', async () => {
  const w = keptWorld()
  await w.at()
  w.files[`${TREE}/.git`] = `gitdir: /elsewhere/.git/worktrees/a1\n`
  w.asked.length = 0
  await w.at()
  expect(w.asked.length).toBe(4)
})

test('a main checkout, whose .git is a folder, is kept on HEAD and origin/HEAD alone', async () => {
  const w = keptWorld({ files: { [`${MAIN}/.git/HEAD`]: 'ref: refs/heads/main\n' }, branch: 'main' })
  expect(await w.at(MAIN)).toMatchObject({ root: MAIN, branch: 'main', isDefault: true })
  w.asked.length = 0
  w.reads.length = 0
  expect(await w.at(MAIN)).toMatchObject({ root: MAIN, branch: 'main' })
  expect(w.asked).toEqual([])
  expect(w.reads.sort()).toEqual([`${MAIN}/.git/HEAD`, ORIGIN].sort())
})

test('an answer the files do not bear out is never kept: a detached head, a rebase, a checkout whose HEAD file is a stand-in', async () => {
  // A rebase leaves a commit in HEAD while git names the branch being rebased.
  const rebase = keptWorld({ files: { [HEAD]: 'abc123\n' } })
  await rebase.at()
  rebase.asked.length = 0
  await rebase.at()
  expect(rebase.asked.length).toBe(4)
  // A HEAD file holding the stand-in, with no list of tables beside it, bears nothing out.
  const reftable = keptWorld({ files: { [HEAD]: STAND_IN } })
  await reftable.at()
  reftable.asked.length = 0
  await reftable.at()
  expect(reftable.asked.length).toBe(4)
  const detached = keptWorld({ branch: '' })
  expect(await detached.at()).toMatchObject({ unreadable: 'a detached head names no branch' })
  expect(detached.kept.cache.size).toBe(0)
})

test('a git that cannot name the files keeps nothing, and answers as before', async () => {
  const w = keptWorld({ names: 'fails' })
  expect(await w.at()).toEqual(ANSWER)
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked.length).toBe(8)
  expect(w.kept.cache.size).toBe(0)
})

test('a disk that cannot be read is never an answer from memory: git is asked', async () => {
  const w = keptWorld()
  await w.at()
  w.state.failing = true
  w.asked.length = 0
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked.length).toBe(4)
})

test('no more checkouts are kept than the bound, the oldest dropped first', async () => {
  const w = keptWorld()
  for (let i = 0; i < KEPT_MAX + 5; i++) w.kept.cache.set(`/old/${i}`, { answer: { ...ANSWER, root: `/old/${i}` }, files: [] })
  await w.at()
  expect(w.kept.cache.size).toBe(KEPT_MAX)
  expect(w.kept.cache.has('/old/0')).toBe(false)
  expect(w.kept.cache.has(TREE)).toBe(true)
})

// ---- A reftable checkout (#4831) ----
//
// Its HEAD file holds a fixed stand-in and no file names its branch, so its answer stands on git's
// lists of tables, each rewritten by every ref written to it: the checkout's own by a branch switch
// there, the repository's by a branch or a default branch written anywhere in it. The layout is
// measured on a real repository in tests/test-mod-reftable-branch.sh.

test('a reftable checkout is kept once its lists read the same before git was asked as after, and is answered with no process from then on', async () => {
  const w = keptWorld({ reftable: true })
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked.length).toBe(4)
  // The first ask could not read the lists before git was asked, so the second proves it.
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked.length).toBe(8)
  w.asked.length = 0
  w.reads.length = 0
  expect(await w.at()).toEqual(ANSWER)
  expect(await w.at()).toEqual(ANSWER)
  expect(w.asked).toEqual([])
  expect(w.reads.sort()).toEqual([`${TREE}/.git`, `${TREE}/.git`, HEAD, HEAD, LIST, LIST, SHARED, SHARED].sort())
})

test('a branch switched in a reftable checkout, its own list rewritten and its HEAD file as it was, is asked of git again and the new answer kept', async () => {
  const w = keptWorld({ reftable: true })
  await w.at()
  await w.at()
  w.files[LIST] = '0x000000000001-0x000000000004-f2d253c0.ref\n'
  w.state.branch = 'fix/1205-login'
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ branch: 'fix/1205-login', issues: [1205] })
  expect(w.asked.length).toBe(4)
  expect(w.files[HEAD]).toBe(STAND_IN)
  // The lists read before this ask were the ones read after it, so one ask keeps it.
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ branch: 'fix/1205-login' })
  expect(w.asked).toEqual([])
})

test('a default branch named in a reftable repository, its shared list rewritten, is asked of git again', async () => {
  const w = keptWorld({ reftable: true })
  await w.at()
  await w.at()
  w.files[SHARED] = '0x000000000001-0x000000000008-dcd49ca6.ref\n'
  w.state.origin = 'trunk'
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ defaultBranch: 'trunk' })
  expect(w.asked.length).toBe(4)
})

test('a main reftable checkout stands on its HEAD file and the one list, which is its own and the shared one', async () => {
  const w = keptWorld({ reftable: true, files: { [`${MAIN}/.git/HEAD`]: STAND_IN }, branch: 'main' })
  await w.at(MAIN)
  await w.at(MAIN)
  w.asked.length = 0
  w.reads.length = 0
  expect(await w.at(MAIN)).toMatchObject({ root: MAIN, branch: 'main', isDefault: true })
  expect(w.asked).toEqual([])
  expect(w.reads.sort()).toEqual([`${MAIN}/.git/HEAD`, SHARED].sort())
})

for (const [name, init, breakIt] of [
  ['its own list cannot be read', {}, (w: ReturnType<typeof keptWorld>) => void delete w.files[LIST]],
  ['the shared list cannot be read', {}, (w: ReturnType<typeof keptWorld>) => void delete w.files[SHARED]],
  ['a list is empty', {}, (w: ReturnType<typeof keptWorld>) => void (w.files[LIST] = '\n')],
  ['git names no list', { names: 'two' }, () => undefined],
] as const)
  test(`the stand-in in a reftable HEAD file keeps nothing by itself: when ${name}, git is asked every time`, async () => {
    const w = keptWorld({ reftable: true, ...init })
    breakIt(w)
    for (let i = 0; i < 3; i++) expect(await w.at()).toEqual(ANSWER)
    expect(w.asked.length).toBe(12)
    expect(w.kept.cache.size).toBe(0)
  })

test('a ref written while git was answering leaves a reftable answer unkept, and the next ask reads the branch it moved to', async () => {
  const w = keptWorld({ reftable: true })
  await w.at()
  await w.at()
  // A commit drops the kept answer, and a switch lands after git read the branch and before the lists were read again.
  w.files[LIST] = '0x000000000001-0x000000000004-f2d253c0.ref\n'
  w.ctl.after = () => {
    w.files[LIST] = '0x000000000001-0x000000000005-3cd228fc.ref\n'
    w.state.branch = 'fix/1205-login'
  }
  expect(await w.at()).toMatchObject({ branch: '978-design-round-guard' })
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ branch: 'fix/1205-login', issues: [1205] })
  expect(w.asked.length).toBe(4)
  w.asked.length = 0
  expect(await w.at()).toMatchObject({ branch: 'fix/1205-login' })
  expect(w.asked).toEqual([])
})

test('a branch only a rebase names is never kept for a reftable checkout, whose lists a rebase given up need not rewrite', async () => {
  const w = keptWorld({ reftable: true, branch: '', rebasing: '978-design-round-guard' })
  for (let i = 0; i < 3; i++) {
    w.asked.length = 0
    expect(await w.at()).toEqual(ANSWER)
    expect(w.asked.length).toBe(5)
  }
})
