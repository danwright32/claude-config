import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { pipelineIn } from '../hooks/writes.ts'
import LIST from './run-forms.ts'

type Row = { family: string; form: string; bash: boolean; zsh: boolean; in?: string }
type Shown = { words: string[]; folder?: string | null; script?: { files: string[] }; unread?: string; program?: unknown }
const ROWS = LIST.forms as Row[]
const ROOT = '/w/slate'
const HOME = '/Users/dan'
const SCRIPT = `${ROOT}/tools/writes.sh`

const placedAt = (folder: string | null | undefined, word: string): string | undefined => {
  if (!word.startsWith('/') && typeof folder !== 'string') return undefined
  const parts: string[] = []
  for (const part of (word.startsWith('/') ? word : `${folder}/${word}`).split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') parts.pop()
    else parts.push(part)
  }
  return `/${parts.join('/')}`
}
const namesTheScript = (c: Shown): boolean =>
  (c.script?.files ?? []).some(file => placedAt(c.folder, file) === SCRIPT) ||
  placedAt(c.folder, c.words[0] ?? '') === SCRIPT ||
  ((c.words[0] === 'source' || c.words[0] === '.') && placedAt(c.folder, c.words[1] ?? '') === SCRIPT)
const saysUnread = (c: Shown): boolean => c.unread !== undefined || (typeof c.program === 'object' && c.program !== null && 'unreadable' in c.program)
const shownAs = (form: string): 'named' | 'unread' | 'neither' => {
  const commands = pipelineIn(form.split('{root}').join(ROOT), ROOT, HOME) as Shown[]
  return commands.some(namesTheScript) ? 'named' : commands.some(saysUnread) ? 'unread' : 'neither'
}

const STOPPED: { form: string; ran: boolean; judged: string }[] = [
  { form: 'while bash tools/writes.sh', ran: true, judged: 'zsh runs the script again and again and never ends, so it is a run' },
  { form: 'while tools/writes.sh', ran: true, judged: 'zsh runs the script again and again and never ends, so it is a run' },
  { form: 'eval while bash tools/writes.sh', ran: true, judged: 'the same loop behind eval, so it is a run' },
  { form: 'eval while tools/writes.sh', ran: true, judged: 'the same loop behind eval, so it is a run' },
  { form: 'time while bash tools/writes.sh', ran: true, judged: 'the same loop behind time, so it is a run' },
  { form: 'time while tools/writes.sh', ran: true, judged: 'the same loop behind time, so it is a run' },
  { form: "until 'bash tools/writes.sh'", ran: false, judged: 'zsh looks for one command of that whole name, finds none and tries again for ever, so the script never runs' },
  { form: 'until /dev/stdin < tools/writes.sh', ran: false, judged: 'zsh cannot run /dev/stdin as a command and tries again for ever, so the script never runs' },
  { form: 'while < tools/writes.sh', ran: false, judged: 'zsh prints the file again and again and never runs it' },
]

const UNSHOWN: string[] = [
  'builtin - tools/writes.sh',
  'noglob - tools/writes.sh',
  'nocorrect - tools/writes.sh',
  'builtin . tools/writes.sh',
  'noglob . tools/writes.sh',
  'nocorrect . tools/writes.sh',
  'builtin command bash tools/writes.sh',
  'builtin command tools/writes.sh',
  'noglob command tools/writes.sh',
  'nocorrect command tools/writes.sh',
  'coproc tools/writes.sh',
  'time coproc tools/writes.sh',
  'noglob env tools/writes.sh',
  'nocorrect env tools/writes.sh',
  'noglob eval bash tools/writes.sh',
  'noglob eval tools/writes.sh',
  'nocorrect eval bash tools/writes.sh',
  'nocorrect eval tools/writes.sh',
  'builtin exec bash tools/writes.sh',
  'builtin exec tools/writes.sh',
  'noglob exec tools/writes.sh',
  'nocorrect exec tools/writes.sh',
  'noglob nice tools/writes.sh',
  'nocorrect nice tools/writes.sh',
  'nocorrect tools/writes.sh',
  'time nocorrect tools/writes.sh',
  'noglob tools/writes.sh',
  'builtin noglob tools/writes.sh',
  'exec noglob tools/writes.sh',
  'nocorrect noglob tools/writes.sh',
  'time noglob tools/writes.sh',
  'noglob nohup tools/writes.sh',
  'nocorrect nohup tools/writes.sh',
  'builtin source tools/writes.sh',
  'noglob source tools/writes.sh',
  'nocorrect source tools/writes.sh',
  'noglob time tools/writes.sh',
  "emulate sh -c 'bash tools/writes.sh'",
  'zsh +s tools/writes.sh',
  'bash /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; bash',
  '< tools/writes.sh bash',
  'sh /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; sh',
  '< tools/writes.sh sh',
  'zsh /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; zsh',
  '< tools/writes.sh zsh',
  'dash /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; dash',
  '< tools/writes.sh dash',
  'ksh /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; ksh',
  '< tools/writes.sh ksh',
  '/bin/bash /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; /bin/bash',
  '< tools/writes.sh /bin/bash',
  '/bin/zsh /dev/fd/3 3< tools/writes.sh',
  'exec < tools/writes.sh; /bin/zsh',
  '< tools/writes.sh /bin/zsh',
  'source /dev/fd/3 3< tools/writes.sh',
  'builtin . <(cat tools/writes.sh)',
  '{ bash; } < tools/writes.sh',
  '( bash ) < tools/writes.sh',
  '{ bash -s; } < tools/writes.sh',
  'if true; then bash; fi < tools/writes.sh',
  'while bash; do break; done < tools/writes.sh',
  'f(){ bash; }; f < tools/writes.sh',
  "find tools -name writes.sh -exec bash {} \\;",
  'find tools -name writes.sh -exec bash {} +',
  'echo tools/writes.sh | xargs -I % bash %',
  'BASH_ENV=tools/writes.sh bash -c :',
  'env BASH_ENV=tools/writes.sh bash -c :',
  'export BASH_ENV=tools/writes.sh; bash -c :',
  'BASH_ENV=tools/writes.sh bash tools/none.sh',
  'ENV=tools/writes.sh sh -i',
  'bash --rcfile tools/writes.sh -i',
  'bash --init-file tools/writes.sh -i',
  "PROMPT_COMMAND='bash tools/writes.sh' bash -i",
  'noglob bash tools/writes.sh; cd {root}/other',
  'noglob bash tools/writes.sh; cd other',
  '(cd tools; noglob bash writes.sh)',
  '(cd {root}/tools; noglob bash writes.sh)',
  "noglob bash -c 'cd other'; noglob bash tools/writes.sh",
  "noglob bash -c 'cd {root}/other'; noglob bash tools/writes.sh",
  'echo $(cd tools; noglob bash writes.sh)',
  "echo $(noglob bash -c 'cd other'); echo $(noglob bash tools/writes.sh)",
  'echo $(cd tools; echo $(noglob bash writes.sh))',
  "noglob bash -c 'cd tools; echo $(bash writes.sh)'",
  "noglob bash -c 'echo $(cd tools; echo $(bash writes.sh))'",
  "noglob zsh -c 'cd tools; echo $(noglob zsh writes.sh)'",
  "noglob bash -c 'cd tools'; cd other; noglob bash ../tools/writes.sh",
  "find . -name none -exec noglob bash x.sh \\;; noglob bash tools/writes.sh; cd other",
  'cd tools; noglob bash writes.sh; cd ..',
  'echo $(noglob bash tools/writes.sh); cd other',
  'cd other; echo $(noglob bash ../tools/writes.sh)',
  "bash -c 'cd other'; bash tools/writes.sh",
  "bash -c 'cd {root}/other'; bash tools/writes.sh",
  "echo $(bash tools/writes.sh); bash -c 'cd other'",
  "bash -c 'cd other'; echo $(bash tools/writes.sh)",
  "sh -c 'cd other'; noglob bash tools/writes.sh",
  'pushd other; popd; bash tools/writes.sh',
  'cd other; cd -; bash tools/writes.sh',
  'cd tools; echo $(bash writes.sh)',
  "bash -c 'cd tools; echo $(bash writes.sh)'",
  '(cd tools; - bash writes.sh)',
  '(cd tools; nocorrect bash writes.sh)',
  '(cd tools; repeat 1 bash writes.sh)',
  '(cd tools; bash - writes.sh)',
  '(cd tools; bash /dev/stdin < writes.sh)',
  '(cd tools; bash <(cat writes.sh))',
  '(cd tools; source <(cat writes.sh))',
  '(cd tools; jobs -x bash writes.sh)',
  '(cd tools; =bash writes.sh)',
  'source <(cat tools/writes.sh); cd tools',
  'bash - tools/writes.sh; cd other',
  'bash /dev/stdin < tools/writes.sh; cd other',
  'bash <(cat tools/writes.sh); cd other',
  'jobs -x bash tools/writes.sh; cd other',
  '=bash tools/writes.sh; cd other',
  'repeat 1 bash tools/writes.sh; cd other',
  'nocorrect bash tools/writes.sh; cd other',
  'for f in tools/writes.sh; do bash "$f"; done; f=x',
  'for f in -x; do bash $f tools/writes.sh; done',
  'for d in tools; do p={root}/$d; bash $p/writes.sh; done',
  'for d in tools; do p=$d; bash $p/writes.sh; done',
  'for d in tools; do p=$d/writes.sh; bash $p; done',
  'for d in tools; do p=$d/writes.sh; bash "$p"; done; d=x',
  'for f in writes.sh; do export p=tools/$f; bash $p; done',
  "for f in writes.sh; do p=tools/$f bash -c 'bash $p'; done",
  'for d in tools; do x=$d; for f in writes.sh; do bash $x/$f; done; done',
  'for f in -s; do bash $f < tools/writes.sh; done',
  'for f in tools/writes.sh; do cat $f | bash; done',
  'for f in tools/writes.sh; do . $f; done',
  'for f in tools/writes.sh; do source "$f"; done; f=x',
  'for f in tools/writes.sh; do noglob bash $f; done',
  "for f in -s; do bash $f <<'EOF'\nbash tools/writes.sh\nEOF\ndone",
  'while read f; do bash $f; done <<< tools/writes.sh',
  'select f in tools/writes.sh; do bash $f; break; done <<< 1',
  'for f in tools/writes.sh; do echo $(bash $f); done',
  'for f in tools/writes.sh; do g=$f; bash $g; done',
  'for f in tools/writes.sh; do g=$f; bash "$g"; done; g=x',
  'for f in tools/writes.sh; do g="$f"; h=$g; bash $h; done',
  'for f in tools; do g=${f}/writes.sh; bash ${g}; done',
  'for f in tools/writes.sh; do local_g=$f; done; bash $local_g',
  'for f in tools/writes.sh; do :; done; bash $f',
  'for f in tools/writes.sh; do bash ${f}; done',
  'for f in tools/writes.sh; do bash ${f:-none}; done',
  'for f in writes; do bash tools/${f}.sh; done',
  'for f in tools; do bash "$f"/writes.sh; done',
  'for f in tools/writes.sh; bash $f',
  'for f in tools/writes.sh; { bash $f }',
  "for f in -s; do bash $f <<EOF\nbash tools/writes.sh\nEOF\ndone",
  "for f in -s; do bash $f <<< 'bash tools/writes.sh'; done",
  "for f in -c; do bash $f 'bash tools/writes.sh'; done",
  "for f in -s; do cat <<'EOF' | bash $f\nbash tools/writes.sh\nEOF\ndone",
  "for f in -s; do echo 'bash tools/writes.sh' | bash $f; done",
  "(cd tools; noglob bash -c 'bash writes.sh')",
]

test('#5800: each of the nine runs the generator stopped at its limit is named and judged: the six whose script ran are listed as zsh running it, and the three whose script never ran are not listed', () => {
  expect(STOPPED.length).toBe(LIST.quiet.hung)
  for (const stopped of STOPPED) {
    expect(stopped.judged.length).toBeGreaterThan(20)
    const row = ROWS.find(r => r.form === stopped.form)
    expect({ form: stopped.form, listed: row !== undefined, bash: row?.bash ?? false, zsh: row?.zsh ?? false }).toEqual({ form: stopped.form, listed: stopped.ran, bash: false, zsh: stopped.ran })
  }
})

test('#5800: the reader reads every form the shells were measured running a script by, and names the script where it stands, as a shell\'s script, a file run by its own name or a file sourced, or says it cannot read what runs; the forms it shows neither way are these and no others', () => {
  const shown = { named: 0, unread: 0, neither: 0 }
  const neither: string[] = []
  for (const row of ROWS) {
    const as = shownAs(row.form)
    shown[as]++
    if (as === 'neither') neither.push(row.form)
  }
  expect(neither.filter(form => !UNSHOWN.includes(form)).join('\n')).toBe('')
  expect(UNSHOWN.filter(form => !neither.includes(form)).join('\n')).toBe('')
  expect(shown).toEqual({ named: 1_586, unread: 75, neither: UNSHOWN.length })
  expect(shown.named + shown.unread + shown.neither).toBe(ROWS.length)
})
