import type { Register } from 'claude-code'

const PIECE_MS = 50

const spin = (ms: number) => {
  const end = Date.now() + ms
  while (Date.now() < end) {
    // a reading that holds the worker
  }
}

export const register: Register = on => {
  on('tool.check', { tool: 'Bash' }, async ($, e, next) => {
    const mode = await $.env.get('LARGE_APPLY_PROBE')
    const given = Number(await $.env.get('LARGE_APPLY_SPIN_MS'))
    const spinMs = Number.isInteger(given) && given > 0 ? given : 0
    if (mode === 'whole') spin(spinMs)
    if (mode === 'pieces')
      for (let done = 0; done < spinMs; done += PIECE_MS) {
        spin(PIECE_MS)
        await $.clock.now()
      }
    return next(e)
  })
}
