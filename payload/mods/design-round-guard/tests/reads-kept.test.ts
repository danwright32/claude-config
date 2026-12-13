import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { READS_KEPT_CHARS, drawnParts, fileReads, modHookTsChangeUnread, readEach, readWith, type ModFile } from '../hooks/rules.ts'

// The reading of a mod's hook file is kept by the file's name and text, and a mod is read ahead of a
// rule one file at a time (#4591, worker-held.test.ts has why). These hold the reading itself: a
// kept reading answers every rule exactly as a first one does, and is let go oldest first.

// Each file's text carries `tag`, so one test's files are never ones another test's reading kept.
const mod = (tag: string): ModFile[] => [
  { name: 'card.ts', text: `// ${tag}\nconst SHADE = 'warning'\nexport const cardLines = (heading: string) => [[{ text: heading, color: SHADE }]]\n` },
  { name: 'count.ts', text: `// ${tag}\nexport const count = (n: number): number => n + 4591\n` },
  { name: 'guard.ts', text: `// ${tag}\nimport type { EngineInterface } from 'claude-code'\nexport const refuse = async ($: EngineInterface) => {\n  await $.ui.toast('Blocked a command that would print a secret.')\n}\n` },
  {
    name: 'register.ts',
    text: `// ${tag}\nimport type { Register } from 'claude-code'\nimport { cardLines } from './card.ts'\nimport { count } from './count.ts'\n\nexport const register: Register = on => {\n  on('session.start', async ($, e, next) => {\n    if (count(1) > 0) await $.modkit.bandRow({ mod: 'kept-4591', id: 'steps', slot: 'steps', lines: cardLines('Steps') as never })\n    return next(e)\n  })\n}\n`,
  },
]
const textOf = (files: readonly ModFile[], name: string): string => files.find(f => f.name === name)?.text ?? ''
// What a rule answers asked twice, and how many files each asking read.
const twice = <T>(ask: () => T): { first: T; second: T; read: number; again: number } => {
  const start = fileReads()
  const first = ask()
  const read = fileReads() - start
  const second = ask()
  return { first, second, read, again: fileReads() - start - read }
}

test('#4591: the files read to judge a change are the mod\'s others and each side of the changed one, a side not there read as a file with no text', () => {
  const files = [
    { name: 'a.ts', text: 'A' },
    { name: 'b.ts', text: 'B' },
  ]
  expect(readWith(files, 'b.ts', 'B before', undefined)).toEqual([
    { name: 'a.ts', text: 'A' },
    { name: 'b.ts', text: 'B before' },
    { name: 'b.ts', text: '' },
  ])
  expect(readWith(files, 'c.ts')).toEqual(files)
})

test('#4591: a mod read ahead pauses once after each file it reads and never for one whose reading is kept, and the rule asked after it reads none', async () => {
  const files = mod('read ahead')
  const before = textOf(files, 'count.ts')
  const after = before.replace('n + 4591', 'n + 4592')
  const start = fileReads()
  // How many files had been read by each pause.
  const pausedAt: number[] = []
  const pause = async () => {
    pausedAt.push(fileReads() - start)
  }
  await readEach(readWith(files, 'count.ts', before, after), pause)
  expect(pausedAt).toEqual([1, 2, 3, 4, 5])
  await readEach(readWith(files, 'count.ts', before, after), pause)
  expect(pausedAt).toEqual([1, 2, 3, 4, 5])
  expect(modHookTsChangeUnread(files, 'count.ts', before, after)).toBe(undefined)
  expect(`${fileReads() - start} files read`).toBe('5 files read')
})

test('#4591: a kept reading answers as the first did: a logic change passes, a look change is held, new words for a message are named, and a mod with a file no reader follows is held', () => {
  const files = mod('answers')
  const change = (name: string, from: string, to: string, among: readonly ModFile[] = files) => {
    const before = textOf(among, name)
    expect(before).toContain(from)
    return twice(() => modHookTsChangeUnread(among, name, before, before.replace(from, to)))
  }
  const logic = change('count.ts', 'n + 4591', 'n + 4592')
  expect([logic.first, logic.second]).toEqual([undefined, undefined])
  expect(logic.read > 0 && logic.again === 0).toBe(true)
  const look = change('card.ts', "'warning'", "'error'")
  expect([look.first, look.second]).toEqual([{ look: true }, { look: true }])
  expect(look.read > 0 && look.again === 0).toBe(true)
  const words = change('guard.ts', 'Blocked a command', 'Stopped a command')
  expect(Object.keys(words.first ?? {})).toEqual(['words'])
  expect(words.second).toEqual(words.first)
  expect(words.read > 0 && words.again === 0).toBe(true)
  // A bracket left open in another file: no reader follows it, and that answer is kept too.
  const broken = [...files, { name: 'broken.ts', text: '// answers\nexport const broken = (n: number) => {\n' }]
  const held = change('count.ts', 'n + 4591', 'n + 4593', broken)
  expect([held.first, held.second]).toEqual([{ look: true }, { look: true }])
  expect(held.read > 0 && held.again === 0).toBe(true)
})

test('#4591: once more text is kept than READS_KEPT_CHARS the readings asked for longest ago are let go, and the newest stays though it alone holds more', () => {
  const padded = (name: string, chars: number): ModFile => {
    const line = `// ${name} holds nothing but this line, again and again\n`
    return { name: `${name}.ts`, text: `export const ${name} = 4591\n${line.repeat(Math.ceil(chars / line.length))}` }
  }
  // Any two of these fit in what is kept, and three do not.
  const [a, b, c] = ['a', 'b', 'c'].map(name => padded(`kept${name}`, READS_KEPT_CHARS * 0.45)) as [ModFile, ModFile, ModFile]
  const reads = (f: ModFile): number => {
    const start = fileReads()
    drawnParts([f], f.name)
    return fileReads() - start
  }
  expect([reads(a), reads(b), reads(a), reads(c)]).toEqual([1, 1, 0, 1])
  // b was asked for longest ago, so it went; a and c stayed.
  expect([reads(a), reads(c), reads(b)]).toEqual([0, 0, 1])
  const whole = padded('keptwhole', READS_KEPT_CHARS + 1)
  expect([reads(whole), reads(whole)]).toEqual([1, 0])
})

test('#4591: a pause that fails fails the reading ahead, so its caller never goes on to judge', async () => {
  let why = 'the reading went on'
  try {
    await readEach(mod('failing pause'), async () => {
      throw new Error('the engine did not answer')
    })
  } catch (err) {
    why = (err as Error).message
  }
  expect(why).toBe('the engine did not answer')
})
