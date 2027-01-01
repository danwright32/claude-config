import type { Live } from './mod-kit/liverecord.ts'

export type Seen = { entry: string | null; account: string }
export type Plan = 'fresh' | 'again' | 'none'

export const accountKey = (account: { accountUuid?: string; organizationUuid?: string } | null | undefined): string =>
  account?.accountUuid ? `${account.accountUuid}:${account.organizationUuid ?? ''}` : ''

const PLACEHOLDER = 'derived'
const AUTOMATIC = 'auto'

export const titleOf = (live: Live | null, known: string): string => {
  if (live?.source === AUTOMATIC) return ''
  return live && live.name && live.source !== PLACEHOLDER ? live.name : known
}

export const automaticTitle = (live: Live | null): string => (live?.source === AUTOMATIC ? live.name : '')

export const labelText = (name: string): string => name.replace(/\s+/g, ' ').trim()

export const respaced = (name: string): string => {
  const plain = labelText(name)
  if (plain !== name) return plain
  if (plain.includes(' ')) return plain.replace(' ', '  ')
  return plain.length > 1 && plain.endsWith('.') ? plain.slice(0, -1) : `${plain}.`
}

export type Gap = { account: string; since: number }
export type Opened = { account: string; at: number; count: number }
export type Try = { account: string; outcome: 'asked' | 'connected' | 'opened' | 'failed'; at: number; askedAt?: number; count?: number; isSaid?: boolean }

const DISCONNECTED = '<local-command-stdout>Remote Control disconnected.</local-command-stdout>'

type Appended = { agentId?: string; message: { type: string; name?: string; content: readonly { type: string; text?: unknown }[] } }

export const isDisconnectByHand = (row: Appended): boolean =>
  !row.agentId && row.message.type === 'system' && row.message.name === 'local_command' && row.message.content.some(b => b.type === 'text' && b.text === DISCONNECTED)

export const gapAfter = (before: Gap, account: string, now: number): Gap => (account === before.account ? before : { account, since: now })

const SETTLE_MS = 13_000
const AGAIN_MS = [60_000, 5 * 60_000]
const STEADY_MS = 5 * 60_000

export const isSettled = (gap: Gap, now: number): boolean => now - gap.since >= SETTLE_MS

export const triesOf = (tried: Try | null | undefined): number => (tried ? (tried.count ?? 1) : 0)

export const isLastTry = (tried: Try): boolean => triesOf(tried) > AGAIN_MS.length

export const openedAfter = (tried: Try, now: number): Opened | null =>
  tried.outcome === 'failed' && isLastTry(tried) ? null : { account: tried.account, at: now, count: triesOf(tried) }

export const lostSoon = (opened: Opened | null | undefined, account: string, now: number): Try | null =>
  opened?.account === account && now - opened.at < STEADY_MS ? { ...opened, outcome: 'failed' } : null

export const takesAnswer = (held: Try | null | undefined, tried: Try, outcome: 'connected' | 'failed'): held is Try =>
  held?.account === tried.account && triesOf(held) === triesOf(tried) && (held.outcome !== 'asked' || held.at === tried.at) && held.outcome !== 'opened' && (held.outcome !== 'failed' || outcome === 'connected')

export const mayTry = (tried: Try | null | undefined, now: number): boolean =>
  !tried || (tried.outcome === 'failed' && !isLastTry(tried) && now - tried.at >= (AGAIN_MS[triesOf(tried) - 1] ?? Infinity))

export type Label = { name: string; during: string | null }

export const labelAfter = (before: Label | null | undefined, name: string, entry: string | null): Label =>
  before?.name && name ? { name, during: before.during } : { name, during: entry }

export const isInPlace = (label: Label | null | undefined, entry: string | null): boolean => !!label?.name && (entry === null || label.during !== entry)

export const planFor = (at: { live: Live | null; seen: Seen; account: string; known: string; isLabeled: boolean; isWaiting: boolean; isByHand: boolean }): Plan => {
  const isSwitch = at.account !== at.seen.account
  if (!isSwitch && at.live?.source === PLACEHOLDER && at.known) return 'again'
  const automatic = automaticTitle(at.live)
  if (titleOf(at.live, at.known) || (automatic && !at.isWaiting)) return at.isLabeled ? 'again' : 'none'
  return at.isWaiting || at.isByHand || !isSwitch ? 'none' : 'fresh'
}
