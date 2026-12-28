// The work code does in regular expressions, counted rather than timed, so what else the machine is
// running cannot move it (#3924). Inside workOf(), every pattern handed through counted()
// (hooks/counted.ts) has its exec, and so every test, match, matchAll, search, replace and split that
// calls it, run a second time on a plain backtracking matcher that counts one step for each
// instruction it executes, each character a repeated class passes over, and each choice it backs out
// of. What the code receives is always the engine's own answer: the matcher only counts, and an
// answer of its that differs from the engine's throws, so a count is never of a different path
// through the code. Lookbehind is matched backwards, as the language specifies and as the engine
// does, since the cost of a look behind lies in how far it reads.
//
// The test runner locks RegExp.prototype, so the counting exec is put on each pattern itself, for
// the window only. matchAll and split run on a copy of the pattern they make through its
// constructor's species, so the pattern is also given a species that marks each copy.
//
// Supported: alternation, groups, lookahead and lookbehind, classes, the escapes \b \B \d \D \s \S \w
// \W, greedy and lazy quantifiers, and the flags g, i, m and y. Anything else throws when compiled.

import { counting } from '../hooks/counted.ts'

type Test = (c: number) => boolean

type Node =
  | { t: 'alt'; alts: Node[][] }
  | { t: 'char'; test: Test }
  | { t: 'group'; cap: number; body: Node }
  | { t: 'look'; behind: boolean; neg: boolean; body: Node }
  | { t: 'quant'; node: Node; min: number; max: number; greedy: boolean }
  | { t: 'bol' }
  | { t: 'eol' }
  | { t: 'wb'; neg: boolean }

type Op =
  | { op: 'char'; test: Test; ascii: Uint8Array }
  | { op: 'loop'; test: Test; ascii: Uint8Array; min: number; max: number; greedy: boolean }
  | { op: 'split'; a: number; b: number }
  | { op: 'jmp'; to: number }
  | { op: 'save'; slot: number }
  | { op: 'clear'; from: number; to: number }
  | { op: 'bol' }
  | { op: 'eol' }
  | { op: 'wb'; neg: boolean }
  | { op: 'look'; prog: Prog; neg: boolean }
  | { op: 'match' }

type Prog = { ops: Op[]; dir: 1 | -1 }
type Compiled = { prog: Prog; slots: number; multiline: boolean }

const isLineEnd = (c: number) => c === 10 || c === 13 || c === 0x2028 || c === 0x2029
const isDigit = (c: number) => c >= 48 && c <= 57
const isWord = (c: number) => (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || isDigit(c) || c === 95
const SPACES = [9, 10, 11, 12, 13, 32, 0xa0, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff]
const isSpace = (c: number) => SPACES.includes(c) || (c >= 0x2000 && c <= 0x200a)
const CONTROL: Record<string, number> = { n: 10, t: 9, r: 13, f: 12, v: 11 }

// The language's Canonicalize for a pattern without the u flag.
const canon = (c: number): number => {
  const upper = String.fromCharCode(c).toUpperCase()
  if (upper.length !== 1) return c
  const u = upper.charCodeAt(0)
  return c >= 128 && u < 128 ? c : u
}
const lower = (c: number): number => {
  const l = String.fromCharCode(c).toLowerCase()
  return l.length === 1 ? l.charCodeAt(0) : c
}

const parse = (source: string, icase: boolean): { node: Node; groups: number } => {
  let i = 0
  let groups = 0
  const fail = (why: string): never => {
    throw new Error(`regex-work cannot count /${source}/: ${why} at ${i}`)
  }
  const literal = (c: number): Test => {
    if (!icase) return x => x === c
    const k = canon(c)
    return x => x === c || canon(x) === k
  }
  const hex = (width: number): number => {
    const digits = source.substring(i, i + width)
    let code = 0
    for (let k = 0; k < digits.length; k++) {
      const h = digits.charCodeAt(k)
      const v = isDigit(h) ? h - 48 : h >= 97 && h <= 102 ? h - 87 : h >= 65 && h <= 70 ? h - 55 : -1
      if (v < 0) return fail('a malformed hex escape')
      code = code * 16 + v
    }
    if (digits.length !== width) return fail('a short hex escape')
    i += width
    return code
  }
  // An escape, as a set of characters, as one character (which can bound a range in a class), or as
  // an assertion; in a class, \b is a backspace.
  const escape = (inClass: boolean): { test: Test; code: number | null } | 'b' | 'B' => {
    const c = source[i++]
    if (c === undefined) return fail('a trailing backslash')
    const set = (test: Test) => ({ test, code: null })
    const one = (code: number) => ({ test: literal(code), code })
    switch (c) {
      case 'd': return set(isDigit)
      case 'D': return set(x => !isDigit(x))
      case 'w': return set(isWord)
      case 'W': return set(x => !isWord(x))
      case 's': return set(isSpace)
      case 'S': return set(x => !isSpace(x))
      case 'b': return inClass ? one(8) : 'b'
      case 'B': return inClass ? fail('\\B in a class') : 'B'
      case 'u': return one(hex(4))
      case 'x': return one(hex(2))
      default:
        if (CONTROL[c] !== undefined) return one(CONTROL[c] as number)
        if (isDigit(c.charCodeAt(0)) || c === 'c' || c === 'k' || c === 'p' || c === 'P') return fail(`the escape \\${c}`)
        return one(c.charCodeAt(0))
    }
  }
  // One member of a class: a character, with the code it can bound a range by, or a set.
  const member = (): { test: Test; code: number | null } => {
    if (source[i] !== '\\') {
      const code = source.charCodeAt(i++)
      return { test: literal(code), code }
    }
    i++
    const e = escape(true)
    return typeof e === 'string' ? fail('an assertion in a class') : e
  }
  const charClass = (): Test => {
    const negate = source[i] === '^'
    if (negate) i++
    const members: Test[] = []
    while (i < source.length && source[i] !== ']') {
      const lo = member()
      if (source[i] === '-' && i + 1 < source.length && source[i + 1] !== ']') {
        i++
        const hi = member()
        if (lo.code === null || hi.code === null) return fail('a range bounded by a set')
        const [from, to] = [lo.code, hi.code]
        if (to < from) return fail('a range out of order')
        members.push(icase ? x => (x >= from && x <= to) || (canon(x) >= from && canon(x) <= to) || (lower(x) >= from && lower(x) <= to) : x => x >= from && x <= to)
      } else members.push(lo.test)
    }
    if (source[i] !== ']') return fail('an unclosed class')
    i++
    const has: Test = x => members.some(m => m(x))
    return negate ? x => !has(x) : has
  }
  const quantified = (node: Node): Node => {
    let min: number
    let max: number
    const c = source[i]
    if (c === '*') [min, max] = [0, Number.POSITIVE_INFINITY]
    else if (c === '+') [min, max] = [1, Number.POSITIVE_INFINITY]
    else if (c === '?') [min, max] = [0, 1]
    else if (c === '{') {
      let j = i + 1
      let a = ''
      while (isDigit(source.charCodeAt(j))) a += source[j++]
      let b = a
      if (source[j] === ',') {
        j++
        b = ''
        while (isDigit(source.charCodeAt(j))) b += source[j++]
      }
      if (a === '' || source[j] !== '}') return node
      min = Number(a)
      max = b === '' ? Number.POSITIVE_INFINITY : Number(b)
      i = j
    } else return node
    i++
    let greedy = true
    if (source[i] === '?') {
      greedy = false
      i++
    }
    if (node.t === 'bol' || node.t === 'eol' || node.t === 'wb' || node.t === 'look') return fail('a quantified assertion')
    return { t: 'quant', node, min, max, greedy }
  }
  const atom = (): Node => {
    const c = source[i++]
    switch (c) {
      case '(': {
        let node: Node
        if (source[i] === '?') {
          const kind = source.substring(i, i + 3)
          if (kind.startsWith('?:')) {
            i += 2
            node = alternation()
          } else if (kind.startsWith('?=') || kind.startsWith('?!')) {
            i += 2
            node = { t: 'look', behind: false, neg: kind[1] === '!', body: alternation() }
          } else if (kind === '?<=' || kind === '?<!') {
            i += 3
            node = { t: 'look', behind: true, neg: kind[2] === '!', body: alternation() }
          } else return fail('a named group')
        } else {
          const cap = ++groups
          node = { t: 'group', cap, body: alternation() }
        }
        if (source[i++] !== ')') return fail('an unclosed group')
        return node
      }
      case '[': return { t: 'char', test: charClass() }
      case '.': return { t: 'char', test: x => !isLineEnd(x) }
      case '^': return { t: 'bol' }
      case '$': return { t: 'eol' }
      case '\\': {
        const e = escape(false)
        if (e === 'b' || e === 'B') return { t: 'wb', neg: e === 'B' }
        return { t: 'char', test: e.test }
      }
      case '*':
      case '+':
      case '?': return fail('a quantifier with nothing before it')
      case undefined: return fail('the end of the pattern')
      default: return { t: 'char', test: literal(c.charCodeAt(0)) }
    }
  }
  const sequence = (): Node[] => {
    const items: Node[] = []
    while (i < source.length && source[i] !== '|' && source[i] !== ')') items.push(quantified(atom()))
    return items
  }
  const alternation = (): Node => {
    const alts = [sequence()]
    while (source[i] === '|') {
      i++
      alts.push(sequence())
    }
    return { t: 'alt', alts }
  }
  const node = alternation()
  if (i !== source.length) fail('an unmatched closing bracket')
  return { node, groups }
}

const nullable = (node: Node): boolean => {
  switch (node.t) {
    case 'alt': return node.alts.some(seq => seq.every(nullable))
    case 'char': return false
    case 'group': return nullable(node.body)
    case 'quant': return node.min === 0 || nullable(node.node)
    default: return true
  }
}
const capsIn = (node: Node, found: number[]): number[] => {
  if (node.t === 'group') found.push(node.cap)
  if (node.t === 'alt') for (const seq of node.alts) for (const n of seq) capsIn(n, found)
  if (node.t === 'group' || node.t === 'look') capsIn(node.body, found)
  if (node.t === 'quant') capsIn(node.node, found)
  return found
}

// A test answered for the first 128 characters once, at compile time.
const asciiOf = (test: Test): Uint8Array => {
  const table = new Uint8Array(128)
  for (let c = 0; c < 128; c++) table[c] = test(c) ? 1 : 0
  return table
}

const compile = (root: Node, dir: 1 | -1): Prog => {
  const ops: Op[] = []
  const emit = (node: Node): void => {
    switch (node.t) {
      case 'char':
        ops.push({ op: 'char', test: node.test, ascii: asciiOf(node.test) })
        return
      case 'bol':
      case 'eol':
        ops.push({ op: node.t })
        return
      case 'wb':
        ops.push({ op: 'wb', neg: node.neg })
        return
      case 'look':
        ops.push({ op: 'look', prog: compile(node.body, node.behind ? -1 : 1), neg: node.neg })
        return
      case 'group':
        ops.push({ op: 'save', slot: 2 * node.cap + (dir > 0 ? 0 : 1) })
        emit(node.body)
        ops.push({ op: 'save', slot: 2 * node.cap + (dir > 0 ? 1 : 0) })
        return
      case 'alt': {
        const ends: { op: 'jmp'; to: number }[] = []
        node.alts.forEach((seq, k) => {
          const last = k === node.alts.length - 1
          const split = { op: 'split' as const, a: ops.length + 1, b: -1 }
          if (!last) ops.push(split)
          for (const item of dir > 0 ? seq : [...seq].reverse()) emit(item)
          if (!last) {
            const jmp = { op: 'jmp' as const, to: -1 }
            ends.push(jmp)
            ops.push(jmp)
            split.b = ops.length
          }
        })
        for (const jmp of ends) jmp.to = ops.length
        return
      }
      case 'quant': {
        const { node: body, min, max, greedy } = node
        if (body.t === 'char') {
          ops.push({ op: 'loop', test: body.test, ascii: asciiOf(body.test), min, max, greedy })
          return
        }
        if (nullable(body)) throw new Error('regex-work cannot count a quantified group that can match nothing')
        const caps = capsIn(body, [])
        const once = () => {
          if (caps.length) ops.push({ op: 'clear', from: 2 * Math.min(...caps), to: 2 * Math.max(...caps) + 1 })
          emit(body)
        }
        for (let k = 0; k < min; k++) once()
        if (max === Number.POSITIVE_INFINITY) {
          const top = ops.length
          const split = { op: 'split' as const, a: -1, b: -1 }
          ops.push(split)
          once()
          ops.push({ op: 'jmp', to: top })
          if (greedy) [split.a, split.b] = [top + 1, ops.length]
          else [split.a, split.b] = [ops.length, top + 1]
          return
        }
        const splits: { op: 'split'; a: number; b: number }[] = []
        for (let k = min; k < max; k++) {
          const split = { op: 'split' as const, a: ops.length + 1, b: -1 }
          splits.push(split)
          ops.push(split)
          once()
        }
        for (const split of splits) {
          const into = split.a
          if (greedy) split.b = ops.length
          else [split.a, split.b] = [ops.length, into]
        }
        return
      }
    }
  }
  emit(root)
  ops.push({ op: 'match' })
  return { ops, dir }
}

type Choice =
  | { k: 0; pc: number; pos: number; caps: number[] }
  | { k: 1; pc: number; base: number; n: number; min: number; caps: number[] }
  | { k: 2; pc: number; base: number; n: number; max: number; test: Test; ascii: Uint8Array; caps: number[] }

let steps = 0

// The character read from `p` going in `dir`, or -1 past an end.
const read = (text: string, dir: 1 | -1, p: number): number => (dir > 0 ? (p < text.length ? text.charCodeAt(p) : -1) : p > 0 ? text.charCodeAt(p - 1) : -1)
const passes = (o: { test: Test; ascii: Uint8Array }, c: number): boolean => (c < 128 ? o.ascii[c] === 1 : c >= 0 && o.test(c))

const run = (prog: Prog, text: string, start: number, capsAtStart: number[], multiline: boolean, top = false): number[] | null => {
  const { ops, dir } = prog
  const len = text.length
  const stack: Choice[] = []
  let pc = 0
  let pos = start
  let caps = capsAtStart
  for (;;) {
    steps++
    const o = ops[pc] as Op
    let ok = true
    switch (o.op) {
      case 'char': {
        const c = read(text, dir, pos)
        if (c >= 0 && passes(o, c)) {
          pos += dir
          pc++
        } else ok = false
        break
      }
      case 'loop': {
        let n = 0
        const want = o.greedy ? o.max : o.min
        while (n < want) {
          const c = read(text, dir, pos + n * dir)
          if (c < 0 || !passes(o, c)) break
          n++
          steps++
        }
        if (n < o.min) {
          ok = false
          break
        }
        if (o.greedy && n > o.min) stack.push({ k: 1, pc: pc + 1, base: pos, n, min: o.min, caps })
        if (!o.greedy && n < o.max) stack.push({ k: 2, pc: pc + 1, base: pos, n, max: o.max, test: o.test, ascii: o.ascii, caps })
        pos += n * dir
        pc++
        break
      }
      case 'split':
        stack.push({ k: 0, pc: o.b, pos, caps })
        pc = o.a
        break
      case 'jmp':
        pc = o.to
        break
      case 'save':
        caps = caps.slice()
        caps[o.slot] = pos
        pc++
        break
      case 'clear':
        caps = caps.slice()
        for (let s = o.from; s <= o.to; s++) caps[s] = -1
        pc++
        break
      case 'bol':
        if (pos === 0 || (multiline && isLineEnd(text.charCodeAt(pos - 1)))) pc++
        else ok = false
        break
      case 'eol':
        if (pos === len || (multiline && isLineEnd(text.charCodeAt(pos)))) pc++
        else ok = false
        break
      case 'wb': {
        const a = pos > 0 && isWord(text.charCodeAt(pos - 1))
        const b = pos < len && isWord(text.charCodeAt(pos))
        if ((a !== b) !== o.neg) pc++
        else ok = false
        break
      }
      case 'look': {
        const found = run(o.prog, text, pos, caps, multiline)
        if (o.neg ? found !== null : found === null) ok = false
        else {
          if (found && !o.neg) caps = found
          pc++
        }
        break
      }
      case 'match':
        if (!top) return caps
        caps = caps.slice()
        caps[0] = start
        caps[1] = pos
        return caps
    }
    // Backing out: the last choice is taken up again, a greedy repeat giving back one character or a
    // lazy one taking one more.
    while (!ok) {
      const c = stack.pop()
      if (c === undefined) return null
      steps++
      if (c.k === 0) {
        pc = c.pc
        pos = c.pos
      } else if (c.k === 1) {
        c.n--
        if (c.n > c.min) stack.push(c)
        pc = c.pc
        pos = c.base + c.n * dir
      } else {
        const next = read(text, dir, c.base + c.n * dir)
        if (next < 0 || !passes(c, next)) continue
        c.n++
        if (c.n < c.max) stack.push(c)
        pc = c.pc
        pos = c.base + c.n * dir
      }
      caps = c.caps
      ok = true
    }
  }
}

const compiled = new Map<string, Compiled>()
const compiledFor = (rx: RegExp): Compiled => {
  const key = `${rx.flags}/${rx.source}`
  let found = compiled.get(key)
  if (!found) {
    for (const flag of rx.flags) if (!'gimy'.includes(flag)) throw new Error(`regex-work cannot count the flag ${flag}`)
    const { node, groups } = parse(rx.source, rx.ignoreCase)
    found = { prog: compile(node, 1), slots: 2 * (groups + 1), multiline: rx.multiline }
    compiled.set(key, found)
  }
  return found
}

const nativeExec = RegExp.prototype.exec

function countedExec(this: RegExp, input: string): RegExpExecArray | null {
  const text = String(input)
  const from = this.global || this.sticky ? this.lastIndex : 0
  const { prog, slots, multiline } = compiledFor(this)
  let caps: number[] | null = null
  let start = from
  const none = new Array<number>(slots).fill(-1)
  const first = prog.ops[0] as Op
  for (; start <= text.length; start++) {
    // A program that starts by reading one character, at a start where it is not there, fails in one
    // step: counted here as run() would count it, without the call.
    if (first.op === 'char') {
      const c = read(text, 1, start)
      if (c < 0 || !passes(first, c)) {
        steps++
        if (this.sticky) break
        continue
      }
    }
    caps = run(prog, text, start, none, multiline, true)
    if (caps || this.sticky) break
  }
  const native = nativeExec.call(this, text)
  let ours: (string | undefined)[] | null = null
  if (caps) {
    const got = caps
    ours = []
    for (let g = 0; 2 * g < slots; g++) {
      const [a, b] = [got[2 * g] ?? -1, got[2 * g + 1] ?? -1]
      ours.push(a < 0 || b < 0 ? undefined : text.substring(a, b))
    }
  }
  const same = native === null ? ours === null : ours !== null && native.index === start && ours.length === native.length && ours.every((v, g) => v === native[g])
  if (!same) throw new Error(`regex-work disagrees with the engine on /${this.source}/${this.flags} from ${from}: the engine found ${JSON.stringify(native && [native.index, ...native])}, the counter ${JSON.stringify(ours && [start, ...ours])}`)
  return native
}

/** The steps the patterns handed through counted() inside `body` take, counted on the matcher above. */
export const workOf = (body: () => void): number => {
  if (counting.mark) throw new Error('regex-work: a count is already open')
  const marked: RegExp[] = []
  const species = { [Symbol.species]: CountedCopy }
  function CountedCopy(source: RegExp | string, flags?: string): RegExp {
    const copy = new RegExp(source, flags)
    mark(copy)
    return copy
  }
  const mark = (rx: RegExp): void => {
    if (Object.hasOwn(rx, 'exec')) return
    Object.defineProperty(rx, 'exec', { value: countedExec, configurable: true, writable: true })
    Object.defineProperty(rx, 'constructor', { value: species, configurable: true, writable: true })
    marked.push(rx)
  }
  steps = 0
  counting.mark = mark
  try {
    body()
  } finally {
    counting.mark = null
    for (const rx of marked) {
      delete (rx as { exec?: unknown }).exec
      delete (rx as { constructor?: unknown }).constructor
    }
  }
  return steps
}
