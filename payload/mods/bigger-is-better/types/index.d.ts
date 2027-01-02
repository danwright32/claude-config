export type BiggerIsBetterHeadless = boolean | null
/**
 * The subject of each checkout this session read, by the checkout's root, with where its HEAD is,
 * which git is asked once. The branch is mod-kit's to read at every change, so nothing here says
 * whether it still stands. `git` is the folder git keeps that checkout's HEAD in.
 */
export type BiggerIsBetterSubjects = Record<
  string,
  { headAt: string; subject: { key: string; root: string; main: string; branch: string | null; issues: number[]; lasting: boolean; shown: string; git: string } }
>
/**
 * What the watcher has logged this session, so a line is written once: the would have held lines
 * (`held`), the files judged in each subject (`seen`), and the pull requests found open after their
 * merge command, to ask about again (`waiting`). A merge waited on keeps its repository as
 * owner/name (`repo`) and the main working tree its passes are kept under (`main`), so it can be read
 * once its own folder is gone; an entry kept without them is still read.
 */
export type BiggerIsBetterWatch = {
  held: string[]
  seen: Record<string, string[]>
  waiting: { root: string; args: string[]; pr: string; next: number; until: number; repo?: string; main?: string }[]
}
/**
 * What the owed feature keeps for its session: the questions a turn end was held for in the chain
 * of turn ends now running (`held`), and when GitHub was last asked about each urgent patch not yet
 * seen merged (`sought`), by the question's id.
 */
export type BiggerIsBetterOwed = { held: string[]; sought: Record<string, number> }
export type BiggerIsBetterResults = {
  sized: string[]
  waiting?: {
    root: string
    main: string
    gh: { positionals: string[]; named?: string | null; unreadable: boolean; api?: 'graphql' | 'graphql-unread' | 'branches'; head?: string; filled?: string }
    pr: string
    pull: number
    jobs: { offer: string; picked: 'asked' | 'bigger' | 'none-bigger-confirmed' | 'released'; subject: string }[]
    began: number
    next: number
    until: number
    reads: number
    failed?: string
  }[]
}
/**
 * When this session last looked for bigger picks merged with no result, by the guard's clock, so a
 * session looks once in ten minutes however many commands it runs.
 */
export type BiggerIsBetterMerged = { looked: number }
/**
 * The files the last reading of git status listed as changed or new this session, by subject, so
 * the next reading judges only what it did not list.
 */
export type BiggerIsBetterListed = Record<string, string[]>
/**
 * The id of the session that was told its Claude Code is too old for the guard; null until one was.
 * The line is said once to a session, and a session with another id is told again.
 */
export type BiggerIsBetterTooOldTold = string | null
/**
 * Where the Bash tool's shell finds each program the engine could not start by name, by the
 * program's name, as an absolute path: found once, then used for the rest of the session named.
 */
export type BiggerIsBetterProgramsFound = { session: string; found: Record<string, string> }
/**
 * The folders a program of the guard was to run in that were gone, told to Dan in the session
 * named: each is said once a session.
 */
export type BiggerIsBetterGoneTold = { session: string; folders: string[] }
/**
 * The folders a program of the guard fell back from because they were gone, in the session named:
 * each is logged once a session as a `folder-gone` events line.
 */
export type BiggerIsBetterFoldersGone = { session: string; folders: string[] }
/**
 * The records beside an agent's pass that do not read, by store key, that `session` has been told
 * of, so each is said once a session. A session with another id is told again.
 */
export type BiggerIsBetterHandedUnreadTold = { session: string; told: string[] }
/**
 * The lines the hook ahead of a change has written in the session named, each by its subject, its
 * reason and its tool, so each is written once a session. `lines` holds those keys.
 */
export type BiggerIsBetterFirstChange = { session: string; lines: string[] }
export type BiggerIsBetterSettled = { session: string; looked: number; fullTold: boolean }
export type BiggerIsBetterPassSubjects = Record<string, string>
export type BiggerIsBetterClaiming = Record<string, { step: string; at: number }>

declare module 'claude-code' {
  interface PluginState {
    'bigger-is-better': {
      headless: BiggerIsBetterHeadless
      subjects: BiggerIsBetterSubjects
      watch: BiggerIsBetterWatch
      owed: BiggerIsBetterOwed
      results: BiggerIsBetterResults
      merged: BiggerIsBetterMerged
      owedStart: Record<string, number>
      owedMerges: Record<string, { at: number; merged: { at: number; head?: string } | 'none' | 'unread' }>
      owedBatch: unknown
      owedBatchEnded: unknown
      listed: BiggerIsBetterListed
      tooOldTold: BiggerIsBetterTooOldTold
      programsFound: BiggerIsBetterProgramsFound
      goneTold: BiggerIsBetterGoneTold
      foldersGone: BiggerIsBetterFoldersGone
      handedUnreadTold: BiggerIsBetterHandedUnreadTold
      firstChange: BiggerIsBetterFirstChange
      settled: BiggerIsBetterSettled
      passSubjects: BiggerIsBetterPassSubjects
      claiming: BiggerIsBetterClaiming
    }
  }
}
