import { toolParts } from './nightbans.ts'

export type Confirmations = { open: Map<string, string>; told: Map<string, string[]> }
export type DeclineFor = { service: string; tools: string[]; calls: string[] }

export const DECLINED = 'Declined: Dan is asleep (sleep mode), so no confirmation a connected service asks for is answered tonight.'

const UNNAMED = 'a connected service'
const NAME_MAX = 80
const LEAVE_IT =
  'Do not send it again tonight, and do not do the same thing another way: no other tool, command, script or agent. Write a note for the morning report saying what it would do, in words, with no data values. Then go on with other work.'

export const confirmations = (): Confirmations => ({ open: new Map(), told: new Map() })

export const resetConfirmations = (c: Confirmations): void => {
  c.open.clear()
  c.told.clear()
}

export const callOpened = (c: Confirmations, id: string, tool: string): boolean => {
  if (!id || !tool.startsWith('mcp__')) return false
  c.open.set(id, tool)
  return true
}

export const callClosed = (c: Confirmations, id: string): string[] => {
  c.open.delete(id)
  const lines = c.told.get(id) ?? []
  c.told.delete(id)
  return lines
}

const flat = (name: string) => name.toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '')

export const declineFor = (c: Confirmations, server: unknown): DeclineFor => {
  const named = typeof server === 'string' ? server.replace(/\s+/g, ' ').trim() : ''
  const open = [...c.open]
  const to = named ? open.filter(([, tool]) => flat(toolParts(tool).server) === flat(named)) : []
  return { service: named.slice(0, NAME_MAX) || UNNAMED, tools: to.map(([, tool]) => toolParts(tool).name), calls: (to.length ? to : open).map(([id]) => id) }
}

export const tell = (c: Confirmations, calls: readonly string[], line: string): void => {
  for (const id of calls) if (c.open.has(id)) c.told.set(id, [...(c.told.get(id) ?? []), line])
}

const listed = (names: readonly string[]) => (names.length < 2 ? names.join('') : `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`)

export const declinedLine = (service: string, tools: readonly string[], noteFailed: string | null): string => {
  const what =
    tools.length === 1
      ? `Dan is asleep, so sleep mode declined ${service}'s own confirmation for ${tools[0]}. It did not run.`
      : tools.length > 1
        ? `Dan is asleep, so sleep mode declined a confirmation ${service} asked for on its own while ${tools.length} calls to it were open: ${listed(tools)}. It is not known which of them it was for. That one did not run, and this call's own result says whether it is the one.`
        : `Dan is asleep, so sleep mode declined a confirmation ${service} asked for on its own. No open call to ${service} was found, so which call it was for is not known. That call did not run.`
  return `${what} ${LEAVE_IT}${noteFailed === null ? '' : ` It could not be noted for the morning report (${noteFailed}), so say in your final message that it is waiting.`}`
}

export const confirmationNote = (found: Pick<DeclineFor, 'service' | 'tools'>, by: { at: number; by: string; cwd: string }): Record<string, unknown> => ({
  kind: 'confirmation',
  at: by.at,
  by: by.by,
  cwd: by.cwd,
  service: found.service,
  tools: [...found.tools],
})
