export const STANDING_CHOICES = ['versions', 'results', 'lessons', 'reminders'] as const
export type StandingChoice = (typeof STANDING_CHOICES)[number]
export type StandingAnswer = { said: string; on: string }

export const standingFile = (home: string): string => `${home}/.claude/hooks/lib/standing-answers.json`

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const DAY = /^\d{4}-\d{2}-\d{2}$/

export const standingIn = (text: string, choice: StandingChoice): StandingAnswer | undefined => {
  let kept: unknown
  try {
    kept = JSON.parse(text)
  } catch {
    return undefined
  }
  const entry = isFields(kept) && isFields(kept.choices) ? kept.choices[choice] : undefined
  if (!isFields(entry) || typeof entry.said !== 'string' || !entry.said.trim() || typeof entry.on !== 'string' || !DAY.test(entry.on)) return undefined
  return { said: entry.said, on: entry.on }
}

export type StandingFiles = { home: () => Promise<string | undefined>; exists: (path: string) => Promise<boolean>; read: (path: string) => Promise<string> }

export const standingAnswer = async (files: StandingFiles, choice: StandingChoice): Promise<StandingAnswer | undefined> => {
  try {
    const home = await files.home()
    if (home === undefined || !home.startsWith('/')) return undefined
    const path = standingFile(home)
    return (await files.exists(path)) ? standingIn(await files.read(path), choice) : undefined
  } catch {
    return undefined
  }
}
