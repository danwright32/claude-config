import type { Register } from 'claude-code'
import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { APP, HOME, kit, onBranch, start, treeWorld } from './world.ts'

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
