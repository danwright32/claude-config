export type Live = { entry: string | null; name: string; source: string; isWaiting: boolean }
export type LiveIo = {
  home: () => Promise<string | undefined>
  id: () => Promise<string>
  list: (dir: string) => Promise<readonly { name: string; mtimeMs: number }[]>
  read: (path: string) => Promise<string>
}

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
  return { entry: word(record.bridgeSessionId) || null, name: word(record.name), source: word(record.nameSource), isWaiting: record.status === 'waiting' }
}

export const liveRecord = async (io: LiveIo): Promise<Live | null> => {
  const [home, id] = await Promise.all([io.home(), io.id()])
  if (!home) return null
  const dir = `${home}/.claude/sessions`
  const files = (await io.list(dir).catch(() => [])).filter(file => /^\d+\.json$/.test(file.name)).sort((a, b) => b.mtimeMs - a.mtimeMs)
  for (const file of files) {
    const live = liveOf(await io.read(`${dir}/${file.name}`).catch(() => ''), id)
    if (live) return live
  }
  return null
}
