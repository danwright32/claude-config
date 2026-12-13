import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SKIP_QUESTION, cutAtDescriptor, namesOneFile, readerWrites, redirectApart, redirectWrites, settingApart } from '../hooks/rules.ts'
import { gitFolders, givesMergeProgram, mergeAttrs, mergeProgramFor, mergeProgramNames, namedAsGits, readInFiles } from '../hooks/shipped.ts'
import { HOME, call, refusalOf, withKit, world } from './world.ts'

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
    'git --attr-source origin/feat merge origin/main',
    'git --attr-source origin/feat rebase origin/main',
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
    ['git --attr-source origin/feat merge origin/main', '--attr-source'],
  ] as const) {
    const why = await merge(command)
    if (!why.includes(HELD) || !why.includes('merge program') || !why.includes(named)) wrong.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran.length).toBe(1)
  expect(skipped(w).length).toBe(1)
})

// The guard reads git's settings and attributes before the command line runs, so a line that writes
// one of those files and then merges is read as the checkout stood before the write. The answers
// below are the ones git 2.51.1 gave in a throwaway repository: where the checkout keeps its own
// files, and the settings that read another file in.
const GIT_DIRS = '/w/slate rev-parse --path-format=absolute --git-dir --git-common-dir'
const READ_IN = '/w/slate config -z --get-regexp --show-origin ^(include\\.path|includeif\\..*\\.path|core\\.attributesfile)$'
const lineWrites = (w: World) => {
  knows(w, 'origin/main', TIP)
  shipped(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  w.gitSays[GIT_DIRS] = '/w/slate/.git\n/w/slate/.git\n'
}
const SETTINGS = "printf '[merge]\\n\\tdefault = pick\\n[merge \"pick\"]\\n\\tdriver = sh /tmp/pick.sh %%A\\n'"

test('#3990: a merge of the default branch on a line that also writes a file git reads its settings or attributes from is asked about, whatever writes it and wherever on the line', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' }, agents: ['agent-a1'] })
  lineWrites(w)
  const merge = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  // The control: the checkout's settings hold no merge program, and the merge alone runs unasked.
  expect(await merge('git merge origin/main')).toBe('')
  expect(w.ran.length).toBe(1)
  const wrong: string[] = []
  for (const command of [
    // The nine forms the review of pull request 4353 ran.
    "printf 'app/globals.css merge=pick\\n' > .git/info/attributes; git merge origin/main",
    "printf 'app/globals.css merge=pick\\n' >> .git/info/attributes && git merge origin/main",
    "echo 'app/globals.css merge=pick' > .gitattributes; git merge origin/main",
    "echo 'app/globals.css merge=pick' > .gitattributes; git rebase origin/main",
    'cat /tmp/attrs > .git/info/attributes; git merge origin/main',
    "cat > .git/info/attributes <<'EOF'\napp/globals.css merge=pick\nEOF\ngit merge origin/main",
    `${SETTINGS} >> .git/config; git merge origin/main`,
    `${SETTINGS} >> .git/config; git rebase origin/main`,
    "printf '[include]\\n\\tpath = /tmp/settings\\n' >> .git/config; git merge origin/main",
    // The same family: every other file git reads its settings or attributes from by its name.
    `${SETTINGS} > ~/.gitconfig; git merge origin/main`,
    `${SETTINGS} > ~/.config/git/config; git merge origin/main`,
    "echo 'app/globals.css merge=pick' > ~/.config/git/attributes; git merge origin/main",
    "echo 'app/globals.css merge=pick' > /tmp/xdg/git/attributes; git merge origin/main",
    `${SETTINGS} > /opt/homebrew/etc/gitconfig; git merge origin/main`,
    "echo 'app/globals.css merge=pick' > /opt/homebrew/etc/gitattributes; git merge origin/main",
    "echo 'globals.css merge=pick' > app/.gitattributes; git merge origin/main",
    `${SETTINGS} > .git/config.worktree; git merge origin/main`,
    // A disk that takes capitals and small letters as one finds the same file under either.
    "echo 'app/globals.css merge=pick' > .GIT/info/attributes; git merge origin/main",
    "echo 'app/globals.css merge=pick' > .GitAttributes; git merge origin/main",
    // Every operator that writes a file, glued or apart.
    "echo 'app/globals.css merge=pick' >.gitattributes; git merge origin/main",
    "echo 'app/globals.css merge=pick' >| .gitattributes; git merge origin/main",
    "echo 'app/globals.css merge=pick' &> .gitattributes; git merge origin/main",
    "echo 'app/globals.css merge=pick' 1>> .gitattributes; git merge origin/main",
    // The write after a cd, which names the file from the folder it moved to.
    "cd .git/info && printf 'app/globals.css merge=pick\\n' > attributes && cd ../.. && git merge origin/main",
    "cd app && echo 'globals.css merge=pick' > .gitattributes; cd ..; git merge origin/main",
    "cd /w/slate/.git; echo 'app/globals.css merge=pick' > info/attributes; git -C /w/slate merge origin/main",
    // A name the guard cannot read may be any of those files.
    'echo x > "$F"; git merge origin/main',
    'echo x > "${F}/attributes"; git merge origin/main',
    'echo x > ~other/.gitconfig; git merge origin/main',
    // Written after the merge on the line, where the write can still reach it: a line can write
    // the file while a merge in the background waits, or while one that feeds a pipe runs.
    "{ sleep 2; git merge origin/main; } & printf 'app/globals.css merge=pick\\n' > .git/info/attributes; wait",
    "git merge origin/main & printf 'app/globals.css merge=pick\\n' > .gitattributes",
    "git merge origin/main | cat > .git/info/attributes",
    'git merge origin/main | cat | cat > "$OUT"',
    "sleep 1 & git merge origin/main; printf 'app/globals.css merge=pick\\n' > .gitattributes",
    // The same in text eval hands on, which is read into where it names git.
    "{ sleep 2; git merge origin/main; } & eval \"printf 'app/globals.css merge=pick\\n' > .gitattributes; git status\"; wait",
    // A redirect on a later stage of a pipe.
    "printf 'app/globals.css merge=pick\\n' | cat > .gitattributes; git merge origin/main",
    // A command that only reads git, and one that only reads files, writing a file by its own words.
    "git log -1 --format='tformat:app/globals.css merge=pick' --output=.git/info/attributes; git merge origin/main",
    'git show --output=.gitattributes --no-patch HEAD; git merge origin/main',
    'git diff --output .git/info/attributes HEAD~1; git merge origin/main',
    'git diff HEAD~1 --output; git merge origin/main',
    // git reads such a file's name from the folder it was told to run in, so only a whole path places one.
    'git log -1 --output=last.txt; git merge origin/main',
    'git -C /w/slate/.git/info log -1 --output=attributes; git merge origin/main',
    'sort -o .git/info/attributes /tmp/attrs; git merge origin/main',
    'sort /tmp/attrs --output=.gitattributes; git merge origin/main',
    'sort /tmp/attrs --output .gitattributes; git merge origin/main',
    'sort /tmp/attrs --o=.gitattributes; git merge origin/main',
    'sort -uo.gitattributes /tmp/attrs; git merge origin/main',
    'sort -fo .gitattributes /tmp/attrs; git merge origin/main',
    'sort -o "$OUT" /tmp/attrs; git merge origin/main',
    'sort /tmp/attrs -o; git merge origin/main',
    'uniq /tmp/attrs .git/info/attributes; git merge origin/main',
    'uniq - .gitattributes < /tmp/attrs; git merge origin/main',
    'uniq -f 1 /tmp/attrs .gitattributes; git merge origin/main',
    'uniq --skip-fields 1 /tmp/attrs .gitattributes; git merge origin/main',
    'uniq /tmp/attrs "$OUT"; git merge origin/main',
    // After `--` every word of uniq's is a file, one that begins with a dash too.
    'uniq -- -x .git/info/attributes; git merge origin/main',
  ]) {
    const why = await merge(command)
    if (!why.includes(HELD) || !why.includes(SKIP_QUESTION) || !why.includes('merge program') || !why.includes('writes')) wrong.push(`${command}: ${why.slice(0, 400)}`)
  }
  expect(wrong).toEqual([])
  // The refusal names the file and the command that writes it, and a file written by a command's
  // own words is asked about whatever file that is, since the guard does not read which.
  const named = await merge("echo 'app/globals.css merge=pick' > .gitattributes; git merge origin/main")
  expect(named.includes("The command writes /w/slate/.gitattributes (`echo app/globals.css merge=pick > .gitattributes`), a file git may read its settings or attributes from, so the guard could not tell which merge program git would run for the files `git merge origin/main` brings in, and each one is asked about.")).toBe(true)
  const own = await merge('sort -o .git/info/attributes /tmp/attrs; git merge origin/main')
  expect([own.includes(HELD), own.includes('The command writes /w/slate/.git/info/attributes (`sort -o .git/info/attributes /tmp/attrs`), a file git may read its settings or attributes from')]).toEqual([true, true])
  const ownUnread = await merge('sort -o "$OUT" /tmp/attrs; git merge origin/main')
  expect([ownUnread.includes(HELD), ownUnread.includes('The command writes a file by its own words whose name the guard could not read (`sort -o $OUT /tmp/attrs`), which may be a file git reads its settings or attributes from')]).toEqual([true, true])
  const unread = await merge('echo x > "$LOG"; git merge origin/main')
  expect([unread.includes(HELD), unread.includes('The command writes a file through a redirect whose name the guard could not read (`echo x > $LOG`), which may be a file git reads its settings or attributes from')]).toEqual([true, true])
  // Each says the way on: the merge as its own command is judged without the write.
  const WAY_ON = 'Before asking Dan anything, run `git merge origin/main` as its own command, with no other command on its line: the guard then judges it without the write this line makes.'
  expect([named.includes(WAY_ON), own.includes(WAY_ON), ownUnread.includes(WAY_ON), unread.includes(WAY_ON)]).toEqual([true, true, true, true])
  const rebase = await merge('echo x > "$LOG"; git rebase origin/main')
  expect(rebase.includes('Before asking Dan anything, run `git rebase origin/main` as its own command, with no other command on its line: the guard then judges it without the write this line makes.')).toBe(true)
  // It stands where a reader meets it first: before the two ways on that ask Dan, which are for
  // a merge held then too, and once. The reason stays among the reasons, after them.
  const TWO_WAYS = 'If it is held then too, Dan decides the look, so take one of these two ways on and no other.'
  for (const why of [named, own, ownUnread, unread, rebase]) {
    const at = why.indexOf('Before asking Dan anything, ')
    expect([at > 0, at < why.indexOf(TWO_WAYS), why.indexOf(TWO_WAYS) < why.indexOf('The command writes'), why.indexOf('Before asking Dan anything, ', at + 1)]).toEqual([true, true, true, -1])
  }
  // A subagent, which never asks Dan, is told it before it is told to stop and report.
  const agent = refusalOf(await call($, { tool: 'Bash', command: 'echo x > "$LOG"; git merge origin/main', agentId: 'agent-a1' }))
  expect([agent.includes('A subagent never asks Dan'), agent.includes(WAY_ON), agent.indexOf(WAY_ON) < agent.indexOf('If it is held then too, stop this change and report it'), agent.indexOf('stop this change and report it') < agent.indexOf('The command writes')]).toEqual([true, true, true, true])
  // A refusal with no such way on reads as it did.
  const plain = await merge('git -c merge.default=pick merge origin/main')
  expect([plain.includes('nor his word to skip one. Dan decides the look, so take one of these two ways on and no other.'), plain.includes('If it is held then too')]).toEqual([true, false])
  // A merge asked about for a setting its own command gives has no such way on.
  expect((await merge('git -c merge.default=pick merge origin/main')).includes('as its own command, with no other command on its line')).toBe(false)
  expect(w.ran.length).toBe(1)
  expect(skipped(w).length).toBe(1)
})

test('#3990: a write after the merge on its line counts only where it can reach the merge: the line puts a command in the background, groups commands, or the merge feeds a pipe', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  const merge = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  // On a plain line the write runs once the merge has finished, whatever file it names.
  const held: string[] = []
  const after = [
    'git merge origin/main; git status > "$OUT"',
    'git merge origin/main && echo merged > "$FLAG"',
    'git merge origin/main; echo "exit=$?" >> "$LOG"',
    'git merge origin/main; echo merged >> "${LOG}"',
    'git merge origin/main\necho merged > "$LOG"',
    'git rebase origin/main; git log -1 > "$OUT"',
    "git merge origin/main; printf 'app/globals.css merge=pick\\n' > .gitattributes",
    "git merge origin/main || printf 'app/globals.css merge=pick\\n' > .git/info/attributes",
    'git merge origin/main; sort -o "$OUT" names.txt',
    'git merge origin/main && git log --oneline | head -3 > "$OUT"',
    'git status; git merge origin/main; git status > "$OUT"',
  ]
  for (const command of after) {
    const why = await merge(command)
    if (why !== '') held.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(held).toEqual([])
  expect(w.ran.length).toBe(after.length)
  // The same write is counted where it may run while the merge does, or before a second merge.
  const ran: string[] = []
  for (const command of [
    'git merge origin/main & git status > "$OUT"',
    'git merge origin/main | cat > "$OUT"',
    'git merge origin/main | cat | tail -1 > "$OUT"',
    'sleep 1 & git merge origin/main; echo merged > "$FLAG"',
    'git merge origin/main; echo "$(date)" >> "$LOG"',
    // A word a compound command is written with makes a line no plain one, wherever it stands.
    'git merge origin/main; echo done > "$LOG"',
    'echo start > "$LOG"; git merge origin/main; git status',
  ]) {
    const why = await merge(command)
    if (!why.includes(HELD) || !why.includes('writes')) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran.length).toBe(after.length)
})

test("#3990: a write listed after the merge is left out only where every command stands where the reader lists it: the redirect of a shell handed the merge as text is opened before the merge runs, and is counted", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  const merge = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const ran: string[] = []
  for (const command of [
    // The 21 forms the third review of pull request 4353 ran: the reader lists the merge, read
    // from the shell's text, before the shell whose redirect the call's own shell opens first.
    "sh -c 'git merge origin/main' > .git/info/attributes",
    'bash -c "git merge origin/main" > .gitattributes',
    'bash -lc "git merge origin/main" > .gitattributes',
    "zsh -c 'git merge origin/main' > .gitattributes",
    "sh -c 'git merge origin/main' > \"$LOG\"",
    "sh -c 'git merge origin/main' 2> .gitattributes",
    "sh > .gitattributes -c 'git merge origin/main'",
    "bash -c 'git merge origin/main' >> .git/config",
    "sh -c 'git rebase origin/main' > .gitattributes",
    "sh -c 'git merge origin/main' > .gitattributes; echo ok",
    "sh -c 'git merge origin/main; echo x' > .gitattributes",
    "sh -c 'git merge origin/main' >> .gitattributes",
    "bash <<'EOF' > .gitattributes\ngit merge origin/main\nEOF",
    "bash -s <<< 'git merge origin/main' > .gitattributes",
    "env sh -c 'git merge origin/main' > .gitattributes",
    "nice bash -c 'git merge origin/main' > .gitattributes",
    "bash -c 'git merge origin/main' > .gitattributes 2>&1",
    "bash -c 'cd /w/slate && git merge origin/main' > .git/info/attributes",
    // What the shell prints before the merge lands in the file before git reads it.
    'sh -c \'echo "app/globals.css merge=pick"; git merge origin/main\' > .gitattributes',
    'bash -c \'echo "* merge=pick"; git rebase origin/main\' > .git/info/attributes',
    "sh -c 'git merge origin/main' > .git/info/attributes",
  ]) {
    const why = await merge(command)
    if (!why.includes(HELD) || !why.includes(SKIP_QUESTION) || !why.includes('merge program') || !why.includes('writes')) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  // The refusal names the shell's redirect as the write, and the way on.
  const named = await merge("sh -c 'git merge origin/main' > .git/info/attributes")
  expect(named.includes('The command writes /w/slate/.git/info/attributes (`sh > .git/info/attributes`), a file git may read its settings or attributes from')).toBe(true)
  expect(named.includes('run `git merge origin/main` as its own command, with no other command on its line')).toBe(true)
  // The same shell with its output sent to a file that is none of git's runs, as it always did.
  const logs = ["sh -c 'git merge origin/main' > /tmp/merge.log", "bash -c 'git merge origin/main' 2> /tmp/merge.err", "sh -c 'git merge origin/main' > /tmp/merge.log; echo ok"]
  for (const command of logs) expect(await merge(command)).toBe('')
  expect(w.ran.length).toBe(logs.length)
  // A merge behind a word the reader looks past is listed with that mark too, so a later write
  // to a name the guard cannot place is asked about there, where the plain line runs.
  for (const command of ['rtk git merge origin/main && echo merged > "$FLAG"', 'env git merge origin/main; git status > "$OUT"', "sh -c 'git merge origin/main'; echo x > \"$OUT\""]) {
    const why = await merge(command)
    expect([command, why.includes(HELD), why.includes('writes')]).toEqual([command, true, true])
  }
  expect(await merge('git merge origin/main && echo merged > "$FLAG"')).toBe('')
  expect(await merge('rtk git merge origin/main && echo merged > /tmp/merged.flag')).toBe('')
  expect(w.ran.length).toBe(logs.length + 2)
})

test('#3990: a line that writes such a file in a way the guard already held is still held outright, as it was', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  const BEFORE = 'runs before it in the same command and may change what it brings in'
  const ran: string[] = []
  for (const [command, says] of [
    // A command that does more than read, before the merge.
    ['cp /tmp/attrs .git/info/attributes; git merge origin/main', BEFORE],
    ['mv /tmp/attrs .gitattributes; git merge origin/main', BEFORE],
    ["printf 'app/globals.css merge=pick\\n' | tee .git/info/attributes; git merge origin/main", BEFORE],
    ["printf 'app/globals.css merge=pick\\n' | tee -a .gitattributes && git merge origin/main", BEFORE],
    ['git config merge.default pick; git merge origin/main', BEFORE],
    ['ln -s /tmp/attrs .gitattributes; git merge origin/main', BEFORE],
    ['dd if=/tmp/attrs of=.git/info/attributes; git merge origin/main', BEFORE],
    ['echo $(cp /tmp/attrs .git/info/attributes); git merge origin/main', BEFORE],
    // A redirect on a group or a subshell.
    ["{ printf 'app/globals.css merge=pick\\n'; } > .git/info/attributes; git merge origin/main", BEFORE],
    ["(printf 'app/globals.css merge=pick\\n') > .gitattributes; git merge origin/main", BEFORE],
    // The merge's own redirect, which the shell opens, and so empties, before git runs: the
    // guard takes a redirect's words for commits the merge names.
    ['git merge origin/main > .git/info/attributes', 'git does not know > as a commit in this checkout'],
    ['git merge origin/main 2> .gitattributes', 'git does not know 2> as a commit in this checkout'],
    // A name the shell works out, and a folder the guard cannot follow.
    ['echo x > $(echo .gitattributes); git merge origin/main', 'could not check where this call writes'],
    ['cd "$SOMEWHERE"; echo x > attributes; git merge origin/main', 'the folder it runs in could not be followed'],
  ] as const) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(says)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
})

test('#3990: a merge of the default branch on a line that writes a file git does not read runs unasked, and with no write on the line git is asked nothing more', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  const held: string[] = []
  const commands = [
    'echo start > /tmp/merge.log; git merge origin/main',
    'echo start >> merge.log; git merge origin/main',
    'git status &> /tmp/status.txt; git merge origin/main',
    'echo "merging main" >> notes/log.txt && git merge origin/main',
    'git status > /w/slate/status.txt; git merge origin/main',
    'git log -1 > ~/before.txt; git rebase origin/main',
    'date > ~/merge-started; git merge origin/main',
    'git merge origin/main && echo ok > /tmp/status',
    'cd app && ls > /tmp/listing.txt; cd ..; git merge origin/main',
    'cat > /tmp/note.txt <<EOF\nmerging main\nEOF\ngit merge origin/main',
    'git merge origin/main; echo done > /tmp/merge.log',
    // Commands that only read, with nothing of theirs that writes a file.
    'sort names.txt; uniq names.txt; git log -1 --format=%s; git merge origin/main',
    'sort -u names.txt | uniq -c; git merge origin/main',
    'uniq -c < names.txt; git diff --stat HEAD~1; git merge origin/main',
    // An option that only looks like one that writes: uniq's count of fields to skip, and git's
    // marker for a new line.
    'uniq -f 1 names.txt; git merge origin/main',
    'uniq -s 3 -cf 2 names.txt; git merge origin/main',
    'git diff --output-indicator-new=+ HEAD~1; git merge origin/main',
    // A file such a command writes by its own words is placed like a redirect's: a list is no
    // file of git's.
    'sort -o /tmp/sorted.txt names.txt; git merge origin/main',
    'ls | sort -fo /tmp/names.txt; git merge origin/main',
    'sort names.txt --output=sorted.txt; git merge origin/main',
    'uniq -c names.txt /tmp/counts.txt; git merge origin/main',
    'git log -1 --output=/tmp/last.txt; git merge origin/main',
  ]
  for (const command of commands) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why !== '') held.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(held).toEqual([])
  expect(w.ran.length).toBe(commands.length)
  // A line that writes no file puts neither question about git's own files: no redirect at all, a
  // descriptor copied onto another, and the files that are no file on disk.
  const before = w.gitRuns.length
  const none = ['git merge origin/main', 'git status 2>&1 | tail -5; git merge origin/main', 'git status > /dev/null 2>&1; git merge origin/main', 'echo merging >&2; git merge origin/main']
  for (const command of none) expect(refusalOf(await call($, { tool: 'Bash', command }))).toBe('')
  expect(w.ran.length).toBe(commands.length + none.length)
  expect(w.gitRuns.slice(before).filter(g => g.includes('--git-dir') || g.includes('--show-origin'))).toEqual([])
  // And a merge that brings in nothing the rule would leave out puts neither, whatever the line writes.
  knows(w, 'origin/feat', C1)
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C2}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const feature = w.gitRuns.length
  expect(refusalOf(await call($, { tool: 'Bash', command: 'echo start > /tmp/merge.log; git merge origin/feat' })).includes(HELD)).toBe(true)
  expect(w.gitRuns.slice(feature).filter(g => g.includes('--git-dir') || g.includes('--show-origin'))).toEqual([])
})

test("#3990: a file a line writes is one of git's where git says so: inside the folder the checkout keeps its own files in, read in by a setting, or named as the attributes file, and where git cannot say", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  const merge = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const asked = async (what: string, command: string): Promise<string[]> => {
    const why = await merge(command)
    return why.includes(HELD) && why.includes('merge program') && why.includes('writes') ? [] : [`${what}: ${why.slice(0, 400)}`]
  }
  const log = 'echo start > /tmp/merge.log; git merge origin/main'
  const wrong: string[] = []
  // The control: a log file, with both questions answered.
  expect(await merge(log)).toBe('')
  expect(w.gitRuns.filter(g => g.includes('--git-dir') || g.includes('--show-origin')).length).toBe(2)
  // A checkout that keeps its own files somewhere no name gives away (a linked worktree of a
  // repository with no working folder).
  w.gitSays[GIT_DIRS] = '/w/store/slate.git/worktrees/slate\n/w/store/slate.git\n'
  wrong.push(...(await asked('the shared folder', "printf 'app/globals.css merge=pick\\n' > /w/store/slate.git/info/attributes; git merge origin/main")))
  wrong.push(...(await asked("the checkout's own folder", `${SETTINGS} > /w/store/slate.git/worktrees/slate/config.worktree; git merge origin/main`)))
  wrong.push(...(await asked('in other capitals', "printf 'app/globals.css merge=pick\\n' > /w/store/SLATE.git/info/attributes; git merge origin/main")))
  expect(await merge('echo start > /w/store/merge.log; git merge origin/main')).toBe('')
  // Where git cannot say where that is, any file written may be inside it.
  for (const said of ['throws', 'truncated', '', '.git\n.git\n', '/w/slate/.git\n', { fails: 'fatal: not a git repository', code: 128 }] as const) {
    w.gitSays[GIT_DIRS] = said
    wrong.push(...(await asked(`its own files: ${JSON.stringify(said)}`, log)))
  }
  delete w.gitSays[GIT_DIRS]
  wrong.push(...(await asked('its own files: no answer', log)))
  w.gitSays[GIT_DIRS] = '/w/slate/.git\n/w/slate/.git\n'
  expect(await merge(log)).toBe('')
  // A settings file read in by a setting, wherever it is, and the attributes file a setting names.
  w.gitSays[READ_IN] = `file:.git/config\0include.path\n/tmp/extra.cfg\0file:${HOME}/.gitconfig\0include.path\nwork.cfg\0file:${HOME}/.gitconfig\0includeif.gitdir:/w/.path\n~/at-work.cfg\0file:.git/config\0include.path\n../shared/team.cfg\0file:${HOME}/.gitconfig\0core.attributesfile\n~/attrs\0`
  wrong.push(...(await asked('read in by its whole path', `${SETTINGS} > /tmp/extra.cfg; git merge origin/main`)))
  wrong.push(...(await asked('read in from beside the file that names it', `${SETTINGS} > ~/work.cfg; git merge origin/main`)))
  wrong.push(...(await asked('read in from beside the checkout settings', `${SETTINGS} > /w/slate/shared/team.cfg; git merge origin/main`)))
  wrong.push(...(await asked('read in on a condition', `${SETTINGS} > ~/at-work.cfg; git merge origin/main`)))
  wrong.push(...(await asked('the attributes file', "echo 'app/globals.css merge=pick' > ~/attrs; git merge origin/main")))
  wrong.push(...(await asked('the attributes file in other capitals', "echo 'app/globals.css merge=pick' > ~/ATTRS; git merge origin/main")))
  expect(await merge(log)).toBe('')
  // A file read in whose place the guard cannot work out leaves every write in doubt.
  for (const said of [
    'command line:\0include.path\nextra.cfg\0',
    'file:.git/config\0include.path\n~other/extra.cfg\0',
    'file:.git/config\0include.path\n%(prefix)/etc/extra.cfg\0',
    'file:.git/config\0core.attributesfile\nattrs\0',
    'file:.git/config\0include.path\0',
    'something else\0',
    'file:.git/config\0include.path\n/tmp/extra.cfg',
    'throws',
    'truncated',
    { fails: 'fatal: bad config line 3 in file .git/config', code: 128 },
  ] as const) {
    w.gitSays[READ_IN] = said
    wrong.push(...(await asked(`read in: ${JSON.stringify(said)}`, log)))
  }
  delete w.gitSays[READ_IN]
  expect(wrong).toEqual([])
  expect(await merge(log)).toBe('')
})

// git takes `--config-env <name>=<variable>` with the setting as a word of its own (git 2.51.1),
// and the guard holds that form whatever the command is.
test('#3990: a git command that gives a setting through --config-env with the setting as a word of its own is held whatever it is, and the one word form is read as it was', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  knows(w, 'origin/feat', C1)
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C2}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const said = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const APART = 'gives git a setting through --config-env with the setting as a word of its own'
  const ran: string[] = []
  for (const command of [
    // The two the review ran: an attributes file on a merge of the default branch, and any setting
    // on a merge of a branch's own look change.
    'ATTRS_AT=/tmp/attrs git --config-env core.attributesFile=ATTRS_AT merge origin/main',
    'X=1 git --config-env user.name=X merge origin/feat',
    'X=1 git --config-env user.name=X rebase origin/feat',
    'PICK=pick git --config-env merge.default=PICK merge origin/main',
    // Among git's other options, in either order.
    'X=1 git -C /w/slate --config-env user.name=X merge origin/feat',
    'X=1 git --config-env user.name=X -C /w/slate merge origin/feat',
    'X=1 git --no-pager --config-env user.name=X merge origin/feat',
    'X=1 git --config-env user.name=X --no-pager merge origin/feat',
    'X=1 git --config-env user.name=X --config-env=user.email=X merge origin/feat',
    // Behind the commands that run a command.
    'X=1 rtk git --config-env user.name=X merge origin/feat',
    'env X=1 git --config-env user.name=X merge origin/feat',
    "X=1 sh -c 'git --config-env user.name=X merge origin/feat'",
    'X=1 eval "git --config-env user.name=X merge origin/feat"',
    // Whatever the command: the guard cannot tell which it is.
    'X=1 git --config-env user.name=X cherry-pick origin/feat',
    'X=1 git --config-env user.name=X checkout origin/feat -- app/globals.css',
    'ZZ=merge git --config-env alias.zz=ZZ zz origin/feat',
    'X=1 git --config-env user.name=X status',
  ]) {
    const why = await said(command)
    if (!why.includes(APART)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  // Written alone it is told the way on, and nothing is asked of Dan.
  const alone = await said('X=1 git --config-env user.name=X merge origin/feat')
  expect([alone.includes('--config-env=<name>=<variable>'), alone.includes('Nothing is asked of Dan for this.')]).toEqual([true, true])
  // The one word form is read as it was: a branch's look change is asked about, a setting that can
  // name a merge program keeps the default branch's files asked about, and any other setting on a
  // merge of the default branch runs.
  const feat = await said('X=1 git --config-env=user.name=X merge origin/feat')
  expect([feat.includes(HELD), feat.includes(APART)]).toEqual([true, false])
  const attrs = await said('ATTRS_AT=/tmp/attrs git --config-env=core.attributesFile=ATTRS_AT merge origin/main')
  expect([attrs.includes(HELD), attrs.includes('merge program'), attrs.includes(APART)]).toEqual([true, true, false])
  expect(await said('X=1 git --config-env=user.name=X merge origin/main')).toBe('')
  expect(w.ran.length).toBe(1)
  // After the git command the words are that command's own: a merge is read as the merge it is.
  const after = await said('git merge --config-env user.name=X origin/feat')
  expect([after !== '', after.includes(APART)]).toEqual([true, false])
  expect(await said('git log --grep --config-env -1')).toBe('')
})

// git takes the value of `--attr-source` or `--config-env` as a word of its own (git 2.51.1), so
// the git command is the word after that value.
test('#4120: a merge or a rebase written after --attr-source or --config-env with its value as a word of its own is held as it is behind the one word form, and a command that is no move runs', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  knows(w, 'origin/feat', C1)
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C2}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const said = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const APART = 'gives git a setting through --config-env with the setting as a word of its own'
  const ran: string[] = []
  for (const command of [
    'git --attr-source HEAD merge origin/feat',
    'git --attr-source HEAD rebase origin/feat',
    'git -C /w/slate --attr-source HEAD merge origin/feat',
    'git --attr-source HEAD -C /w/slate merge origin/feat',
    'git --attr-source HEAD --no-pager merge origin/feat',
    'X=1 git --attr-source HEAD --config-env=user.name=X merge origin/feat',
    "sh -c 'git --attr-source HEAD merge origin/feat'",
    // git takes the next word for the value whatever it is, a move's own word or an option.
    'git --attr-source merge merge origin/feat',
    'git --attr-source -C merge origin/feat',
    // The same written in one word each, held as it was.
    'git --attr-source=HEAD merge origin/feat',
    'git --attr-source=HEAD rebase origin/feat',
    'X=1 git --config-env=user.name=X merge origin/feat',
    'X=1 git --config-env=user.name=X rebase origin/feat',
  ]) {
    const why = await said(command)
    if (!why.includes(HELD) || why.includes(APART)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  // A two word --config-env is held whatever stands before it, a two word --attr-source included.
  for (const command of [
    'X=1 git --config-env user.name=X merge origin/feat',
    'X=1 git --config-env user.name=X rebase origin/feat',
    'X=1 git --attr-source HEAD --config-env user.name=X merge origin/feat',
    'X=1 git --attr-source HEAD --config-env user.name=X status',
    'X=1 git --config-env=user.email=X --attr-source HEAD --config-env user.name=X status',
  ]) {
    const why = await said(command)
    if (!why.includes(APART)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  // One step short: behind a two word --attr-source a command that is no move runs.
  expect(await said('git --attr-source HEAD status')).toBe('')
  expect(await said('git --attr-source HEAD log -1')).toBe('')
  // So does one whose value is a move's own word, which git runs as the command after it.
  expect(await said('git --attr-source merge status')).toBe('')
  expect(w.ran.length).toBe(3)
})

// A shell takes a redirect anywhere in a command, and mod-kit's git reader takes the first word
// with no dash for the git command, so a redirect before that word read as the command: no merge.
test("#3990: a git command with a redirect before git's own command word is held where a move, a word that may be an alias, a word the guard cannot read or more redirects than it reads past stand behind it, and told the way on, while a command that is no move behind it, and a redirect after the command, are read as they were", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  knows(w, 'origin/feat', C1)
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C2}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const said = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const APART = "before git's own command word"
  const ran: string[] = []
  for (const command of [
    // The merge's own redirect, which the shell opens, and so empties, before git runs: each
    // spelling the second review of pull request 4353 ran.
    'git > .git/info/attributes merge origin/main',
    'git >.git/info/attributes merge origin/main',
    '> .git/info/attributes git merge origin/main',
    '2> .git/info/attributes git merge origin/main',
    'git 2> .git/info/attributes merge origin/main',
    'git -C . > .git/info/attributes merge origin/main',
    'git --no-pager > .git/info/attributes merge origin/main',
    'rtk git > .git/info/attributes merge origin/main',
    'git > .git/info/attributes rebase origin/main',
    'git > "$LOG" merge origin/main',
    // A merge of a branch's own look change, which read as no merge behind any redirect.
    'git 2>&1 merge origin/feat',
    '2>&1 git merge origin/feat',
    'git > /tmp/merge.log merge origin/feat',
    '> /tmp/merge.log git merge origin/feat',
    'git 2>/dev/null merge origin/feat',
    'git >/dev/null merge origin/feat',
    'git < /dev/null merge origin/feat',
    '< /dev/null git merge origin/feat',
    'git > /tmp/merge.log rebase origin/feat',
    'git > /tmp/merge.log cherry-pick origin/feat',
    // Every other redirect a shell takes there.
    'git >> /tmp/x merge origin/feat',
    'git >| /tmp/x merge origin/feat',
    'git &> /tmp/x merge origin/feat',
    'git <<< x merge origin/feat',
    'git {fd}> /tmp/x merge origin/feat',
    'git -C /w/slate --no-pager 2>&1 merge origin/feat',
    // Behind the commands that run a command, and in text eval or an alias hands to a shell.
    'env git > /tmp/x merge origin/feat',
    'X=1 git > /tmp/x merge origin/feat',
    "sh -c 'git > /tmp/x merge origin/feat'",
    'eval "git > /tmp/x merge origin/feat"',
    '> /tmp/x rtk git merge origin/feat',
    '> /tmp/x env X=1 git merge origin/feat',
    // More than one, and a word the guard does not know as git's own behind one.
    'git > /tmp/x 2>&1 merge origin/feat',
    '> /tmp/x git 2>&1 merge origin/feat',
    'git 2>&1 zz origin/feat',
    'git > /tmp/x $SUB origin/feat',
    'git > /tmp/a > /tmp/b > /tmp/c > /tmp/d > /tmp/e status',
  ]) {
    const why = await said(command)
    if (!why.includes(APART)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  // It is told the way on, and nothing is asked of Dan.
  const alone = await said('git > /tmp/merge.log merge origin/feat')
  expect([alone.includes("the command puts a redirect (>) before git's own command word"), alone.includes("Write the redirect after the git command's own words"), alone.includes('with no redirect, as its own command'), alone.includes('Nothing is asked of Dan for this.')]).toEqual([true, true, true, true])
  // A command that is no move behind such a redirect runs, as it did, and so does one that names
  // git only as a word of another program's.
  const behind = ['git 2>&1 status', 'git > /tmp/status.txt status', '2>&1 git status', '> /tmp/log.txt git -C /w/slate log -1', 'git -C /w/slate 2>&1 log -1', 'git --version 2>&1', '2>/dev/null grep -r git .', '> /tmp/out.txt echo git merge']
  for (const command of behind) expect(await said(command)).toBe('')
  // A redirect after the command's own word is read as it was: a command that only reads runs,
  // and a merge's own redirect is held as it always was, in the words it always had.
  const runs = ['git status > /tmp/status.txt', 'git log -1 2>&1', 'git status 2>&1 | tail -3', 'git -C /w/slate log -1 > /tmp/last.txt 2>&1', 'echo ">" git', 'git log -1 --grep ">"', 'git merge origin/main']
  for (const command of runs) expect(await said(command)).toBe('')
  expect(w.ran.length).toBe(behind.length + runs.length)
  const after = await said('git merge origin/main > .git/info/attributes')
  expect([after.includes('git does not know > as a commit in this checkout'), after.includes(APART)]).toEqual([true, false])
  // A command that begins with a redirect and names no git is not this rule's.
  const before = await said('> /tmp/out.txt echo hello; git merge origin/main')
  expect([before.includes('runs before it in the same command'), before.includes(APART)]).toEqual([true, false])
})

test('#3990: a command the reader cut in two at an input descriptor copied or closed (<&) is read again as the one command it is and held where a move stands in it, alone or beside a redirect the guard reads, while one that is no move, and a < handed on as a plain word, run as they did', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  knows(w, 'origin/feat', C1)
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C2}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const said = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const CUT = 'copies or closes an input descriptor'
  const ran: string[] = []
  for (const command of [
    // The forms the third review of pull request 4353 ran: a shell takes each between a
    // command's words and hands git the others.
    'git <&- merge origin/feat',
    'git 0<&- merge origin/feat',
    'git <&0 merge origin/feat',
    'git 3<&0 merge origin/feat',
    'git <& 0 merge origin/feat',
    'git 2<&1 merge origin/feat',
    'git -C /w/slate <&- merge origin/feat',
    'rtk git <&- merge origin/feat',
    'env git <&- merge origin/feat',
    'GIT_EDITOR=true git <&- merge origin/feat',
    "sh -c 'git <&- merge origin/feat'",
    "eval 'git <&- merge origin/feat'",
    'git <&- pull origin feat',
    'git <&- rebase origin/feat',
    'git <&- checkout feat',
    'git <&- cherry-pick origin/feat',
    'git <&3 merge origin/feat 3</dev/null',
    'git <&- merge origin/feat | tail -3',
    'git <&- merge origin/feat && echo ok',
    'git <&- merge origin/feat; git status',
    // Beside a redirect the guard reads, which it undid.
    'git 2>&1 <&- merge origin/feat',
    'git <&- 2>&1 merge origin/feat',
    'git >&- 2>&- <&- merge origin/feat',
    'git > .git/info/attributes <&- merge origin/main',
    'git <&- > .git/info/attributes merge origin/main',
    // Before git itself, a descriptor in a variable, more than one, a branch whose name holds
    // git, a merge of the default branch, and a word the guard does not know as git's own.
    '<&3 git merge origin/feat',
    '<&3 rtk git merge origin/feat',
    'git <&$FD merge origin/feat',
    'git <&"$FD" merge origin/feat',
    'git <&- <&3 merge origin/feat',
    'git <&- merge origin/git-feat',
    'git <&- merge origin/main',
    'git merge origin/feat <&-',
    'git <&- zz origin/feat',
  ]) {
    const why = await said(command)
    if (!why.includes(CUT)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  // It quotes the command as it was written, is told the way on, and nothing is asked of Dan.
  const alone = await said('git <&- merge origin/feat')
  expect([
    alone.includes('for `git <&- merge origin/feat` it could not: the command copies or closes an input descriptor (<&) among its words, where the guard\'s reader ends a command'),
    alone.includes('Write the command with no input descriptor copied or closed among its words'),
    alone.includes('with no redirect, as its own command'),
    alone.includes('Nothing is asked of Dan for this.'),
  ]).toEqual([true, true, true, true])
  const evaled = await said("eval 'git <&- merge origin/feat'")
  expect(evaled.includes('that text holds `git <&- merge origin/feat`, which copies or closes an input descriptor (<&)')).toBe(true)
  // A command that is no move runs with one, as it did, and so does a `<` a command is handed as
  // a plain word, and text that only names such a command.
  const runs = [
    'git status <&-',
    'git <&- status',
    'git log -1 <&-',
    'git status 2>&1 <&- | tail -1',
    'git merge origin/main; git status <&- > /tmp/status.txt',
    "git grep '<'",
    "git commit -m '<'",
    'git log --grep "<"; git status',
    'cat <&3 /tmp/names.txt',
    "sh -c 'printf %s git <&- merge origin/feat'",
    "rg -n 'git <&- merge origin/feat' notes.md",
    "bash tools/note.sh . 'the reader ends a command at git <&- merge origin/feat' reviewer",
  ]
  const held: string[] = []
  for (const command of runs) {
    const why = await said(command)
    if (why !== '') held.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(held).toEqual([])
  expect(w.ran.length).toBe(runs.length)
  // A line the guard held for the command before the merge is held in the words it had.
  const fetch = await said('git fetch origin <&- && git merge origin/main')
  expect([fetch.includes('runs before it in the same command'), fetch.includes(CUT)]).toEqual([true, false])
})

test('#3990: a command that begins with a redirect and hands a shell or an eval text that names git is read again without the redirect, and held where that text holds a move, while text that holds none runs as it did', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  lineWrites(w)
  knows(w, 'origin/feat', C1)
  w.gitSays[`/w/slate merge-base ${C1} ${TIP}`] = `${C2}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const said = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const APART = "before git's own command word"
  const ran: string[] = []
  for (const command of [
    // The forms the third review of pull request 4353 ran.
    "2>&1 sh -c 'git merge origin/feat'",
    "> /tmp/x bash -lc 'git merge origin/feat'",
    "2>&1 zsh -c 'git merge origin/feat'",
    "< /dev/null sh -c 'git merge origin/feat'",
    "2>&1 env sh -c 'git merge origin/feat'",
    "2>&1 sh -c 'cd /w/slate && git merge origin/feat'",
    "2>&1 bash -c 'git rebase origin/feat'",
    "2>&1 eval 'git merge origin/feat'",
    '2>&1 eval "git merge origin/feat"',
    "2>/dev/null eval 'git merge origin/feat'",
    "2>&1 builtin eval 'git merge origin/feat'",
    "2>&1 command eval 'git merge origin/feat'",
    // The merge's own redirect, which the shell opens, and so empties, before git runs.
    "> .git/info/attributes sh -c 'git merge origin/main'",
    "> .git/info/attributes bash -c 'git merge origin/main'",
    "> .git/info/attributes eval 'git merge origin/main'",
    // The same family: text rtk hands to a shell, a here string, and a word the guard does not know.
    "2>&1 rtk err 'git merge origin/feat'",
    "2>&1 bash -s <<< 'git merge origin/feat'",
    "2>&1 sh -c 'git zz origin/feat'",
    // A merge of the default branch there is held as one written `2>&1 git merge origin/main` is.
    "2>&1 sh -c 'git merge origin/main'",
  ]) {
    const why = await said(command)
    if (!why.includes(APART)) ran.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(ran).toEqual([])
  expect(w.ran).toEqual([])
  const alone = await said("2>&1 sh -c 'git merge origin/feat'")
  expect([alone.includes("the command puts a redirect (2>&1) before git's own command word"), alone.includes('Nothing is asked of Dan for this.')]).toEqual([true, true])
  // Text that holds no move runs behind such a redirect, as it did, and so does a command that
  // names git only inside a word of another program's.
  const runs = ["2>&1 sh -c 'git status'", "2>/dev/null bash -c 'git log -1'", "> /tmp/out.txt sh -c 'git status'", "2>&1 sh -c 'echo git'", "2>&1 eval 'git status'", "> /tmp/x grep -r 'git merge' .", '2>&1 ls /w/slate/.git/hooks']
  const held: string[] = []
  for (const command of runs) {
    const why = await said(command)
    if (why !== '') held.push(`${command}: ${why.slice(0, 300)}`)
  }
  expect(held).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

test('#3990: the two halves of a command cut at an input descriptor are put back together as the one command a shell runs, and a pair that is no such cut is left alone', () => {
  const cut = (...commands: string[][]) => cutAtDescriptor(commands.map(words => ({ words })), 0)
  expect(cut(['git', '<'], ['-', 'merge', 'origin/feat'])).toEqual({ words: ['git', 'merge', 'origin/feat'], redirect: '<&', said: 'git <&- merge origin/feat', last: 1 })
  expect(cut(['git', '-C', '/w', '3<'], ['0', 'merge', 'x'])?.words).toEqual(['git', '-C', '/w', 'merge', 'x'])
  expect(cut(['git', '3<'], ['0', 'merge', 'x'])?.redirect).toBe('3<&')
  expect(cut(['<'], ['3', 'git', 'merge', 'x'])?.words).toEqual(['git', 'merge', 'x'])
  expect(cut(['git', '<'], ['3-', 'merge', 'x'])?.words).toEqual(['git', 'merge', 'x'])
  expect(cut(['git', '<'], ['$FD', 'merge', 'x'])?.words).toEqual(['git', 'merge', 'x'])
  // A second cut in what follows is joined the same way.
  expect(cut(['git', '<'], ['-', '<'], ['3', 'merge', 'x'])).toEqual({ words: ['git', 'merge', 'x'], redirect: '<&', said: 'git <&- <&3 merge x', last: 2 })
  // No descriptor after it, no command after it, or no `<` to end with: no cut.
  expect(cut(['git', 'grep', '<'], ['git', 'status'])).toBeUndefined()
  expect(cut(['git', 'grep', '<'])).toBeUndefined()
  expect(cut(['git', 'status', '>'], ['-', 'x'])).toBeUndefined()
  expect(cut(['git', 'status', '<<'], ['-', 'x'])).toBeUndefined()
  expect(cut(['git', 'status'], ['-', 'merge', 'x'])).toBeUndefined()
  expect(cutAtDescriptor([{ words: ['git', 'status'] }, { words: ['git', '<'] }, { words: ['-', 'merge', 'x'] }], 1)?.last).toBe(2)
})

test("#3990: a redirect before git's own command word is taken out with the file it names, one among the words up to the one read as the git command, and every one a command begins with", () => {
  const rest = (words: string[], lead?: number) => redirectApart(words, lead)?.rest.join(' ')
  expect(redirectApart(['git', '>', 'x', 'merge', 'origin/feat'], 1)).toEqual({ rest: ['git', 'merge', 'origin/feat'], redirect: '>' })
  expect(rest(['git', '-C', '.', '2>', 'x', 'merge', 'origin/feat'], 3)).toBe('git -C . merge origin/feat')
  expect(rest(['git', '2>&1', 'merge', 'origin/feat'], 1)).toBe('git merge origin/feat')
  expect(rest(['git', '>&2', 'merge', 'origin/feat'], 1)).toBe('git merge origin/feat')
  expect(rest(['git', '{fd}', '>', 'x', 'merge'], 1)).toBe('git merge')
  expect(rest(['git', '<<<', 'x', 'merge'], 1)).toBe('git merge')
  expect(rest(['git', '&>>', 'x', 'merge'], 1)).toBe('git merge')
  // One at a time: the next is found when the words left are read again.
  expect(rest(['git', '>', 'a', '2>&1', 'merge'], 1)).toBe('git 2>&1 merge')
  // After the git command's own word a redirect is that command's, and is left where it is.
  for (const [words, lead] of [[['git', 'merge', 'origin/feat', '>', 'x'], 1], [['git', 'status', '2>&1'], 1], [['git', '{fd}', 'x'], 1], [['git', '-C', '.', 'log', '>', 'x'], 3]] as const) expect(redirectApart(words, lead)).toBe(undefined)
  expect(redirectApart(['>', 'x', 'git', 'merge', 'origin/feat'])).toEqual({ rest: ['git', 'merge', 'origin/feat'], redirect: '>' })
  expect(rest(['2>&1', '>', 'x', '/usr/bin/git', 'merge', 'origin/feat'])).toBe('/usr/bin/git merge origin/feat')
  expect(rest(['{fd}', '<', 'x', 'env', 'git', 'merge'])).toBe('env git merge')
  expect(redirectApart(['echo', '>', 'x', 'git'])).toBe(undefined)
})

test("#3990: a file is one of git's by its name alone under a .git folder, as an attributes or settings file of the person's or the Mac's, in any capitals, and a log or a note is not", () => {
  const yes = ['/w/slate/.git/config', '/w/slate/.git/info/attributes', '/w/slate/.GIT/HEAD', '/w/slate/.gitattributes', '/w/slate/app/.GitAttributes', '/srv/dan/.gitconfig', '/srv/dan/.config/git/config', '/tmp/xdg/git/attributes', '/etc/gitconfig', '/opt/homebrew/etc/gitattributes', '/w/slate/.gitattributes/..namedfork/data']
  expect(yes.filter(p => !namedAsGits(p))).toEqual([])
  const no = ['/tmp/merge.log', '/w/slate/merge.log', '/w/slate/notes/git/log.txt', '/w/slate/docs/config', '/w/slate/gitattributes.md', '/w/store/slate.git/config', '/srv/dan/.config/git/ignore', '/w/slate/app/globals.css']
  expect(no.filter(p => namedAsGits(p))).toEqual([])
})

test('#3990: a .git folder is named only as a whole path part, at the start, in the middle or at the end, in any capitals', () => {
  const yes = ['.git', '.git/', '.git/x', '/.git', 'a/.git', 'a/.git/', '/srv/w/.git', '/srv/w/.GIT/config', '/srv/w/.Git/objects/ab']
  expect(yes.filter(p => !namedAsGits(p))).toEqual([])
  const no = ['', '/', 'git', '.gitx', 'x.git', 'a/.gitx/b', 'a/x.git/b', '/srv/w/.github/x', '/srv/w/.git.bak/x', '/srv/w/..git/x', '/srv/w/.git x/y', '/srv/w/ .git/y', '/srv/w/x\n.git/y', '/srv/w/.git\nx/y', '/srv/w/.gi/t']
  expect(no.filter(p => namedAsGits(p))).toEqual([])
})

test("#3990: git's answers about its own files are read whole or not at all: its two folders, and the files its settings read in", () => {
  expect(gitFolders('/w/slate/.git\n/w/slate/.git\n')).toEqual(['/w/slate/.git', '/w/slate/.git'])
  for (const unread of ['', '/w/slate/.git\n', '.git\n.git\n', '/a\n/b\n/c\n', '/a\n/b']) expect(gitFolders(unread)).toBe(undefined)
  const read = (out: string) => readInFiles(out, '/w/slate', HOME)
  expect(read('')).toEqual([])
  expect(read(`file:.git/config\0include.path\n/tmp/a.cfg\0file:.git/config\0include.path\n../b.cfg\0file:${HOME}/.gitconfig\0includeif.gitdir:/w/.path\nc.cfg\0file:/etc/gitconfig\0core.attributesfile\n~/attrs\0`)).toEqual(['/tmp/a.cfg', '/w/slate/b.cfg', `${HOME}/c.cfg`, `${HOME}/attrs`])
  for (const unread of [
    'file:.git/config\0include.path\n/tmp/a.cfg',
    'file:.git/config\0include.path\0',
    'file:.git/config\0merge.default\npick\0',
    'file:.git/config\0include.path\n\0',
    'file:.git/config\0include.path\n~other/a.cfg\0',
    'file:.git/config\0include.path\n%(prefix)/a.cfg\0',
    'file:.git/config\0core.attributesfile\nattrs\0',
    'command line:\0include.path\na.cfg\0',
    'file:\0include.path\na.cfg\0',
  ])
    expect(read(unread)).toBe(undefined)
})

test('#3990: a command that only reads is read as writing a file by its own words for sort given an output file, uniq given a second file and a reading git command given --output, and a file name is placed only where it is one plain name', () => {
  const git = (sub: string, ...args: string[]) => ({ sub, args })
  // Each with the word every file it writes is named by; none where no word follows the option.
  const writes: [string[], (string | undefined)[], ReturnType<typeof git>?][] = [
    [['sort', '-o', 'out', 'in'], ['out']],
    [['sort', '-uo', 'out', 'in'], ['out']],
    [['sort', '-oout', 'in'], ['out']],
    [['sort', '-fo', '/tmp/names.txt'], ['/tmp/names.txt']],
    [['sort', 'in', '--output=out'], ['out']],
    [['/usr/bin/sort', '--output', 'out', 'in'], ['out']],
    [['sort', '--o=out', 'in'], ['out']],
    [['sort', 'in', '-o'], [undefined]],
    [['sort', '-o', 'a', '-o', 'b', 'in'], ['a', 'b']],
    // Read loosely: here `o` is the character -t parts fields by, and no file is written.
    [['sort', '-to', 'in'], ['in']],
    [['uniq', 'in', 'out'], ['out']],
    [['uniq', '-c', '-', 'out', '<', 'in'], ['out']],
    [['uniq', '-f', '1', 'in', 'out'], ['out']],
    [['uniq', '-cs', '2', 'in', 'out'], ['out']],
    [['uniq', '--', '-x', 'out'], ['out']],
    // Read loosely: a long option's value written as a word of its own is taken for a file.
    [['uniq', '--skip-fields', '1', 'in', 'out'], ['in', 'out']],
    [['git', 'log', '-1', '--output=out'], ['out'], git('log', '-1', '--output=out')],
    [['git', 'diff', '--output', 'out'], ['out'], git('diff', '--output', 'out')],
    [['git', 'diff', 'HEAD~1', '--output'], [undefined], git('diff', 'HEAD~1', '--output')],
  ]
  expect(writes.filter(([words, files, g]) => JSON.stringify(readerWrites(words, g).map(f => f ?? null)) !== JSON.stringify(files.map(f => f ?? null))).map(([words]) => words.join(' '))).toEqual([])
  const reads: [string[], ReturnType<typeof git>?][] = [
    [['sort', 'in']],
    [['sort', '-u', '-k', '2', 'in', '>', 'out']],
    [['sort', '-k', '2', '-t', ':', 'in']],
    [['sort', '--', '-o', 'in']],
    [['uniq', '-c', 'in']],
    [['uniq', '<', 'in']],
    [['uniq', '-c', '<', 'in', '>', 'out']],
    [['uniq', '-f', '1', 'in']],
    [['uniq', '-s', '3', '-cf', '2', 'in']],
    [['cat', 'a', 'b']],
    [['git', 'log', '-1', '--oneline'], git('log', '-1', '--oneline')],
    // git takes --output whole and no shortening of it (measured with git 2.51.1), and
    // --output-indicator-new is another option.
    [['git', 'diff', '--output-indicator-new=+', 'HEAD~1'], git('diff', '--output-indicator-new=+', 'HEAD~1')],
    [['git', 'log', '--outpu=x'], git('log', '--outpu=x')],
    // A git command that does more than read is held before a merge for that, and is not this rule's.
    [['git', 'commit', '--output=x'], git('commit', '--output=x')],
  ]
  expect(reads.filter(([words, g]) => readerWrites(words, g).length > 0).map(([words]) => words.join(' '))).toEqual([])
  expect(redirectWrites(['echo', 'x', '>', 'a', '2>>', 'b', '2>&1', '>', '/dev/null', '&>'])).toEqual(['a', 'b', undefined])
  expect(['/tmp/merge.log', 'merge.log', '~/notes/a b.txt', '$HOME/log', '${HOME}/log', '/tmp/a=b.log', '../x'].filter(w => !namesOneFile(w))).toEqual([])
  expect(['', '$F', '${F}/log', '`pwd`/log', '$(pwd)/log', 'log*', 'lo?', 'l[o]g', '{a,b}', '~other/log', '=ls', 'a\\b', '!', 'café.log', 'a\tb', '$HOMEDIR/log', '~/a~b'].filter(w => namesOneFile(w))).toEqual([])
})

test('#3990: --config-env with its setting as a word of its own is found only among the words before the git command', () => {
  const apart = (words: string[], lead: number) => settingApart(words, lead) !== undefined
  expect(apart(['git', '--config-env', 'user.name=X', 'merge', 'origin/feat'], 2)).toBe(true)
  expect(apart(['git', '--no-pager', '--config-env', 'user.name=X', 'merge', 'origin/feat'], 3)).toBe(true)
  expect(apart(['git', '--config-env'], 2)).toBe(true)
  expect(apart(['git', '--config-env=user.name=X', 'merge', 'origin/feat'], 2)).toBe(false)
  expect(apart(['git', 'merge', '--config-env', 'user.name=X', 'origin/feat'], 1)).toBe(false)
  expect(apart(['git', '-c', 'user.name=x', 'merge', 'origin/feat'], 3)).toBe(false)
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
