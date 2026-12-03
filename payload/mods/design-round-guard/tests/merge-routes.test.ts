import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SKIP_QUESTION } from '../hooks/rules.ts'
import { givesMergeProgram, mergeAttrs, mergeProgramFor, mergeProgramNames } from '../hooks/shipped.ts'
import { call, refusalOf, withKit, world } from './world.ts'

// #3990: a checkout's own records can make a merge the default branch rule (#3279) lets through
// leave a look change the default branch does not hold. A graft or a replaced commit joins commits
// that stored history does not, so a branch reads as already on the default branch; and a merge
// program, named by `merge.default` or for the file itself, writes the merged file.
// tests/test-design-round-merge-routes.sh drives the same rule on real git in real throwaway
// repositories, and the answers git gives here are the ones measured there. These tests cover what
// that suite cannot stage: git failing, or answering in a form the guard cannot read, at each
// question.
const C1 = '1'.repeat(40)
const C2 = '2'.repeat(40)
const TIP = 'd'.repeat(40)
const MAIN_REF = 'refs/remotes/origin/main'
const DIFF = 'diff --name-status -z --no-renames'
const CSS = 'M\0app/globals.css\0M\0docs/notes.md\0'
const HELD = 'app/globals.css changes how the screen looks'
const STORED = '/usr/bin/env GIT_GRAFT_FILE=/dev/null/none git --no-replace-objects -C /w/slate'
const PROGRAMS = '/w/slate config -z --get-regexp ^merge\\..*\\.driver$'
const ATTR = '/w/slate check-attr -z'
const attrSaid = (value: string, file = 'app/globals.css') => `${file}\0merge\0${value}\0`
type World = ReturnType<typeof world>
const knows = (w: World, name: string, sha: string) => {
  w.gitSays[`/w/slate rev-parse --verify --quiet ${name}^{commit}`] = `${sha}\n`
}
// The default branch as this checkout last fetched it, and for each commit named, the newest commit
// it shares with that one as the checkout reads its history.
const shipped = (w: World, shares: Record<string, string>) => {
  knows(w, MAIN_REF, TIP)
  for (const [commit, base] of Object.entries(shares)) w.gitSays[`/w/slate merge-base ${commit} ${TIP}`] = `${base}\n`
}
const skipped = (w: World) => w.logged.filter(l => l.text.includes('exactly as the default branch holds') && l.text.includes('app/globals.css'))
const stillAsked = (w: World) => w.logged.filter(l => l.text.includes('still asked about app/globals.css'))

test('#3990: a merge that reads as on the default branch only through a graft or a replaced commit is asked about, and so is one whose stored history git cannot read', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  // The feature branch's commit C1 reads as an ancestor of the default branch in this checkout.
  knows(w, 'origin/feat', C1)
  shipped(w, { [C1]: C1 })
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const merge = async () => refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/feat' }))
  // The control: stored history reads the same, so the commit is on the default branch and the merge runs.
  expect(await merge()).toBe('')
  expect(w.ran.length).toBe(1)
  expect(w.gitRuns.filter(g => g.startsWith(STORED))).toEqual([`${STORED} merge-base ${C1} ${TIP}`])
  // Stored history shares an older commit with the default branch: the branch has not shipped.
  const stored = `/w/slate stored merge-base ${C1} ${TIP}`
  w.gitSays[stored] = `${C2}\n`
  const why = await merge()
  expect([why.includes(HELD), why.includes(SKIP_QUESTION), why.includes('stored history'), why.includes('a graft or a replaced commit')]).toEqual([true, true, true, true])
  // Whatever git answers the second question that is not the same commit holds the merge.
  const ran: string[] = []
  for (const said of ['', 'throws', 'warning: something else\n', { fails: 'fatal: Not a valid object name' }] as const) {
    w.gitSays[stored] = said
    const held = await merge()
    if (!held.includes(HELD) || !held.includes('stored history')) ran.push(`${JSON.stringify(said)}: ${held.slice(0, 200)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran.length).toBe(1)
  expect(skipped(w).length).toBe(1)
  // Each time the file stayed asked about, the guard's log says so.
  expect(stillAsked(w).length).toBe(5)
  delete w.gitSays[stored]
  expect(await merge()).toBe('')
})

test('#3990: a look changing file a merge program is named for is asked about on a merge of the default branch, by merge.default or by its own attribute, and no other file is', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  shipped(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  const merge = async (command = 'git merge origin/main') => refusalOf(await call($, { tool: 'Bash', command }))
  const here = `${ATTR} merge -- app/globals.css`
  const taken = `${ATTR} --source=${TIP} merge -- app/globals.css`
  const byDefault = '/w/slate config --get merge.default'
  // The control: no merge program in the checkout's settings, so one question and the merge runs.
  expect(await merge()).toBe('')
  expect(w.gitRuns.filter(g => / (config|check-attr) /.test(g))).toEqual([`git -C ${PROGRAMS}`])
  // A merge program set up for some other file changes nothing: the look file has none.
  w.gitSays[PROGRAMS] = 'merge.ours.driver\ntrue\0'
  w.gitSays[here] = attrSaid('unspecified')
  w.gitSays[taken] = attrSaid('unspecified')
  expect(await merge()).toBe('')
  expect(w.ran.length).toBe(2)
  const heldFor = async (what: string, has: string, command?: string) => {
    const why = await merge(command)
    return why.includes(HELD) && why.includes('merge program') && why.includes(has) ? [] : [`${what}: ${why.slice(0, 300)}`]
  }
  const wrong: string[] = []
  // merge.default names a program for every file with no merge attribute of its own.
  w.gitSays[PROGRAMS] = 'merge.ours.driver\ntrue\0merge.pick.driver\nsh /tmp/pick.sh %A\0'
  w.gitSays[byDefault] = 'pick\n'
  wrong.push(...(await heldFor('merge.default', 'merge.pick.driver')))
  wrong.push(...(await heldFor('merge.default on a rebase', 'merge.pick.driver', 'git rebase origin/main')))
  // merge.default naming one of git's own ways of merging runs no program.
  w.gitSays[byDefault] = 'union\n'
  expect(await merge()).toBe('')
  delete w.gitSays[byDefault]
  // The file's own attribute names the program, as the checkout holds its attributes.
  w.gitSays[here] = attrSaid('pick')
  wrong.push(...(await heldFor('the attribute in the checkout', 'merge.pick.driver')))
  // Or as the commit being taken in holds them, which is where a rebase reads them from.
  w.gitSays[here] = attrSaid('unspecified')
  w.gitSays[taken] = attrSaid('pick')
  wrong.push(...(await heldFor('the attribute in the commit taken in', 'merge.pick.driver')))
  w.gitSays[taken] = attrSaid('unspecified')
  // Where git cannot say, the file is asked about: the list of programs, the attributes, merge.default.
  for (const said of ['throws', 'truncated', 'something else\0', { fails: 'fatal: bad config line 3', code: 128 }] as const) {
    w.gitSays[PROGRAMS] = said
    wrong.push(...(await heldFor(`the programs: ${JSON.stringify(said)}`, 'could not read which merge program')))
  }
  w.gitSays[PROGRAMS] = 'merge.pick.driver\nsh /tmp/pick.sh %A\0'
  for (const key of [here, taken])
    for (const said of [undefined, 'throws', 'truncated', 'app/globals.css\0merge\0', attrSaid('pick', 'app/other.css'), { fails: 'fatal: bad source' }] as const) {
      if (said === undefined) delete w.gitSays[key]
      else w.gitSays[key] = said
      wrong.push(...(await heldFor(`the attributes (${key === here ? 'checkout' : 'commit'}): ${JSON.stringify(said)}`, 'could not read which merge program')))
      w.gitSays[key] = attrSaid('unspecified')
    }
  for (const said of ['throws', 'truncated', { fails: 'fatal: bad config line 3', code: 128 }] as const) {
    w.gitSays[byDefault] = said
    wrong.push(...(await heldFor(`merge.default: ${JSON.stringify(said)}`, 'could not read which merge program')))
  }
  delete w.gitSays[byDefault]
  expect(wrong).toEqual([])
  // With a program set up and none named for the look file, the merge runs again.
  expect(await merge()).toBe('')
  expect(w.ran.length).toBe(4)
})

test('#3990: a merge of the default branch whose command gives git merge settings of its own is asked about, and one with an ordinary setting is not', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  shipped(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  const wrong: string[] = []
  for (const command of [
    'git -c merge.default=pick merge origin/main',
    "git -c merge.pick.driver='sh /tmp/pick.sh %A' -c merge.default=pick merge origin/main",
    "git -c merge.pick.driver='sh /tmp/pick.sh %A' rebase origin/main",
    'git -c include.path=/tmp/settings merge origin/main',
    'PICK=pick git --config-env=merge.default=PICK merge origin/main',
    'GIT_CONFIG_GLOBAL=/tmp/settings git merge origin/main',
    'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=merge.default GIT_CONFIG_VALUE_0=pick git merge origin/main',
    'HOME=/tmp/home git merge origin/main',
    'XDG_CONFIG_HOME=/tmp/xdg git merge origin/main',
    'GIT_ATTR_SOURCE=origin/feat git merge origin/main',
    'git --attr-source=origin/feat merge origin/main',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(HELD) || !why.includes('merge program')) wrong.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(skipped(w)).toEqual([])
  // An ordinary setting on the command names no merge program, and the merge runs as it did.
  for (const command of ['git -c user.name=dan merge origin/main', 'git -c merge.conflictStyle=diff3 merge origin/main', 'GIT_EDITOR=true git merge origin/main']) expect(refusalOf(await call($, { tool: 'Bash', command }))).toBe('')
  expect(w.ran.length).toBe(3)
})

test('#3990: a merge of the default branch whose command tells git where to read attributes from, or how to match them, is asked about in a checkout whose settings hold a merge program', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  shipped(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  // The checkout's settings hold a merge program, and nothing the guard can read names it for the
  // look file: the attributes it asks git for are read without the command's own settings.
  w.gitSays[PROGRAMS] = 'merge.pick.driver\nsh /tmp/pick.sh %A\0'
  w.gitSays[`${ATTR} merge -- app/globals.css`] = attrSaid('unspecified')
  w.gitSays[`${ATTR} --source=${TIP} merge -- app/globals.css`] = attrSaid('unspecified')
  const merge = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  // The control: the same merge with no such setting runs unasked.
  expect(await merge('git merge origin/main')).toBe('')
  expect(w.ran.length).toBe(1)
  const wrong: string[] = []
  for (const [command, named] of [
    ['git -c core.attributesFile=/tmp/attrs merge origin/main', '-c core.attributesFile'],
    ['git -c core.attributesFile=/tmp/attrs rebase origin/main', '-c core.attributesFile'],
    ['git -c CORE.ATTRIBUTESFILE=/tmp/attrs merge origin/main', '-c CORE.ATTRIBUTESFILE'],
    ['ATTRS=/tmp/attrs git --config-env=core.attributesFile=ATTRS merge origin/main', '--config-env core.attributesFile'],
    ['git -c attr.tree=origin/feat merge origin/main', '-c attr.tree'],
    ['git -c core.ignoreCase=true merge origin/main', '-c core.ignoreCase'],
    ['GIT_ATTR_NOSYSTEM=1 git merge origin/main', 'GIT_ATTR_NOSYSTEM'],
    // Spellings of the same that were already asked about.
    ['GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.attributesFile GIT_CONFIG_VALUE_0=/tmp/attrs git merge origin/main', 'GIT_CONFIG_COUNT'],
    ['git -c include.path=/tmp/settings merge origin/main', '-c include.path'],
    ['GIT_ATTR_SOURCE=origin/feat git merge origin/main', 'GIT_ATTR_SOURCE'],
    ['git --attr-source=origin/feat merge origin/main', '--attr-source'],
  ] as const) {
    const why = await merge(command)
    if (!why.includes(HELD) || !why.includes('merge program') || !why.includes(named)) wrong.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran.length).toBe(1)
  expect(skipped(w).length).toBe(1)
})

test("#3990: the merge programs in git's answer are read by name, and an answer that is not a list of them is read as none of the guard's to trust", () => {
  expect([...(mergeProgramNames('') ?? ['unread'])]).toEqual([])
  expect([...(mergeProgramNames('merge.ours.driver\ntrue\0merge.Pick.It.driver\nsh x %A\nsecond line\0') ?? ['unread'])]).toEqual(['ours', 'Pick.It'])
  // A program with no value, as git prints a setting written with none.
  expect([...(mergeProgramNames('merge.bare.driver\0') ?? ['unread'])]).toEqual(['bare'])
  for (const unread of ['merge.default\npick\0', 'something else\0', 'merge.a\nb.driver\nx\0', 'merge..driver\nx\0']) expect(mergeProgramNames(unread)).toBe(undefined)
})

test('#3990: each file\'s merge attribute is read from whole triples, and a cut or foreign answer is not read at all', () => {
  expect([...(mergeAttrs('app/a.css\0merge\0pick\0app/b c.css\0merge\0unspecified\0') ?? [])]).toEqual([['app/a.css', 'pick'], ['app/b c.css', 'unspecified']])
  expect([...(mergeAttrs('') ?? [['unread', '']])]).toEqual([])
  for (const unread of ['app/a.css\0merge\0', 'app/a.css\0merge\0pick', 'app/a.css\0diff\0pick\0', 'app/a.css: merge: pick\n']) expect(mergeAttrs(unread)).toBe(undefined)
})

test('#3990: the merge program for a file is the one its attribute names, or merge.default for a file with none, and only where the settings hold a program of that name', () => {
  const programs = new Set(['pick', 'text', 'unspecified'])
  const rows: [string, string | undefined, string | undefined][] = [
    ['pick', undefined, 'pick'],
    ['other', undefined, undefined],
    ['other', 'pick', undefined],
    ['unspecified', 'pick', 'pick'],
    ['unspecified', 'union', 'unspecified'],
    // A program named like one of git's own ways of merging is run in its place.
    ['text', undefined, 'text'],
    ['binary', undefined, undefined],
    ['set', 'pick', undefined],
    ['unset', 'pick', undefined],
  ]
  expect(rows.map(([attr, byDefault]) => mergeProgramFor(attr, byDefault, programs))).toEqual(rows.map(r => r[2]))
  expect(mergeProgramFor('unspecified', undefined, new Set(['pick']))).toBe(undefined)
  expect(mergeProgramFor('pick', 'pick', new Set())).toBe(undefined)
})

test('#3990: a command is read as giving merge settings of its own only for a setting, an option or a variable that can name a merge program', () => {
  const given = (words: string[], env: string[] = []) => givesMergeProgram(words, words.findIndex(w => w === 'merge' || w === 'rebase'), env) !== undefined
  const yes: [string[], string[]?][] = [
    [['git', '-c', 'merge.default=pick', 'merge', 'origin/main']],
    [['git', '-c', 'Merge.Default=pick', 'merge', 'origin/main']],
    [['git', '-c', 'merge.pick.driver=cp x %A', 'merge', 'origin/main']],
    [['git', '-c', 'merge.a.b.DRIVER=cp x %A', 'rebase', 'origin/main']],
    [['git', '-c', 'include.path=/tmp/x', 'merge', 'origin/main']],
    [['git', '-c', 'includeIf.gitdir:/w/.path=/tmp/x', 'merge', 'origin/main']],
    [['git', '-c', '$NAME=pick', 'merge', 'origin/main']],
    [['git', '--config-env=merge.default=PICK', 'merge', 'origin/main']],
    [['git', '--config-env', 'merge.pick.driver=PICK', 'merge', 'origin/main']],
    [['git', '--attr-source=origin/feat', 'merge', 'origin/main']],
    [['git', '--attr-source', 'origin/feat', 'merge', 'origin/main']],
    [['git', '-c', 'core.attributesFile=/tmp/attrs', 'merge', 'origin/main']],
    [['git', '-c', 'CORE.ATTRIBUTESFILE=/tmp/attrs', 'rebase', 'origin/main']],
    [['git', '--config-env=core.attributesFile=ATTRS', 'merge', 'origin/main']],
    [['git', '-c', 'attr.tree=origin/feat', 'merge', 'origin/main']],
    [['git', '-c', 'Attr.Tree=origin/feat', 'rebase', 'origin/main']],
    [['git', '-c', 'core.ignoreCase=true', 'merge', 'origin/main']],
    [['git', 'merge', 'origin/main'], ['GIT_ATTR_NOSYSTEM=1']],
    [['git', 'merge', 'origin/main'], ['GIT_CONFIG_GLOBAL=/tmp/x']],
    [['git', 'merge', 'origin/main'], ['GIT_CONFIG_COUNT=1']],
    [['git', 'merge', 'origin/main'], ['GIT_ATTR_SOURCE=origin/feat']],
    [['git', 'merge', 'origin/main'], ['HOME=/tmp/home']],
    [['git', 'merge', 'origin/main'], ['XDG_CONFIG_HOME=/tmp/xdg']],
  ]
  expect(yes.filter(([words, env]) => !given(words, env)).map(([words, env]) => [...(env ?? []), ...words].join(' '))).toEqual([])
  const no: [string[], string[]?][] = [
    [['git', 'merge', 'origin/main']],
    [['git', '-C', '/w/slate', 'merge', 'origin/main']],
    [['git', '-c', 'user.name=dan', 'merge', 'origin/main']],
    [['git', '-c', 'merge.conflictStyle=diff3', 'merge', 'origin/main']],
    [['git', '-c', 'merge.ff=false', 'merge', 'origin/main']],
    [['git', '-c', 'core.editor=true', 'merge', 'origin/main']],
    [['git', '-c', 'core.quotePath=false', 'merge', 'origin/main']],
    [['git', '-c', 'extensions.worktreeConfig=true', 'merge', 'origin/main']],
    // After the subcommand a word is the subcommand's own, and names no setting of git's.
    [['git', 'merge', '-c', 'merge.default=pick']],
    [['git', 'merge', 'origin/main'], ['GIT_EDITOR=true', 'GIT_MERGE_AUTOEDIT=no', 'LANG=C']],
  ]
  expect(no.filter(([words, env]) => given(words, env)).map(([words, env]) => [...(env ?? []), ...words].join(' '))).toEqual([])
})
