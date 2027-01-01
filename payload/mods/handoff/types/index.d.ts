/**
 * The one handoff a band drawn before #4441 showed: the folder key of the session that showed it,
 * when it was saved, and the file it is saved in (absent on a band drawn before #4330, which showed
 * the one per folder file). Never written since, and read only to answer a press on such a band.
 */
export type HandoffShown = { key: string; savedAt: number; file?: string }

/**
 * One handoff offered at this session's start: its number among them (1 the newest, never changed
 * while the session lasts), the file it is saved in, when it was saved and its title. The lines for
 * what changed since it was saved are read the first time the band draws it. `unread` is why its
 * file, though there, could not be read at the last draw: it has no `changes` then, and is read
 * again at the next.
 */
export type HandoffOffered = { n: number; file: string; savedAt: number; title?: string; changes?: string[]; unread?: string }

export type HandoffCarried = { said: readonly string[]; pasted: readonly string[]; missing?: undefined } | { missing: string }

declare module 'claude-code' {
  interface PluginState {
    /**
     * In $.state so a reload of the mod keeps them: the handoffs offered at this session's start that
     * are still on offer (null before any were), the handoff a band drawn before #4441 showed,
     * whether Dan ran /handoff in this session, which alone lets the save tool write one, and what he
     * typed in the session behind each handoff used here, or why that is missing.
     */
    handoff: { offered: HandoffOffered[] | null; shown: HandoffShown | null; armed: boolean; carried: readonly HandoffCarried[] }
  }
}
