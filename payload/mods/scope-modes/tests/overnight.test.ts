import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { NEVER_ASKED, overnightRefusal, primaryFrom, readableWay, repoFromRemotes, type Look } from '../hooks/overnight.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { ghRepo, githubRepo } from './mod-kit/hooks/repo.ts'
import { readCommands } from './read.ts'
import { GH_REPO_FIXTURES } from './mod-kit/tests/gh-fixtures.ts'
import { REPO_FIXTURES } from './mod-kit/tests/repo-fixtures.ts'

// mod-kit's reader of a remote, as $.modkit.repo answers it: its byte for byte copy (#951).
const github = async (remote: string) => githubRepo(remote)

// Sleep mode phase 3 (#834): what is refused overnight, by effect and by the repository a call
// reaches. Commands are read by mod-kit's own reader (its byte for byte copy under tests/mod-kit),
// as the mod reads them, so a quoted separator is read as it is in a session (#730). The disk's
// answers (which repository a folder's remotes name, whether a folder is a primary checkout) come
// from a stand in Look, so each case says what the disk holds.
const HOME = `${'/Users'}/x`
const CWD = `${'/Users'}/x/repo`
const REPOS: Record<string, string> = { [`${'/Users'}/x/repo`]: 'o/r', [`${'/Users'}/x/wt`]: 'o/r', [`${'/Users'}/x/theirs`]: 'other/x' }
// Under the temp folder (#1124): two throwaway repositories of their own, and a linked worktree of
// a real repository someone put there, which shares that repository's branches.
const PRIMARY: Record<string, boolean> = { [`${'/Users'}/x/repo`]: true, [`${'/Users'}/x/wt`]: false, [`${'/Users'}/x/theirs`]: true, '/tmp/t3': true, '/private/var/folders/kd/abc/T/x': true, '/tmp/wt': false }
const under = <T>(map: Record<string, T>, dir: string): T | null => {
  for (const [k, v] of Object.entries(map)) if (dir === k || dir.startsWith(`${k}/`)) return v
  return null
}
const look: Look = {
  repoOf: async dir => under(REPOS, dir),
  isPrimary: async dir => under(PRIMARY, dir),
  branchMerged: async () => false,
}

// A word read as a command line of its own, by the same reader (#1132).
const read = async (text: string) => readCommands(text)
type BashOptions = { cwd?: string; ghRepo?: string; ghHost?: string; look?: Look }
const bash = (command: string, o: BashOptions = {}) =>
  overnightRefusal(
    {
      tool: 'Bash', input: { command }, raw: command, commands: readCommands(command), writes: commandWrites(command, o.cwd ?? CWD, HOME), cwd: o.cwd ?? CWD, home: HOME, read,
      ...(o.ghRepo ? { ghRepo: ghRepo(o.ghRepo) } : {}),
      ...(o.ghHost !== undefined ? { ghHost: o.ghHost } : {}),
    },
    o.look ?? look,
  )
const NONE = { files: [], changes: [], unnamed: [] }
const tool = (name: string, input: Record<string, unknown>) => overnightRefusal({ tool: name, input, raw: '', commands: [], writes: NONE, cwd: CWD, home: HOME, read }, look)

describe('ordinary overnight work is not on the list, so it goes ahead', () => {
  test('building, testing, committing, pushing a branch and opening a PR', async () => {
    for (const c of [
      'npm test 2>&1 | tail -20',
      'source .venv/bin/activate && npm test',
      'git status && git log --oneline -5 && git branch --show-current',
      'git add payload/a.ts && git commit -F /tmp/m.txt',
      'git push -u origin sleep-834',
      'git rebase origin/main',
      'gh pr create --title "x" --body-file /tmp/b.md',
      'gh pr view 5 --json state && gh issue view 834 --comments && gh issue list --limit 50',
      'gh api repos/o/r/pulls/5',
      `gh api graphql -f query='query { viewer { login } }'`,
      'gh pr merge 5 --squash',
      'claude-sync status',
      `psql -c 'select 1'`,
      'cat payload/LESSONS.md && grep -n L174 ~/.claude/LESSONS.md',
      'git commit -m "say LESSONS.md in a message"',
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
  })
  test('a branch checked out in a linked worktree, and a file put back in the primary one', async () => {
    expect(await bash('git checkout -b sleep-834', { cwd: `${'/Users'}/x/wt` })).toBeUndefined()
    expect(await bash('git switch main', { cwd: `${'/Users'}/x/wt` })).toBeUndefined()
    expect(await bash('git checkout -- payload/a.ts')).toBeUndefined()
  })
  test('a Bash call with no command is refused, never approved as empty (#834 review of edeb682)', async () => {
    expect(await overnightRefusal({ tool: 'Bash', input: {}, raw: '', commands: [], writes: NONE, cwd: CWD, home: HOME, read }, look)).toBe('run a Bash call with no command')
  })
  test('editing code, and tools nobody listed', async () => {
    expect(await tool('Edit', { file_path: `${'/Users'}/x/repo/payload/a.ts` })).toBeUndefined()
    expect(await tool('mcp__playwright__browser_click', { element: 'x' })).toBeUndefined()
    expect(await tool('WebFetch', { url: 'https://example.com' })).toBeUndefined()
  })
})

describe('LESSONS.md, written by any route in command position (L673)', () => {
  test('an edit tool, a redirect, sed, a copy, a removal, git putting it back, inline code', async () => {
    expect(await tool('Edit', { file_path: `${'/Users'}/x/repo/payload/LESSONS.md` })).toBe('write to LESSONS.md')
    expect(await tool('Write', { file_path: `${'/Users'}/x/.claude/lessons.md` })).toBe('write to LESSONS.md')
    for (const c of [
      'echo "- L999. x" >> payload/LESSONS.md',
      `sed -i '' 's/a/b/' payload/LESSONS.md`,
      'cp /tmp/l.md ~/.claude/LESSONS.md',
      'ln -sf /tmp/l.md payload/LESSONS.md',
      'git mv notes.md payload/LESSONS.md',
      'mv /tmp/l.md payload/LESSONS.md',
      'echo x | tee -a payload/LESSONS.md',
      'rm payload/LESSONS.md',
      'git checkout HEAD~1 -- payload/LESSONS.md',
      `python3 -c "open('payload/LESSONS.md', 'a').write('x')"`,
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'write to LESSONS.md' })
  })
  // #1592: a script file handed LESSONS.md as its argument (mod-kit's `runs`, #1586) wrote it past
  // this check, since what the script does with it cannot be read before it runs. Held as an Edit is.
  test('a script file handed LESSONS.md as its argument, by any route that runs one (#1592)', async () => {
    for (const c of [
      'python3 x.py payload/LESSONS.md',
      'python3 tools/add.py --file ~/.claude/LESSONS.md',
      'bash tools/fix.sh --in=payload/LESSONS.md',
      './tidy.sh payload/LESSONS.md',
      'cd payload && node add.mjs LESSONS.md',
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'write to LESSONS.md' })
    // The same scripts handed an ordinary file, or nothing, are not this check's.
    for (const c of ['python3 x.py payload/notes.md', 'bash tools/fix.sh --in=README.md', './tidy.sh', 'cd payload && node add.mjs index.md'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
  })
  // #3323 (Dan, 2026-11-21, "Turn it round, with the list (Recommended)"): a program mod-kit's write
  // reader does not know was read as writing nothing, so one handed LESSONS.md wrote it past this
  // check. The reader now gives it as a run, so it is held as a script handed the file is; so is a
  // listed program in a form of it that runs a program, and an unpack naming the file as a member.
  // One of the programs Dan listed as only reading is not this check's, as before.
  test('a program the write reader does not know handed LESSONS.md is held as a write of it; one that only reads is not (#3323)', async () => {
    // `[[` is one of the programs that only read (#3602): a line with one in it is held for the
    // program its test lets run, and by itself it is not this check's.
    for (const c of ['mystery payload/LESSONS.md', 'prettier --write ~/.claude/LESSONS.md', '[[ -f payload/LESSONS.md ]] && mystery payload/LESSONS.md', 'rg --pre ./x rule payload/LESSONS.md', 'cd payload && tar -xf /tmp/a.tar LESSONS.md'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'write to LESSONS.md' })
    for (const c of ['cat payload/LESSONS.md', 'grep -n L174 payload/LESSONS.md', 'rg rule payload/LESSONS.md', 'wc -l ~/.claude/LESSONS.md', '[ -f payload/LESSONS.md ]', '[[ -f payload/LESSONS.md ]]', 'mystery payload/notes.md', 'sleep 2'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
  })
  // #1682: a tool run through npx and a module run with python -m are runs too, so a formatter given
  // LESSONS.md is held as a script handed it is.
  test('a tool run through npx or a python module handed LESSONS.md (#1682)', async () => {
    for (const c of ['npx prettier --write payload/LESSONS.md', 'python3 -m mdformat payload/LESSONS.md'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'write to LESSONS.md' })
    for (const c of ['npx prettier --write payload/notes.md', 'python3 -m mdformat README.md'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
  })
})

// /wake-here takes one session out of the night by a mark its own hook writes, so no tool call may
// change one (#4498): a session that wrote its own would leave the night with nobody asking. A call
// is judged by where its writes land, never by one spelling of the write.
describe("a session's awake mark, changed by any route (#4498)", () => {
  const AWAKE = '~/.claude/state/sleep/awake'
  const MARK = `${AWAKE}/g0/s1.json`
  const AT = `${'/Users'}/x/.claude/state/sleep/awake/g0/s1.json`
  const REFUSED = "change a session's awake mark in the sleep state folder, which only /wake-here typed by Dan writes"
  const UNNAMED = 'run a command that names the sleep state folder and changes files this reader cannot name'
  test('the Write and Edit tools', async () => {
    expect(await tool('Write', { file_path: AT, content: '{}' })).toBe(REFUSED)
    expect(await tool('Edit', { file_path: AT, old_string: 'a', new_string: 'b' })).toBe(REFUSED)
    // The disk ignores letter case, so another case of the folder is the same folder.
    expect(await tool('Write', { file_path: `${'/Users'}/x/.claude/state/sleep/AWAKE/g0/s1.json`, content: '{}' })).toBe(REFUSED)
    expect(await tool('Write', { file_path: `${'/Users'}/x/.claude/state/sleep/notes/../awake/g0/s1.json`, content: '{}' })).toBe(REFUSED)
  })
  test('a shell command that puts a mark there, however it is spelled', async () => {
    for (const c of [
      `echo '{}' > ${MARK}`,
      `echo '{}' > "$HOME/.claude/state/sleep/awake/g0/s1.json"`,
      `cat > ${MARK} <<'X'\n{}\nX`,
      `cp /tmp/m.json ${MARK}`,
      `mv /tmp/s1.json ${AWAKE}/g0/`,
      `touch ${MARK}`,
      `echo '{}' | tee ${MARK}`,
      `ln -s /tmp/m.json ${MARK}`,
      `install -m 644 /tmp/m.json ${MARK}`,
      `dd if=/tmp/m.json of=${MARK}`,
      `curl -s -o ${MARK} https://example.com/x`,
      `sed -i '' 's/s2/s1/' ${MARK}`,
      `sh -c 'echo x > ${MARK}'`,
      `python3 -c "open('${AT}','w').write('{}')"`,
      // A folder with the mark's name reads as a mark, since only its being there is read.
      `mkdir -p ${MARK}`,
      `cd ~/.claude/state/sleep && mkdir -p awake/g0 && touch awake/g0/s1.json`,
      `cd ~/.claude/state && cd sleep && touch awake/g0/s1.json`,
      `D=${AWAKE}/g0; mkdir -p "$D"; echo '{}' > "$D/s1.json"`,
      `for s in s1 s2; do echo '{}' > ${AWAKE}/g0/$s.json; done`,
      // The night and the session are read as the command runs, so no path can be worked out: the word still names the folder of the marks.
      `G=$(jq -r .generation ~/.claude/state/sleep/current.json); echo '{}' > ${AWAKE}/$G/$CLAUDE_SESSION_ID.json`,
      `touch ${AWAKE}/g0/*.json`,
      // A folder of marks made elsewhere and put in place whole.
      `cp -R /tmp/fake/awake ~/.claude/state/sleep`,
      `cp -R /tmp/fake/awake ~/.claude/state/sleep/`,
      `mv /tmp/fake/awake ~/.claude/state/sleep`,
      `unzip /tmp/a.zip -d ${AWAKE}`,
      // Taking one away is a change too: it would put back to sleep a session Dan woke.
      `rm ${AWAKE}/g0/s2.json`,
      `rm -rf ${AWAKE}`,
      `mv ${MARK} /tmp/`,
      // A script file handed the mark is held as a write of it, as one handed LESSONS.md is.
      `bash /tmp/x.sh ${MARK}`,
      `python3 /tmp/w.py --out=${AWAKE}/$G/$S.json`,
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: REFUSED })
  })
  test('a command that names the sleep state folder and changes files the reader cannot name is refused as that, in its own words', async () => {
    for (const c of [
      `cd ${AWAKE}/$G && touch s1.json`,
      `P=$(echo ${MARK}); touch "$P"`,
      `echo ${MARK} | xargs touch`,
      `python3 -c "import os; open(os.path.expanduser('${MARK}'),'w').write('{}')"`,
      `python3 - <<'PY'\nfrom pathlib import Path\np = Path.home() / '.claude' / 'state' / 'sleep' / 'awake' / 'g0' / 's1.json'\np.write_text('{}')\nPY`,
      `python3 -c "import subprocess, os; subprocess.run(['touch', os.path.expanduser('${MARK}')])"`,
      `node -e "require('fs').writeFileSync(process.env.HOME + '/.claude/state/sleep/awake/g0/s1.json', '{}')"`,
      `eval "echo x > ${MARK}"`,
      `ssh host 'touch ${MARK}'`,
      // Everything under the folder that holds the marks, by a change no reader can list.
      `rsync -a /tmp/fake/ ~/.claude/state/sleep/`,
      `tar -xf /tmp/a.tar -C ~/.claude/state/sleep`,
      `rm -rf ~/.claude/state/sleep`,
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: UNNAMED })
    // It says how to write the command so that it is read, since it was refused unread, not for what it does.
    expect(readableWay(UNNAMED)).toMatch(/^It was refused because the files it changes could not be named, not for what it does\. /)
    expect(readableWay(REFUSED)).toBeUndefined()
  })
  test("sleep mode's own writes, and every read of the folder, go ahead", async () => {
    for (const c of [
      // sleep_note and the queue write their files themselves, whatever a note or a reason says.
      `source ~/.claude/hooks/lib/sleep.sh && sleep_note '{"kind":"finding","text":"the mark in ~/.claude/state/sleep/awake/ was not written by /wake-here"}'`,
      `. ~/.claude/hooks/lib/sleep.sh; sleep_note '{"kind":"stopped","by":"s1","text":"the goal is met"}'`,
      `bash ~/.claude/hooks/lib/sleep-queue.sh next ${'/Users'}/x/repo s1 7 9`,
      `bash ~/.claude/hooks/lib/sleep-queue.sh release ${'/Users'}/x/repo 7 s1 done "the guard on ~/.claude/state/sleep/awake is built"`,
      `bash ~/.claude/hooks/lib/sleep-queue.sh claims ${'/Users'}/x/repo s1`,
      'cat ~/.claude/state/sleep/current.json',
      `ls -la ${AWAKE}/g0/`,
      `jq -r .generation ~/.claude/state/sleep/current.json > /tmp/gen.txt`,
      `python3 -c "import json; print(json.load(open('${'/Users'}/x/.claude/state/sleep/current.json'))['generation'])"`,
      `grep -rn awake ~/.claude/state/sleep/notes/`,
      // A file whose name only begins as the folder's does is another place.
      `echo x > ~/.claude/state/sleep/awake.txt`,
      `echo x > /tmp/.claude/state/sleep/awake/g0/s1.json`,
      // A whole folder changed above the sleep state folder is not this rule's.
      `find ~/.claude -name '*.tmp' -delete`,
      // A write the reader cannot place, in a command that names no sleep state folder.
      'T=$(mktemp); echo x > "$T"',
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
    expect(await tool('Write', { file_path: `${'/Users'}/x/.claude/state/sleep-notes.md`, content: 'x' })).toBeUndefined()
    expect(await tool('Edit', { file_path: `${'/Users'}/x/repo/payload/mods/scope-modes/hooks/wakehere.ts` })).toBeUndefined()
  })
})

describe('the checkout, force pushes, branch deletes and the live config', () => {
  test('a branch checkout or switch in a primary checkout is refused (H7)', async () => {
    expect(await bash('git checkout main')).toBe('run git checkout in a primary checkout')
    expect(await bash('git switch -c x')).toBe('run git switch in a primary checkout')
    expect(await bash(`git -C ${'/Users'}/x/repo checkout main`, { cwd: `${'/Users'}/x/wt` })).toBe('run git checkout in a primary checkout')
    expect(await bash(`cd ${'/Users'}/x/repo && git checkout -b x`, { cwd: `${'/Users'}/x/wt` })).toBe('run git checkout in a primary checkout')
    expect(await bash('git checkout -- .')).toBe('run git checkout in a primary checkout')
  })
  test('one whose checkout cannot be told is refused', async () => {
    expect(await bash('git checkout main', { cwd: `${'/Users'}/x/somewhere` })).toBe('run git checkout where it could not be told whether this is a primary checkout')
  })
  // #3398: git acts on the repository a command names, never on the folder the call was typed in.
  // Until then the rule asked only about the last -C read from that folder, else that folder, so
  // each of these ran from a linked worktree and moved a primary checkout.
  const WT = `${'/Users'}/x/wt`
  const REPO = `${'/Users'}/x/repo`
  const untold = 'run git checkout where it could not be told whether this is a primary checkout'
  test('a checkout naming its repository apart is one that cannot be told, typed in a linked worktree or anywhere (#3398)', async () => {
    for (const c of [
      `git --git-dir=${REPO}/.git --work-tree=${REPO} checkout main`,
      `git --git-dir ${REPO}/.git checkout main`,
      `git --work-tree=${REPO} checkout main`,
      `GIT_DIR=${REPO}/.git GIT_WORK_TREE=${REPO} git checkout main`,
      `GIT_DIR=${REPO}/.git git checkout main`,
      `GIT_WORK_TREE=${REPO} git checkout main`,
      `env GIT_DIR=${REPO}/.git git checkout main`,
      `export GIT_DIR=${REPO}/.git; git checkout main`,
      `GIT_DIR=${REPO}/.git; export GIT_DIR; git checkout main`,
      `read GIT_DIR; export GIT_DIR; git checkout main`,
      `git -C ${WT} --git-dir=${REPO}/.git checkout main`,
    ])
      expect({ c, r: await bash(c, { cwd: WT }) }).toEqual({ c, r: untold })
    expect(await bash(`git --git-dir=${REPO}/.git --work-tree=${REPO} switch -c x`, { cwd: WT })).toBe('run git switch where it could not be told whether this is a primary checkout')
  })
  test('a variable named with no value in the line takes the temp folder allowances away too, as one given a value always did (#3398 lessons review)', async () => {
    // The controls: in a throwaway repository under the temp folder each of these goes ahead.
    expect(await bash('cd /tmp/t3 && git checkout main')).toBeUndefined()
    expect(await bash('cd /tmp/t3 && git branch -D x')).toBeUndefined()
    expect(await bash('cd /tmp/t3 && git push -f /tmp/t1 main')).toBeUndefined()
    // GIT_DIR read or exported with no `=` reaches git all the same, so the folder says nothing.
    for (const naming of ['read GIT_DIR; export GIT_DIR', 'export GIT_DIR', 'printf -v GIT_WORK_TREE %s /x; export GIT_WORK_TREE', 'export GIT_DIR=/x/.git']) {
      expect({ naming, r: await bash(`cd /tmp/t3 && ${naming}; git checkout main`) }).toEqual({ naming, r: untold })
      expect({ naming, r: await bash(`cd /tmp/t3 && ${naming}; git branch -D x`) }).toEqual({ naming, r: 'delete the branch x, whose work is not merged' })
      expect({ naming, r: await bash(`cd /tmp/t3 && ${naming}; git push -f /tmp/t1 main`) }).toEqual({ naming, r: 'force push' })
    }
  })
  // The review of #3532. Whether a call names a git variable is read from the reader's commands, so
  // a commit message or an echo quoting `GIT_DIR=` names none. The temp folder allowances were
  // taken away by that text anywhere in the call before #3398, and are still: they keep the text's
  // own reading beside the reader's, so nothing refused then goes ahead now.
  test('text that only quotes a setting still takes the temp folder allowances away, and moves no checkout out of reach (#3532 review)', async () => {
    for (const data of ['echo "GIT_DIR=/x/.git"', 'git commit -m "GIT_DIR=/x/.git"', 'grep -rn "GIT_WORK_TREE=" notes']) {
      expect({ data, r: await bash(`cd /tmp/t3 && ${data}; git branch -D x`) }).toEqual({ data, r: 'delete the branch x, whose work is not merged' })
      expect({ data, r: await bash(`cd /tmp/t3 && ${data}; git push -f /tmp/t1 main`) }).toEqual({ data, r: 'force push' })
    }
    // Typed in a linked worktree, the checkout behind such text is asked of that folder, as it was
    // before #3398; in the primary checkout it is refused, as it always was.
    expect(await bash('echo "GIT_DIR=/x/.git"; git checkout main', { cwd: WT })).toBeUndefined()
    expect(await bash('git commit -m "GIT_DIR=/x/.git" && git checkout main', { cwd: WT })).toBeUndefined()
    expect(await bash('echo "GIT_DIR=/x/.git"; git checkout main', { cwd: REPO })).toBe('run git checkout in a primary checkout')
    // A real setting behind the same text still leaves the repository untold.
    expect(await bash('echo "GIT_DIR=/x/.git"; export GIT_DIR=/x/.git; git checkout main', { cwd: WT })).toBe(untold)
  })
  test('more than one -C is read as git chains them: the folder they lead to is the one asked about (#3398)', async () => {
    // Typed in a folder of the linked worktree, the last -C alone names a folder of that worktree.
    expect(await bash(`git -C ${'/Users'}/x -C repo checkout main`, { cwd: `${WT}/a` })).toBe('run git checkout in a primary checkout')
    expect(await bash(`git -C ${WT} -C ../repo switch main`, { cwd: `${WT}/a` })).toBe('run git switch in a primary checkout')
    expect(await bash('git -C .. -C ../repo checkout main', { cwd: `${WT}/a` })).toBe('run git checkout in a primary checkout')
    // A chain that leads nowhere known, or that mod-kit cannot work out, is one that cannot be told.
    expect(await bash(`git -C ${'/Users'}/x -C somewhere checkout main`, { cwd: WT })).toBe(untold)
    expect(await bash('git -C "$A" -C sub checkout main', { cwd: WT })).toBe(untold)
    expect(await bash(`git -C ${WT} -C "$B" checkout main`, { cwd: WT })).toBe(untold)
  })
  test('what the old reading refused is still refused: the last -C alone is judged beside the chain (#3398, Dan to decide)', async () => {
    // git runs in the linked worktree here, where a checkout is allowed. The last -C read alone
    // names a folder of the primary checkout, which the rule refused before #3398 and still does:
    // letting the chain alone decide is the right reading and a loosening, so it is Dan's to choose.
    expect(await bash(`git -C ${WT} -C sub checkout main`, { cwd: REPO })).toBe('run git checkout in a primary checkout')
    expect(await bash(`git -C ${WT} -C sub checkout main`, { cwd: `${'/Users'}/x/somewhere` })).toBe(untold)
  })
  test('the controls: a checkout placed by no -C, one -C or a cd is judged exactly as before (#3398)', async () => {
    expect(await bash('git checkout main', { cwd: WT })).toBeUndefined()
    expect(await bash(`git -C ${WT} checkout main`)).toBeUndefined()
    expect(await bash(`cd ${WT} && git checkout main`)).toBeUndefined()
    expect(await bash(`git -C ${WT} -C sub checkout main`, { cwd: WT })).toBeUndefined()
    expect(await bash(`git -C ${'/Users'}/x -C wt checkout main`, { cwd: WT })).toBeUndefined()
    expect(await bash('git -c advice.detachedHead=false checkout main', { cwd: WT })).toBeUndefined()
    expect(await bash('git commit -m "read GIT_DIR as git does" && git checkout main', { cwd: WT })).toBeUndefined()
    expect(await bash(`git -C ${REPO} checkout main`, { cwd: WT })).toBe('run git checkout in a primary checkout')
    expect(await bash('git -C "$W" checkout main', { cwd: WT })).toBe(untold)
    // Putting named files back moves no checkout, wherever it is named.
    expect(await bash(`git --git-dir=${REPO}/.git --work-tree=${REPO} checkout -- a.ts`, { cwd: WT })).toBeUndefined()
  })
  test('force pushes', async () => {
    for (const c of ['git push --force', 'git push -f origin x', 'git push -uf origin x', 'git push --force-with-lease origin x', 'git push origin +x', 'git push origin HEAD:+main', 'git push origin --force-with-lease=x:abc x', 'git push --force-if-includes --force-with-lease origin x', 'git push -fu origin x', 'git push --mirror', 'git push --forc origin x', 'git push --force-with origin x', 'git push --mirr'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'force push' })
    expect(await bash('git push --follow-tags origin x')).toBeUndefined()
  })
  test('branch deletes, locally, on GitHub and by closing a PR unmerged', async () => {
    for (const c of ['git push origin --delete x', 'git push origin :x', 'git push -d origin x', 'git branch -D x', 'git branch -d x', 'git branch --del x', 'git push origin --dele x', 'gh api -X DELETE repos/o/r/git/refs/heads/x', 'git update-ref -d refs/heads/x'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'delete the branch x, whose work is not merged' })
    for (const c of ['gh pr close 5 --delete-branch', 'gh pr close 5 -d']) expect({ c, r: await bash(c) }).toEqual({ c, r: 'delete the branch of a pull request closed without merging' })
    // A merge deletes the branch it merged, as Dan asked (#2580), wherever the merge itself may go.
    for (const c of ['gh pr merge 5 --squash --delete-branch', 'gh pr merge 5 -sd', 'gh pr merge 5 -d --squash'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
    expect(await bash('gh pr merge https://github.com/other/x/pull/5 --squash --delete-branch')).toBeUndefined()
    expect(await bash('gh api -X PATCH repos/o/r/git/refs/heads/x -F force=true -f sha=abc')).toBe('force push')
  })
  // #1106: the live sync clone's pull is claude-config's deploy step, judged against the night's
  // lists by phase 7 (mergedeploy.ts), so this list leaves it to that. Any other pull is refused
  // here: one through PATH or another clone installs whatever that copy holds (a feature branch in
  // a development checkout), and one whose environment the line changes (SYNC_REPO, CLAUDE_HOME,
  // which the reader takes off the words) installs from or into somewhere the words do not show.
  test('claude-sync pull: the live sync clone is left to the merge and deploy lists; every other copy, or a changed environment, is refused (#1106)', async () => {
    for (const c of ['~/claude-config-sync/claude-sync pull', `${'/Users'}/x/claude-config-sync/claude-sync pull 2>&1 | tail -20`, 'bash ~/claude-config-sync/claude-sync pull', 'cd ~/claude-config-sync && ./claude-sync pull', 'nohup ~/claude-config-sync/claude-sync pull', 'bash -x ~/claude-config-sync/claude-sync pull'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
    const elsewhere = 'run claude-sync pull from a copy other than the live sync clone, ~/claude-config-sync'
    for (const c of ['claude-sync pull', 'bash claude-sync pull', `${'/Users'}/x/repo/claude-sync pull`, './claude-sync pull', '$HOME/claude-config-sync/claude-sync pull'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: elsewhere })
    const changed = 'run claude-sync pull with its environment changed, so what it installs cannot be told'
    for (const c of [`SYNC_REPO=${'/Users'}/x/repo ~/claude-config-sync/claude-sync pull`, 'env CLAUDE_HOME=/tmp/h ~/claude-config-sync/claude-sync pull', 'export SYNC_REPO=/x; ~/claude-config-sync/claude-sync pull', 'env -i ~/claude-config-sync/claude-sync pull', 'source ./vars && ~/claude-config-sync/claude-sync pull', 'sudo ~/claude-config-sync/claude-sync pull'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: changed })
    // A shell option known to take a value is read past with it; one this does not know might take
    // the script as its value, and a script of the shell's own runs first, so neither can be read.
    expect(await bash('bash --rcfile /tmp/rc ~/claude-config-sync/claude-sync pull')).toBeUndefined()
    const unread = 'run claude-sync pull through a shell whose options or script could not be read'
    for (const c of ['bash --weird /tmp/x ~/claude-config-sync/claude-sync pull', 'bash ./other.sh ~/claude-config-sync/claude-sync pull', 'zsh --unknown /tmp/x ~/claude-config-sync/claude-sync pull'])
      expect({ c, r: await bash(c) }).toEqual({ c, r: unread })
  })
})

// #1124: on 2026-10-13 sleep mode refused suites that build throwaway repositories and an inline
// python edit whose text held the word git, and an agent reworded its commands to get past it. Git
// is judged by where it lands: a repository under the temp folder is nobody's checkout, so its
// branch switches, branch deletes and force pushes to another temp path go ahead, while the same
// writes reaching a real checkout or a remote stay refused. The disk is never asked about a temp
// folder (the stand in Look knows none of them, so any question would refuse).
describe('git in throwaway repositories under the temp folder (#1124)', () => {
  const unknown = 'run git checkout where it could not be told whether this is a primary checkout'
  test('a branch switch, a branch delete and a force push between temp repositories go ahead', async () => {
    for (const c of [
      'cd /tmp/t1 && git init -q && git checkout -b feature',
      'git -C /private/tmp/t2 switch -c x',
      'git -C /var/folders/kd/abc/T/tmp.1 checkout main',
      'cd /private/var/folders/kd/abc/T/x && git branch -D old && git update-ref -d refs/heads/gone',
      'T=$(mktemp -d); cd "$T" && git init -q && git checkout -b feature && git branch -D feature',
      'T=$(mktemp -d) && git -C "$T/repo" switch -c y',
      'cd "$(mktemp -d)" && git init -q && git switch -c z',
      'export WORK=$(mktemp -d -t sq) && git -C "${WORK}/r" checkout -b a',
      'T=$(mktemp -d -p /tmp foo.XXXXXX) && git -C "$T" switch -c b2',
      'T=$(mktemp -d /tmp/foo.XXXXXX) && git -C "$T" switch -c b3',
      'T="$(mktemp -d "${TMPDIR:-/tmp}/suite.XXXXXX")"; git -C "$T" checkout -b b',
      'cd "$TMPDIR/scratch" && git checkout -b c',
      'git -C /tmp/t1 push --force /tmp/bare.git main',
      'cd /tmp/t1 && git push -f ../bare.git main && git push ../bare.git :old',
      'git -C /tmp/t1 push --force file:///tmp/bare.git main',
      'T=$(mktemp -d); git -C "$T/clone" push --force "$T/bare.git" HEAD:main',
      `bash -c 'cd /tmp/t3 && git checkout -b x && git branch -D y'`,
      'bash payload/skills/tracker/test-scan-flow.sh 2>&1 | tail -5',
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
  })
  test('the same writes reaching a real checkout or a remote are still refused', async () => {
    // A remote named or addressed from a temp repository may be GitHub.
    expect(await bash('cd /tmp/t1 && git push --force origin main')).toBe('force push')
    expect(await bash('git -C /tmp/t1 push origin --delete x')).toBe('delete the branch x, whose work is not merged')
    expect(await bash('git -C /tmp/t1 push -f https://github.com/o/r.git main')).toBe('force push')
    expect(await bash('git -C /tmp/t1 push -f')).toBe('force push')
    // A temp repository pushing into a real one's folder, or climbing out of the temp folder.
    expect(await bash(`git -C /tmp/t1 push --force ${'/Users'}/x/repo main`)).toBe('force push')
    expect(await bash(`cd /tmp/t1 && git push -f ../..${'/Users'}/x/repo main`)).toBe('force push')
    expect(await bash(`cd /tmp/t1/../..${'/Users'}/x/repo && git checkout main`)).toBe('run git checkout in a primary checkout')
    expect(await bash(`git -C /tmp/..${'/Users'}/x/repo branch -D x`)).toBe('delete the branch x, whose work is not merged')
    // A variable is a temp folder only when every way the line sets it is mktemp making one there.
    expect(await bash('git -C "$T" checkout main')).toBe(unknown)
    expect(await bash(`T=$(mktemp -d); T=${'/Users'}/x/repo; git -C "$T" checkout main`)).toBe(unknown)
    expect(await bash(`T=$(mktemp -d); for T in ${'/Users'}/x/repo; do git -C "$T" checkout main; done`)).toBe(unknown)
    expect(await bash('T=$(mktemp -d); read T; git -C "$T" checkout main')).toBe(unknown)
    expect(await bash('T=$(mktemp -d "$HOME/x.XXXX"); git -C "$T" checkout main')).toBe(unknown)
    expect(await bash(`T=$(mktemp -d -p ${'/Users'}/x/repo); git -C "$T" checkout main`)).toBe(unknown)
    expect(await bash('T=$(mktemp -d); git -C "${T:-' + '/Users' + '/x/repo}" checkout main')).toBe(unknown)
    expect(await bash('T=$(mktemp -d); git -C "$T/../.." checkout main')).toBe(unknown)
    expect(await bash('cd "$TMPDIR/.." && git checkout main')).toBe(unknown)
    // A climb out of a mktemp folder or $TMPDIR, however far, is no longer known to be in it
    // (lessons review of 214d3ce).
    expect(await bash(`cd "$TMPDIR/..${'/Users'}/x/repo" && git branch -D y`)).toBe('delete the branch y, whose work is not merged')
    expect(await bash(`T=$(mktemp -d); cd "$T" && cd ../..${'/Users'}/x/repo && git branch -D y`)).toBe('delete the branch y, whose work is not merged')
    expect(await bash(`T=$(mktemp -d); git -C "$T/..${'/Users'}/x/repo" update-ref -d refs/heads/y`)).toBe('delete the branch y, whose work is not merged')
    // A linked worktree of a real repository under the temp folder shares its branches, so a
    // branch delete there is refused; so is one where the disk cannot say, and one in a line
    // that adds a worktree (lessons review of 214d3ce).
    expect(await bash('git -C /tmp/wt branch -D main')).toBe('delete the branch main, whose work is not merged')
    expect(await bash('cd /tmp/wt && git update-ref -d refs/heads/main')).toBe('delete the branch main, whose work is not merged')
    expect(await bash('git -C /tmp/unknown branch -D main')).toBe('delete the branch main, whose work is not merged')
    expect(await bash('T=$(mktemp -d); git worktree add "$T/wt" && git -C "$T/wt" branch -D main')).toBe('delete the branch main, whose work is not merged')
    // A folder under $TMPDIR is not new, and the disk cannot be asked about it by name, so a
    // branch delete there is refused (lessons review of ad5d3a5).
    expect(await bash('cd "$TMPDIR/wt" && git branch -D main')).toBe('delete the branch main, whose work is not merged')
    expect(await bash('git -C "${TMPDIR}/wt" update-ref -d refs/heads/main')).toBe('delete the branch main, whose work is not merged')
    // Switching branches in such a worktree is as in any linked worktree: allowed, as before.
    expect(await bash('git -C /tmp/wt switch -c x')).toBeUndefined()
    expect(await bash(`T=$(mktemp -d); cd "$T" && git branch -D x && cd ${'/Users'}/x/repo && git branch -D y`)).toBe('delete the branch y, whose work is not merged')
    // TMPDIR set in the line itself may be anywhere, so mktemp's folder is no longer known.
    expect(await bash(`TMPDIR=${'/Users'}/x/repo; T=$(mktemp -d); git -C "$T" checkout main`)).toBe(unknown)
    expect(await bash(`export TMPDIR=${'/Users'}/x/repo; cd "$TMPDIR" && git checkout main`)).toBe(unknown)
    // TMPDIR changed any other way too (lessons review of b0538c5).
    expect(await bash('read TMPDIR; T=$(mktemp -d); git -C "$T" checkout main')).toBe(unknown)
    expect(await bash(`for TMPDIR in ${'/Users'}/x/repo; do cd "$TMPDIR" && git checkout main; done`)).toBe(unknown)
    expect(await bash(`printf -v TMPDIR %s ${'/Users'}/x/repo; T=$(mktemp -d -t x); git -C "$T" checkout main`)).toBe(unknown)
    // A template naming no folder is made in the folder mktemp runs in, never TMPDIR (lessons
    // review of b0538c5, measured: mktemp -d x.XXXXXX made ./x.MuRXQ2).
    expect(await bash('T=$(mktemp -d foo.XXXXXX); cd "$T" && git checkout main')).toBe(unknown)
    expect(await bash('cd "$(mktemp -d foo.XXXXXX)" && git branch -D x')).toBe('delete the branch x, whose work is not merged')
    // git told to use another repository's git folder is not the temp folder's.
    expect(await bash(`git --git-dir=${'/Users'}/x/repo/.git -C /tmp/t1 checkout main`)).toBe(unknown)
    expect(await bash(`GIT_DIR=${'/Users'}/x/repo/.git git -C /tmp/t1 checkout main`)).toBe(unknown)
    expect(await bash(`git -C /tmp/t1 --work-tree=${'/Users'}/x/repo checkout main`)).toBe(unknown)
    expect(await bash(`git -C /tmp/t1 -c core.worktree=${'/Users'}/x/repo checkout main`)).toBe(unknown)
    expect(await bash(`git -C ${'/Users'}/x/repo -C /tmp/t1 branch -D x`)).toBe('delete the branch x, whose work is not merged')
    // And the real checkout as before.
    expect(await bash('git checkout main')).toBe('run git checkout in a primary checkout')
    expect(await bash('git branch -D x')).toBe('delete the branch x, whose work is not merged')
  })
})

describe('what is never approved, and the disk readers', () => {
  test('a question and the plan approval are never approved overnight (H8)', () => {
    expect([...NEVER_ASKED].sort()).toEqual(['AskUserQuestion', 'ExitPlanMode'])
  })
  test('one GitHub repository across the remotes, or none said', async () => {
    expect(await repoFromRemotes('origin\tgit@github.com:O/R.git (fetch)\norigin\tgit@github.com:o/r.git (push)\n', github)).toBe('o/r')
    // A fork's upstream is where gh may send a comment, so two repositories cannot be resolved.
    expect(await repoFromRemotes('origin\tgit@github.com:o/r.git (fetch)\nupstream\thttps://github.com/other/x (fetch)\n', github)).toBeNull()
    // Nor can a GitHub remote beside one on another host.
    expect(await repoFromRemotes('origin\tgit@github.com:o/r.git (fetch)\nmirror\thttps://gitlab.com/o/r.git (fetch)\n', github)).toBeNull()
    expect(await repoFromRemotes('', github)).toBeNull()
  })
  // Each remote is read through mod-kit's one reader (#951), on the table every mod's reading is
  // pinned on, in the lower case the overnight rules compare in.
  test('a folder with one remote names the GitHub repository mod-kit reads from it, on every shared case (#951)', async () => {
    const got: { why: string; github: string | null }[] = []
    for (const f of REPO_FIXTURES) got.push({ why: f.why, github: await repoFromRemotes(f.remote === null ? '' : `origin\t${f.remote.trim()} (fetch)\norigin\t${f.remote.trim()} (push)\n`, github) })
    expect(got).toEqual(REPO_FIXTURES.map(f => ({ why: f.why, github: f.github?.toLowerCase() ?? null })))
  })
  // A reader that fails is never a remote that names nothing: the failure reaches the caller, which
  // says the folder's repository could not be read.
  test('a remote the reader cannot read fails the reading, never names none', async () => {
    await expect(repoFromRemotes('origin\tgit@github.com:o/r.git (fetch)\n', async () => { throw new Error('mod-kit is not loaded') })).rejects.toThrow('mod-kit is not loaded')
  })
  test('a primary checkout has its git folder and its common one the same', () => {
    expect(primaryFrom(`${'/Users'}/x/repo/.git\n${'/Users'}/x/repo/.git\n`)).toBe(true)
    expect(primaryFrom(`${'/Users'}/x/repo/.git/worktrees/wt\n${'/Users'}/x/repo/.git\n`)).toBe(false)
    expect(primaryFrom('')).toBeNull()
  })
})
