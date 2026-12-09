/** A mode that leads the amber line in bold while it is on (docs/mods-design.md, scope mode round): a scope mode, away, ASLEEP while the Mac's sleep record holds (#840), or AWAKE HERE in a session that left the night still running (#4437). */
export type StatusBarMode = 'ASLEEP' | 'AWAKE HERE' | 'NO BUILD' | 'WINDING DOWN' | 'AWAY'

/** Called from another mod (the scope modes mod, #616, and away and home, #621): await it. */
export type StatusBar = {
  /**
   * Sets the scope mode the amber line leads with, or clears it with null. While a mode is on the
   * band shows, even with nothing else in it. Rejects any other value, by name.
   */
  setMode: (input: { mode: StatusBarMode | null }) => Promise<void>
  /**
   * Sets every scope mode that is on at once, in the order the line shows them (no build or winding
   * down, and away, can both be on), or clears them all with an empty list. Rejects a value that is
   * not a mode, or one named twice, by name.
   */
  setModes: (input: { modes: StatusBarMode[] }) => Promise<void>
}

/** What this session's status line reads from the mod: one file per session, this Mac only. */
export type StatusBarFacts = {
  v: 1
  sessionId: string
  /**
   * When the prompt cache goes cold, in ms since the epoch: an hour after the last main request.
   * Null before any request, and again after a compaction or /clear replaces the conversation.
   */
  cacheExpiresAt: number | null
  /**
   * The account this session runs on, read from the Mac's login file at session start (#815): empty
   * with no claude.ai login, null when the file could not be read then. Absent in a file written
   * before #815, where the status line reads the login file as it stands.
   */
  account?: StatusBarAccount | null
}

/** The login file's oauthAccount fields the status line names an account by. */
export type StatusBarAccount = {
  accountUuid?: string
  organizationUuid?: string
  displayName?: string
  emailAddress?: string
  organizationName?: string
  /** The plan the login is on, as Claude Code names it (claude_team, claude_max...); the status line names it (#1156). */
  organizationType?: string
}

/** A yes or no the status bar keeps for the session. */
export type StatusBarFlag = boolean

/**
 * The handoff note of a Compact the session queued itself (#2082), kept until the prompt to read it
 * and carry on is sent or given up. `ranAt` is when the Compact started, in ms since the epoch, null
 * while it waits for the turn's end; `compacted` is whether Claude Code has said a compaction ended
 * since. A plain string is how the copy of the mod before this kept a note still waiting.
 */
export type StatusBarFollowUp = { note: string; ranAt: number | null; compacted: boolean }

declare module 'claude-code' {
  interface EngineInterface {
    statusbar: StatusBar
  }
  interface PluginState {
    /**
     * In $.state so a reload of the mod keeps them: the modes on, when the prompt cache goes cold, the
     * session's account, whether a main turn is running, a Compact queued for its end (#1278, #1703),
     * and when this conversation was last compacted or cleared, in ms since the epoch, which a
     * handoff note must be newer than for the compact tool to queue a Compact (#2025), and that note
     * from the Compact the session queued until it is told to read it and carry on (#2082).
     */
    'status-bar': { modes: StatusBarMode[]; cacheExpiresAt: number | null; account: StatusBarAccount | null; turnRunning: StatusBarFlag; compactQueued: StatusBarFlag; compactedAt: number | null; compactFollowUp: StatusBarFollowUp | string | null }
  }
}
