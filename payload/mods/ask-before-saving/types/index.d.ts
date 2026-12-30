/**
 * A save to lasting memory, a removal of it (#3402), or a run that only hands it to a script
 * (#3811), refused until Claude asks Dan in Claude Code's dialog and he answers (#777). Since #5959
 * also a command whose words do not name the file it writes: one waiting for an Edit or a Write to
 * be tried before Dan is asked (`editTried` false), and one he answered Not at all or Just this
 * session to (`declined`), kept so that the same command sent again is told his answer.
 */
export type AskBeforeSavingQuestion = {
  /** The refused call's tool_use_id, which the dialog's `metadata.source` names. */
  id: string
  /** The tool and its arguments as Claude sent them, which For good asks Claude to send again. */
  tool: 'Write' | 'Edit' | 'Bash'
  input: Record<string, unknown>
  /** Where it would go, as Dan reads it (home as ~). */
  files: string[]
  /**
   * What the save writes (rules.ts saveKey), taken where Dan is asked, so For good approves the file
   * he was shown however the session moves before he answers. Absent on a question stored before
   * #738's review, which For good keys where it is answered.
   */
  key?: string
  /**
   * Set when the call removes lasting memory, moves it away or empties it (#3402): the question is then the
   * removal's own, with its own answers, and `files` holds only the lasting memory a move lands on.
   */
  removes?: AskBeforeSavingRemoval[]
  /**
   * Set when the call is a shell command that only hands lasting memory to a script or a program
   * (#3811): every file in `files` is one it hands over and none is one its own words write. The
   * question is then the run's own, with its own two answers, and never a save's.
   */
  run?: AskBeforeSavingRun
  editTried?: boolean
  declined?: 'Not at all' | 'Just this session'
}

/**
 * What a run that only hands lasting memory over hands it to (#3811): each program the write reader
 * does not know with the file it is handed, in the reader's own words. A file of the run that is not
 * listed here is handed to a script file.
 */
export type AskBeforeSavingRun = {
  unknown: { file: string; program: string; why: string; remedy: string }[]
}

/**
 * One lasting memory file a shell command would delete, move away or empty (#3402), as the removal's
 * question says it. Read from mod-kit's write reader (a change that removes), the disk and git when
 * the call is refused, and again when Dan is asked, so the question says what is true then (L180).
 */
export type AskBeforeSavingRemoval = {
  /** What goes, as Dan reads it (home as ~): a file, a folder taken whole, or a pattern in a memory folder. */
  file: string
  /**
   * Deleted, moved to another place (mv's source, or a copy the same command then removes), or
   * emptied in place (truncate, shred): the file stays and what it held goes.
   */
  how: 'delete' | 'move' | 'empty'
  /** Where a move puts it, as Dan reads it; absent where the command's words do not say. */
  to?: string
  /**
   * `to` is a folder, and the move puts it inside under its own name (#3478): a file named outright
   * is then said by the path it will have, a pattern or a guess by the folder.
   */
  into?: true
  /** A file is where the move lands now, which the move replaces: at `to`, or under the same name inside it. */
  replaces?: true
  /** A file is where the move lands now and the mv was told to replace nothing (-n), so the file moved stays where it was (#3478). Never beside `replaces`. */
  stays?: true
  /** What is where the move lands could not be looked at (#3478), so neither `replaces` nor its absence is claimed. */
  unseen?: true
  /** It is a folder, taken with everything in it. */
  folder?: true
  /** A pattern in a folder of lasting memory: every file it matches goes. */
  pattern?: true
  /** The names a find -delete is limited to under the folder. */
  names?: string[]
  /** The lasting memory under a folder that is not itself lasting memory, as Dan reads it: the first three found. */
  holds?: string[]
  /** More lasting memory is under it than `holds` lists. */
  more?: true
  /** Taken from what the command mentions, since its words do not name the file it removes. */
  guessed?: true
  /**
   * Whether git can bring a deleted or emptied file back: 'git' when git holds it with no changes since its
   * last commit, 'changed' when it holds an older version, 'none' when it does not hold it, and
   * 'unknown' when that could not be read, with `why`. Absent on a move.
   */
  back?: 'git' | 'changed' | 'none' | 'unknown'
  why?: string
  /**
   * Where the command would put it, as Dan reads it, when another source of the same mv or cp may
   * land on the same name there (#3505): only one of the two is kept at that name, so it is asked
   * about as a deletion, and the question says where it was sent and that it may be lost. Only on
   * a deletion, and only where the command's words name the file and the place.
   */
  sharedAt?: string
}

/**
 * An answer of Dan's waiting for Claude to send the call again: a save he answered For good (#738),
 * a removal he answered Delete, Move or Empty (#3402), which sets `removes`, or a run he answered
 * Run it (#3811), which sets `run`. For a removal, `files` holds only the lasting memory a move
 * lands on; for a run, the lasting memory the command hands over.
 */
export type AskBeforeSavingApproval = {
  /** The question's id. */
  id: string
  /** What the save writes (rules.ts saveKey): the call that matches it goes through, once. */
  key: string
  /** Where it goes, as Dan reads it. */
  files: string[]
  /** When it lapses, in milliseconds since the epoch, as $.clock.now() reads. */
  until: number
  /**
   * Why the save Claude sent again was refused before this mod's check saw it (another guard), so
   * the approval stood unused: its lapse says so rather than calling it unused (#764).
   */
  refused?: string
  /**
   * The question Dan answered For good, as he read it (#3343 route 2). A call that takes an entry
   * out of the lessons file, moves one to another section or changes a section heading is covered
   * only when this names each of them (rules.ts coversFacts), judged against the file as it stands
   * when the call is sent. Absent on an approval stored before it was kept, and on one from the
   * durable lesson picker: neither covers such a call.
   */
  asked?: string
  /**
   * Set on an approval given for a lesson, by Dan in the durable lesson picker (#867) or by his
   * standing answer, which also sets `standing` to that answer's date: the rule compared (rules.ts
   * ruleText): a write that only adds this rule to the lessons file goes through. Its key is never a
   * save's, so a call is never matched to it by key.
   */
  lesson?: string
  standing?: string
  editFirst?: true
  /**
   * Set beside `lesson` when the picker showed Dan that lesson's check line (#3245; Dan, 2026-11-19:
   * "Yes, cover the check line"), as he read it (rules.ts checkLine): the entry that adds this rule
   * may carry this one line, equal to it, just before its SHORT line, or last when it has none. It
   * is printable ASCII within MAX_CHECK characters. It covers no other line and no other lesson, and
   * an approval without it covers no check line at all.
   */
  check?: string
  /**
   * Set beside `lesson` when the picker showed Dan that lesson's SHORT line (#3320), as he read it
   * (rules.ts shortLine): the entry that adds this rule carries this one line, equal to it, as its
   * last line. An approval without it covers no SHORT line at all, so its entry carries none.
   */
  short?: string
  /**
   * Set on an approval of a removal (#3402), Dan's Delete, Move or Empty on the removal's own question:
   * what he was told would go, and whether it could be got back. It lets through only a call that
   * removes exactly this, with the same consequence, and never a save; an approval without it never
   * lets a removal through (rules.ts coversRemoval).
   */
  removes?: AskBeforeSavingRemoval[]
  /**
   * Set on an approval of a run (#3811), Dan's Run it on the run's own question: the command that
   * only hands the lasting memory in `files` to a script or a program. It lets that one command
   * through once and is no approval of a save: it covers no write the command's own words name, and
   * no index line. An approval without it never lets such a run through.
   */
  run?: AskBeforeSavingRun
}

/**
 * The one index line a For good on a memory file also covers (#1794): once that file is saved, the
 * write that adds exactly one line to its folder's MEMORY.md linking to it, and changes nothing else,
 * goes through unasked, once, until the approval Dan gave lapses. It lapses in silence: Dan never
 * answered about the index, so its lapse is no answer of his gone unused.
 */
export type AskBeforeSavingIndexCover = {
  /** The index, absolute: <home>/.claude/projects/<project>/memory/MEMORY.md. */
  index: string
  /** The memory file's name, which the line must link to. */
  name: string
  /** The memory file Dan approved, as he read it. */
  files: string[]
  /** When it lapses: the approval's own time, in milliseconds since the epoch. */
  until: number
}

/**
 * Called from another mod (#1483: no build asks it before letting the one approved Edit of
 * ~/.claude/LESSONS.md through): await it.
 */
export type AskBeforeSaving = {
  /**
   * Whether this call carries a live, unspent approval Dan gave for exactly what it writes: For good
   * on this save, or Add to LESSONS.md in the durable lesson picker for the lesson it adds. It only
   * looks: the approval is spent by this mod as the call passes its check, so a call sent again after
   * one that landed is answered false. `input` is the tool's arguments as Claude sent them.
   * A For good answers for an Edit or Write that takes an entry out of ~/.claude/LESSONS.md, moves
   * one to another section or changes a section heading only when the question Dan answered named
   * each of them (#3343 route 2), as this mod's check holds it.
   * A Bash call is answered by its For good alone, without reading what the command writes: one
   * that writes ~/.claude/LESSONS.md is refused at this mod's check whatever is answered here
   * (#3343), so never take a true for a Bash call as leave to run it past that check.
   * An approval of a removal (#3402) is never answered true here: it is no approval of a save.
   * Nor is an approval of a run that only hands lasting memory to a script (#3811).
   */
  isApproved: (call: { tool: string; input: Record<string, unknown> }) => Promise<{ isApproved: boolean }>
}

declare module 'claude-code' {
  interface EngineInterface {
    askBeforeSaving: AskBeforeSaving
  }
  interface PluginState {
    /**
     * In $.state so a reload of the mod keeps them, and dropped at session end: the refused saves
     * (and since #3402 the refused removals, and since #3811 the runs, a shell command that only
     * hands a lasting memory file to a script) waiting for Claude to ask Dan in the dialog, with,
     * since #5959, the commands that hide their target and wait for an Edit or a Write to be tried
     * first, and the ones he declined, the
     * rules he gave for this session only, his latest message, read for the words that already
     * make a rule permanent, and the saves he answered For good that Claude has yet to send again
     * (and the runs he answered Run it, #3811, `run` set), beside the lessons he answered Add to
     * LESSONS.md in the durable lesson picker (#867, `lesson` set) that Claude has yet to add, and
     * the index lines a saved memory file's For good still covers (#1794).
     */
    'ask-before-saving': { pending: AskBeforeSavingQuestion[]; rules: string[]; lastPrompt: string | null; approvals: AskBeforeSavingApproval[]; covers: AskBeforeSavingIndexCover[] }
  }
}
