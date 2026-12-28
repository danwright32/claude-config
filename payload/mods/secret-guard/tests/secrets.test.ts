import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  type Read,
  blockedCommand,
  commandRefusal,
  findKnownSecret,
  isEnvFile,
  safeWayFor,
  scrub,
  secretsFromEnvText,
  secretsFromEnvList,
  textsRun,
  valuesSetBy,
} from '../hooks/secrets.ts'

// Fixture values built at run time so this file holds no literal token shape of its own.
const GH = 'ghp_' + 'A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8'
const KNOWN = 'kN0wn-S3cr3t-v4lue-zz'

// blockedCommand judges what mod-kit's shared reader made of a command: each simple command as its
// words, quotes removed, sudo and env looked past, bash -c read as what it runs. How a command is
// READ is tested once, in mod-kit (L613); these are the guard's own decisions on what it reads.
const words = (s: string) => [s.split(' ')]

describe('blocked commands', () => {
  const blocked: [string, string[][], string][] = [
    ['cat .env', words('cat .env'), 'cat .env'],
    ['cat a project .env.local by path', words('cat apps/web/.env.local'), ''],
    ['head of .env', words('head -5 .env'), ''],
    ['cat of .env at a full path', words('/bin/cat .env'), ''],
    ['echo a token variable', words('echo $GITHUB_TOKEN'), ''],
    ['echo a braced key variable', [['echo', '${OPENAI_API_KEY}']], ''],
    ['printf a secret', [['printf', '%s', '$DB_PASSWORD']], ''],
    ['bare printenv', [['printenv']], ''],
    ['printenv a secret by name', words('printenv SLACK_TOKEN'), ''],
    ['bare env', [['env']], ''],
    ['gh auth token printed', words('gh auth token'), 'gh auth token'],
    ['gh auth token echoed through a substitution', [['echo', '$(gh', 'auth', 'token)']], 'echo $(gh auth token)'],
    ['a secret command after a harmless one', [['ls'], ['cat', '.env']], ''],
    ['grep over a .env file (lessons review)', words('grep . .env'), ''],
    ['awk over a .env file', [['awk', '{print}', '.env.local']], ''],
    ['jq over a .env file', words('jq . .env'), ''],
    ['grep with -e over a .env file', words('grep -e TOKEN .env'), ''],
  ]
  for (const [name, cmds, raw] of blocked) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeDefined()
    })
  }

  const allowed: [string, string[][], string][] = [
    ['a presence check', [['[', '-n', '$GITHUB_TOKEN', ']'], ['echo', 'set']], ''],
    ['the length of a secret', words('echo ${#GITHUB_TOKEN}'), ''],
    ['printenv of an ordinary variable', words('printenv PATH'), ''],
    ['an env that runs a command, as the reader hands it over', words('make build'), 'env FOO=1 make build'],
    ['gh auth token captured into a variable', words('gh pr list'), 'GH_TOKEN=$(gh auth token -u danwright32) gh pr list'],
    ['gh auth status', words('gh auth status'), 'gh auth status'],
    ['cat of an example env file', words('cat .env.example'), ''],
    ['echo of an ordinary variable', words('echo $HOME'), ''],
    ['echo of a name that only contains KEY', words('echo $KEYBOARD_LAYOUT'), ''],
    ['printenv of a name that only contains TOKEN', words('printenv TOKENIZER_DIR'), ''],
    ['cat of an unrelated file', words('cat README.md'), ''],
    // The first plain argument of a filter tool is its program or pattern, not a file: a jq filter
    // reading .env.X out of settings.json was refused live on 2026-10-03.
    ['a jq filter that starts with .env.', [['jq', '-r', '.env.CLAUDE_CODE_PLUGIN_DIRS', `${'/Users'}/x/.claude/settings.json`]], ''],
    ['a grep for the text .env', words('grep -n .env notes.txt'), ''],
    ['an awk program naming .env', [['awk', '/.env/ {print}', 'notes.txt']], ''],
  ]
  for (const [name, cmds, raw] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }
})

// A grep that only counts, answers yes or no, or lists file names prints no line of the file it
// reads, so it may read an env file (#5329). Each form was measured on this Mac's grep.
describe('a grep that prints no line of an env file', () => {
  const quiet: [string, string[]][] = [
    ['a count', ['grep', '-c', 'TOKEN', '.env.local']],
    ['a yes or no answer', ['grep', '-q', '^TOKEN=', '.env']],
    ['a list of the files that match', ['grep', '-l', '-E', '^SF_ID=', '.env', '.env.local']],
    ['a list of the files that do not match', ['grep', '-L', 'TOKEN', '.env']],
    ['a count in a cluster of flags', ['grep', '-ci', 'token', '.env']],
    ['a count after another flag', ['grep', '-n', '-c', '', '.env']],
    ['a yes or no answer after two flags', ['grep', '-i', '-E', '-q', '^TOKEN=.+', '.env']],
    ['the long spelling of a count', ['grep', '--count', 'TOKEN', '.env']],
    ['the long spelling of quiet', ['grep', '--quiet', 'TOKEN', '.env']],
    ['the other long spelling of quiet', ['grep', '--silent', 'TOKEN', '.env']],
    ['the long spelling of a list', ['grep', '--files-with-matches', 'TOKEN', '.env']],
    ['the long spelling of the other list', ['grep', '--files-without-match', 'TOKEN', '.env']],
    ['egrep counting', ['egrep', '-c', '^A|^B', '.env']],
    ['fgrep answering yes or no', ['fgrep', '-q', 'TOKEN', '.env']],
    ['grep at its own path', ['/usr/bin/grep', '-c', 'TOKEN', '.env']],
  ]
  for (const [name, cmd] of quiet) {
    test(`allows ${name}`, () => {
      expect(blockedCommand([cmd], cmd.join(' '))).toBeUndefined()
    })
  }

  const printing: [string, string[][], string][] = [
    ['a grep with no quiet flag', [['grep', 'TOKEN', '.env']], ''],
    ['a grep that numbers the lines it prints', [['grep', '-n', 'TOKEN', '.env']], ''],
    ['a grep that prints only the matching part', [['grep', '-o', 'TOKEN=.*', '.env']], ''],
    ['a quiet flag that is the pattern of -e', [['grep', '-e', '-c', '.env']], ''],
    ['a quiet letter that is the value of -e in a cluster', [['grep', '-ie', '-c', 'x', '.env']], ''],
    ['a quiet flag that is the number of lines for -A', [['grep', '-A', '-c', 'TOKEN', '.env']], ''],
    ['a quiet flag that is the file of -f', [['grep', '-f', '-q', '.env']], ''],
    ['a quiet flag written after the pattern', [['grep', 'TOKEN', '-c', '.env']], ''],
    ['a quiet flag after a long option this rule does not read', [['grep', '--context', '-c', 'TOKEN', '.env']], ''],
    ['a shortened long spelling', [['grep', '--cou', 'TOKEN', '.env']], ''],
    ['a cluster holding a variable', [['grep', '-${X}c', 'TOKEN', '.env']], ''],
    ['ripgrep counting, whose flags were not measured', [['rg', '-c', 'TOKEN', '.env']], ''],
    ['a program named grep in another folder', [['./grep', '-c', 'TOKEN', '.env']], ''],
    ['a count beside a cat of the same file', [['grep', '-c', 'TOKEN', '.env'], ['cat', '.env']], ''],
    ['a count beside a printing grep', [['grep', '-c', 'TOKEN', '.env'], ['grep', 'TOKEN', '.env']], ''],
    ['a grep the command itself defines as a function', [['grep()'], ['cat', '$@'], ['}'], ['grep', '-c', 'TOKEN', '.env']], 'grep() { cat "$@"; }; grep -c TOKEN .env'],
    ['a grep the command itself defines with the function word', [['function', 'grep'], ['cat', '$@'], ['}'], ['grep', '-c', 'TOKEN', '.env']], 'function grep { cat "$@"; }; grep -c TOKEN .env'],
    ['a grep the command itself aliases', [['alias', 'grep=cat'], ['grep', '-c', 'TOKEN', '.env']], "alias grep='cat'; grep -c TOKEN .env"],
    ['cut, whose -c prints characters of each line', [['cut', '-c', '1-40', '.env']], ''],
  ]
  for (const [name, cmds, raw] of printing) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeDefined()
    })
  }

  // A quiet grep prints the env file's name or a count, and a command handed that output can print
  // the file. Each reading below is what mod-kit's reader gives for the command beside it.
  const ENV_GREP = ['grep', '-l', 'KEY', '.env', '.env.local']
  const COUNT = ['grep', '-c', 'KEY', '.env']
  const LIST = ['grep', '-l', 'KEY', '.env']
  const fed: [string, Read[], string][] = [
    ['a list piped to xargs cat', [{ words: ENV_GREP }, { words: ['cat'], pipedFrom: ENV_GREP, behind: ['xargs'] }], 'grep -l KEY .env .env.local | xargs cat'],
    ['a count piped through cut to xargs cat', [{ words: COUNT }, { words: ['cut', '-d:', '-f1'], pipedFrom: COUNT }, { words: ['cat'], pipedFrom: ['cut', '-d:', '-f1'], behind: ['xargs'] }], 'grep -c KEY .env | cut -d: -f1 | xargs cat'],
    ['a list piped to a loop that reads it', [{ words: LIST }, { words: ['read', 'f'], pipedFrom: LIST }, { words: ['cat', '$f'], pipedFrom: LIST }, { words: ['done'] }], 'grep -l KEY .env | while read f; do cat "$f"; done'],
    ['a list inside a command substitution', [{ words: LIST, substitution: true }, { words: ['cat', '$(grep -l KEY .env)'] }], 'cat $(grep -l KEY .env)'],
    ['a list inside a process substitution', [{ words: LIST, substitution: true }, { words: ['cat', '<', '<(grep -l KEY .env)'], behind: ['xargs'] }], 'xargs cat < <(grep -l KEY .env)'],
    ['a list in a braced group that is piped on', [{ words: LIST }, { words: ['}'] }, { words: ['cat'], pipedFrom: ['}'], behind: ['xargs'] }], '{ grep -l KEY .env; } | xargs cat'],
    ['a list in a subshell that is piped on', [{ words: ['('] }, { words: LIST }, { words: [')'] }, { words: ['cat'], pipedFrom: [')'], behind: ['xargs'] }], '(grep -l KEY .env) | xargs cat'],
    ['a list in a loop that is piped on', [{ words: ['for', 'f', 'in', '.env'] }, { words: ['grep', '-l', 'KEY', '$f'] }, { words: ['done'] }, { words: ['cat'], pipedFrom: ['done'], behind: ['xargs'] }, { words: ['grep', '-c', 'KEY', '.env'] }], 'for f in .env; do grep -l KEY $f; done | xargs cat; grep -c KEY .env'],
    ['a list in a case that is piped on', [{ words: ['case', 'x', 'in'] }, { words: LIST }, { words: ['esac'] }, { words: ['cat'], pipedFrom: ['esac'], behind: ['xargs'] }], 'case x in x) grep -l KEY .env;; esac | xargs cat'],
    ['a list written to a file', [{ words: [...LIST, '>', '/tmp/names'] }, { words: ['cat', '<', '/tmp/names'], behind: ['xargs'] }], 'grep -l KEY .env > /tmp/names; xargs cat < /tmp/names'],
    ['a list appended to a file', [{ words: [...LIST, '>>', '/tmp/names'] }], 'grep -l KEY .env >>/tmp/names'],
    ['a list written to a file with both streams', [{ words: [...LIST, '&>', '/tmp/names'] }], 'grep -l KEY .env &> /tmp/names'],
    ['a list written to a file past noclobber', [{ words: [...LIST, '>|', '/tmp/names'] }], 'grep -l KEY .env >| /tmp/names'],
    ['a list written to a file by its stream number', [{ words: [...LIST, '1>', '/tmp/names'] }], 'grep -l KEY .env 1> /tmp/names'],
    ['a list sent to another open file', [{ words: [...LIST, '>&3'] }], 'grep -l KEY .env >&3'],
    ['a list sent to a command through a process substitution', [{ words: ['cat'], behind: ['xargs'], substitution: true }, { words: [...LIST, '>', '>(xargs cat)'] }], 'grep -l KEY .env > >(xargs cat)'],
    ['a braced group whose output goes to a file', [{ words: LIST }, { words: ['}', '>', '/tmp/names'] }], '{ grep -l KEY .env; } > /tmp/names'],
    ['a subshell whose output goes to a file', [{ words: ['('] }, { words: LIST }, { words: [')'] }, { words: ['>>', '/tmp/names'] }], '( grep -l KEY .env ) >> /tmp/names'],
    ['a loop whose output goes to a file', [{ words: ['for', 'f', 'in', '.env'] }, { words: ['grep', '-l', 'KEY', '$f'] }, { words: ['done', '>', '/tmp/names'] }, { words: COUNT }], 'for f in .env; do grep -l KEY $f; done > /tmp/names; grep -c KEY .env'],
    ['a shell whose output exec sent to a command', [{ words: ['cat'], behind: ['xargs'], substitution: true }, { words: ['>', '>(xargs cat)'], behind: ['exec'] }, { words: LIST }], 'exec > >(xargs cat); grep -l KEY .env'],
    ['a shell whose output exec sent to a file', [{ words: ['1>', '/tmp/names'], behind: ['exec'] }, { words: LIST }], 'exec 1>/tmp/names; grep -l KEY .env'],
    ['a list in a function that is piped on', [{ words: ['f()'] }, { words: LIST }, { words: ['}'] }, { words: ['f'] }, { words: ['cat'], pipedFrom: ['f'], behind: ['xargs'] }], 'f() { grep -l KEY .env; }; f | xargs cat'],
    ['a list in a function with a space before its brackets', [{ words: ['f'] }, { words: ['('] }, { words: [')'] }, { words: LIST }, { words: ['}'] }, { words: ['f'] }, { words: ['cat'], pipedFrom: ['f'], behind: ['xargs'] }], 'f () { grep -l KEY .env; }; f | xargs cat'],
    ['a list in a function made with the function word', [{ words: ['function', 'f'] }, { words: LIST }, { words: ['}'] }, { words: ['f'] }, { words: ['cat'], pipedFrom: ['f'], behind: ['xargs'] }], 'function f { grep -l KEY .env; }; f | xargs cat'],
    ['a list run by a shell that is piped on', [{ words: LIST, behind: ['bash'] }, { words: ['cat'], pipedFrom: ['bash', '-c', 'grep -l KEY .env'], behind: ['xargs'] }], "bash -c 'grep -l KEY .env' | xargs cat"],
    ['a list behind time that is piped on', [{ words: LIST, behind: ['time'] }, { words: ['cat'], pipedFrom: LIST, behind: ['xargs'] }], 'time grep -l KEY .env | xargs cat'],
    // The reader gives a grep named by a loop's variable under the name the loop gives it, and
    // the command its pipe feeds as fed by the words typed.
    ['a list from a grep a loop variable names that is piped on', [{ words: ['for', 'g', 'in', 'grep'] }, { words: LIST }, { words: ['cat'], pipedFrom: ['$g', '-l', 'KEY', '.env'], behind: ['xargs'] }, { words: ['done'] }], 'for g in grep; do $g -l KEY .env | xargs cat; done'],
    ['lists from two greps a loop variable names that are piped on', [{ words: ['for', 'g', 'in', 'grep', 'egrep'] }, { words: LIST }, { words: ['egrep', '-l', 'KEY', '.env'] }, { words: ['cat'], pipedFrom: ['$g', '-l', 'KEY', '.env'], behind: ['xargs'] }, { words: ['done'] }], 'for g in grep egrep; do $g -l KEY .env | xargs cat; done'],
    ['a list beside a command piped from a program the shell works out', [{ words: LIST }, { words: ['echo', 'x'] }, { words: ['cat'], pipedFrom: ['$g', '-l', 'KEY', '.env'], behind: ['xargs'] }], 'hand built: the feeder is named by a variable'],
    ['a list whose next command is piped from words that are not the list\'s own', [{ words: LIST }, { words: ['cat'], pipedFrom: ['grep', '-l', 'KEY', '$f'], behind: ['xargs'] }], 'hand built: the feeder is given in other words'],
    ['a list whose next command, past a substitution, is piped from words that are not the list\'s own', [{ words: LIST }, { words: ['echo', '-n'], substitution: true }, { words: ['cat', '$(echo -n)'], pipedFrom: ['grep', '-l', 'KEY', '$f'] }], 'hand built: a substitution stands between the two'],
    ['a list a later command is piped from', [{ words: LIST }, { words: ['echo', 'x'] }, { words: ['cat'], pipedFrom: LIST, behind: ['xargs'] }], 'hand built: the command it feeds is not the next one'],
    ['a subshell whose end is given with its redirect', [{ words: ['('] }, { words: LIST }, { words: [')', '>', '/tmp/names'] }], 'hand built: the closing bracket carries the redirect'],
    ['a list in an if that is piped on',[{ words: ['true'] }, { words: LIST }, { words: ['fi'] }, { words: ['cat'], pipedFrom: ['fi'], behind: ['xargs'] }], 'if true; then grep -l KEY .env; fi | xargs cat'],
    ['an if whose output goes to a file', [{ words: ['true'] }, { words: LIST }, { words: ['fi', '>', '/tmp/names'] }], 'if true; then grep -l KEY .env; fi > /tmp/names'],
    ['a list in a foreach that is piped on', [{ words: ['foreach', 'f'] }, { words: ['('] }, { words: ['x'] }, { words: [')'] }, { words: LIST }, { words: ['end'] }, { words: ['cat'], pipedFrom: ['end'], behind: ['xargs'] }], 'foreach f (x) grep -l KEY .env; end | xargs cat'],
    ['a foreach whose output goes to a file', [{ words: ['foreach', 'f'] }, { words: ['('] }, { words: ['x'] }, { words: [')'] }, { words: LIST }, { words: ['end', '>', '/tmp/names'] }], 'foreach f (x) grep -l KEY .env; end > /tmp/names'],
    ['a case whose output goes to a file', [{ words: ['case', 'x', 'in'] }, { words: LIST }, { words: ['esac', '>', '/tmp/names'] }], 'case x in x) grep -l KEY .env;; esac > /tmp/names'],
  ]
  for (const [name, cmds, raw] of fed) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeDefined()
    })
  }

  // The grep a Bash call runs is a shell function over two programs, and a command can also swap
  // in its own: a quiet reading holds only for the options known to both and the program unchanged.
  const other: [string, Read[], string][] = [
    ['an option only one grep knows, whose value is the quiet flag', [{ words: ['grep', '-N', '-c', '-e', 'TOKEN', '.env'] }], 'grep -N -c -e TOKEN .env'],
    ['that option before the long spelling of a count', [{ words: ['grep', '-N', '--count', '-e', 'TOKEN', '.env'] }], 'grep -N --count -e TOKEN .env'],
    ['that option in a cluster with a quiet letter', [{ words: ['grep', '-Nq', '-e', 'TOKEN', '.env'] }], 'grep -Nq -e TOKEN .env'],
    ['that option after a known one in a cluster', [{ words: ['grep', '-iN', '-c', '-e', 'TOKEN', '.env'] }], 'grep -iN -c -e TOKEN .env'],
    ['that option with no pattern option after it', [{ words: ['grep', '-N', '--count', 'TOKEN', '.env'] }], 'grep -N --count TOKEN .env'],
    ['that option in a cluster of its own with a known one', [{ words: ['grep', '-iN', '-c', 'TOKEN', '.env'] }], 'grep -iN -c TOKEN .env'],
    ['a long quiet option after the file', [{ words: ['grep', 'KEY', '.env', '--count'] }], 'grep KEY .env --count'],
    ['a process substitution among its words, before /dev/null', [{ words: ['grep', '-l', 'KEY', '.env', '>(xargs cat)', '/dev/null'] }], 'grep -l KEY .env >(xargs cat) /dev/null'],
    ['any setting on the command', [{ words: COUNT, env: ['LC_ALL=C'] }], 'LC_ALL=C grep -c KEY .env'],
    ['text eval runs that holds no definition to read', [{ words: ['eval', '$DEFS'] }, { words: COUNT }], 'eval "$DEFS"; grep -c KEY .env'],
    ['a format option after the quiet flag', [{ words: ['grep', '-l', '--format=%O%~', 'TOKEN', '.env'] }], 'grep -l --format=%O%~ TOKEN .env'],
    ['an unknown option after the file', [{ words: ['grep', '-c', 'TOKEN', '.env', '--format=%O%~'] }], 'grep -c TOKEN .env --format=%O%~'],
    ['an unknown letter after the file', [{ words: ['grep', '-c', 'TOKEN', '.env', '-o'] }], 'grep -c TOKEN .env -o'],
    ['a digit in the cluster', [{ words: ['grep', '-c5', 'TOKEN', '.env'] }], 'grep -c5 TOKEN .env'],
    ['options set for grep on the command', [{ words: COUNT, env: ['GREP_OPTIONS=-e'] }], 'GREP_OPTIONS=-e grep -c KEY .env'],
    ['options set for grep before it', [{ words: ['export', 'GREP_OPTIONS=-e'] }, { words: COUNT }], 'export GREP_OPTIONS=-e; grep -c KEY .env'],
    ['a search path set on the command', [{ words: COUNT, env: ['PATH=/tmp/d:$PATH'] }], 'PATH=/tmp/d:$PATH grep -c KEY .env'],
    ['a search path set before it', [{ words: COUNT }], 'PATH=/tmp/d:$PATH; grep -c KEY .env'],
    ['a search path exported before it', [{ words: ['export', 'PATH=/tmp/d:$PATH'] }, { words: COUNT }], 'export PATH=/tmp/d:$PATH; grep -c KEY .env'],
    ['a search path set as zsh keeps it', [{ words: ['path=(/tmp/d', '$path)'] }, { words: COUNT }], 'path=(/tmp/d $path); grep -c KEY .env'],
    ['a folder of functions set as zsh keeps it', [{ words: ['fpath=(/tmp/d', '$fpath)'] }, { words: COUNT }], 'fpath=(/tmp/d $fpath); grep -c KEY .env'],
    ['a folder of functions set before it', [{ words: ['FPATH=/tmp/d:$FPATH'] }, { words: COUNT }], 'FPATH=/tmp/d:$FPATH; grep -c KEY .env'],
    ['a grep aliased through the aliases table', [{ words: ['aliases[grep]=head'] }, { words: COUNT }], 'aliases[grep]=head; grep -c KEY .env'],
    ['options added to those set for grep', [{ words: ['GREP_OPTIONS+=-e'] }, { words: COUNT }], 'GREP_OPTIONS+=-e; grep -c KEY .env'],
    ['a grep run behind another program', [{ words: COUNT, behind: ['rtk'] }], 'rtk grep -c KEY .env'],
    ['a function of two names, one of them grep', [{ words: ['function', 'foo'] }, { words: ['grep', '{', 'head', '$@', '}'] }, { words: COUNT }], 'function foo grep { head "$@" }; grep -c KEY .env'],
    ['a grep defined under a quoted name', [{ words: ['grep()'] }, { words: ['head', '$@', '}'] }, { words: COUNT }], '"grep"() { head "$@" }; grep -c KEY .env'],
    ['a grep defined with a space before its brackets', [{ words: ['grep'] }, { words: ['('] }, { words: [')'] }, { words: ['head', '$@'] }, { words: ['}'] }, { words: COUNT }], 'grep () { head "$@"; }; grep -c KEY .env'],
    ['a grep defined by text that eval runs', [{ words: ['eval', 'grep() { head "$@"; }'] }, { words: COUNT }], `eval 'grep() { head "$@"; }'; grep -c KEY .env`],
    ['a grep defined through the functions table', [{ words: ['functions[grep]=head "$@"'] }, { words: COUNT }], `functions[grep]='head "$@"'; grep -c KEY .env`],
    ['a file of definitions read before it', [{ words: ['source', './defs.sh'] }, { words: COUNT }], 'source ./defs.sh; grep -c KEY .env'],
    ['a file of definitions read by a dot before it', [{ words: ['.', './defs.sh'] }, { words: COUNT }], '. ./defs.sh; grep -c KEY .env'],
    ['a grep the shell is told to load', [{ words: ['autoload', 'grep'] }, { words: COUNT }], 'autoload grep; grep -c KEY .env'],
    ['a grep whose remembered path is set', [{ words: ['hash', '-p', '/tmp/d/grep', 'grep'] }, { words: COUNT }], 'hash -p /tmp/d/grep grep; grep -c KEY .env'],
    ['an alias set behind several words that run it as typed', [{ words: ['noglob', 'command', 'builtin', 'alias', 'grep=head'] }, { words: COUNT }], 'noglob command builtin alias grep=head; grep -c KEY .env'],
    ['an alias set behind the command word and its option', [{ words: ['command', '-p', 'alias', 'grep=head'] }, { words: COUNT }], 'command -p alias grep=head; grep -c KEY .env'],
    ['a file of definitions read by a dot behind the builtin word', [{ words: ['builtin', '.', './defs.sh'] }, { words: COUNT }], 'builtin . ./defs.sh; grep -c KEY .env'],
    ['a value print stores in a variable', [{ words: ['print', '-v', 'n', 'x'] }, { words: COUNT }], 'print -v n x; grep -c KEY .env'],
    ['a value print stores, the option in a cluster', [{ words: ['print', '-rv', 'n', 'x'] }, { words: COUNT }], 'print -rv n x; grep -c KEY .env'],
    ['a value printf stores, the name joined to the option', [{ words: ['printf', '-vn', '%s', 'x'] }, { words: COUNT }], 'printf -vn %s x; grep -c KEY .env'],
    ['a value printf stores behind the builtin word', [{ words: ['builtin', 'printf', '-v', 'n', '%s', 'x'] }, { words: COUNT }], 'builtin printf -v n %s x; grep -c KEY .env'],
    ['a command the reader could not read', [{ words: ['$BIN', '--list'], unread: 'named by a value the shell expands, so what it runs cannot be read' }, { words: COUNT }], '"$BIN" --list; grep -c KEY .env'],
    ['a value given inside an expansion', [{ words: [':', '${n::=x}'] }, { words: COUNT }], ': ${n::=x}; grep -c KEY .env'],
    ['an array made in the command', [{ words: ['b)'], env: ['k=(a'] }, { words: COUNT }], 'k=(a b); grep -c KEY .env'],
    ['a word of the grep that is a variable alone', [{ words: ['for', 'X', 'in', 'A'] }, { words: ['grep', '-c', 'KEY', '$X', '.env'] }, { words: ['done'] }], 'for X in A; do grep -c KEY $X .env; done'],
    ['a pattern that starts with a variable', [{ words: ['for', 'k', 'in', 'A'] }, { words: ['grep', '-q', '$k=', '.env'] }, { words: ['done'] }], 'for k in A; do grep -q $k= .env; done'],
    ['a pattern that starts with a command the shell runs', [{ words: ['grep', '-q', '`x`=', '.env'] }], 'grep -q `x`= .env'],
    ['a variable in the pattern that no for loop of the command sets', [{ words: ['grep', '-q', '^$k=', '.env'] }], 'grep -q "^$k=" .env'],
    ['a variable in the pattern whose name only starts like the loop variable', [{ words: ['for', 'k', 'in', 'A'] }, { words: ['grep', '-q', '^$kk=', '.env'] }, { words: ['done'] }], 'for k in A; do grep -q "^$kk=" .env; done'],
    ['a variable in the pattern that a word ending in for comes before', [{ words: ['xfor', 'k', 'in', 'A'] }, { words: ['grep', '-q', '^$k=', '.env'] }], 'xfor k in A; grep -q "^$k=" .env'],
    ['a command substitution inside a word of the grep', [{ words: ['echo', ' -o'], substitution: true }, { words: ['for', 'k', 'in', 'A'] }, { words: ['grep', '-c', "KEY$(echo ' -o')", '.env'] }, { words: ['done'] }], "for k in A; do grep -c KEY$(echo ' -o') .env; done"],
    ['a backtick inside a word of the grep', [{ words: ['grep', '-c', 'KEY`x`', '.env'] }], 'grep -c KEY`x` .env'],
    ['a loop variable zsh is told to split into words', [{ words: ['for', 'k', 'in', 'A'] }, { words: ['grep', '-c', 'KEY$=k', '.env'] }, { words: ['done'] }], 'for k in A; do grep -c KEY$=k .env; done'],
    ['a loop variable read with a default', [{ words: ['for', 'k', 'in', 'A'] }, { words: ['grep', '-c', 'KEY${k:-x}', '.env'] }, { words: ['done'] }], 'for k in A; do grep -c KEY${k:-x} .env; done'],
    ['a word of the grep that starts with braces the shell expands', [{ words: ['grep', '-c', 'KEY', '{-o,x}', '.env'] }], 'grep -c KEY {-o,x} .env'],
    ['arithmetic, which can set a name the shell works out', [{ words: ['('] }, { words: ['('] }, { words: ['${z}[1]', '=', '1'] }, { words: [')'] }, { words: [')'] }, { words: ['egrep', '-c', 'KEY', '.env'] }], 'z=pa$y; (( ${z}[1] = 1 )); egrep -c KEY .env'],
    ['arithmetic in its older spelling', [{ words: [':', '$[', '${z}[1]', '=', '1', ']'] }, { words: ['egrep', '-c', 'KEY', '.env'] }], 'z=pa$y; : $[ ${z}[1] = 1 ]; egrep -c KEY .env'],
  ]
  // A file named like an option turns such a word into that option.
  for (const word of ['*', '?*', '[-]*']) {
    test(`still refuses a word of the grep that starts with a pattern the shell fills in from file names: ${word}`, () => {
      expect(blockedCommand([{ words: ['grep', '-c', 'KEY', word, '.env'] }], `grep -c KEY ${word} .env`)).toBeDefined()
    })
  }
  for (const [name, cmds, raw] of other) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeDefined()
    })
  }

  // One test a word, so a word dropped from the rule names itself.
  for (const before of ['builtin', 'command', 'noglob', 'nocorrect', '-']) {
    test(`still refuses a count after an alias set behind ${before}`, () => {
      expect(blockedCommand([{ words: [before, 'alias', 'grep=head'] }, { words: COUNT }], `${before} alias grep=head; grep -c KEY .env`)).toBeDefined()
    })
  }
  const sets = ['trap', 'emulate', 'setopt', 'unsetopt', 'set', 'export', 'typeset', 'declare', 'local', 'readonly', 'integer', 'float', 'private', 'read', 'vared', 'getopts', 'let', 'mapfile', 'readarray', 'zparseopts', 'zformat', 'zstyle', 'zregexparse', 'zmodload']
  for (const head of sets) {
    test(`still refuses a count after ${head}, which sets what the shell holds`, () => {
      expect(blockedCommand([{ words: [head, 'x'] }, { words: COUNT }], `${head} x; grep -c KEY .env`)).toBeDefined()
    })
  }
  for (const name of ['PATH', 'path', 'fpath', 'FPATH', 'GREP_OPTIONS', 'functions', 'aliases']) {
    test(`still refuses a count in a command that names ${name} with no value written beside it`, () => {
      expect(blockedCommand([{ words: ['for', name, 'in', '/tmp/d'] }, { words: COUNT }, { words: ['done'] }], `for ${name} in /tmp/d; do grep -c KEY .env; done`)).toBeDefined()
    })
  }

  const alone: [string, Read[], string][] = [
    ['a count with its errors thrown away', [{ words: [...COUNT, '2>', '/dev/null'] }], 'grep -c KEY .env 2>/dev/null'],
    ['a count with its errors appended to a file', [{ words: [...COUNT, '2>>', '/tmp/errs'] }], 'grep -c KEY .env 2>>/tmp/errs'],
    ['a count with its errors joined to its output', [{ words: [...COUNT, '2>&1'] }], 'grep -c KEY .env 2>&1'],
    ['a list with its output thrown away', [{ words: [...LIST, '>', '/dev/null'] }], 'grep -l KEY .env >/dev/null'],
    ['a list with both streams thrown away', [{ words: [...LIST, '&>', '/dev/null'] }], 'grep -l KEY .env &>/dev/null'],
    ['a list sent to the error stream', [{ words: [...LIST, '>&2'] }], 'grep -l KEY .env >&2'],
    ['a yes or no answer deciding an echo', [{ words: ['grep', '-q', 'KEY', '.env'] }, { words: ['echo', 'yes'] }], 'grep -q KEY .env && echo yes'],
    ['a count beside another pipeline', [{ words: COUNT }, { words: ['echo', '---'] }, { words: ['git', 'log'] }, { words: ['head', '-3'], pipedFrom: ['git', 'log'] }], 'grep -c KEY .env; echo ---; git log | head -3'],
    ['a count beside a printing grep of another file that is piped on', [{ words: COUNT }, { words: ['grep', '-n', 'KEY', 'app.ts'] }, { words: ['head', '-3'], pipedFrom: ['grep', '-n', 'KEY', 'app.ts'] }], 'grep -c KEY .env; grep -n KEY app.ts | head -3'],
    ['a yes or no answer in a loop over names', [{ words: ['for', 'k', 'in', 'A', 'B'] }, { words: ['grep', '-q', '^$k=', '.env'] }, { words: ['echo', '$k set'] }, { words: ['done'] }], 'for k in A B; do grep -q "^$k=" .env && echo "$k set"; done'],
    ['a yes or no answer as the test of an if', [{ words: ['grep', '-q', 'KEY', '.env'] }, { words: ['echo', 'yes'] }, { words: ['fi'] }], 'if grep -q KEY .env; then echo yes; fi'],
    ['a count in a subshell that nothing reads', [{ words: ['('] }, { words: COUNT }, { words: [')'] }], '(grep -c KEY .env)'],
    ['a count of the lines that do not match, with no file names', [{ words: ['grep', '-chv', '^#', '.env'] }], "grep -chv '^#' .env"],
    ['a quiet whole line match of a fixed string', [{ words: ['grep', '-qsxF', 'KEY=', '.env'] }], 'grep -qsxF KEY= .env'],
    ['a count after a setting whose name only ends like the search path', [{ words: ['CLASSPATH=/tmp/d'] }, { words: COUNT }], 'CLASSPATH=/tmp/d; grep -c KEY .env'],
    ['a count with a known option after the file', [{ words: ['grep', '-c', 'KEY', '.env', '-i'] }], 'grep -c KEY .env -i'],
    ['a count whose pattern follows the end of the options', [{ words: ['grep', '-c', '--', 'KEY', '.env'] }], 'grep -c -- KEY .env'],
    ['a count inside a block another command feeds', [{ words: ['ls'] }, { words: COUNT, pipedFrom: ['ls'] }, { words: ['cat'], pipedFrom: ['ls'] }, { words: ['}'] }], 'ls | { grep -c KEY .env; cat; }'],
    ['a count beside a search path that is only read', [{ words: ['echo', '$PATH', '${PATH}', '$path', '${fpath}'] }, { words: COUNT }], 'echo $PATH ${PATH} $path ${fpath}; grep -c KEY .env'],
    ['a count beside files whose names hold the name of a setting', [{ words: ['ls', './path', 'src/aliases.ts', 'functions.md', 'x-path', 'path-x', 'path/x', 'x.path', 'pathname'] }, { words: COUNT }], 'ls ./path src/aliases.ts functions.md x-path path-x path/x x.path pathname; grep -c KEY .env'],
    ['a count after a printf that stores nothing', [{ words: ['printf', '%s\\n', '---'] }, { words: COUNT }], "printf '%s\\n' ---; grep -c KEY .env"],
    ['a count after a print that stores nothing', [{ words: ['print', '-r', '--', 'vx'] }, { words: COUNT }], 'print -r -- vx; grep -c KEY .env'],
    ['a count after a program whose option holds a v', [{ words: ['sort', '-rv', 'x'] }, { words: COUNT }], 'sort -rv x; grep -c KEY .env'],
    ['a count after a command a setter is only a word of', [{ words: ['echo', 'read', 'alias', 'export'] }, { words: COUNT }], 'echo read alias export; grep -c KEY .env'],
    ['a dollar in the pattern that the shell hands on as typed', [{ words: ['grep', '-c', '$X', '.env'], unexpanded: [false, false, true, false] }], "grep -c '$X' .env"],
    ['a pattern that starts with a quoted brace', [{ words: ['grep', '-cE', '{2,}', '.env'], literal: [false, false, true, false] }], "grep -cE '{2,}' .env"],
    ['a pattern that holds a brace after its first character', [{ words: ['grep', '-cE', '^[A-Z]{2,}=', '.env'] }], 'grep -cE ^[A-Z]{2,}= .env'],
    ['a quoted pattern that starts with a set of characters', [{ words: ['grep', '-c', '[A-Z]', '.env'], literal: [false, false, true, false] }], 'grep -c "[A-Z]" .env'],
    ['a pattern that starts with a star the shell is told to leave', [{ words: ['grep', '-c', '*x', '.env'], literal: [false, false, true, false] }], 'grep -c \\*x .env'],
    ['a file word whose star comes after its first character', [{ words: ['grep', '-c', 'KEY', '.env*'] }], 'grep -c KEY .env*'],
    ['a loop variable in braces inside the pattern',[{ words: ['for', 'k', 'in', 'A', 'B'] }, { words: ['grep', '-q', '^${k}=', '.env'] }, { words: ['done'] }], 'for k in A B; do grep -q "^${k}=" .env; done'],
    ['a loop variable inside the pattern, the loop on lines of its own', [{ words: ['for', 'k', 'in', 'A', 'B'] }, { words: ['grep', '-q', '^$k=', '.env'] }, { words: ['done'] }], 'for k in A B\ndo\n  grep -q "^$k=" .env\ndone'],
  ]
  for (const [name, cmds, raw] of alone) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }
})

const python = (text: string, ...flags: string[]): Read => ({ words: ['python3', ...flags, '-c', text], language: 'python', program: { text } })
const node = (text: string, flag = '-e'): Read => ({ words: ['node', flag, text], language: 'node', program: { text } })
const ENV_FILE = 'the secrets in .env'
const EVERY = 'every environment variable'

describe('every way of printing an env file named on claude-config#5412', () => {
  const printed: [string, (string[] | Read)[], string][] = [
    ['grep whose pattern follows a double dash', [['grep', '--', '-c', '.env']], ENV_FILE],
    ['grep whose pattern is joined to its -e', [['grep', '-ec', '.env']], ENV_FILE],
    ['sed whose script is joined to its -e', [['sed', '-ep', '.env']], ENV_FILE],
    ['cat of a name ending in a star', [['cat', '.env*']], 'the secrets in .env*'],
    ['cat of every dot file', [['cat', '.*']], 'the secrets in .*'],
    ['cat of a name with a question mark', [['cat', '.en?']], 'the secrets in .en?'],
    ['cat of a star folder holding one', [['cat', 'apps/*/.env.local']], 'the secrets in apps/*/.env.local'],
    ['cat of the file in any folder', [['cat', '*/.env']], 'the secrets in */.env'],
    ['cat of the file at any depth', [['cat', '**/.env']], 'the secrets in **/.env'],
    ['cat of braces that may add nothing before the name', [['cat', '{,x}.env']], 'the secrets in {,x}.env'],
    ['grep whose file follows a pattern group, as the reader hands it over', [['grep', '-c', 'KEY'], ['('], ['--format=x'], { words: ['y'], pipedFrom: ['--format=x'] }, [')'], ['.env']], ENV_FILE],
    ['cat whose file follows a pattern group', [['cat'], ['('], ['x'], { words: ['y'], pipedFrom: ['x'] }, [')'], ['.env']], ENV_FILE],
    ['cat of a pattern group holding the file', [['cat'], ['('], ['.env'], { words: ['x'], pipedFrom: ['.env'] }, [')']], ENV_FILE],
    ['an env file standing as the command behind sudo', [{ words: ['.env.local'], behind: ['sudo'] }], 'the secrets in .env.local'],
    ['a file the guard counts as an env file run as a script', [['./.env.sh']], 'the secrets in ./.env.sh'],
    ['base64', [['base64', '.env']], ENV_FILE],
    ['base64 fed by a redirect', [['base64', '<', '.env']], ENV_FILE],
    ['cat fed by a redirect joined to the name', [['cat', '<.env']], ENV_FILE],
    ['diff against the example file', [['diff', '.env', '.env.example']], ENV_FILE],
    ['rev', [['rev', '.env']], ENV_FILE],
    ['perl printing each line', [{ words: ['perl', '-pe1', '.env'], language: 'perl', program: { text: '1' } }], ENV_FILE],
    ['perl whose module flag holds an i', [['perl', '-Mstrict', '-pe1', '.env']], ENV_FILE],
    ['ruby printing each line', [['ruby', '-pe1', '.env']], ENV_FILE],
    ['dd with the file as its input', [['dd', 'if=.env']], ENV_FILE],
    ['a loop that echoes each line it reads', [['read', 'l'], ['echo', '$l'], ['done', '<', '.env']], ENV_FILE],
    ['a loop that echoes the reply of a read with no name', [['read', '-r'], ['printf', '%s\\n', '$REPLY'], ['done', '<.env']], ENV_FILE],
    ['a read fed the file, then echoed', [['read', '-r', 'first', '<', '.env'], ['echo', '${first}']], ENV_FILE],
    ['an array filled from the file, then printed', [['mapfile', '-t', 'rows', '<', '.env'], ['printf', '%s\\n', '${rows[@]}']], ENV_FILE],
    ['a block fed the file around a bare cat', [['cat'], ['}', '<', '.env']], ENV_FILE],
    ['a variable set to the file', [['X=.env'], ['cat', '$X']], ENV_FILE],
    ['a braced variable set by export', [['export', 'X=.env'], ['cat', '${X}']], ENV_FILE],
    ['a variable set to a path of the file', [['F=apps/web/.env'], ['head', '-3', '$F']], 'the secrets in apps/web/.env'],
    ['a variable inside a longer path', [['D=apps/web'], ['cat', '$D/.env']], 'the secrets in $D/.env'],
    ['python opening the file and printing it', [python('print(open(".env").read())')], ENV_FILE],
    ['python reading it through a Path', [python('from pathlib import Path; print(Path("apps/.env.local").read_text())')], 'the secrets in apps/.env.local'],
    ['python opening it for reading by name', [python("import sys\nfor l in open('.env', 'r'): sys.stdout.write(l)")], ENV_FILE],
    ['python printing what dotenv reads', [python('from dotenv import dotenv_values; print(dotenv_values(".env"))')], ENV_FILE],
    ['node reading the file and logging it', [node('console.log(require("fs").readFileSync(".env", "utf8"))')], ENV_FILE],
    ['node printing the file with -p', [node('require("fs").readFileSync(".env", "utf8")', '-p')], ENV_FILE],
    ['cat behind noglob', [['noglob', 'cat', '.env']], ENV_FILE],
    ['cat behind nocorrect', [['nocorrect', 'cat', '.env']], ENV_FILE],
    ['cat behind builtin', [['builtin', 'cat', '.env']], ENV_FILE],
    ['cat behind command, as the reader hands it over', [{ words: ['cat', '.env'], behind: ['command'] }], ENV_FILE],
    ['cat behind coproc', [['coproc', 'cat', '.env']], ENV_FILE],
    ['cat in a block behind coproc', [['coproc', '{', 'cat', '.env'], ['}']], ENV_FILE],
    ['cat behind a dash', [['-', 'cat', '.env']], ENV_FILE],
    ['cat of braces holding the file', [['cat', '{.env,/dev/null}']], 'the secrets in {.env,/dev/null}'],
    ['cat of braces after the name', [['cat', '.env{,.local}']], 'the secrets in .env{,.local}'],
    ['a for loop over the file', [['for', 'f', 'in', '.env'], ['cat', '$f'], ['done']], ENV_FILE],
    ['a for loop over two files', [['for', 'f', 'in', 'notes.txt', '.env.local'], ['tail', '-1', '$f'], ['done']], 'the secrets in .env.local'],
    ['the text a trap runs, as the reader hands it over', [['trap', 'cat .env', 'EXIT'], ['cat', '.env']], ENV_FILE],
  ]
  for (const [name, cmds, what] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }

  test('the text emulate or eval runs is handed back to be read as a command', () => {
    expect(textsRun([['emulate', 'sh', '-c', 'cat .env']])).toEqual(['cat .env'])
    expect(textsRun([['emulate', '-LR', 'zsh', '-c', 'cat .env', 'arg']])).toEqual(['cat .env'])
    expect(textsRun([{ words: ['eval', 'cat', '.env'], unread: 'run as text by eval' }])).toEqual(['cat .env'])
    expect(textsRun([['noglob', 'eval', 'cat .env']])).toEqual(['cat .env'])
    expect(textsRun([['emulate', '-L', 'sh'], ['ls']])).toEqual([])
  })
})

describe('every way of printing the whole environment named on claude-config#4762', () => {
  const printed: [string, (string[] | Read)[], string][] = [
    ['a bare declare -p', [['declare', '-p']], EVERY],
    ['a bare export -p', [['export', '-p']], EVERY],
    ['a bare typeset -p', [['typeset', '-p']], EVERY],
    ['a bare set', [['set']], EVERY],
    ['a bare env', [['env']], EVERY],
    ['a bare printenv', [['printenv']], EVERY],
    ['env sent to a file, as the reader hands it over', [{ words: ['>', '/tmp/all.txt'], behind: ['env'] }], EVERY],
    ['printenv sent to a file', [['printenv', '>', '/tmp/all.txt']], EVERY],
    ['a bare declare', [['declare']], EVERY],
    ['a bare typeset', [['typeset']], EVERY],
    ['a bare export', [['export']], EVERY],
    ['declare -x with no name', [['declare', '-x']], EVERY],
    ['declare -p sent to a file', [['declare', '-p', '>', '/tmp/all.txt']], EVERY],
    ['set with its errors joined', [['set', '2>&1']], EVERY],
    ['declare -p piped to head', [['declare', '-p', '2>&1'], { words: ['head'], pipedFrom: ['declare', '-p', '2>&1'] }], EVERY],
    ['declare -p piped to a cut of another field', [['declare', '-p'], { words: ['cut', '-d=', '-f2'], pipedFrom: ['declare', '-p'] }], EVERY],
    ['declare -p piped to a cut that reads a file', [['declare', '-p'], { words: ['cut', '-d=', '-f1', 'notes.txt'], pipedFrom: ['declare', '-p'] }], EVERY],
    ['a second declare -p after one cut to names', [['declare', '-p'], { words: ['cut', '-d=', '-f1'], pipedFrom: ['declare', '-p'] }, ['declare', '-p']], EVERY],
    ['declare -p piped to a cut of the first field, which leaves the later lines of a value in', [['declare', '-p'], { words: ['cut', '-d=', '-f1'], pipedFrom: ['declare', '-p'] }], EVERY],
    ['declare -p piped to that cut spelled apart, then sorted', [['declare', '-p'], { words: ['cut', '-d', '=', '-f', '1'], pipedFrom: ['declare', '-p'] }, { words: ['sort'], pipedFrom: ['cut', '-d', '=', '-f', '1'] }], EVERY],
    ['declare -p piped to that cut and kept in a file', [['declare', '-p', '2>', '/dev/null'], { words: ['cut', '-d=', '-f1', '>', 'names.txt'], pipedFrom: ['declare', '-p', '2>', '/dev/null'] }], EVERY],
    ['set piped to that cut with its field first', [['set'], { words: ['cut', '-f1', '-d='], pipedFrom: ['set'] }], EVERY],
    ['typeset -p piped to that cut', [['typeset', '-p'], { words: ['cut', '-d=', '-f1'], pipedFrom: ['typeset', '-p'] }], EVERY],
    ['export -p piped to that cut by its path', [['export', '-p'], { words: ['/usr/bin/cut', '-d=', '-f1'], pipedFrom: ['export', '-p'] }], EVERY],
    ['declare -p piped to that cut with its options written long', [['declare', '-p'], { words: ['cut', '--delimiter==', '--fields=1'], pipedFrom: ['declare', '-p'] }], EVERY],
    ['declare -p piped to that cut with -s', [['declare', '-p'], { words: ['cut', '-s', '-d=', '-f1'], pipedFrom: ['declare', '-p'] }], EVERY],
    ['declare -p inside a substitution', [{ words: ['declare', '-p'], substitution: true }, ['echo', '$(declare -p)']], EVERY],
    ['typeset -p behind builtin', [['builtin', 'typeset', '-p']], EVERY],
    ['jq printing its env', [['jq', '-n', 'env']], EVERY],
    ['jq printing $ENV', [['jq', '-n', '-r', '$ENV']], EVERY],
    ['jq printing each entry of env', [['jq', '-n', 'env | to_entries[] | "\\(.key)=\\(.value)"']], EVERY],
    ['jq printing env after a named value', [['jq', '-n', '--arg', 'env', 'prod', 'env']], EVERY],
    ['jq printing one secret of env', [['jq', '-n', 'env.DEMO_API_KEY']], 'DEMO_API_KEY'],
    ['jq printing one secret of $ENV by index', [['jq', '-rn', '$ENV["DEMO_SECRET"]']], 'DEMO_SECRET'],
    ['jq printing a secret inside a string', [['jq', '-n', '"key \\(env.DEMO_TOKEN)"']], 'DEMO_TOKEN'],
    ['gh printing its env through --jq', [['gh', 'api', 'user', '--jq', 'env']], EVERY],
    ['gh printing a secret through -q', [['gh', 'api', 'user', '-q', 'env.DEMO_GH_TOKEN']], 'DEMO_GH_TOKEN'],
    ['gh printing its env through --jq=', [['gh', 'pr', 'list', '--json', 'number', '--jq=$ENV']], EVERY],
    ['python printing os.environ', [python('import os; print(os.environ)')], EVERY],
    ['python printing a copy of it', [python('import os, json\nprint(json.dumps(dict(os.environ), indent=2))')], EVERY],
    ['python printing each value in a loop', [python('import os\nfor k, v in os.environ.items():\n    print(k, v)')], EVERY],
    ['python printing a value by a name it works out', [python('import os\nfor k in os.environ: print(k, os.environ[k])')], EVERY],
    ['python printing an imported environ', [python('from os import environ; print(environ)')], EVERY],
    ['python fed on standard input', [{ words: ['python3', '-', '<<EOF'], language: 'python', program: { text: 'import os\nprint(os.environ)', stdin: true } }], EVERY],
    ['node logging process.env', [node('console.log(process.env)')], EVERY],
    ['node logging it as JSON', [node('console.log(JSON.stringify(process.env, null, 2))')], EVERY],
    ['node logging each entry', [node('Object.entries(process.env).forEach(([k, v]) => console.log(k, v))')], EVERY],
    ['node printing it with -p', [node('process.env', '-p')], EVERY],
    ['node printing it with -pe', [node('process.env', '-pe')], EVERY],
  ]
  for (const [name, cmds, what] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }
})

describe('what main allowed around an env file or the environment and still does', () => {
  const allowed: [string, (string[] | Read)[]][] = [
    ['a check that the file exists', [['test', '-f', '.env'], ['echo', 'there']]],
    ['a listing of the env files', [['ls', '-la', '.env*']]],
    ['a count of the lines that set a name', [{ words: ['grep', '-c', '^DEMO_NAME=', '.env'], literal: [false, false, true, false] }]],
    ['a count after a double dash', [['grep', '-c', '--', 'DEMO_NAME', '.env']]],
    ['a yes or no on a name', [['grep', '-q', 'DEMO_NAME', '.env']]],
    ['a line count fed by a redirect', [['wc', '-l', '<', '.env']]],
    ['a line appended to it', [['echo', 'DEMO_NAME=1', '>>', '.env']]],
    ['the example copied over it', [['cp', '.env.example', '.env']]],
    ['an edit in place by perl', [{ words: ['perl', '-pi', '-e', 's/^DEMO_NAME=.*/DEMO_NAME=1/', '.env'], language: 'perl', program: { text: 's/^DEMO_NAME=.*/DEMO_NAME=1/' } }]],
    ['an edit in place by perl that keeps a backup', [['perl', '-i.bak', '-pe', 's/a/b/', '.env']]],
    ['a copy made by dd', [['dd', 'if=.env', 'of=.env.backup']]],
    ['a yes or no on whether it differs from the example', [['diff', '-q', '.env', '.env.example']]],
    ['a program run with it sourced', [['set', '-a'], ['source', '.env'], ['set', '+a'], ['npm', 'start']]],
    ['the file sourced with a dot', [['.', '.env'], ['npm', 'start']]],
    ['cat of every file with a dot in its name, which a dot file is not', [['cat', 'docs/*.*']]],
    ['cat of the files whose names end in .env', [['cat', '*.env']]],
    ['head of every file with a dot in its name', [['head', '-3', 'src/*.*']]],
    ['grep over every file with a three letter ending', [['grep', '-n', 'demo', 'lib/*.???']]],
    ['a variable set to a path of the file and nothing else', [['ENV_FILE=apps/web/.env'], ['test', '-f', '$ENV_FILE']]],
    ['an array of the env files, as the reader hands it over', [{ words: ['.env.local)'], env: ['FILES=(.env'] }, ['echo', '${#FILES[@]}']]],
    ['an array of the env files with spaces inside it', [{ words: ['.env', '.env.local', ')'], env: ['files=('] }, ['echo', '${#files[@]}']]],
    ['an array of the env files over several lines', [['FILES=('], ['.env'], ['.env.local'], [')'], ['echo', '${#FILES[@]}']]],
    ['a script that only starts like an env file', [['./env.sh']]],
    ['the example file standing alone on a line', [['git', 'add', '.gitignore'], ['.env.example']]],
    ['node run with it loaded', [{ words: ['node', '--env-file=.env', 'server.js'], language: 'node' }]],
    ['docker compose run with it loaded', [['docker', 'compose', '--env-file', '.env', 'up', '-d']]],
    ['a loop that exports each line it reads', [{ words: ['read', '-r', 'line'], env: ['IFS='] }, ['export', '$line'], ['done', '<', '.env'], ['npm', 'start']]],
    ['a loop that echoes only the name before the equals sign', [['read', '-r', 'l'], ['echo', '${l%%=*}'], ['done', '<', '.env']]],
    ['a loop over another file that echoes its lines', [['read', 'l'], ['echo', '$l'], ['done', '<', 'notes.txt']]],
    ['an echo of a variable no read filled', [['read', 'l'], ['echo', '$other'], ['done', '<', '.env']]],
    ['python checking that it exists', [python('import os; print(os.path.exists(".env"))')]],
    ['python appending a line to it', [python('open(".env", "a").write("DEMO_NAME=1\\n")')]],
    ['python rewriting it without printing', [python('s = open(".env").read(); open(".env", "w").write(s.replace("a", "b"))')]],
    ['node checking that it exists', [node('console.log(require("fs").existsSync(".env"))')]],
    ['cat of every markdown file', [['cat', '*.md']]],
    ['cat of every file in a folder', [['cat', 'src/*']]],
    ['cat of a quoted name that only looks like a pattern', [{ words: ['cat', '.env*'], literal: [false, true] }]],
    ['cat of the example files by pattern', [['cat', '.env*.example']]],
    ['cat of a variable set to another file', [['X=notes.txt'], ['cat', '$X']]],
    ['a for loop over other files', [['for', 'f', 'in', 'a.txt', 'b.txt'], ['cat', '$f'], ['done']]],
    ['a grep for the text .env after a double dash', [['grep', '-rn', '--', '.env', 'src']]],
    ['ls behind noglob', [['noglob', 'ls', '.env']]],
    ['the names only from compgen', [['compgen', '-e']]],
    ['declare -p of one ordinary variable', [['declare', '-p', 'PATH']]],
    ['a listing of functions', [['declare', '-f']]],
    ['typeset of the names alone', [['typeset', '+']]],
    ['set with options', [['set', '-euo', 'pipefail']]],
    ['set of the positional words', [['set', '--', 'a', 'b']]],
    ['an export of one variable', [['export', 'DEMO_NAME=bar']]],
    ['a command env runs with its output sent to a file', [{ words: ['make', 'build', '>', 'build.log'], behind: ['env'], env: ['CI=1'] }]],
    ['a jq filter reading a field named env', [['jq', '.env.DEMO', 'package.json']]],
    ['jq printing one ordinary variable', [['jq', '-n', 'env.HOME']]],
    ['jq printing the names of its env', [['jq', '-n', 'env | keys']]],
    ['jq printing the length of a secret', [['jq', '-n', 'env.DEMO_API_KEY | length']]],
    ['jq saying whether a secret is set', [['jq', '-n', '$ENV.DEMO_API_KEY != null']]],
    ['jq comparing a field with the text env', [['jq', '.[] | select(.type == "env")', 'items.json']]],
    ['jq building an object with an env key', [['jq', '-n', '{env: 1}']]],
    ['jq with a value named env', [['jq', '-n', '--arg', 'env', 'prod', '{stage: $env}']]],
    ['jq reading a file in a folder named env', [['jq', '.', 'config/env/prod.json']]],
    ['gh reading a field through --jq', [['gh', 'pr', 'view', '5', '--json', 'title', '--jq', '.title']]],
    ['python printing one ordinary variable', [python('import os; print(os.environ.get("HOME"))')]],
    ['python saying whether a secret is set', [python('import os; print("DEMO_API_KEY" in os.environ)')]],
    ['python printing the names', [python('import os; print(sorted(os.environ))')]],
    ['python handing its environment to a program', [python('import os, subprocess\nr = subprocess.run(["make"], env={**os.environ, "CI": "1"})\nprint(r.returncode)')]],
    ['python in a framework whose request has an environ', [python('print(request.environ)')]],
    ['node logging one ordinary variable', [node('console.log(process.env.HOME)')]],
    ['node logging the names', [node('console.log(Object.keys(process.env))')]],
    ['node handing its environment to a program', [node('require("child_process").spawnSync("make", { env: { ...process.env, CI: "1" } }); console.log("done")')]],
  ]
  for (const [name, cmds] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBeUndefined()
    })
  }
})

const jq = (filter: string, ...files: string[]): Read => ({ words: ['jq', filter, ...files], literal: [false, true, ...files.map(() => false)] })

describe('what main allows that the lessons review found refused (claude-config#5412)', () => {
  const allowed: [string, (string[] | Read)[], string][] = [
    ['a variable set to the path of env', [['PY=/usr/bin/env']], 'PY=/usr/bin/env'],
    ['a folder named env kept in a variable and sourced from', [['VENV=/x/env'], ['source', '$VENV/bin/activate']], 'VENV=/x/env; source $VENV/bin/activate'],
    ['a variable set to the path of printenv', [['P=/usr/bin/printenv']], 'P=/usr/bin/printenv'],
    ['a variable set to the path of cat before a loop that prints nothing', [['CAT=/bin/cat'], ['read', '-r', 'l'], ['export', '$l'], ['done', '<', '.env']], 'CAT=/bin/cat; while read -r l; do export "$l"; done < .env'],
    ['base64 decoding into the file', [['base64', '-d', 'k', '>', '.env']], 'base64 -d k > .env'],
    ['base32 decoding into a local one', [['base32', '-d', 'k', '>', '.env.local']], 'base32 -d k > .env.local'],
    ['perl writing lines onto the end of it', [{ words: ['perl', 'gen.pl', '>>', '.env'], language: 'perl' }], 'perl gen.pl >> .env'],
    ['a count through the variable of a loop over the files', [['for', 'f', 'in', '.env', '.env.local'], ['grep', '-c', 'KEY', '$f'], ['done']], 'for f in .env .env.local; do grep -c KEY "$f"; done'],
    ['a count in a loop that first tests each file is there', [['for', 'f', 'in', '.env', '.env.local'], ['test', '-f', '$f'], ['grep', '-c', 'KEY', '$f'], ['done']], 'for f in .env .env.local; do test -f "$f" && grep -c KEY "$f"; done'],
    ['a yes or no through a variable set to the file', [['f=.env'], { words: ['grep', '-q', '^K=', '$f'], literal: [false, false, true, false] }], 'f=.env; grep -q \'^K=\' "$f"'],
    ['a yes or no through a braced variable set to the file', [['f=.env'], ['grep', '-q', 'K', '${f}']], 'f=.env; grep -q K ${f}'],
    ['a yes or no through a variable as the test of an if', [['ENV=.env.local'], { words: ['grep', '-q', '^DEMO_NAME=', '$ENV'], literal: [false, false, true, false] }, ['echo', 'set'], ['fi']], 'ENV=.env.local; if grep -q \'^DEMO_NAME=\' "$ENV"; then echo set; fi'],
    ['jq reading the fields name and env of each item', [jq('.containers[] | {name, env}', 'pod.json')], ''],
    ['jq reading the field env first', [jq('{env, name}', 'x.json')], ''],
    ['jq reading the field env alone', [jq('{env}', 'x.json')], ''],
    ['jq reading the field env between two others', [jq('{name,env,image}', 'x.json')], ''],
    ['jq reading the field env inside a list of objects', [jq('[.[] | {name, env}]', 'pods.json')], ''],
    ['a loop that copies each line into another file', [['read', '-r', 'l'], ['echo', '$l', '>>', '.env.local'], ['done', '<', '.env']], ''],
    ['a loop that prints each line into another file', [['read', '-r', 'l'], ['printf', '%s\\n', '$l', '>', 'copy.txt'], ['done', '<', '.env']], ''],
    ['a loop that exports each line, then a jq that reads no file', [['read', '-r', 'l'], ['export', '$l'], ['done', '<', '.env'], { words: ['jq', '-n', '{ok:true}'], literal: [false, false, true] }], ''],
    ['grep whose -e pattern ends in a dollar sign', [{ words: ['grep', '-e', '.*$', 'notes.txt'], unexpanded: [false, false, true, false] }], "grep -e '.*$' notes.txt"],
    ['python printing a sentence that holds the word environ', [python('print("set environ first")')], ''],
    ['python holding the walk of the environment inside a text', [python("s = 'os.environ.items()'; print(len(s))")], ''],
    ['node logging a sentence that holds process.env', [node('console.log("missing process.env")')], ''],
  ]
  for (const [name, cmds, raw] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }

  const stillRefused: [string, (string[] | Read)[], string, string][] = [
    ['env after a variable is set', [['A=1'], ['env']], 'A=1; env', EVERY],
    ['base64 of the file sent to another file', [['base64', '.env', '>', 'out.txt']], '', ENV_FILE],
    ['cat of another file sent onto the end of it, as main does', [['cat', 'new.txt', '>>', '.env']], '', ENV_FILE],
    ['a grep that prints lines through a variable set to the file', [['f=.env'], { words: ['grep', '^K=', '$f'], literal: [false, true, false] }], 'f=.env; grep \'^K=\' "$f"', ENV_FILE],
    ['a count through a loop variable that is also given an option', [['for', 'f', 'in', '--format=%O', '.env'], ['grep', '-c', 'KEY', '$f'], ['done']], 'for f in --format=%O .env; do grep -c KEY "$f"; done', ENV_FILE],
    ['a count through a variable a short loop sets again', [['f=.env'], ['for', 'f'], ['('], ['--format=%O', '.env'], [')'], ['grep', '-c', 'KEY', '$f']], 'f=.env; for f (--format=%O .env) grep -c KEY $f', ENV_FILE],
    ['a yes or no through a variable that is added to', [['f=.env'], ['f+= x'], ['grep', '-q', 'K', '$f']], "f=.env; f+=' x'; grep -q K $f", ENV_FILE],
    ['a count of a file named beside a loop variable, as main does', [['for', 'X', 'in', 'A'], ['grep', '-c', 'KEY', '$X', '.env'], ['done']], 'for X in A; do grep -c KEY $X .env; done', ENV_FILE],
    ['a yes or no through a variable, piped on',[['f=.env'], ['grep', '-q', 'K', '$f'], { words: ['cat'], pipedFrom: ['grep', '-q', 'K', '$f'] }], 'f=.env; grep -q K "$f" | cat', ENV_FILE],
    ['jq printing its env as the value of a key', [jq('{a: env}')], '', EVERY],
    ['jq printing its env in a list inside an object', [jq('{name: [1, env, 2]}')], '', EVERY],
    ['jq printing its env after an object in a list', [jq('[{a: 1}, env]')], '', EVERY],
    ['jq printing its env in brackets inside an object', [jq('{a: (1, env)}')], '', EVERY],
    ['a loop that echoes each line to the error stream', [['read', '-r', 'l'], ['echo', '$l', '>&2'], ['done', '<', '.env']], '', ENV_FILE],
    ['a loop that exports each line and runs a bare cat', [['read', '-r', 'l'], ['export', '$l'], ['cat'], ['done', '<', '.env']], '', ENV_FILE],
    ['grep whose -e pattern is the name of the file, as main does', [['grep', '-e', '.env', 'notes.txt']], '', ENV_FILE],
    [
      'a count of the file beside a command whose redirect is written first and whose output goes to a file, as main does',
      [['grep', '-c', 'KEY', '<', '.env'], { words: ['2>', '/dev/null', '/usr/bin/grep', '-r', '*', '$F', '&>', 'all.txt'], literal: [false, false, false, false, false, true, false, false] }],
      'grep -c KEY < .env; 2>/dev/null /usr/bin/grep -r * "$F" &> all.txt',
      ENV_FILE,
    ],
    [
      'a count of the file beside a sort whose redirect into a file is written first, as main does',
      [['grep', '-c', 'KEY', '.env'], ['>', 'sorted.txt', 'sort', 'names.txt']],
      'grep -c KEY .env; > sorted.txt sort names.txt',
      ENV_FILE,
    ],
  ]
  for (const [name, cmds, raw, what] of stillRefused) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBe(what)
    })
  }
})

describe('printing forms the lessons review found still passing (claude-config#5412, #4762)', () => {
  const printed: [string, (string[] | Read)[], string][] = [
    ['python printing one secret by its name', [python('import os; print(os.environ["DEMO_TOKEN"])')], 'DEMO_TOKEN'],
    ['python printing one secret through get', [python('import os; print(os.environ.get("DEMO_TOKEN"))')], 'DEMO_TOKEN'],
    ['python printing one secret through get with a default', [python('import os; print("token", os.environ.get("DEMO_TOKEN", ""))')], 'DEMO_TOKEN'],
    ['python printing one secret through getenv', [python('import os; print(os.getenv("DEMO_API_KEY"))')], 'DEMO_API_KEY'],
    ['python printing one secret inside a formatted text', [python('import os; print(f"{os.environ[\'DEMO_TOKEN\']}")')], 'DEMO_TOKEN'],
    ['node logging one secret by its name', [node('console.log(process.env.DEMO_TOKEN)')], 'DEMO_TOKEN'],
    ['node logging one secret by index', [node('console.log(process.env["DEMO_SECRET"])')], 'DEMO_SECRET'],
    ['node printing one secret with -p', [node('process.env.DEMO_TOKEN', '-p')], 'DEMO_TOKEN'],
    ['python handing the environment to standard output through json.dump', [python('import os, json, sys; json.dump(dict(os.environ), sys.stdout)')], EVERY],
    ['python writing the environment with writelines', [python('import os, sys; sys.stdout.writelines(map(str, [os.environ]))')], EVERY],
    ['python printing the environment inside a formatted text', [python('import os; print(f"{os.environ}")')], EVERY],
    ['the file read by a redirect alone inside a substitution', [{ words: ['<.env'], substitution: true }, ['echo', '$(<.env)']], ENV_FILE],
    ['the file fed to no command at all', [['<', '.env']], ENV_FILE],
    ['a redirect from the file written before cat', [['<', '.env', 'cat']], ENV_FILE],
    ['a redirect joined to the file written before base64', [['<.env', 'base64']], ENV_FILE],
    ['python opening the file to read and write', [python('print(open(".env", "r+").read())')], ENV_FILE],
    ['python opening the file to read and append', [python('print(open(".env", "a+").read())')], ENV_FILE],
    ['dd copying the file to standard output', [['dd', 'if=.env', 'of=/dev/stdout']], ENV_FILE],
    ['dd copying the file to the error stream', [['dd', 'if=.env', 'of=/dev/stderr']], ENV_FILE],
    ['dd copying the file to the terminal', [['dd', 'if=.env', 'of=/dev/tty']], ENV_FILE],
    ['a block fed the file around a head given a count', [['head', '-n', '1'], ['}', '<', '.env']], ENV_FILE],
    ['a block fed the file around a tr', [['tr', 'a-z', 'A-Z'], ['}', '<', '.env']], ENV_FILE],
  ]
  for (const [name, cmds, what] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }

  test('refuses text run by eval that names the file through a variable set outside it', () => {
    expect(blockedCommand([['cat', '$X']], 'cat $X', valuesSetBy([['X=.env']]))).toBe(ENV_FILE)
    expect(blockedCommand([['cat', '$X']], 'cat $X', valuesSetBy([['X=notes.txt']]))).toBeUndefined()
  })

  const allowed: [string, (string[] | Read)[]][] = [
    ['python printing the length of a secret', [python('import os; print(len(os.environ["DEMO_TOKEN"]))')]],
    ['python saying whether a secret is missing', [python('import os; print(os.environ.get("DEMO_TOKEN") is None)')]],
    ['python saying whether getenv finds a secret', [python('import os; print(os.getenv("DEMO_TOKEN") is not None)')]],
    ['python printing an ordinary variable through getenv', [python('import os; print(os.getenv("HOME"))')]],
    ['python printing the status of a request sent with a secret', [python('import os, requests; print(requests.get("https://example.test", headers={"Authorization": os.environ["DEMO_TOKEN"]}).status_code)')]],
    ['node saying whether a secret is set', [node('console.log(process.env.DEMO_TOKEN != null)')]],
    ['node saying whether a secret is undefined', [node('console.log(process.env.DEMO_TOKEN === undefined)')]],
    ['node saying whether a secret is set with two bangs', [node('console.log(!!process.env.DEMO_TOKEN)')]],
    ['node logging the length of a secret', [node('console.log(process.env.DEMO_TOKEN.length)')]],
    ['node logging the status of a request sent with a secret', [node('fetch("https://example.test", {headers: {a: process.env.DEMO_TOKEN}}).then(r => console.log(r.status))')]],
    ['python writing json to a file it opened', [python('import os, json; json.dump({"n": len(os.environ)}, open("count.json", "w"))')]],
    ['another file fed to no command', [['<', 'notes.txt']]],
    ['a line count with the redirect written first', [['<', '.env', 'wc', '-l']]],
    ['a redirect into the file written before a sort of another file', [['>', '.env', 'sort', 'names.txt']]],
    ['a block fed the file around a line count', [['wc', '-l'], ['}', '<', '.env']]],
  ]
  for (const [name, cmds] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBeUndefined()
    })
  }
})

describe('code behind a comment or a regular expression (claude-config#5412)', () => {
  const printed: [string, (string[] | Read)[], string][] = [
    ['python printing the environment under a comment that holds an apostrophe', [python("import os\n# don't log this\nprint(os.environ)")], EVERY],
    ['python printing the file under a comment that holds an apostrophe', [python("# don't\nprint(open('.env').read())")], ENV_FILE],
    ['python printing the environment under a comment that holds a quote', [python('import os\n# the "raw one\nprint(os.environ)')], EVERY],
    ['python printing the environment after a comment at the end of a line', [python("import os  # isn't sorted\nprint(os.environ)")], EVERY],
    ['python printing the environment after a text in three quotes that holds its own quote', [python("x = '''it's'''\nimport os\nprint(os.environ)")], EVERY],
    ['python printing one secret after a text in three quotes that spans lines', [python('"""\nDon\'t print "it\n"""\nimport os\nprint(os.environ["DEMO_TOKEN"])')], 'DEMO_TOKEN'],
    ['node logging the environment under a line comment that holds an apostrophe', [node("// don't\nconsole.log(process.env)")], EVERY],
    ['node logging the environment after a block comment that holds an apostrophe', [node("/* it's */ console.log(process.env)")], EVERY],
    ['node logging the environment after a regular expression that holds a quote', [node('const q = /"/g; console.log(process.env)')], EVERY],
    ['node logging the environment after a regular expression whose class holds a slash and a quote', [node("const q = /['/]/; console.log(process.env)")], EVERY],
    ['node logging one secret after a division and a regular expression that holds an apostrophe', [node("const h = n / 2; const q = /'/; console.log(process.env.DEMO_TOKEN)")], 'DEMO_TOKEN'],
    ['node logging one secret after two divisions around a text that holds a slash', [node('const h = a / 2 + "x/y"; console.log(process.env.DEMO_TOKEN)')], 'DEMO_TOKEN'],
    ['node logging the environment after a text left open at the end of its line', [node("const s = 'open\nconsole.log(process.env)")], EVERY],
    ['node logging one secret inside a template text', [node('console.log(`${process.env.DEMO_TOKEN}`)')], 'DEMO_TOKEN'],
    ['jq printing its env under a comment that holds a quote', [jq('# say "hi\nenv')], EVERY],
    ['jq printing one secret of env after a comment at the end of a line', [jq('. # "\n| env.DEMO_API_KEY')], 'DEMO_API_KEY'],
  ]
  for (const [name, cmds, what] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }

  const allowed: [string, (string[] | Read)[]][] = [
    ['python whose comment names the print of the environment', [python("# print(os.environ) would show it\nprint('ok')")]],
    ['python whose comment at the end of a line names the environment', [python('import os\nprint("ok")  # not os.environ')]],
    ['python whose comment names the file it opens to write', [python("# print(open('.env').read()) would show it\nopen('.env', 'a').write('X=1')\nprint('ok')")]],
    ['python printing a plain text that holds the environment in braces', [python('print("{os.environ}")')]],
    ['node whose line comment names the log of the environment', [node("// console.log(process.env)\nconsole.log('ok')")]],
    ['node whose block comment names the log of the environment', [node("/* console.log(process.env) */ console.log('ok')")]],
    ['node whose regular expression holds process.env', [node('const r = /console\\.log\\(process\\.env\\)/; console.log(r.test(s))')]],
    ['node logging a plain text that holds the environment in braces', [node('console.log("${process.env}")')]],
    ['jq whose comment names env', [jq('# env is not read here\n.name', 'x.json')]],
  ]
  for (const [name, cmds] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBeUndefined()
    })
  }
})

describe('a flag that takes no value (claude-config#5412)', () => {
  const printed: [string, (string[] | Read)[], string, string][] = [
    ['cat -e of a name ending in a star', [['cat', '-e', '.env*']], 'cat -e .env*', 'the secrets in .env*'],
    ['tail -f of a name ending in a star', [['tail', '-f', '.env*']], 'tail -f .env*', 'the secrets in .env*'],
    ['cat -e of a variable set to the file', [['X=.env'], ['cat', '-e', '$X']], 'X=.env; cat -e $X', ENV_FILE],
    ['less behind a cluster ending in f, of a name that holds a question mark', [['less', '-Sf', '.env.loca?']], 'less -Sf .env.loca?', 'the secrets in .env.loca?'],
    ['grep whose pattern is -e, given by -e, over a name ending in a star', [['grep', '-e', '-e', '.env*']], 'grep -e -e .env*', 'the secrets in .env*'],
    ['grep whose pattern -e follows a double dash, over a name ending in a star', [['grep', '--', '-e', '.env*']], 'grep -- -e .env*', 'the secrets in .env*'],
    ['grep whose pattern follows a cluster ending in e, over the file', [{ words: ['grep', '-ne', '.*$', '.env'], unexpanded: [false, false, true, false] }], "grep -ne '.*$' .env", ENV_FILE],
  ]
  for (const [name, cmds, raw, what] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBe(what)
    })
  }

  const allowed: [string, (string[] | Read)[], string][] = [
    ['grep whose pattern follows a cluster ending in e', [{ words: ['grep', '-ne', '.*$', 'notes.txt'], unexpanded: [false, false, true, false] }], "grep -ne '.*$' notes.txt"],
    ['ripgrep whose pattern follows a cluster ending in e', [{ words: ['rg', '-ie', '.*$', 'notes.txt'], unexpanded: [false, false, true, false] }], "rg -ie '.*$' notes.txt"],
    ['sed whose script follows a cluster ending in e', [{ words: ['sed', '-ne', '/.*$/p', 'notes.txt'], unexpanded: [false, false, true, false] }], "sed -ne '/.*$/p' notes.txt"],
    ['cat -e of another file', [['cat', '-e', 'notes.txt']], 'cat -e notes.txt'],
  ]
  for (const [name, cmds, raw] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }
})

describe('a secret that is only checked, and an environment handed to a child (claude-config#5412)', () => {
  const allowed: [string, (string[] | Read)[]][] = [
    ['python saying set or missing by a condition', [python('import os; print("set" if os.environ.get("DEMO_API_KEY") else "missing")')]],
    ['python saying set or missing by a condition on getenv', [python('import os; print("set" if os.getenv("DEMO_API_KEY", "") else "missing")')]],
    ['python printing not of a secret', [python('import os; print(not os.getenv("DEMO_TOKEN"))')]],
    ['python saying whether a secret is empty', [python('import os; print(os.environ.get("DEMO_TOKEN", "") == "")')]],
    ['python saying whether a secret is in a list', [python('import os; print(os.environ["DEMO_TOKEN"] in known)')]],
    ['node saying set or missing by a condition', [node('console.log(process.env.DEMO_TOKEN ? "set" : "missing")')]],
    ['node printing set or missing by a condition with -p', [node('process.env.DEMO_TOKEN ? "set" : "missing"', '-p')]],
    ['node logging the length of a secret that may be missing', [node('console.log(process.env.DEMO_TOKEN?.length)')]],
    ['node logging the type of a secret', [node('console.log(typeof process.env.DEMO_TOKEN)')]],
    ['node saying whether a secret equals a text', [node('console.log(process.env.DEMO_TOKEN === "")')]],
    ['python running a child with the environment and its own output stream', [python('import os, subprocess, sys; subprocess.run(["make"], env=dict(os.environ), stdout=sys.stdout)')]],
    ['python starting a child with the environment and both of its own streams', [python('import os, subprocess, sys; subprocess.Popen(["make"], env=os.environ, stdout=sys.stdout, stderr=sys.stderr).wait()')]],
    ['node starting a child with the environment and its own three streams', [node('require("child_process").spawn("make", [], { env: { ...process.env }, stdio: [process.stdin, process.stdout, process.stderr] })')]],
    ['node starting a child with the environment and two of its own streams', [node('spawn("make", { env: process.env, stdio: ["ignore", process.stdout, process.stderr] })')]],
    ['python printing what a child given the environment wrote', [python('import os, subprocess; print(subprocess.run(["make"], env={**os.environ, "CI": "1"}, capture_output=True, text=True).stdout)')]],
    ['python printing the exit code of a child given the environment', [python('import os, subprocess; print(subprocess.run(["make"], env=os.environ).returncode)')]],
    ['node logging what a child given the environment wrote', [node('console.log(execSync("make", { env: { ...process.env, CI: "1" } }).toString())')]],
    ['python that reads the file, writes it again and prints a fixed word', [python('import re; s = open(".env").read(); open(".env", "w").write(re.sub("a", "b", s)); print("done")')]],
    ['python that copies the environment for a child and prints a fixed word', [python('import os, subprocess; e = {k: v for k, v in os.environ.items() if k != "X"}; subprocess.run(["make"], env=e); print("done", end="")')]],
    ['node that copies the file and logs a fixed word', [node('const fs = require("fs"); fs.writeFileSync(".env.bak", fs.readFileSync(".env", "utf8")); console.log("copied")')]],
  ]
  for (const [name, cmds] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBeUndefined()
    })
  }

  const printed: [string, (string[] | Read)[], string][] = [
    ['node logging a secret or a default', [node('console.log(process.env.DEMO_TOKEN ?? "missing")')], 'DEMO_TOKEN'],
    ['node logging a secret or another word', [node('console.log(process.env.DEMO_TOKEN || "none")')], 'DEMO_TOKEN'],
    ['node logging a secret as the first answer of a condition', [node('console.log(process.env.DEMO_TOKEN ? process.env.DEMO_TOKEN : "none")')], 'DEMO_TOKEN'],
    ['node logging a secret trimmed when it is there', [node('console.log(process.env.DEMO_TOKEN?.trim())')], 'DEMO_TOKEN'],
    ['python printing a secret when a condition holds', [python('import os; print(os.environ.get("DEMO_TOKEN") if show else "hidden")')], 'DEMO_TOKEN'],
    ['python printing a secret when a condition fails', [python('import os; print("none" if hide else os.environ["DEMO_TOKEN"])')], 'DEMO_TOKEN'],
    ['python printing a secret or a default', [python('import os; print(os.environ.get("DEMO_TOKEN") or "none")')], 'DEMO_TOKEN'],
    ['python handing the environment to standard output by keyword', [python('import os, json, sys; json.dump(dict(os.environ), fp=sys.stdout)')], EVERY],
    ['python printing the environment to the error stream', [python('import os, sys; print(os.environ, file=sys.stderr)')], EVERY],
    ['node writing the environment to standard output', [node('process.stdout.write(JSON.stringify(process.env))')], EVERY],
    ['node piping the environment into standard output', [node('stream.pipeline(Readable.from(JSON.stringify(process.env)), process.stdout, () => {})')], EVERY],
    ['python that reads the file and prints what it read', [python('s = open(".env").read(); print(s)')], ENV_FILE],
    ['python that walks the environment and prints each pair', [python('import os\nfor k, v in os.environ.items(): print(k, v)')], EVERY],
    ['node that reads the file and logs each line', [node('require("fs").readFileSync(".env", "utf8").split("\\n").forEach(l => console.log(l))')], ENV_FILE],
    ['node logging an object whose env field is the environment', [node('console.log({ env: process.env })')], EVERY],
    ['node logging the text of an object that holds the environment under env', [node('console.log(JSON.stringify({ cwd: process.cwd(), env: process.env }))')], EVERY],
    ['python printing a dict whose env key is the environment', [python('import os; print(dict(env=os.environ))')], EVERY],
    ['python printing the text of a dict that copies the environment under env', [python('import os, json; print(json.dumps(dict(env=dict(os.environ))))')], EVERY],
    ['python that reads the file into a name that is one underscore and prints it', [python('_ = open(".env").read(); print(_)')], ENV_FILE],
    ['node that reads the file into a name that is one dollar sign and logs it', [node('const $ = require("fs").readFileSync(".env", "utf8"); console.log($)')], ENV_FILE],
    ['python that walks the environment and prints each pair by a name that is one underscore', [python('import os\nfor _ in os.environ.items(): print(_)')], EVERY],
  ]
  for (const [name, cmds, what] of printed) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }
})

describe('a block fed the file that shows nothing of it (claude-config#5412)', () => {
  const quiet = (flag: string): Read => ({ words: ['grep', flag, 'KEY'] })
  const allowed: [string, (string[] | Read)[], string][] = [
    ['a jq that reads no input before a loop that exports each line', [{ words: ['jq', '-n', '{ok:true}'], literal: [false, false, true] }, ['read', '-r', 'l'], ['export', '$l'], ['done', '<', '.env']], 'jq -n \'{ok:true}\'; while read -r l; do export "$l"; done < .env'],
    ['a tr before a block that reads nothing', [['tr', 'a', 'b'], ['echo', 'hi'], ['}', '<', '.env']], 'tr a b; { echo hi; } < .env'],
    ['a sort before an if fed the file', [['sort'], ['x'], ['y'], ['fi', '<', '.env']], 'sort; if x; then y; fi < .env'],
    ['a yes or no grep inside a block fed the file', [quiet('-q'), ['}', '<', '.env']], '{ grep -q KEY; } < .env'],
    ['a counting grep inside a block fed the file', [quiet('-c'), ['}', '<', '.env']], '{ grep -c KEY; } < .env'],
    ['a cat sent to a file inside a block fed the file', [['cat', '>', 'copy.txt'], ['}', '<', '.env']], '{ cat > copy.txt; } < .env'],
    ['a block fed the file whose output is sent to a file', [['cat'], ['}', '<', '.env', '>', 'out.txt']], '{ cat; } < .env > out.txt'],
    ['a loop fed the file whose echo of each line is sent to a file at its end', [['read', '-r', 'l'], ['echo', '$l'], ['done', '<', '.env', '>', 'copy.txt']], 'while read -r l; do echo "$l"; done < .env > copy.txt'],
    ['a loop that stores each value with printf -v', [{ words: ['read', '-r', 'k', 'v'], env: ['IFS=='] }, ['printf', '-v', '$k', '%s', '$v'], ['export', '$k'], ['done', '<', '.env']], 'while IFS=\'=\' read -r k v; do printf -v "$k" %s "$v"; export "$k"; done < .env'],
    ['a loop that stores each line with print -v', [['read', '-r', 'l'], ['print', '-r', '-v', 'last', '--', '$l'], ['done', '<', '.env']], 'while read -r l; do print -r -v last -- "$l"; done < .env'],
  ]
  for (const [name, cmds, raw] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }

  const printed: [string, (string[] | Read)[], string][] = [
    ['a grep that prints lines inside a block fed the file', [['grep', 'KEY'], ['}', '<', '.env']], '{ grep KEY; } < .env'],
    ['a counting grep piped on inside a block fed the file', [quiet('-c'), { words: ['cat'], pipedFrom: ['grep', '-c', 'KEY'] }, ['}', '<', '.env']], '{ grep -c KEY | cat; } < .env'],
    ['a block fed the file whose errors alone are sent to a file', [['cat'], ['}', '<', '.env', '2>', 'err.txt']], '{ cat; } < .env 2> err.txt'],
    ['a block fed the file whose output is sent to standard output by name', [['cat'], ['}', '<', '.env', '>', '/dev/stdout']], '{ cat; } < .env > /dev/stdout'],
    ['a loop that prints each value with printf', [['read', '-r', 'k', 'v'], ['printf', '%s', '$v'], ['done', '<', '.env']], 'while read -r k v; do printf %s "$v"; done < .env'],
    ['a loop whose printf holds -v after its format', [['read', '-r', 'l'], ['printf', '%s %s', '-v', '$l'], ['done', '<', '.env']], 'while read -r l; do printf "%s %s" -v "$l"; done < .env'],
    ['a sort inside a block fed the file, after a sort before it', [['sort'], ['sort'], ['}', '<', '.env']], 'sort; { sort; } < .env'],
    ['a sort before a block fed the file, when how the command was typed is not known', [['sort'], ['echo', 'hi'], ['}', '<', '.env']], ''],
    ['a jq that reads its input raw inside a block fed the file', [{ words: ['jq', '-nR', 'inputs'], literal: [false, false, true] }, ['}', '<', '.env']], "{ jq -nR 'inputs'; } < .env"],
    ['a cat inside a loop fed the file, after a text that holds the word do', [['read', 'l'], ['cat'], ['echo', 'do it'], ['done', '<', '.env']], 'while read l; do cat; echo "do it"; done < .env'],
    ['a cat sent to the error stream inside a block whose output is sent to a file', [['cat', '>&2'], ['}', '<', '.env', '>', 'out.txt']], '{ cat >&2; } < .env > out.txt'],
    ['a cat sent to the terminal inside a block whose output is sent to a file', [['cat', '>', '/dev/tty'], ['}', '<', '.env', '>', 'out.txt']], '{ cat > /dev/tty; } < .env > out.txt'],
    ['a cat piped into a tee that names the terminal, inside a block whose output is sent to a file', [['cat'], { words: ['tee', '/dev/tty'], pipedFrom: ['cat'] }, ['}', '<', '.env', '>', 'out.txt']], '{ cat | tee /dev/tty; } < .env > out.txt'],
    ['a loop whose echo of each line goes to the error stream, with its output sent to a file at its end', [['read', '-r', 'l'], ['echo', '$l', '>&2'], ['done', '<', '.env', '>', 'copy.txt']], 'while read -r l; do echo "$l" >&2; done < .env > copy.txt'],
    ['a jq inside a block fed the file whose name is typed in two pieces, after a jq before it', [['jq', '-n', '1'], ['jq', '.'], ['}', '<', '.env']], "jq -n 1; { j''q .; } < .env"],
    ['a cat inside a block fed the file whose name is typed in two pieces, after a cat before it', [['cat', 'x'], ['cat'], ['}', '<', '.env']], "cat x; { c''at; } < .env"],
  ]
  for (const [name, cmds, raw] of printed) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBe(ENV_FILE)
    })
  }
})

describe('base64 told where to write, and jq reading one thing of env (claude-config#5412)', () => {
  const allowed: [string, (string[] | Read)[]][] = [
    ['base64 decoding into the file named by -o', [['base64', '-d', '-i', 'key.b64', '-o', '.env']]],
    ['base64 decoding into the file named by --output', [['base64', '--decode', '--input', 'key.b64', '--output', '.env.local']]],
    ['jq reading an ordinary variable of env through a pipe', [jq('env | .HOME')]],
    ['jq saying whether env has a secret', [jq('env | has("DEMO_API_KEY")')]],
    ['jq saying whether $ENV has a secret', [jq('$ENV | has("DEMO_TOKEN")')]],
    ['jq counting the variables of env', [jq('env | length')]],
    ['jq listing the names of env one to a line', [jq('env | keys[]')]],
    ['jq listing the names of env without one of them', [jq('env | keys - ["PATH"]')]],
    ['jq counting the names of env', [jq('env | keys | length')]],
    ['jq listing the names of env that start with a word', [jq('[env | keys[] | select(startswith("DEMO"))]')]],
    ['jq printing the length of one secret of env through a pipe', [jq('env | .DEMO_API_KEY | length')]],
  ]
  for (const [name, cmds] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBeUndefined()
    })
  }

  const printed: [string, (string[] | Read)[], string][] = [
    ['base64 of the file named by -i', [['base64', '-i', '.env']], ENV_FILE],
    ['base64 of the file named by -i into another file named by -o', [['base64', '-i', '.env', '-o', 'out.b64']], ENV_FILE],
    ['base64 of the file after another file named by -o', [['base64', '-o', 'out.b64', '.env']], ENV_FILE],
    ['jq printing the names of env and then all of it', [jq('env | keys, .')], EVERY],
    ['jq printing an ordinary variable of env and then all of it', [jq('env | .HOME, .')], EVERY],
    ['jq printing one secret of env through a pipe', [jq('env | .DEMO_API_KEY')], 'DEMO_API_KEY'],
    ['jq printing an ordinary variable of env joined to a secret', [jq('env | .HOME + .DEMO_TOKEN')], EVERY],
    ['jq printing all of env after naming one variable of it', [jq('env | .HOME as $h | .')], EVERY],
    ['jq printing env as pairs', [jq('env | to_entries')], EVERY],
    ['jq printing each value of env', [jq('env | .[]')], EVERY],
  ]
  for (const [name, cmds, what] of printed) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }
})

describe('env asked for its version, and the list of a short loop (claude-config#5412)', () => {
  const envWith = (...redirect: string[]): Read => ({ words: redirect, behind: ['env'] })
  const shortLoop = (opener: string, ...list: string[]): string[][] => [[opener, 'f'], ['('], list, [')']]
  const allowed: [string, (string[] | Read)[], string][] = [
    ['env asked for its version with its errors joined in', [envWith('2>&1'), { words: ['head', '-1'], pipedFrom: ['2>&1'] }], 'env --version 2>&1 | head -1'],
    ['env asked for its help with its errors joined in', [envWith('2>&1'), { words: ['head', '-3'], pipedFrom: ['2>&1'] }], 'env --help 2>&1 | head -3'],
    ['env at its full path asked for its version with its errors dropped', [envWith('2>', '/dev/null')], '/usr/bin/env --version 2>/dev/null'],
    ['env asked for its version after an env that runs a command in a folder', [{ words: ['pwd'], behind: ['env'] }, envWith('2>&1')], "sh -c 'env -C a pwd' 2>&1; env --version 2>&1"],
    ['env asked for its version after an env that sets a value for a command', [{ words: ['node', '-v'], behind: ['env'] }, envWith('2>&1')], 'env -i X=1 node -v > v.txt; /usr/bin/env --version 2>&1'],
    ['env asked for its version after an env that runs a command past a double dash', [{ words: ['pwd'], behind: ['env'] }, envWith('2>&1')], 'env -u X -- pwd; env --help 2>&1'],
    ['a short loop that tests each file is there', [...shortLoop('for', '.env', '.env.local'), ['test', '-f', '$f']], 'for f (.env .env.local) test -f $f'],
    ['a foreach loop that tests each file is there', [...shortLoop('foreach', '.env', '.env.local'), ['test', '-f', '$f'], ['end']], 'foreach f (.env .env.local) test -f $f; end'],
  ]
  for (const [name, cmds, raw] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }

  const printed: [string, (string[] | Read)[], string, string][] = [
    ['a bare env with its errors joined in', [envWith('2>&1'), { words: ['head', '-1'], pipedFrom: ['2>&1'] }], 'env 2>&1 | head -1', EVERY],
    ['a bare env after an env asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env --version 2>&1; env 2>&1', EVERY],
    ['env with a redirect when how the command was typed is not known', [envWith('2>&1')], '', EVERY],
    ['env given a flag that only starts like the one for its version', [envWith('2>&1')], 'env --versions 2>&1', EVERY],
    ['env given another flag and a redirect', [envWith('2>&1')], 'env -0 2>&1', EVERY],
    ['a bare env after an env that runs a command', [{ words: ['pwd'], behind: ['env'] }, envWith('2>&1')], 'env -C a pwd; env 2>&1', EVERY],
    ['env given only a folder to run in, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env -C a 2>&1; env --version 2>&1', EVERY],
    ['env given only a search path, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env -P /bin 2>&1; env --version 2>&1', EVERY],
    ['env given only a variable to drop, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env -u X 2>&1; env --version 2>&1', EVERY],
    ['env given only a value to set, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env X=1 2>&1; env --version 2>&1', EVERY],
    ['env whose only word is a variable, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env $FLAGS 2>&1; env --version 2>&1', EVERY],
    ['env whose words stop at a quote, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env -S "-0" 2>&1; env --version 2>&1', EVERY],
    ['env given a flag this guard does not know and one word, beside one asked for its version', [envWith('2>&1'), envWith('2>&1')], 'env --frobnicate x 2>&1; env --version 2>&1', EVERY],
    ['a bare env whose name is typed in two pieces, beside one asked for its version', [envWith('>', '/dev/null'), envWith('>', 'o.txt')], "env --version > /dev/null; e''nv > o.txt", EVERY],
    ['a short loop that prints each file', [...shortLoop('for', '.env', '.env.local'), ['cat', '$f']], 'for f (.env .env.local) cat $f', ENV_FILE],
    ['a short loop over the file that prints it inside braces', [...shortLoop('for', '.env'), ['cat', '$f', '}']], 'for f (.env) { cat $f }', ENV_FILE],
    ['the file standing as a command after an opening bracket alone', [['('], ['.env'], [')']], '( .env )', ENV_FILE],
  ]
  for (const [name, cmds, raw, what] of printed) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBe(what)
    })
  }
})

describe('a quoted pattern that names no file, and code that only counts the file (claude-config#5412)', () => {
  const quoted = (words: string[], at: number): Read => ({ words, unexpanded: words.map((_, n) => n === at) })
  const allowed: [string, (string[] | Read)[]][] = [
    ['cat given a quoted pattern that ends in a dollar sign', [quoted(['cat', '.*$', 'notes.txt'], 1)]],
    ['tr deleting the characters of a quoted pattern', [quoted(['tr', '-d', '.*$'], 2)]],
    ['tr deleting the characters of a pattern that holds a variable', [['tr', '-d', '.*$x']]],
    ['jq handed a quoted pattern as an argument', [{ words: ['jq', '-r', '--arg', 're', '.*$', '.[]', 'items.json'], unexpanded: [false, false, false, false, true, false, false], literal: [false, false, false, false, false, true, false] }]],
    ['grep reading its patterns from a file and a quoted pattern beside it', [quoted(['grep', '-f', '-e', '.*$', 'KEY', 'notes.txt'], 3)]],
    ['python printing how many lines the file has', [python('lines = open(".env").readlines(); print(len(lines))')]],
    ['python printing a label and how long the file is', [python('print("characters:", len(open(".env").read()))')]],
    ['python printing the names a dotenv read of the file gives', [python('from dotenv import dotenv_values; print(sorted(dotenv_values(".env").keys()))')]],
    ['node printing how many lines the file has', [node('const fs = require("fs"); console.log(fs.readFileSync(".env", "utf8").split("\\n").length)')]],
    ['node printing a label and how long the file is', [node('const s = require("fs").readFileSync(".env", "utf8"); console.log("characters", s.length)')]],
  ]
  for (const [name, cmds] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBeUndefined()
    })
  }

  const printed: [string, (string[] | Read)[], string][] = [
    ['cat given a bare pattern the file answers', [['cat', '.en*', 'notes.txt']], 'the secrets in .en*'],
    ['cat given a bare pattern and a variable after it', [['cat', '.en*$x']], 'the secrets in .en*$x'],
    ['cat given the file in quotes beside a dollar sign in another word', [quoted(['cat', '.env', 'costs$'], 2)], ENV_FILE],
    ['tr given the file by name', [['tr', 'a', 'b', '.env']], ENV_FILE],
    ['python printing the count of the lines and then the lines', [python('lines = open(".env").readlines(); print(len(lines), lines)')], ENV_FILE],
    ['python printing the last line by its count', [python('lines = open(".env").readlines(); print(lines[len(lines) - 1])')], ENV_FILE],
    ['python printing a count joined to the text', [python('s = open(".env").read(); print(str(len(s)) + s)')], ENV_FILE],
    ['python printing the values a dotenv read of the file gives', [python('from dotenv import dotenv_values; print(dotenv_values(".env").values())')], ENV_FILE],
    ['python printing the names and then the pairs of a dotenv read', [python('from dotenv import dotenv_values; print(dotenv_values(".env").keys(), dotenv_values(".env"))')], ENV_FILE],
    ['node printing the length of the text and then the text', [node('const s = require("fs").readFileSync(".env", "utf8"); console.log(s.length, s)')], ENV_FILE],
    ['node printing the text joined to a length', [node('const s = require("fs").readFileSync(".env", "utf8"); console.log(s + s.length)')], ENV_FILE],
    ['node printing the text inside the bracket whose length it prints', [node('const s = require("fs").readFileSync(".env", "utf8"); console.log((console.log(s), s).length)')], ENV_FILE],
  ]
  for (const [name, cmds, what] of printed) {
    test(`still refuses ${name}`, () => {
      expect(blockedCommand(cmds, '')).toBe(what)
    })
  }
})

describe('a reader in a block fed the file whose options take a value (claude-config#5412)', () => {
  const fed = (...inside: (string[] | Read)[]): (string[] | Read)[] => [...inside, ['}', '<', '.env']]
  const printed: [string, (string[] | Read)[], string][] = [
    ['a grep handed its pattern by -e', fed(['grep', '-e', 'KEY']), '{ grep -e KEY; } < .env'],
    ['a grep told how many lines to stop after', fed(['grep', '-m', '1', 'KEY']), '{ grep -m 1 KEY; } < .env'],
    ['a sed handed its program by -e', fed(['sed', '-n', '-e', 'p']), '{ sed -n -e p; } < .env'],
    ['an awk told its field separator', fed(['awk', '-F', '=', '{print $2}']), "{ awk -F = '{print $2}'; } < .env"],
    ['a grep told how many lines to show after a match', fed(['grep', '-A', '2', 'KEY']), '{ grep -A 2 KEY; } < .env'],
    ['a grep told how many lines to show around a match', fed(['grep', '-B', '2', '-C', '1', 'KEY']), '{ grep -B 2 -C 1 KEY; } < .env'],
    ['a grep told where to stop by a long option', fed(['grep', '--max-count', '1', 'KEY']), '{ grep --max-count 1 KEY; } < .env'],
    ['a grep whose -e ends a cluster', fed(['grep', '-ie', 'KEY']), '{ grep -ie KEY; } < .env'],
    ['an rg handed its pattern by -e', fed(['rg', '-e', 'KEY']), '{ rg -e KEY; } < .env'],
    ['an rg told how many lines to stop after', fed(['rg', '-m', '1', 'KEY']), '{ rg -m 1 KEY; } < .env'],
    ['an awk handed a variable by -v', fed(['awk', '-v', 'n=2', '{print $n}']), "{ awk -v n=2 '{print $n}'; } < .env"],
    ['an awk handed a variable after its program', fed(['awk', '{print $n}', 'n=2']), "{ awk '{print $n}' n=2; } < .env"],
    ['a sed handed two programs by -e', fed(['sed', '-n', '-e', '1p', '-e', '2p']), '{ sed -n -e 1p -e 2p; } < .env'],
    ['a jq handed a named value', fed({ words: ['jq', '--arg', 'a', 'b', '-R', '.'], literal: [false, false, false, false, false, true] }), "{ jq --arg a b -R '.'; } < .env"],
    ['a jq told to set its exit code', fed({ words: ['jq', '-e', '-R', '.'], literal: [false, false, false, true] }), "{ jq -e -R '.'; } < .env"],
    ['a cut whose delimiter is a letter', fed(['cut', '-d', 'a', '-f', '1']), '{ cut -d a -f 1; } < .env'],
    ['a sort whose key holds a letter', fed(['sort', '-k', '1n']), '{ sort -k 1n; } < .env'],
    ['an nl told which lines to number', fed(['nl', '-b', 'a']), '{ nl -b a; } < .env'],
    ['an od told its formats', fed(['od', '-A', 'x', '-t', 'x1']), '{ od -A x -t x1; } < .env'],
    ['a perl that reads each line and prints it', fed(['perl', '-ne', 'print']), '{ perl -ne print; } < .env'],
    ['a ruby that reads each line and prints it', fed(['ruby', '-ne', 'puts $_']), "{ ruby -ne 'puts $_'; } < .env"],
    ['a perl whose program reads its input', fed(['perl', '-e', 'print <STDIN>']), "{ perl -e 'print <STDIN>'; } < .env"],
    ['a cat handed its input by name', fed(['cat', '/dev/stdin']), '{ cat /dev/stdin; } < .env'],
    ['a cat handed its input as a dash beside another file', fed(['cat', '-', 'notes.txt']), '{ cat - notes.txt; } < .env'],
    ['a grep handed its input by name', fed(['grep', 'KEY', '/dev/stdin']), '{ grep KEY /dev/stdin; } < .env'],
    ['a tee', fed(['tee']), '{ tee; } < .env'],
    ['a tee that also keeps a copy', fed(['tee', 'copy.txt']), '{ tee copy.txt; } < .env'],
    ['a dd', fed(['dd']), '{ dd; } < .env'],
    ['a dd told its block size', fed(['dd', 'bs=1k']), '{ dd bs=1k; } < .env'],
    ['a grep told where to stop inside a loop fed the file', [['true'], ['grep', '-m', '1', 'KEY'], ['break'], ['done', '<', '.env']], 'while true; do grep -m 1 KEY; break; done < .env'],
    ['a sed handed its program by -e inside an if fed the file', [['true'], ['sed', '-n', '-e', 'p'], ['fi', '<', '.env']], 'if true; then sed -n -e p; fi < .env'],
    ['a counting grep handed its pattern by -e, as when it names the file', fed(['grep', '-c', '-e', 'KEY']), '{ grep -c -e KEY; } < .env'],
    ['a cat whose errors alone are sent to nowhere', fed(['cat', '2>', '/dev/null']), '{ cat 2> /dev/null; } < .env'],
    ['a cat sent to nowhere and then to the terminal', fed(['cat', '>', '/dev/null', '>', '/dev/tty']), '{ cat > /dev/null > /dev/tty; } < .env'],
    ['a tee fed the file', [['tee', '<', '.env']], 'tee < .env'],
    ['a tee fed the file that names the terminal', [['tee', '/dev/tty', '<', '.env']], 'tee /dev/tty < .env'],
    ['a dd fed the file', [['dd', '<', '.env']], 'dd < .env'],
  ]
  for (const [name, cmds, raw] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBe(ENV_FILE)
    })
  }

  const allowed: [string, (string[] | Read)[], string][] = [
    ['a grep handed its pattern by -e and a file of its own', fed(['grep', '-e', 'KEY', 'notes.txt']), '{ grep -e KEY notes.txt; } < .env'],
    ['a grep told where to stop and a file of its own', fed(['grep', '-m', '1', 'KEY', 'notes.txt']), '{ grep -m 1 KEY notes.txt; } < .env'],
    ['a sed handed its program by -e and a file of its own', fed(['sed', '-n', '-e', 'p', 'notes.txt']), '{ sed -n -e p notes.txt; } < .env'],
    ['an awk told its field separator and a file of its own', fed(['awk', '-F', '=', '{print $2}', 'notes.txt']), "{ awk -F = '{print $2}' notes.txt; } < .env"],
    ['a cat whose output is sent to nowhere', fed(['cat', '>', '/dev/null']), '{ cat > /dev/null; } < .env'],
    ['a grep handed its pattern by -e whose output is sent to a file', fed(['grep', '-e', 'KEY', '>', 'out.txt']), '{ grep -e KEY > out.txt; } < .env'],
    ['a loop that looks each name up in another file', [['read', '-r', 'k'], ['grep', '-n', '-e', '$k', 'README.md'], ['done', '<', '.env']], 'while read -r k; do grep -n -e "$k" README.md; done < .env'],
    ['a loop that looks each name up in a folder of one kind of file', [['read', '-r', 'k'], ['grep', '-rn', '--include', '*.ts', '$k', 'src'], ['done', '<', '.env']], 'while read -r k; do grep -rn --include \'*.ts\' "$k" src; done < .env'],
    ['a loop that reads the names in another file with awk', [['read', '-r', 'l'], ['awk', '-F', '=', '{print $1}', 'names.txt'], ['done', '<', '.env']], "while read -r l; do awk -F = '{print $1}' names.txt; done < .env"],
    ['a head of another file', fed(['head', '-n', '3', 'notes.txt']), '{ head -n 3 notes.txt; } < .env'],
    ['a cut of another file', fed(['cut', '-d', '=', '-f', '1', 'names.txt']), '{ cut -d = -f 1 names.txt; } < .env'],
    ['a jq handed a named value and a file of its own', fed({ words: ['jq', '-r', '--arg', 'k', 'v', '.name', 'package.json'], literal: [false, false, false, false, false, true, false] }), "{ jq -r --arg k v '.name' package.json; } < .env"],
    ['a sort told to write a file', fed(['sort', '-o', 'sorted.txt']), '{ sort -o sorted.txt; } < .env'],
    ['a dd told to write a file', fed(['dd', 'of=copy.env']), '{ dd of=copy.env; } < .env'],
    ['a dd told to read another file', fed(['dd', 'if=notes.txt']), '{ dd if=notes.txt; } < .env'],
    ['a base64 told to read another file', fed(['base64', '-i', 'notes.txt']), '{ base64 -i notes.txt; } < .env'],
    ['a tee whose own output is sent to nowhere', fed(['tee', 'copy.txt', '>', '/dev/null']), '{ tee copy.txt > /dev/null; } < .env'],
    ['a perl that prints a fixed word', fed(['perl', '-e', 'print "x"']), "{ perl -e 'print \"x\"'; } < .env"],
    ['a perl handed a script of its own', fed(['perl', 'script.pl']), '{ perl script.pl; } < .env'],
    ['a tee fed the file whose own output is sent to nowhere', [['tee', 'copy.env', '<', '.env', '>', '/dev/null']], 'tee copy.env < .env > /dev/null'],
    ['a dd fed the file and told to write a file', [['dd', 'of=copy.env', '<', '.env']], 'dd of=copy.env < .env'],
    ['a dd fed the file whose output is sent to a file', [['dd', '<', '.env', '>', 'copy.txt']], 'dd < .env > copy.txt'],
    ['a grep handed its pattern by -e in a block fed another file', [['grep', '-e', 'KEY'], ['}', '<', 'notes.txt']], '{ grep -e KEY; } < notes.txt'],
  ]
  for (const [name, cmds, raw] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand(cmds, raw)).toBeUndefined()
    })
  }
})

describe('a walk over a copy of the environment (claude-config#4762)', () => {
  const printed: [string, Read][] = [
    ['python walking the pairs of a dict made of it', python('import os\nfor k, v in dict(os.environ).items(): print(k, v)')],
    ['python walking the pairs of its copy', python('import os\nfor k, v in os.environ.copy().items(): print(k, v)')],
    ['python walking the values of a dict made of it', python('import os\nfor v in dict(os.environ).values(): print(v)')],
    ['python walking the pairs of it spread into a dict', python('import os\nfor k, v in {**os.environ}.items(): print(k, v)')],
    ['python walking the sorted pairs of a dict made of it', python('import os\nfor k, v in sorted(dict(os.environ).items()): print(k, v)')],
    ['python walking the pairs of a dict made of it and one more name', python('import os\nfor k, v in dict(os.environ, CI="1").items(): print(k, v)')],
    ['python walking the pairs of an ordered dict made of it', python('import os, collections\nfor k, v in collections.OrderedDict(os.environ).items(): print(k, v)')],
    ['python walking the pairs of a dict made of its copy', python('import os\nfor k, v in dict(os.environ.copy()).items(): print(k + "=" + v)')],
    ['node walking the pairs of it spread into an object', node('Object.entries({ ...process.env }).forEach(([k, v]) => console.log(k, v))')],
    ['node walking the values of it spread into an object', node('Object.values({ ...process.env }).forEach(v => console.log(v))')],
    ['node walking the pairs of it spread beside one more name', node('Object.entries({...process.env, CI: "1"}).forEach(([k, v]) => console.log(k, v))')],
    ['node walking the pairs of it assigned onto an empty object', node('Object.entries(Object.assign({}, process.env)).forEach(([k, v]) => console.log(k, v))')],
    ['node walking the pairs of its structured clone', node('Object.entries(structuredClone(process.env)).forEach(([k, v]) => console.log(k, v))')],
    ['node walking the pairs of it written out and read back', node('Object.entries(JSON.parse(JSON.stringify(process.env))).forEach(([k, v]) => console.log(k, v))')],
    ['node looping over the pairs of it spread into an object', node('for (const [k, v] of Object.entries({ ...process.env })) console.log(k, v)')],
  ]
  for (const [name, cmd] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand([cmd], '')).toBe(EVERY)
    })
  }

  const allowed: [string, Read][] = [
    ['python handing a dict made of it to a child and printing a fixed word', python('import os, subprocess\nsubprocess.run(["make"], env=dict(os.environ))\nprint("done")')],
    ['python handing its copy to a child and printing the exit code', python('import os, subprocess\ne = os.environ.copy()\ne["CI"] = "1"\nr = subprocess.run(["make"], env=e)\nprint(r.returncode)')],
    ['python printing the names of a dict made of it', python('import os\nfor k in dict(os.environ): print(k)')],
    ['python printing the names of its copy', python('import os\nfor k in os.environ.copy().keys(): print(k)')],
    ['python walking the pairs of one variable read as JSON', python('import os, json\nfor k, v in json.loads(os.environ["APP_CONFIG"]).items(): print(k)')],
    ['node printing the names of it spread into an object', node('Object.keys({ ...process.env }).forEach(k => console.log(k))')],
    ['node handing it spread into an object to a child and printing the exit code', node('const r = require("child_process").spawnSync("make", [], { env: { ...process.env, CI: "1" } }); console.log(r.status)')],
    ['node walking the pairs of one variable read as JSON', node('Object.entries(JSON.parse(process.env.APP_CONFIG)).forEach(([k]) => console.log(k))')],
  ]
  for (const [name, cmd] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand([cmd], '')).toBeUndefined()
    })
  }
})

describe('what the last lessons review found (claude-config#5412, #4762)', () => {
  const printed: [string, Read, string][] = [
    ['python writing the file to the bytes of standard output', python('import sys; sys.stdout.buffer.write(open(".env","rb").read())'), ENV_FILE],
    ['python writing the lines of the file to the bytes of standard output', python('import sys; sys.stdout.buffer.writelines(open(".env","rb"))'), ENV_FILE],
    ['python copying the file onto the bytes of standard output', python('import shutil, sys; shutil.copyfileobj(open(".env","rb"), sys.stdout.buffer)'), ENV_FILE],
    ['python writing the environment to the bytes of standard output', python('import sys, os; sys.stdout.buffer.write(repr(os.environ).encode())'), EVERY],
    ['jq giving a default for a secret read through a pipe', jq('env | .DEMO_TOKEN // "none"'), 'DEMO_TOKEN'],
    ['jq giving another reading of env as the default', jq('env | .HOME // .'), EVERY],
    ['node printing a secret read through an optional chain', node('console.log(process.env?.DEMO_TOKEN)'), 'DEMO_TOKEN'],
    ['node printing a secret read by its quoted name through an optional chain', node('console.log(process.env?.["DEMO_TOKEN"])'), 'DEMO_TOKEN'],
    ['python printing the count of the file and then the file in one text', python('s = open(".env").read()\nprint(f"{len(s)} {s}")'), ENV_FILE],
    ['python printing the count of the file and then the file by a format', python('s = open(".env").read()\nprint("%d %s" % (len(s), s))'), ENV_FILE],
    ['node printing the length of the file and then the file in one text', node('const s = require("fs").readFileSync(".env", "utf8"); console.log(`${s.length} ${s}`)'), ENV_FILE],
    ['node -p giving the file after its length', node('const s = require("fs").readFileSync(".env", "utf8"); s.length; s', '-p'), ENV_FILE],
    ['node printing the environment from code that holds braces inside a text', node('console.log(`${JSON.stringify(process.env, (k, v) => { return v })}`)'), EVERY],
    ['python printing the environment from code that holds braces inside a text', python('import os, json\nprint(f"{json.dumps({**os.environ})}")'), EVERY],
  ]
  for (const [name, cmd, what] of printed) {
    test(`refuses ${name}`, () => {
      expect(blockedCommand([cmd], '')).toBe(what)
    })
  }

  const allowed: [string, Read][] = [
    ['python writing a fixed word to the bytes of standard output after reading the file', python('import sys\ns = open(".env").read()\nsys.stdout.buffer.write(b"done")')],
    ['jq giving a default for an ordinary variable read through a pipe', jq('env | .HOME // "none"')],
    ['node printing an ordinary variable read through an optional chain', node('console.log(process.env?.HOME)')],
    ['node printing the length of a secret read through an optional chain', node('console.log(process.env?.DEMO_TOKEN?.length)')],
    ['python printing the count of the file inside a text', python('s = open(".env").read()\nprint(f"{len(s)} characters")')],
    ['python printing the count of the file by a format', python('s = open(".env").read()\nprint("%d lines" % len(s))')],
    ['node printing the length of the file inside a text', node('const s = require("fs").readFileSync(".env", "utf8"); console.log(`${s.length} chars`)')],
    ['node -p giving how many lines the file has', node('require("fs").readFileSync(".env","utf8").split("\\n").length', '-p')],
  ]
  for (const [name, cmd] of allowed) {
    test(`allows ${name}`, () => {
      expect(blockedCommand([cmd], '')).toBeUndefined()
    })
  }
})

describe('what to run instead', () => {
  test('a refusal of the whole environment names the names only forms', () => {
    expect(commandRefusal(EVERY)).toBe(
      'Blocked: this would print every environment variable. List the names only: typeset + in zsh, or compgen -e in bash.',
    )
    expect(safeWayFor(EVERY)).toBe('List the names only: typeset + in zsh, or compgen -e in bash.')
  })
  test('a refusal of an env file keeps the wording agreed with Dan', () => {
    expect(commandRefusal(ENV_FILE)).toBe('Blocked: this would print the secrets in .env. Check it without printing: test -n, its length, or gh auth status.')
    expect(safeWayFor('DEMO_API_KEY')).toBe('Check it without printing: test -n, its length, or gh auth status.')
  })
  test('each form the refusal names passes the guard', () => {
    expect(blockedCommand([['typeset', '+']], 'typeset +')).toBeUndefined()
    expect(blockedCommand([['compgen', '-e']], 'compgen -e')).toBeUndefined()
  })
  test('no refusal holds a value, only the name or the file', () => {
    const made = [
      blockedCommand([['jq', '-n', 'env.DEMO_API_KEY']], ''),
      blockedCommand([['X=.env'], ['cat', '$X']], ''),
      blockedCommand([python('import os; print(os.environ)')], ''),
    ].map(what => commandRefusal(what ?? ''))
    expect(made).toEqual([
      'Blocked: this would print DEMO_API_KEY. Check it without printing: test -n, its length, or gh auth status.',
      'Blocked: this would print the secrets in .env. Check it without printing: test -n, its length, or gh auth status.',
      'Blocked: this would print every environment variable. List the names only: typeset + in zsh, or compgen -e in bash.',
    ])
  })
})

describe('wording agreed with Dan (docs/mods-design.md)', () => {
  test('the refusal names what it would print and the safe way', () => {
    expect(blockedCommand(words('echo $GITHUB_TOKEN'), '')).toBe('GITHUB_TOKEN')
    expect(commandRefusal('GITHUB_TOKEN')).toBe(
      'Blocked: this would print GITHUB_TOKEN. Check it without printing: test -n, its length, or gh auth status.',
    )
  })
  test('a .env file is named as its secrets', () => {
    expect(blockedCommand(words('cat .env'), '')).toBe('the secrets in .env')
  })
})


describe('scrubbing', () => {
  test('a known value inside a longer output is redacted', () => {
    const out = scrub(`line one\nAuthorization: Bearer ${KNOWN} trailing\n`, [KNOWN])
    expect(out.text).not.toContain(KNOWN)
    expect(out.text).toContain('[REDACTED]')
    expect(out.text).toContain('trailing')
    expect(out.count).toBe(1)
  })

  test('a percent encoded known value is redacted too (L741)', () => {
    const v = 'p@ss/w0rd+with=chars'
    const out = scrub(`https://x.test/cb?secret=${encodeURIComponent(v)}&ok=1`, [v])
    expect(out.text).not.toContain(encodeURIComponent(v))
    expect(out.text).toContain('[REDACTED]')
    expect(out.text).toContain('ok=1')
  })

  test('a never seen token is caught by its shape', () => {
    const out = scrub(`token is ${GH}`, [])
    expect(out.text).not.toContain(GH)
    expect(out.count).toBe(1)
  })

  test('a percent encoded never seen token is caught by its shape', () => {
    const jwt = 'eyJhbGciOiJIUzI1NiJ9' + '.eyJzdWIiOiIxMjM0NTY3ODkwIn0' + '.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U'
    const out = scrub(`next=${encodeURIComponent('a b ' + jwt)}`, [])
    expect(out.text).not.toContain(jwt.slice(0, 20))
    expect(out.count).toBe(1)
  })

  test('a masked token is left alone, since it is no longer the secret (L691)', () => {
    const masked = 'gho_' + '*'.repeat(36)
    const out = scrub(`Token: ${masked}`, [])
    expect(out.text).toContain(masked)
    expect(out.count).toBe(0)
  })

  test('a huge single line with no secret is scrubbed in linear time (lessons review)', () => {
    const big = 'A'.repeat(400_000) + ' tail'
    const out = scrub(big, [KNOWN])
    expect(out.count).toBe(0)
    expect(out.text.endsWith('tail')).toBe(true)
  })

  test('text with no secret is returned unchanged', () => {
    const out = scrub('nothing to see', [KNOWN])
    expect(out.text).toBe('nothing to see')
    expect(out.count).toBe(0)
  })
})

describe('outbound', () => {
  test('a known value is found in a commit message', () => {
    expect(findKnownSecret(`git commit -m "use ${KNOWN} for now"`, [KNOWN])).toBe(true)
  })
  test('a token shape is found in a gh body', () => {
    expect(findKnownSecret(`gh issue create --body "key ${GH}"`, [])).toBe(true)
  })
  test('ordinary text is not', () => {
    expect(findKnownSecret('gh issue create --body "fine"', [KNOWN])).toBe(false)
  })
  test('.env files are recognised, examples are not', () => {
    expect(isEnvFile('/repo/.env')).toBe(true)
    expect(isEnvFile('/repo/apps/web/.env.local')).toBe(true)
    expect(isEnvFile('/repo/.env.example')).toBe(false)
    expect(isEnvFile('/repo/environment.ts')).toBe(false)
  })
})

describe('value sources', () => {
  test('.env values under a secret name are taken, ordinary config is not', () => {
    const vals = secretsFromEnvText(
      `# comment\nSUPABASE_SERVICE_ROLE_KEY="${KNOWN}"\nPORT=3000\nexport API_TOKEN=${KNOWN}2\nSITE_URL=https://example.test\n`,
    )
    expect(vals).toContain(KNOWN)
    expect(vals).toContain(KNOWN + '2')
    expect(vals).not.toContain('3000')
    expect(vals).not.toContain('https://example.test')
  })
  test('a .env value shaped like a token is taken whatever its name', () => {
    expect(secretsFromEnvText(`WHATEVER=${GH}\n`)).toContain(GH)
  })
  test('environment variables named like secrets are taken, short and path values are not', () => {
    const vals = secretsFromEnvList(`GITHUB_TOKEN=${KNOWN}\nHOME=${'/Users'}/x\nSSH_KEY_PATH=${'/Users'}/x/.ssh/id\nMY_SECRET=abc\n`)
    expect(vals).toEqual([KNOWN])
  })
})

// #974: mod-kit's command reader now gives the commands a substitution runs as commands of their own,
// so a secret printed through $(...) or backticks is refused as one printed on the command line is.
// Each command below is judged by what mod-kit's reader gives for it, written out here (a mod cannot
// import another mod's files) and held to the real reader by mod-kit's commands.test.ts ("the
// readings other guards' tests take as given"). Quoted, it is text.
const READ_974 = new Map<string, string[][]>([
  ['echo "$(cat .env)"', [['cat', '.env'], ['echo', '$(cat .env)']]],
  ['echo `printenv`', [['printenv'], ['echo', '`printenv`']]],
  ['cat <<EOF\n$(echo $GITHUB_TOKEN)\nEOF', [['echo', '$GITHUB_TOKEN'], ['cat', '<<EOF']]],
  ["echo '$(cat .env)' '`printenv`'", [['echo', '$(cat .env)', '`printenv`']]],
  ["cat <<'EOF'\n$(cat .env)\nEOF", [['cat', '<<EOF']]],
])
describe('a command substitution, as mod-kit reads it (#974)', () => {
  const judged = (raw: string) => blockedCommand(READ_974.get(raw) as string[][], raw)
  test('what a substitution runs is judged as a command of its own', () => {
    expect(judged('echo "$(cat .env)"')).toBe('the secrets in .env')
    expect(judged('echo `printenv`')).toBe('every environment variable')
    expect(judged('cat <<EOF\n$(echo $GITHUB_TOKEN)\nEOF')).toBe('GITHUB_TOKEN')
  })
  test('in single quotes or a quoted heredoc it is text', () => {
    expect(judged("echo '$(cat .env)' '`printenv`'")).toBeUndefined()
    expect(judged("cat <<'EOF'\n$(cat .env)\nEOF")).toBeUndefined()
  })
})
