export type Live = { entry: string | null; name: string; source: string }
export type Seen = { entry: string | null; account: string }
export type Plan = 'fresh' | 'again' | 'none'

const word = (v: unknown) => (typeof v === 'string' ? v.trim() : '')

export const liveOf = (text: string, sessionId: string): Live | null => {
  let parsed: unknown
  try {
    parsed = JSON.parse(text)
  } catch {
    return null
  }
  if (typeof parsed !== 'object' || parsed === null) return null
  const record = parsed as Record<string, unknown>
  if (record.sessionId !== sessionId) return null
  return { entry: word(record.bridgeSessionId) || null, name: word(record.name), source: word(record.nameSource) }
}

export const accountKey = (account: { accountUuid?: string; organizationUuid?: string } | null | undefined): string =>
  account?.accountUuid ? `${account.accountUuid}:${account.organizationUuid ?? ''}` : ''

const PLACEHOLDER = 'derived'
const AUTOMATIC = 'auto'

export const titleOf = (live: Live | null, known: string): string => {
  if (live?.source === AUTOMATIC) return ''
  return live && live.name && live.source !== PLACEHOLDER ? live.name : known
}

export const automaticTitle = (live: Live | null): string => (live?.source === AUTOMATIC ? live.name : '')

export const planFor = (at: { live: Live | null; seen: Seen; account: string; known: string; made: readonly string[]; isWaiting: boolean; isByHand: boolean }): Plan => {
  if (at.account === at.seen.account) return at.live?.source === PLACEHOLDER && at.known ? 'again' : 'none'
  const title = titleOf(at.live, at.known)
  if (!title) return (at.isWaiting && !automaticTitle(at.live)) || at.isByHand ? 'none' : 'fresh'
  return at.made.includes(title) && !at.isByHand ? 'fresh' : 'again'
}
