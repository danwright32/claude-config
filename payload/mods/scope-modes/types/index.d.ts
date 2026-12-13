/** A scope mode: what Claude may do (#616). One at a time; setting one replaces the other. */
export type ScopeModesScope = 'NO BUILD' | 'WINDING DOWN'
/** Where Dan is (#621): home delivers on the Mac as CLAUDE.md says, away publishes pages for the phone. */
export type ScopeModesPlace = 'home' | 'away'
/** One thing held while Dan was away: `label` is its row in the held card, `prompt` what Claude is asked to do when he presses it. */
export type ScopeModesHeld = { id: string; label: string; prompt: string }
/**
 * What winding down is finishing, read when it turned on: the branch the session is on, the issue
 * numbers its name carries, and once found, its PR and the issues that PR closes or refers to with
 * Refs (#1812), each of which winding down holds for until it is finished. `main` is the
 * project's main working tree and `repo` the owner/name of its origin, as the session's repository
 * gave them when winding down turned on: where the check reads once the session's own folder (a
 * worktree winding down removes when it cleans up) is gone (#1059). Absent when they could not be read.
 */
export type ScopeModesTarget = { root: string; branch: string; isDefault: boolean; issues: number[]; pr: number | null; closes?: number[]; main?: string; repo?: string }
/** A PR this session opened (a `gh pr create` by the session or any of its agents), in the repository its link names. */
export type ScopeModesOpened = { repo: string; number: number; closes?: number[] }
/**
 * A PR Dan himself chose to leave open (#917), from his answer to leave_pr_open: the repository and
 * number, the head commit it was on when he answered (a new push asks again), and why, as asked.
 */
export type ScopeModesLeftOpen = { repo: string; number: number; head: string; why: string }
/**
 * A PR closed without merging that Dan himself chose to leave closed (#1033), from his answer to
 * leave_pr_open: the repository and number, and why, as asked. It carries no head: a closed PR
 * merges nothing until it is reopened, and reopened it is open, which this answer never covers.
 * `picked` marks his own pick, in a session's picker naming this PR, of an answer to close it
 * unmerged (#3779), read from the dialog's result. `unless` are the other numbers that picker's
 * question named with a #: his answer counts once GitHub has said each is no pull request, and the
 * field is then gone. `notKept` is why a pick is not counted as his choice (GitHub said one of those
 * numbers is a pull request too): it settles nothing, and stays on the record so every turn end that
 * sends its PR back says why. A later answer of his in a picker naming the PR, other than to close
 * it unmerged, takes a pick off the record.
 */
export type ScopeModesLeftClosed = { repo: string; number: number; closed: true; why: string; picked?: true; unless?: { repo?: string; number: number }[]; notKept?: string }
/** Dan's own answer about one PR, open or closed, found by its repository and number; one per PR. */
export type ScopeModesLeftAsIs = ScopeModesLeftOpen | ScopeModesLeftClosed
/**
 * A branch Dan himself chose to leave as it is (#1074), from his answer to leave_branch: never
 * deleted here, a worktree on it kept, and the uncommitted `files` in the session's checkout on it
 * that the question named left uncommitted. Where the question could only count them, `files` is
 * empty and `unnamed` is that count: up to that many may stay uncommitted. The answer covers no
 * other file and no more than that count: the finish check, which reads uncommitted files only
 * while it holds no pull request for the session, waits on the rest. Found by repository and
 * branch; one per branch. The branch on GitHub is not covered: it holds no checkout.
 */
export type ScopeModesLeftBranch = { repo: string; branch: string; files: string[]; unnamed?: number; why: string }
/** A branch this session pushed into another by refspec (#2533): from the branch pushed, to the one it landed in. */
export type ScopeModesPushedInto = { from: string; to: string }
/**
 * A cleanup branch Dan agreed to while winding down (#1051), from his answer to open_cleanup_branch:
 * the branch may start in the checkout at `root`, by checkout or switch, while nothing beyond `files`
 * (uncommitted there when he answered) is uncommitted. Used once.
 */
export type ScopeModesCleanup = { root: string; branch: string; files: string[]; why: string }

/** Called from another mod (manual steps, #614, holds its items here while Dan is away): await it. */
export type ScopeModes = {
  /** Whether Dan is away, as this session knows it. */
  isAway: () => Promise<boolean>
  /**
   * Holds something that needs Dan at the Mac, for the held card when he is home again. Answers
   * whether it was held: false at home, where nothing is held and the caller goes ahead as usual.
   * Held, it also gives the refusal worded as this mod's own held calls are, for a guard holding a
   * tool call (the keystroke guard, #707): `card` to draw with `$.modkit.blocked` under the call's
   * id, and `deny` for Claude to read. A guard acting on the Mac names its `action` (#1269): one that
   * runs while away or asleep (bringing an app forward, typing or clicking into a test build) is not
   * held, and the answer says `isAway: true` so the guard asks nobody.
   */
  hold: (input: { label: string; prompt: string; action?: { kind: 'input' | 'focus'; target?: string } }) => Promise<ScopeModesHold>
  /**
   * Whether the Mac is asleep (sleep mode, #840), read from the sleep record now through the one
   * predicate, readSleep. A record that cannot be read, or past its end, is awake. For a mod that
   * would otherwise reach Dan (a notification, a question) and stays quiet while this is true (#841).
   */
  isAsleep: () => Promise<boolean>
  /**
   * Notes something for Dan's morning while asleep (#841), in the night's notes beside the
   * record, stamped with when and by which session. Answers whether it was noted: false while awake,
   * when nothing is written. Throws when the note could not be written, so the caller can say so.
   */
  sleepNote: (note: { kind: string } & Record<string, unknown>) => Promise<{ isNoted: boolean }>
}

/**
 * What `hold` answers: not held (at home, or away with an action that runs there, `isAway: true`), or
 * held with the refusal a held tool call is answered with.
 */
export type ScopeModesHold = { isHeld: false; isAway?: true } | { isHeld: true; card: { guard: string; reason: string; safeWay: string }; deny: string }

declare module 'claude-code' {
  interface EngineInterface {
    scopeModes: ScopeModes
  }
  interface PluginState {
    /** In $.state, so a reload keeps them; a new session starts with none of them (home, no scope). */
    'scope-modes': {
      scope: ScopeModesScope | null
      place: ScopeModesPlace
      held: ScopeModesHeld[]
      /** The next held item's id, so a pressed one's id is never reused for another. */
      heldSeq: number
      /** What winding down finishes; null outside a repository; unreadable when the read failed, read again at the next check. */
      target: ScopeModesTarget | null | { unreadable: string }
      /** The PRs this session opened, which winding down finishes when the session's own branch has none (#702). */
      opened: ScopeModesOpened[]
      /**
       * The PRs Dan chose to leave as they are: open (#917), settled at that head, or closed without
       * merging, settled while closed, either by his answer to leave_pr_open (#1033) or by his own
       * pick, in a session's picker naming the PR, to close it unmerged (#3779, marked `picked`). The
       * key keeps its first name, so an answer recorded before #1033 still reads. While the
       * session lasts every writer changes the list as it stands when written, with ifVersion, never a
       * copy read earlier (#3779); the session's end empties it.
       */
      leftOpen: ScopeModesLeftAsIs[]
      /**
       * The branches this session made its own (#1074): created, committed to or pushed by it or one
       * of its agents. Winding down finishes only these, never a branch its checkout merely sat on.
       */
      branches: string[]
      /**
       * The branches this session pushed into another branch by refspec (#2533), `git push origin
       * HEAD:fix-pr` from fix-local, say: winding down finishes fix-local by fix-pr's PR.
       */
      pushedInto: ScopeModesPushedInto[]
      /** The branches Dan chose to leave as they are (#1074). */
      leftBranch: ScopeModesLeftBranch[]
      /**
       * Each dialog this mod has open that it raised itself (#3321), as one string, kept by
       * mod-kit's recorder (hooks/mod-kit/asked.ts) for as long as the dialog is open and written
       * nowhere else. Picker manners reads it to tell this mod's own question from a session's
       * picker: only this mod can write it, so an entry is this mod's own word.
       */
      asking: string[]
      /** The cleanup branches Dan agreed to while winding down (#1051), each removed once used. */
      cleanup: ScopeModesCleanup[]
      /**
       * The files this session or one of its agents wrote (#1108), absolute; a path ending in `/`
       * stands for everything under that folder. Winding down counts only these as its uncommitted work.
       * Kept whole until #3418, and since then only read, beside `writtenPart`, for a session whose
       * mod was reloaded onto #3418 with its list already kept here.
       */
      written: string[]
      /**
       * The files this session or one of its agents wrote since #3418, as `written` holds them, kept
       * in parts of a few hundred paths by id "0", "1" and on, so a call adds to the last part and
       * never rewrites the whole list, which a long session grew past 10,000 paths. Read together
       * with `written`, in order.
       */
      writtenPart: StateFamily<string[]>
      /** How many parts of `writtenPart` there are; a part not yet written holds nothing. */
      writtenParts: number
      /** Set on coming home, cleared once Claude has been told on the next prompt. */
      justHome: boolean
      /**
       * When the newest away or home switch this session holds was made, in ms (#2099): its start, or
       * the switch record's time once it took or wrote one. A record no newer is not taken again.
       */
      placeSeen: number
      /**
       * What this session would have handed Dan while asleep (#1284): each call held, delivered when
       * sleep mode ends, its row and the call as made. Cleared once the session is asked to deliver them.
       * One with `why` is a merge, deploy or push the night's lists refused (#1285), put to Dan as a picker.
       */
      wakeHeld: { label: string; call: string; why?: string }[]
      // This morning's one picker while it is asked, to the letter (#4561); null once it is answered.
      morningPicker: unknown
      /**
       * The night this session last saw asleep (#1285), so its minute puts its own morning to Dan
       * once the record is gone: whether it worked that night, and whether it offers the night's
       * proposals (the session that ended sleep does). Null once its morning went in.
       */
      nightSeen: { generation: string | null; worker: boolean; offers: boolean; unread?: string } | null
      /**
       * The last morning this session put to Dan (#1383): its night's generation and the held calls
       * it carried, written by a write of its own once it went in, so a reload that reads a night its
       * mark could not clear does not put that morning again. Null when none has gone in.
       */
      morningPut: { generation: string | null; calls: string[] } | null
      /**
       * What /wake-here put to Dan from this session's held list (#4437): the night it left, and the
       * held calls that went in, written by a write of its own. The session's morning for that night
       * leaves them out, so a reload whose held list could not be cleared does not put them again; a
       * later night's record replaces it. Null when the session has left no night.
       */
      hereDelivered: { generation: string; calls: string[] } | null
      /**
       * The night this session's own /wake-here wrote its awake mark for, by its generation (#4498),
       * written before the mark: a session that reads as out of a night this does not name has a mark
       * something else may have written. Null when /wake-here has written none.
       */
      markedHere: string | null
      /** The night whose unexplained awake mark this session has put in the night's report, by its generation: once a night (#4498), across a reload. */
      markReported: string | null
      /** Whether this session's morning turn left a picker unanswered, asked again with Dan's next message (#1285). */
      morningUnanswered: boolean
      /** The whole night's report this session's morning turn ended without reading, put to Dan with his next message (#4613); null once said. */
      reportUnread: string | null
      /**
       * How many times the catch of the hook at a turn's end answered for a turn end the hook could
       * not check (#3655), plus one for each run of those a judged turn end closed. It only grows,
       * and an odd count means the last turn end was refused unchecked (hooks/cutstops.ts).
       */
      cutStops: number
      /** The night this session last asked Dan whether he is up, by its generation: once a night (#837), across a reload (#1703). */
      askedUp: string | null
      /** The repositories first met after sleep began that this session noted, as "generation:owner/name": once a night (#843), across a reload (#1703). */
      firstMet: string[]
      /** The task ids of the Monitors this session's own calls started, newest last (#4580): only these are its own work in flight at a stop. */
      ownMonitors: string[]
      /** The Chrome tabs this session created, by tab id, with the host each one's page was last seen on (#2064). */
      browserTabs: Record<string, { host: string | null }>
      /**
       * What this session has read of its Chrome tab group beyond the tabs it created (#3099): every
       * tab id a result's list of the group has named, the ones first named after its own action in a
       * tab it created (which it may close while asleep, and nothing more), and whether the next list
       * read is still the one following such an action. Null until a list has been read.
       */
      browserGroup: { seen: string[]; opened: string[]; watching: boolean } | null
      /** The nights whose reminder to end sleep mode this session pinned on its card (#1283), by generation, across a reload (#1703). */
      pinnedHere: string[]
      /** The nights whose reminder this session took off its card (#1283), by generation, across a reload (#1703). */
      takenOff: string[]
    }
  }
}
