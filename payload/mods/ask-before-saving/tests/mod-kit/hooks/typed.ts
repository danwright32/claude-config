// A typed answer to a mod's question (#1138, #1145). When Dan types in a question's dialog instead
// of choosing one of its answers, a guard records no answer, and either records nothing of what he
// typed or, with `kept`, keeps his words with its question. He must hear which, not only Claude:
// Dan, 2026-10-13, on the design round guard's question, asked that a typed answer not be silently
// ignored, and that it be said and asked again. The design round guard and ask before saving both
// say it through `$.modkit.typedAnswer`, so the wording is one (L613). Pure: the toast itself is
// shown where the member is answered, since `$.ui` is spelled only at its call site.

/**
 * What a mod tells about a typed answer: whose question it was, his words, what stays as it was, and
 * how to ask again. `kept` is true for a guard that keeps his words with its question: he and
 * Claude are then told they are kept, never that they were not recorded.
 */
export type TypedAnswer = { guard: string; typed: string; still: string; again: string; kept?: boolean }

/** Why an input cannot be said, naming each part missing, or undefined when it can. */
export const typedMissing = (t: Partial<TypedAnswer> | undefined): string | undefined => {
  const missing = (['guard', 'typed', 'still', 'again'] as const).filter(k => typeof t?.[k] !== 'string' || !(t[k] as string).trim())
  if (missing.length) return `$.modkit.typedAnswer needs ${missing.join(', ')} as words`
  return t?.kept !== undefined && typeof t.kept !== 'boolean' ? '$.modkit.typedAnswer needs kept as true or false when it is given' : undefined
}

/** The toast Dan sees. */
export const typedToast = (guard: string, kept = false): string =>
  kept
    ? `${guard}: what you typed is kept with the question and counts as no choice, because only choosing one of the answers counts. Choose one when Claude asks again.`
    : `${guard}: your typed answer was not recorded, because only choosing one of the answers counts. Choose one when Claude asks again.`

/** What Claude is told, in the dialog's own result. */
export const typedAnswerText = (t: TypedAnswer): string =>
  t.kept
    ? `Dan typed "${t.typed}" instead of choosing an answer, so no answer was recorded, and ${t.still}. His words are kept with the question. ` +
      `Tell him in one line that what he typed is kept and counts as no choice, because only choosing one of the answers counts; answer what he said if it asks something; then ${t.again}.`
    : `Dan typed "${t.typed}" instead of choosing an answer, so it was not recorded, and ${t.still}. ` +
      `Tell him in one line that his typed answer was not recorded, because only choosing one of the answers counts; answer what he said if it asks something; then ${t.again}.`
