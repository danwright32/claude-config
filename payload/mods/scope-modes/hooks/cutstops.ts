// What scope modes' hooks outside a tool call answer when they failed before answering (#3655):
// the record behind "a turn end the hook could not check is refused once, never at two turn ends
// running", and the words Claude reads for that refusal and for a prompt denied unjudged.
//
// Claude Code cuts a hook at 10 s of its own time and skips one that throws. With no catch, the
// hook at a turn's end then let the turn end while winding down was unfinished or the night's
// worker had work left. Its catch refuses that turn end once and lets the next one go ahead, so a
// check that keeps failing never holds a session for good.
//
// What is kept is a count that only grows, in the session's state, where register.ts reads and
// writes it: a replaced hooks worker starts the module afresh, and a mark kept here would be lost
// with it. The catch adds one each time it counts a turn end (it refuses at an even count and lets
// the turn end go at an odd one), and a turn end the hook judges adds one to an odd count, which
// ends the run. It is a count and never a flag because Claude Code does not stop a hook it cuts:
// the hook's own lines run on after the catch has answered. They read the count as they start
// (`sees`), and compare it again in the same change of the stored value that would write it, so
// once the catch has written they write nothing; a flag set, cleared and set again would read to a
// hook that hung through all three as never touched.
//
// The count cannot help a hook starved of its first read, which then shows it the catch's own mark
// as one that was there when the turn end began. So the catch also tells the hook's run directly
// (`answers`), before its first wait: a session's turn ends come one at a time and a catch is asked
// only after its hook has started, so the latest run when the catch starts is the one it answers
// for. That is memory of this module by design: it carries nothing past the run it belongs to, and
// a catch run by another copy of the module leaves the count to do the work.

/** The stored count, as the caller reads it and writes it by version. */
export type CutStopStore = {
  get: () => Promise<{ value: unknown; version: number }>
  set: (value: number, ifVersion: number) => Promise<{ isSet: boolean }>
}

/** One run of the hook at a turn's end: the count as it began, and whether its catch answered for it. */
export type StopRun = { isAnswered: boolean; seen?: number }

// Never written is the one empty value. Anything else that is not a count is unreadable and throws,
// so no reader takes it for no turn end refused.
const countOf = (value: unknown): number => {
  if (value === undefined || value === null) return 0
  if (typeof value === 'number' && Number.isInteger(value) && value >= 0) return value
  throw new Error('the count of turn ends refused unchecked is not a count')
}
const isMark = (count: number) => count % 2 === 1

// `next` answers the count to write, or undefined to write nothing. Answers the count as read by
// the attempt that took.
const change = async (store: CutStopStore, next: (count: number) => number | undefined): Promise<number> => {
  for (let i = 0; i < 5; i++) {
    const held = await store.get()
    const before = countOf(held.value)
    const after = next(before)
    if (after === undefined) return before
    if ((await store.set(after, held.version)).isSet) return before
  }
  throw new Error('the count of turn ends refused unchecked kept changing underneath five writes in a row')
}

export const cutStops = () => {
  let latest: StopRun | undefined
  return {
    /** The hook's lines start. Called before their first wait, so a catch asked about this turn end finds this run. */
    begins: (): StopRun => (latest = { isAnswered: false }),
    /** The count as this run began, read before anything slow. Unread (a throw), the run takes no mark off. */
    sees: async (store: CutStopStore, run: StopRun): Promise<void> => {
      run.seen = countOf((await store.get()).value)
    },
    /**
     * The hook answered this turn end itself, which ends a run of turn ends refused unchecked: only
     * a mark that was there as the run began, and that nothing has answered since, is taken off.
     */
    judged: async (store: CutStopStore, run: StopRun): Promise<void> => {
      const seen = run.seen
      if (run.isAnswered || seen === undefined || !isMark(seen)) return
      await change(store, count => (!run.isAnswered && count === seen ? seen + 1 : undefined))
    },
    /** The catch starts. Called before its first wait: it tells the hook's run that its turn end was answered. */
    answers: (): void => {
      if (latest) latest.isAnswered = true
    },
    /**
     * The catch counts a turn end the hook had not answered: refused where the last one was not
     * refused the same way, gone ahead where it was. A count that cannot be kept throws, and the
     * caller lets the turn end go ahead: a refusal that cannot be counted could repeat for ever.
     */
    counts: async (store: CutStopStore): Promise<'refused' | 'went ahead'> => (isMark(await change(store, count => count + 1)) ? 'went ahead' : 'refused'),
  }
}

const NEXT_ONE = 'If scope modes cannot check your next turn end either, that one goes ahead unchecked; if it can, it is judged as any turn end is.'
const CARRY_ON = {
  'winding down':
    'Winding down is on: look for yourself at what is left (each open pull request, its CI and its deploy), keep watching CI and the deploy, fix only what blocks a merge or deploy, and file anything else.',
  overnight: "Sleep mode is on and this session is one of the night's workers: carry on with the overnight work where it stopped, checking the claim and the branch before redoing anything.",
  unread:
    "Whether this session is winding down or working overnight could not be read either: if it is winding down, keep watching CI and the deploy; if it is one of the night's workers, carry on with the overnight work; if it is neither, end the turn again.",
} as const

/** Why the hook at a turn's end would hold this session's turn ends, or that it could not be read. */
export type TurnEndHeld = keyof typeof CARRY_ON

/** What Claude reads when a turn end was refused unchecked. `why` is hold.ts's cutWhy. */
export const stopCutRefusal = (held: TurnEndHeld, why: string): string =>
  `Blocked: scope modes could not check whether this turn may end (${why}), so the turn's end was refused, once. This is not a finding that anything is unfinished. ${CARRY_ON[held]} ${NEXT_ONE}`

/** What is left in the session's log when a turn end went ahead unchecked. `how` says why it was not refused. */
export const stopCutWentAhead = (why: string, how: string): string =>
  `Scope modes could not check this turn's end (${why}), ${how} went ahead unchecked. What was left of winding down or of the night's work was not read.`

export const callCutRefusal = (why: string): string =>
  `Blocked overnight: scope modes could not check this call (${why}), so the call was refused and did not run. This is not a judgment of what the call does: try it again once; if it is refused this way again, leave it for the morning and note it.`

/** What an overnight worker reads when its prompt was denied unjudged. `why` is hold.ts's cutWhy. */
export const promptCutRefusal = (tool: string, why: string): string =>
  `Refused (scope modes, at the permission prompt): Dan is asleep, and scope modes could not judge this prompt for ${tool} (${why}), so it was denied unjudged rather than left waiting until morning. This is not a judgment of what the call does: send the same call again, once. If it is denied this way again, leave it, say so on the issue for the morning, and go on with work that does not need it.`
