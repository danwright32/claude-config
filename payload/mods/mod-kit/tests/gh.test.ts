import { describe, expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { pipeline } from '../hooks/commands.ts'
import { flagOf, ghArgs, hasFlag, mergeHelperArgs, type GhArgs } from '../hooks/gh.ts'

// The one reading of a gh command's arguments (#834, moved here from scope-modes in #961): each
// spelling gh accepts reads the same, and the repository it names is read by repo.ts's ghRepo.
const gh = (line: string) => ghArgs(line.split(' ')) as GhArgs
const api = (line: string) => gh(line).api as NonNullable<GhArgs['api']>

describe('ghArgs reads gh as pflag does', () => {
  test('words that are not gh are no gh command, a gh named by its path is', () => {
    expect(ghArgs(['git', 'status'])).toBeUndefined()
    expect(ghArgs([])).toBeUndefined()
    expect(ghArgs(['/opt/homebrew/bin/gh', 'pr', 'view'])?.sub).toBe('pr')
  })
  test('a long flag with its value joined or apart', () => {
    expect(api('gh api --method=DELETE repos/o/r/git/refs/heads/x').method).toBe('DELETE')
    expect(api('gh api --method DELETE repos/o/r/git/refs/heads/x').method).toBe('DELETE')
    expect(api('gh api --method=DELETE repos/o/r/git/refs/heads/x').endpoint).toBe('repos/o/r/git/refs/heads/x')
  })
  test('a short flag with its value attached', () => {
    expect(api('gh api -XDELETE repos/o/r/git/refs/heads/x').method).toBe('DELETE')
    expect(api('gh api -fkey=val repos/o/r/pulls')).toEqual({ method: 'POST', endpoint: 'repos/o/r/pulls', fields: ['key=val'], input: false, repo: 'o/r', query: null })
    expect(gh('gh pr comment 5 -Rother/x -b hi').named).toBe('other/x')
  })
  test('short flags clustered, each a flag of its own', () => {
    const a = gh('gh pr merge 5 -sd')
    expect(hasFlag(a, '-s')).toBe(true)
    expect(hasFlag(a, '-d', '--delete-branch')).toBe(true)
    // The same letter takes a value where the command gives it one: -m is a milestone to create.
    expect(flagOf(gh('gh pr create -m Sleep -t x'), '-m', '--milestone')).toBe('Sleep')
    expect(flagOf(gh('gh pr merge 5 -m'), '-m')).toBe(true)
  })
  test('the subcommand, its action and its positionals, past every flag and value', () => {
    const a = gh('gh issue comment -R o/r 834 --body x')
    expect([a.sub, a.act, a.positionals]).toEqual(['issue', 'comment', ['834']])
    expect(gh('gh api -X POST repos/o/r/issues -f title=x').positionals).toEqual(['repos/o/r/issues'])
  })
  test("a redirect is the shell's, taken off wherever it stands before gh is handed its words (#5567)", () => {
    const read = (line: string) => ghArgs(pipeline(line)[0]!.words)
    const merge = ghArgs(['gh', 'pr', 'merge', '5', '-R', 'o/r', '--squash'])
    for (const line of [
      'gh pr merge 5 -R o/r --squash 2>&1',
      'gh pr merge 5 -R o/r --squash > /tmp/out 2>&1',
      'gh pr merge 5 -R o/r --squash >/tmp/out',
      'gh pr merge 5 -R o/r --squash >> /tmp/out',
      'gh pr merge 5 -R o/r --squash &> /tmp/out',
      'gh pr merge 5 -R o/r --squash 2>/dev/null',
      'gh pr merge 5 -R o/r --squash 2> /dev/null',
      'gh pr merge 5 -R o/r --squash < /dev/null',
      'gh pr merge 2>&1 5 -R o/r --squash',
      'gh pr 2>&1 merge 5 -R o/r --squash',
      'gh pr > /tmp/out merge 5 -R o/r --squash',
      'gh 2>&1 pr merge 5 -R o/r --squash',
      'gh > /tmp/out pr merge 5 -R o/r --squash',
    ])
      expect({ line, read: read(line) }).toEqual({ line, read: merge })
    expect(read('gh 2>&1 -R o/r pr merge 5')).toMatchObject({ sub: 'pr', act: 'merge', positionals: ['5'], named: 'o/r', unreadable: false })
    expect(read('gh pr merge -- 5 2>&1')?.positionals).toEqual(['5'])
    expect(read('gh pr merge --squash 2>&1')?.positionals).toEqual([])
    expect(read("gh issue comment 5 --body-file - <<'EOF'\nhi\nEOF")).toMatchObject({ positionals: ['5'], flags: [{ name: '--body-file', value: '-' }] })
    expect(read('gh api repos/o/r/pulls/5 2>&1')?.api).toMatchObject({ method: 'GET', endpoint: 'repos/o/r/pulls/5' })
    expect(read('gh 2>&1 api -X DELETE repos/o/r/git/refs/heads/x')?.api).toMatchObject({ method: 'DELETE', endpoint: 'repos/o/r/git/refs/heads/x' })
  })
  test("a flag's own value that looks like a redirect stays its value (#5567)", () => {
    const read = (line: string) => ghArgs(pipeline(line)[0]!.words) as GhArgs
    expect(flagOf(read('gh pr comment 5 --body ">" 2>&1'), '--body')).toBe('>')
    expect(flagOf(read('gh pr comment 5 -b "> quoted line"'), '-b')).toBe('> quoted line')
    expect(read('gh pr comment 5 --body ">" 2>&1').positionals).toEqual(['5'])
  })
  test('a word that may be a quoted argument hides neither itself nor the flag after it (#5567)', () => {
    const read = (line: string) => ghArgs(pipeline(line)[0]!.words) as GhArgs
    expect(hasFlag(read('gh pr merge ">" --admin --squash'), '--admin')).toBe(true)
    expect(read('gh pr merge ">" --admin --squash').positionals).toEqual(['>'])
    expect(hasFlag(read("gh pr merge '<' --auto"), '--auto')).toBe(true)
    expect(read('gh pr merge --squash ">"').positionals).toEqual(['>'])
    expect(read('gh issue close 5 --comment ">" -R o/r').named).toBe('o/r')
    expect(read('gh pr merge 12>/tmp/out --squash').positionals).not.toEqual([])
    expect(read('gh pr merge ">x" --squash').positionals).toEqual(['>x'])
    expect(read('gh pr merge "&>x"').positionals).toEqual(['&>x'])
    expect(read('gh pr merge ">" 2>&1').positionals).toEqual(['>'])
    expect(read('gh pr merge ">" > /tmp/out').positionals).toEqual(['>'])
    expect(read('gh pr merge ">"').positionals).toEqual(['>'])
    expect(read('gh pr merge 12 --squash 2>/tmp/out').positionals).toEqual(['12'])
  })
  test('only gh api carries an api reading', () => {
    expect(gh('gh pr view 5').api).toBeUndefined()
    expect(api('gh api repos/o/r/pulls/5').method).toBe('GET')
  })
})

// #1251: the merge helper hands its arguments to `gh pr merge`, so they are read as gh reads them,
// here alone; scope-modes and is it live each found it by its file's name themselves before. Only a
// command that RUNS it counts (Dan, 2026-10-16): one that reads or names the file does not, and one
// that may run it but cannot be read for certain counts, with a reading that cannot be told.
const H = '~/.claude/hooks/lib/merge-when-ready.sh'
const helpersIn = (line: string) => pipeline(line).map(mergeHelperArgs).filter(h => h !== undefined)
const helperIn = (line: string) => {
  const found = helpersIn(line)
  if (found.length !== 1) throw new Error(`${line}: ${found.length} helper readings`)
  return found[0] as GhArgs
}
describe('the merge helper, read as the gh pr merge it runs', () => {
  test('run by bash, by its path or by its name, its arguments are read as gh pr merge reads them', () => {
    const viaBash = helperIn(`bash ${'/Users'}/x/.claude/hooks/lib/merge-when-ready.sh 12 --squash -Ro/x`)
    expect(viaBash).toEqual(ghArgs(['gh', 'pr', 'merge', '12', '--squash', '-Ro/x']))
    expect(viaBash).toMatchObject({ sub: 'pr', act: 'merge', positionals: ['12'], named: 'o/x', unreadable: false })
    expect(helperIn(`${H} https://github.com/O/Z/pull/3`).named).toBe('o/z')
    expect(helperIn('rtk bash merge-when-ready.sh 7 --repo=o/w').named).toBe('o/w')
    expect(helperIn('bash merge-when-ready.sh')).toMatchObject({ sub: 'pr', act: 'merge', positionals: [], unreadable: false })
  })
  test('a redirect on its line is never one of the words it is handed (#5567)', () => {
    for (const line of [`bash ${H} 12 --repo o/r 2>&1`, `bash ${H} 2>&1 12 --repo o/r`, `bash ${H} 12 --repo o/r > /tmp/out 2>&1`, `${H} 12 --repo o/r 2>/dev/null`])
      expect({ line, read: helperIn(line) }).toMatchObject({ line, read: { positionals: ['12'], named: 'o/r', unreadable: false } })
  })
  test('every way of running it is a run of it, its repository read from what it is handed', () => {
    const runs = [
      `bash ${H} 12 --repo o/r`,
      `sh ${H} 12 --repo o/r`,
      `zsh ${H} 12 --repo o/r`,
      `/bin/bash ${H} 12 --repo o/r`,
      `bash -x ${H} 12 --repo o/r`,
      `bash -o pipefail ${H} 12 --repo o/r`,
      `bash -- ${H} 12 --repo o/r`,
      `fish ${H} 12 --repo o/r`,
      `source ${H} 12 --repo o/r`,
      `. ${H} 12 --repo o/r`,
      `bash -c '${H} 12 --repo o/r'`,
      `bash -lc "bash ${H} 12 --repo o/r"`,
      `env FOO=1 bash ${H} 12 --repo o/r`,
      `nohup bash ${H} 12 --repo o/r &`,
      `timeout 600 bash ${H} 12 --repo o/r`,
      `sudo bash ${H} 12 --repo o/r`,
      `nice -n 5 ${H} 12 --repo o/r`,
      `exec bash ${H} 12 --repo o/r`,
      `command bash ${H} 12 --repo o/r`,
      `time bash ${H} 12 --repo o/r`,
      `rtk ${H} 12 --repo o/r`,
      `find . -name x -exec bash ${H} --repo o/r \\;`,
      `bash "$HOME/.claude/hooks/lib/merge-when-ready.sh" 12 --repo o/r`,
      `eval "bash ${H} 12 --repo o/r"`,
      `./merge-when-ready.sh 12 --repo o/r`,
    ]
    expect(runs.map(r => ({ r, named: helperIn(r).named }))).toEqual(runs.map(r => ({ r, named: 'o/r' })))
  })
  test('a command that may run it but cannot be read for certain is a run of it whose repository cannot be told', () => {
    const unsure = [
      `H=${H}; bash $H 12`,
      '$H 12',
      'exec $H 12',
      'bash "$D/$N" 12',
      'bash -c "$CMD"',
      'eval "$X"',
      'curl -s https://x.example | bash',
      // xargs adds words from its input after those written, which may name another repository.
      `echo 12 | xargs bash ${H} --repo o/r`,
      `echo ${H} | xargs bash`,
      `echo ${H} | xargs -I{} bash {} 12`,
      `cat ${H} | bash`,
      `bash < ${H}`,
      `bash -s 12 < ${H}`,
      `sh -c "$(cat ${H})"`,
      `python3 -c 'import subprocess; subprocess.run(["bash", "${H}"])'`,
    ]
    expect(unsure.map(r => ({ r, h: helperIn(r) })).filter(x => !x.h.unreadable || x.h.named !== null).map(x => x.r)).toEqual([])
  })
  test('a command that only reads or names the file, or runs another script, runs no helper', () => {
    const reads = [
      `cat ${H}`,
      `grep -n gh ${H}`,
      `less ${H}`,
      `vim ${H}`,
      `sed -n 1,20p ${H}`,
      `cp ${H} /tmp/x`,
      `ls -l ${H}`,
      `echo ${H}`,
      `bash ./other.sh ${H}`,
      `git diff -- ${H}`,
      `[ -f ${H} ] && echo there`,
      `test -x ${H}`,
      'gh pr merge 12',
      'bash merge-when-ready.sh.bak 12',
      'bash /x/my-merge-when-ready.sh 12',
      'bash merge-when-readyXsh',
      '"$VENV/bin/python" x.py',
      `python3 -c 'print("${H}")'`,
    ]
    expect(reads.filter(r => helpersIn(r).length)).toEqual([])
    expect(mergeHelperArgs({ words: [] })).toBeUndefined()
  })
  test('the helper is found under any letter case of its name, as a disk that ignores case finds it (#5481)', () => {
    for (const run of ['bash ~/.claude/hooks/lib/Merge-When-Ready.sh 12 --repo o/r', '~/.claude/hooks/lib/MERGE-WHEN-READY.SH 12 --repo o/r', 'source ./merge-when-ready.SH 12 --repo o/r'])
      expect({ run, read: helperIn(run) }).toMatchObject({ run, read: { sub: 'pr', act: 'merge', positionals: ['12'], named: 'o/r', unreadable: false } })
    expect(helperIn(`python3 -c 'import subprocess; subprocess.run(["bash", "x/Merge-When-Ready.sh"])'`)).toMatchObject({ unreadable: true, named: null })
    expect(['bash Merge-When-Ready.sh.bak 12', 'bash /x/My-Merge-When-Ready.sh 12', 'cat Merge-When-Ready.sh'].filter(r => helpersIn(r).length)).toEqual([])
  })
  test('a repository flag the helper hands gh with no value is one that cannot be read', () => {
    expect(helperIn(`bash ${H} 12 -R`)).toMatchObject({ named: null, unreadable: false })
  })
})

// #3036: eval of the merge helper was read, eval of `gh pr merge` itself was not, and a merge behind
// ssh or in an alias being set was read as running nothing, so a guard asking this reader what a
// command merges was told nothing. Inside eval's text it is read as gh reads it; behind ssh (another
// machine's repository) or in an alias (run later, with words nobody has typed yet) it is a merge
// that cannot be read, its repository null.
describe('a gh pr merge the words do not run themselves (#3036)', () => {
  const unsureOnes = (lines: string[]) => lines.map(r => ({ r, h: helpersIn(r) })).filter(x => x.h.length !== 1 || !x.h[0]?.unreadable || x.h[0]?.named !== null || x.h[0]?.act !== 'merge').map(x => x.r)
  test("inside eval's text it is read as gh reads it, as the helper there is", () => {
    const runs = [
      'eval "gh pr merge 12 --squash --repo o/r"',
      'eval gh pr merge 12 --squash --repo o/r',
      "eval 'gh pr merge 12 --squash -R o/r'",
      'builtin eval "gh pr merge 12 --squash --repo o/r"',
      'eval "cd /w/x && gh pr merge 12 --squash --repo o/r"',
      'eval "rtk gh pr merge 12 --repo o/r"',
      'eval "sudo /opt/homebrew/bin/gh pr merge 12 --repo o/r"',
      'eval "GH_TOKEN=x gh pr merge 12 --repo o/r"',
      'eval "gh pr view 12 && gh pr merge 12 --repo o/r"',
      'eval "eval \'gh pr merge 12 --repo o/r\'"',
      `bash -c 'eval "gh pr merge 12 --repo o/r"'`,
      'rtk proxy eval "gh pr merge 12 --repo o/r"',
    ]
    expect(runs.map(r => ({ r, h: helpersIn(r).map(h => [h.sub, h.act, h.positionals, h.named, h.unreadable]) }))).toEqual(runs.map(r => ({ r, h: [['pr', 'merge', ['12'], 'o/r', false]] })))
    expect(helperIn('eval "gh pr merge 12 --squash -d"')).toEqual(ghArgs(['gh', 'pr', 'merge', '12', '--squash', '-d']))
  })
  test('one eval cannot be read for certain is a merge that cannot be read', () => {
    expect(
      unsureOnes([
        // A flag gh does not know before the subcommand, and a subcommand or action the shell fills in.
        'eval "gh --frob x pr merge 12"',
        'eval "gh pr $ACT 12 --repo o/r"',
        'eval "gh $SUB merge 12"',
        'eval "$GH pr merge 12"',
        // Two merges in one text: which repository each reaches is not one answer.
        'eval "gh pr merge 1 -R a/b; gh pr merge 2 -R c/d"',
        `eval "gh pr merge 1 -R a/b; bash ${H} 2 -R c/d"`,
      ]),
    ).toEqual([])
  })
  test('eval of a gh call that is no merge, or of text that only names one, runs none', () => {
    const none = ['eval "gh pr view 12"', 'eval "gh pr list --search merge"', 'eval "echo gh pr merge 12"', 'eval "git merge main"', "eval 'printf %s \"gh pr merge\" > note.txt'", 'eval', 'builtin eval']
    expect(none.filter(r => helpersIn(r).length)).toEqual([])
  })
  test('behind ssh it is a merge that cannot be read, wherever ssh puts its options', () => {
    expect(
      unsureOnes([
        'ssh host gh pr merge 12 --squash --repo o/r',
        "ssh host 'gh pr merge 12 --squash'",
        'ssh -p 2222 -i ~/.ssh/k me@host "cd repo && gh pr merge 12"',
        'ssh -tt -oStrictHostKeyChecking=no host sudo gh pr merge 12',
        'ssh host -p 2222 gh pr merge 12',
        'ssh -- host gh pr merge 12',
        `ssh host bash ${H} 12 --repo o/r`,
        `ssh host '${H} 12'`,
        `ssh host 'eval "gh pr merge 12"'`,
        '/usr/bin/ssh host gh pr merge 12',
        'rtk ssh host gh pr merge 12',
        // What the other machine's shell fills in is a command nobody can read.
        "ssh host '$TOOL 12'",
        // An option ssh does not know: where its command starts cannot be told, so every word may start it.
        'ssh --frob host gh pr merge 12',
        'ssh -Z x host gh pr merge 12',
        // xargs adds words from its input after those written.
        'echo gh pr merge 12 | xargs ssh host',
      ]),
    ).toEqual([])
  })
  test('ssh running no merge runs none', () => {
    const none = ['ssh host', 'ssh host ls', 'ssh "$HOST" uptime', 'ssh -p 22 host gh pr view 12', "ssh host 'git status'", `ssh host cat ${H}`, 'ssh host echo gh pr merge 12', 'ssh -i gh host ls', 'ssh -l merge gh ls', 'scp x host:gh', 'ssh-add -l']
    expect(none.filter(r => helpersIn(r).length)).toEqual([])
  })
  test('an alias being set to gh pr merge, or to the start of one, is a merge that cannot be read', () => {
    expect(
      unsureOnes([
        "alias m='gh pr merge 12 --squash --repo o/r'",
        'alias m="gh pr merge"',
        "alias -g m='gh pr merge'",
        "builtin alias m='gh pr merge 12'",
        "alias a=b m='cd x; gh pr merge 3'",
        // The words typed after it later finish the command: `g pr merge 12`, `p merge 12`.
        'alias g=gh',
        "alias p='gh pr'",
        "alias g='gh -R o/r'",
        "alias g='rtk gh'",
        `alias ship='bash ${H}'`,
        `alias ship=${H}`,
        "alias x='$TOOL'",
      ]),
    ).toEqual([])
  })
  test('an alias set to anything else, or only listed, runs none', () => {
    const none = ["alias ll='ls -l'", "alias gs='git status'", "alias v='gh pr view'", "alias i='gh issue'", 'alias', 'alias m', 'alias -p', `alias c='cat ${H}'`, 'unalias m']
    expect(none.filter(r => helpersIn(r).length)).toEqual([])
  })
  test('builtin runs the source after it, so the helper it sources is read', () => {
    expect(helperIn(`builtin source ${H} 12 --repo o/r`).named).toBe('o/r')
    expect(helperIn(`builtin . ${H} 12 --repo o/r`).named).toBe('o/r')
    expect(helpersIn('builtin cd /w/x')).toEqual([])
  })
})

describe('the repository a gh command names', () => {
  test('-R or --repo first, in every spelling, a dotted owner included', () => {
    expect(gh('gh pr close 5 -R other/x').named).toBe('other/x')
    expect(gh('gh pr close 5 --repo=other/x').named).toBe('other/x')
    expect(gh('gh pr close 5 --repo other/x').named).toBe('other/x')
    expect(gh('gh pr close 5 -R my.org/x').named).toBe('my.org/x')
    expect(gh('gh pr close 5 -R https://github.com/Other/X').named).toBe('other/x')
  })
  test('a global flag before the subcommand is read, its value never taken for the subcommand', () => {
    const a = gh('gh -R other/x pr close 5')
    expect([a.sub, a.act, a.positionals, a.named]).toEqual(['pr', 'close', ['5'], 'other/x'])
    expect(gh('gh --repo=o/x pr merge 3').named).toBe('o/x')
    expect(gh('gh --repo o/x pr merge 3').sub).toBe('pr')
    // Read once, as a global flag, whatever value flags the subcommand has (#834 review of 734e266).
    const a2 = gh('gh -R o/x api repos/o/r/pulls')
    expect([a2.named, a2.api?.endpoint]).toEqual(['o/x', 'repos/o/r/pulls'])
  })
  test('the repository flag between the subcommand and the action is read with its value, which is never taken for the action (#4788)', () => {
    for (const line of ['gh pr --repo other/x merge 34', 'gh pr -R other/x merge 34', 'gh pr --repo=other/x merge 34', 'gh pr -Rother/x merge 34']) {
      const a = gh(line)
      expect([line, a.sub, a.act, a.positionals, a.named, a.unreadable]).toEqual([line, 'pr', 'merge', ['34'], 'other/x', false])
    }
    const filled = gh('gh pr -R other/x $ACT 34')
    expect([filled.act, filled.named, filled.unreadable]).toEqual(['$ACT', 'other/x', false])
    // Any other flag there could pass its own value off as the action, so the call still cannot be read.
    expect(gh('gh pr --body view close').unreadable).toBe(true)
    expect(gh('gh pr -R other/x --body view close').unreadable).toBe(true)
  })
  test('an unknown flag before the subcommand makes the repository unresolvable', () => {
    const a = gh('gh --frob x pr close 5')
    expect(a.named).toBeNull()
    expect(a.unreadable).toBe(true)
  })
  test('then a github.com link among the positionals', () => {
    expect(gh('gh pr ready https://github.com/other/x/pull/5').named).toBe('other/x')
    expect(gh('gh issue comment https://github.com/my.org/x/issues/9 -b hi').named).toBe('my.org/x')
    // A link that names no repository gh could have is one that cannot be read, never none.
    expect(gh('gh pr ready https://github.com/o/.git/pull/5').named).toBeNull()
  })
  // A link standing where gh takes the pull request or issue names the repository gh acts on, so
  // it wins over -R wherever the flag stands (measured on gh 2.88.1: `gh pr view <link> -R <other>`
  // and `gh issue view <link> -R <other>` ask about the link's repository).
  test('a link to a pull request or an issue wins over the repository flag, wherever the flag stands', () => {
    expect(gh('gh pr merge https://github.com/acme/other/pull/4 -R acme/widget').named).toBe('acme/other')
    expect(gh('gh pr -R acme/widget merge https://github.com/acme/other/pull/4').named).toBe('acme/other')
    expect(gh('gh --repo acme/widget pr merge https://github.com/acme/other/pull/4 --squash').named).toBe('acme/other')
    expect(gh('gh issue comment https://github.com/acme/other/issues/9 -R acme/widget -b hi').named).toBe('acme/other')
    // A link that names no repository gh could have is one that cannot be read, never the flag's.
    expect(gh('gh pr merge https://github.com/o/.git/pull/5 -R acme/widget').named).toBeNull()
    // Still possible: a number is the flag's repository's, and only the word gh takes for the
    // pull request or issue counts, on the two subcommands this was measured for.
    expect(gh('gh pr merge 4 -R acme/widget').named).toBe('acme/widget')
    expect(gh('gh pr comment 4 https://github.com/acme/other/pull/4 -R acme/widget').named).toBe('acme/widget')
    expect(gh('gh release view https://github.com/acme/other/releases/tag/v1 -R acme/widget').named).toBe('acme/widget')
  })
  test('then, for gh repo, an owner/name positional', () => {
    expect(gh('gh repo delete other/x --yes').named).toBe('other/x')
    // A path to a file is not a repository for any other subcommand.
    expect(gh('gh release upload v1 dist/app.zip').named).toBeUndefined()
  })
  test('none named is undefined, so the checkout decides; one that cannot be read is null', () => {
    expect(gh('gh pr comment 5 -b hi').named).toBeUndefined()
    expect(gh('gh pr comment 5 -R nonsense -b hi').named).toBeNull()
    expect(gh('gh pr comment 5 -R https://gitlab.com/o/r -b hi').named).toBeNull()
  })
})

// The repository a `gh api` endpoint names, as gh reaches it: gh takes an endpoint starting
// https:// as an address as it stands, and otherwise trims one leading slash and puts it after
// https://api.github.com/. One read here for the overnight rules and the merge judge, which each
// matched endpoints their own way (#961).
describe('the repository a gh api endpoint names', () => {
  const repo = (endpoint: string) => api(`gh api -X POST ${endpoint}`).repo
  test('repos/<owner>/<name>, in each spelling gh reaches', () => {
    expect(repo('repos/O/R/pulls/1/merge')).toBe('o/r')
    expect(repo('/repos/o/r/pulls/1/merge')).toBe('o/r')
    expect(repo('https://api.github.com/repos/o/r/pulls/1/merge')).toBe('o/r')
    expect(repo('repos/o/r?per_page=5')).toBe('o/r')
    expect(repo('repos/my.org/x/dispatches')).toBe('my.org/x')
  })
  test("gh's placeholders for the current repository name none, so the checkout decides", () => {
    expect(repo('repos/{owner}/{repo}/pulls/1/merge')).toBeUndefined()
    expect(repo('repos/:owner/:repo/issues/1/comments')).toBeUndefined()
  })
  test('one placeholder beside a real name cannot be read: gh fills it from the checkout', () => {
    expect(repo('repos/{owner}/x/pulls/1/merge')).toBeNull()
    expect(repo('repos/o/{repo}/pulls/1/merge')).toBeNull()
  })
  test('a spelling gh does not send to repos/ is one that cannot be read, never none', () => {
    expect(repo('//repos/o/r/pulls/1/merge')).toBeNull()
    expect(repo('///repos/o/r/pulls/1/merge')).toBeNull()
    expect(repo('https://api.github.com//repos/o/r/pulls/1/merge')).toBeNull()
    expect(repo('/https://api.github.com/repos/o/r/pulls/1/merge')).toBeNull()
    expect(repo('repos/o')).toBeNull()
    expect(repo('repos/o r/x/merges')).toBeNull()
  })
  test('an endpoint outside repos/ names none', () => {
    expect(repo('graphql')).toBeUndefined()
    expect(repo('user/repos')).toBeUndefined()
    expect(repo('orgs/o/repos')).toBeUndefined()
    expect(gh('gh api').api?.repo).toBeUndefined()
  })
})

describe('the GraphQL document a gh api call sends', () => {
  const query = (words: string[]) => (ghArgs(['gh', 'api', 'graphql', ...words]) as GhArgs).api?.query
  test('from its query field, in every spelling gh reads', () => {
    expect(query(['-f', 'query={ viewer { login } }'])).toBe('{ viewer { login } }')
    expect(query(['-fquery={ viewer { login } }'])).toBe('{ viewer { login } }')
    expect(query(['--field=query={ viewer { login } }'])).toBe('{ viewer { login } }')
    expect(query(['-F', 'query=@x', '-f', 'query={ a }'])).toBe('{ a }')
  })
  test('none when it cannot be read: none given, a file gh reads, or a body from --input', () => {
    expect(query([])).toBeNull()
    expect(query(['-F', 'query=@q.graphql'])).toBeNull()
    expect(query(['-f', 'query={ a }', '--input', 'body.json'])).toBeNull()
    // -f takes an @ as written.
    expect(query(['-f', 'query=@literal'])).toBe('@literal')
  })
})
