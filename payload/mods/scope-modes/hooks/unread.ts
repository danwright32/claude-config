import { askFault } from './mod-kit/shown.ts'
import { answeredIn } from './settled.ts'

export const recordsAnswer = (questions: unknown, asked: ReadonlySet<string>): boolean => {
  if (!Array.isArray(questions) || !asked.size) return false
  const standIn = Object.fromEntries((questions as { question?: unknown }[]).map(q => [String(q?.question ?? ''), 'x']))
  return answeredIn(questions, standIn, asked).length > 0
}

/**
 * Why a picker whose answer would be recorded would not reach Dan as written, as the refusal the
 * session is given, or undefined when it would, or when nothing would be recorded from it. One
 * set of limits for every picker: a picker too long or too tall is asked in parts, never let
 * through.
 */
export const unreadMorningPicker = (input: Record<string, unknown>, asked: ReadonlySet<string>): string | undefined => {
  if (!recordsAnswer(input.questions, asked)) return undefined
  const unread = askFault(input)
  if (unread === undefined) return undefined
  return `${unread.what} would not reach Dan as written: ${unread.fault}. His answer to this picker is recorded, and he answers for the words he can read whole, so nothing was asked and nothing is recorded. Ask it again in plain words without what is at fault, each number where it was, and in more than one picker, one after another, where it is too long or too tall for one.`
}
