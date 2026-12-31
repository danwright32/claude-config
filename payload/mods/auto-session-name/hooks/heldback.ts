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
let isConnected = false

async function write($: EngineInterface, why: string, turn: () => Promise<string | null>): Promise<void> {
  try {
    const key = `${KEPT}${await $.session.id()}`
    const held = await $.store.get(key)
    const was = Array.isArray(held) ? (held as HeldBack[]) : []
    const plain = plainWhy(why)
    if (reasonsAfter(was, { at: 0, turn: null, why: plain }) !== was) {
      await $.store.set(key, [...reasonsAfter(was, { at: await $.clock.now(), turn: await turn(), why: plain })])
      const kept = was.length ? [] : (await $.store.keys()).filter(k => k.startsWith(KEPT))
      for (const old of kept.slice(0, Math.max(0, kept.length - SESSIONS_MAX))) await $.store.delete(old)
    }
    isConnected = why === CONNECTED
  } catch (err) {
    $.ui.log(`${MOD}: could not record why this session is not connected again (${errorText(err, MOD)})`, { to: 'debug' })
  }
}

export function noteHeldBack($: EngineInterface, why: string, turn: () => Promise<string | null>): Promise<void> {
  if (!why || (why === CONNECTED && isConnected)) return Promise.resolve()
  noting = noting.then(() => write($, why, turn))
  return noting
}

export const readAgain = (): void => void (isConnected = false)
