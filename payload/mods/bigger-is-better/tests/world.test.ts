import type { Register } from 'claude-code'
import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { plain } from '../hooks/records.ts'
import { MARK, MARK_CASES, REAL_CASES } from './page-programs.fixture.ts'
import { APP, HOME, kit, onBranch, marksPrinted, reallyAt, start, treeWorld } from './world.ts'

// The disk these tests stand on. A folder outside every checkout is on disk only where a test says
// so, and one a test took away is gone whichever it was. The two read differently to the guard: it
// runs a program in the first and falls back from the second.

const OUT = '/tmp/out'

// A command that answers what the engine says of a path, asked as a hook of the guard asks it.
const probe: { name: string; register: Register } = {
  name: 'disk-probe',
  register: on => {
    on('command.run', { command: 'on-disk' }, async ($, e) => ({ text: String(await $.fs.exists(e.args)) }))
  },
}
const onDisk = async ($: { command: { run: (e: never) => Promise<unknown> } }, path: string) => $.command.run({ command: 'on-disk', args: path } as never)

test('the test world tells a folder on disk in no checkout from one that is gone, and from a path nobody put there', { plugins: [kit, probe] }, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  expect(await onDisk($, APP)).toMatchObject({ text: 'true' })
  expect(await onDisk($, HOME)).toMatchObject({ text: 'true' })
  expect(await onDisk($, OUT)).toMatchObject({ text: 'false' })
  w.tctl.outside = [OUT]
  expect(await onDisk($, OUT)).toMatchObject({ text: 'true' })
  expect(await onDisk($, `${OUT}/notes/today.md`)).toMatchObject({ text: 'true' })
  expect(await onDisk($, '/tmp/other')).toMatchObject({ text: 'false' })
  w.tctl.gone = [OUT]
  expect(await onDisk($, OUT)).toMatchObject({ text: 'false' })
  expect(await onDisk($, `${OUT}/notes/today.md`)).toMatchObject({ text: 'false' })
  w.tctl.gone = [APP]
  expect(await onDisk($, APP)).toMatchObject({ text: 'false' })
  expect(await onDisk($, OUT)).toMatchObject({ text: 'true' })
})

// The two programs the page check reads a file through are stood in for by the world. Each stand
// in is held to the cases tests/test-bigger-is-better-records.sh holds the real program to, so a
// test that passes on the stand in passes on what the program prints.

test('the stand in for the search of a file for the mark prints what the real search is held to print, case by case', () => {
  const differs = MARK_CASES.filter(c => marksPrinted(c.text, MARK) !== c.prints.map(p => `${p}\n`).join('')).map(c => [c.name, marksPrinted(c.text, MARK)])
  expect(differs).toEqual([])
})

test('the stand in for the read of where a path really is answers what the real read is held to answer, case by case', () => {
  const B = '/b'
  const links: Record<string, string> = {}
  for (const [name, to] of REAL_CASES.links) links[`${B}/${name}`] = 'fromBase' in to ? `${B}/${to.fromBase}` : to.beside
  const differs = REAL_CASES.cases.filter(([path, real]) => plain(reallyAt(`${B}/${path}`, links)) !== `${B}/${real}`).map(([path]) => [path, plain(reallyAt(`${B}/${path}`, links))])
  expect(differs).toEqual([])
})
