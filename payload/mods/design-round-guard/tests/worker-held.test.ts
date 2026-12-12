import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SKIP_QUESTION, drawnParts, fileReads, modHookTsChangeUnread, type ModFile } from '../hooks/rules.ts'
import { call, refusalOf, withKit, world, type W } from './world.ts'
import { register } from '../hooks/register.ts'

// Claude Code replaces the hooks worker every mod shares when it runs plain code for 5 seconds with
// no wait that reaches the engine, and the call in flight is then refused in whichever guard's
// words answer first (#4591). Judging one change to a mod's hook file reads every hook file of the
// mod, and did so several times over in one stretch of plain code: 28 files and 765 KB for the
// biggest mod, 3.5 to 4 seconds inside the worker on a busy Mac and past 5 on a busier one. So a
// file's reading is kept, and the guard reads a mod one file at a time with a call of the engine
// after each. A test cannot wait 5 seconds to see that: these count files read and engine calls.

const BIG = '/w/slate/payload/mods/big-4591/hooks'
const PARTS = 24
// Each file's text carries `tag`, so one test's files are never ones another test's reading kept.
const partText = (tag: string, i: number) =>
  i === PARTS - 1
    ? `// ${tag}\nexport const part${i} = (n: number): number => n + ${i} + 4591\n`
    : `// ${tag}\nimport { part${i + 1} } from './part${i + 1}.ts'\n\nexport const part${i} = (n: number): number => part${i + 1}(n) + ${i} + 4591\n`
const cardText = (tag: string) => `// ${tag}
const SHADE = 'warning'
export const cardLines = (card: { heading: string; steps: { title: string }[] }) => {
  const lines: unknown[] = [[{ text: card.heading, color: SHADE }]]
  card.steps.forEach((s, i) => {
    lines.push([{ text: \`\${i + 1}. \${s.title}\`, bold: true }])
  })
  return lines
}
`
const sumText = (tag: string) => `// ${tag}\nimport { part0 } from './part0.ts'\n\nexport const sum = (): number => part0(0)\n`
const panelText = (tag: string) => `// ${tag}
export const Panel = (p: { title: string }) => (
  <Box>
    <Text bold>{p.title}</Text>
  </Box>
)
`
const registerText = (tag: string) => `// ${tag}
import type { Register } from 'claude-code'
import { cardLines } from './card.ts'
import { sum } from './sum.ts'

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    if (sum() < 0) return next(e)
    await $.modkit.bandRow({ mod: 'big-4591', id: 'steps', slot: 'steps', lines: cardLines(await $.store.get('steps:4591')) as never })
    return next(e)
  })
}
`
// As many hook files as the biggest mod holds: one that builds a card's lines, one that draws it,
// one in TSX, and a chain of files of logic, each naming the next.
const bigFiles = (tag: string): Record<string, string> => ({
  '/w/slate/payload/mods/big-4591/.claude-plugin/plugin.json': '{ "name": "big-4591" }',
  [`${BIG}/card.ts`]: cardText(tag),
  [`${BIG}/panel.tsx`]: panelText(tag),
  [`${BIG}/register.ts`]: registerText(tag),
  [`${BIG}/sum.ts`]: sumText(tag),
  ...Object.fromEntries(Array.from({ length: PARTS }, (_, i) => [`${BIG}/part${i}.ts`, partText(tag, i)])),
})
const HOOK_FILES = PARTS + 4
const modFiles = (tag: string): ModFile[] =>
  Object.entries(bigFiles(tag)).flatMap(([path, text]) => (path.startsWith(`${BIG}/`) ? [{ name: path.slice(BIG.length + 1), text }] : []))
const PART = `${BIG}/part3.ts`
const LOGIC = { tool: 'Edit', file_path: PART, old_string: '(n) + 3 +', new_string: '(n) + 30 +' }
const LOOK = { tool: 'Edit', file_path: `${BIG}/card.ts`, old_string: "const SHADE = 'warning'", new_string: "const SHADE = 'error'" }

// Every call of the engine the guard makes while `work` runs, by its noun, in order.
const engineCalls = async (w: W, work: () => Promise<unknown>): Promise<string[]> => {
  const seen: string[] = []
  w.ctl.engineCall = noun => {
    seen.push(noun)
  }
  try {
    await work()
  } finally {
    w.ctl.engineCall = undefined
  }
  return seen
}
// How many times the guard paused, by a call of the engine's clock, once it had read the mod's folder.
const pausesAfterReads = (seen: string[]): number => seen.slice(seen.lastIndexOf('fs.read') + 1).filter(noun => noun === 'clock.now').length
const atLeast = (pauses: number, files: number): string => (pauses >= files ? `a pause for each of ${files} files read` : `${pauses} pauses for ${files} files read`)

test('#4591: a mod file read once is not read again, so judging a change after each file was read on its own reads none of them', () => {
  const files = modFiles('read once')
  const name = 'part3.ts'
  const before = files.find(f => f.name === name)?.text ?? ''
  const after = before.replace(LOGIC.old_string, LOGIC.new_string)
  expect(after).not.toBe(before)
  const start = fileReads()
  for (const f of [...files, { name, text: after }]) drawnParts([f], f.name)
  expect(fileReads() - start).toBe(HOOK_FILES + 1)
  const read = fileReads()
  expect(modHookTsChangeUnread(files, name, before, after)).toBe(undefined)
  expect(`${fileReads() - read} files read again`).toBe('0 files read again')
})

test('#4591: judging an Edit of a hook file in a mod of 28 hook files pauses after each file it reads, and passes the logic edit it passed', withKit, async ($, on) => {
  const w = world($, on, { files: bigFiles('logic') })
  let why = 'not asked'
  const seen = await engineCalls(w, async () => {
    why = refusalOf(await call($, LOGIC))
  })
  expect(why).toBe('')
  expect(w.ran.map(r => r.input.file_path)).toEqual([PART])
  // The mod's files beside the edited one, and that one before and after the edit.
  expect(atLeast(pausesAfterReads(seen), HOOK_FILES + 1)).toBe(`a pause for each of ${HOOK_FILES + 1} files read`)
})

test('#4591: a look change in that mod is still asked about', withKit, async ($, on) => {
  const w = world($, on, { files: bigFiles('look') })
  const why = refusalOf(await call($, LOOK))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain('payload/mods/big-4591/hooks/card.ts')
  expect(w.ran).toEqual([])
})

test('#4591: a change to what a TSX hook file of that mod draws is read with a pause after each file, and is still asked about', withKit, async ($, on) => {
  const w = world($, on, { files: bigFiles('tsx') })
  let why = 'not asked'
  const seen = await engineCalls(w, async () => {
    why = refusalOf(await call($, { tool: 'Edit', file_path: `${BIG}/panel.tsx`, old_string: '<Text bold>', new_string: '<Text dimColor>' }))
  })
  expect(why).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
  // Asking reads more of the disk once the mod is judged, so every pause of the call is counted.
  expect(atLeast(seen.filter(noun => noun === 'clock.now').length, HOOK_FILES + 1)).toBe(`a pause for each of ${HOOK_FILES + 1} files read`)
})

test('#4591: an Edit leaving a bracket open in a hook file of that mod is read with a pause after each file, and passes as it did', withKit, async ($, on) => {
  const w = world($, on, { files: bigFiles('open') })
  let why = 'not asked'
  const seen = await engineCalls(w, async () => {
    why = refusalOf(await call($, { tool: 'Edit', file_path: PART, old_string: '=> part4(n)', new_string: '=> {\n  return part4(n)' }))
  })
  expect(why).toBe('')
  expect(w.ran.map(r => r.input.file_path)).toEqual([PART])
  expect(atLeast(pausesAfterReads(seen), HOOK_FILES)).toBe(`a pause for each of ${HOOK_FILES} files read`)
})

test('#4591: a shell write to a hook file of that mod is read with a pause after each file, before it runs and after, and passes the logic change it passed', withKit, async ($, on) => {
  const files = bigFiles('shell')
  const w = world($, on, { files })
  const left = (files[PART] as string).replace(LOGIC.old_string, LOGIC.new_string)
  w.ctl.shell = { [PART]: left }
  let why = 'not asked'
  const seen = await engineCalls(w, async () => {
    why = refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/(n) + 3 +/(n) + 30 +/' payload/mods/big-4591/hooks/part3.ts" }))
  })
  expect(why).toBe('')
  expect(w.files[PART]).toBe(left)
  // Every file of the mod before the command ran, and the changed one as the command left it.
  const pauses = seen.filter(noun => noun === 'clock.now').length
  expect(atLeast(pauses, HOOK_FILES + 1)).toBe(`a pause for each of ${HOOK_FILES + 1} files read`)
})

test('#4591: an edit whose mod holds a hook file that cannot be read is still held', withKit, async ($, on) => {
  const w = world($, on, { files: bigFiles('unreadable') })
  w.ctl.unreadable = `${BIG}/part9.ts`
  expect(refusalOf(await call($, LOGIC))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
})

test('#4591: an edit whose reading cannot pause, the engine failing its clock, is refused and does not run', withKit, async ($, on) => {
  const w = world($, on, { files: bigFiles('no pause') })
  w.ctl.engineCall = noun => {
    if (noun === 'clock.now') throw new Error('the engine did not answer')
  }
  const why = refusalOf(await call($, LOGIC))
  w.ctl.engineCall = undefined
  expect(why).toContain('the design round guard could not check this call')
  expect(w.ran).toEqual([])
})

// A Bash call whose hook was cut after the command ran is answered from one replay of its result:
// a second read repeats the work behind it and can settle differently (#4044). The catch is taken
// from the guard's own registration and driven as the engine drives it.
type Settled = { result?: unknown; text?: string; isError?: true; deny?: string; context?: string[] }
type BashCatch = ($: unknown, e: { tool: string }, next: ((e: unknown) => Promise<Settled>) & { called: boolean; error?: { kind: string; message?: string } }) => Promise<Settled> | undefined
const bashCatch = (): BashCatch => {
  let caught: BashCatch | undefined
  const on = (event: string, matcher: unknown) => ({
    catch: (c: BashCatch) => void (event === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === 'Bash' && (caught = c)),
  })
  register(on as never, {})
  if (caught === undefined) throw new Error('the guard registered no catch on its tool.call hook for Bash')
  return caught
}
const replaying = (settled: Settled, error: { kind: string; message?: string }) => {
  let reads = 0
  const next = Object.assign(async (_e: unknown): Promise<Settled> => ((reads += 1), settled), { called: true, error })
  return { next, reads: () => reads }
}

test('#4044: a Bash call cut after it ran is read back once, whether it ran or Claude Code stopped it with its hooks worker', async () => {
  const c = bashCatch()
  const ran = replaying({ result: 'ran' }, { kind: 'timeout' })
  const r = await c({}, { tool: 'Bash' }, ran.next)
  expect({ result: r?.result, note: r?.context?.some(s => s.includes('could not check afterwards')), reads: ran.reads() }).toEqual({ result: 'ran', note: true, reads: 1 })
  const words = "The user doesn't want to take this action right now. STOP what you are doing and wait for the user to tell you how to proceed."
  const stopped = replaying({ result: words, text: words, isError: true }, { kind: 'throw', message: 'no answer to a heartbeat within 5000ms: the hooks worker is wedged' })
  const s = await c({}, { tool: 'Bash' }, stopped.next)
  expect({ refused: s?.deny?.includes('Claude Code replaced its hooks worker'), reads: stopped.reads() }).toEqual({ refused: true, reads: 1 })
})
