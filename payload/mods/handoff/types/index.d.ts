/**
 * The handoff this session shows in the band: the folder key of the session that showed it, when it
 * was saved, and the file it is saved in (absent on a band drawn before #4330, which showed the one
 * per folder file).
 */
export type HandoffShown = { key: string; savedAt: number; file?: string }

declare module 'claude-code' {
  interface PluginState {
    /**
     * In $.state so a reload of the mod keeps them: the handoff shown in the band (null when none),
     * and whether Dan ran /handoff in this session, which alone lets the save tool write one.
     */
    handoff: { shown: HandoffShown | null; armed: boolean }
  }
}
