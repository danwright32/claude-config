// What one feature of the bigger is better guard is, and the names the mod is said by.
//
// A feature is one module under hooks/ with one test file under tests/. It exports one function
// that takes `on` and `tool`, and register.ts lists that function; nothing else in the mod names
// it. The function registers the feature's own hooks on `on`, and hands `tool` each tool it
// offers. A feature reaches the record files only through records.ts, and reads another feature
// only through what that feature's module exports.
//
// What the engine asks of a feature's module, each a failed load when it is not so:
// - Each hook is written out in the feature's function as `on('<event>', ...)`. For tool.call
//   and tool.check it ends `.catch(...)` in one of mod-kit's shared catches, which
//   tools/check-mod-guard-catch.sh reads where they stand.
// - The mod has one hook without a matcher for an event. The session start is register.ts's, so
//   a feature registers none of its own.
// - A function another module calls with `$` is a function declaration, never a const.
// - A reference handed to `$.state` or `$.store` spells its plugin and key as string literals.

import type { EngineInterface } from 'claude-code'

export const MOD = 'bigger-is-better'
/** How a shared catch names this mod in a refusal. */
export const GUARD = 'the bigger is better guard'
/** How a line said to Dan about this mod starts. */
export const GUARD_SAID = 'The bigger is better guard'

export type Tool = Parameters<EngineInterface['tool']['register']>[0]

/** How a feature's function hands over a tool it offers. register.ts registers each at every session start, and says so to Dan when one cannot be registered. */
export type OffersTool = (tool: Tool) => void
