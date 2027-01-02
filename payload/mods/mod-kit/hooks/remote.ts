import type { EngineInterface, On } from 'claude-code'
import { liveRecord } from './liverecord.ts'

const isOffByHand = async ($: EngineInterface): Promise<boolean | null> => {
  try {
    const [noted, id] = await Promise.all([$.state.get({ plugin: 'auto-session-name', key: 'record' } as never), $.session.id()])
    const rec = (noted as { value?: { sessionId?: unknown; offByHandAt?: unknown } | null }).value
    return rec?.sessionId === id && !!rec?.offByHandAt
  } catch {
    return null
  }
}

const whyHeld = (live: { entry: string | null } | null, isOff: boolean | null): string => {
  if (!live) return 'this session is in no record that could be read'
  if (live.entry) return 'this session is connected already, where it would only open a menu'
  if (isOff === null) return 'whether this session was disconnected by hand could not be read'
  return isOff ? 'this session was disconnected by hand' : ''
}

export const registerRemote = (on: On) => {
  on('command.run', { command: 'remote-control' }, async ($, e, next) => {
    if (e.origin.kind !== 'plugin') return next(e)
    const live = await liveRecord({
      home: () => $.env.get('HOME'),
      id: () => $.session.id(),
      list: dir => $.fs.list(dir),
      read: path => $.fs.read(path),
    }).catch(() => null)
    const why = whyHeld(live, await isOffByHand($))
    if (!why) return next(e)
    $.ui.log(`mod-kit: a mod's /remote-control was held, since ${why}`, { to: 'debug' })
    return { text: '' }
  })
}
