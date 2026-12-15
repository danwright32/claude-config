// Every pattern the check runs is handed through counted() where it runs, so a test can count the
// steps each one takes (tests/regex-work.ts): a count the Mac's load cannot move, as it moves a time.
// The test runner locks RegExp.prototype, so a counter can only be put on each pattern itself.
// Outside a count, mark is null and counted() hands the pattern back untouched.
// tools/check-mod-shared-parts.sh fails a pattern run without it in any file that imports it.
export const counting: { mark: ((rx: RegExp) => void) | null } = { mark: null }

export const counted = <R extends RegExp>(rx: R): R => {
  counting.mark?.(rx)
  return rx
}
