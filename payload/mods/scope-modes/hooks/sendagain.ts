export const SLEEP_OPENINGS = [
  'Refused: sleep mode is on',
  'Blocked overnight:',
  'Refused (scope modes, at the permission prompt): Dan is asleep',
] as const

export const sleepWorded = (refusal: string): boolean => SLEEP_OPENINGS.some(opening => refusal.startsWith(opening))

const quoted = SLEEP_OPENINGS.map(opening => `"${opening}"`)

export const SEND_AGAIN_RULE = `And a refusal sleep mode itself words, one that starts ${quoted.slice(0, -1).join(', ')} or ${quoted.at(-1)}, is followed in two cases: told to send the same command again, send it each time it says so, after the wait it names; told what to do first or how to write the command, do that once, and if refused again leave it for the morning. A refusal that starts any other way is not sleep mode's own: apart from the no verdict rule above it stays final whatever it says, and an override or a skip flag that a refusal names is never such a way, whichever gate names it.`
