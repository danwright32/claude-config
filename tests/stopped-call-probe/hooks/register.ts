// A stand-in hook for tests/test-stopped-call-engine.sh (#4044). Never installed: it lives outside
// payload, and the suite copies mod-kit's hold.ts in beside it as ./mod-kit/hold.ts before it runs.
// On a Bash call it passes the call on and then holds the hooks worker for SPIN_MS in one stretch,
// so Claude Code replaces the worker while the call beneath is still waiting in a settings hook.
// Its catch is the one STOPPED_CALL_PROBE names:
//   - kit: mod-kit's cutCall, as every guard's catch is.
//   - bare: the replay alone, handed on as it settled, which is what the model is handed with no
//     catch reading it. The suite's control.
import type { Register } from 'claude-code'
import { cutCall } from './mod-kit/hold.ts'

const SPIN_MS = 9_000

const spin = (ms: number) => {
  const end = Date.now() + ms
  while (Date.now() < end) {
    // holds the worker
  }
}

export const register: Register = on => {
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const mode = await $.env.get('STOPPED_CALL_PROBE')
    if (mode !== 'kit' && mode !== 'bare') return next(e)
    const settled = next(e)
    spin(SPIN_MS)
    return await settled
  }).catch(async ($, e, next) => ((await $.env.get('STOPPED_CALL_PROBE')) === 'kit' ? cutCall('the stopped call probe', e, next) : next(e)))
}
