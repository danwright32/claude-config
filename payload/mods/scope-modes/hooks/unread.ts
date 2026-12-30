import { askFault } from './mod-kit/shown.ts'
import { numberedWords, type AsksIt } from './settled.ts'

export const recordsAnswer = (questions: unknown, asksIt: AsksIt): boolean => numberedWords(questions).some(a => asksIt(a.n, a.words))

export const unreadMorningPicker = (input: Record<string, unknown>, asksIt: AsksIt): string | undefined => {
  if (!recordsAnswer(input.questions, asksIt)) return undefined
  const unread = askFault(input)
  if (unread === undefined) return undefined
  return `${unread.what} would not reach Dan as written: ${unread.fault}. His answer to this picker is recorded, and he answers for the words he can read whole, so nothing was asked and nothing is recorded. Ask it again in plain words without what is at fault, each number where it was, and in more than one picker, one after another, where it is too long or too tall for one.`
}
