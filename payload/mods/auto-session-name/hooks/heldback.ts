import type { EngineInterface } from 'claude-code'
import { errorText } from './mod-kit/skew.ts'

const MOD = 'auto-session-name'
const KEPT = 'held:'
const REASONS_MAX = 30
const SESSIONS_MAX = 100
const WHY_MAX = 200
export const CONNECTED = 'connected'

export type HeldBack = { at: number; turn: string | null; why: string }

export const plainWhy = (why: string): string => why.replace(/\/(Users|home)\/[^/\s)]+/g, '~').slice(0, WHY_MAX)

export const reasonsAfter = (was: readonly HeldBack[], next: HeldBack): readonly HeldBack[] =>
  was.at(-1)?.why === next.why || (!was.length && next.why === CONNECTED) ? was : [...was, next].slice(-REASONS_MAX)

let noting: Promise<void> = Promise.resolve()
let connectedAs = ''

const newestAt = (held: unknown): number => {
  const at: unknown = Array.isArray(held) ? held.at(-1)?.at : undefined
  return typeof at === 'number' ? at : -Infinity
}

async function dropOldest($: EngineInterface): Promise<void> {
  const keys = (await $.store.keys()).filter(key => key.startsWith(KEPT))
  if (keys.length <= SESSIONS_MAX) return
  const kept = await Promise.all(keys.map(async key => ({ key, at: newestAt(await $.store.get(key)) })))
  kept.sort((a, b) => Number(a.at < b.at) - Number(a.at > b.at))
  for (const { key } of kept.slice(SESSIONS_MAX)) await $.store.delete(key)
}

async function write($: EngineInterface, why: string, turn: () => Promise<string | null>): Promise<void> {
  try {
    const id = await $.session.id()
    if (why === CONNECTED && connectedAs === id) return
    const key = `${KEPT}${id}`
    const held = await $.store.get(key)
    const was = Array.isArray(held) ? (held as HeldBack[]) : []
    const plain = plainWhy(why)
    if (reasonsAfter(was, { at: 0, turn: null, why: plain }) !== was) {
      await $.store.set(key, [...reasonsAfter(was, { at: await $.clock.now(), turn: await turn(), why: plain })])
      if (!was.length) await dropOldest($)
    }
    connectedAs = why === CONNECTED ? id : ''
  } catch (err) {
    $.ui.log(`${MOD}: could not record why this session is not connected again (${errorText(err, MOD)})`, { to: 'debug' })
  }
}

export function noteHeldBack($: EngineInterface, why: string, turn: () => Promise<string | null>): Promise<void> {
  if (!why) return Promise.resolve()
  noting = noting.then(() => write($, why, turn))
  return noting
}
