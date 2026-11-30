import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { RECORDING_ONLY, fetchedAt, noMergeDriver, opensCall, plainMerge, remoteDefaultRef, typedWords } from '../hooks/mains-own.ts'
import { call, refusalOf, withKit, world } from './world.ts'

// #3932: a reviewer checking a pull request's merge with main works in a throwaway worktree on a
// detached head, which names no branch, so the default branch was never looked for there and every
// look changing file main's own commits had changed was held. On a detached head a plain merge of
// one commit is read by which side the change comes from: where every commit it brings in is
// already on the remote's default branch, as the checkout last fetched it, nothing is asked. Each
// answer git gives below is what git 2.51.1 printed in a throwaway repository.
const TIP = 'd'.repeat(40)
const C1 = '1'.repeat(40)
const C2 = '2'.repeat(40)
const MAIN_REF = 'refs/remotes/origin/main'
const DIFF = 'diff --name-status -z --no-renames'
const HEAD_AT = 'rev-parse --symbolic-full-name HEAD refs/remotes/origin/HEAD'
const MAIN_LOG = `log -g -n 1 --format=%H%x00%gs ${MAIN_REF} --`
const TRUE_BASE = '--no-replace-objects merge-base'
const REPLACE_REFS = 'for-each-ref --count=1 --format=%(refname) refs/replace'
const MERGE_SETTINGS = 'config --get-regexp ^(merge\\.default|pull\\.twohead|pull\\.octopus|branch\\.HEAD\\.mergeoptions)$'
const ATTRS = 'check-attr -z merge --'
const LOOK_FILE = 'app/globals.css'
const LOOK_DIFF = `M\0${LOOK_FILE}\0M\0docs/notes.md\0`
const NO_BRANCH = 'could not tell which issue or branch'
type World = ReturnType<typeof world>
const knows = (w: World, name: string, sha: string) => {
  w.gitSays[`/w/slate rev-parse --verify --quiet ${name}^{commit}`] = `${sha}\n`
}
// A detached head in /w/slate whose remote's default branch was last fetched at TIP, and for each
// commit named the newest commit it shares with that one, asked with replace refs and grafts off.
const detached = (w: World, shares: Record<string, string>) => {
  w.branches['/w/slate'] = ''
  knows(w, MAIN_REF, TIP)
  w.gitSays[`/w/slate ${HEAD_AT}`] = `HEAD\n${MAIN_REF}\n`
  w.gitSays[`/w/slate ${MAIN_LOG}`] = `${TIP}\0fetch --quiet --no-tags origin main: fast-forward\n`
  for (const [commit, base] of Object.entries(shares)) w.gitSays[`/w/slate ${TRUE_BASE} ${commit} ${TIP}`] = `${base}\n`
  w.gitSays[`/w/slate ${ATTRS} ${LOOK_FILE}`] = `${LOOK_FILE}\0merge\0unspecified\0`
}
// The guard's log lines saying a merge into a detached head was not asked about the stylesheet.
const mainsOwn = (w: World) => w.logged.filter(l => l.text.includes('into a detached head') && l.text.includes(LOOK_FILE) && l.text.includes(`(${MAIN_REF} at ${TIP.slice(0, 12)}, as last fetched)`))

test('#3932: on a detached head, a plain merge of a commit already on the default branch runs unasked for a look changing file', withKit, async ($, on) => {
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  knows(w, 'origin/main~3', C1)
  knows(w, 'v1', C1)
  knows(w, TIP, TIP)
  detached(w, { [TIP]: TIP, [C1]: C1 })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = LOOK_DIFF
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = LOOK_DIFF
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge --no-ff --no-commit origin/main' }))).toBe('')
  expect(w.ran.length).toBe(1)
  // Every question changes nothing and none reaches the network. The history question is put with
  // replace refs switched off and no graft file, so neither can place a commit on the default branch.
  // Left out: what mod-kit's branch reader asks of every checkout, and what it asks about a rebase
  // under way. Its question about the detached head, asked for this rule, is in the list.
  expect(w.gitRuns.filter(g => !/ (branch|worktree|symbolic-ref) /.test(g) && !g.includes(' --git-path '))).toEqual([
    `git -C /w/slate rev-parse --verify --quiet origin/main^{commit}`,
    `git -C /w/slate ${DIFF} HEAD...${TIP}`,
    `git -C /w/slate ${HEAD_AT}`,
    `git -C /w/slate rev-parse --verify --quiet ${MAIN_REF}^{commit}`,
    `git -C /w/slate ${MAIN_LOG}`,
    `git -C /w/slate ${REPLACE_REFS}`,
    `GIT_GRAFT_FILE=/dev/null git -C /w/slate ${TRUE_BASE} ${TIP} ${TIP}`,
    `git -C /w/slate ${MERGE_SETTINGS}`,
    `git -C /w/slate ${ATTRS} ${LOOK_FILE}`,
  ])
  expect(w.gitRuns.map(g => String(g.split(' -C /w/slate ')[1]).replace('--no-replace-objects ', '').split(' ')[0] ?? '').filter(sub =>['fetch', 'pull', 'push', 'ls-remote', 'remote'].includes(sub))).toEqual([])
  // The commit is judged, whatever names it: an older commit of the default branch, a tag on one,
  // its whole id, the same merge with its folder written out, and one with a command after it.
  const commands = ['git merge origin/main~3', 'git merge --no-edit v1', `git merge ${TIP}`, 'git -C /w/slate merge --no-ff --no-commit origin/main', 'git merge --ff-only origin/main && git status']
  const asked: string[] = []
  for (const command of commands) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(1 + commands.length)
  expect(w.cards).toEqual([])
  // Nothing of Dan's is recorded for it, and each skip is in the guard's log, naming the file, the
  // command and the commit of the default branch it was read against.
  expect(Object.keys(w.store).filter(k => k.startsWith('auto:') || k.includes('issue:'))).toEqual([])
  expect(mainsOwn(w).length).toBe(1 + commands.length)
  expect(mainsOwn(w)[0]?.text).toContain('`git merge --no-ff --no-commit origin/main`')
  expect(w.logged.some(l => l.text.includes('docs/notes.md'))).toBe(false)
})

test("#3932: on a detached head a merge is still held wherever the guard cannot be sure every look change it brings is the default branch's own", withKit, async ($, on) => {
  const env: Record<string, string> = {}
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' }, env })
  knows(w, 'origin/main', TIP)
  // pr-branch left the default branch at C2 and changed the stylesheet since; merged-main is a branch that
  // took the default branch's tip in and holds a change of its own on top.
  knows(w, 'pr-branch', C1)
  knows(w, 'merged-main', C2)
  detached(w, { [TIP]: TIP, [C1]: C2, [C2]: TIP })
  for (const commit of [TIP, C1, C2]) w.gitSays[`/w/slate ${DIFF} HEAD...${commit}`] = LOOK_DIFF
  const merge = async (command = 'git merge --no-ff --no-commit origin/main') => refusalOf(await call($, { tool: 'Bash', command }))
  const ran: string[] = []
  // Held for the reason a detached head is held today, or, for a pull, because it fetches first.
  const held = async (what: string, command?: string) => {
    const why = await merge(command)
    if (!why.includes(NO_BRANCH) && !why.includes('fetches before it merges')) ran.push(`${what}: ${why.slice(0, 200) || 'it ran'}`)
  }
  // What it brings is not the default branch's own: a branch's own change, a branch that merged the
  // default branch, and the default branch named beside another commit.
  await held('a branch of its own', 'git merge --no-ff --no-commit pr-branch')
  await held('a branch that merged the default branch', 'git merge --no-ff --no-commit merged-main')
  await held('the default branch beside a branch', 'git merge origin/main pr-branch')
  await held('a branch beside the default branch', 'git merge pr-branch origin/main')
  // FETCH_HEAD is every commit the last fetch marked for merging, and git merges them all, where
  // the guard's own question reads the first alone: here the default branch's commit.
  // A worktree's own FETCH_HEAD, named through the main checkout or another worktree, is held too.
  for (const name of ['FETCH_HEAD', 'fetch_head', 'FETCH_HEAD^0', 'FETCH_HEAD@{0}', 'main-worktree/FETCH_HEAD', 'worktrees/a1/FETCH_HEAD', 'worktrees/a1/fetch_head']) {
    knows(w, name, TIP)
    await held(`what the last fetch brought, named ${name}`, `git merge -q --no-commit ${name}`)
  }
  // The merge is told how to combine the two sides, or given settings of its own, or is no merge,
  // or names more than one folder to run in, or a name a shell may read as more than one.
  knows(w, 'origin/{main,feat}', TIP)
  for (const command of [
    'git -C /w/other -C /w/slate merge origin/main',
    'git -C /w/slate -C . merge origin/main',
    'git merge origin/{main,feat}',
    'git merge -s ours origin/main',
    'git merge --strategy=ours origin/main',
    'git merge -X theirs origin/main',
    'git merge --strategy-option=theirs origin/main',
    'git merge -Xours origin/main',
    'git merge --squash origin/main',
    'git merge --allow-unrelated-histories origin/main',
    'git merge -m joined origin/main',
    'git merge --no-ff --no-commit -- origin/main',
    'git -c merge.default=mine merge origin/main',
    'git --no-replace-objects merge origin/main',
    'git --attr-source=pr-branch merge origin/main',
    'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=merge.default GIT_CONFIG_VALUE_0=mine git merge origin/main',
    '/usr/bin/git merge origin/main',
    'git rebase origin/main',
    'git pull',
    'git pull origin main',
  ])
    await held(command, command)
  // git does not say the head is detached with the remote's default branch recorded as a branch.
  const head = `/w/slate ${HEAD_AT}`
  // A remote HEAD pointing at a local branch or a tag is no branch of the remote, though git's short
  // name for one named origin/main is the default branch's own.
  for (const said of [undefined, 'throws', 'truncated', `refs/heads/x\n${MAIN_REF}\n`, 'HEAD\nrefs/remotes/origin/HEAD\n', 'HEAD\nrefs/heads/main\n', 'HEAD\nrefs/heads/origin/main\n', 'HEAD\nrefs/tags/origin/main\n', `HEAD\n${MAIN_REF}\nmore\n`, 'HEAD\n', { fails: "fatal: ambiguous argument 'refs/remotes/origin/HEAD'" }] as const) {
    if (said === undefined) delete w.gitSays[head]
    else w.gitSays[head] = said
    await held(`where the head stands: ${JSON.stringify(said)}`)
  }
  w.gitSays[head] = `HEAD\n${MAIN_REF}\n`
  // The default branch's commit was never fetched.
  delete w.gitSays[`/w/slate rev-parse --verify --quiet ${MAIN_REF}^{commit}`]
  await held('the default branch was never fetched')
  knows(w, MAIN_REF, TIP)
  // The newest line of the reference's own log is not a fetch that left it at the commit it holds:
  // no log, a reference set by hand, one a push moved, a log that stops at another commit.
  const log = `/w/slate ${MAIN_LOG}`
  const logs = [undefined, '', 'throws', 'truncated', `${TIP}\0\n`, `${TIP}\0update by push\n`, `${TIP}\0fetched by hand\n`, `${C1}\0fetch origin main: fast-forward\n`, `${TIP}\0fetch origin main: fast-forward\n${C1}\0fetch origin main: fast-forward\n`, { fails: 'fatal: bad object' }] as const
  for (const said of logs) {
    if (said === undefined) delete w.gitSays[log]
    else w.gitSays[log] = said
    await held(`the reference's own log: ${JSON.stringify(said)}`)
  }
  w.gitSays[log] = `${TIP}\0fetch --quiet --no-tags origin main: fast-forward\n`
  // git, asked without replace refs or grafts, does not place the commit on the default branch.
  const base = `/w/slate ${TRUE_BASE} ${TIP} ${TIP}`
  for (const said of [undefined, '', 'throws', 'truncated', `${C1}\n`, `${TIP}\n${C1}\n`, { fails: 'fatal: Not a valid object name' }] as const) {
    if (said === undefined) delete w.gitSays[base]
    else w.gitSays[base] = said
    await held(`the shared commit: ${JSON.stringify(said)}`)
  }
  w.gitSays[base] = `${TIP}\n`
  // What replace refs and grafts would say is never taken: the same question asked with them on.
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C1}\n`
  await held('a commit only replace refs place on the default branch', 'git merge --no-ff --no-commit pr-branch')
  // The checkout holds a replace ref, which swaps what any commit holds as the merge reads it, the
  // default branch's own included, or git cannot say whether it holds one.
  const replaced = `/w/slate ${REPLACE_REFS}`
  for (const said of [`refs/replace/${TIP}\n`, `refs/replace/${C2}\n`, '\n', 'throws', 'truncated', { fails: 'fatal: bad ref' }] as const) {
    w.gitSays[replaced] = said
    await held(`replace refs: ${JSON.stringify(said)}`)
  }
  delete w.gitSays[replaced]
  // The session's settings move where git keeps replace refs, to a place that question did not read.
  for (const base of ['refs/elsewhere/', '']) {
    env.GIT_REPLACE_REF_BASE = base
    await held(`replace refs kept under ${JSON.stringify(base)}`)
  }
  delete env.GIT_REPLACE_REF_BASE
  // With replace refs switched off for the session a replace ref still holds the merge.
  env.GIT_NO_REPLACE_OBJECTS = '1'
  w.gitSays[replaced] = `refs/replace/${TIP}\n`
  await held('a replace ref, with replace refs switched off in the session')
  delete w.gitSays[replaced]
  delete env.GIT_NO_REPLACE_OBJECTS
  // The checkout sets how a merge combines files, or names a merge driver for the file.
  const settings = `/w/slate ${MERGE_SETTINGS}`
  // The merge options a checkout sets for a head on no branch apply to this merge, a strategy among them.
  for (const said of ['merge.default mine\n', 'pull.twohead ours\n', 'branch.HEAD.mergeoptions -s ours\n', '', 'throws', 'truncated', { fails: 'fatal: bad config line 3' }, { fails: 'warning: unable to access a config file: Permission denied', code: 1 }] as const) {
    w.gitSays[settings] = said
    await held(`merge settings: ${JSON.stringify(said)}`)
  }
  delete w.gitSays[settings]
  const attrs = `/w/slate ${ATTRS} ${LOOK_FILE}`
  const named = [undefined, '', 'throws', 'truncated', `${LOOK_FILE}\0merge\0mine\0`, `${LOOK_FILE}\0merge\0unset\0`, 'other.ts\0merge\0unspecified\0', `${LOOK_FILE}\0merge\0unspecified\0${LOOK_FILE}\0merge\0mine\0`, { fails: 'fatal: not a git repository' }] as const
  for (const said of named) {
    if (said === undefined) delete w.gitSays[attrs]
    else w.gitSays[attrs] = said
    await held(`the merge attribute: ${JSON.stringify(said)}`)
  }
  w.gitSays[attrs] = `${LOOK_FILE}\0merge\0unspecified\0`
  // Where the branch reader itself fails, the call is held as before, whatever git says of the head.
  w.ctl.branchFails = true
  expect(await merge()).not.toBe('')
  w.ctl.branchFails = false
  // Where git cannot read the branch, as in a folder that is no repository, it cannot say the head
  // is detached either. The guard takes git's own word for that, never the branch reader's sentence.
  w.branches['/w/slate'] = 'UNREADABLE'
  w.gitSays[head] = { fails: 'fatal: not a git repository' }
  await held('git could not read the branch')
  // The reader puts the question about the head only where it read a head on no branch itself, so a
  // checkout it cannot read is held whatever git would say of the head.
  w.gitSays[head] = `HEAD\n${MAIN_REF}\n`
  await held('the reader could not read the checkout, though git would call the head detached')
  w.branches['/w/slate'] = ''
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  expect(mainsOwn(w)).toEqual([])
  // With every answer in place the merge runs, so each case above was held for the one thing it changed.
  expect(await merge()).toBe('')
  expect(await merge('git merge --no-edit origin/main')).toBe('')
  w.gitSays[log] = `${TIP}\0pull origin main: fast-forward\n`
  expect(await merge()).toBe('')
  expect(w.ran.length).toBe(3)
})

test('#3932: on a detached head every look changing file a merge brings is asked for its merge driver, and one driver holds the merge', withKit, async ($, on) => {
  const SECOND = 'app/page.module.css'
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n', [`/w/slate/${SECOND}`]: 'b{}\n' } })
  knows(w, 'origin/main', TIP)
  detached(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = `M\0${LOOK_FILE}\0M\0${SECOND}\0M\0docs/notes.md\0`
  const both = `/w/slate ${ATTRS} ${LOOK_FILE} ${SECOND}`
  const attr = (file: string, value = 'unspecified') => `${file}\0merge\0${value}\0`
  // The first file has no driver and the second has one: asked about the first alone, the merge would run.
  w.gitSays[both] = attr(LOOK_FILE) + attr(SECOND, 'mine')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge --no-ff --no-commit origin/main' }))).toContain(NO_BRANCH)
  expect(w.ran).toEqual([])
  w.gitSays[both] = attr(LOOK_FILE) + attr(SECOND)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge --no-ff --no-commit origin/main' }))).toBe('')
  expect(w.ran.length).toBe(1)
  expect(w.gitRuns.filter(g => g.includes(' check-attr '))).toEqual([`git -C ${both}`, `git -C ${both}`])
  expect(w.logged.filter(l => l.text.includes('into a detached head') && l.text.includes(`${LOOK_FILE}, ${SECOND}`)).length).toBe(1)
})

test('#3932: a merge held on a detached head says which check kept it from passing, and what a fetch does for the reference log', withKit, async ($, on) => {
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  knows(w, 'pr-branch', C1)
  knows(w, 'FETCH_HEAD', TIP)
  detached(w, { [TIP]: TIP, [C1]: C2 })
  for (const commit of [TIP, C1]) w.gitSays[`/w/slate ${DIFF} HEAD...${commit}`] = LOOK_DIFF
  const why = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const NOT_OWN = "nor was the merge passed as the default branch's own: "
  // A new clone has no line in the reference's log, and a fetch that brings nothing writes none.
  const log = `/w/slate ${MAIN_LOG}`
  w.gitSays[log] = ''
  const unfetched = await why('git merge --no-ff --no-commit origin/main')
  expect(unfetched).toContain(NO_BRANCH)
  expect(unfetched).toContain(`(a detached head names no branch; ${NOT_OWN}the newest line of the log of ${MAIN_REF} does not say a fetch or a pull left it at the commit it holds, as after a new clone, a push or an expired log; \`git fetch\` writes that line when it brings a new commit of the default branch, and not when it brings none)`)
  w.gitSays[log] = `${TIP}\0update by push\n`
  expect(await why('git merge origin/main')).toContain('`git fetch` writes that line when it brings a new commit')
  w.gitSays[log] = `${TIP}\0fetch --quiet --no-tags origin main: fast-forward\n`
  // The other checks name themselves and promise no cure.
  const branch = await why('git merge pr-branch')
  expect(branch).toContain(`${NOT_OWN}git did not place the commit on ${MAIN_REF}, asked with replace refs and grafts off)`)
  expect(branch).not.toContain('git fetch')
  expect(await why('git merge FETCH_HEAD')).toContain(`${NOT_OWN}the command is not a plain \`git merge\` of one commit, typed as it runs)`)
  expect(await why('env git merge origin/main')).toContain(`${NOT_OWN}the command is not a plain \`git merge\` of one commit, typed as it runs)`)
  w.gitSays[`/w/slate ${REPLACE_REFS}`] = `refs/replace/${TIP}\n`
  expect(await why('git merge origin/main')).toContain(`${NOT_OWN}the checkout holds a replace ref, or git could not say)`)
  delete w.gitSays[`/w/slate ${REPLACE_REFS}`]
  // A rebase is held as before and is no merge, so its hold says nothing of one.
  const rebase = await why('git rebase origin/main')
  expect(rebase).toContain('(a detached head names no branch)')
  expect(rebase).not.toContain('nor was the merge')
  // An edit of the same file on a detached head is no merge, and says nothing of one.
  const edit = refusalOf(await call($, { tool: 'Write', file_path: `/w/slate/${LOOK_FILE}`, content: 'a{color:red}\n' }))
  expect(edit).toContain('(a detached head names no branch)')
  expect(edit).not.toContain('nor was the merge')
  expect(w.ran).toEqual([])
})

test('#3932: with GIT_REPLACE_REF_BASE set the hold names that setting, before the checkout is asked for a replace ref where git would not keep one', withKit, async ($, on) => {
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' }, env: { GIT_REPLACE_REF_BASE: 'refs/elsewhere/' } })
  knows(w, 'origin/main', TIP)
  detached(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = LOOK_DIFF
  // Both checks would fail: the setting is the one named, since the question after it reads a place the setting moved.
  w.gitSays[`/w/slate ${REPLACE_REFS}`] = `refs/replace/${TIP}\n`
  const why = refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))
  expect(why).toContain('GIT_REPLACE_REF_BASE is set, so replace refs may be kept where the guard does not read')
  expect(why).not.toContain('the checkout holds a replace ref')
  expect(w.gitRuns.filter(g => g.includes(REPLACE_REFS))).toEqual([])
  expect(w.gitRuns.some(g => g.includes(MAIN_LOG))).toBe(true)
  expect(w.ran).toEqual([])
})

test('#3932: a plain merge is git, the folder it runs in, recording options and one name, and nothing else', () => {
  const words = (command: string) => command.split(' ')
  const plain = ['git merge origin/main', 'git merge --no-ff --no-commit origin/main', 'git -C /w/slate merge -q --ff-only origin/main', 'git -C slate merge --no-edit --no-stat abc1234', 'git merge ORIG_HEAD --no-commit']
  expect(plain.filter(c => !plainMerge(words(c)))).toEqual([])
  const not = [
    'git merge',
    // More than one folder: the checkout the last names alone is not always the one git runs in.
    'git -C /w -C slate merge --no-edit --no-stat abc1234',
    'git -C /w/other -C . merge origin/main',
    'git -C /w/slate -C /w/slate merge origin/main',
    // A brace: one name as written, and more than one once a shell has read it.
    'git merge origin/{main,feat}',
    'git merge {origin/main,feat}',
    'git merge origin/main{,}',
    'git merge origin/main}',
    'git merge origin/main@{1}',
    'git merge FETCH_HEAD',
    'git merge FETCH_HEAD --no-commit',
    'git merge fetch_head',
    'git merge FETCH_HEAD^0',
    'git merge FETCH_HEAD~0',
    'git merge FETCH_HEAD@{0}',
    'git merge main-worktree/FETCH_HEAD',
    'git merge worktrees/a1/FETCH_HEAD',
    'git merge worktrees/a1/fetch_head^0',
    'git merge xFETCH_HEADx',
    'git merge --no-ff',
    'git merge origin/main other',
    'git merge -s ours origin/main',
    'git merge -sours origin/main',
    'git merge -X theirs origin/main',
    'git merge --strategy-option=theirs origin/main',
    'git merge --squash origin/main',
    'git merge --no-com origin/main',
    'git merge -qn origin/main',
    'git merge -- origin/main',
    'git merge - ',
    'git -c merge.default=mine merge origin/main',
    'git --no-replace-objects merge origin/main',
    'git --git-dir=/w/other/.git merge origin/main',
    'git -C merge',
    'git rebase origin/main',
    'git pull origin main',
    '/usr/bin/git merge origin/main',
    'gitx merge origin/main',
    'merge origin/main',
  ]
  expect(not.filter(c => plainMerge(words(c)))).toEqual([])
  // A setting on the command can hand git a merge driver or a strategy, whatever its words are.
  const merge = words('git merge origin/main')
  expect(plainMerge(merge, { env: ['GIT_CONFIG_COUNT=1'] })).toBe(false)
  expect(plainMerge(merge, { env: [] })).toBe(true)
  // Behind a program that hands git the same words, settings and folder it is the same merge,
  // where the call's text shows the program was typed as a bare name.
  const typedBehind = (behind: string[]) => `${[...behind, 'git merge origin/main'].join(' ')}`
  const same = [['rtk'], ['nice'], ['nohup'], ['time'], ['timeout'], ['gtimeout'], ['rtk', 'nice'], []]
  expect(same.filter(behind => !plainMerge(merge, { behind, typed: typedBehind(behind) }))).toEqual([])
  // Behind any other it is not: one that can add names, change the settings, the folder or the git that runs, or a shell.
  const other = [['xargs'], ['env'], ['sudo'], ['doas'], ['command'], ['exec'], ['stdbuf'], ['caffeinate'], ['setsid'], ['flock'], ['ionice'], ['arch'], ['bash'], ['sh'], ['zsh'], ['find'], ['rtk', 'env'], ['nice', 'xargs'], ['constructor'], ['']]
  expect(other.filter(behind => plainMerge(merge, { behind, typed: typedBehind(behind) }))).toEqual([])
  // A program named by a path is any file of that name: the reader is handed the last part of the
  // path alone, so the call's own text must show every such program typed with no slash.
  const byPath = ['./nice git merge origin/main', '/usr/bin/nice git merge origin/main', 'bin/rtk git merge origin/main', '~/bin/time git merge origin/main', 'nice ./rtk git merge origin/main', 'cd /w/slate && ./nohup git merge origin/main', 'true;./timeout 5 git merge origin/main', '(/opt/gtimeout 5 git merge origin/main)']
  expect(byPath.filter(typed => plainMerge(merge, { behind: ['nice'], typed }))).toEqual([])
  // A tab or a new line ends a word as a space does, in front of a program typed by a path and
  // behind it, and so do two spaces.
  const blanks = ['./nice\tgit merge origin/main', 'echo a\n\t./nice\tgit merge origin/main', 'nice\t./nohup\tgit merge origin/main', 'nice\t-n\t5\tbin/nohup\tgit\tmerge\torigin/main', './nice\nnice git merge origin/main', 'true\n./nice\ngit merge origin/main', './nice  git merge origin/main', 'nice  ./nohup  git merge origin/main']
  expect(blanks.filter(typed => plainMerge(merge, { behind: ['nice'], typed }))).toEqual([])
  // Each of the shell's own marks ends a word too, glued behind a program typed by a path.
  const glued = ['./nice;nice git merge origin/main', './nice&nice git merge origin/main', './nice|nice git merge origin/main', '(./nice)nice git merge origin/main', './nice(nice git merge origin/main', './nice<in nice git merge origin/main', './nice>log nice git merge origin/main']
  expect(glued.filter(typed => plainMerge(merge, { behind: ['nice'], typed }))).toEqual([])
  // Text a shell rewrites before it runs (a quote, a backslash, a `$`, a backquote) does not show
  // how a program was typed, so behind a program such a call is not plain, wherever the mark is.
  const rewritten = ['"./nice" git merge origin/main', "./ni''ce git merge origin/main", './n\\ice git merge origin/main', '$D/nice git merge origin/main', '`pwd`/nice git merge origin/main', 'nice git merge origin/main && echo "done"', "nice git merge origin/main; echo 'done'"]
  expect(rewritten.filter(typed => plainMerge(merge, { behind: ['nice'], typed }))).toEqual([])
  // Each of the two marks holds by itself, in a call with no word that has a slash and ends in such a name.
  const marked = ['nice git merge origin/main; echo $HOME', 'X=$HOME; nice git merge origin/main', '${N}ice git merge origin/main', 'nice git merge origin/main; echo `date`', '`echo nice` git merge origin/main']
  expect(marked.filter(typed => plainMerge(merge, { behind: ['nice'], typed }))).toEqual([])
  expect([plainMerge(merge, { behind: ['nice'] }), plainMerge(merge, { behind: ['rtk'], typed: '' })]).toEqual([false, false])
  // Typed as it runs, behind nothing, the text is not read: a quote elsewhere in the call changes nothing.
  expect([plainMerge(merge, { typed: 'cd "/w/slate" && git merge origin/main' }), plainMerge(merge, { behind: [], typed: 'echo "$HOME"; git merge origin/main' }), plainMerge(merge)]).toEqual([true, true, true])
  // A path that only holds such a name on its way is no such program. One that ends in it is not
  // told from the program, a folder of that name included, and holds the merge.
  expect(plainMerge(merge, { behind: ['nice'], typed: 'cd /w/nice/x && nice git merge origin/main' })).toBe(true)
  expect(plainMerge(merge, { behind: ['nice'], typed: 'cd /w/nice && nice git merge origin/main' })).toBe(false)
  expect([plainMerge(merge, { xargs: true }), plainMerge(merge, { behind: ['rtk'], proxied: true }), plainMerge(merge, { found: ['.'] }), plainMerge(merge, { found: [] })]).toEqual([false, false, false, false])
})

test('#3932: the options a plain merge may carry are the ones written here and no other, and every other option of git merge holds it', withKit, async ($, on) => {
  // The list itself: an option added to it, or dropped from it, fails here.
  const recording = ['--ff', '--no-ff', '--ff-only', '--commit', '--no-commit', '--edit', '-e', '--no-edit', '--stat', '-n', '--no-stat', '-q', '--quiet', '-v', '--verbose', '--progress', '--no-progress']
  expect([...RECORDING_ONLY].sort()).toEqual([...recording].sort())
  // Every other option `git merge -h` lists (git 2.51.1), with a value where it takes one.
  const others = [
    '--summary',
    '--no-summary',
    '--compact-summary',
    '--no-compact-summary',
    '--log',
    '--log=3',
    '--no-log',
    '--squash',
    '--no-squash',
    '--cleanup=strip',
    '--cleanup strip',
    '--no-cleanup',
    '--rerere-autoupdate',
    '--no-rerere-autoupdate',
    '--verify-signatures',
    '--no-verify-signatures',
    '-s ours',
    '--strategy=ours',
    '--strategy ours',
    '--no-strategy',
    '-X theirs',
    '--strategy-option=theirs',
    '--strategy-option theirs',
    '--no-strategy-option',
    '-m joined',
    '--message=joined',
    '--no-message',
    '-F notes.txt',
    '--file=notes.txt',
    '--into-name=main',
    '--into-name main',
    '--no-into-name',
    '--no-verbose',
    '--no-quiet',
    '--allow-unrelated-histories',
    '--no-allow-unrelated-histories',
    '-S',
    '-Skey',
    '--gpg-sign',
    '--gpg-sign=key',
    '--no-gpg-sign',
    '--autostash',
    '--no-autostash',
    '--overwrite-ignore',
    '--no-overwrite-ignore',
    '--signoff',
    '--no-signoff',
    '--no-verify',
    '--verify',
  ]
  // The options that run no merge at all are no plain merge either.
  const noMerge = ['--abort', '--no-abort', '--quit', '--no-quit', '--continue', '--no-continue']
  expect([...others, ...noMerge].filter(option => plainMerge(['git', 'merge', ...option.split(' '), 'origin/main']))).toEqual([])
  expect([...others, ...noMerge].filter(option => plainMerge(['git', 'merge', 'origin/main', ...option.split(' ')]))).toEqual([])
  // And each is held by the guard itself, on a detached head where the same merge without it runs.
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' } })
  for (const name of ['origin/main', 'strip', 'ours', 'theirs', 'joined', 'notes.txt', 'main']) knows(w, name, TIP)
  detached(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = LOOK_DIFF
  const ran: string[] = []
  for (const option of others) {
    const command = `git merge ${option} origin/main`
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(NO_BRANCH)) ran.push(`${command}: ${why.slice(0, 200) || 'it ran'}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  expect(mainsOwn(w)).toEqual([])
  for (const option of recording) expect([option, refusalOf(await call($, { tool: 'Bash', command: `git merge ${option} origin/main` }))]).toEqual([option, ''])
  expect(w.ran.length).toBe(recording.length)
})

test('#3932: on a detached head a merge behind a program that runs it is plain only where that program can add nothing to it', withKit, async ($, on) => {
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  knows(w, 'pr-branch', C1)
  detached(w, { [TIP]: TIP, [C1]: C2 })
  for (const commit of [TIP, C1]) w.gitSays[`/w/slate ${DIFF} HEAD...${commit}`] = LOOK_DIFF
  // rtk, nice, nohup, time and timeout run the words after them as they are, with the settings and
  // folder they were given, and none has an option that changes either.
  const same = ['rtk git merge --no-ff --no-commit origin/main', 'nice git merge origin/main', 'nice -n 5 git merge origin/main', 'nohup git merge origin/main', 'time git merge origin/main', 'timeout 5 git merge origin/main', 'gtimeout -k 1 5 git merge origin/main', 'rtk nice git merge origin/main']
  const asked: string[] = []
  for (const command of same) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(same.length)
  // xargs hands git more names from its input. env, sudo, doas, command, exec, stdbuf and arch can
  // change the settings, the folder or the git that runs with options the words read here do not
  // show; a shell reads files of its own first; and the rest are not shown to run the same merge.
  const adds = [
    'xargs git merge origin/main',
    'echo pr-branch | xargs git merge origin/main',
    'cat /w/slate/heads.txt | xargs git merge origin/main',
    'nice xargs git merge origin/main',
    'env git merge origin/main',
    'env -u GIT_NO_REPLACE_OBJECTS git merge origin/main',
    'sudo git merge origin/main',
    'doas git merge origin/main',
    'command git merge origin/main',
    'command -p git merge origin/main',
    'exec git merge origin/main',
    'exec -a git-reset git merge origin/main',
    'stdbuf -oL git merge origin/main',
    'caffeinate git merge origin/main',
    'setsid git merge origin/main',
    'flock /w/slate/lock git merge origin/main',
    'ionice -c 3 git merge origin/main',
    'arch -e GIT_CONFIG_COUNT=1 git merge origin/main',
    'bash -c "git merge origin/main"',
    'sh -c "git merge origin/main"',
    'rtk proxy git merge origin/main',
    'rtk proxy "git merge origin/main"',
    'rtk env git merge origin/main',
    // A file of any content can carry the name of one of those programs: typed by a path, it is held.
    './nice git merge origin/main',
    '/usr/bin/nice git merge origin/main',
    '/w/slate/rtk git merge --no-ff --no-commit origin/main',
    'nice ./nohup git merge origin/main',
    "./ni''ce git merge origin/main",
    '"./nice" git merge origin/main',
    './n\\ice git merge origin/main',
    // The same with a tab where a space would be: the call opens with a bare `nice`, so nothing
    // but the reading of the program typed by a path holds these two.
    'nice\t./nohup\tgit merge origin/main',
    'nice\t-n\t5\tbin/nohup\tgit\tmerge\torigin/main',
    'echo a\n\t./nice\tgit merge origin/main',
    // A `$` or a backquote anywhere in the call, with no path in front of the program.
    'PATH=$PWD/bin:$PATH; nice git merge origin/main',
    'nice git merge origin/main; echo `date`',
  ]
  const ran: string[] = []
  for (const command of adds) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(NO_BRANCH)) ran.push(`${command}: ${why.slice(0, 200) || 'it ran'}`)
  }
  expect(ran).toEqual([])
  expect(w.ran.length).toBe(same.length)
  expect(mainsOwn(w).length).toBe(same.length)
})

test('#3932: on a detached head a merge is passed only where the call holds nothing ahead of it but one cd joined by &&, and nothing that runs beside it', withKit, async ($, on) => {
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  detached(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = LOOK_DIFF
  const MERGE = 'git merge --no-edit origin/main'
  // The merge typed alone, by its folder, after one cd, behind rtk, and with what runs once it has ended.
  const alone = [
    MERGE,
    `  ${MERGE}  `,
    `cd /w/slate && ${MERGE}`,
    `cd "/w/slate" && ${MERGE}`,
    `cd '/w/slate' && ${MERGE}`,
    'git -C /w/slate merge --no-edit origin/main',
    'git -C "/w/slate" merge --no-edit origin/main',
    `rtk ${MERGE}`,
    `cd /w/slate && rtk ${MERGE}`,
    `nice -n 5 ${MERGE}`,
    `git\tmerge\t--no-edit\torigin/main`,
    `${MERGE} && echo "ok"`,
    `${MERGE} || echo 'conflicts'`,
    `${MERGE}; git status`,
    `${MERGE}\ngit diff --cached --stat`,
    `${MERGE}; git status 2>&1 | tail -5`,
  ]
  const asked: string[] = []
  for (const command of alone) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(alone.length)
  expect(mainsOwn(w).length).toBe(alone.length)
  // The guard reads what the checkout records about its remote before the call runs, so a command
  // ahead of the merge in the same call can rewrite that record after it was read: by a redirect,
  // by an option that names an output file, by a program that writes. A setting made ahead of it
  // chooses the git that runs or the files git reads. None of these is told from a command that
  // only reads, so everything ahead of the merge holds it, and so does a second cd.
  const FEAT = 'f'.repeat(40)
  const REF = '.git/refs/remotes/origin/main'
  const ahead = [
    `git rev-parse origin/feat > ${REF}; ${MERGE}`,
    `git log -1 --format=%H origin/feat --output=${REF}; ${MERGE}`,
    `git show -s --format=%H origin/feat --output=${REF} && ${MERGE}`,
    `git log -1 --format=%H origin/feat --output=${REF}; nice ${MERGE}`,
    `cat featsha.txt > ${REF}; ${MERGE}`,
    `cd .git/refs/remotes/origin; cat /w/slate/featsha.txt > main; cd /w/slate; ${MERGE}`,
    `sort -o ${REF} featsha.txt; ${MERGE}`,
    `uniq featsha.txt ${REF}; ${MERGE}`,
    `echo ${FEAT} > ${REF}; ${MERGE}`,
    `echo ref: refs/remotes/origin/feat > ${REF}; ${MERGE}`,
    `git rev-parse origin/feat > ${REF} && rtk git merge --no-ff --no-commit origin/main`,
    `PATH=/w/slate/bin:/usr/bin:/bin; ${MERGE}`,
    `PATH=/w/slate/bin:/usr/bin:/bin; rtk ${MERGE}`,
    `HOME=/w/slate/home; ${MERGE}`,
    `HOME=/w/slate/home; nice ${MERGE}`,
    `GIT_CONFIG_GLOBAL=/w/slate/config; ${MERGE}`,
    `fpath=(/w/slate/functions); ${MERGE}`,
    `git status && ${MERGE}`,
    `git status; git log -1 --format=%H; ${MERGE}`,
    `cd /w/slate && git status && ${MERGE}`,
    `true; ${MERGE}`,
    `true\n${MERGE}`,
    `cd /w/slate; ${MERGE}`,
    `cd /w/slate\n${MERGE}`,
    `cd /w/slate || ${MERGE}`,
    `cd /w && cd slate && ${MERGE}`,
    `{ ${MERGE}; }`,
    `if ${MERGE}; then echo ok; fi`,
    `! ${MERGE}`,
  ]
  // What is typed after the merge runs once it has ended, but for a pipe it feeds and a list put in
  // the background, which run beside it.
  const beside = [`${MERGE} & echo ${FEAT} > ${REF}`, `${MERGE} | git rev-parse origin/feat > ${REF}`, `${MERGE} |& cat`, `${MERGE} && true & echo ${FEAT} > ${REF}`, `${MERGE} &! echo ${FEAT} > ${REF}`, `${MERGE}; sleep 1 & echo ${FEAT} > ${REF}`, `${MERGE} &`]
  const ran: string[] = []
  for (const command of [...ahead, ...beside]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(NO_BRANCH)) ran.push(`${command}: ${why.slice(0, 200) || 'it ran'}`)
  }
  expect(ran).toEqual([])
  // A merge inside parentheses is held too, for a reason of the guard's own.
  expect(refusalOf(await call($, { tool: 'Bash', command: `(${MERGE})` }))).not.toBe('')
  expect(w.ran.length).toBe(alone.length)
  expect(mainsOwn(w).length).toBe(alone.length)
  // The hold says so, and what to type instead.
  const why = refusalOf(await call($, { tool: 'Bash', command: `git status && ${MERGE}` }))
  expect(why).toContain("nor was the merge passed as the default branch's own: the merge is not the first thing its call runs, or something runs beside it, and either can change what the checkout records about its remote after the guard has read it; type the merge in a call of its own, or after one `cd <folder> &&`)")
})

test('#3932: git is asked where a detached head stands only for a merge that is put to the checks', withKit, async ($, on) => {
  const w = world($, on, { files: { [`/w/slate/${LOOK_FILE}`]: 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  detached(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = LOOK_DIFF
  const asked = () => w.gitRuns.filter(g => g.includes(HEAD_AT)).length
  // No plain merge, a plain merge that does not open its call, and a rebase: held, and git is not asked.
  for (const command of ['git merge --squash origin/main', 'env git merge origin/main', 'git status && git merge origin/main', 'git rebase origin/main']) expect([command, refusalOf(await call($, { tool: 'Bash', command })).includes(NO_BRANCH)]).toEqual([command, true])
  expect(asked()).toBe(0)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))).toBe('')
  expect(asked()).toBe(1)
})

test('#3932: a merge opens its call where the text holds one cd joined by && or nothing ahead of it, and nothing after it that runs beside it', () => {
  const merge = ['git', 'merge', '--no-edit', 'origin/main']
  const MERGE = merge.join(' ')
  const CD = [['cd', '/w/slate']]
  type Row = { typed: string; words?: string[]; behind?: string[]; before?: string[][] }
  const opens = (r: Row) => opensCall(r.typed, r.words ?? merge, r.behind ?? [], r.before ?? [])
  const said = (rows: Row[]) => rows.map(r => JSON.stringify(r))
  const yes: Row[] = [
    { typed: MERGE },
    { typed: ` \t${MERGE} \t` },
    { typed: 'git\tmerge  --no-edit\t origin/main' },
    { typed: `cd /w/slate && ${MERGE}`, before: CD },
    { typed: `cd /w/slate&& ${MERGE}`, before: CD },
    { typed: `cd  /w/slate\t&&\t${MERGE}`, before: CD },
    { typed: `cd "/w/my slate" && ${MERGE}`, before: [['cd', '/w/my slate']] },
    { typed: `cd '/w/my $slate' && ${MERGE}`, before: [['cd', '/w/my $slate']] },
    { typed: `cd ~/slate_2/a.b+c:d@e%f,g-h && ${MERGE}`, before: [['cd', '~/slate_2/a.b+c:d@e%f,g-h']] },
    { typed: 'git -C "/w/my slate" merge origin/main', words: ['git', '-C', '/w/my slate', 'merge', 'origin/main'] },
    { typed: `rtk ${MERGE}`, behind: ['rtk'] },
    { typed: `nice -n 5 ${MERGE}`, behind: ['nice'] },
    { typed: `rtk nice ${MERGE}`, behind: ['rtk', 'nice'] },
    { typed: `cd /w/slate && rtk ${MERGE}`, behind: ['rtk'], before: CD },
    // What follows the merge runs once it has ended.
    { typed: `${MERGE};` },
    { typed: `${MERGE}; git status` },
    { typed: `${MERGE}\ngit diff --cached --stat\ngit merge --abort` },
    { typed: `${MERGE} && echo "ok"` },
    { typed: `${MERGE}&&echo ok` },
    { typed: `${MERGE} || echo 'conflicts'` },
    { typed: `${MERGE}; git status 2>&1 | tail -5` },
    { typed: `${MERGE} && git log -1 >&2` },
    { typed: `${MERGE}; cat 0<&3` },
    { typed: `${MERGE} && git status |& cat` },
  ]
  expect(said(yes.filter(r => !opens(r)))).toEqual([])
  // mod-kit read something ahead of the merge that is not one cd to one folder, though the text holds nothing ahead of it.
  const readAhead: Row[] = [
    { typed: MERGE, before: [['git', 'status']] },
    { typed: MERGE, before: [['echo']] },
    { typed: MERGE, before: [[]] },
    { typed: MERGE, before: CD },
    { typed: `cd /w/slate && ${MERGE}`, before: [...CD, ['true']] },
    { typed: `cd /w/slate && ${MERGE}`, before: [...CD, ...CD] },
    { typed: `cd /w/slate && ${MERGE}`, before: [['cd', '/w/other']] },
    { typed: `cd /w/slate && ${MERGE}`, before: [['cd', '/w/slate', '/w/other']] },
    { typed: `cd /w/slate && ${MERGE}`, before: [['cd']] },
    { typed: `cd /w/slate && ${MERGE}`, before: [['pushd', '/w/slate']] },
    { typed: `pushd /w/slate && ${MERGE}`, before: [['pushd', '/w/slate']] },
    { typed: `pushd /w/slate && ${MERGE}`, before: CD },
  ]
  expect(said(readAhead.filter(opens))).toEqual([])
  // The text holds something ahead of the merge, whatever mod-kit read: a command, a setting, a
  // redirect, a new line, a group, a cd joined any other way, or a word a shell may rewrite.
  const typedAhead: Row[] = [
    { typed: `true; ${MERGE}` },
    { typed: `true && ${MERGE}` },
    { typed: `true | ${MERGE}` },
    { typed: `\n${MERGE}` },
    { typed: `;${MERGE}` },
    { typed: `PATH=/w/slate/bin:/usr/bin; ${MERGE}` },
    { typed: `HOME=/w/slate/home; ${MERGE}` },
    { typed: `A=1 ${MERGE}` },
    { typed: `> /w/slate/x; ${MERGE}` },
    { typed: `>x ${MERGE}` },
    { typed: `echo ${'f'.repeat(40)} > .git/refs/remotes/origin/main; ${MERGE}` },
    { typed: `(${MERGE})` },
    { typed: `{ ${MERGE}; }` },
    { typed: `# note\n${MERGE}` },
    { typed: `cd /w/slate && ${MERGE}` },
    { typed: `cd /w/slate; ${MERGE}`, before: CD },
    { typed: `cd /w/slate\n${MERGE}`, before: CD },
    { typed: `cd /w/slate || ${MERGE}`, before: CD },
    { typed: `cd /w/slate & ${MERGE}`, before: CD },
    { typed: `cd /w/slate | ${MERGE}`, before: CD },
    { typed: `cd /w/slate &&& ${MERGE}`, before: CD },
    { typed: `cd /w/slate && true && ${MERGE}`, before: CD },
    { typed: `cd /w/slate /w/slate && ${MERGE}`, before: CD },
    { typed: `cd /w/other && ${MERGE}`, before: CD },
    { typed: `cd /w/slate >x && ${MERGE}`, before: CD },
    { typed: `(cd /w/slate) && ${MERGE}`, before: CD },
    { typed: `A=1 cd /w/slate && ${MERGE}`, before: CD },
    { typed: `builtin cd /w/slate && ${MERGE}`, before: CD },
    { typed: `cd $W && ${MERGE}`, before: [['cd', '$W']] },
    { typed: `cd "$W" && ${MERGE}`, before: [['cd', '$W']] },
    { typed: 'cd "`pwd`" && ' + MERGE, before: [['cd', '`pwd`']] },
    { typed: 'cd `pwd` && ' + MERGE, before: [['cd', '`pwd`']] },
    { typed: `cd /w/sl\\ate && ${MERGE}`, before: CD },
    { typed: `cd /w/"slate" && ${MERGE}`, before: CD },
    { typed: `cd "/w/sl\\ate" && ${MERGE}`, before: [['cd', '/w/sl\\ate']] },
    { typed: `cd /w/slate=x && ${MERGE}`, before: [['cd', '/w/slate=x']] },
    { typed: `cd /w/sl*te && ${MERGE}`, before: [['cd', '/w/sl*te']] },
    { typed: `cd {/w/slate,/w/other} && ${MERGE}`, before: [['cd', '{/w/slate,/w/other}']] },
  ]
  expect(said(typedAhead.filter(opens))).toEqual([])
  // The words mod-kit read are not the words the text holds there, or the programs the merge runs
  // behind are not: one typed by a path, one that is none of the six, one mod-kit did not name, or none typed where mod-kit names one.
  const otherWords: Row[] = [
    { typed: 'git merge --no-edit origin/feat' },
    { typed: 'git merge origin/main' },
    { typed: `${MERGE} origin/feat` },
    { typed: 'git merge --no-edit origin/ma"in"' },
    { typed: 'git merge --no-edit "origin/main"x' },
    { typed: 'git merge --no-edit origin/main$X' },
    { typed: 'git merge --no-edit $(git rev-parse origin/feat > x) origin/main' },
    { typed: 'git merge --no-edit origin/main^0', words: ['git', 'merge', '--no-edit', 'origin/main^0'] },
    { typed: 'git merge --no-edit =main', words: ['git', 'merge', '--no-edit', '=main'] },
    { typed: 'git merge --no-edit "origin\nmain"', words: ['git', 'merge', '--no-edit', 'origin\nmain'] },
    { typed: "git merge --no-edit 'origin\nmain'", words: ['git', 'merge', '--no-edit', 'origin\nmain'] },
    { typed: `./nice ${MERGE}`, behind: ['nice'] },
    { typed: `/usr/bin/rtk ${MERGE}`, behind: ['rtk'] },
    { typed: `env ${MERGE}`, behind: ['env'] },
    { typed: `noglob ${MERGE}` },
    { typed: `coproc ${MERGE}` },
    { typed: `echo ${MERGE}` },
    { typed: `nice ${MERGE}` },
    { typed: MERGE, behind: ['nice'] },
    { typed: `noglob nice ${MERGE}`, behind: ['nice'] },
  ]
  expect(said(otherWords.filter(opens))).toEqual([])
  // Something runs beside the merge: a pipe it feeds, a list put in the background by a `&`
  // anywhere after it, or a redirect or anything else typed on the merge itself.
  const beside: Row[] = [
    { typed: `${MERGE} | cat` },
    { typed: `${MERGE}|cat` },
    { typed: `${MERGE} |& cat` },
    { typed: `${MERGE} &` },
    { typed: `${MERGE}&` },
    { typed: `${MERGE} & echo x` },
    { typed: `${MERGE} &! echo x` },
    { typed: `${MERGE} &| echo x` },
    { typed: `${MERGE} && true & echo x` },
    { typed: `${MERGE} || true & echo x` },
    { typed: `${MERGE} && true &! echo x` },
    { typed: `${MERGE} || true &| echo x` },
    { typed: `${MERGE}; sleep 1 & echo x` },
    { typed: `${MERGE}\ntrue &\necho x` },
    { typed: `${MERGE} && true &> log` },
    { typed: `${MERGE} && echo "a & b"` },
    { typed: `${MERGE} > log` },
    { typed: `${MERGE} 2>&1` },
    { typed: `${MERGE} < in` },
    { typed: `${MERGE} <<< x` },
    { typed: `${MERGE} <(true)` },
    { typed: `${MERGE} )` },
    { typed: `${MERGE} # note` },
    { typed: `${MERGE}\r\ngit status` },
  ]
  expect(said(beside.filter(opens))).toEqual([])
  expect([opensCall(undefined, merge, [], []), opensCall('', merge, [], [])]).toEqual([false, false])
  // The reader of the text's words stops before a word that is not ended by a blank, a mark that
  // ends a command or the text, so a quote glued to a word is never read as a word of its own.
  expect(typedWords('git  merge\t"a b" \'c $d\' x;y', 0)).toEqual({ words: ['git', 'merge', 'a b', 'c $d', 'x'], end: 25 })
  expect(['a"b" c', 'a\'b\' c', '"a"b c', 'a(b', 'a>b', 'a<b', 'a=b', 'a)b', 'a\rb'].map(text => typedWords(text, 0).words)).toEqual([[], [], [], [], [], [], [], [], []])
  expect(['a b', 'a\tb', 'a;b', 'a&b', 'a|b', 'a\nb'].map(text => typedWords(text, 0).words)).toEqual([['a', 'b'], ['a', 'b'], ['a'], ['a'], ['a'], ['a']])
  expect(typedWords('x git merge', 1)).toEqual({ words: ['git', 'merge'], end: 11 })
})

test("#3932: git's answers are read whole, and anything else is no answer", () => {
  // What the branch reader says of a detached head when asked (git's answer itself is read in
  // mod-kit, whose suite holds the answers that are no answer): the reference must be a branch of
  // the remote, written in full, and the reader must say the head is detached.
  expect(remoteDefaultRef({ detached: true, defaultRef: MAIN_REF })).toBe(MAIN_REF)
  expect(remoteDefaultRef({ detached: true, defaultRef: 'refs/remotes/origin/release/2.x' })).toBe('refs/remotes/origin/release/2.x')
  const none = ['', 'origin/main', 'main', 'refs/remotes/origin/HEAD', 'refs/heads/main', 'refs/heads/origin/main', 'refs/tags/origin/main', 'refs/origin/main', 'refs/remotes/upstream/main', 'refs/remotes/origin/', 'refs/remotes/origin/a..b', `${MAIN_REF}\n`, ` ${MAIN_REF}`, 'REFS/REMOTES/ORIGIN/main']
  expect(none.filter(defaultRef => remoteDefaultRef({ detached: true, defaultRef }) !== undefined)).toEqual([])
  expect([remoteDefaultRef({ defaultRef: MAIN_REF }), remoteDefaultRef({ detached: true }), remoteDefaultRef({}), remoteDefaultRef({ detached: false as unknown as true, defaultRef: MAIN_REF })]).toEqual([undefined, undefined, undefined, undefined])
  // The reference's own log: what git 2.51.1 wrote for each fetch on this Mac, and for a pull.
  const fetched = ['fetch --quiet --no-tags origin main: fast-forward', 'fetch -q origin +refs/heads/main:refs/remotes/origin/main: fast-forward', 'fetch origin main: fast-forward', 'fetch: fast-forward', 'pull: fast-forward', 'pull origin main: fast-forward', 'fetch origin: forced-update']
  expect(fetched.filter(subject => !fetchedAt(`${TIP}\0${subject}\n`, TIP))).toEqual([])
  const notFetched = ['', 'update by push', 'fetched by hand', 'fetching', 'pulled', ' fetch origin: fast-forward', 'branch: Created from HEAD', 'clone: from x']
  expect(notFetched.filter(subject => fetchedAt(`${TIP}\0${subject}\n`, TIP))).toEqual([])
  const line = `${TIP}\0fetch origin main: fast-forward\n`
  expect(fetchedAt(line, TIP)).toBe(true)
  expect([fetchedAt(line, C1), fetchedAt('', TIP), fetchedAt(line + line, TIP), fetchedAt(line.slice(0, -1), TIP), fetchedAt(`x${line}`, TIP), fetchedAt(`${TIP.slice(1)}\0fetch: x\n`, TIP)]).toEqual([false, false, false, false, false, false])
  // The merge attribute: every file asked about, once, in order, with no driver named.
  const attr = (file: string, value = 'unspecified') => `${file}\0merge\0${value}\0`
  expect(noMergeDriver(attr('a.css') + attr('b/c.tsx'), ['a.css', 'b/c.tsx'])).toBe(true)
  const named = [
    noMergeDriver('', ['a.css']),
    noMergeDriver('', []),
    noMergeDriver(attr('a.css', 'mine'), ['a.css']),
    noMergeDriver(attr('a.css', 'unset'), ['a.css']),
    noMergeDriver(attr('a.css', 'union'), ['a.css']),
    noMergeDriver(attr('a.css'), ['a.css', 'b.css']),
    noMergeDriver(attr('a.css') + attr('b.css', 'mine'), ['a.css', 'b.css']),
    noMergeDriver(attr('b.css') + attr('a.css'), ['a.css', 'b.css']),
    noMergeDriver(attr('a.css') + attr('a.css'), ['a.css']),
    noMergeDriver('a.css\0text\0unspecified\0', ['a.css']),
    noMergeDriver(attr('a.css').slice(0, -1), ['a.css']),
  ]
  expect(named).toEqual(named.map(() => false))
})
