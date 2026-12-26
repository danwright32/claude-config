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

export const labelText = (name: string): string => name.replace(/\s+/g, ' ').trim()

export const respaced = (name: string): string => {
  const plain = labelText(name)
  if (plain !== name) return plain
  if (plain.includes(' ')) return plain.replace(' ', '  ')
  return plain.length > 1 && plain.endsWith('.') ? plain.slice(0, -1) : `${plain}.`
}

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
