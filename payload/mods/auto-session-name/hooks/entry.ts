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

export type Gap = { account: string; looks: number; isSwitched: boolean; since?: number }
export type Try = { account: string; outcome: 'asked' | 'connected' | 'opened' | 'failed'; at: number; count?: number; isSaid?: boolean }

const BY_HAND_LOOKS = 2

export const isByHand = (gap: Gap): boolean => !gap.isSwitched && gap.looks >= BY_HAND_LOOKS

export const gapAfter = (before: Gap, account: string, now: number): Gap =>
  account === before.account ? { ...before, looks: Math.min(before.looks + 1, BY_HAND_LOOKS) } : { account, looks: 0, isSwitched: true, since: now }

const SETTLE_MS = 13_000
const AGAIN_MS = [60_000, 5 * 60_000]

export const isSettled = (gap: Gap, now: number): boolean => gap.since !== undefined && now - gap.since >= SETTLE_MS

export const triesOf = (tried: Try | null | undefined): number => (tried ? (tried.count ?? 1) : 0)

export const isLastTry = (tried: Try): boolean => triesOf(tried) > AGAIN_MS.length

export const takesAnswer = (held: Try | null | undefined, tried: Try, outcome: 'connected' | 'failed'): held is Try =>
  held?.account === tried.account && triesOf(held) === triesOf(tried) && held.outcome !== 'opened' && (held.outcome !== 'failed' || outcome === 'connected')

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
