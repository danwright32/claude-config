import type { On } from 'claude-code'
import { liveRecord } from './liverecord.ts'

export const registerRemote = (on: On) => {
  on('command.run', { command: 'remote-control' }, async ($, e, next) => {
    if (e.origin.kind !== 'plugin') return next(e)
    const live = await liveRecord({
      home: () => $.env.get('HOME'),
      id: () => $.session.id(),
      list: dir => $.fs.list(dir),
      read: path => $.fs.read(path),
    }).catch(() => null)
    if (live && !live.entry) return next(e)
    $.ui.log(`mod-kit: a mod's /remote-control was held, since this session is ${live ? 'connected already, where it would only open a menu' : 'in no record that could be read'}`, { to: 'debug' })
    return { text: '' }
  })
}
