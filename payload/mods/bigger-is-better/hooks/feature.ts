// What one feature of the bigger is better guard is, and the names the mod is said by.
//
// A feature is one module under hooks/ with one test file under tests/. It exports one function
// that takes `on` and `tool`, for the list in register.ts and for nothing else to name. The
// function registers the feature's own hooks on `on`, and hands `tool` each tool it offers. A
// feature reaches the record files only through records.ts, and reads another feature only
// through what that feature's module exports.
//
// What the engine asks of a feature's module, each a failed load when it is not so:
// - Each hook is written out in the feature's function as `on('<event>', ...)`. For tool.call
//   and tool.check it ends `.catch(...)` in one of mod-kit's shared catches, written where the
//   hook stands, which is where tools/check-mod-guard-catch.sh looks for it.
// - The engine takes from a mod a single hook without a matcher for an event. The session start
//   is register.ts's, so a feature registers none of its own.
// - A function another module calls with `$` is a function declaration, never a const.
// - A reference handed to `$.state` or `$.store` spells its plugin and key as string literals.

import type { EngineInterface } from 'claude-code'

export const MOD = 'bigger-is-better'
/** How a shared catch names this mod in a refusal. */
export const GUARD = 'the bigger is better guard'
/** How a line said to Dan about this mod starts. */
export const GUARD_SAID = 'The bigger is better guard'
/** How mod-kit's blocked card names this mod, on a call it refused. */
export const CARD_GUARD = 'Bigger is better guard'
/** The names the two versions of an offer are shown under, in the picker and on the page. */
export const ASKED_NAME = 'As asked'
export const BIGGER_NAME = 'Bigger'

export type Tool = Parameters<EngineInterface['tool']['register']>[0]

/**
 * The tools a session is shown in full at its start, because a refusal, a hold or a dispatch's
 * answer tells the session to call one in the middle of a turn. Every other tool of the mod loads
 * on demand through tool search, so a skill or a message that sends a session to one says to load
 * it with ToolSearch first. The reason for each is in docs/mods-design.md, "Which tools load up
 * front".
 */
export const UP_FRONT: ReadonlySet<string> = new Set(['offer', 'claim', 'result'])

/** A tool that loads on demand, named with how to load it, for a message that sends a session to it. */
export const loadFirst = (tool: string): string => `${tool} (load it with ToolSearch first: query "select:${tool}")`

/** How a feature's function hands over a tool it offers, for the session start to register. */
export type OffersTool = (tool: Tool) => void
