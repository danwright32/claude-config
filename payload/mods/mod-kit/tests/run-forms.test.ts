import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { pipelineIn } from '../hooks/writes.ts'
import LEFT from './run-forms-left.ts'
import LIST from './run-forms.ts'

type Row = { family: string; form: string; bash: boolean; zsh: boolean; in?: string }
type Shown = { words: string[]; folder?: string | null; script?: { files: string[] }; unread?: string; program?: unknown }
const ROWS = LIST.forms as Row[]
const LEFT_TO_THE_GUARD = LEFT.left.flatMap(group => group.forms)
const ROOT = '/w/slate'
const HOME = '/fake-home/x'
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
const shownAs = (form: string): 'named' | 'unread' | 'left' => {
  const commands = pipelineIn(form.split('{root}').join(ROOT), ROOT, HOME) as Shown[]
  return commands.some(namesTheScript) ? 'named' : commands.some(saysUnread) ? 'unread' : 'left'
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

test('#5800: each of the nine runs the generator stopped at its limit is named and judged: the six whose script ran are listed as zsh running it, and the three whose script never ran are not listed', () => {
  expect(STOPPED.length).toBe(LIST.quiet.hung)
  for (const stopped of STOPPED) {
    expect(stopped.judged.length).toBeGreaterThan(20)
    const row = ROWS.find(r => r.form === stopped.form)
    expect({ form: stopped.form, listed: row !== undefined, bash: row?.bash ?? false, zsh: row?.zsh ?? false }).toEqual({ form: stopped.form, listed: stopped.ran, bash: false, zsh: stopped.ran })
  }
})

test('#5800: the reader reads every form the shells were measured running a script by, and names the script where it stands, as a shell\'s script, a file run by its own name or a file sourced, or says it cannot read what runs; every other form is one it leaves to the design round guard, which a row of that guard\'s holds, and those are the forms of run-forms-left.ts and no others', () => {
  const shown = { named: 0, unread: 0, left: 0 }
  const left: string[] = []
  for (const row of ROWS) {
    const as = shownAs(row.form)
    shown[as]++
    if (as === 'left') left.push(row.form)
  }
  expect(left.filter(form => !LEFT_TO_THE_GUARD.includes(form)).join('\n')).toBe('')
  expect(LEFT_TO_THE_GUARD.filter(form => !left.includes(form)).join('\n')).toBe('')
  expect(new Set(LEFT_TO_THE_GUARD).size).toBe(LEFT_TO_THE_GUARD.length)
  expect(shown).toEqual({ named: 1_586, unread: 75, left: LEFT_TO_THE_GUARD.length })
})
