import type { EngineInterface } from 'claude-code'
import { errorText } from './mod-kit/skew.ts'

const MOD = 'auto-session-name'
const TRIES = 5

export type Call = { isDialog: boolean; isRunning: boolean; isMain: boolean; heardBy: string }
export type Known = { copy: string; turn: string | null; calls: Record<string, Call>; keyHolders: string[]; isPromptCovered: boolean; isShellMode: boolean }
export type Heard =
  | { kind: 'loaded'; copy: string }
  | { kind: 'turn'; id: string; copy: string }
  | { kind: 'asks'; id: string; call: Call }
  | { kind: 'runs' | 'ends'; id: string }
  | { kind: 'keys'; site: string; hasKeys: boolean }
  | { kind: 'covered' | 'edited' }
  | { kind: 'hint'; isShell: boolean }

export const NOTHING_KNOWN: Known = { copy: '', turn: null, calls: {}, keyHolders: [], isPromptCovered: false, isShellMode: false }

const without = (calls: Known['calls'], isGone: (call: Call, id: string) => boolean): Known['calls'] =>
  Object.fromEntries(Object.entries(calls).filter(([id, call]) => !isGone(call, id)))

export const knownAfter = (was: Known, e: Heard): Known => {
  if (e.kind === 'loaded') return { ...was, copy: e.copy }
  if (e.kind === 'turn') return { ...was, turn: e.id, calls: without(was.calls, call => call.isMain && call.heardBy !== e.copy) }
  if (e.kind === 'asks') return { ...was, calls: { ...was.calls, [e.id]: e.call } }
  if (e.kind === 'runs') {
    const call = was.calls[e.id]
    return call && !call.isRunning ? { ...was, calls: { ...was.calls, [e.id]: { ...call, isRunning: true } } } : was
  }
  if (e.kind === 'ends') return was.calls[e.id] ? { ...was, calls: without(was.calls, (_, id) => id === e.id) } : was
  if (e.kind === 'keys') {
    if (was.keyHolders.includes(e.site) === e.hasKeys) return was
    return { ...was, keyHolders: e.hasKeys ? [...was.keyHolders, e.site] : was.keyHolders.filter(site => site !== e.site) }
  }
  if (e.kind === 'covered') return was.isPromptCovered ? was : { ...was, isPromptCovered: true }
  if (e.kind === 'edited') return was.isPromptCovered || was.keyHolders.length ? { ...was, isPromptCovered: false, keyHolders: [] } : was
  return was.isPromptCovered || was.isShellMode !== e.isShell ? { ...was, isPromptCovered: false, isShellMode: e.isShell } : was
}

export const mayStillAsk = (known: Known): boolean => Object.values(known.calls).some(call => call.isDialog || !call.isRunning)

const ref = { plugin: 'auto-session-name', key: 'known' } as const
let known = NOTHING_KNOWN
let copy = NOTHING_KNOWN.copy
let isRead = false
let isFailing = false
let unsaved: Heard[] = []
let saving: Promise<void> = Promise.resolve()
let save: (() => Promise<unknown>) | null = null

export const knownNow = (): Known => known
export const thisCopy = (): string => copy

async function saveAll($: EngineInterface): Promise<void> {
  for (let i = 0; i < TRIES; i += 1) {
    const heard = [...unsaved]
    const held = await $.state.get(ref)
    const before = held.value ?? NOTHING_KNOWN
    const after = heard.reduce(knownAfter, before)
    if (after !== before && !(await $.state.set(ref, after, { ifVersion: held.version })).isSet) continue
    unsaved = unsaved.slice(heard.length)
    known = unsaved.reduce(knownAfter, after)
    isRead = true
    isFailing = false
    return
  }
  throw new Error('it kept changing underneath five writes in a row')
}

export async function catchUp($: EngineInterface): Promise<boolean> {
  let isDone = true
  saving = saving.then(() => saveAll($)).catch((err: unknown) => {
    isDone = false
    if (isFailing) return
    isFailing = true
    $.ui.log(`${MOD}: could not keep what is running for a copy of this mod loaded later (${errorText(err, MOD)})`, { to: 'debug' })
  })
  await saving
  return isDone
}

export async function hear(e: Heard): Promise<void> {
  const after = knownAfter(known, e)
  if (isRead && after === known) return
  known = after
  unsaved.push(e)
  await save?.()
}

export function loads($: EngineInterface): Promise<boolean> {
  copy = Math.random().toString(36).slice(2, 10)
  known = NOTHING_KNOWN
  isRead = false
  save = () => catchUp($)
  unsaved.push({ kind: 'loaded', copy })
  return catchUp($)
}
