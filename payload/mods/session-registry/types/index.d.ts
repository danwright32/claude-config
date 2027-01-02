/** One session's record, one file per session under ~/.claude/state/sessions (this Mac only). */
export type SessionsRecord = {
  v: 1
  sessionId: string
  cwd: string
  /** The git repository the session works in, its top folder; null outside one. */
  repoRoot: string | null
  startedAt: number
  lastSeen: number
  /** When the session ended cleanly; null while it runs. A crash leaves it null and lastSeen ages, as a Mac asleep does. */
  closedAt: number | null
  /** Where its transcript is, so its latest request is read from there rather than copied. */
  transcriptPath: string | null
  /**
   * Set only in a list's answer, and only when `transcriptPath` is null because looking for the
   * transcript failed (a check or a search that errored or was cut off): why, so a reader says it
   * could not be looked up rather than that there is none (#1636). Absent when it is truly nowhere.
   */
  transcriptUnread?: string
  /** Files this session has edited inside its repository (or its folder outside one), newest last: by the edit tools, or named by a shell command (#654); scratch such as /tmp is left out (#674). */
  edits: string[]
  /** What other mods keep about the session (background jobs, task progress), by key. */
  extra: Record<string, unknown>
}

export type SessionsList = {
  /**
   * Sessions not closed and seen within the last five minutes, or quiet for longer with their
   * process still running, as just after the Mac wakes. While which sessions are running cannot be
   * told, every quiet session that did not close cleanly is here too, since it may be running: when
   * the process records cannot be read, or when they name no running process for the session asking,
   * or no process record at all, running or ended, for one seen within the last five minutes, where
   * a record whose process number another program now has counts as none (#6115).
   */
  open: SessionsRecord[]
  /**
   * Sessions that ended cleanly, or have been quiet over five minutes with no process running, the
   * second only while which sessions are running can be told.
   */
  closed: SessionsRecord[]
  /**
   * What could not be read. A record is named by its file, which ends in `.json`. The folder is
   * named "the sessions folder" with why in brackets, alone and with nothing in `open` or `closed`,
   * when HOME is not set or two listings of it in a row failed (#4785): no record is damaged then.
   * Never read as no session (L215).
   */
  unreadable: string[]
  /**
   * The id of the session the caller belongs to (a subagent's call its parent's), so a reader can
   * leave itself out. Always given: a list that cannot tell whose call it is refuses by throwing
   * (#4476), since a reader comparing every record against no id takes its own for another's.
   */
  selfId: string
}

export type Sessions = {
  list: () => Promise<SessionsList>
  /** One input each: the engine calls a noun's method with a single object. */
  noteEdit: (input: { path: string }) => Promise<void>
  setExtra: (input: { key: string; value: unknown }) => Promise<void>
}

declare module 'claude-code' {
  interface EngineInterface {
    sessions: Sessions
  }
}
