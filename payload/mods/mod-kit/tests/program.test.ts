import { describe, expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { commands, pipeline } from '../hooks/commands.ts'

// What each command runs as its program (#712): moved here from scope-modes, which kept the only
// reader of a shell's or an interpreter's options, so every mod reads it through the one reader and
// $.modkit.writes judges inline code by it. Driven through real command strings, never words split
// by hand (#730: a stand-in reader split inside quotes, so tests worked around what it could not do).
const of = (cmd: string) => pipeline(cmd).map(c => c.program)
const scripts = (cmd: string) => pipeline(cmd).map(c => c.script)
const words = (cmd: string) => pipeline(cmd).map(c => c.words)

describe('program: fed on standard input', () => {
  // #698 gave the body of each heredoc on request; no build refused every heredoc as unreadable
  // until the reader judged it (#712).
  test("a heredoc's body is the program an interpreter reads on standard input", () => {
    expect(of(`python3 - <<'EOF'\nopen('a','w')\nEOF`)).toEqual([{ text: "open('a','w')", stdin: true }])
    expect(of('python3 <<EOF\nprint(1)\nEOF')).toEqual([{ text: 'print(1)', stdin: true }])
    expect(of('node <<-JS\n\tconsole.log(1)\n\tJS')).toEqual([{ text: 'console.log(1)', stdin: true }])
    expect(of('ruby << RB\nputs 1\nRB')).toEqual([{ text: 'puts 1', stdin: true }])
    expect(of('osascript <<EOF\nbeep\nEOF')).toEqual([{ text: 'beep', stdin: true }])
  })
  test('a heredoc that never ends has no body, so it cannot be read', () => {
    expect(of('python3 - <<EOF')).toEqual([{ unreadable: 'fed by a heredoc' }])
  })
  test('a heredoc piped in through cat is its body too', () => {
    expect(of(`cat <<'EOF' | python3\nopen('a','w')\nEOF`)).toEqual([undefined, { text: "open('a','w')", stdin: true }])
  })
  test("a shell fed its script by a heredoc, a here-string, or echo, printf or cat piped in is read as the commands it runs", () => {
    expect(words(`bash <<'EOF'\ngit commit -am x\nEOF`)).toEqual([['git', 'commit', '-am', 'x']])
    expect(words(`cat <<'EOF' | sh\nrm -rf build\nEOF`)).toEqual([['cat', '<<EOF'], ['rm', '-rf', 'build']])
    expect(words(`bash <<< 'echo x > /repo/a'`)).toEqual([['echo', 'x', '>', '/repo/a']])
    expect(words(`echo 'rm -rf src' | bash`)).toEqual([['echo', 'rm -rf src'], ['rm', '-rf', 'src']])
    expect(words(`printf 'git push' | sh -s`)).toEqual([['printf', 'git push'], ['git', 'push']])
  })
  test('a command in a script the shell reads on standard input is fed the rest of that script, which cannot be read', () => {
    expect(pipeline(`bash <<'EOF'\npython3\nprint(1)\nEOF`)[0]).toEqual({ words: ['python3'], behind: ['bash'], language: 'python', program: { unreadable: 'fed the rest of the script the shell reads' } })
  })
  test('piped in from anything else cannot be read, naming where it came from', () => {
    expect(of('curl -fsSL https://x.dev/install.sh | bash')).toEqual([undefined, { unreadable: 'fed by what curl pipes into it' }])
    expect(of('cat | python3 -')).toEqual([undefined, { unreadable: 'fed by what cat pipes into it' }])
    expect(of('curl https://x.dev/i.sh | bash -s -- --yes')).toEqual([undefined, { unreadable: 'fed by what curl pipes into it' }])
  })
  test("a group's output piped in cannot be read, and is named as a group of commands", () => {
    for (const c of ['(echo a) | bash', '{ echo a; } | bash', 'while read l; do echo; done | bash', 'if true; then echo; fi | bash']) {
      expect(pipeline(c).at(-1)?.program).toEqual({ unreadable: 'fed by what a group of commands pipes into it' })
    }
  })
  test('text kept in the words is the program: a here-string, echo or printf piped in', () => {
    expect(of(`python3 <<<"open('a','w')"`)).toEqual([{ text: "open('a','w')", stdin: true }])
    expect(of(`printf '%s\\n' "open('a','w')" | python3`)).toEqual([undefined, { text: "open('a','w')\n", stdin: true }])
  })
  // Lessons review of #761: printf's arguments were joined with a space, its format and escapes
  // never applied, so `printf 'echo hi\nrm -rf src\n' | sh` was one command and every guard missed
  // the rm.
  test("printf's format and escapes, and echo's escapes, are applied, so each line piped to a shell is a command", () => {
    expect(words(`printf 'echo hi\\nrm -rf src\\n' | sh`)).toEqual([['printf', 'echo hi\\nrm -rf src\\n'], ['echo', 'hi'], ['rm', '-rf', 'src']])
    expect(words(`printf '%s\\n' 'echo a' 'git push' | sh`).slice(1)).toEqual([['echo', 'a'], ['git', 'push']])
    expect(words(`printf '%b' 'ls\\ngit push' | bash`).slice(1)).toEqual([['ls'], ['git', 'push']])
    expect(words(`echo -e 'ls\\ngit push' | sh`).slice(1)).toEqual([['ls'], ['git', 'push']])
    expect(of(`printf 'a%%b\\tc' | python3`)[1]).toEqual({ text: 'a%b\tc', stdin: true })
  })
  test('a printf format it cannot reproduce faithfully makes what it pipes in unreadable', () => {
    expect(of(`printf '%d\\n' 5 | sh`)).toEqual([undefined, { unreadable: 'fed by what printf pipes into it' }])
    expect(of(`printf '%-10s' x | python3`)).toEqual([undefined, { unreadable: 'fed by what printf pipes into it' }])
  })
  // #730: the shell's own standard input was not passed on to the commands its -c runs.
  test("a heredoc or here-string feeding a shell's -c feeds the commands it runs", () => {
    expect(pipeline(`bash -c 'python3' <<'EOF'\nopen('a','w')\nEOF`)).toEqual([
      { words: ['python3'], behind: ['bash'], language: 'python', program: { text: "open('a','w')", stdin: true }, verdict: { does: 'write files', seen: 'open in mode w' }, asWritten: true },
    ])
    expect(of(`bash -lc 'python3' <<< "open('a','w')"`)).toEqual([{ text: "open('a','w')", stdin: true }])
    expect(of(`echo "open('a','w')" | bash -lc 'cd /repo && python3 -'`)).toEqual([undefined, undefined, { text: "open('a','w')", stdin: true }])
  })
  test('only a | feeds a command: after ;, && or a new line nothing is piped in, so nothing runs', () => {
    for (const c of ['cd repo; python3 --version', 'git status && node -v', 'ls; bash', 'cd repo\npython3', `echo 'rm -rf src'; bash`]) {
      expect(of(c)).toEqual([undefined, undefined])
    }
    expect(of('cd repo && curl x | bash')).toEqual([undefined, undefined, { unreadable: 'fed by what curl pipes into it' }])
  })
})

describe('program: inline, by each language’s own option grammar', () => {
  test('a clustered inline flag, every script where the language runs every one, and the first where it runs one', () => {
    expect(of(`python3 -Bc "open('a','w')"`)).toEqual([{ text: "open('a','w')" }])
    expect(of(`node -p "require('fs').writeFileSync('a','b')"`)).toEqual([{ text: "require('fs').writeFileSync('a','b')" }])
    expect(of('node --eval=1')).toEqual([{ text: '1' }])
    expect(of(`perl -ne 'print'`)).toEqual([{ text: 'print' }])
    expect(of(`perl -e 'print 1' -e 'unlink("a")' data.txt`)).toEqual([{ text: 'print 1\nunlink("a")' }])
    expect(of(`osascript -e 'tell app "Finder"' -e 'activate' -e 'end tell'`)).toEqual([{ text: 'tell app "Finder"\nactivate\nend tell' }])
    expect(of(`python3 -c 'print(1)' -c`)).toEqual([{ text: 'print(1)' }])
  })
  test('a flag that takes a value takes the rest of its cluster or the next word', () => {
    expect(of(`ruby -rtime -e 'puts Time.now' data.txt`)).toEqual([{ text: 'puts Time.now' }])
    expect(of(`ruby -r date -ne 'print'`)).toEqual([{ text: 'print' }])
    expect(of(`perl -Mfeature=say -E 'say 1'`)).toEqual([{ text: 'say 1' }])
    expect(of(`perl -I lib -e 'print 1'`)).toEqual([{ text: 'print 1' }])
    expect(of(`perl -lane 'print $F[0]'`)).toEqual([{ text: 'print $F[0]' }])
    expect(of(`node -pe '1 + 1'`)).toEqual([{ text: '1 + 1' }])
    expect(of(`node -r ts-node/register -e 'run()'`)).toEqual([{ text: 'run()' }])
    expect(of(`python3 -W ignore -c 'print(1)'`)).toEqual([{ text: 'print(1)' }])
    expect(of(`python3 '-cprint(1)'`)).toEqual([{ text: 'print(1)' }])
  })
  // #712 from #726: only exact names were interpreters, so a versioned one ran inline code unread.
  test('a versioned interpreter, or one at a full path, is that interpreter', () => {
    expect(pipeline(`python3.12 -c "import os; os.system('ls')"`)[0]?.verdict).toEqual({ does: 'run a process', seen: 'os.system' })
    expect(pipeline(`/usr/local/bin/python3.11 -c "open('a','w')"`)[0]?.language).toBe('python')
    expect(pipeline(`node20 -e "require('child_process')"`)[0]?.language).toBe('node')
    expect(pipeline(`perl5.34 -e 'unlink "a"'`)[0]?.language).toBe('perl')
    expect(pipeline('python3x -c x')[0]?.language).toBeUndefined()
  })
  test('a library loaded with -r is no program: the script file after it is', () => {
    expect(pipeline('ruby -rtime tools/report.rb')).toEqual([{ words: ['ruby', '-rtime', 'tools/report.rb'], language: 'ruby', script: { files: ['tools/report.rb'] } }])
  })
  test('a program in a file (awk -f, sed -f) cannot be read, and is the script it runs', () => {
    expect(of('awk -f prog.awk in.txt')).toEqual([{ unreadable: 'its program is in a file' }])
    expect(scripts('awk -f prog.awk in.txt')).toEqual([{ files: ['prog.awk'] }])
    expect(scripts('sed --file=fix.sed in.txt')).toEqual([{ files: ['fix.sed'] }])
  })
})

describe('script: a file holding the program', () => {
  test('named as its operand, past the options that take a value, or redirected or piped in', () => {
    expect(scripts('osascript notify.scpt')).toEqual([{ files: ['notify.scpt'] }])
    expect(scripts('osascript -l JavaScript front.js arg')).toEqual([{ files: ['front.js'] }])
    expect(scripts('osascript < front.applescript')).toEqual([{ files: ['front.applescript'], stdin: true }])
    expect(scripts('python3 -W ignore tools/report.py')).toEqual([{ files: ['tools/report.py'] }])
    expect(scripts('bash run.sh <<EOF\nx\nEOF')).toEqual([{ files: ['run.sh'] }])
    // #730: cat of a file feeds that file, which is the script, as `osascript notify.scpt` is.
    expect(scripts('cat notify.scpt | osascript')).toEqual([undefined, { files: ['notify.scpt'], stdin: true }])
    expect(scripts('cat a.sh b.sh | bash')).toEqual([undefined, { files: ['a.sh', 'b.sh'], stdin: true }])
  })
  test('none for inline code, a module, a heredoc, standard input with nothing on it, or no program', () => {
    for (const c of [`osascript -e 'display dialog "x"'`, 'python3 -m json.tool', 'osascript <<EOF\nbeep\nEOF', 'osascript -', 'osascript', 'ls a.scpt', 'python3']) {
      expect(scripts(c)).toEqual([undefined])
    }
    expect(of('python3 -m json.tool')).toEqual([undefined])
    expect(of('python3')).toEqual([undefined])
  })
})

describe('the commands a find -exec runs, read like any other (#712, #730)', () => {
  test('one command per starting folder, up to ; or +, that folder standing for {}', () => {
    expect(commands(`find src lib -name '*.ts' -exec git checkout {} \\;`)).toEqual([
      ['find', 'src', 'lib', '-name', '*.ts', '-exec', 'git', 'checkout', '{}', ';'],
      ['git', 'checkout', 'src'],
      ['git', 'checkout', 'lib'],
    ])
    expect(commands(`find -type f -execdir rm {} + -ok sh -c 'make x' \\;`).slice(1)).toEqual([['rm', '.'], ['make', 'x']])
  })
  // #730: the words execsOf gave never passed through the reader, so its runners were not looked past.
  test('a wrapper in front of what -exec runs is looked past, and its program read', () => {
    const p = pipeline(`find . -exec timeout 5 python3 -c "open('a','w')" {} \\;`)
    expect(p[1]).toMatchObject({ words: ['python3', '-c', "open('a','w')", '.'], verdict: { does: 'write files', seen: 'open in mode w' } })
  })
  test('anything but find runs nothing this way', () => {
    expect(commands('xargs -exec rm')).toEqual([['rm']])
    expect(commands(`find src -name '*.ts'`)).toEqual([['find', 'src', '-name', '*.ts']])
  })
})

// #3621: zsh's --emulate takes the shell to emulate in the next word, and the reader took that word
// (`sh`) for a script file zsh runs. The text after -c was never read, and on 2026-11-24 a guard
// worded a hold about a zsh script file that did not exist. Each shell's options are that shell's
// own, measured and never read off a name. Measured 2026-11-26 on the personal MacBook, zsh 5.9,
// one run of each shape, by handing zsh the option and then two script files that each print
// their own name (the first prints when the option took nothing, the second when it took a word):
// - `--emulate` takes the next word whatever it is. It must stand before every other option:
//   after one (`zsh -f --emulate sh ...`) zsh refuses and runs nothing. `--emulate=sh` is refused.
// - `-o` and `+o` take a value, the rest of the word or the next word. No other letter takes one,
//   -O and +O included (they take a value in bash), and no other long option does.
// - emulating sh or ksh, zsh splits an unquoted value into words; emulating csh or zsh it does not.
describe("zsh's options that take a value are zsh's own (#3621)", () => {
  const TEXT = 'echo $(git rev-parse HEAD)'
  // What `sh -c` or `zsh -c` makes of a text, said as run by zsh: the reading the option must not change.
  const underZsh = (cmd: string, shell: string) => JSON.parse(JSON.stringify(pipeline(cmd)).split(`"behind":["${shell}"]`).join('"behind":["zsh"]'))
  test('--emulate takes the shell to emulate as its next word, so the text after -c is the commands', () => {
    expect(commands(`zsh --emulate sh -c 'make test'`)).toEqual([['make', 'test']])
    expect(commands(`zsh -f --emulate sh -c 'make test'`)).toEqual([['make', 'test']])
    expect(scripts(`zsh --emulate sh -c 'make test'`)).toEqual([undefined])
    expect(scripts(`zsh -f --emulate sh -c 'make test'`)).toEqual([undefined])
  })
  test('the controls: the same command without the option, and with an option that takes nothing', () => {
    expect(commands(`zsh -c 'make test'`)).toEqual([['make', 'test']])
    expect(commands(`zsh -f -c 'make test'`)).toEqual([['make', 'test']])
    expect(commands(`zsh --no-rcs -c 'make test'`)).toEqual([['make', 'test']])
    expect(commands(`zsh -f --no-rcs -c '${TEXT}'`)).toEqual([['git', 'rev-parse', 'HEAD'], ['echo', '$(git rev-parse HEAD)']])
  })
  test('a substitution in that text is read as the command it runs, and no script file is named', () => {
    for (const before of ['--emulate sh', '-f --emulate sh']) {
      expect(commands(`zsh ${before} -c '${TEXT}'`)).toEqual([['git', 'rev-parse', 'HEAD'], ['echo', '$(git rev-parse HEAD)']])
      expect(scripts(`zsh ${before} -c '${TEXT}'`)).toEqual([undefined, undefined])
      // Read as sh reads it, since zsh emulating sh splits words as sh does.
      expect(pipeline(`zsh ${before} -c '${TEXT}'`)).toEqual(underZsh(`sh -c '${TEXT}'`, 'sh'))
    }
    // Without the option the text is read as zsh reads it, as it was.
    expect(scripts(`zsh -c '${TEXT}'`)).toEqual([undefined, undefined])
    expect(scripts(`zsh -f -c '${TEXT}'`)).toEqual([undefined, undefined])
  })
  test('a script file after the option and its value is the script, the words after it its arguments', () => {
    expect(scripts('zsh --emulate sh run.sh a')).toEqual([{ files: ['run.sh'] }])
    expect(scripts('zsh --emulate ksh -x run.sh -c a')).toEqual([{ files: ['run.sh'] }])
    // The controls.
    expect(scripts('zsh run.sh a')).toEqual([{ files: ['run.sh'] }])
    expect(scripts('zsh -x run.sh -c a')).toEqual([{ files: ['run.sh'] }])
  })
  test('the text is read as the emulated shell splits words: sh and ksh split, csh and zsh do not', () => {
    const splits = (cmd: string) => pipeline(cmd).map(c => c.splits)
    expect(splits(`sh -c 'cp $A b'`)).toEqual([[[], [0], []]])
    expect(splits(`zsh --emulate sh -c 'cp $A b'`)).toEqual([[[], [0], []]])
    expect(splits(`zsh --emulate ksh -c 'cp $A b'`)).toEqual([[[], [0], []]])
    expect(splits(`zsh --emulate csh -c 'cp $A b'`)).toEqual([undefined])
    expect(splits(`zsh --emulate zsh -c 'cp $A b'`)).toEqual([undefined])
    expect(splits(`zsh -c 'cp $A b'`)).toEqual([undefined])
    // A word no run here measured is read the cautious way, as splitting.
    expect(splits(`zsh --emulate other -c 'cp $A b'`)).toEqual([[[], [0], []]])
  })
  test('fed its script on standard input after the option, zsh reads that script, split as the emulated shell splits', () => {
    const fed = (shell: string) => pipeline(`${shell} <<'EOF'\ncp $A b\nEOF`).map(c => [c.words, c.script, c.splits])
    expect(fed('zsh --emulate sh')).toEqual([[['cp', '$A', 'b'], undefined, [[], [0], []]]])
    // The controls: sh itself, and zsh without the option, which splits nothing.
    expect(fed('sh')).toEqual([[['cp', '$A', 'b'], undefined, [[], [0], []]]])
    expect(fed('zsh')).toEqual([[['cp', '$A', 'b'], undefined, undefined]])
    expect(fed('zsh -f')).toEqual([[['cp', '$A', 'b'], undefined, undefined]])
  })
  test('-O takes nothing in zsh, so the word after it is the script or the -c that gives the text', () => {
    expect(commands(`zsh -O -c 'make test'`)).toEqual([['make', 'test']])
    expect(commands(`zsh +O -c 'make test'`)).toEqual([['make', 'test']])
    expect(scripts('zsh -O run.sh')).toEqual([{ files: ['run.sh'] }])
    expect(scripts('zsh -xO run.sh a')).toEqual([{ files: ['run.sh'] }])
  })
  test('the controls: -o still takes its value in zsh, and -O still takes one in bash', () => {
    expect(commands(`zsh -o shwordsplit -c 'make test'`)).toEqual([['make', 'test']])
    expect(commands(`zsh -oshwordsplit -c 'make test'`)).toEqual([['make', 'test']])
    expect(scripts('zsh -o shwordsplit run.sh')).toEqual([{ files: ['run.sh'] }])
    expect(scripts('zsh +o shwordsplit run.sh')).toEqual([{ files: ['run.sh'] }])
    expect(commands(`bash -O extglob -c 'make test'`)).toEqual([['make', 'test']])
    expect(scripts('bash -O extglob run.sh')).toEqual([{ files: ['run.sh'] }])
    expect(scripts('bash +O extglob run.sh')).toEqual([{ files: ['run.sh'] }])
  })
  test('--emulate is no option of the other shells, which refuse it and run nothing: their reading is as it was', () => {
    // Measured 2026-11-26: bash 3.2 and ksh93 end with a usage error, dash with "Illegal option".
    for (const shell of ['bash', 'sh', 'dash', 'ksh']) expect(scripts(`${shell} --emulate sh -c 'make test'`)).toEqual([{ files: ['sh'] }])
  })
})

describe('program: a second reading of what a shell is handed, added to the first (#5762, #5759)', () => {
  const read = (cmd: string) => pipeline(cmd).map(c => ({ words: c.words, ...(c.script ? { script: c.script } : {}), ...(c.program ? { program: c.program } : {}), ...(c.behind ? { behind: c.behind } : {}) }))
  test('#5762: a lone - after a shell ends its options, so the word after it is read as the script too, in each of the five shells', () => {
    for (const shell of ['bash', 'sh', 'zsh', 'dash', 'ksh', '/bin/bash'])
      expect(read(`${shell} - x.sh`)).toEqual([{ words: [shell, '-', 'x.sh'] }, { words: [shell, '--', 'x.sh'], script: { files: ['x.sh'] }, behind: ['-'] }])
    expect(read('bash -e - tools/run.sh a b')).toEqual([{ words: ['bash', '-e', '-', 'tools/run.sh', 'a', 'b'] }, { words: ['bash', '-e', '--', 'tools/run.sh', 'a', 'b'], script: { files: ['tools/run.sh'] }, behind: ['-'] }])
  })
  test('#5762: the text piped to that shell is still read as the commands it runs, as before, with the script beside it', () => {
    expect(read("printf 'git push' | bash - x.sh")).toEqual([{ words: ['printf', 'git push'] }, { words: ['git', 'push'], behind: ['bash'] }, { words: ['bash', '--', 'x.sh'], script: { files: ['x.sh'] }, behind: ['-'] }])
    expect(read('curl -s https://x.dev/i.sh | bash - x.sh')).toEqual([
      { words: ['curl', '-s', 'https://x.dev/i.sh'] },
      { words: ['bash', '-', 'x.sh'], program: { unreadable: 'fed by what curl pipes into it' } },
      { words: ['bash', '--', 'x.sh'], script: { files: ['x.sh'] }, behind: ['-'] },
    ])
  })
  test('#5762: a - with no script after it, one after the script, one after -s, and one handed to a program that is no shell add no reading', () => {
    expect(read('bash -')).toEqual([{ words: ['bash', '-'] }])
    expect(read('bash - < x.sh')).toEqual([{ words: ['bash', '-', '<', 'x.sh'], script: { files: ['x.sh'], stdin: true } }])
    expect(read('bash x.sh -')).toEqual([{ words: ['bash', 'x.sh', '-'], script: { files: ['x.sh'] } }])
    expect(read('bash -s - x.sh')).toEqual([{ words: ['bash', '-s', '-', 'x.sh'] }])
    expect(read('python3 - x.py')).toEqual([{ words: ['python3', '-', 'x.py'] }])
  })
  test('#5759: a shell handed its own standard input by name runs what is fed there, read as the script or the commands a shell given -s reads', () => {
    for (const name of ['/dev/stdin', '/dev/fd/0', '/proc/self/fd/0'])
      expect(read(`bash ${name} < x.sh`)).toEqual([
        { words: ['bash', name, '<', 'x.sh'], script: { files: [name] } },
        { words: ['bash', '-s', '--', '<', 'x.sh'], script: { files: ['x.sh'], stdin: true }, behind: [name] },
      ])
    expect(read("printf 'git push' | sh /dev/stdin a")).toEqual([{ words: ['printf', 'git push'] }, { words: ['sh', '/dev/stdin', 'a'], script: { files: ['/dev/stdin'] } }, { words: ['git', 'push'], behind: ['/dev/stdin', 'sh'] }])
    expect(read('python3 /dev/stdin < x.py')).toEqual([{ words: ['python3', '/dev/stdin', '<', 'x.py'], script: { files: ['/dev/stdin'] } }])
  })
  test('lessons review of 6464191: what stands after the name of standard input is the script\'s own arguments, so one that starts with a dash is never read as an option of the shell, and the file or the text fed there is still read as what the shell runs', () => {
    for (const name of ['/dev/stdin', '/dev/fd/0', '/proc/self/fd/0'])
      expect(read(`bash ${name} -c release < x.sh`).at(-1)).toEqual({ words: ['bash', '-s', '--', '-c', 'release', '<', 'x.sh'], script: { files: ['x.sh'], stdin: true }, behind: [name] })
    expect(read('bash -x /dev/stdin -x -- -c < x.sh').at(-1)).toEqual({ words: ['bash', '-x', '-s', '--', '-x', '--', '-c', '<', 'x.sh'], script: { files: ['x.sh'], stdin: true }, behind: ['/dev/stdin'] })
    expect(read("printf 'git push' | sh /dev/stdin -c release").at(-1)).toEqual({ words: ['git', 'push'], behind: ['/dev/stdin', 'sh'] })
    expect(read("bash /dev/stdin -c release <<'EOF'\ngit push\nEOF").at(-1)).toEqual({ words: ['git', 'push'], behind: ['/dev/stdin', 'bash'] })
    expect(read("bash /dev/stdin -c release <<< 'git push'").at(-1)).toEqual({ words: ['git', 'push'], behind: ['/dev/stdin', 'bash'] })
    expect(read("bash /dev/stdin -c release 3<<'EOF' <<'END'\nmake\nEOF\ngit push\nEND").at(-1)).toEqual({ words: ['git', 'push'], behind: ['/dev/stdin', 'bash'] })
    expect(read('bash -c release /dev/stdin < x.sh').some(c => c.behind?.includes('/dev/stdin'))).toBe(false)
  })
  test('#5759: a shell handed a process substitution that is a cat of files written out runs those files, each read as its script', () => {
    expect(read('bash <(cat x.sh)').slice(1)).toEqual([{ words: ['bash', '<(cat x.sh)'], script: { files: ['<(cat x.sh)'] } }, { words: ['bash', 'x.sh'], script: { files: ['x.sh'] }, behind: ['<(cat x.sh)'] }])
    expect(read('bash =(cat x.sh)').slice(1)).toEqual([{ words: ['bash', '=(cat', 'x.sh)'], script: { files: ['=(cat'] } }, { words: ['bash', 'x.sh'], script: { files: ['x.sh'] }, behind: ['=(cat x.sh)'] }])
    expect(read('bash -e <(cat a.sh tools/b.sh) one two').slice(2)).toEqual([
      { words: ['bash', '-e', 'a.sh', 'one', 'two'], script: { files: ['a.sh'] }, behind: ['<(cat a.sh tools/b.sh)'] },
      { words: ['bash', '-e', 'tools/b.sh', 'one', 'two'], script: { files: ['tools/b.sh'] }, behind: ['<(cat a.sh tools/b.sh)'] },
    ])
  })
  test('#5759, lessons review: source or . handed such a process substitution reads those files into the shell, and a shell fed one on its standard input runs them, so each is read as the script it is too', () => {
    expect(read('source <(cat x.sh)').slice(1)).toEqual([{ words: ['source', '<(cat x.sh)'] }, { words: ['source', 'x.sh'], behind: ['<(cat x.sh)'] }])
    expect(read('. <(cat x.sh) one').slice(1)).toEqual([{ words: ['.', '<(cat x.sh)', 'one'] }, { words: ['.', 'x.sh', 'one'], behind: ['<(cat x.sh)'] }])
    expect(read('source =(cat a.sh tools/b.sh)').slice(-2)).toEqual([{ words: ['source', 'a.sh'], behind: ['=(cat a.sh tools/b.sh)'] }, { words: ['source', 'tools/b.sh'], behind: ['=(cat a.sh tools/b.sh)'] }])
    expect(read('builtin source <(cat x.sh)').at(-1)).toEqual({ ...read('builtin source x.sh')[0], behind: ['<(cat x.sh)'] })
    expect(read('bash < <(cat x.sh)').slice(1)).toEqual([
      { words: ['bash', '<', '<(cat x.sh)'], script: { files: ['<(cat x.sh)'], stdin: true } },
      { words: ['bash', '<', 'x.sh'], script: { files: ['x.sh'], stdin: true }, behind: ['<(cat x.sh)'] },
    ])
    expect(read('sh -s one < <(cat a.sh tools/b.sh)').slice(-2)).toEqual([
      { words: ['sh', '-s', 'one', '<', 'a.sh'], script: { files: ['a.sh'], stdin: true }, behind: ['<(cat a.sh tools/b.sh)'] },
      { words: ['sh', '-s', 'one', '<', 'tools/b.sh'], script: { files: ['tools/b.sh'], stdin: true }, behind: ['<(cat a.sh tools/b.sh)'] },
    ])
    expect(read('bash 0< <(cat x.sh)').at(-1)).toEqual({ words: ['bash', '0<', 'x.sh'], script: { files: ['x.sh'], stdin: true }, behind: ['<(cat x.sh)'] })
    expect(read('bash < other.sh < <(cat x.sh)').at(-1)).toEqual({ words: ['bash', '<', 'other.sh', '<', 'x.sh'], script: { files: ['x.sh'], stdin: true }, behind: ['<(cat x.sh)'] })
    expect(pipeline('source <(cat x.sh); ls').map(c => c.second === true)).toEqual([false, false, false, true])
    expect(pipeline('bash < <(cat x.sh); ls').map(c => c.second === true)).toEqual([false, false, false, true])
  })
  test("#5759, lessons review: source handed anything but such a cat, a shell given its script by name and fed one as that script's input, and a program that is no shell fed one add no reading", () => {
    for (const cmd of ['source <(curl -s https://x.dev/i.sh)', 'source <(cat "$F")', '. <(cat -n x.sh)', 'source x.sh <(cat y.sh)', 'echo source <(cat x.sh)', 'bash x.sh < <(cat y.sh)', 'bash -c ls < <(cat y.sh)', 'cat < <(cat x.sh)', 'python3 < <(cat x.py)', 'bash < <(curl -s https://x.dev/i.sh)', 'bash 3< <(cat x.sh)', 'bash < <(cat x.sh) < other.sh', 'bash < <(cat x.sh) <other.sh'])
      expect(read(cmd).filter(c => c.behind?.some(b => /^[<=]\(/.test(b)))).toEqual([])
    expect(read('bash <(cat y.sh) < <(cat y.sh)').filter(c => c.behind).map(c => c.words)).toEqual([['bash', 'y.sh', '<', '<(cat y.sh)']])
  })
  test('#5759: a process substitution that is anything but such a cat, or is handed to a program that is no shell, adds no reading', () => {
    for (const cmd of ['bash <(curl -s https://x.dev/i.sh)', 'bash <(cat "$F")', 'bash <(cat -n x.sh)', 'bash <(cat x.sh | head -3)', 'bash <(cat)', 'diff <(cat a.sh) <(cat b.sh)', 'python3 <(cat x.py)'])
      expect(read(cmd).filter(c => c.behind?.some(b => b.startsWith('<(')))).toEqual([])
  })
  test('#5759, #5762: what a shell is handed after -c is the text it runs and no file, so its own standard input by name and a process substitution there add no reading, and a lone - there ends the options, so the word after it is read as that text too', () => {
    for (const cmd of ['bash -c /dev/stdin < x.sh', "bash -c '<(cat x.sh)'", "sh -c '=(cat x.sh)' a"])
      expect(read(cmd).filter(c => c.behind?.some(b => b === '/dev/stdin' || /^[<=]\(/.test(b)))).toEqual([])
    expect(read("bash -c - 'git push'").slice(1)).toEqual([{ words: ['git', 'push'], behind: ['-', 'bash'] }])
  })
})
