// The declared pass (#3655): the catch of a hook that can refuse something other than a tool call
// and that, by decision, refuses nothing when it fails.
//
// A hook at a turn's end, a subagent's end, a permission prompt or a refused permission can refuse
// too: a block, a decision, a retry taken off. Claude Code cuts such a hook at 10 s of its own time
// and skips one that throws, as it does a tool hook, and with no catch what the hook would have
// refused goes on with nothing said. So each such hook ends in a catch. Either the mod's own, which
// refuses and answers through neverThrows from hold.ts, or this one, which says on the registration
// that a failed hook passes on purpose, and why:
//
//   on('classic.Stop', ...).catch(() => cutPasses('why a turn end is not held when this fails'))
//
// It answers nothing, which the engine reads as the hook absent, exactly as a hook with no catch is
// read, so it changes nothing a failed hook does. It takes nothing of the event because it judges
// nothing. tools/check-mod-guard-catch.sh fails a hook on those events that can refuse and ends in
// neither catch, and a declared pass that gives no reason.

/** Answers nothing for a hook that failed. `why` is the reason, read where the hook is registered. */
export const cutPasses = (_why: string): undefined => undefined
