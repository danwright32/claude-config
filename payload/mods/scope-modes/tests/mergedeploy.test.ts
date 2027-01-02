import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { actsOf, addAnswer, dirsOf, HOLD_MERGES, isListed, judgeNight, judgeNightChange, MAY_DEPLOY, MERGE_NO_DEPLOY, nightRepos, pinnedFormOf, policyOf, readMarker, readRepoLists, refusalOf, repoQuestion, type Place, type Scripts, type Where } from '../hooks/mergedeploy.ts'
import type { ModKitGh } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type { Cmd } from '../hooks/nobuild.ts'
import { API_MERGE_CASES } from './api-merge-cases.ts'
import { DATABASE_CHANGE_CASES } from './database-change-cases.ts'
import { MAYBE_ADDRESSES, MERGE_DOCUMENT, NEVER_ADDRESSES, READ_DOCUMENT, SURE_ADDRESSES } from './graphql-address-cases.ts'
import { mergeHelperArgs } from './mod-kit/hooks/gh.ts'
import { GH_REPO_FIXTURES } from './mod-kit/tests/gh-fixtures.ts'
import { readCommands } from './read.ts'

// Sleep mode phase 7 (#843). Commands are read by mod-kit's own readers (byte for byte copies under
// tests/mod-kit), as the mod reads them in a session.
const cmds = readCommands
const ON_BRANCH: Where = { defaultBranch: 'main', currentBranch: 'fix-843', scripts: null }
const acts = (command: string, where: Where = ON_BRANCH) => cmds(command).flatMap(c => actsOf(c, where))
const kinds = (command: string, where?: Where) => acts(command, where).map(a => a.kind)

const LISTS = JSON.stringify({
  v: 1,
  mergeOnly: [{ repo: 'Acme-Corp/storefront', mergeDeploys: true }, { repo: 'o/merges-quietly', mergeDeploys: false }, { repo: 'o/unsaid' }],
  mayDeploy: ['o/deploys'],
})

describe('the lists file of this Mac, read', () => {
  test('a good file reads as both lists; a mergeOnly entry that does not say whether a merge deploys reads as unknown, never as safe (L72)', () => {
    const r = readRepoLists(LISTS)
    expect('lists' in r && r.lists.mergeOnly).toEqual([
      { repo: 'Acme-Corp/storefront', mergeDeploys: true },
      { repo: 'o/merges-quietly', mergeDeploys: false },
      { repo: 'o/unsaid', mergeDeploys: 'unknown' },
    ])
  })
  test('a missing file, one that does not parse, a wrong shape and a bad entry each say why, never a partial list', () => {
    const why = (t: string | null) => {
      const r = readRepoLists(t)
      return 'why' in r ? r.why : 'read'
    }
    expect(why(null)).toBe('mods/sleep-repos.local.json is missing')
    expect(why('{"v":1,')).toBe('mods/sleep-repos.local.json is not JSON')
    expect(why('[]')).toBe('mods/sleep-repos.local.json is not a record')
    expect(why('{"mergeOnly":[],"mayDeploy":[]}')).toBe('mods/sleep-repos.local.json has no version this reader knows')
    expect(why('{"v":1,"mergeOnly":[]}')).toBe('mods/sleep-repos.local.json does not hold both lists')
    expect(why('{"v":1,"mergeOnly":[],"mayDeploy":["slate"]}')).toMatch(/mayDeploy entry that is not owner\/name/)
    expect(why('{"v":1,"mergeOnly":[{"repo":"o/r","mergeDeploys":"yes"}],"mayDeploy":[]}')).toMatch(/mergeDeploys that is not true or false/)
  })
  test('adminMerge on a mergeOnly entry is read only as "green-pinned", is off when unsaid, and reaches the night and its policy (#2125)', () => {
    const r = readRepoLists('{"v":1,"mergeOnly":[{"repo":"o/r","mergeDeploys":false,"adminMerge":"green-pinned"},{"repo":"o/q","mergeDeploys":false}],"mayDeploy":[]}')
    expect('lists' in r && r.lists.mergeOnly).toEqual([
      { repo: 'o/r', mergeDeploys: false, adminMerge: 'green-pinned' },
      { repo: 'o/q', mergeDeploys: false },
    ])
    const night = nightRepos(r, [])
    expect(policyOf(night, 'O/R')).toEqual({ kind: 'merge-only', repo: 'O/R', mergeDeploys: false, adminMerge: 'green-pinned' })
    expect(policyOf(night, 'o/q')).toEqual({ kind: 'merge-only', repo: 'o/q', mergeDeploys: false })
    const bad = readRepoLists('{"v":1,"mergeOnly":[{"repo":"o/r","mergeDeploys":false,"adminMerge":true}],"mayDeploy":[]}')
    expect('why' in bad && bad.why).toBe('mods/sleep-repos.local.json gives o/r an adminMerge this reader does not know (only "green-pinned")')
  })
  test('deployingMerge on a mergeOnly entry is read only as "green-pinned" and only where a merge deploys, is off when unsaid, and reaches the night and its policy (#4920)', () => {
    const r = readRepoLists('{"v":1,"mergeOnly":[{"repo":"o/r","mergeDeploys":true,"deployingMerge":"green-pinned","deployChecks":["Deploy app"]},{"repo":"o/q","mergeDeploys":true}],"mayDeploy":[]}')
    expect('lists' in r && r.lists.mergeOnly).toEqual([
      { repo: 'o/r', mergeDeploys: true, deployingMerge: 'green-pinned', deployChecks: ['Deploy app'] },
      { repo: 'o/q', mergeDeploys: true },
    ])
    const night = nightRepos(r, [])
    expect(policyOf(night, 'O/R')).toEqual({ kind: 'merge-only', repo: 'O/R', mergeDeploys: true, deployingMerge: 'green-pinned', deployChecks: ['Deploy app'] })
    expect(policyOf(night, 'o/q')).toEqual({ kind: 'merge-only', repo: 'o/q', mergeDeploys: true })
    const why = (entry: string) => {
      const b = readRepoLists(`{"v":1,"mergeOnly":[${entry}],"mayDeploy":[]}`)
      return 'why' in b ? b.why : 'read'
    }
    expect(why('{"repo":"o/r","mergeDeploys":true,"deployingMerge":true}')).toBe('mods/sleep-repos.local.json gives o/r a deployingMerge this reader does not know (only "green-pinned")')
    const misplaced = 'mods/sleep-repos.local.json gives o/r a deployingMerge, which is only for an entry that says a merge there deploys ("mergeDeploys": true)'
    expect(why('{"repo":"o/r","mergeDeploys":false,"deployingMerge":"green-pinned"}')).toBe(misplaced)
    expect(why('{"repo":"o/r","deployingMerge":"green-pinned"}')).toBe(misplaced)
    // A record read back from disk opts in only by the exact value, and only where a merge deploys.
    const stored = (entry: Record<string, unknown>) => policyOf({ mayDeploy: [], mergeOnly: [entry], closed: [] }, 'o/r')
    expect(stored({ repo: 'o/r', mergeDeploys: true, deployingMerge: 'always' })).toEqual({ kind: 'merge-only', repo: 'o/r', mergeDeploys: true })
    expect(stored({ repo: 'o/r', mergeDeploys: false, deployingMerge: 'green-pinned' })).toEqual({ kind: 'merge-only', repo: 'o/r', mergeDeploys: false })
  })
})

describe('a merge that deploys, in a repository whose entry lets one run overnight (#4920)', () => {
  const night = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/live', mergeDeploys: true, deployingMerge: 'green-pinned', deployChecks: ['Deploy app'] }, { repo: 'o/held', mergeDeploys: true }], mayDeploy: [] })), [])
  const judged = (command: string, own = 'o/live', home?: string) => judgeNight(night, cmds(command), cmds(command).map(() => ({ ...ON_BRANCH, own })), home, command)
  const SHA = 'a'.repeat(40)
  const INSTALLED = '~/.claude/hooks/lib/merge-when-ready.sh'
  const SOMEONE = `${'/Users'}/someone`
  const HOW = 'a merge in o/live deploys, so overnight it is merged only by the merge helper installed in ~/.claude, typed plainly (bash ~/.claude/hooks/lib/merge-when-ready.sh <number> and its flags but --log; nothing in front of bash but cd <folder> &&, the folder written in letters, digits and . _ - / with ~/ allowed at its start, or wholly in quotes where spaces are allowed and ~ is not; nothing after the flags but 2>&1, and no pipe, which hides how the helper ended), or as an admin merge pinned to its head commit (gh pr merge with --admin, --squash and --match-head-commit)'
  test('the installed merge helper and a typed admin merge are the two forms let through, each to the judge that holds it to its checks', () => {
    for (const run of [
      `bash ${INSTALLED} 12 --repo o/live --squash`,
      `rtk bash ${INSTALLED} 12 --repo o/live`,
      `bash "$HOME/.claude/hooks/lib/merge-when-ready.sh" 12 --repo o/live`,
      `bash "\${HOME}/.claude/hooks/lib/merge-when-ready.sh" 12 --repo o/live`,
      `${INSTALLED} 12 --repo o/live`,
      // A change of folder before it sets nothing the helper reads.
      `cd ${SOMEONE}/checkout && bash ${INSTALLED} 12 --repo o/live`,
      `cd ~/Apps/project && rtk bash ${INSTALLED} 12 --repo o/live`,
      `cd "${SOMEONE}/My Project" && bash ${INSTALLED} 12 --repo o/live`,
      `cd '${SOMEONE}/My Project' && bash ${INSTALLED} 12 --repo o/live`,
      `/bin/bash ${INSTALLED} 12 --repo=o/live --first --squash --delete-branch`,
      `bash ${INSTALLED} -R o/live -s -d 12`,
      `bash ${INSTALLED} 12 --repo o/live --merge`,
      `bash ${INSTALLED} 12 --repo o/live -m`,
      `bash ${INSTALLED} 12 --repo o/live --rebase`,
      `bash ${INSTALLED} 12 --repo o/live -r`,
      // Joining the two streams keeps the helper's own exit, and a tab parts words as a space does.
      `bash ${INSTALLED} 12 --repo o/live 2>&1`,
      `bash\t${INSTALLED}\t12 --repo o/live`,
      `bash ${INSTALLED} 12 --repo o/live\n`,
    ])
      expect({ run, refused: judged(run)?.why }).toEqual({ run, refused: undefined })
    // The home folder's own path counts once the caller has read which folder that is.
    expect(judged(`bash ${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`, 'o/live', SOMEONE)).toBeUndefined()
    expect(judged(`bash ${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`, 'o/live', `${SOMEONE}/`)).toBeUndefined()
    expect(judged(`gh pr merge 12 --admin --squash --match-head-commit ${SHA}`)).toBeUndefined()
    expect(judged(`gh pr merge 12 -R o/live --admin --squash --match-head-commit ${SHA}`, 'o/other')).toBeUndefined()
  })
  test('every other merge there is refused, and told the two forms that are not', () => {
    for (const run of [
      'gh pr merge 12 --squash',
      'gh pr merge 12 --squash --auto',
      `gh pr merge 12 --squash --match-head-commit ${SHA}`,
      'gh api -X PUT repos/o/live/pulls/12/merge',
      'bash payload/hooks/lib/merge-when-ready.sh 12 --repo o/live',
      'bash /opt/hooks/lib/merge-when-ready.sh 12 --repo o/live',
      // A checkout's copy does not pass by carrying the installed path as an argument.
      `bash payload/hooks/lib/merge-when-ready.sh 12 --repo o/live --body ${INSTALLED}`,
      `bash -c 'payload/hooks/lib/merge-when-ready.sh 12 --repo o/live'`,
      // A project's own .claude folder is a checkout, and a home folder nobody read is not known.
      'bash ./.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live',
      `bash ${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`,
    ])
      expect({ run, refused: judged(run)?.why }).toEqual({ run, refused: HOW })
    expect(judged(`bash ${SOMEONE}/Apps/project/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`, 'o/live', SOMEONE)?.why).toBe(HOW)
    expect(judged('gh pr merge 12 --squash')?.deny).toBe(`Blocked overnight: this would merge a PR, and ${HOW}. Send it in one of those two forms; if it is still refused, leave the green PR open and write a note for the morning report saying what is waiting and why, and carry on with other work.`)
  })
  test('the helper counts only run by itself or handed to bash, with no setting in the line and nothing but a change of folder before it', () => {
    for (const run of [
      // Text eval runs is a plain merge, whatever word follows it, and a sourced file runs in the session's own shell.
      `eval 'gh pr merge 12 --squash --body' ${INSTALLED}`,
      `eval gh pr merge 12 --squash --body ${INSTALLED}`,
      `builtin eval 'gh pr merge 12 --squash --body' ${INSTALLED}`,
      'eval "gh pr merge 12 --squash"',
      `source ${INSTALLED} 12 --repo o/live`,
      // A setting can swap the gates the helper asks, the programs it finds, or the folder `~` and $HOME name.
      `HOOK_TESTS_RUNNING=1 MWR_RED_GATE=/usr/bin/true bash ${INSTALLED} 12 --repo o/live`,
      `PATH=/tmp/fake:$PATH bash ${INSTALLED} 12 --repo o/live`,
      `BASH_ENV=/tmp/other.sh bash ${INSTALLED} 12 --repo o/live`,
      `env HOME=/tmp/x bash ${INSTALLED} 12 --repo o/live`,
      `HOME=/tmp/x; bash ${INSTALLED} 12 --repo o/live`,
      `export HOME=/tmp/x && bash "$HOME/.claude/hooks/lib/merge-when-ready.sh" 12 --repo o/live`,
      `(HOME=/tmp/x; bash ${INSTALLED} 12 --repo o/live)`,
      // A word between the shell and the helper may be a file the shell reads first.
      `bash --rcfile /tmp/other.sh ${INSTALLED} 12 --repo o/live`,
      // Behind any word but rtk, and after any command but a change of folder, what the helper is run with is not shown.
      `sudo bash ${INSTALLED} 12 --repo o/live`,
      `bash -c '${INSTALLED} 12 --repo o/live'`,
      `gh() { true; }; bash ${INSTALLED} 12 --repo o/live`,
      `git fetch && bash ${INSTALLED} 12 --repo o/live`,
    ])
      expect({ run, refused: judged(run)?.why }).toEqual({ run, refused: HOW })
  })
  test('the helper counts only in a line of plain words: a folder change, the helper and its flags, and the two streams joined', () => {
    const RUN = `bash ${INSTALLED} 12 --repo o/live`
    for (const run of [
      // A variable can be set inside an expansion, with no NAME= anywhere: in the folder, a flag or a redirect.
      `cd \${HOME::=/tmp/x} && ${RUN}`,
      `cd \${PATH::=/tmp/fake:/usr/bin:/bin} && ${RUN}`,
      `cd $(( HOME = 1 )) && ${RUN}`,
      `cd $[ PATH = 1 ] && /bin/${RUN}`,
      `cd \${(e)HOME::=/tmp/x} && ${RUN}`,
      `cd /tmp(e:HOME=/tmp/x:) && ${RUN}`,
      `${RUN} \${HOME::=/tmp/x}`,
      `${RUN} 2>\${HOME::=/tmp/x}/log`,
      `cd /tmp 2>\${PATH::=/tmp/fake} && ${RUN}`,
      // Double quotes do not stop one, and a folder word the shell rewrites is not the folder written.
      `cd "\${HOME::=/tmp/x}" && ${RUN}`,
      `cd "/tmp/$(HOME=/tmp/x)" && ${RUN}`,
      `cd '/tmp/a$b' && ${RUN}`,
      `cd =bash && ${RUN}`,
      `cd ~root/x && ${RUN}`,
      `cd /tmp/a~b && ${RUN}`,
      // After a `;` or `||` the helper runs where the folder change failed, in a folder the line does not name.
      `cd ${SOMEONE}/checkout; ${RUN}`,
      `cd ${SOMEONE}/checkout || ${RUN}`,
      // The shell, rtk and cd are those words exactly, never a program a folder was chosen for, and the helper is written for bash.
      `/tmp/fake/${RUN}`,
      `./sh ${INSTALLED} 12 --repo o/live`,
      `sh ${INSTALLED} 12 --repo o/live`,
      `zsh ${INSTALLED} 12 --repo o/live`,
      `/tmp/fake/rtk ${RUN}`,
      `rtk proxy ${RUN}`,
      `rtk rtk ${RUN}`,
      `/tmp/evil/cd && ${RUN}`,
      `./cd && ${RUN}`,
      // A quoted or escaped ~ or $HOME names a folder of the folder the line is run in.
      `cd /tmp/x && bash "~/.claude/hooks/lib/merge-when-ready.sh" 12 --repo o/live`,
      `cd /tmp/x && bash "~"/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`,
      `cd /tmp/x && bash \\~/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`,
      `cd /tmp/x && bash '$HOME/.claude/hooks/lib/merge-when-ready.sh' 12 --repo o/live`,
      `cd /tmp/x && bash \\$HOME/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live`,
      // A redirect on the folder change can empty a gate the helper asks.
      `cd /tmp > ~/.claude/hooks/block-red-merge.sh && ${RUN}`,
      `cd /tmp >| ${INSTALLED} && ${RUN}`,
      // So can the helper's own flag for a file to write, and a word that is no flag of its is not one to guess at.
      `${RUN} --log=${INSTALLED}`,
      `${RUN} --log /tmp/merge.log`,
      `${RUN} --admin`,
      `${RUN} HOME=/tmp/x`,
      // Anything else in front of the helper, after its flags or around it is outside the form, harmless or not.
      `timeout 900 ${RUN}`,
      `time ${RUN}`,
      `(cd /tmp/x && ${RUN})`,
      `{ ${RUN}; }`,
      `${RUN}; echo "exit=$?"`,
      `${RUN} &`,
      `${RUN} | tee /tmp/merge.log`,
      `${RUN} > /tmp/merge.log 2>&1`,
      // A pipe reports its last program's exit, so the session is told 0 however the helper ended.
      `${RUN} 2>&1 | tail -20`,
      `${RUN} 2>&1|tail -n 20`,
      `${RUN} 2>&1 | tail -5 > /tmp/merge.log`,
      `${RUN} | cat`,
      `${RUN} 2>&1 2>&1`,
      `${RUN} 2>&1 --squash`,
      `bash ${INSTALLED} 12 --repo "o/live"`,
      `${RUN} <<< x`,
      `${RUN} --log="/tmp/my log"`,
      `cd /tmp/x\n${RUN}`,
      `cd /tmp/x && cd /tmp/y && ${RUN}`,
      `cd - && ${RUN}`,
      `cd && ${RUN}`,
    ])
      expect({ run, refused: judged(run)?.why }).toEqual({ run, refused: HOW })
  })
  test('the line as written is matched to the letter, and a helper command that could not be read never counts', () => {
    const RUN = `bash ${INSTALLED} 12 --repo o/live`
    const read = cmds(RUN)[0]!
    const form = (raw: string, home?: string) => pinnedFormOf(read, home, raw)
    expect(form(RUN)).toBe('helper')
    for (const raw of [
      // Only a space or a tab parts two words.
      `bash\u00a0${INSTALLED} 12 --repo o/live`,
      `bash ${INSTALLED}\u00a012 --repo o/live`,
      `bash ${INSTALLED}\r12 --repo o/live`,
      `bash ${INSTALLED} 12 --repo o/live\n\n`,
      `bash ${INSTALLED} 12 --repo o/live\r\n`,
      // The installed path is that path, each dot a dot.
      'bash ~/xclaude/hooks/lib/merge-when-ready.sh 12 --repo o/live',
      'bash ~/.claude/hooks/lib/merge-when-readyxsh 12 --repo o/live',
      // A repository's name is plain letters, with no room for an expansion that sets a variable.
      `${RUN}\${HOME::=/tmp/x}`,
      `bash ${INSTALLED} 12 --repo=o/live$(x)`,
      `bash ${INSTALLED} 12 --repo=o/li\`x\`ve`,
    ])
      expect({ raw, form: form(raw) }).toEqual({ raw, form: undefined })
    // A home folder counts by its own path only where that path is whole, from the root, and plain words.
    expect(form(`bash ${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh 12`, SOMEONE)).toBe('helper')
    expect(form(`bash "${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh" 12`, SOMEONE)).toBe('helper')
    expect(form(`bash "${SOMEONE} x/.claude/hooks/lib/merge-when-ready.sh" 12`, `${SOMEONE} x`)).toBeUndefined()
    expect(form(`bash ${SOMEONE}+x/.claude/hooks/lib/merge-when-ready.sh 12`, `${SOMEONE}+x`)).toBeUndefined()
    expect(form('bash ./.claude/hooks/lib/merge-when-ready.sh 12', '.')).toBeUndefined()
    expect(form('bash home/.claude/hooks/lib/merge-when-ready.sh 12', 'home')).toBeUndefined()
    expect(pinnedFormOf({ ...read, mergeHelper: { ...read.mergeHelper!, unreadable: true } }, undefined, RUN)).toBeUndefined()
  })
  test('a caller that does not hand over the line as written gets no helper form, and the admin form as before', () => {
    const blind = (command: string) => judgeNight(night, cmds(command), cmds(command).map(() => ({ ...ON_BRANCH, own: 'o/live' })))
    expect(blind(`bash ${INSTALLED} 12 --repo o/live`)?.why).toBe(HOW)
    expect(blind(`gh pr merge 12 --admin --squash --match-head-commit ${SHA}`)).toBeUndefined()
  })
  test('a repository whose entry does not say so still holds every merge, in either form', () => {
    const held = 'a merge in o/held deploys, so it is never merged overnight'
    expect(judged(`bash ${INSTALLED} 12 --repo o/held`, 'o/held')?.why).toBe(held)
    expect(judged(`gh pr merge 12 --admin --squash --match-head-commit ${SHA}`, 'o/held')?.why).toBe(held)
    expect(refusalOf({ kind: 'merge', what: 'merge a PR' }, policyOf(night, 'o/held'))).toBe(held)
  })
  test('a deploy typed there is still refused: the setting lets a merge deploy, and nothing else', () => {
    expect(judged('npx wrangler deploy')?.why).toBe('o/live may merge overnight but never deploy')
    expect(judged('gh workflow run deploy.yml --ref fix-843')?.why).toBe(
      'mods/sleep-repos.local.json lists no workflow a sleeping session may start in o/live (its entry has no nightWorkflows), so deploy.yml is not started overnight; whether it deploys was not read',
    )
    expect(judged('gh workflow run deploy.yml')?.why).toMatch(/^in o\/live, which only merges overnight, a workflow is started only as gh workflow run <file> --ref <branch>, .*, and it names no branch with --ref, so it would run on the default branch$/)
  })
  test('asked with no form, as a caller that knows only the act asks, the merge is refused', () => {
    expect(refusalOf({ kind: 'merge', what: 'merge a PR' }, policyOf(night, 'o/live'))).toBe(HOW)
  })
})

describe('a bedtime answer, added to the lists file of this Mac', () => {
  const empty = '{"v":1,"mergeOnly":[],"mayDeploy":[]}'
  test('each option means exactly what it says: merge never deploy only where a merge does not deploy, hold merges where it does or is unknown', () => {
    expect(repoQuestion('o/new')).toMatch(/only if a merge there does not itself deploy/)
    const merge = addAnswer(empty, 'o/new', MERGE_NO_DEPLOY)
    expect('text' in merge && JSON.parse(merge.text).mergeOnly).toEqual([{ repo: 'o/new', mergeDeploys: false }])
    const hold = addAnswer(empty, 'o/new', HOLD_MERGES)
    expect('text' in hold && JSON.parse(hold.text).mergeOnly).toEqual([{ repo: 'o/new', mergeDeploys: true }])
    const deploy = addAnswer(empty, 'o/new', MAY_DEPLOY)
    expect('text' in deploy && JSON.parse(deploy.text).mayDeploy).toEqual(['o/new'])
  })
  test('anything else, a repository already listed, and a broken file are refused', () => {
    expect(addAnswer(empty, 'o/new', 'maybe')).toEqual({ why: 'the answer was none of the choices ("maybe")' })
    expect(addAnswer('{"v":1,"mergeOnly":[],"mayDeploy":["O/New"]}', 'o/new', MERGE_NO_DEPLOY)).toEqual({ why: 'o/new is already listed' })
    expect(addAnswer('{"v":1,', 'o/new', HOLD_MERGES)).toEqual({ why: 'mods/sleep-repos.local.json is not JSON' })
  })
})

describe('a marker, read', () => {
  test('owner, time and nonce come back; anything else says why it cannot be read', () => {
    expect(readMarker('{"owner":"s1","at":5,"nonce":"n"}')).toEqual({ owner: 's1', at: 5, nonce: 'n' })
    expect(readMarker('g7')).toEqual({ unreadable: 'it is not JSON' })
    expect(readMarker('{"owner":"s1"}')).toEqual({ unreadable: 'it names no owner, time and nonce' })
  })
  test("a marker's own time comes back when it is a number, and is left out otherwise, so an older marker is judged as before (#5176)", () => {
    expect(readMarker('{"owner":"s1","at":5,"nonce":"n","until":9}')).toEqual({ owner: 's1', at: 5, nonce: 'n', until: 9 })
    expect(readMarker('{"owner":"s1","at":5,"nonce":"n","until":"soon"}')).toEqual({ owner: 's1', at: 5, nonce: 'n' })
  })
})

describe('what each repository may do tonight', () => {
  const night = nightRepos(readRepoLists(LISTS), [{ repo: 'o/gone', why: 'GitHub does not know o/gone' }])
  test('mayDeploy deploys; mergeOnly merges unless its merge deploys; case does not matter', () => {
    expect(policyOf(night, 'O/Deploys')).toEqual({ kind: 'deploy', repo: 'O/Deploys' })
    expect(policyOf(night, 'o/merges-quietly')).toEqual({ kind: 'merge-only', repo: 'o/merges-quietly', mergeDeploys: false })
    expect(policyOf(night, 'acme-corp/storefront')).toEqual({ kind: 'merge-only', repo: 'acme-corp/storefront', mergeDeploys: true })
    expect(policyOf(night, 'o/unsaid')).toEqual({ kind: 'merge-only', repo: 'o/unsaid', mergeDeploys: 'unknown' })
    // Not known not to deploy: the merge waits for the morning, and the refusal says why.
    expect(refusalOf({ kind: 'merge', what: 'merge a PR' }, policyOf(night, 'o/unsaid'))).toBe('whether a merge in o/unsaid deploys is not recorded in mods/sleep-repos.local.json, so it is never merged overnight')
  })
  test('a repository on neither list fails closed, with no merge and no deploy', () => {
    const p = policyOf(night, 'o/new')
    expect(p).toEqual({ kind: 'closed', repo: 'o/new', why: 'o/new is on neither list in mods/sleep-repos.local.json' })
    expect(refusalOf({ kind: 'merge', what: 'merge a PR' }, p)).toMatch(/neither merges nor deploys/)
    expect(refusalOf({ kind: 'deploy', what: 'deploy' }, p)).toMatch(/neither merges nor deploys/)
  })
  test('a list that could not be read fails closed for every repository, the listed ones too', () => {
    const broken = nightRepos(readRepoLists('{"v":1,'), [])
    for (const repo of ['o/deploys', 'Acme-Corp/storefront', 'o/new']) expect(policyOf(broken, repo)).toEqual({ kind: 'closed', repo, why: 'mods/sleep-repos.local.json is not JSON' })
    const missing = nightRepos(readRepoLists(null), [])
    expect(policyOf(missing, 'o/deploys')).toEqual({ kind: 'closed', repo: 'o/deploys', why: 'mods/sleep-repos.local.json is missing' })
  })
  test('a repository on both lists is closed, never given the looser one', () => {
    const both = nightRepos(readRepoLists('{"v":1,"mergeOnly":[{"repo":"o/x","mergeDeploys":false}],"mayDeploy":["o/x"]}'), [])
    expect(policyOf(both, 'o/x')).toEqual({ kind: 'closed', repo: 'o/x', why: 'o/x is on both lists in mods/sleep-repos.local.json' })
  })
  test('an entry GitHub did not know, a question left unanswered, an untold repository and a record with no lists are all closed', () => {
    expect(policyOf(night, 'o/gone')).toEqual({ kind: 'closed', repo: 'o/gone', why: 'GitHub does not know o/gone' })
    expect(policyOf(night, undefined)).toEqual({ kind: 'closed', why: 'which repository this reaches could not be told' })
    expect(policyOf(undefined, 'o/deploys')).toEqual({ kind: 'closed', repo: 'o/deploys', why: 'the sleep record carries no merge and deploy lists' })
  })
  test('what each policy refuses', () => {
    const deploy = policyOf(night, 'o/deploys')
    const quiet = policyOf(night, 'o/merges-quietly')
    const loud = policyOf(night, 'Acme-Corp/storefront')
    const merge = { kind: 'merge' as const, what: 'merge a PR' }
    const dep = { kind: 'deploy' as const, what: 'deploy with wrangler' }
    const push = { kind: 'push-default' as const, what: 'push main straight to GitHub' }
    expect([refusalOf(merge, deploy), refusalOf(dep, deploy)]).toEqual([undefined, undefined])
    expect(refusalOf(merge, quiet)).toBe(undefined)
    expect(refusalOf(dep, quiet)).toBe('o/merges-quietly may merge overnight but never deploy')
    expect(refusalOf(merge, loud)).toBe('a merge in Acme-Corp/storefront deploys, so it is never merged overnight')
    // A direct push to a default branch is refused in every repository, deploying ones included.
    for (const p of [deploy, quiet, loud]) expect(refusalOf(push, p)).toMatch(/never made overnight/)
  })
})

describe('an owner whose every repository waits overnight (waitOwners)', () => {
  // Dan, 2026-10-07, asked for anything in the agency's organisation to go to the wait list
  // automatically, so nothing in that account merges overnight (paraphrased: his words name the
  // organisation, claude-config#1568). Waiting is no merge and no deploy.
  const OWNED = JSON.stringify({
    v: 1,
    waitOwners: ['Studio-Partner'],
    mergeOnly: [{ repo: 'Acme-Corp/storefront', mergeDeploys: true }, { repo: 'Studio-Partner/quiet', mergeDeploys: false }],
    mayDeploy: ['o/deploys', 'Studio-Partner/listed'],
  })
  const night = nightRepos(readRepoLists(OWNED), [])
  const waits = (repo: string) => {
    const p = policyOf(night, repo)
    expect(refusalOf({ kind: 'merge', what: 'merge a PR' }, p)).toMatch(/every repository owned by Studio-Partner waits overnight/)
    expect(refusalOf({ kind: 'deploy', what: 'deploy' }, p)).toMatch(/neither merges nor deploys/)
  }
  test('a repository under that owner that no list names, one added later, waits', () => {
    waits('Studio-Partner/added-next-year')
  })
  test('the owner matches in any case', () => {
    waits('studio-partner/website')
    waits('STUDIO-PARTNER/Website')
    const shouty = nightRepos(readRepoLists(OWNED.replace('"Studio-Partner"]', '"STUDIO-partner"]')), [])
    expect(policyOf(shouty, 'Studio-Partner/website')).toMatchObject({ kind: 'closed' })
  })
  test('a mayDeploy or merge only entry under that owner is a conflict, and it still waits', () => {
    waits('Studio-Partner/listed')
    waits('Studio-Partner/quiet')
  })
  test('only that owner: another owner, and a name that merely starts with it, keep their lists', () => {
    expect(policyOf(night, 'o/deploys')).toEqual({ kind: 'deploy', repo: 'o/deploys' })
    expect(policyOf(night, 'Studio-Partner-other/x')).toMatchObject({ kind: 'closed', why: 'Studio-Partner-other/x is on neither list in mods/sleep-repos.local.json' })
  })
  test('a repository under that owner is decided, so it is never asked about at bedtime, and an answer for it is refused', () => {
    const r = readRepoLists(OWNED)
    expect('lists' in r && isListed(r.lists, 'studio-partner/new')).toBe(true)
    expect(addAnswer(OWNED, 'Studio-Partner/new', MAY_DEPLOY)).toEqual({ why: 'Studio-Partner/new is already listed' })
  })
  test('a waitOwners that is not a list of owner names closes every repository, never a partial rule', () => {
    const why = (t: string) => {
      const r = readRepoLists(t)
      return 'why' in r ? r.why : 'read'
    }
    expect(why('{"v":1,"waitOwners":"Studio-Partner","mergeOnly":[],"mayDeploy":[]}')).toBe('mods/sleep-repos.local.json has a waitOwners that is not a list')
    expect(why('{"v":1,"waitOwners":["Studio-Partner/website"],"mergeOnly":[],"mayDeploy":[]}')).toMatch(/waitOwners entry that is not an owner name/)
    expect(why('{"v":1,"mergeOnly":[],"mayDeploy":[]}')).toBe('read')
  })
  test('the record carries the owners, and a record from before them still reads', () => {
    expect(night.waitOwners).toEqual(['Studio-Partner'])
    expect(nightRepos(readRepoLists(LISTS), []).waitOwners).toBeUndefined()
    expect(policyOf({ mayDeploy: [], mergeOnly: [], closed: [], waitOwners: 'Studio-Partner' }, 'o/x')).toMatchObject({ kind: 'closed', why: 'the sleep record carries no merge and deploy lists' })
  })
})

describe('the ways the night closes a repository (#4382)', () => {
  const OWNED = JSON.stringify({
    v: 1,
    waitOwners: ['Studio-Partner'],
    mergeOnly: [{ repo: 'Acme-Corp/storefront', mergeDeploys: true }, { repo: 'o/merges-quietly', mergeDeploys: false }, { repo: 'o/twice', mergeDeploys: false }],
    mayDeploy: ['o/deploys', 'Studio-Partner/listed', 'o/twice', 'o/unanswered'],
  })
  const night = nightRepos(readRepoLists(OWNED), [{ repo: 'o/unanswered', why: 'the before bed question about o/unanswered was not answered' }])
  test("every way the night closes a repository gives the lists' own reason", () => {
    const why = (n: unknown, repo: string) => {
      const p = policyOf(n, repo)
      return p.kind === 'closed' ? p.why : 'open'
    }
    expect(why(night, 'o/deploys')).toBe('open')
    expect(why(night, 'acme-corp/storefront')).toBe('open')
    expect(why(night, 'o/new')).toBe('o/new is on neither list in mods/sleep-repos.local.json')
    expect(why(night, 'o/unanswered')).toBe('the before bed question about o/unanswered was not answered')
    expect(why(night, 'o/twice')).toBe('o/twice is on both lists in mods/sleep-repos.local.json')
    expect(why(night, 'studio-partner/listed')).toBe('every repository owned by Studio-Partner waits overnight (waitOwners in mods/sleep-repos.local.json)')
    expect(why(nightRepos(readRepoLists('{'), []), 'o/deploys')).toBe('mods/sleep-repos.local.json is not JSON')
    expect(why(undefined, 'o/deploys')).toBe('the sleep record carries no merge and deploy lists')
  })
})

describe('what a command does, by effect', () => {
  // #961: the repository a merge names, by gh and by the merge helper, on the table every reading
  // of a repository gh spells is pinned on (null is one that cannot be told, closed).
  test('the repository a merge names is read as gh reads it, on every shared case (#961)', () => {
    const repoOf = (command: string) => acts(command).find(a => a.kind === 'merge')?.repo
    const got = GH_REPO_FIXTURES.map(f => ({ why: f.why, gh: repoOf(`gh pr merge 12 --squash -R '${f.spelling}'`), helper: repoOf(`bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --squash --repo '${f.spelling}'`) }))
    expect(got).toEqual(GH_REPO_FIXTURES.map(f => ({ why: f.why, gh: f.repo, helper: f.repo })))
  })
  test('every merge route: gh pr merge (and --auto), the merge helper, the REST merge endpoints and the GraphQL mutations', () => {
    expect(kinds('gh pr merge 12 --squash')).toEqual(['merge'])
    expect(acts('gh pr merge 12 --auto --squash')[0]?.what).toBe('merge a PR (auto merge)')
    expect(acts('gh pr merge 12 --repo Acme-Corp/storefront')[0]?.repo).toBe('acme-corp/storefront')
    // Every spelling gh reads, through mod-kit's one reading of gh's arguments ($.modkit.gh, #961): a joined
    // -R, --repo=, a PR link naming its repository, and a joined --method.
    expect(acts('gh pr merge 12 -RAcme-Corp/storefront')[0]?.repo).toBe('acme-corp/storefront')
    expect(acts('gh pr merge 12 --repo=o/x')[0]?.repo).toBe('o/x')
    expect(acts('gh pr merge https://github.com/o/y/pull/3 --squash')[0]?.repo).toBe('o/y')
    expect(kinds('gh api --method=PUT repos/o/r/pulls/12/merge')).toEqual(['merge'])
    expect(kinds('gh api -XPUT repos/o/r/pulls/12/merge')).toEqual(['merge'])
    // A flag before the subcommand gh's reader cannot place: nothing it does can be said, so it is
    // judged as a merge into a repository that cannot be told.
    expect(acts('gh --weird pr merge 12')[0]).toMatchObject({ kind: 'merge', repo: null })
    expect(kinds('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/r --squash')).toEqual(['merge'])
    // The helper's joined -R names its repository as gh's does.
    expect(acts('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 -Ro/x --squash')[0]?.repo).toBe('o/x')
    // Read by mod-kit's gh reader, as gh pr merge reads what the helper hands it: a PR link names its repository.
    expect(acts('bash ~/.claude/hooks/lib/merge-when-ready.sh https://github.com/o/z/pull/3 --squash')[0]?.repo).toBe('o/z')
    expect(acts('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo=o/w')[0]?.repo).toBe('o/w')
    // The merge queue merges too; a mutation writing a branch directly can reach the default one.
    expect(kinds(`gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: "x"}) { clientMutationId } }'`)).toEqual(['merge'])
    expect(kinds(`gh api graphql -f query='mutation { createCommitOnBranch(input: {}) { clientMutationId } }'`)).toEqual(['push-default'])
    expect(kinds(`gh api graphql -f query='mutation { updateRef(input: {}) { clientMutationId } }'`)).toEqual(['push-default'])
    expect(acts('gh api -X PUT repos/o/r/pulls/12/merge')).toEqual([{ kind: 'merge', what: 'merge through the GitHub API (repos/o/r/pulls/12/merge)', repo: 'o/r' }])
    expect(kinds('gh api repos/o/r/merges -f base=main -f head=x')).toEqual(['merge'])
    expect(kinds(`gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: "x"}) { clientMutationId } }'`)).toEqual(['merge'])
    expect(kinds(`gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: "x"}) { clientMutationId } }'`)).toEqual(['merge'])
    // A query that cannot be read is judged as the strictest thing it could be.
    expect(kinds('gh api graphql -F query=@q.graphql')).toEqual(['merge'])
  })
  // #961: the endpoint's repository is read as gh reaches it, by mod-kit's reader. A spelling gh does
  // not send to repos/, one placeholder beside a name, or a name gh could not have, is a repository
  // that cannot be told (closed); before, it was judged by the command's or the checkout's.
  test("an endpoint's repository that cannot be read is one that cannot be told, never the checkout's (#961)", () => {
    const repoOf = (command: string) => acts(command)[0]?.repo
    expect(repoOf('gh api -X PUT //repos/o/r/pulls/12/merge')).toBeNull()
    expect(repoOf('gh api -X PUT ///repos/o/r/pulls/12/merge')).toBeNull()
    expect(repoOf('gh api -X PUT https://api.github.com//repos/o/r/pulls/12/merge')).toBeNull()
    expect(repoOf(`gh api -X PUT 'repos/{owner}/x/pulls/12/merge'`)).toBeNull()
    expect(repoOf(`gh api -X PUT 'repos/o?x/r/pulls/12/merge'`)).toBeNull()
    // gh's placeholders for the current repository name none, so the one the command names decides.
    expect(repoOf(`gh api -X PUT 'repos/{owner}/{repo}/pulls/12/merge'`)).toBeUndefined()
    expect(repoOf(`gh -R o/x api -X PUT 'repos/{owner}/{repo}/pulls/12/merge'`)).toBe('o/x')
    expect(repoOf('gh api -X PUT https://api.github.com/repos/O/R/pulls/12/merge')).toBe('o/r')
  })
  test('a command the mod was given no gh reading for is judged as a merge into a repository that cannot be told (#961)', () => {
    const unread = (command: string) => readCommands(command).map(({ gh: _gh, ...c }) => c)
    expect(unread('gh pr view 12').flatMap(c => actsOf(c, ON_BRANCH))).toEqual([{ kind: 'merge', what: 'run a gh command whose flags cannot be read', repo: null }])
    // A helper reading naming a repository that cannot be read is a merge into one that cannot be told.
    expect(acts('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 -R')).toEqual([{ kind: 'merge', what: 'merge a PR with merge-when-ready.sh', repo: null }])
  })
  // #1251: the merge helper is found by mod-kit's reading alone, so the judge reads that reading,
  // never the command's words. A command with no helper reading runs no helper the judge can see: the
  // #961 decision for the helper is kept where the reading is asked, a reading mod-kit cannot give
  // refusing the call (register-night.test.tsx, "a merge helper reading mod-kit cannot give").
  test('the merge helper is a merge wherever mod-kit finds it, never by the mod matching its name itself (#1251)', () => {
    const [run] = readCommands('bash ./run-it.sh 12 --repo o/r')
    const found = { ...(run as Cmd), mergeHelper: mergeHelperArgs({ words: ['merge-when-ready.sh', '12', '--repo', 'o/r'] }) as ModKitGh }
    expect(actsOf(found, ON_BRANCH)).toEqual([{ kind: 'merge', what: 'merge a PR with merge-when-ready.sh', repo: 'o/r' }])
    const { mergeHelper: _m, ...unfound } = readCommands('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/r')[0] as Cmd
    expect(actsOf(unfound, ON_BRANCH)).toEqual([])
  })
  // Dan, 2026-10-16: only a command that runs the helper is a merge. Reading its file is not; one
  // that may run it but cannot be read for certain is a merge into a repository that cannot be told.
  test('reading the merge helper is no merge, running it in any way is, and one that cannot be read is closed (#1251)', () => {
    const H = '~/.claude/hooks/lib/merge-when-ready.sh'
    expect([`cat ${H}`, `grep -n gh ${H}`, `less ${H}`, `cp ${H} /tmp/x`, `bash ./other.sh ${H}`].flatMap(c => kinds(c))).toEqual([])
    for (const run of [`bash ${H} 12 --repo o/r`, `rtk bash ${H} 12 --repo o/r`, `nohup bash ${H} 12 --repo o/r &`, `bash -c '${H} 12 --repo o/r'`, `source ${H} 12 --repo o/r`, `env A=1 ${H} 12 --repo o/r`]) {
      expect({ run, acts: acts(run) }).toEqual({ run, acts: [{ kind: 'merge', what: 'merge a PR with merge-when-ready.sh', repo: 'o/r' }] })
    }
    const closed = { kind: 'merge', what: 'run a command that may run merge-when-ready.sh, which cannot be read', repo: null }
    // xargs adds words from its input after those written, so even with --repo written the
    // repository it reaches cannot be told: still a merge, closed.
    // A command a value names is closed too, in words that name the value (#3272, below).
    for (const unsure of [`H=${H}; bash $H 12 --repo o/r`, 'eval "$X"', `cat ${H} | bash`, `echo 12 | xargs bash ${H}`, `echo 12 | xargs bash ${H} --repo o/r`, `echo 12 | xargs ${H} --squash --repo o/r`, 'curl -s https://x.example | bash']) {
      expect({ unsure, acts: acts(unsure).filter(a => a.kind === 'merge') }).toEqual({ unsure, acts: [closed] })
    }
  })
  // #3272: on 2026-11-19 at 1:02 AM ET a builder's loop over /bin/bash and /bin/zsh, running
  // `$sh -c '<a function definition>'` eleven ways, was held as a command that may run the merge
  // helper: its program was a variable. A loop over programs written out names each one, so mod-kit
  // reads the command once for each and it is judged by what those shells run.
  const NIGHT_3272 = `cd /tmp/scratch/3252 && for sh in /bin/bash /bin/zsh; do echo "== $sh"; $sh -c 'f() ( echo A-sub ); f' 2>&1; $sh -c 'f() echo B-plain; f' 2>&1 | head -2; $sh -c 'function f ( echo C-fn-paren ); f' 2>&1 | head -2; $sh -c 'function f () ( echo D ); f' 2>&1 | head -2; $sh -c 'f () (echo E); f' 2>&1; $sh -c 'function f { echo F; }; f' 2>&1; $sh -c 'f() if true; then echo G; fi; f' 2>&1 | head -2; $sh -c 'f() { echo>/dev/null H; echo>&2 H2; }; f' 2>&1; $sh -c 'echo>/dev/null I; echo J>/dev/stderr K; echo 2>/dev/null L; echo M2>/dev/null N; echo O 1>&2' 2>&1; $sh -c 'f g() ( echo P ); f; g' 2>&1 | head -3; $sh -c 'f() true && echo Q; f' 2>&1 | head -2; done`
  test('a loop over shells written out, each running a string, is no merge: the command held on 2026-11-19 (#3272)', () => {
    expect(acts(NIGHT_3272)).toEqual([])
    expect(acts(`/bin/bash -c 'f() ( echo A-sub ); f' 2>&1; /bin/zsh -c 'f() echo B-plain; f' 2>&1 | head -2`)).toEqual([])
  })
  test('what such a loop really merges or deploys is judged as the merge or deploy it is (#3272)', () => {
    const H = '~/.claude/hooks/lib/merge-when-ready.sh'
    const helper = { kind: 'merge', what: 'merge a PR with merge-when-ready.sh', repo: 'o/r' }
    expect(acts(`for sh in /bin/bash /bin/zsh; do $sh ${H} 12 --repo o/r; done`)).toEqual([helper, helper])
    expect(acts(`for sh in /bin/bash /bin/zsh; do $sh -c '${H} 12 --repo o/r'; done`)).toEqual([helper, helper])
    expect(acts('for run in /opt/hooks/lib/merge-when-ready.sh; do $run 12 --repo o/r; done')).toEqual([helper])
    expect(acts(`for sh in bash; do $sh -c 'gh pr merge 12 --squash -R o/x'; done`)).toEqual([{ kind: 'merge', what: 'merge a PR', repo: 'o/x' }])
    expect(acts('for tool in gh; do $tool pr merge 12 --squash; done')).toEqual([{ kind: 'merge', what: 'merge a PR', repo: undefined }])
    expect(kinds(`for sh in bash zsh; do $sh -c 'npx wrangler deploy'; done`)).toEqual(['deploy', 'deploy'])
    expect(kinds(`for sh in bash; do $sh -c 'git push origin main'; done`)).toEqual(['push-default'])
  })
  test('a program a value names is still a merge that cannot be read, and the refusal names the word and how to write it (#3272)', () => {
    const named = (word: string) => ({
      kind: 'merge',
      what: `run \`${word}\`, a command named by a value this reader cannot follow, which may be merge-when-ready.sh`,
      repo: null,
      rewrite: `If it merges nothing, write the command out where \`${word}\` stands: written that way it can be read, and you may send it again.`,
    })
    for (const [word, command] of [
      ['$sh', `$sh -c 'f() ( echo A-sub ); f'`],
      ['$sh', `sh=/bin/bash; $sh -c 'f() ( echo A-sub ); f'`],
      ['$sh', `for sh in $SHELLS; do $sh -c 'f() ( echo A-sub ); f'; done`],
      ['$sh', `for sh in /bin/bash; do sh=$OTHER; $sh -c 'f() ( echo A-sub ); f'; done`],
      ['$sh', `for sh in /bin/bash /bin/zsh; do read sh < shells.txt; $sh -c 'make'; done`],
      ['$sh', `for sh in /bin/bash /bin/zsh; do :; done; $sh ~/.claude/hooks/lib/merge-when-ready.sh 12`],
      ['$TOOL', '$TOOL 12 --squash'],
      ['$(command -v m)', '$(command -v m) 12'],
      // The whole line a shell is handed, where a value names it (before #3272: "run a command that
      // may run merge-when-ready.sh, which cannot be read", which named nothing to rewrite).
      ['$CMD', 'bash -c "$CMD"'],
    ] as const)
      expect({ command, acts: acts(command).filter(a => a.kind === 'merge') }).toEqual({ command, acts: [named(word)] })
    // The whole refusal, as Claude reads it on a night whose lists name no repository for it.
    const night = { mayDeploy: [], mergeOnly: [], closed: [] }
    const judged = judgeNight(night, cmds(`$sh -c 'make'`), [{ ...ON_BRANCH, own: 'o/r' }])
    expect(judged?.deny).toBe(
      "Blocked overnight: this would run `$sh`, a command named by a value this reader cannot follow, which may be merge-when-ready.sh, and which repository this reaches could not be told, so tonight it neither merges nor deploys. If it merges nothing, write the command out where `$sh` stands: written that way it can be read, and you may send it again. If it does merge, leave the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work.",
    )
    // Every other act keeps the words it had.
    expect(judgeNight(night, cmds('gh pr merge 12'), [{ ...ON_BRANCH, own: 'o/r' }])?.deny).toMatch(
      /^Blocked overnight: this would merge a PR, and o\/r is on neither list in \S+, so tonight it neither merges nor deploys\. Leave the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work\.$/,
    )
    // One that cannot be read for another reason names no word, as before.
    expect(judgeNight(night, cmds('eval "$X"'), [{ ...ON_BRANCH, own: 'o/r' }])?.deny).toMatch(
      /^Blocked overnight: this would run a command that may run merge-when-ready\.sh, which cannot be read, and which repository this reaches could not be told, so tonight it neither merges nor deploys\. Leave the green PR open/,
    )
  })
  // A shell in a loop over words written out is read once for each word (#4329), so the loop is
  // judged by what each word runs and is held only where one of them merges, deploys, pushes or
  // cannot be read.
  const unreadMerge = (command: string) => acts(command).some(a => a.kind === 'merge' && a.repo === null && /cannot (?:be read|follow)/.test(a.what))
  const PROBE = "cat > /s/probe.sh <<'EOF'\nprintf '%s\\n' \"${LC_ALL:-unset}\"\nlocale\nEOF\n"
  test('a loop over suites or commands written out, each run by a shell the line names, is no merge', () => {
    const run = [
      // Test suites run by `bash $t` behind a cd into a worktree.
      'cd /w/tree && for t in tests/test-alpha.sh tests/test-beta.sh; do bash $t; done',
      'cd /w/tree && for t in tests/test-alpha.sh tests/test-beta.sh tests/test-gamma.sh; do bash $t 2>&1 | tail -3; done',
      'cd /w/tree && for t in payload/hooks/test-alpha.sh payload/hooks/test-beta.sh; do echo "== $t"; bash $t 2>&1 | tail -2; done',
      'cd /w/tree && for t in tests/test-alpha.sh tests/test-beta.sh; do bash "$t" > /dev/null 2>&1 || echo "FAIL $t"; done',
      // Three suites by name under one folder.
      'for s in test-alpha.sh test-beta.sh test-gamma.sh; do bash payload/hooks/$s; done',
      // A fixed list of make, python and npm targets in a scratch project, under a PATH of stubs.
      'cd /s/project && for c in "make test" "python3 -m pytest -q" "npm test"; do PATH=/s/stubs:/usr/bin:/bin sh -c "$c"; done',
      // A heredoc writing a probe script, then two bash paths running it.
      `${PROBE}for b in /bin/bash /opt/homebrew/bin/bash; do $b /s/probe.sh; done`,
    ]
    for (const command of run) expect({ command, acts: acts(command) }).toEqual({ command, acts: [] })
  })
  test('a command the reader cannot read for anything but a loop over words written out is still held', () => {
    const held = [
      // A program named by a variable the line sets, which is no loop.
      'cd /w/tree && C=./claude-sync; $C lesson L1',
      // A shell handed text that sources a library a value names: no loop, and it cannot be read.
      `PATH=/s/links:/usr/bin:/bin bash -c '. "$LIB"; lib_one; lib_two'`,
      // A loop over fixed strings piped to a reader, then a descriptor a value names.
      `for s in "one" "two words"; do printf '%s\\n' "$s"; done | python3 /s/reader.py; cat <&\${COPROC[0]}`,
    ]
    for (const command of held) expect({ command, held: unreadMerge(command) }).toEqual({ command, held: true })
  })
  test('what such a loop really merges, deploys or pushes is judged as the merge, deploy or push it is', () => {
    const helper = { kind: 'merge', what: 'merge a PR with merge-when-ready.sh', repo: 'o/r' }
    // A value that is the merge helper, or a path to it, beside one that is a suite.
    expect(acts('for t in tests/test-alpha.sh /opt/hooks/lib/merge-when-ready.sh; do bash $t 12 --repo o/r; done')).toEqual([helper])
    expect(acts('for t in test-alpha.sh merge-when-ready.sh; do bash payload/hooks/lib/$t 12 --repo o/r; done')).toEqual([helper])
    expect(acts('for t in merge-when-ready.sh; do bash "$t" 12 --repo o/r; done')).toEqual([helper])
    expect(acts('for c in "make test" "bash /opt/hooks/lib/merge-when-ready.sh 12 --repo o/r"; do sh -c "$c"; done')).toEqual([helper])
    expect(acts('for c in "make test" "gh pr merge 12 --squash -R o/x"; do sh -c "$c"; done')).toEqual([{ kind: 'merge', what: 'merge a PR', repo: 'o/x' }])
    expect(kinds('for c in "make test" "npx wrangler deploy"; do sh -c "$c"; done')).toEqual(['deploy'])
    expect(kinds('for c in "make test" "git push origin main"; do sh -c "$c"; done')).toEqual(['push-default'])
    // A path to it the shell fills in is no word written out, so it cannot be read.
    expect(unreadMerge('for t in tests/test-alpha.sh ~/.claude/hooks/lib/merge-when-ready.sh; do bash $t 12 --repo o/r; done')).toBe(true)
  })
  test('a loop whose values the line does not write out, or whose variable anything else may set, is still held', () => {
    const held = [
      // A substitution, a pattern, the arguments, a file's lines.
      'for t in $(ls tests); do bash $t; done',
      'for t in tests/test-*.sh; do bash $t; done',
      'for t in "$@"; do bash "$t"; done',
      'for t in $(cat list.txt); do bash $t; done',
      'for c in "make test" "$(cat cmd.txt)"; do sh -c "$c"; done',
      // A variable set anywhere but by such a loop.
      'bash $t',
      't=tests/test-alpha.sh; bash $t',
      'while read t; do bash $t; done < list.txt',
      'for t in tests/test-alpha.sh; do :; done; bash $t',
      // The loop's variable set again in its body.
      'for t in tests/test-alpha.sh tests/test-beta.sh; do read t < list.txt; bash $t; done',
      // A value holding a space written bare: bash cuts it into words and zsh does not.
      'for c in "make test" "npm test"; do sh -c $c; done',
      // Any other value the shell fills in on the line, which may name the variable to a builtin.
      'for t in tests/test-alpha.sh tests/test-beta.sh; do bash $t; echo "rc=$?"; done',
      'cd "$W" && for t in tests/test-alpha.sh tests/test-beta.sh; do bash $t; done',
      // Text the shell of the line runs, behind a word that only runs the builtin after it.
      `for t in tests/test-alpha.sh; do noglob eval 'eval "$Y"'; bash $t; done`,
      `for t in tests/test-alpha.sh; do nocorrect eval 'eval "$Y"'; bash $t; done`,
      `for t in tests/test-alpha.sh; do - eval 'eval "$Y"'; bash $t; done`,
      `for t in tests/test-alpha.sh; do emulate -L sh -c 'eval "$Y"'; bash $t; done`,
      `for b in /bin/bash; do noglob eval 'eval "$Y"'; $b tests/test-alpha.sh; done`,
      `for b in /bin/bash; do emulate sh -c 'eval "$Y"'; $b tests/test-alpha.sh; done`,
      // A name the shell keeps for itself, which decides where it finds the program.
      'for PATH in /s/dir; do bash $PATH; done',
      'for path in tests/test-alpha.sh tests/test-beta.sh; do bash $path; done',
      // A file run as commands of this shell, after a word zsh lets a command follow.
      'for t in tests/test-alpha.sh; do if { true } . ./env.sh; bash $t; done',
      'for t in tests/test-alpha.sh; do while { false } . ./env.sh; bash $t; done',
      'for t in tests/test-alpha.sh; do if { true } builtin . ./env.sh; bash $t; done',
      'for t in tests/test-alpha.sh; do if { true } typeset -i n=u; bash $t; done',
      'for b in /bin/bash; do if { true } . ./env.sh; $b tests/test-alpha.sh; done',
      // Text a builtin keeps and runs, which names the variable or runs a file.
      `for t in tests/test-alpha.sh; do zstyle -e :x y 'read t < list.txt'; zstyle -s :x y out; bash $t; done`,
      `zstyle -e :x y 'read t < list.txt'; for t in tests/test-alpha.sh; do zstyle -t :x y; bash $t; done`,
      `for t in tests/test-alpha.sh; do mapfile -c 1 -C 'printf -v t %.0s%s' arr < list.txt; bash $t; done`,
      `for t in tests/test-alpha.sh; do zstyle -e :x y '. ./env.sh'; zstyle -s :x y out; bash $t; done`,
      `for t in tests/test-alpha.sh; do zstyle -e :x y 's\${u}ource ./env.sh'; zstyle -s :x y out; bash $t; done`,
    ]
    for (const command of held) expect({ command, held: unreadMerge(command) }).toEqual({ command, held: true })
  })
  // #1181: the daytime merge gates read this same table (payload/hooks/test-merge-target.sh), so a
  // route one recogniser judges a merge and the other does not fails a suite (L450).
  test('every route in the table the merge gates share is judged as the table says (#1181)', () => {
    expect(API_MERGE_CASES.length).toBeGreaterThan(20)
    const wrong = API_MERGE_CASES.filter(c => kinds(c.command).includes('merge') !== c.merge).map(c => c.command)
    expect(wrong).toEqual([])
    // A row where the two differ says why, or the difference is an accident nobody chose.
    expect(API_MERGE_CASES.filter(c => c.gates !== undefined && !c.why).map(c => c.command)).toEqual([])
  })
  // #1186: and the repository each merge is about, where the table names one: every merge act the
  // mod reads from the row is about that repository, about one that cannot be told (null), or
  // about none of its own (the empty name), which the judge then reads as the folder's.
  test('every merge in the shared table that names a repository is about that repository (#1186)', () => {
    const withRepo = API_MERGE_CASES.filter(c => c.merge && c.repo !== undefined)
    expect(withRepo.length).toBeGreaterThan(10)
    const wrong = withRepo
      .map(c => ({ command: c.command, want: c.repo === '' ? undefined : c.repo, repos: acts(c.command).filter(a => a.kind === 'merge').map(a => a.repo) }))
      .filter(r => r.repos.length === 0 || r.repos.some(x => x !== r.want))
    expect(wrong).toEqual([])
  })
  // A merge row that names neither a repository nor a reason holds neither recogniser to where
  // the merge lands, so every merge row names the one or gives the other.
  test('every merge in the shared table names its repository or says why it can name none (#4873)', () => {
    const silent = (rows: typeof API_MERGE_CASES) => rows.filter(c => (c.merge || c.gates) && c.repo === undefined && c.gatesRepo === undefined && !c.why).map(c => c.command)
    expect(silent(API_MERGE_CASES)).toEqual([])
    // The control: the check does fail on a merge row that says nothing.
    expect(silent([{ command: 'gh pr merge 7', merge: true }])).toEqual(['gh pr merge 7'])
    // Where the gates are held to another repository than the mod, the row says why.
    expect(API_MERGE_CASES.filter(c => c.gatesRepo !== undefined && !c.why).map(c => c.command)).toEqual([])
  })
  // #4873: gh merges in the repository GH_REPO names when the command names none (measured on gh
  // 2.88.1), so a merge with it written in front is judged by that repository's night, never by
  // the folder's.
  describe('GH_REPO written in front of a merge (#4873)', () => {
    const night = { mayDeploy: ['o/open'], mergeOnly: [], closed: [] }
    const judged = (command: string, own: string) => judgeNight(night, cmds(command), cmds(command).map(() => ({ ...ON_BRANCH, own })))
    const UNTOLD = /which repository this reaches could not be told/
    test('the merge is judged as the repository GH_REPO names, in a folder of another', () => {
      expect(judged('gh pr merge 12', 'o/open')).toBeUndefined()
      expect(judged('GH_REPO=o/shut gh pr merge 12', 'o/open')?.deny).toMatch(/o\/shut is on neither list/)
      expect(judged("GH_REPO=o/shut gh api -X PUT 'repos/{owner}/{repo}/pulls/12/merge'", 'o/open')?.deny).toMatch(/o\/shut is on neither list/)
      // Still possible: a merge GH_REPO sends to a repository open tonight, typed in a closed one's folder.
      expect(judged('GH_REPO=o/open gh pr merge 12', 'o/shut')).toBeUndefined()
      expect(judged('GH_REPO=github.com/O/Open rtk gh pr merge 12', 'o/shut')).toBeUndefined()
    })
    test('what the command names itself still wins over GH_REPO', () => {
      expect(judged('GH_REPO=o/shut gh pr merge 12 -R o/open', 'o/shut')).toBeUndefined()
      expect(judged('GH_REPO=o/shut gh pr merge https://github.com/o/open/pull/12', 'o/shut')).toBeUndefined()
      expect(judged('GH_REPO=o/shut gh api -X PUT repos/o/open/pulls/12/merge', 'o/shut')).toBeUndefined()
      expect(judged('GH_REPO=o/open gh pr merge 12 -R o/shut', 'o/open')?.deny).toMatch(/o\/shut is on neither list/)
    })
    test('a GH_REPO that cannot be read, or that may not reach gh, is a repository that cannot be told', () => {
      for (const command of [
        'GH_REPO="$R" gh pr merge 12',
        'GH_REPO=$(cat repo) gh pr merge 12',
        'GH_REPO= gh pr merge 12',
        'GH_REPO=nonsense gh pr merge 12',
        'GH_REPO=~/open gh pr merge 12',
        'GH_REPO=o/open sudo gh pr merge 12',
        'GH_REPO=o/open env -u GH_REPO gh pr merge 12',
        'env GH_REPO=o/open gh pr merge 12',
        "GH_REPO=o/open bash -c 'gh pr merge 12'",
        "GH_REPO=nonsense gh api -X PUT 'repos/{owner}/{repo}/pulls/12/merge'",
      ])
        expect({ command, deny: judged(command, 'o/open')?.deny ?? 'allowed' }).toEqual({ command, deny: expect.stringMatching(UNTOLD) })
    })
    test('a GraphQL merge, which GH_REPO does not move, is judged as it was', () => {
      const merge = `gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: "PR_1"}) { clientMutationId } }'`
      expect(judged(`GH_REPO=o/shut ${merge}`, 'o/open')).toBeUndefined()
      expect(judged(`GH_REPO=o/open ${merge}`, 'o/shut')?.deny).toMatch(/o\/shut is on neither list/)
    })
    test('a workflow run with GH_REPO in front, whose reach was not measured, is one that cannot be told', () => {
      expect(judged('gh workflow run deploy.yml', 'o/open')).toBeUndefined()
      expect(judged('GH_REPO=o/open gh workflow run deploy.yml', 'o/open')?.deny).toMatch(UNTOLD)
    })
    // The shell runs a command with NAME+=value in front of it, the value added to the name's.
    test('a merge behind a setting written NAME+=value is judged as a merge', () => {
      expect(judged('NOTE+=x gh pr merge 12', 'o/shut')?.deny).toMatch(/o\/shut is on neither list/)
      expect(judged('NOTE+=x rtk gh pr merge 12 -R o/shut', 'o/open')?.deny).toMatch(/o\/shut is on neither list/)
      expect(judged('NOTE+=x env gh api -X PUT repos/o/shut/pulls/12/merge', 'o/open')?.deny).toMatch(/o\/shut is on neither list/)
      // Still possible: the same merge in a repository open tonight.
      expect(judged('NOTE+=x gh pr merge 12', 'o/open')).toBeUndefined()
    })
    test('a merge behind GH_REPO+=, which adds to a GH_REPO the command does not show, is one that cannot be told', () => {
      for (const command of [
        'GH_REPO+=o/open gh pr merge 12',
        'GH_REPO=o/open GH_REPO+=x gh pr merge 12',
        'GH_REPO+=o/open rtk gh pr merge 12',
        "GH_REPO+=o/open gh api -X PUT 'repos/{owner}/{repo}/pulls/12/merge'",
      ])
        expect({ command, deny: judged(command, 'o/open')?.deny ?? 'allowed' }).toEqual({ command, deny: expect.stringMatching(UNTOLD) })
      // Still possible: what the command names itself wins over it.
      expect(judged('GH_REPO+=o/shut gh pr merge 12 -R o/open', 'o/shut')).toBeUndefined()
    })
    test('a merge behind GH_HOST+=, which adds to a GH_HOST the command does not show, is one that cannot be told, whatever repository it names', () => {
      for (const command of [
        'GH_HOST+=x gh pr merge 12',
        'GH_HOST+=x gh pr merge 12 -R o/open',
        'GH_HOST=github.com GH_HOST+=x gh pr merge 12',
        'GH_HOST+=x rtk gh pr merge 12',
        'GH_HOST+=x gh api -X PUT repos/o/open/pulls/12/merge',
        `GH_HOST+=x gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: "PR_1"}) { clientMutationId } }'`,
      ])
        expect({ command, deny: judged(command, 'o/open')?.deny ?? 'allowed' }).toEqual({ command, deny: expect.stringMatching(UNTOLD) })
      // Still possible: GH_HOST written with = is a setting like any other, and so is a name that only starts the same.
      expect(judged('GH_HOST=github.com gh pr merge 12', 'o/open')).toBeUndefined()
      expect(judged('GH_HOSTS+=x gh pr merge 12', 'o/open')).toBeUndefined()
    })
    const HELPER = '~/.claude/hooks/lib/merge-when-ready.sh'
    // The helper hands gh the host of the session with every call, as any gh command does, so with
    // GH_HOST+= in front of it the repository it names is one on a host that cannot be told.
    test('the merge helper behind GH_HOST+= is one that cannot be told, whatever repository it names', () => {
      for (const command of [
        `GH_HOST+=x bash ${HELPER} 12`,
        `GH_HOST+=x bash ${HELPER} 12 --repo o/open`,
        `GH_HOST=github.com GH_HOST+=x bash ${HELPER} 12`,
        `GH_HOST+=x ${HELPER} 12 --squash`,
        `NOTE=a GH_HOST+=x zsh ${HELPER} https://github.com/o/open/pull/12`,
      ])
        expect({ command, deny: judged(command, 'o/open')?.deny ?? 'allowed' }).toEqual({ command, deny: expect.stringMatching(UNTOLD) })
      // Still possible: GH_HOST written with = is a setting like any other, and so is a name that only starts the same.
      expect(judged(`GH_HOST=github.com bash ${HELPER} 12`, 'o/open')).toBeUndefined()
      expect(judged(`GH_HOSTS+=x bash ${HELPER} 12`, 'o/open')).toBeUndefined()
    })
    // The helper names its repository to gh on every call it makes: the one its --repo gives, else
    // the origin of the folder it runs in. A repository a gh command names wins over GH_REPO, so
    // GH_REPO in front of the helper moves nothing, and judging the helper by it would pass a merge
    // into a repository closed tonight.
    test('GH_REPO in front of the merge helper moves nothing: it is judged by the repository it names, else by the folder', () => {
      expect(judged(`GH_REPO=o/open bash ${HELPER} 12`, 'o/shut')?.deny).toMatch(/o\/shut is on neither list/)
      expect(judged(`GH_REPO=o/open ${HELPER} 12`, 'o/shut')?.deny).toMatch(/o\/shut is on neither list/)
      expect(judged(`GH_REPO=o/open bash ${HELPER} 12 --repo o/shut`, 'o/open')?.deny).toMatch(/o\/shut is on neither list/)
      expect(judged(`GH_REPO+=o/open bash ${HELPER} 12`, 'o/shut')?.deny).toMatch(/o\/shut is on neither list/)
      // Still possible: the helper's own repository open tonight, whatever GH_REPO says.
      expect(judged(`GH_REPO=o/shut bash ${HELPER} 12`, 'o/open')).toBeUndefined()
      expect(judged(`GH_REPO=o/shut bash ${HELPER} 12 --repo o/open`, 'o/shut')).toBeUndefined()
    })
  })
  // #4788: the reading of a merge sent through the API is mod-kit's, which takes whatever stands
  // where the pull request's number does. The row is the mod's own: what the daytime gates answer
  // for this spelling is not measured, and the shared table holds both recognisers to its rows.
  test('a merge sent to a pull request whose number the shell fills in is a merge (#4788)', () => {
    expect(kinds('gh api -X PUT repos/acme/widget/pulls/$N/merge')).toContain('merge')
    expect(kinds('gh api -X PUT "repos/acme/widget/pulls/$(cat n)/merge"')).toContain('merge')
    // Asking whether one can be merged sends nothing.
    expect(kinds('gh api repos/acme/widget/pulls/$N/merge')).not.toContain('merge')
  })
  // The mod's own rows for the same reason: the daytime gates' answer for them is not measured.
  test('a merge address with a query string after it is a merge (#4788)', () => {
    expect(kinds("gh api -X PUT 'repos/acme/widget/pulls/12/merge?merge_method=squash'")).toContain('merge')
    expect(kinds('gh api -X POST repos/acme/widget/merges?x=1 -f base=main -f head=fix')).toContain('merge')
  })
  // Read only queries are sent with the document in a variable or a heredoc, so the night must not
  // lose them: such a call is judged by the document as written, which names no mutation.
  test('a GraphQL call whose whole document the shell fills in is no merge and no act at all (#4788)', () => {
    expect(kinds('gh api graphql -f query="$Q"')).toEqual([])
    expect(kinds('gh api graphql -f query="$(cat viewer.graphql)"')).toEqual([])
    expect(kinds("gh api graphql -f query=\"$(cat <<'EOF'\nquery { viewer { login } }\nEOF\n)\"")).toEqual([])
    expect(kinds('gh api graphql -F owner=acme -f query="$(cat <<\'EOF\'\nquery($owner: String!) { repositoryOwner(login: $owner) { id } }\nEOF\n)"')).toEqual([])
    // A document that only names a GraphQL variable is read as written.
    expect(kinds("gh api graphql -f query='query($n: Int!) { repository(owner: \"acme\", name: \"widget\") { pullRequest(number: $n) { mergeable } } }' -F n=12")).toEqual([])
    expect(kinds("gh api graphql -f query='mutation($id: ID!) { mergePullRequest(input: {pullRequestId: $id}) { clientMutationId } }' -f id=PR_1")).toEqual(['merge'])
  })
  // #4649: gh sends each of these spellings to GitHub's GraphQL address, or may, so a merge sent by
  // one is a merge. The rows are the mod's own until the gates read the same spellings, since the
  // shared table holds both recognisers to every row it carries.
  test('a merge sent to the GraphQL address in any spelling gh sends there is a merge (#4649)', () => {
    const sent = (address: string, flags = '') => kinds(`gh api${flags} '${address}' -f query='${MERGE_DOCUMENT}'`)
    expect(SURE_ADDRESSES.filter(a => !sent(a).includes('merge'))).toEqual([])
    expect(MAYBE_ADDRESSES.filter(a => !sent(a).includes('merge'))).toEqual([])
    // Another host's address is read no more loosely than GitHub's.
    expect(['graphql', '/graphql', 'https://api.github.com/graphql'].filter(a => !sent(a, ' --hostname ghe.example.invalid').includes('merge'))).toEqual([])
    expect(acts(`gh api /graphql -f query='${MERGE_DOCUMENT}'`).map(a => a.what)).toEqual(['merge a PR through the GitHub API'])
    expect(acts(`gh api '{branch}' -f query='${MERGE_DOCUMENT}'`).map(a => a.what)).toEqual(["merge a PR through the GitHub API, sent to {branch}, which may be GitHub's GraphQL address"])
    // A document that cannot be read is judged as the strictest thing it could be, at each.
    expect(kinds('gh api /graphql -F query=@land.graphql')).toEqual(['merge'])
    expect(kinds('gh api https://api.github.com/graphql --input body.json')).toEqual(['merge'])
    expect(acts(`gh api '{branch}' --input body.json`).map(a => a.what)).toEqual(["call the GitHub API with a query that could not be read, sent to {branch}, which may be GitHub's GraphQL address"])
    expect(kinds(`gh api '/graphql?x=1' -f query='mutation { updateRef(input: {}) { clientMutationId } }'`)).toEqual(['push-default'])
  })
  test('control: a read sent there is no merge, and an address that is not GraphQL is read as before (#4649)', () => {
    const read = (address: string) => kinds(`gh api '${address}' -f query='${READ_DOCUMENT}'`)
    expect([...SURE_ADDRESSES, ...MAYBE_ADDRESSES].filter(a => read(a).length > 0)).toEqual([])
    expect(MAYBE_ADDRESSES.filter(a => kinds(`gh api '${a}'`).length > 0)).toEqual([])
    expect(NEVER_ADDRESSES.filter(a => kinds(`gh api '${a}' -f query='${MERGE_DOCUMENT}'`).length > 0)).toEqual([])
    expect(acts('gh api -X PUT repos/o/r/pulls/12/merge')).toEqual([{ kind: 'merge', what: 'merge through the GitHub API (repos/o/r/pulls/12/merge)', repo: 'o/r' }])
    // An address that may be GraphQL is still the REST call it is spelled as.
    expect(kinds(`gh api -X PATCH repos/o/r/git/refs/heads/graphql -f sha=a1b2c3d4 -f query='${READ_DOCUMENT}'`, { defaultBranch: 'graphql', currentBranch: 'fix-843', scripts: null })).toEqual(['push-default'])
  })
  test('reads are not merges: viewing a PR, reading its merge state, a GraphQL query', () => {
    expect(kinds('gh pr view 12 --json mergeable')).toEqual([])
    expect(kinds('gh api repos/o/r/pulls/12/merge')).toEqual([])
    expect(kinds(`gh api graphql -f query='query { repository(owner: "o", name: "r") { name } }'`)).toEqual([])
    expect(kinds('git merge origin/main')).toEqual([])
  })
  test('deploys: the deploy tools no build knows, gh workflow run, a dispatch, and a package script by name or by body', () => {
    expect(kinds('npx wrangler deploy')).toEqual(['deploy'])
    expect(kinds('supabase functions deploy hello')).toEqual(['deploy'])
    expect(kinds('supabase db reset')).toEqual(['deploy'])
    expect(kinds('supabase secrets set A=b')).toEqual(['deploy'])
    expect(kinds('npm run deploy')).toEqual(['deploy'])
    // A script named publish is a deploy script by name; bare `npm publish` is npm's own publish.
    expect(kinds('npm run publish')).toEqual(['deploy'])
    expect(kinds('pnpm run publish')).toEqual(['deploy'])
    expect(kinds('npm publish')).toEqual(['deploy'])
    expect(kinds('gh workflow run deploy.yml')).toEqual(['deploy'])
    expect(kinds('gh api -X POST repos/o/r/actions/workflows/deploy.yml/dispatches -f ref=main')).toEqual(['deploy'])
    const scripts: Scripts = { ship: cmds('next build && wrangler deploy'), test: cmds('vitest run'), build: cmds('next build') }
    const here: Where = { ...ON_BRANCH, scripts }
    expect(acts('npm run ship', here)).toEqual([{ kind: 'deploy', what: 'run the ship script, which would deploy with wrangler' }])
    expect(kinds('npm test', here)).toEqual([])
    expect(kinds('pnpm build', here)).toEqual([])
    // A package.json that cannot be read: any script it runs could deploy.
    expect(kinds('npm run build', { ...ON_BRANCH, scripts: { unreadable: 'not JSON' } })).toEqual(['deploy'])
    // A package manager's own command (install, ci, add) runs no script by that name, whatever is unreadable.
    for (const c of ['npm install', 'npm ci', 'npm i', 'yarn add left-pad', 'pnpm install', 'bun install']) expect(kinds(c, { ...ON_BRANCH, scripts: { unreadable: 'not JSON' } })).toEqual([])
    // `npm test` runs the script named test, so an unreadable package.json refuses it.
    expect(kinds('npm test', { ...ON_BRANCH, scripts: { unreadable: 'not JSON' } })).toEqual(['deploy'])
    // No package.json: nothing to run.
    expect(kinds('npm run build')).toEqual([])
  })
  test('a database push or migration up is a database change, never a deploy, and a dry run is neither (#5964)', () => {
    for (const c of ['supabase db push', 'npx supabase db push --linked', 'supabase --workdir app db push', 'supabase db push --dry-run=false', 'supabase migration up', 'cd app && supabase db push', 'supabase db push -- --dry-run', 'supabase db push --linked -- --dry-run=true', './node_modules/.bin/supabase db push', '/opt/homebrew/Cellar/supabase/2.50.0/bin/supabase db push'])
      expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    expect(acts('supabase db push')).toEqual([{ kind: 'database', what: 'apply database changes with supabase db push' }])
    expect(acts('supabase migration up')).toEqual([{ kind: 'database', what: 'apply database changes with supabase migration up' }])
    for (const c of ['supabase db push --dry-run', 'supabase db push --linked --dry-run=true', 'supabase db diff', 'supabase migration list', 'supabase status']) expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
    const here: Where = { ...ON_BRANCH, scripts: { migrate: cmds('supabase db push') } }
    expect(acts('npm run migrate', here)).toEqual([{ kind: 'deploy', what: 'run the migrate script, which would deploy with supabase' }])
  })
  test('a push or a migration up is counted however its program is fetched and whichever way migrations is written (#5964)', () => {
    for (const c of DATABASE_CHANGE_CASES) expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    expect(acts('supabase migrations up')).toEqual([{ kind: 'database', what: 'apply database changes with supabase migration up' }])
    for (const c of ['supabase@latest db push', 'supabase@2.1.0 migrations up --linked']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    for (const c of ['wrangler@4 deploy', 'supabase@latest functions deploy f']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['deploy'] })
    expect(acts('pnpm dlx supabase@latest db push')).toEqual([{ kind: 'database', what: 'apply database changes with supabase db push' }])
    for (const c of ['npx wrangler@latest deploy', 'npx supabase@latest functions deploy f', 'bunx supabase@2.1.0 db reset', 'pnpm dlx wrangler@4 deploy', 'pnpx wrangler@4 deploy', 'pnpx -y supabase@latest functions deploy f']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['deploy'] })
    for (const c of ['npx supabase-to-zod@latest --input types.ts', 'npx supabase@latest db push --dry-run', 'npx supabase@latest migration list', 'pnpm install supabase', 'pnpm dlx cowsay supabase db push', 'supabase migrations list'])
      expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
  })
  test('a valued Supabase flag takes the word after it, so the words past it are still the command (#5964)', () => {
    for (const c of ['supabase --profile x migration up', 'supabase --profile x db push', 'supabase -o json db push --linked', 'supabase --dns-resolver https migration up', 'supabase --network-id n db push', 'supabase db --schema public push', 'npx supabase --profile x db push', 'supabase --output-format json --profile x db push'])
      expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    expect(acts('supabase --profile x migration up')).toEqual([{ kind: 'database', what: 'apply database changes with supabase migration up' }])
    for (const c of ['supabase -p db push', 'supabase --workdir app db push', 'supabase --profile=x db push', 'supabase -s db push']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    for (const c of ['supabase db push --password --dry-run', 'supabase db push --password --help', 'supabase migration up -p -h', 'supabase db push --dry-run=false --password --dry-run', 'supabase db push --dry-run --password --dry-run=false']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    for (const c of ['supabase --profile x db push --dry-run', 'supabase --profile x db push --help', 'supabase --profile x db diff', 'supabase --profile db status']) expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
    for (const c of ['supabase --profile x functions deploy f', 'supabase --profile x secrets set A=b', 'supabase --profile x db reset', 'supabase -p functions deploy f']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['deploy'] })
  })
  const MANY_FLAGS = Array.from({ length: 40 }, (_, i) => `--f${i} v${i}`).join(' ')
  test('a flag the reader does not know hides no deploy and no database change, whether its value sits between the words or in front of them, is joined by = or is absent (#6074)', () => {
    for (const flag of ['--jobs 2', '-j 2', '--import-map x', '--jobs=2', '--no-verify-jwt', MANY_FLAGS]) {
      for (const c of [`supabase functions ${flag} deploy hello`, `supabase ${flag} functions deploy hello`, `supabase secrets ${flag} set A=b`, `supabase ${flag} secrets set A=b`, `supabase db ${flag} reset`, `supabase ${flag} db reset`, `npx supabase functions ${flag} deploy hello`])
        expect({ c, k: kinds(c) }).toEqual({ c, k: ['deploy'] })
      for (const c of [`supabase db ${flag} push`, `supabase ${flag} db push`, `supabase migration ${flag} up`, `supabase ${flag} migration up`, `supabase migrations ${flag} up`, `supabase ${flag} migrations up`, `npx supabase db ${flag} push --linked`])
        expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
    }
    expect(acts('supabase migrations --jobs 2 up')).toEqual([{ kind: 'database', what: 'apply database changes with supabase migration up' }])
    expect(acts('supabase --jobs 2 db -j 2 push')).toEqual([{ kind: 'database', what: 'apply database changes with supabase db push' }])
    expect(kinds(`supabase ${MANY_FLAGS} functions ${MANY_FLAGS} deploy hello`)).toEqual(['deploy'])
  })
  test('with such a flag a dry run and a request for help are still neither, and a push whose dry run word follows a bare -- is still a push (#6074)', () => {
    for (const c of ['supabase db --jobs 2 push --dry-run', 'supabase --jobs 2 db push --dry-run=true', 'supabase db --jobs 2 push --help', 'supabase migration --jobs 2 up -h', 'supabase -j 2 migrations up --help']) expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
    for (const c of ['supabase db --jobs 2 push -- --dry-run', 'supabase db --jobs 2 push --dry-run=false', 'supabase migration --jobs 2 up --dry-run']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
  })
  test('a read with a flag the reader does not know in front or between is neither, and so is a command that only carries one of the words (#6074)', () => {
    for (const c of [
      'supabase functions --jobs 2 list',
      'supabase --jobs 2 functions list',
      'supabase secrets --jobs 2 list',
      'supabase -j 2 secrets list',
      'supabase migration --jobs 2 list',
      'supabase --import-map x migration list',
      'supabase db --jobs 2 diff',
      'supabase --jobs 2 db diff',
      `supabase ${MANY_FLAGS} functions ${MANY_FLAGS} list`,
      `supabase ${MANY_FLAGS} db ${MANY_FLAGS} diff`,
      'supabase functions new deploy',
      'supabase functions --jobs 2 new deploy',
      'supabase migration new up',
      'supabase migration new push',
      'supabase secrets list set',
      'supabase --workdir db status',
      'supabase --workdir functions status',
    ])
      expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
  })
  test('a push or migration up asked only for its help is no database change, and one whose help word follows a bare -- still is (#5964)', () => {
    for (const c of ['supabase db push --help', 'supabase db push -h', 'supabase migration up --help', 'npx supabase db push --help', 'supabase --help db push', 'supabase db push --linked -h -- x']) expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
    for (const c of ['supabase db push -- --help', 'supabase db push -- -h', 'supabase migration up -- --help', 'supabase db push --helpful']) expect({ c, k: kinds(c) }).toEqual({ c, k: ['database'] })
  })
  test('a database change is refused only where the repository is closed tonight (#5964)', () => {
    const night = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/live', mergeDeploys: true }], mayDeploy: ['o/open'] })), [{ repo: 'o/waits', why: 'the before bed question about o/waits was not answered' }])
    const database = { kind: 'database' as const, what: 'apply database changes with supabase db push' }
    expect(['o/r', 'o/live', 'o/open'].map(repo => refusalOf(database, policyOf(night, repo)))).toEqual([undefined, undefined, undefined])
    expect(refusalOf(database, policyOf(night, 'o/unlisted'))).toMatch(/, so tonight it applies no database change, as it neither merges nor deploys$/)
    expect(refusalOf({ kind: 'merge', what: 'merge a PR' }, policyOf(night, 'o/unlisted'))).toMatch(/, so tonight it neither merges nor deploys$/)
    expect(refusalOf(database, policyOf(night, 'o/waits'))).toBe('the before bed question about o/waits was not answered, so tonight it applies no database change, as it neither merges nor deploys')
    expect(refusalOf(database, policyOf(night, undefined))).toBe('which repository this reaches could not be told, so tonight it applies no database change, as it neither merges nor deploys')
    expect(refusalOf(database, policyOf(undefined, 'o/r'))).toMatch(/carries no merge and deploy lists/)
    const judge = (command: string, own: string | undefined) => {
      const commands = cmds(command)
      return judgeNight(
        night,
        commands,
        commands.map(() => ({ ...ON_BRANCH, own })),
      )
    }
    expect(judge('supabase db push', 'o/r')).toBeUndefined()
    expect(judge('supabase migration up', 'o/r')).toBeUndefined()
    expect(judge('supabase db push --dry-run', 'o/unlisted')).toBeUndefined()
    expect(judge('supabase db push', 'o/unlisted')?.deny).toMatch(/^Blocked overnight: this would apply database changes with supabase db push, and o\/unlisted is on neither list/)
    expect(judge('supabase db push', 'o/unlisted')?.deny).toMatch(/so tonight it applies no database change, as it neither merges nor deploys\. Leave the database change unapplied and write a note for the morning report saying what is waiting and why; carry on with other work\.$/)
    expect(judge('supabase db push', 'o/unlisted')?.deny).not.toMatch(/PR/)
    expect(judge('gh pr merge 5 --squash', 'o/unlisted')?.deny).toMatch(/Leave the green PR open and write a note for the morning report/)
    expect(judge('supabase functions deploy hello', 'o/r')?.deny).toMatch(/^Blocked overnight: this would deploy with supabase, and o\/r may merge overnight but never deploy/)
    expect(judge('supabase db reset', 'o/r')?.deny).toMatch(/may merge overnight but never deploy/)
    expect(judge('supabase secrets set A=b', 'o/r')?.deny).toMatch(/may merge overnight but never deploy/)
  })
  test("a database change a connector makes is held to the same lists, by the repository of the folder it is sent from (#5964)", () => {
    const night = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/live', mergeDeploys: true }], mayDeploy: ['o/open'] })), [{ repo: 'o/waits', why: 'the before bed question about o/waits was not answered' }])
    const what = 'apply a migration with apply_migration'
    expect(['o/r', 'o/live', 'o/open'].map(repo => judgeNightChange(night, what, repo))).toEqual([undefined, undefined, undefined])
    expect(judgeNightChange(night, what, 'o/unlisted')).toEqual({
      what,
      repo: 'o/unlisted',
      why: 'o/unlisted is on neither list in mods/sleep-repos.local.json, so tonight it applies no database change, as it neither merges nor deploys',
      deny: 'Blocked overnight: this would apply a migration with apply_migration, and o/unlisted is on neither list in mods/sleep-repos.local.json, so tonight it applies no database change, as it neither merges nor deploys. Leave the database change unapplied and write a note for the morning report saying what is waiting and why; carry on with other work.',
    })
    expect(judgeNightChange(night, what, 'o/waits')?.why).toBe('the before bed question about o/waits was not answered, so tonight it applies no database change, as it neither merges nor deploys')
    expect(judgeNightChange(night, what, undefined)?.why).toBe('which repository this reaches could not be told, so tonight it applies no database change, as it neither merges nor deploys')
    expect(judgeNightChange(undefined, what, 'o/r')?.why).toMatch(/carries no merge and deploy lists/)
  })
  // #2124: a wrangler command that only reads (the live Worker's deployments and versions, its
  // logs, its help) is not a deploy, and every command that changes a Worker, or that the list
  // does not name, still is.
  test('wrangler: the read only commands are not deploys, and every write or unknown one is (#2124)', () => {
    for (const read of [
      'npx wrangler deployments list --name my-worker',
      'wrangler deployments status',
      'wrangler versions list --name my-worker',
      'wrangler versions view 1a2b3c --name my-worker',
      'wrangler tail my-worker --format pretty',
      'wrangler triggers --help',
      'wrangler deploy --help',
      'wrangler versions deploy -h',
      'wrangler whoami',
      'wrangler --version',
    ]) expect({ read, kinds: kinds(read) }).toEqual({ read, kinds: [] })
    for (const write of [
      'npx wrangler deploy',
      'wrangler deploy --name my-worker',
      'wrangler versions upload',
      'wrangler versions deploy 1a2b3c@100',
      'wrangler versions secret put KEY',
      'wrangler rollback',
      'wrangler secret put KEY',
      'wrangler secret delete KEY',
      'wrangler secret bulk secrets.json',
      'wrangler triggers deploy',
      'wrangler publish',
      'wrangler delete',
      // A group named without a read subcommand, or with an unknown one, is still taken to deploy.
      'wrangler deployments',
      'wrangler deployments rollback',
      'wrangler versions',
      // A read word that is not the subcommand reads nothing: the command it sits in is judged.
      'wrangler deploy list',
      'wrangler --config wrangler.toml deployments list',
      // After `--`, help is an argument handed on, so the command runs.
      'wrangler deploy -- --help',
      // Unknown subcommands are deploys until the list names them.
      'wrangler kv key put k v',
      'wrangler frobnicate',
      // A word an object inherits names no group.
      'wrangler constructor list',
    ]) expect({ write, kinds: kinds(write) }).toEqual({ write, kinds: ['deploy'] })
  })
  test('a push reaching the default branch, by refspec, by HEAD, by pushing everything, or bare from the default branch', () => {
    expect(kinds('git push origin main')).toEqual(['push-default'])
    expect(kinds('git push origin HEAD:refs/heads/main')).toEqual(['push-default'])
    expect(kinds('git push --force origin +main')).toEqual(['push-default'])
    expect(kinds('git push --all origin')).toEqual(['push-default'])
    expect(kinds('git push', { ...ON_BRANCH, currentBranch: 'main' })).toEqual(['push-default'])
    expect(kinds('git push origin HEAD', { ...ON_BRANCH, currentBranch: 'main' })).toEqual(['push-default'])
    // A branch of its own is ordinary overnight work.
    expect(kinds('git push -u origin fix-843')).toEqual([])
    expect(kinds('git push')).toEqual([])
    expect(kinds('git push origin HEAD')).toEqual([])
    // A current branch that cannot be read is judged the strict way.
    expect(kinds('git push', { ...ON_BRANCH, currentBranch: null })).toEqual(['push-default'])
    // With no default branch known, main and master both count.
    expect(kinds('git push origin master', { ...ON_BRANCH, defaultBranch: null })).toEqual(['push-default'])
    expect(kinds('gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc')).toEqual(['push-default'])
    for (const endpoint of ['repos/o/r/git/refs/heads/main?x=1', 'repos/o/r/git/refs/heads/main/?x=1', 'repos/o/r/git/refs/heads/main#top']) expect({ endpoint, kinds: kinds(`gh api -X PATCH '${endpoint}' -f sha=abc`) }).toEqual({ endpoint, kinds: ['push-default'] })
    expect(kinds("gh api -X PATCH 'repos/o/r/git/refs/heads/fix-1?x=1' -f sha=abc")).toEqual([])
  })

  // #980: mod-kit's branch reader gives no default branch for a checkout whose branch it cannot
  // read (a detached head among them), so any branch named could be the default: judged the strict
  // way, never as main or master alone, which would let a push to a develop default through.
  test('a checkout whose default branch could not be read: every branch a push names could be the default', () => {
    const unread: Where = { defaultBranch: { unreadable: 'a detached head names no branch' }, currentBranch: null, scripts: null }
    expect(acts('git push origin HEAD:feature-1', unread)).toEqual([{ kind: 'push-default', what: 'push feature-1 from a checkout whose default branch could not be read (a detached head names no branch)' }])
    expect(acts('git push origin develop', unread).map(a => a.what)).toEqual(['push develop from a checkout whose default branch could not be read (a detached head names no branch)'])
    // main is a default on any reading, and said as one.
    expect(acts('git push origin main', unread).map(a => a.what)).toEqual(['push main straight to GitHub'])
    expect(acts('git push', unread).map(a => a.what)).toEqual(['push from a branch that could not be read'])
    expect(acts('git push', { ...unread, currentBranch: 'fix-843' }).map(a => a.what)).toEqual(['push fix-843 from a checkout whose default branch could not be read (a detached head names no branch)'])
    expect(kinds('gh api -X PATCH repos/o/r/git/refs/heads/develop -f sha=abc', unread)).toEqual(['push-default'])
    // Read, a default other than main or master is the only one.
    expect(kinds('git push origin feature-1', { ...unread, defaultBranch: 'develop' })).toEqual([])
    expect(kinds('gh api -X PATCH repos/o/r/git/refs/heads/feature-1 -f sha=abc', { ...unread, defaultBranch: 'develop' })).toEqual([])
  })
})

// #1106: claude-sync pull is claude-config's deploy step, the install that makes a merge live. It
// is judged as a deploy of the repository the sync clone it runs from is, by this phase's own rule
// (policyOf, refusalOf), never a second copy of it (L263); phase 3 refuses every other claude-sync
// write, and a pull from anywhere but the live sync clone.
describe('claude-sync pull, the config repository deploy step (#1106)', () => {
  const HOME = `${'/Users'}/x`
  const CLONE = `${'/Users'}/x/claude-config-sync`
  const CONFIG = 'danwright32/claude-config'
  const place: Place = { ...ON_BRANCH, own: CONFIG }
  const judge = (night: unknown, command: string, cwd = `${'/Users'}/x/repo`) => {
    const commands = cmds(command)
    return judgeNight(night, commands, dirsOf(commands, cwd, HOME, command).map(d => (d === CLONE ? place : d === null ? null : { ...ON_BRANCH, own: 'o/r' })))
  }
  const lists = (j: object) => nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: [], ...j })), [])
  test('a pull is a deploy, by any path to the script, and only a pull among the reads', () => {
    for (const c of ['~/claude-config-sync/claude-sync pull', 'bash ~/claude-config-sync/claude-sync pull', `${'/Users'}/x/claude-config-sync/claude-sync pull 2>&1 | tail -5`, 'claude-sync pull', 'bash -x ~/claude-config-sync/claude-sync pull', 'sh -o errexit ~/claude-config-sync/claude-sync pull'])
      expect({ c, k: kinds(c) }).toEqual({ c, k: ['deploy'] })
    for (const c of ['~/claude-config-sync/claude-sync status', '~/claude-config-sync/claude-sync lesson L174', 'git pull'])
      expect({ c, k: kinds(c) }).toEqual({ c, k: [] })
  })
  test('the folder a claude-sync command reaches is the clone its script lives in, never the session folder; a bare name is one that cannot be told', () => {
    const dirs = (command: string) => dirsOf(cmds(command), `${'/Users'}/x/repo`, HOME, command)
    expect(dirs('~/claude-config-sync/claude-sync pull')).toEqual([CLONE])
    expect(dirs('cd ~/claude-config-sync && ./claude-sync pull')).toEqual([CLONE, CLONE])
    expect(dirs(`bash ${'/Users'}/x/Apps/claude-config/claude-sync pull`)).toEqual([`${'/Users'}/x/Apps/claude-config`])
    expect(dirs('claude-sync pull')).toEqual([null])
    // A shell's own options before the script, a value taking one included, are read past.
    expect(dirs('bash -e -o pipefail ~/claude-config-sync/claude-sync pull')).toEqual([CLONE])
    expect(dirs('bash --rcfile /tmp/rc ~/claude-config-sync/claude-sync pull')).toEqual([CLONE])
    expect(dirs('bash ./other.sh ~/claude-config-sync/claude-sync pull')).toEqual([null])
  })
  test('allowed exactly when the night says the config repository may deploy, from any session folder', () => {
    const night = lists({ mayDeploy: [CONFIG] })
    expect(judge(night, '~/claude-config-sync/claude-sync pull')).toBeUndefined()
    expect(judge(night, 'bash ~/claude-config-sync/claude-sync pull', `${'/Users'}/x/elsewhere`)).toBeUndefined()
  })
  test('refused when the config repository is merge only, on neither list, closed, or under an owner that waits, and when the record carries no lists', () => {
    const why = (night: unknown, command = '~/claude-config-sync/claude-sync pull') => judge(night, command)?.why
    expect(why(lists({ mergeOnly: [{ repo: CONFIG, mergeDeploys: false }] }))).toBe(`${CONFIG} may merge overnight but never deploy`)
    expect(why(lists({ mergeOnly: [{ repo: CONFIG, mergeDeploys: true }] }))).toBe(`${CONFIG} may merge overnight but never deploy`)
    // Another repository allowed to deploy is not the config repository.
    expect(why(lists({ mayDeploy: ['o/r'] }))).toBe(`${CONFIG} is on neither list in mods/sleep-repos.local.json, so tonight it neither merges nor deploys`)
    expect(why(nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: [CONFIG] })), [{ repo: CONFIG, why: 'GitHub does not know it' }]))).toBe('GitHub does not know it, so tonight it neither merges nor deploys')
    expect(why(lists({ mayDeploy: [CONFIG], waitOwners: ['danwright32'] }))).toMatch(/^every repository owned by danwright32 waits overnight/)
    expect(why(undefined)).toBe('the sleep record carries no merge and deploy lists, so tonight it neither merges nor deploys')
    // A clone whose repository cannot be told (a bare name, found on PATH) is closed, whatever the lists.
    expect(why(lists({ mayDeploy: [CONFIG] }), 'claude-sync pull')).toBe('which repository this reaches could not be told, so tonight it neither merges nor deploys')
  })
})

// #3398: a git command is placed by the repository it names, from mod-kit's one reading of it
// (gitplace.ts). Until then this rule read --git-dir and --work-tree from the command's words and
// GIT_DIR and GIT_WORK_TREE not at all, so a push named by a setting was judged by the branch of
// the folder it was typed in.
describe('the folder a git command is placed in, by the repository it names (#3398)', () => {
  const HOME = `${'/Users'}/x`
  const CWD = `${'/Users'}/x/repo`
  const dirs = (command: string, cwd = CWD) => dirsOf(cmds(command), cwd, HOME, command)
  // The type check is the judge of this one (tools/check-mods.sh checks a mod's tests too): a caller
  // hands over the call's text every time. While it had a default, a caller leaving it out compiled
  // and read `export GIT_DIR=...` earlier in the call as no naming at all, so the command was placed
  // in the folder it ran in. The call below must not compile (#3398 lessons review).
  // @ts-expect-error the fourth argument, the call's text, is required
  void (() => dirsOf([], CWD, HOME))
  const gitDir =(command: string, cwd = CWD) => {
    const all = cmds(command)
    const at = all.findIndex(c => c.git)
    return dirsOf(all, cwd, HOME, command)[at]
  }
  test('a repository named by GIT_DIR or GIT_WORK_TREE is one that cannot be told, as one named by --git-dir always was', () => {
    for (const c of [
      'GIT_DIR=/elsewhere/.git git push',
      'GIT_WORK_TREE=/elsewhere git push',
      'GIT_DIR=/elsewhere/.git GIT_WORK_TREE=/elsewhere git push origin HEAD',
      'env GIT_DIR=/elsewhere/.git git push',
      'export GIT_DIR=/elsewhere/.git; git push',
      'export GIT_DIR=/elsewhere/.git && git -C /other push',
      'GIT_DIR=/elsewhere/.git; export GIT_DIR; git push',
      'read GIT_DIR; export GIT_DIR; git push',
    ])
      expect({ c, at: gitDir(c) }).toEqual({ c, at: null })
    // The same asked with an empty text still reads the setting in front of the command, which the reader hands on.
    expect(dirsOf(cmds('GIT_DIR=/elsewhere/.git git push'), CWD, HOME, '')).toEqual([null])
  })
  test('so a push named that way is judged at its strictest, never by the branch of the folder it was typed in', () => {
    const night = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: ['o/r'] })), [])
    const judge = (command: string) => judgeNight(night, cmds(command), dirs(command).map(d => (d === null ? null : { ...ON_BRANCH, own: 'o/r' })))
    // The control: typed on a feature branch, a push naming no branch goes ahead.
    expect(judge('git push')).toBeUndefined()
    expect(judge('GIT_DIR=/elsewhere/.git git push')?.what).toBe('push from a branch that could not be read')
    expect(judge('export GIT_DIR=/elsewhere/.git; git push')?.what).toBe('push from a branch that could not be read')
    expect(judge('GIT_WORK_TREE=/elsewhere git push origin HEAD')?.what).toBe('push from a branch that could not be read')
    // The review of #3532: a commit message quoting a setting sets none, so the push behind it is
    // judged by the branch of its folder, as it was before #3398. A setting that is a word of the
    // git command itself, or of any command that is no plain data, still closes the rule.
    expect(judge('git commit -m "read GIT_DIR=/elsewhere/.git as git does" && git push')).toBeUndefined()
    expect(dirs('echo "GIT_DIR=/elsewhere/.git" && git push')).toEqual([CWD, CWD])
    expect(judge('git -c GIT_DIR=/elsewhere/.git push')?.what).toBe('push from a branch that could not be read')
    expect(gitDir('echo "GIT_DIR=/elsewhere/.git" > /tmp/e; . /tmp/e; git push')).toBeNull()
  })
  test('the controls: no -C, one -C and a cd are placed as before, and what was untold stays untold', () => {
    expect(dirs('git push')).toEqual([CWD])
    expect(dirs('git -C /other push')).toEqual(['/other'])
    expect(dirs('git -C sub push')).toEqual([`${CWD}/sub`])
    expect(dirs('cd /other && git push')).toEqual(['/other', '/other'])
    expect(dirs('cd /other && git -C sub push')).toEqual(['/other', '/other/sub'])
    expect(dirs('git -C "$W" push')).toEqual([null])
    expect(dirs('cd "$W" && git push')).toEqual([null, null])
    // Behind a cd that cannot be followed even a -C written in full was untold, and still is.
    expect(dirs('cd "$W" && git -C /other push')).toEqual([null, null])
    expect(dirs('git --git-dir=/elsewhere/.git push')).toEqual([null])
    expect(dirs('git -c x=y --work-tree /w push')).toEqual([null])
    // Prose naming a variable, and a read of one, name no repository.
    expect(dirs('git commit -m "read GIT_DIR as git does" && git push')).toEqual([CWD, CWD])
    expect(gitDir('echo "$GIT_DIR"; git push')).toBe(CWD)
  })
  // The review of #3532. A word before the subcommand that only SPELLS --git-dir or --work-tree is,
  // to mod-kit's reader as to git, the value of the option in front of it (--namespace, -c, -C), or
  // names nothing where no value follows it. Until #3398 this rule read those words itself and
  // closed on every one of them; read through the reader alone, each was placed in a folder, and a
  // push spelled that way went ahead from a feature branch. Every form is built here, never listed:
  // each option of git's that takes the next word, holding each spelling.
  test('a word before the subcommand that only spells --git-dir or --work-tree still closes the rule, as the value of another option or with no value of its own (#3532 review)', () => {
    const night = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: ['o/r'] })), [])
    const judge = (command: string) => judgeNight(night, cmds(command), dirs(command).map(d => (d === null ? null : { ...ON_BRANCH, own: 'o/r' })))
    const spelled = ['--git-dir=/elsewhere/.git', '--git-dir', '--work-tree=/elsewhere', '--work-tree']
    const forms: string[] = []
    for (const option of ['--namespace', '-c', '-C'])
      for (const word of spelled)
        for (const first of ['', '-C . ', '-c x=y ']) forms.push(`git ${first}${option} ${word}`)
    for (const f of forms) {
      expect({ f, at: gitDir(`${f} push`) }).toEqual({ f, at: null })
      expect({ f, at: gitDir(`${f} checkout main`) }).toEqual({ f, at: null })
      expect({ f, what: judge(`${f} push`)?.what }).toEqual({ f, what: 'push from a branch that could not be read' })
    }
    // One with no value and no subcommand after it names nothing the reader hands on, and closed too.
    for (const f of ['git --git-dir', 'git --work-tree', 'git -C . --git-dir', 'git -C /other --work-tree']) expect({ f, at: gitDir(f) }).toEqual({ f, at: null })
    // The controls: the same options holding any other value are placed as they always were, and
    // the spelling after the subcommand is an argument of it, which this rule never read.
    expect(dirs('git --namespace ns push')).toEqual([CWD])
    expect(dirs('git -c x=y push')).toEqual([CWD])
    expect(dirs('git -C /other -c x=y push')).toEqual(['/other'])
    expect(judge('git --namespace ns push')).toBeUndefined()
    expect(dirs('git push origin --git-dir')).toEqual([CWD])
  })
  test('more than one -C is still not followed here, wherever it leads (#3398, Dan to decide)', () => {
    // mod-kit now says where a chain leads (/a/b), and this rule read every chain as a repository
    // that cannot be told. Placing it where git runs is the right reading and a loosening (a push
    // refused tonight could go ahead), so the old reading stands until Dan chooses.
    expect(dirs('git -C /a -C b push')).toEqual([null])
    expect(dirs('git -C a -C /c push')).toEqual([null])
    expect(dirs('git -C "$A" -C b push')).toEqual([null])
  })
})
