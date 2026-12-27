import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import LIST from './mod-kit/tests/run-forms.ts'
import { call, refusalOf, withKit, world } from './world.ts'

type Row = { family: string; form: string; bash: boolean; zsh: boolean; in?: string }
const ROWS = LIST.forms as Row[]
const ROOT = '/w/slate'
const FILES: Record<string, string> = {
  [`${ROOT}/app/page.tsx`]: 'x\n',
  [`${ROOT}/tools/writes.sh`]: `printf 'a{}' > ${ROOT}/app/page.tsx\n`,
  [`${ROOT}/other/kept.txt`]: 'x\n',
}
const CHUNK = 200
const lineOf = (row: Row) => row.form.split('{root}').join(ROOT)

test('#5800: the list holds a row for every form counted, each run in bash, zsh or both', () => {
  expect(ROWS.length).toBe(Object.values(LIST.counts as Record<string, { runs: number }>).reduce((sum, family) => sum + family.runs, 0))
  expect(ROWS.length).toBeGreaterThan(1_800)
  expect(new Set(ROWS.map(row => row.form)).size).toBe(ROWS.length)
  expect(ROWS.filter(row => !row.bash && !row.zsh)).toEqual([])
})

for (let from = 0; from < ROWS.length; from += CHUNK)
  test(`#5800: every form the shells were measured running a script by is held when that script writes a screen file, rows ${from + 1} to ${Math.min(from + CHUNK, ROWS.length)}`, withKit, async ($, on) => {
    world($, on, { files: FILES })
    const ran: string[] = []
    for (const row of ROWS.slice(from, from + CHUNK)) if (refusalOf(await call($, { tool: 'Bash', command: lineOf(row) })) === '') ran.push(row.form)
    expect(ran.join('\n')).toBe('')
  })
