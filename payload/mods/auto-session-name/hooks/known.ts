import type { EngineInterface } from 'claude-code'
import { errorText } from './mod-kit/skew.ts'

const MOD = 'auto-session-name'
const TRIES = 5
const UNSEEN_MS = 60 * 60_000
const AGENT_IS_OVER = new Set(['idle', 'completed', 'failed', 'killed'])

export type Call = { isDialog: boolean; isRunning: boolean; agentId: string | null; at: number; heardBy: string }
export type Known = { copy: string; turn: string | null; calls: Record<string, Call>; keyHolders: string[]; isPromptCovered: boolean; isShellMode: boolean }
export type Heard =
  | { kind: 'loaded'; copy: string }
  | { kind: 'turn'; id: string; copy: string }
  | { kind: 'asks'; id: string; call: Call }
  | { kind: 'agent'; id: string; copy: string }
  | { kind: 'runs'; id: string }
  | { kind: 'ends'; id: string }
  | { kind: 'keys'; site: string; hasKeys: boolean }
  | { kind: 'covered' }
  | { kind: 'edited' }
  | { kind: 'hint'; isShell: boolean }

export const NOTHING_KNOWN: Known = { copy: '', turn: null, calls: {}, keyHolders: [], isPromptCovered: false, isShellMode: false }

const without = (calls: Known['calls'], isGone: (call: Call, id: string) => boolean): Known['calls'] =>
  Object.fromEntries(Object.entries(calls).filter(([id, call]) => !isGone(call, id)))

export const knownAfter = (was: Known, e: Heard): Known => {
  if (e.kind === 'loaded') return { ...was, copy: e.copy }
  if (e.kind === 'turn') return { ...was, turn: e.id, calls: without(was.calls, call => call.agentId === null && call.heardBy !== e.copy) }
  if (e.kind === 'agent') {
    const calls = without(was.calls, call => call.agentId === e.id && call.heardBy !== e.copy)
    return Object.keys(calls).length === Object.keys(was.calls).length ? was : { ...was, calls }
  }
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

const mayAsk = (call: Call): boolean => call.isDialog || !call.isRunning
export const mayStillAsk = (known: Known): boolean => Object.values(known.calls).some(mayAsk)

const ref = { plugin: 'auto-session-name', key: 'known' } as const
let known = NOTHING_KNOWN
let copy = NOTHING_KNOWN.copy
let isRead = false
let isFailing = false
let unsaved: Heard[] = []
let saving: Promise<void> = Promise.resolve()
let save: (() => Promise<unknown>) | null = null
let saveSoon: (() => void) | null = null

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

async function isOver($: EngineInterface, id: string, call: Call, agents: readonly { id: string; status: string }[] | null, now: number): Promise<boolean> {
  const status = agents?.find(agent => agent.id === call.agentId)?.status
  if (status && AGENT_IS_OVER.has(status)) return true
  const rows = call.agentId === null ? await $.session.messages() : await $.session.messages({ agentId: call.agentId })
  if (Array.isArray(rows) && rows.some(row => row.toolUses.some(use => use.tool_use_id === id && use.text !== undefined))) return true
  return agents !== null && call.agentId !== null && !status && now - call.at > UNSEEN_MS
}

export async function dropLostCalls($: EngineInterface): Promise<void> {
  const lost = Object.entries(known.calls).filter(([, call]) => mayAsk(call) && call.heardBy !== copy)
  if (!lost.length) return
  const unread = (err: unknown) => $.ui.log(`${MOD}: could not tell whether a call an earlier copy of this mod heard is over (${errorText(err, MOD)})`, { to: 'debug' })
  const now = await $.clock.now()
  let agents: Awaited<ReturnType<typeof $.agent.list>> | null = null
  try {
    agents = await $.agent.list()
  } catch (err) {
    unread(err)
  }
  for (const [id, call] of lost) {
    try {
      if (await isOver($, id, call, agents, now)) await hear({ kind: 'ends', id })
    } catch (err) {
      unread(err)
    }
  }
}

function takesIn(e: Heard): boolean {
  const after = knownAfter(known, e)
  if (isRead && after === known) return false
  known = after
  unsaved.push(e)
  return true
}

export async function hear(e: Heard): Promise<void> {
  if (takesIn(e)) await save?.()
}

export function hearWhileDrawing(e: Heard): void {
  if (takesIn(e)) saveSoon?.()
}

export function loads($: EngineInterface): Promise<boolean> {
  copy = Math.random().toString(36).slice(2, 10)
  known = NOTHING_KNOWN
  isRead = false
  save = () => catchUp($)
  saveSoon = () => void $.clock.after(0, () => void catchUp($))
  unsaved.push({ kind: 'loaded', copy })
  return catchUp($)
}
