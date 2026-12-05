/**
 * The one handoff a band drawn before #4441 showed: the folder key of the session that showed it,
 * when it was saved, and the file it is saved in (absent on a band drawn before #4330, which showed
 * the one per folder file). Never written since, and read only to answer a press on such a band.
 */
export type HandoffShown = { key: string; savedAt: number; file?: string }

/**
 * One handoff offered at this session's start: its number among them (1 the newest, never changed
 * while the session lasts), the file it is saved in and when it was saved. Its title, and the lines
 * for what changed since it was saved, are read the first time the band draws it.
 */
export type HandoffOffered = { n: number; file: string; savedAt: number; title?: string; changes?: string[] }

declare module 'claude-code' {
  interface PluginState {
    /**
     * In $.state so a reload of the mod keeps them: the handoffs offered at this session's start that
     * are still on offer (null before any were), the handoff a band drawn before #4441 showed, and
     * whether Dan ran /handoff in this session, which alone lets the save tool write one.
     */
    handoff: { offered: HandoffOffered[] | null; shown: HandoffShown | null; armed: boolean }
  }
}
