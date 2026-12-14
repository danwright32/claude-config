// A stand-in hook for tests/test-large-git-apply-engine.sh (#2948). Never installed: it lives outside
// payload. On a Bash call it reads for LARGE_APPLY_SPIN_MS of real time (the suite sets it: a fixed
// length past any window for whole, the measured window plus 2 s for pieces), as a guard reading a
// large patch slowly would, in the way
// LARGE_APPLY_PROBE says:
//   - whole: in one stretch with no pause, as the design round guard's name reader did on a patch
//     holding a font inlined as base64 (#2948). The hooks worker then answers no heartbeat, and the
//     suite must see it lost and the engine name this mod.
//   - pieces: in stretches of PIECE_MS with a pause between them, the pause the design round guard's
//     reading in pieces takes (register.ts pauseTurn: a call to $.clock.now(), which crosses to the
//     engine and back), so the suite sees that pause keep the worker answering through a reading
//     longer than the heartbeat.
//   - anything else, or unset: nothing at all.
// A LARGE_APPLY_SPIN_MS that is not a positive whole number reads for nothing, so the suite's rows
// fail rather than measure a length it did not choose.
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
