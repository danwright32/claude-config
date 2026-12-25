import { update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'
import type { DesignRoundAutoPass, DesignRoundPass, DesignRoundPending, DesignRoundRecord, DesignRoundSubject } from '../types/index.d.ts'
import {
  CONTRACT,
  GUARD,
  ISSUE_READING,
  answerCounts,
  HEADER,
  NOT_LOOK,
  SETTLED_NO,
  SETTLED_SOURCE,
  SETTLED_YES,
  SKIP_NO,
  SKIP_SOURCE,
  SKIP_YES,
  SKILL,
  agentRefusal,
  callKey,
  callText,
  cannotCheck,
  caughtCall,
  caughtCheck,
  passesByShape,
  changedRuns,
  contractOf,
  card,
  checked,
  bracketsOpen,
  commentOnlyChange,
  dataOnlyChange,
  logicOnlyChange,
  autoPassWhy,
  shellUnread,
  targetUnread,
  addedOntoFolder,
  shellBraces,
  inScriptTemp,
  afterVariable,
  editedText,
  editWouldNotApply,
  stale,
  forged,
  inScratchpad,
  inSessionNotes,
  isModHook,
  isModHookTs,
  isSuiteScript,
  drawnParts,
  drawsNothing,
  modHookTsChange,
  modHookTsChangeUnread,
  BEYOND_UNREAD,
  type HookChange,
  messageWords,
  type Worded,
  isOwnRecord,
  isDesignRecord,
  sealCheck,
  RECORD_REMOVED,
  scriptUnread,
  programUnknown,
  scriptNamesFile,
  scriptUnplaced,
  scriptHidesWrites,
  keptInTemp,
  scriptsRunIn,
  type ScriptRun,
  type ScriptReading,
  type RunCommand,
  closedScripts,
  handedToUnknown,
  withoutOwnCalls,
  readInFile,
  UNPLACED,
  asProgram,
  mentionedModHookFiles,
  namesInPieces,
  pacer,
  readEach,
  readWith,
  leavesGitAlone,
  gitMove,
  runsBehind,
  RUNS_BEHIND_MAX,
  evalMoveUnread,
  heldInText,
  deepUnread,
  handedUnread,
  type HeldInText,
  EVAL_MOVE_REMEDY,
  EVAL_PROGRAM_REMEDY,
  EVAL_ADDRESS_REMEDY,
  workedOutWord,
  namesGit,
  wordsNameGit,
  redirectFirst,
  textUnread,
  TEXT_UNREAD_REMEDY,
  mayBeAlias,
  splitAlias,
  givesGitSettings,
  givesGitProgram,
  type ProgramGiven,
  PROGRAM_SETTING_REMEDY,
  ADDRESS_SETTING_REMEDY,
  aliasWord,
  unknownWordAfter,
  writesThroughRedirect,
  redirectWrites,
  namesOneFile,
  readerWrites,
  settingApart,
  SETTING_APART_REMEDY,
  redirectApart,
  redirectApartSaid,
  cutAtDescriptor,
  redirectCutSaid,
  REDIRECT_CUT_REMEDY,
  wordsAsText,
  REDIRECTS_APART_MAX,
  REDIRECT_APART_REMEDY,
  ALIAS_REMEDY,
  ALIAS_NAMES_MAX,
  type MoveAsk,
  type MovedFile,
  movedFiles,
  pickedFiles,
  defaultBranchRef,
  beyondDefault,
  onDefaultSaid,
  MAINLINE_PICKS_MAX,
  MOVE_FILES_MAX,
  MOVE_ALONE_REMEDY,
  MOVE_FETCH_REMEDY,
  commitsUnread,
  unknownCommitSaid,
  moveUnread,
  moveUnreadCard,
  movedSaid,
  exactRestoreWay,
  pathRestore,
  indexSource,
  wholeRestoreSource,
  plainLine,
  listedAsRun,
  runsAfter,
  holdsAsFile,
  restoredSaid,
  settledNotSealed,
  settledUnchecked,
  settledUnread,
  isSwiftUI,
  joinedOnly,
  judgedByText,
  listed,
  lookKindIn,
  notLookWhy,
  isGroupPattern,
  isPattern,
  isTestPath,
  literalArrays,
  spellArrays,
  spelledOnly,
  patternMayBeLook,
  nameFromOutput,
  nameFromVariable,
  removalFilledIn,
  findNamesReachNoLook,
  outputTrusted,
  relTo,
  shapeKind,
  shellVarPath,
  spelledThrough,
  mentionedLookFiles,
  mentionsStore,
  namesScratchpad,
  modHookLogicOnly,
  modHookDrawingUntouched,
  modManifestOf,
  onScreenProblem,
  pathsOf,
  predates,
  READS_ONLY,
  ROUND_FILES,
  tempRoots,
  textsOf,
  type ModFile,
  refusal,
  resolvePath,
  shellOutcome,
  shellUnchecked,
  type ShellOutcome,
  settledOptions,
  settledQuestion,
  skipOptions,
  skipQuestion,
  skipIssueProblem,
  namedByIssue,
  subjectsOf,
  settledNotYet,
  settledTypedSaid,
  skipTyped,
  spoolNote,
  unreadable,
  unreadableCard,
  unreadPutBack,
  unsureCard,
  unsure,
} from './rules.ts'
import { type LineWrite, STORED_GIT, givesMergeProgram, stillAsked, stillAskedSaid } from './shipped.ts'
import { errorText } from './mod-kit/skew.ts'
import { cutCall, cutCheck, cutWhy } from './mod-kit/hold.ts'
import { askedTwice, secondAsk, type SecondAsk } from './mod-kit/reask.ts'
import { currentText, inputTexts, type Current } from './mod-kit/inputs.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { patchedPaths, readPatch } from './mod-kit/patch.ts'
import { freshTemp, leadingVariable } from './mod-kit/scriptvars.ts'
import { guardAsks } from './mod-kit/designquestions.ts'
import { askFault, drawnQuestion } from './mod-kit/shown.ts'

// Design round guard (claude-config#978). Dan, 2026-10-08: "claude should never design something
// without my input. If we can make this something that can't be ignored rather than just a memory,
// that would be great". Settled with him in a picker interview the same day: every edit that changes
// how a screen looks waits for a settled design round on its issue, unless he has said to skip them.
//
// - What counts (rules.ts lookKindIn): style files, screen and component files, SwiftUI views, in every
//   project, written by the shell (mod-kit's one write reader) or by any tool carrying a file path,
//   a tool known only to read it excepted (rules.ts READS_ONLY). A test file passes. A file in no git
//   checkout is in no project (a design round's own switcher in the scratchpad) and passes.
// - Settled: Dan's Settled to "Is this design settled?", the design rounds skill's closing picker
//   (metadata.source design-settled). Skipped: his Skip them to "Skip design rounds for this issue?",
//   asked about a refused call (metadata.source design-round-guard:<its id>), as ask before saving
//   asks (#777). The guard words both questions and their answers itself, and reads his choice from
//   the dialog's own result; an answer the call carries, his own typed words, a dialog that closed
//   while he was away, a subagent's question and any file Claude writes record nothing, and a write
//   to the guard's own record is refused.
// - Kept in the mod's store (this Mac, every session) under the project's main working tree and the
//   issue its branch names, or the branch; a new issue starts at yes (rules.ts subjectsOf). Settled
//   is for the project of the refused call, or of a path the question names, never the session's
//   folder (#1010).
// - Since #1010: an edit whose one change is a component's data prop passes unasked (rules.ts
//   dataOnlyChange), and the skip question's third answer, Not a look change, lets one refused call
//   through when it is sent again unchanged (`pass:<rules.ts callKey>` in the store).
// - A subagent is refused like the main session and told to stop and report; only the main session
//   asks Dan. Which loop a call runs in is known only at tool.call, so a subagent's call is judged
//   there; the main session's at tool.check, beneath every mod's tool.call hook and after the
//   settings hooks, so Dan is never asked about a call another guard refuses (#707, #875).
// - Since #1138: the skip question leads with `onScreen`, the session's plain sentence saying what on
//   screen changes or that nothing visible does, and names the file after it; without one nothing is
//   asked (rules.ts onScreenProblem). A typed answer to the skip question is said, to Dan in a toast
//   and to Claude, as not recorded, with the question to ask again; one to the settled question
//   counts as Not yet and is the next round's feedback (#1336, rules.ts settledTypedSaid). A mod's own hook file is judged by what it draws
//   (rules.ts modHookLogicOnly): an edit touching none of it passes unasked. Since #1248 the lines
//   it touches end where it ends (rules.ts changedSpan), so the untouched line below a change is not
//   read with it.
// - Since #1275: a mod's plain TypeScript hook file (rules.ts isModHookTs) counts too, judged by what
//   in it reaches what the mod draws (rules.ts drawsChange), read beside the mod's other hook files: a
//   line builder making mod-kit's text runs, dividers or buttons (manual steps' cardLines, where the
//   #1263 divider passed unasked), anything handed to a drawing call or used in JSX, and every name
//   those use. Any other edit there passes, as does every edit to a .ts file that draws nothing; one
//   changing the words of a message a person reads was held from #1841 until #2845, and since then
//   passes, recorded naming those words (below).
// - Since #3017 (Dan, 2026-11-15): a mod file that cannot be read beside it (a merge conflict) no
//   longer holds such a file whole where the mod draws nothing at all, read from its own code (rules.ts
//   drawsNothing): no TSX or JSX file, no surface named in any file of its hooks folder or the folders
//   inside it, and no line built. This guard's own hooks are judged as code so; a mod with a band, a
//   pane or a card is held as before.
// - Since #1158: a git checkout or restore of such a file is judged by the lines it changes, against
//   what git puts back, by the edit's own rule (nothingShown), so undoing an edit it let through
//   passes; one git cannot read, or one beside a command that may change what it puts back
//   (restoreAlone, since #2830; until then any other command), is judged whole, and the refusal says why. A refusal holds the change it refused, never the file.
// - Since #1191: a design round's working files go in the session's scratchpad (rules.ts
//   inScratchpad: Claude Code's temp folder, the session's id), in no checkout, so never held and
//   needing no issue or branch; a name a program only mentions and only joins onto a folder is read
//   there, not in the project, when the command names that scratchpad and the project has nothing
//   of that name (guessAt). Every refusal of a look changing edit says where a round's files go, so
//   a held round is never sent back to /design-rounds.
// - Since #1296: a value reaching a drawing call through a local or a parameter is followed (rules.ts
//   drawnParts), and a shell write to a mod's .ts hook file that draws nothing yet, whose result
//   cannot be read before it runs, is judged by the file it leaves (Dan, 2026-10-17: judge after, and
//   undo): one the command made draw, on an issue he has not answered for, is put back as it was,
//   with what the command wrote kept in the session's scratchpad first (afterShell).
// - Since #1322: an answer kept under an issue counts only when it carries the branch reading it was
//   kept by (rules.ts ISSUE_READING and answerCounts), since one kept before #1306 may sit under an
//   issue an agent branch's digits spelled. Such an answer is read as none and its issue asked again;
//   nothing in the store is deleted, and answers under a branch or a session still count.
// - Since #1341: an Edit, MultiEdit or Write changing only the comments of a mod's hook file, .ts, .tsx
//   or .jsx, a JSX comment standing between tags included, passes unasked (rules.ts
//   commentOnlyChange); words spelled like a comment in a string, JSX text or a quoted prop are what is
//   shown, and an app's screen file is not read so, since Tailwind reads its comments for classes.
// - Since #1576: a shell write to a mod's hook file, .ts, .tsx or .jsx, one that draws included, runs
//   and is judged by what it leaves, by the rule its Edit is (afterShell), so the two routes agree; and
//   a returned conditional is read as each value it may return (rules.ts drawnParts), so turning
//   `return c ? undefined : x` into ifs returning the same values draws nothing new.
// - Since #1740: Dan's Skip them on a builder's starting branch (worktree-agent-<id>) is also kept
//   under that worktree's own folder, and an issue a later branch of the SAME worktree names reads it
//   when the issue has no answer of its own (rules.ts worktreeKey, answerOf below), so renaming the
//   branch to name its issue does not ask him again. Never kept under the issue: another worktree,
//   the main checkout and any later builder are still asked (#1306). A settled round is not carried.
// - Since #1904: the skip question may carry metadata "issue", the issue a refused builder works on,
//   and a subject on its worktree-agent branch is then named "issue #N in <repo> (this builder
//   only)" in the question, its answers and the record's label (rules.ts namedByIssue). Where the
//   answer is kept does not change. Contract 3, raised with the design rounds skill.
// - From #1911 to #2845 the skip question's answers named wording beside the look ("Not a look or
//   wording change"), while a hold could be for a message's words alone; since #2845 none is, and they
//   name the look only again, "Not a look change" among them. Only the guard words them: contract 3 stands.
// - Since #1586: a script file a command runs (`python3 gen.py`, `bash x.sh`, `./tool`, make-settled.py)
//   writes what cannot be read before it runs, so each file it is handed as an argument (mod-kit's
//   `runs`) is judged as a write of it, as an Edit would be, and the refusal says why (rules.ts
//   scriptUnread); a settled design under docs/design handed to one is judged after it runs (#1593).
// - Since #1593: a settled design under docs/design a script run is handed is judged by what the run
//   leaves (afterShell), as a mod's hook file is: unchanged, or still sealed by the skill's own check,
//   it stands; otherwise, on an issue Dan has not answered for, it is put back, what the script wrote
//   kept first, and the call waits on him. Since #1682 mod-kit's `runs` also gives a module run with
//   python -m and a tool run through npx, each judged here as a script run is.
// - Since #1756: the words a mod hands mod-kit's blocked card (`$.modkit.blocked`: its guard name,
//   reason and safe way) are copy in a tool result row, not drawing, so a changed refusal passed (held
//   again as a message's words from #1841 until #2845); the card's look is mod-kit's own, judged in its
//   card.ts (rules.ts DRAW_CALL). And an Edit, MultiEdit
//   or Write leaving a mod's .ts hook file with a bracket open, half of a change made in two edits,
//   passes, the edit closing it judged against the file before the first (drawingChange, midEdits).
// - Since #1773: a pattern's groups (bash's extglob, zsh's alternation and qualifiers, a bar) are
//   read as the names they can spell, the characters as written among them (rules.ts
//   groupSpellings), where every group was unreadable and held. So a quoted code snippet a script is
//   handed (`'if (a || b) {'`), which spells no look changing name however it is read, runs, while a
//   group that may spell one (`'app/page.(tsx|md)'`) is held as before. A name ending inside a
//   command substitution is still unreadable, and zsh's globbing flags are read by no rule.
// - Since #1815: a tool run through npx or a module run with python -m (mod-kit's `tool`) handed a
//   name a command substitution fills in (`npx prettier --write $(git ls-files src)`) is held as a
//   name no rule reads (rules.ts nameFromOutput), where it named nothing judged and passed. A script
//   file handed one is judged as before: on this Mac every one measured was a commit, a test scope
//   or quoted text.
// - Since #1823: an Edit to a mod's .tsx or .jsx hook file held only for a drawing word (an import
//   naming StepsCard, a sentence naming the card) is read beside the mod's other hook files, as a .ts
//   one is, and passes where the lines it touches lie outside everything the mod draws and every
//   function that draws, and no name what is drawn uses is imported anew (rules.ts
//   modHookDrawingUntouched, in nothingShown). A JSX element or a colour in those lines is held as
//   before. Until #2845 it also held a change to the wording of a message a person reads (Dan,
//   2026-10-27: "message wording should be asked about"); that hold is gone.
// - From #1841 to #2845 a mod's .ts hook file was held for a message's wording too, not only for what
//   it draws. Since #2845 only what it draws holds (rules.ts modHookTsChange); the reading of which
//   strings a person reads (Dan, 2026-10-28: "Narrow it first": a regular expression, a value
//   compared, a command's words, a string with no letter in it are not) now only names the words an
//   automatic pass let through.
// - Since #1864: a one word tag passes too where its own place shows it is one (rules.ts readMod's
//   tagAt and answerTag): a field of a record that holds more than words (`kind: 'focus'`, an argv's
//   `'gh'`), an argument a function of the file only runs, searches or compares, and an answer the
//   function's own signature names. A .tsx or .jsx file's messages are read for their words the same
//   way, which releases the one edit #1823 held for a compared button name (Dan approved, 2026-10-28).
// - From #1859 to #2845 an edit held only because a message's words changed was refused saying so,
//   naming the words (L11). Since #2845 no edit is held for that, and the wording is gone with it.
// - Since #1832: a script file handed a name a command substitution fills in is held the same way,
//   unless every substitution in it is `git rev-parse`, alone or with -C (rules.ts outputTrusted; Dan,
//   2026-10-27: "git rev-parse only"), so a commit handed as `--sha` passes and a scope list is held.
// - Since #1925 and #1934: the words Dan reads in a mod's picker are a message's too (rules.ts
//   readMod): an answer's label and description, and the question's own text and header. Held until
//   #2845; since then named in an automatic pass's record like any message's words.
// - Since #1933: a shell command taking away a mod hook file git has never tracked (untracked, by
//   git's own index) passes, as a scratch copy a session made there by mistake holds no words of the
//   mod as it ships. A tracked one's removal is judged as before, and so is one git cannot answer for.
//   Since #2991 the same holds for every look changing file: on 2026-11-14 rm -rf and mv of an
//   untracked copy of the mods folder a builder made in its worktree were held for the copy's .tsx.
// - Since #1951: a pattern a script file is handed with every pattern character quoted or escaped
//   (mod-kit's `quoted`: the search term '*push*'), which the shell matched against no file, is
//   judged as the one file its characters name, so a quoted glob handed as data runs. A glob the
//   shell expands, one spelled bare anywhere in the command, a quoted name that is itself a look
//   changing or mod hook file's or holds a group, and any pattern handed to a tool are held as before.
// - Since #1953: a name a shell variable fills in, handed to a script or a tool, is held as a name no
//   rule reads (rules.ts nameFromVariable), as a command's output is; one the command sets to a plain
//   name, or a for loop over plain words, is judged by each name mod-kit gives, a folder variable
//   ($PWD, $HOME) names no file, and one mod-kit marks unexpanded (every $ quoted) holds no value.
//   Since #3144 one the command sets to a pattern's part, each variable to one literal value with no
//   space (`T=<table>; <cli> -q "select * from $T"`), is judged by the name that spelling makes
//   (rules.ts spelledThrough), as the word written out is: a read only query runs.
// - Since #1954: an Edit or MultiEdit the guard would hold that would not apply to the file as it
//   stands (rules.ts editWouldNotApply) is told so, to be sent again with the file's own text, with
//   no card and nothing asked of Dan, never held as a change it cannot read.
// - From #2161 to #2845 a .ts hook file's new words a message reached only as a refusal's reasons
//   passed while other new words were held (rules.ts reasonsOnly, Dan, 2026-11-03). Since #2845 every
//   word passes, so reasonsOnly and the key reading behind it are gone.
// - Since #2294: an edit, a git put back included, to an app's React screen file (no mod's hook file)
//   that the guard's own reading finds changes only logic (rules.ts logicOnlyChange) goes ahead with
//   nothing asked, and is kept under `auto:<call key>` (DesignRoundAutoPass) saying why (Dan,
//   2026-11-05: "If you're confident that nothing on screen changes don't ask me to make a decision
//   and just skip design rounds automatically"). Only when every file the call waits on is one: any
//   JSX, string, comment, number, look word, stylesheet or swapped import, a mod's hook file, and an
//   issue whose answers cannot be read stay held and asked as before. A pass that cannot be kept is
//   not made either: the call waits on Dan, unless he already let this very call through (#2348).
// - Since #2845: a change to a mod's hook file that changes only the words of a message a person
//   reads (added, reworded or taken away: a toast, a notification, a refusal's reason, a tool's
//   result, a picker's question or answers), and nothing the mod draws, goes ahead with nothing asked,
//   by an Edit, a git put back or a shell write alike, and is kept under `auto:<call key>` naming the
//   words (rules.ts messageWords, autoPassWhy) where its issue has no answer from Dan (Dan,
//   2026-11-12: "any words"). A checkout whose issue cannot be told records nothing and still passes.
//   A pass that cannot be kept is not made, as #2348's. Only a change to how something looks stops.
//   This reverses the wording holds of #1823 (#1837), #1841, #1859, #1925, #1934, #2161 and #2788.
// - Since #2847: a python or node script file a command runs (`python3 step1.py`, `node gen.mjs`,
//   `./edit.py`) is read for what its own code writes, as mod-kit reads inline code (its text handed
//   to mod-kit's write reader as a program, rules.ts asProgram, never a second reader): each file its
//   code names and writes is judged as a write of it, a mod hook file read again once it ran, a screen
//   file held before it runs saying why (rules.ts scriptNamesFile). On 2026-11-12 four such scripts
//   rewrote this guard's rules.ts unread. Where its writes are not all named, a mod hook file its text
//   names, and a look changing file it names from the top of the disk or home, are judged the same; a
//   relative look changing name there is not (measured noise, scriptsRun). A name its code writes
//   where the folder cannot be followed, or a script that cannot be read, is held as could not check.
//   A shell script's own commands, and a script named through a variable, were not read until #2855.
// - Since #2855: four more routes are read by the same reading (rules.ts scriptsRunIn): a shell
//   script's own commands (`bash x.sh`, `./x.sh`, `source x.sh`) and the scripts it runs, two deep,
//   each file they write by a name the reader places judged as a write of it; a script named through a
//   variable the command sets to one literal; a script the command writes first from a heredoc, read
//   as that text; and each local module a python or node script imports. Over 14 days of this Mac's
//   commands and the repository's scripts none newly held a command. A destination a variable the
//   script does not set fills in, a loop's variable naming a script, and a module found only through
//   sys.path or an installed package are not read (docs/mods-design.md).
// - Since #3214: a script the command names through a variable it never sets (`python3 $N/gen.py`,
//   nothing setting N), which #2855 left out with a loop's as one only the environment holds, cannot
//   be found, so cannot be read: held as could not check, as a script that cannot be opened is
//   (rules.ts neverSetVariable). Over the 14 days to 2026-11-18 it newly held 1 of this Mac's 63,461
//   recorded Bash calls. A variable the command sets some way no reader follows, and one a shell
//   script the command runs never sets in its own text, are left as before, each measured as noisy.
// - Since #2924: a shell script that cannot write what it is handed is not judged as writing its
//   arguments (#1586). It cannot where, read whole as mod-kit reads a command (with its trap bodies),
//   every file its commands write, empty or take away is a name its own text spells or a temporary
//   file it made itself, every program in it names what it writes, it runs no other script and no
//   text or command a value decides (eval, `"$@"`, a trap or alias), and each file it sources, found
//   beside it by the usual `$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)` idiom, is read and the
//   same (rules.ts closedScripts). milestone-candidates.sh handed an issue title naming page.html runs.
//   A python or node script's arguments, and any script the guard cannot read whole, are judged as before.
// - Since #3416: a file a shell script's own text hands a program mod-kit's write reader does not
//   know (#3323's rule for a command typed whole, asked of the reader over the script's text: rules.ts
//   handedToUnknown) is judged as a write of it, in the script the command runs and each script that
//   one runs, the depth every rule above reads to. A program on the list of those that only read
//   hands nothing on there either. What the script itself was handed, passed on to such a program
//   (`mystery "$1"`), is still not caught (rules.ts argumentUnreached says why).
// - Since #2830: a git checkout or restore beside other commands is measured by what git puts back
//   wherever nothing before it, or beside it in a pipe or the background, can change its source: a
//   command that only reads, git reading only, or another restore of named paths (rules.ts
//   leavesGitAlone, pathRestore). Two restores where one reads the index, and a write inside .git,
//   stay whole. Until #2830 only a restore run first on its line, alone in no pipe, was (#2777).
// - Since #2792: a file or folder taken away in the session's scratchpad or anywhere inside the
//   session notes folder (rules.ts inSessionNotes, `<home>/.claude/state/session-notes/`) is never
//   held, and a folder taken away there is never listed: on 2026-11-11 `rm -rf` of a copy of a
//   repository a review agent had cloned into its notes folder was held as a look change, the copy
//   being a checkout of its own. A write into such a copy is judged as before.
// - Anything it cannot tell (the branch, the checkout, its own record) refuses, saying which.

const pendingRef = { plugin: 'design-round-guard', key: 'pending' } as const

// A subagent's calls the tool.call hook judged and let through, by tool_use_id: the tool.check hook
// beneath, which cannot see which loop a call runs in, does not judge them again.
const fromAgent = new Set<string>()

// #1296: a mod's .ts hook file a shell write may change, as it stood before the command ran: its path,
// checkout, name in its hooks folder, text (undefined for one not there) and the mod's hook files.
// `tsx` for a TSX or JSX hook file (#1576), judged after by the rule its Edit is (nothingShown), where a
// .ts file is judged by rules.ts modHookTsChange over `files` (#2845). `record` for a settled design under docs/design a
// script run is handed (#1593), judged after by the design rounds skill's seal check (sealedAfter).
// `beyond`, for a .ts file, the files in the folders inside the mod's hooks folder (hooksBeyond, #3017).
type Watched = { path: string; tree: string; name: string; before: string | undefined; files: ModFile[]; beyond?: ModFile[] | null; tsx?: true; record?: true }
// The main session's passing shell calls with files to read again once they ran, by tool_use_id: set
// by the tool.check hook, which judges them, and taken by the tool.call hook around them. With each,
// the call's one second ask of mod-kit, which the look after the call ran shares: a read there is
// asked again only where no read of the judgement was (#3673).
const watching = new Map<string, { watch: Watched[]; asks: SecondAsk }>()
const WATCH_MAX = 64
// #1756: a mod's .ts hook file an Edit, MultiEdit or Write the guard let through left with a bracket
// open (rules.ts bracketsOpen), by its path, and its text before that edit, against which the edit
// closing it is judged. Kept in memory: after a reload such a file has no earlier text, and an edit to
// it is held, as every edit to a file the reader cannot follow was before.
const midEdits = new Map<string, string>()
const MID_EDITS_MAX = 64

// An error as words, a call to another mod's noun that failed for a member its loaded copy lacks said
// as the two mods out of step, never as the raw TypeError (#1299, mod-kit's one reader, hooks/skew.ts).
const message = (err: unknown) => errorText(err, 'design-round-guard')
// The guard's reads of mod-kit, each asked once more where Claude Code left the first ask unanswered
// at its limit for a call to another mod (mod-kit's one copy, hooks/mod-kit/reask.ts): that silence
// says the session was busy and nothing about the call (#3673). Each is a read, which changes
// nothing however often it is asked, and the call is judged on the second answer by the same rules.
// A second silence, or a failure in any other words, holds the call: nothing is let through on a
// failure.
// `asks` is the one second ask of the call being judged, made where a hook starts on the call and
// handed down to every read of it: the first read left unanswered takes it, and a later one fails at
// once, so a call's reads cannot each wait again.
const MOD = 'design-round-guard'
const kitTree = ($: EngineInterface, asks: SecondAsk, input: Parameters<EngineInterface['modkit']['workingTree']>[0]) => askedTwice(() => $.modkit.workingTree(input), MOD, asks)
const kitPipeline = ($: EngineInterface, asks: SecondAsk, input: Parameters<EngineInterface['modkit']['pipeline']>[0]) => askedTwice(() => $.modkit.pipeline(input), MOD, asks)
const kitWrites = ($: EngineInterface, asks: SecondAsk, input: Parameters<EngineInterface['modkit']['writes']>[0]) => askedTwice(() => $.modkit.writes(input), MOD, asks)
const kitGit = ($: EngineInterface, asks: SecondAsk, input: Parameters<EngineInterface['modkit']['git']>[0]) => askedTwice(() => $.modkit.git(input), MOD, asks)
const kitBranch = ($: EngineInterface, asks: SecondAsk, input: Parameters<EngineInterface['modkit']['branch']>[0]) => askedTwice(() => $.modkit.branch(input), MOD, asks)
const kitRepo = ($: EngineInterface, asks: SecondAsk, input: Parameters<EngineInterface['modkit']['repo']>[0]) => askedTwice(() => $.modkit.repo(input), MOD, asks)
// The catches' refusal when even naming the guard's own failure throws, built once here, so a catch
// always ends in a refusal and never in a throw, which the engine reads as no hook at all (#2039).
const HELD = cannotCheck('unknown failure')

// `session`, the session's id, and `temps`, the temp folders Claude Code may keep it under, which
// together name its scratchpad (#1191). `asks`, the one second ask of mod-kit the call being judged
// has (#3673), carried here to the reads that are handed where the call is.
type Where = { cwd: string; home: string; session: string; temps: string[]; asks: SecondAsk }
const whereOf = async ($: EngineInterface, asks: SecondAsk): Promise<Where> => ({
  cwd: await $.session.cwd(),
  home: (await $.env.get('HOME')) ?? '',
  session: await $.session.id(),
  temps: tempRoots(await $.env.get('CLAUDE_CODE_TMPDIR')),
  asks,
})

// #2792: whether a path is in a place that holds only throwaway working files, the session's
// scratchpad or the session notes folder. A file taken away there (a copy of a repository an agent
// made to read, on 2026-11-11) takes no screen of any product away, whatever checkout the copy is, so
// a removal there is never held, and the files under it are never listed. A write there is judged as
// ever: a copy can be pushed, and what is written into one can reach the product.
const throwaway = (path: string | undefined, at: Where): boolean => path !== undefined && (inScratchpad(path, at.session, at.temps) || inSessionNotes(path, at.home))

// #2948: the pause a long reading takes between pieces (rules.ts namesInPieces, pacer): a call to the
// engine's clock, which crosses to the engine and back, so the hooks worker answers its heartbeat
// meanwhile. A reading paced by it outlasts the heartbeat window (5 s on Claude Code 2.1.337, 20 s on
// 2.1.339) with no miss, where one stretch past the window loses the worker
// (tests/test-large-git-apply-engine.sh measures both).
const pauseTurn = ($: EngineInterface) => async (): Promise<void> => {
  await $.clock.now()
}

// A mod's files read as the rules read them, a file at a time with that pause after each one read
// (rules.ts readEach). Asked before every rule that reads a whole mod in one go, so the rule finds
// each reading kept and no stretch of plain code holds more than one file's reading (#4591): the
// rules' own reading of 28 hook files, 765 KB, held the hooks worker 3.5 to 4 seconds on a busy
// Mac and past its heartbeat on a busier one. A pause that fails fails the reading.
const readAhead = ($: EngineInterface, files: readonly ModFile[]): Promise<void> => readEach(files, pauseTurn($))

// A name a program or a command only mentions, as a guess at a file it writes, placed in `folder`
// (#1151); only the word where that folder is unknown. Undefined for a design round's working file
// (#1191): where the command names the session's scratchpad, a relative name that `text` (where it
// was found) only ever joins onto a folder held elsewhere (rules.ts joinedOnly: `os.path.join(d,
// 'screen.css')`, `d / 'screen.css'`) and whose first part is not on the disk in
// `folder` is one joined onto the scratchpad folder the command names, never a file of the project.
// A name opened as written (`open('index.html')`), or whose first part is there (src/app/globals.css,
// src/app/new.css, an existing top level file), is still read in `folder`, and so is one the disk
// cannot answer for. What it cannot see (lessons review): the folder a join's variable holds, so a
// new top level look file joined onto the checkout by a program that also names the scratchpad passes.
// A name the shell spells through a variable (`$R/screen.css`) is where the command's own literal
// assignment of it puts it (rules.ts shellVarPath), judged as any path, so `$APP/globals.css` with
// APP the project's folder is held; one the command does not set is read as any name (lessons review).
// A name that looks absolute only because it is added onto a folder in a variable (`root +
// "/app/page.tsx"`, `f"{root}/app/page.tsx"`) is that folder's, read as a joined name (rules.ts
// addedOntoFolder, #1194): at the disk's root it was in no checkout, so it was never held.
// The shell's `${APP}/booker.css` (read as `/booker.css`) is its `$APP/booker.css`, judged by where
// the command sets APP (rules.ts shellBraces, lessons review of #1194), never as a joined name; one
// spelled after two variables is read as a name in `folder`, as a variable the command does not set is.
const guessAt = async ($: EngineInterface, found: string, folder: string | undefined, at: Where, scratch: boolean, read: string, shell: string): Promise<Target | undefined> => {
  const braces = shellBraces(read, found)
  const unbrace = (s: string) => (braces === undefined ? s : s.replace(/\$\{([A-Za-z_]\w*)\}/g, '$$$1'))
  const said = braces === undefined ? found : braces.length === 1 ? `${braces[0]}${found}` : found.slice(1)
  const text = unbrace(read)
  const command = unbrace(shell)
  const added = addedOntoFolder(text, said)
  // After variables of more than one kind: in a folder the guard cannot read, never the root's.
  const relative = added || (braces === undefined && afterVariable(text, said))
  const m = relative ? said.slice(1) : said
  if (!relative && /^(\/|~(\/|$)|\$HOME\/|\$\{HOME\}\/)/.test(m)) return { path: resolvePath(m, '/', at.home), word: m }
  const set = shellVarPath(command, text, m)
  if (set !== undefined && (set.startsWith('/') || /^~(\/|$)/.test(set) || folder !== undefined)) return { path: resolvePath(set, folder ?? '/', at.home), word: m }
  if (folder === undefined) return { word: m }
  const path = resolvePath(m, folder, at.home)
  if (!scratch || inScratchpad(path, at.session, at.temps) || !joinedOnly(text, m)) return { path, word: m }
  const first = m.split('/').find(p => p !== '' && p !== '.') ?? m
  const there = await $.fs.exists(resolvePath(first, folder, at.home)).catch(() => true)
  return there ? { path, word: m } : undefined
}

// One file a call would write: its absolute path, or only the word naming it when the reader could
// not follow where that is; and the text it will hold, where the call carries it.
// `folder`, for a shell write whose name is a pattern, is where mod-kit's write reader placed it (#1123).
// `from`, for a git checkout or restore, is where git puts the file back from (#1158).
// `run`, for a file a script run is handed as its argument, is that script's file (#1586).
// `tool`, on such a file, is set when the run is a tool through npx or a module through python -m (#1815).
// `removes`, for a file the shell command takes away (rm, unlink, the source mv moves), as mod-kit
// reads it, never one it empties or writes (#1933).
// `quoted`, for a pattern a script file is handed with every pattern character quoted, read as the
// one file its characters name (#1951).
// `unexpanded`, for a file a run is handed whose every $ is in single quotes or after a backslash
// (mod-kit's mark, #1953), which holds no variable's value.
// `unread`, for a write reaching a whole folder whose files cannot be listed (#2395), says why.
// `inScript`, for a file a script file's own code writes (#2847), is that script as the command names it.
// `moved`, for a file a git move brings into the working tree (#3279), read from git before it runs.
// `move`, on every target a git move gives (#3279), is the move as written: on a file it brings in,
// so a refusal can name the command, and on a move the guard could not read (with `unread`), where
// it also carries what to do instead where there is something.
// `unknown`, on a file handed to a program mod-kit's write reader does not know (#3323), is the
// reader's own words for why it was read as a writer and what to do, which the refusal says.
type Target = { path?: string; folder?: string; word: string; text?: string; from?: string; run?: string; inScript?: string; tool?: true; removes?: true; quoted?: true; unexpanded?: true; values?: string[]; unread?: string; moved?: true; move?: { said: string; remedy?: string; merge?: true; kept?: string }; unknown?: { why: string; remedy: string }; ownUnfollowed?: true; suite?: string }

// A path without its `.` segments or a trailing slash (`lib/.` and `lib/` are lib), as git lists it.
const plainPath = (path: string) => path.replace(/\/\.(?=\/|$)/g, '').replace(/(.)\/+$/, '$1')

// #2395: every file under a folder, by git in the checkout it is in: each one tracked there and each
// one git would track (`--others --exclude-standard`), so a screen file new on the branch counts and
// an ignored build folder does not. The area check reads a folder by its own tracked list of the
// default branch (underTree), cached with its ranking, a different question: a screen file new on
// this branch is one the design round guard must see. A folder in no checkout is in no project
// (`tree: null`); a checkout git cannot list says why, so the write is held, failing closed.
const filesUnder = async ($: EngineInterface, asks: SecondAsk, folder: string): Promise<{ tree: string | null; files: string[] } | { unread: string }> => {
  const at = plainPath(folder)
  let tree: string | null
  try {
    tree = await kitTree($, asks, { path: at })
  } catch (err) {
    return { unread: `the disk could not say which checkout ${at} is in: ${message(err)}` }
  }
  if (tree === null) return { tree: null, files: [] }
  const rel = at === tree ? '' : relTo(at, tree)
  try {
    const r = await $.process.run(['git', '-C', tree, 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', `:(top,literal)${rel}`], { timeoutMs: 5000 })
    if (r.exitCode !== 0) return { unread: `git could not list them: ${r.stderr.trim().split('\n')[0] || `exit ${r.exitCode}`}` }
    if (r.isStdoutTruncated) return { unread: 'git listed more of them than could be read' }
    return { tree, files: [...new Set(r.stdout.split('\0').filter(Boolean))].map(f => `${tree}/${f}`) }
  } catch (err) {
    return { unread: `git could not list them: ${message(err)}` }
  }
}

// #3337: where a question is put to git. A checkout's folder (`git -C <folder>`), or, for a command
// that names its repository or its working folder apart from the folder it runs in, the options the
// command itself is read with, each value written out whole (`-C <folder> --git-dir=<repository>
// --work-tree=<folder>`), so git answers for the repository the command means and no other.
type GitAt = string | readonly string[]

// #3337: the repository a git command names apart from the folder it runs in (mod-kit's `gitDir` and
// `workTree`: --git-dir, --work-tree, GIT_DIR, GIT_WORK_TREE), as where to put the guard's questions
// (`at`) and the folder its files land in (`tree`), which git itself is asked for (`rev-parse
// --show-toplevel`) with the command's own naming, never worked out here: measured with git 2.51.1,
// with only the repository named that is the folder the command runs in, with only the working
// folder named the repository is the one found from that folder, and a relative value is read from
// the folder -C names. Undefined for a command naming neither. Why not, so the command is held,
// where the guard cannot tell: a value the shell fills in or an empty one, and a repository git
// cannot answer for (none there, one with no working folder, an answer that is no one folder).
const namedApart = async ($: EngineInterface, g: { gitDir?: string; workTree?: string }, dir: string, home: string): Promise<{ at: GitAt; tree: string } | { why: string } | undefined> => {
  if (g.gitDir === undefined && g.workTree === undefined) return undefined
  const at: string[] = ['-C', dir]
  // A value as the folder it names, or why it names none the guard can follow.
  const followed = (value: string, what: string): string | { why: string } =>
    value === '' || /[$`*?[\]]/.test(value.replace(/^\$(?:HOME|\{HOME\})(?=\/|$)/, ''))
      ? { why: `it names its ${what} as ${value === '' ? 'nothing' : value}, which the guard cannot follow to a folder` }
      : resolvePath(value, dir, home)
  if (g.gitDir !== undefined) {
    const repository = followed(g.gitDir, 'repository')
    if (typeof repository !== 'string') return repository
    at.push(`--git-dir=${repository}`)
  }
  if (g.workTree !== undefined) {
    const folder = followed(g.workTree, 'working folder')
    if (typeof folder !== 'string') return folder
    at.push(`--work-tree=${folder}`)
  }
  const top = await askGit($, at, ['rev-parse', '--show-toplevel'])
  const tree = 'out' in top ? top.out.replace(/\n$/, '') : ''
  if (!tree.startsWith('/') || tree.includes('\n')) return { why: `git could not say which repository and working folder it means: ${'why' in top ? top.why : 'git rev-parse --show-toplevel named no one folder'}` }
  return { at, tree: plainPath(tree) }
}

// #3279 (Dan, 2026-11-19, "Ask only if a look file arrives"): one read only question to git about a
// move, in the checkout it runs in. Never a command that changes anything: rev-parse, diff
// --name-status, log --no-walk, rev-list --no-walk, for-each-ref, ls-tree, merge-base, config read
// with --get or --get-regexp, and check-attr only. Why
// not, in words, where git cannot say: it fails, cannot run, runs past its time, or prints more than
// can be read whole. `at` is where the question is put (GitAt, #3337). Where git fails, `asked` and
// `stderr` carry the question and git's whole message, for a caller that must tell one failure from
// another (#3333, picksUnread). `git` is how git is run where that is not by its name alone (#3990,
// shipped.ts STORED_GIT, which reads only stored history).
type GitFailed = { why: string; code?: number; asked?: string; stderr?: string }
const askGit = async ($: EngineInterface, at: GitAt, args: string[], git: readonly string[] = ['git']): Promise<{ out: string } | GitFailed> => {
  const said = `git ${args.join(' ')}`
  try {
    const r = await $.process.run([...git, ...(typeof at === 'string' ? ['-C', at] : at), ...args], { timeoutMs: 5000 })
    if (r.exitCode !== 0) return { why: `${said} exited ${r.exitCode}: ${r.stderr.trim().split('\n')[0] || 'with no message'}`, code: r.exitCode, asked: said, stderr: r.stderr }
    if (r.isStdoutTruncated) return { why: `${said} printed more than could be read whole` }
    return { out: r.stdout }
  } catch (err) {
    return { why: `${said} could not be run: ${message(err)}` }
  }
}

// The commit a name is, as git knows it in this checkout, or why git does not know it here.
const commitOf = async ($: EngineInterface, at: GitAt, name: string): Promise<{ sha: string } | { why: string; remedy?: string }> => {
  const r = await askGit($, at, ['rev-parse', '--verify', '--quiet', `${name}^{commit}`])
  if ('out' in r && /^[0-9a-f]{40,64}$/.test(r.out.trim())) return { sha: r.out.trim() }
  // rev-parse --verify --quiet says nothing and exits 1 for a name that is no commit here.
  if ('code' in r && r.code === 1) return { why: `git does not know ${name} as a commit in this checkout`, remedy: MOVE_FETCH_REMEDY }
  return { why: 'why' in r ? r.why : `git rev-parse gave no commit for ${name}` }
}

// #3279 (Dan, 2026-11-20, "Skip what is on main"): of the files a merge of `commit`, or a rebase onto
// it, brings into `tree`, the ones still to ask about: every one but a look changing file (`look`)
// the commit holds exactly as the default branch does (rules.ts beyondDefault), which has shipped.
// The default branch is the one mod-kit reads from the checkout's own record of its remote, at the
// commit last fetched; it is never taken from the command, and nothing here reaches the network.
// Its questions change nothing and are asked only when a look changing file arrives: the default
// branch's commit (rev-parse), the newest commit the two share (merge-base), and, where that is
// not the commit itself, what the commit holds beyond it (diff --name-status); then, only where a
// file is about to be left out, the ones shipped.ts stillAsked puts. Each skip
// is written to the guard's log before the files are left out. Every file is returned, so asked
// about as before, where the checkout's branch cannot be read (a detached head too), it records no
// default branch, that branch was never fetched, or git fails, shares no commit or prints what
// cannot be read. A reader or a log that throws stops the whole check, which holds the call.
// #3990: a file about to be left out is still asked about where shipped.ts says so: the checkout
// reads its history through a graft, a merge program is named for the file, or the command gives
// merge settings of its own (`given`, shipped.ts givesMergeProgram), or the command line may write
// a file git reads its settings or attributes from (`writes`, lineWrites, read with the home
// folder `home`). `kept` takes each such file
// with what a refusal says of it, and the guard's log says why it stayed asked about.
const beyondDefaultBranch = async ($: EngineInterface, asks: SecondAsk, tree: string, commit: string, files: MovedFile[], look: (path: string) => boolean, said: string, given: string | undefined, writes: readonly LineWrite[], home: string, kept: Map<string, string>): Promise<MovedFile[]> => {
  const looks = files.filter(f => look(`${tree}/${f.rel}`))
  if (!looks.length) return files
  const b = await kitBranch($, asks, { path: tree })
  const ref = b === null || 'unreadable' in b ? undefined : defaultBranchRef(b.defaultBranch)
  if (ref === undefined) return files
  const tip = await commitOf($, tree, ref)
  if ('why' in tip) return files
  const base = await askGit($, tree, ['merge-base', commit, tip.sha])
  const shared = 'out' in base ? base.out.trim() : ''
  if (!/^[0-9a-f]{40,64}$/.test(shared)) return files
  let beyond: MovedFile[] = []
  if (shared !== commit) {
    const r = await askGit($, tree, ['diff', '--name-status', '-z', '--no-renames', shared, commit])
    const read = 'out' in r ? movedFiles(r.out, commit) : undefined
    if (read === undefined) return files
    beyond = read
  }
  const { shipped } = beyondDefault(looks, beyond)
  if (!shipped.length) return files
  const asked = await stillAsked((args, stored) => askGit($, tree, [...args], stored ? STORED_GIT : undefined), { commit, tip: tip.sha, shared, files: shipped.map(f => f.rel), said, given, writes, tree, home })
  for (const why of new Set(asked.values())) await $.ui.log(stillAskedSaid([...asked].flatMap(([rel, w]) => (w === why ? [rel] : [])), why), { to: 'debug' })
  for (const [rel, why] of asked) kept.set(rel, why)
  const skip = new Set(shipped.flatMap(f => (asked.has(f.rel) ? [] : [f.rel])))
  if (!skip.size) return files
  await $.ui.log(onDefaultSaid(said, [...skip], ref, tip.sha), { to: 'debug' })
  return files.filter(f => !skip.has(f.rel))
}

// Why the commits a cherry-pick or revert names could not be read, from git's failed answer. The
// fetch is named only where git's whole message is that it does not know one of them (#3333,
// rules.ts unknownCommitSaid): any other exit 128 is a damaged object, a damaged pack or no
// repository at all, and is said in git's own words with no remedy. The move is held either way.
const picksUnread = (r: GitFailed): { why: string; remedy?: string } => {
  if (r.code !== 128 || r.asked === undefined || r.stderr === undefined) return { why: r.why }
  return unknownCommitSaid(r.stderr) ? { why: r.why, remedy: MOVE_FETCH_REMEDY } : { why: commitsUnread(r.asked, r.stderr) }
}

// The files one move brings into the working tree of `tree` (#3279), as git says before it runs, each
// with the commit it is written from, or taken away; `restore` where a checkout's one name is a path
// git puts back from the index. Why not, where git cannot say, with what to do instead where there
// is something: a commit git does not know here is fetched first. `merged` takes out of what a merge
// or a rebase onto an upstream brings in the files not to ask about (beyondDefaultBranch); no other
// move's files go through it. Since #3337 `tree` is where each question is put (GitAt): the
// checkout's folder, or the command's own naming of its repository.
const moveFiles = async ($: EngineInterface, tree: GitAt, ask: MoveAsk, merged: (commit: string, files: MovedFile[]) => Promise<MovedFile[]>): Promise<{ files: MovedFile[] } | { restore: string } | { why: string; remedy?: string }> => {
  const diffed = async (args: string[], from: string): Promise<{ files: MovedFile[] } | { why: string }> => {
    const r = await askGit($, tree, ['diff', '--name-status', '-z', '--no-renames', ...args])
    if ('why' in r) return { why: r.why }
    const files = movedFiles(r.out, from)
    return files ? { files } : { why: `git diff ${args.join(' ')} printed what the guard could not read as a list of files` }
  }
  if (ask.ask === 'merge') {
    const files: MovedFile[] = []
    for (const c of ask.commits) {
      const commit = await commitOf($, tree, c)
      if ('why' in commit) return commit
      const got = await diffed([`HEAD...${commit.sha}`], commit.sha)
      if ('why' in got) return got
      files.push(...(await merged(commit.sha, got.files)))
    }
    return { files }
  }
  if (ask.ask === 'tree') {
    const commit = await commitOf($, tree, ask.commit)
    if ('why' in commit) return commit
    // A hard reset writes the commit over the working tree; a switch carries what is uncommitted with it.
    return diffed(ask.worktree ? ['-R', commit.sha] : ['HEAD', commit.sha], commit.sha)
  }
  if (ask.ask === 'picks' && ask.mainline !== undefined) {
    // #3337: with a mainline number past the first, each commit the command names (a range walked
    // as cherry-pick walks it) is read against that parent, turned round for a revert, which puts
    // back what the parent held. A commit with no such parent is one git cannot answer for: held.
    const listed = await askGit($, tree, ['rev-list', '--no-walk', ...ask.revs, '--'])
    if ('why' in listed) return picksUnread(listed)
    const shas = listed.out.split('\n').filter(Boolean)
    if (shas.some(sha => !/^[0-9a-f]{40,64}$/.test(sha))) return { why: 'git rev-list printed what the guard could not read as a list of commits' }
    if (shas.length > MAINLINE_PICKS_MAX) return { why: `it names ${shas.length} commits with a mainline number, more than the ${MAINLINE_PICKS_MAX} the guard reads one by one` }
    const files: MovedFile[] = []
    for (const sha of shas) {
      const parent = `${sha}^${ask.mainline}`
      const got = await diffed(ask.revert ? [sha, parent] : [parent, sha], ask.revert ? parent : sha)
      if ('why' in got) return { why: `git could not read commit ${sha.slice(0, 12)} against its parent ${ask.mainline}, the one the mainline number names: ${got.why}` }
      files.push(...got.files)
    }
    return { files }
  }
  if (ask.ask === 'picks') {
    const r = await askGit($, tree, ['log', '--no-walk', '--format=%x01%H', '--name-status', '-z', '--no-renames', '-m', '--first-parent', ...ask.revs, '--'])
    if ('why' in r) return picksUnread(r)
    const files = pickedFiles(r.out, ask.revert === true)
    return files ? { files } : { why: 'git log printed what the guard could not read as a list of files' }
  }
  if (ask.ask === 'stash') {
    const commit = await commitOf($, tree, ask.entry)
    if ('why' in commit) return { why: commit.why }
    const got = await diffed([`${commit.sha}^1`, commit.sha], commit.sha)
    if ('why' in got) return got
    // The files a stash made with --include-untracked holds apart, in its third parent.
    const third = await askGit($, tree, ['rev-parse', '--verify', '--quiet', `${commit.sha}^3^{commit}`])
    if ('why' in third) return third.code === 1 ? got : { why: third.why }
    const names = await askGit($, tree, ['ls-tree', '-r', '--name-only', '-z', `${commit.sha}^3`])
    if ('why' in names) return { why: names.why }
    return { files: [...got.files, ...names.out.split('\0').filter(Boolean).map(rel => ({ rel, from: `${commit.sha}^3` }))] }
  }
  // One name: a commit git knows, else the one remote branch of that name, which git makes a local
  // branch from, else for a checkout a path, which it puts back from the index.
  const commit = await commitOf($, tree, ask.name)
  if ('sha' in commit) return diffed(['HEAD', commit.sha], commit.sha)
  if (!('remedy' in commit)) return commit
  const remote = await askGit($, tree, ['for-each-ref', '--format=%(objectname)', `refs/remotes/*/${ask.name}`])
  if ('why' in remote) return { why: remote.why }
  const shas = remote.out.split('\n').filter(Boolean)
  if (shas.length === 1 && /^[0-9a-f]{40,64}$/.test(shas[0] as string)) return diffed(['HEAD', shas[0] as string], shas[0] as string)
  if (shas.length > 1) return { why: `more than one remote has a branch named ${ask.name}, and git does not say which it would take` }
  return ask.orPath ? { restore: ask.name } : commit
}

// #3279: every git move a command runs, as the files it brings into the working tree: each look
// changing one a target written from the commit it comes from (`moved`), judged as a checkout of
// that file from that commit is, or taken away. A move the guard could not read is a target that is
// held, saying why (`move`): one whose words cannot say (rules.ts gitMove), one in a folder that
// cannot be followed, one with a command before it on the line that may change what it brings in
// (anything but cd, what rules.ts leavesGitAlone lets a restore run beside, and a restore of named
// paths, which moves no commit and is judged for itself: so a fetch, a commit, another move, a
// script), one git cannot answer for, and one bringing in more look changing files than
// MOVE_FILES_MAX. A checkout's one name that is a path is a restore of it from the
// index, given as mod-kit gives one. A move in a folder that is in no checkout is in no project.
// #3337: which of GIT_DIR and GIT_WORK_TREE a call's text names anywhere but as a setting on a git
// command itself, the one place mod-kit's git reader hands them on from: an export, a plain
// assignment, a setting on another command, a value read from one. git reads such a variable only
// if it was exported, which no reader here follows, so a git command that does not name that
// repository or folder for itself may still be told one, and the guard cannot tell which.
const namedElsewhere = (command: string, commands: readonly RunCommand[]): ('GIT_DIR' | 'GIT_WORK_TREE')[] => {
  const onGit = commands.flatMap(c => ((c.words[0] ?? '').split('/').pop() === 'git' ? (c.env ?? []) : []))
  return (['GIT_DIR', 'GIT_WORK_TREE'] as const).filter(name => (command.match(new RegExp(`\\b${name}\\b`, 'g')) ?? []).length > onGit.filter(s => s.startsWith(`${name}=`)).length)
}
// Why a git command may be told its repository or working folder from elsewhere in the call
// (namedElsewhere), where it names none for itself; undefined where it may not.
const toldElsewhere = (g: { gitDir?: string; workTree?: string }, elsewhere: readonly ('GIT_DIR' | 'GIT_WORK_TREE')[]): string | undefined => {
  const name = elsewhere.find(n => (n === 'GIT_DIR' ? g.gitDir : g.workTree) === undefined)
  return name === undefined ? undefined : `the command names ${name} somewhere other than as a setting on a git command itself, so the guard cannot tell which working folder git writes in`
}

// #3990: the commands of a call as the guard looks for a git move in them. A command that only runs
// other text (rules.ts runsBehind) gives way to the commands that text holds, read by mod-kit's
// pipeline in the folder the command runs in and with the settings written in front of it, and each
// of those is read the same way in turn. Text that names git nowhere is not read again, so the
// command stays as mod-kit gave it. One wrapped more than RUNS_BEHIND_MAX deep is kept and marked
// `deep`, which holds it. mod-kit's own reading is not changed: this is the guard's reading of a
// move alone, and no other mod's verdict moves with it. An eval stays in its place, as the command
// that may change what a later move brings in, and carries what its text holds (`evals`): the shell
// reads that text again after filling in its values, so a move in it is held, never judged. Text
// eval or rtk hands to a shell that names git behind a first word the shell works out as it runs
// (rules.ts workedOutWord), or in a command that begins with a redirect (rules.ts redirectFirst),
// is kept and marked `unreadText`, which holds it. That shell works out every word of the text, so
// the same holds for a first word found behind a further command that runs its words
// (`eval "noglob $(...)"`): `inText` is who handed over the text the commands being read came
// from, at whatever depth. The eval or rtk command whose text
// holds such a command takes the mark itself, so the refusal quotes the command as it was written
// and says the text was not read, never that it holds a move. The marks are named apart from every
// field mod-kit gives a command, which the spread carries along.
type Reread = RunCommand & { deep?: true; evals?: readonly Reread[]; unreadText?: { runner: string; word: string; redirect?: true }; cut?: CutHeld }
// #3990: which commands of a list are the first half of one the reader cut in two at an input
// descriptor copied or closed (rules.ts cutAtDescriptor), by their place, where the command put
// back together and read again as text is one the guard judges: a move, a word that may be an
// alias for one, a setting it holds, or a command it could not read. Each is given with the
// command as written and the redirect. The list itself stays as the reader gave it, and a cut
// command that is none of those is not marked, so every other command is judged as it was.
type CutHeld = { said: string; redirect: string }
const cutCommands = async ($: EngineInterface, at: Where, commands: readonly RunCommand[], depth: number): Promise<Map<number, CutHeld>> => {
  const held = new Map<number, CutHeld>()
  for (let i = 0; i < commands.length; i++) {
    const cut = cutAtDescriptor(commands, i)
    if (cut === undefined) continue
    const c = commands[i] as RunCommand
    if (wordsNameGit(cut.words.join(' '))) {
      const mark = { said: wordsSaid([cut.said]), redirect: cut.redirect }
      if (depth >= RUNS_BEHIND_MAX) held.set(i, mark)
      else {
        const read = (await kitPipeline($, at.asks, { command: wordsAsText(cut.words), cwd: c.folder ?? at.cwd, home: at.home })) as readonly RunCommand[]
        const again = await rereadCommands($, at, c.env?.length ? read.map(r => ({ ...r, env: [...(c.env as string[]), ...(r.env ?? [])] })) : read, depth + 1)
        if ((await moveIn($, at, again)) !== undefined) held.set(i, mark)
      }
    }
    i = cut.last
  }
  return held
}
const rereadCommands = async ($: EngineInterface, at: Where, commands: readonly RunCommand[], depth = 0, inText?: string): Promise<Reread[]> => {
  const out: Reread[] = []
  const cuts = await cutCommands($, at, commands, depth)
  for (const [k, c] of commands.entries()) {
    const cut = cuts.get(k)
    if (cut !== undefined) {
      out.push({ ...c, cut })
      continue
    }
    const behind = runsBehind(c)
    // The words behind noglob and its kin in text eval or rtk handed over are part of that text,
    // which names git, and are read again whatever they name alone, so a first word the shell
    // works out is held behind them as it is where it begins the text. An eval or rtk in that text
    // hands on text of its own, read again only where that names git (rules.ts wordsNameGit).
    const sameText = inText !== undefined && behind !== undefined && !behind.evaled && !behind.joined
    if (behind === undefined || (!sameText && !wordsNameGit(behind.text))) {
      out.push(c)
      continue
    }
    if (depth >= RUNS_BEHIND_MAX) {
      out.push({ ...c, deep: true })
      continue
    }
    const inner = (await kitPipeline($, at.asks, { command: behind.text, cwd: c.folder ?? at.cwd, home: at.home })) as readonly RunCommand[]
    const runner = behind.evaled ? 'eval' : behind.joined ? `rtk ${c.words[0]}` : inText
    if (runner !== undefined) {
      const word = inner.map(r => workedOutWord(r.words)).find(w => w !== undefined)
      if (word !== undefined) {
        out.push({ ...c, unreadText: { runner, word } })
        continue
      }
      const redirect = inner.map(r => redirectFirst(r.words)).find(w => w !== undefined)
      if (redirect !== undefined) {
        out.push({ ...c, unreadText: { runner, word: redirect, redirect: true } })
        continue
      }
    }
    const placed = inner.map(r => ({ ...r, ...(c.folder === null ? { folder: null } : {}), ...(c.env?.length ? { env: [...c.env, ...(r.env ?? [])] } : {}) }))
    const read = await rereadCommands($, at, placed, depth + 1, runner)
    const unread = runner === undefined ? undefined : read.find(r => r.unreadText)?.unreadText
    if (unread) out.push({ ...c, unreadText: unread })
    else if (behind.evaled) out.push({ ...c, evals: read })
    else out.push(...read)
  }
  return out
}
// Why a git command is held for a program its own settings name (rules.ts givesGitProgram), from
// its words before the subcommand mod-kit read, or all of them where it read none.
const programGiven = (c: RunCommand, g: Pick<KitGit, 'sub' | 'args'>): ProgramGiven | undefined => givesGitProgram(c.words, leadOf(c, g), c.env ?? [])
// How many of a git command's words come before the word mod-kit read as the git command, or all
// of them where it read none.
const leadOf = (c: RunCommand, g: Pick<KitGit, 'sub' | 'args'>): number => (g.sub === undefined ? c.words.length : c.words.length - g.args.length - 1)

// #3990: every file the commands of a line write that a merge on that line may then read as one of
// git's own (shipped.ts LineWrite), each with the place on the line of the command that writes it
// (`at`): each redirect's file, and for a command that otherwise only reads, each file its own
// words have it write (rules.ts readerWrites). Taken from the whole line and not only what stands
// before the merge: a line can write the file while a merge it put in the background waits, and
// the caller leaves out the writes that cannot reach a merge. The text an eval hands on is read
// into only where rereadCommands read it, which is where that text names git as a word; any other
// eval is a command that does more than read, which holds a merge after it and is not read after
// one. `gits` is mod-kit's git reading of each command, where the caller has it.
type PlacedWrite = LineWrite & { at: number }
const lineWrites = async ($: EngineInterface, at: Where, commands: readonly Reread[], gits?: readonly (KitGit | null | undefined)[]): Promise<PlacedWrite[]> => {
  const writes: PlacedWrite[] = []
  for (const [j, c] of commands.entries()) {
    if (c.evals) {
      for (const w of await lineWrites($, at, c.evals)) writes.push({ ...w, at: j })
      continue
    }
    const said = wordsSaid(c.words)
    // The file a word names, where it names one the guard can place: by a whole path, or, with
    // `relative`, from the folder the command runs in where that could be followed.
    const placed = (word: string | undefined, relative: boolean): { path: string } | Record<string, never> => {
      if (word === undefined || !namesOneFile(word)) return {}
      const whole = /^(?:\/|~|\$HOME|\$\{HOME\})/.test(word)
      return whole || (relative && c.folder !== null) ? { path: resolvePath(word, c.folder ?? at.cwd, at.home) } : {}
    }
    for (const word of redirectWrites(c.words)) writes.push({ said, at: j, ...placed(word, true) })
    const isGit = (c.words[0] ?? '').split('/').pop() === 'git'
    const g = gits ? gits[j] : isGit ? await kitGit($, at.asks, { words: [...c.words], ...(c.env ? { env: [...c.env] } : {}) }) : undefined
    // git reads a file it writes by its own words from the folder it was told to run in, which
    // the guard does not work out here, so only a whole path places one.
    for (const word of readerWrites(c.words, g ?? undefined)) writes.push({ said, at: j, own: true, ...placed(word, !isGit) })
  }
  return writes
}
// The first of the commands a text holds that may move committed work, as its words: a git move,
// read or not, a git command that gives a program setting the guard holds, a git word that may be
// an alias for a move, one wrapped too deep to read, and one inside a further eval.
const moveIn = async ($: EngineInterface, at: Where, commands: readonly Reread[], redirects = 0): Promise<HeldInText | undefined> => {
  for (const c of commands) {
    if (c.deep) return { said: wholeSaid(c), unread: deepUnread() }
    if (c.unreadText) return { said: wholeSaid(c), unread: handedUnread(c.unreadText.runner, c.unreadText.word, c.unreadText.redirect) }
    if (c.cut) return { said: c.cut.said, unread: `which ${redirectCutSaid(c.cut.redirect)}` }
    if (c.evals) {
      const inner = await moveIn($, at, c.evals, redirects)
      if (inner !== undefined) return inner
    } else if ((c.words[0] ?? '').split('/').pop() === 'git') {
      const g = await kitGit($, at.asks, { words: [...c.words], ...(c.env ? { env: [...c.env] } : {}) })
      const redirected = await behindRedirect($, at, c, g ?? undefined, redirects)
      if (redirected !== undefined) return { said: wordsSaid(c.words), unread: `which ${redirectApartSaid(redirected)}` }
      const program = g ? programGiven(c, g) : undefined
      if (program !== undefined) return { said: wordsSaid(c.words), program: program.why, ...(program.address ? { address: true as const } : {}) }
      const apart = g ? settingApart(c.words, leadOf(c, g)) : undefined
      if (apart !== undefined) return { said: wordsSaid(c.words), unread: `which ${apart}` }
      if (gitMove(g ?? undefined)) return { said: wordsSaid(c.words) }
      if (mayBeAlias(g?.sub)) return { said: wordsSaid(c.words), unknown: g.sub }
    } else {
      const redirected = await behindRedirect($, at, c, undefined, redirects)
      if (redirected !== undefined) return { said: wordsSaid(c.words), unread: `which ${redirectApartSaid(redirected)}` }
    }
  }
  return undefined
}
// #3990: the redirect a command is held for, where one stands before git's own command word
// (rules.ts redirectApart) and the command read without it is one the guard judges: a move, a
// word that may be an alias for one, a setting it holds, or a command it could not read. A git
// command is read again without the redirect; one that begins with a redirect is read again as
// text wherever the words after it name git (rules.ts wordsNameGit), past whatever runs the git
// command it goes on to name and into the text it hands a shell or an eval. Undefined where no
// redirect stands there, and where the command behind it is none of those (`git 2>&1 status`).
// `g` is mod-kit's git reading of the command, where its first word is git.
const behindRedirect = async ($: EngineInterface, at: Where, c: Reread, g: KitGit | undefined, redirects = 0): Promise<string | undefined> => {
  const isGit = (c.words[0] ?? '').split('/').pop() === 'git'
  const began = isGit ? undefined : redirectApart(c.words)
  const apart = isGit ? (g ? redirectApart(c.words, leadOf(c, g)) : undefined) : began !== undefined && wordsNameGit(began.rest.join(' ')) ? began : undefined
  if (apart === undefined) return undefined
  if (redirects >= REDIRECTS_APART_MAX) return apart.redirect
  let behind: readonly Reread[]
  if (isGit) {
    // A word left where the git command stands that is no plain word, and no further redirect
    // to read past, is one the guard could not read.
    const again = await kitGit($, at.asks, { words: apart.rest, ...(c.env ? { env: [...c.env] } : {}) })
    if (again?.sub !== undefined && !/^[A-Za-z][A-Za-z0-9-]*$/.test(again.sub) && redirectApart(apart.rest, leadOf({ words: apart.rest }, again)) === undefined) return apart.redirect
    behind = [{ ...c, words: apart.rest }]
  } else {
    const read = (await kitPipeline($, at.asks, { command: wordsAsText(apart.rest), cwd: c.folder ?? at.cwd, home: at.home })) as readonly RunCommand[]
    behind = await rereadCommands($, at, c.env?.length ? read.map(r => ({ ...r, env: [...(c.env as string[]), ...(r.env ?? [])] })) : read)
  }
  return (await moveIn($, at, behind, redirects + 1)) === undefined ? undefined : apart.redirect
}

// #3990: what git's settings make of a git command whose first word the guard does not know as a
// command of git's own (rules.ts mayBeAlias), asked of git at the top of the checkout it runs in with
// `git config --get alias.<word>`, which changes nothing: exit 0 with the value, exit 1 and no
// message where there is no such alias (measured with git 2.51.1). An alias for a git command is
// read as that command, its words in the word's place, through mod-kit's git reader again, and one
// alias on to the next ALIAS_NAMES_MAX times at most. Undefined where the word is no alias, the
// command runs in no checkout, or a shell alias (`!`) holds no git move. Why not, so the command is
// held, wherever the guard cannot tell what git would take the word to mean: settings given on the
// command or beside it, a repository named apart, a folder that cannot be followed, a command
// before it on the line that may change git's settings (the rule a move has), git unable to
// answer, a value git cannot split, and a shell alias whose text holds a move, which the shell
// reads for itself.
type KitGit = NonNullable<Awaited<ReturnType<EngineInterface['modkit']['git']>>>
const aliasRead = async ($: EngineInterface, at: Where, c: RunCommand, g: KitGit, before: { command: RunCommand; writes: boolean } | undefined, elsewhere: readonly ('GIT_DIR' | 'GIT_WORK_TREE')[]): Promise<{ git: KitGit } | { why: string; remedy: string } | undefined> => {
  const sub = g.sub as string
  const held = (why: string, remedy = ALIAS_REMEDY) => ({ why: `${aliasWord(sub)}, and ${why}`, remedy })
  if (c.folder === null) return held('the folder it runs in could not be followed', 'Run it after a cd the guard can follow, or with git -C and the folder written out.')
  let lead = c.words.slice(0, c.words.length - g.args.length - 1)
  // git reads each -C from the one before it, and the folder read here is the last one alone.
  if (lead.filter(w => w === '-C').length > 1) return held('the command names more than one folder with -C, which the guard does not follow from one to the next', 'Run it with one -C and the folder written out, or after a cd the guard can follow, and the guard reads it then.')
  const folder = c.folder ?? at.cwd
  const dir = g.dir === undefined ? folder : resolvePath(g.dir, folder, at.home)
  let tree: string | null
  try {
    tree = await kitTree($, at.asks, { path: dir })
  } catch (err) {
    return held(`the disk could not say which checkout ${dir} is in: ${message(err)}`)
  }
  if (tree === null) return undefined
  const given = givesGitSettings(lead, c.env ?? [])
  if (given !== undefined) return held(`the command ${given}`)
  if (g.gitDir !== undefined || g.workTree !== undefined || toldElsewhere(g, elsewhere) !== undefined)
    return held(
      'the command names its repository or working folder apart from the folder it runs in, whose settings the guard does not read',
      "Run it from inside the repository it means, with no --git-dir, --work-tree, GIT_DIR or GIT_WORK_TREE, under git's own name for the command, and the guard reads it then.",
    )
  if (before !== undefined) return { why: unknownWordAfter(sub, before.command.words.slice(0, 6).join(' '), before.writes), remedy: MOVE_ALONE_REMEDY }
  let name = sub
  let args: readonly string[] = g.args
  for (let n = 0; n < ALIAS_NAMES_MAX; n++) {
    // Asked at the top of the checkout, where the move is judged: the folder as written may hold a
    // value the shell fills in and name no folder on disk.
    const r = await askGit($, tree, ['config', '--get', `alias.${name}`])
    if ('why' in r) return r.code === 1 && (r.stderr ?? '').trim() === '' ? undefined : held(`git could not say what its settings make of it: ${r.why}`)
    const value = r.out.replace(/\n$/, '')
    if (value.startsWith('!')) {
      if (!namesGit(value)) return undefined
      const inner = await moveIn($, at, await rereadCommands($, at, (await kitPipeline($, at.asks, { command: value.slice(1), cwd: tree, home: at.home })) as readonly RunCommand[]))
      return inner === undefined ? undefined : { why: `git's settings make ${name} a shell command that holds ${heldInText(inner)}`, remedy: ALIAS_REMEDY }
    }
    const words = splitAlias(value)
    if (words === undefined || !words.length) return { why: `git's settings give ${name} a value the guard cannot split into words`, remedy: ALIAS_REMEDY }
    const whole = [...lead, ...words, ...args]
    const stands = await kitGit($, at.asks, { words: whole, ...(c.env ? { env: [...c.env] } : {}) })
    if (!stands || stands.sub === undefined) return { why: `git's settings make ${name} stand for \`${wordsSaid(words)}\`, which names no git command the guard can read`, remedy: ALIAS_REMEDY }
    lead = whole.slice(0, whole.length - stands.args.length - 1)
    const set = givesGitSettings(lead, [])
    if (set !== undefined) return { why: `git's settings make ${name} stand for \`${wordsSaid(words)}\`, which ${set}`, remedy: ALIAS_REMEDY }
    if (!mayBeAlias(stands.sub)) return { git: stands }
    name = stands.sub
    args = stands.args
  }
  return { why: `git's settings make ${sub} another name through more names than the guard follows (${ALIAS_NAMES_MAX})`, remedy: ALIAS_REMEDY }
}
const RUNS_BEHIND_REMEDY = 'Run the git command itself as its own command, with nothing in front of it, and the guard reads it then.'
// A command's words as a refusal quotes them, cut short where they run long.
const wordsSaid = (words: readonly string[]): string => {
  const said = words.join(' ')
  return said.length > 120 ? `${said.slice(0, 117)}...` : said
}
// A command the guard did not read into, quoted with the programs mod-kit read past to name it
// (`rtk` before `err`), so the refusal shows the command as it was written.
const wholeSaid = (c: RunCommand): string => wordsSaid([...(c.behind ?? []), ...c.words])

// `misplaced` (#3337) is why what git itself writes on the line (a checkout or restore of paths, git
// rm, git mv, which mod-kit's reader places from the command's words alone, asking git nothing) may
// land somewhere other than where the reader placed it: the command names its repository or working
// folder apart and git, asked with that naming, cannot say where its files land, or says a folder
// that is not the one the words give. A repository can keep its own working folder in its settings
// (core.worktree, as a submodule's does), and named by --git-dir or GIT_DIR alone its files land
// there, not in the folder the command runs in (measured with git 2.51.1). So is a command that may
// be told its repository or working folder from elsewhere in the call (toldElsewhere): for both,
// and for a working folder named by a value it cannot follow, the reader hands on the path in the
// folder the command runs in, as it did before #3337, so the guards that judge by that path judge
// the calls they always did, and this guard holds rather than act on the guess.
const movedTargets = async ($: EngineInterface, command: string, at: Where): Promise<{ targets: Target[]; restores: { word: string; path: string }[]; misplaced?: string }> => {
  const targets: Target[] = []
  const restores: { word: string; path: string }[] = []
  let misplaced: string | undefined
  if (!namesGit(command)) return { targets, restores }
  const typed = await kitPipeline($, at.asks, { command, cwd: at.cwd, home: at.home })
  const commands = await rereadCommands($, at, typed as readonly RunCommand[])
  const gits: (Awaited<ReturnType<typeof $.modkit.git>> | undefined)[] = []
  // With the settings each command runs with (#3337), which may name its repository (GIT_DIR, GIT_WORK_TREE).
  for (const c of commands) gits.push((c.words[0] ?? '').split('/').pop() === 'git' ? await kitGit($, at.asks, { words: [...c.words], ...(c.env ? { env: [...c.env] } : {}) }) : undefined)
  const look = (p: string) => shapeKind(p) !== null || isModHookTs(p)
  const elsewhere = namedElsewhere(command, commands)
  // The first command before the i-th on the line that may change what a move brings in, or what
  // git's settings hold: anything but cd, a command that only reads and a restore of named paths.
  const blocks = (b: RunCommand, j: number): boolean => b.words[0] !== 'cd' && !leavesGitAlone(b.words, gits[j] ?? undefined) && !pathRestore(gits[j] ?? undefined)
  const blocksBefore = (i: number): number => commands.slice(0, i).findIndex(blocks)
  // The first command before the i-th after which git cannot be asked what its settings make of
  // a word: one of those, or one that writes a file through a redirect, which may be a file git
  // reads its settings from. A move is not held by such a write, which changes nothing it brings
  // in; where the file may be one of git's, a merge of the default branch has every file asked
  // about (`written`, below).
  const settingsBefore = (i: number): { command: RunCommand; writes: boolean } | undefined => {
    const j = commands.slice(0, i).findIndex((b, k) => blocks(b, k) || writesThroughRedirect(b.words))
    const command = commands[j]
    return command === undefined ? undefined : { command, writes: !blocks(command, j) }
  }
  const written = await lineWrites($, at, commands, gits)
  // The writes that can reach the move at `i`: every one before it, and of those after it all but
  // the ones a plain line (rules.ts plainLine) with nothing in the background runs only once that
  // move has finished (rules.ts runsAfter). A line is read as plain only where each command is
  // one mod-kit read from the call's own text, with a `${NAME}` taken for the plain value it is,
  // and only where each stands where the reader lists it (rules.ts listedAsRun): a shell handed
  // the move as text is listed after it, and its own redirect is opened before the move starts.
  const sequence = typed.length === commands.length && commands.every((c, k) => c === typed[k]) && listedAsRun(typed) && plainLine(command.replace(/\$\{\w+\}/g, '$'), typed) && !BACKGROUND.test(command)
  const reaching = (i: number): readonly LineWrite[] => {
    const later = sequence ? runsAfter(commands, i) : undefined
    return later ? written.filter(w => !later.has(w.at)) : written
  }
  for (const [i, c] of commands.entries()) {
    let g = gits[i]
    if (g && misplaced === undefined && ['checkout', 'restore', 'rm', 'mv'].includes(g.sub ?? '') && c.folder !== null) {
      // Told its repository or working folder from elsewhere in the call, the reader's path is the
      // folder the command runs in, a guess it keeps for the guards that judge by it.
      const told = toldElsewhere(g, elsewhere)
      if (told !== undefined) misplaced = told
      else if (g.gitDir !== undefined || g.workTree !== undefined) {
        const ranIn = g.dir === undefined ? (c.folder ?? at.cwd) : resolvePath(g.dir, c.folder ?? at.cwd, at.home)
        const named = await namedApart($, g, ranIn, at.home)
        // The top of the working folder as the reader takes it from the words: the one named, else the folder it runs in.
        const worded = plainPath(g.workTree === undefined ? ranIn : resolvePath(g.workTree, ranIn, at.home))
        if (named !== undefined && 'why' in named) misplaced = named.why
        else if (named !== undefined && named.tree !== worded) misplaced = `git says its files land in ${named.tree}, the working folder the repository it names keeps, not in ${worded}`
      }
    }
    if (c.deep) {
      const said = wholeSaid(c)
      targets.push({ word: said, unread: `it names git inside more commands that each run the next than the guard reads (${RUNS_BEHIND_MAX})`, move: { said, remedy: RUNS_BEHIND_REMEDY } })
      continue
    }
    if (c.unreadText) {
      const said = wholeSaid(c)
      targets.push({ word: said, unread: textUnread(c.unreadText.runner, c.unreadText.word, c.unreadText.redirect), move: { said, remedy: TEXT_UNREAD_REMEDY } })
      continue
    }
    // A command the reader cut in two at an input descriptor copied or closed, which read as the
    // one command it is holds something the guard judges (#3990): neither half is what git runs.
    if (c.cut) {
      targets.push({ word: c.cut.said, unread: `the command ${redirectCutSaid(c.cut.redirect)}`, move: { said: c.cut.said, remedy: REDIRECT_CUT_REMEDY } })
      continue
    }
    if (c.evals) {
      const inner = await moveIn($, at, c.evals)
      if (inner !== undefined) {
        const said = wordsSaid(c.words)
        targets.push({ word: said, unread: evalMoveUnread(inner), move: { said, remedy: inner.program === undefined ? EVAL_MOVE_REMEDY : inner.address ? EVAL_ADDRESS_REMEDY : EVAL_PROGRAM_REMEDY } })
      }
      continue
    }
    // A redirect before the word mod-kit's reader took for the git command, or before git itself,
    // holds a command the guard would judge without it (#3990): what `g` says of such a command is
    // not what git runs.
    const redirected = await behindRedirect($, at, c, g ?? undefined)
    if (redirected !== undefined) {
      const said = wordsSaid(c.words)
      targets.push({ word: said, unread: `the command ${redirectApartSaid(redirected)}`, move: { said, remedy: REDIRECT_APART_REMEDY } })
      continue
    }
    // A setting that names a program for git to run holds the command whatever its word (#3990):
    // git starts that program from commands that are no move.
    const program = g ? programGiven(c, g) : undefined
    if (program !== undefined) {
      const said = wordsSaid(c.words)
      targets.push({ word: said, unread: `the command ${program.why}`, move: { said, remedy: program.address ? ADDRESS_SETTING_REMEDY : PROGRAM_SETTING_REMEDY } })
      continue
    }
    // So does `--config-env` with its setting as a word of its own, whatever the command is
    // (rules.ts settingApart).
    const settingRead = g ? settingApart(c.words, leadOf(c, g)) : undefined
    if (settingRead !== undefined) {
      const said = wordsSaid(c.words)
      targets.push({ word: said, unread: `the command ${settingRead}`, move: { said, remedy: SETTING_APART_REMEDY } })
      continue
    }
    let move = gitMove(g ?? undefined)
    if (g && !move && mayBeAlias(g.sub)) {
      // A word git's settings may make another name for a move (#3990) is read as the command it
      // stands for and judged below as that command, quoted as the session wrote it.
      const said = wordsSaid(['git', g.sub, ...g.args])
      const alias = await aliasRead($, at, c, g, settingsBefore(i), elsewhere)
      if (alias === undefined) continue
      if ('why' in alias) {
        targets.push({ word: said, unread: alias.why, move: { said, remedy: alias.remedy } })
        continue
      }
      g = alias.git
      const stands = gitMove(g)
      move = stands === undefined ? undefined : { ...stands, said }
    }
    if (!g || !move) continue
    const held = (unread: string, remedy?: string) => targets.push({ word: move.said, unread, move: { said: move.said, ...(remedy === undefined ? {} : { remedy }) } })
    if ('unread' in move) {
      held(move.unread, move.remedy)
      continue
    }
    if (c.folder === null) {
      held('the folder it runs in could not be followed', 'Run it after a cd the guard can follow, or with git -C and the folder written out.')
      continue
    }
    const folder = c.folder ?? at.cwd
    const dir = g.dir === undefined ? folder : resolvePath(g.dir, folder, at.home)
    // #3337: a command naming its repository or working folder apart is asked about with that
    // naming, and its files land where git says; one the guard cannot tell the repository of is held.
    const apart = await namedApart($, g, dir, at.home)
    if (apart !== undefined && 'why' in apart) {
      held(apart.why)
      continue
    }
    let tree: string | null
    if (apart !== undefined) tree = apart.tree
    else
      try {
        tree = await kitTree($, at.asks, { path: dir })
      } catch (err) {
        held(`the disk could not say which checkout ${dir} is in: ${message(err)}`)
        continue
      }
    if (tree === null) continue
    const first = blocksBefore(i)
    if (first >= 0) {
      const before = commands[first] as RunCommand
      const fetches = ['fetch', 'pull', 'remote'].includes(gits[first]?.sub ?? '')
      held(`\`${before.words.slice(0, 6).join(' ')}\` runs before it in the same command and may change what it brings in`, fetches ? MOVE_FETCH_REMEDY : MOVE_ALONE_REMEDY)
      continue
    }
    // What is on the default branch is skipped only for a move read in the checkout it runs in
    // (#3337): the default branch is mod-kit's reading of the checkout on disk, which is not asked
    // of a repository named apart, so every file such a move brings in is asked about.
    // #3990: the merge settings the command gives git itself. A word that is an alias stands for
    // other words, so every word of the command is read for them.
    const given = givesMergeProgram(c.words, g === gits[i] ? c.words.length - g.args.length - 1 : c.words.length, c.env ?? [])
    const kept = new Map<string, string>()
    const got = await moveFiles($, apart?.at ?? tree, move.ask, apart !== undefined ? async (_commit, files) => files : (commit, files) => beyondDefaultBranch($, at.asks, tree, commit, files, look, move.said, given, reaching(i), at.home, kept))
    if ('why' in got) {
      held(got.why, got.remedy)
      continue
    }
    if ('restore' in got) {
      // git reads a path from the folder the command runs in, or, told its working folder, from
      // that folder's top when the command runs outside it (#3337, measured with git 2.51.1).
      const from = apart === undefined || dir === tree || dir.startsWith(`${tree}/`) ? dir : tree
      restores.push({ word: got.restore, path: resolvePath(got.restore, from, at.home) })
      continue
    }
    const files = got.files.filter(f => look(`${tree}/${f.rel}`))
    if (files.length > MOVE_FILES_MAX) {
      held(`it brings in ${files.length} files that may change the look, more than the ${MOVE_FILES_MAX} the guard reads one by one`)
      continue
    }
    for (const f of files) targets.push({ word: f.rel, path: `${tree}/${f.rel}`, move: { said: move.said, ...(g.sub === 'merge' ? { merge: true as const } : {}), ...(kept.has(f.rel) ? { kept: kept.get(f.rel) as string } : {}) }, ...('removes' in f ? { removes: true as const } : { from: f.from, moved: true as const }) })
  }
  return { targets, restores, ...(misplaced === undefined ? {} : { misplaced }) }
}

// #2395: a write marked `tree` reaches every file under its folder (a find -exec on the folder, rm -r,
// git putting back a whole folder, and since #2372 a macOS cp -R of a folder ending in a slash), and a
// copy also lands every file under each of its sources there, under the same name below it. Each such
// file that could change the look is a target of its own, judged as a named one would be: a removal
// stays a removal, and what git puts back is read from where it puts it back from. Files that change
// no look are left out, so a folder holding none adds nothing. A folder whose files cannot be listed,
// or a copy from a folder in no checkout, whose files cannot be listed either, is a target that
// cannot be followed, held, where the folder written is in a checkout.
const underTargets = async ($: EngineInterface, asks: SecondAsk, x: { word: string; path: string; sources?: string[]; removes?: true; from?: string }): Promise<Target[]> => {
  const dest = plainPath(x.path)
  const look = (p: string) => shapeKind(p) !== null || isModHookTs(p)
  const here = await filesUnder($, asks, dest)
  if ('unread' in here) return [{ word: x.word, unread: `${x.word} reaches every file under it, and the files under it cannot be listed: ${here.unread}` }]
  if (here.tree === null) return []
  const out: Target[] = here.files.filter(look).map(p => ({ word: p, path: p, ...(x.removes ? { removes: true as const } : {}), ...(x.from !== undefined ? { from: x.from } : {}) }))
  for (const s of x.sources ?? []) {
    const src = plainPath(s)
    const from = await filesUnder($, asks, src)
    if ('unread' in from || from.tree === null) {
      out.push({ word: x.word, unread: `${x.word} gets every file under ${src}, and the files under ${src} cannot be listed: ${'unread' in from ? from.unread : 'it is in no checkout'}` })
      continue
    }
    // A file source lists only itself, and lands under its own name, read as a write of it already.
    for (const f of from.files) if (f.startsWith(`${src}/`) && look(f)) out.push({ word: `${dest}/${f.slice(src.length + 1)}`, path: `${dest}/${f.slice(src.length + 1)}` })
  }
  return out
}

// #2934: mod-kit gives a removal no `values`, as it gives a write, so what a variable alone that it
// could not follow may hold is read by the same reader from a write of that variable appended to the
// command. Only where the command runs mktemp, the one value a removal is let through on (freshTemp,
// #2171); anything the appended line cannot be read from gives none, and the removal is held. Since
// #2960 the variable a name starts from too (`$D/sub`), where the rest stays inside it.
const removalValues = async ($: EngineInterface, command: string, word: string, at: Where): Promise<string[] | undefined> => {
  const lead = leadingVariable(word)
  if (lead === undefined || !command.includes('mktemp')) return undefined
  const probe = await kitWrites($, at.asks, { command: `${command}\n: > ${lead}`, cwd: at.cwd, home: at.home })
  return [...probe.files].reverse().find(f => f.word === lead)?.values
}

// Every file a call writes or removes, and whether it may write the guard's own record where its
// words do not say what it writes.
const targetsOf = async ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where): Promise<{ targets: Target[]; storeMentioned: boolean }> => {
  // Every tool but the shell names the files it writes by a path in its input (lessons review of
  // #991): Write, Edit, MultiEdit, NotebookEdit and any tool added later, a reading tool excepted.
  if (tool !== 'Bash') {
    if (READS_ONLY.has(tool)) return { targets: [], storeMentioned: false }
    // A Write's content is the whole file; any other tool's text is judged beside the file as it is.
    const text = tool === 'Write' ? String(input.content ?? '') : undefined
    return { targets: pathsOf(input).map(word => ({ path: resolvePath(word, at.cwd, at.home), word, ...(text === undefined ? {} : { text }) })), storeMentioned: false }
  }
  const command = String(input.command ?? '')
  // #3057: a command running what it names through an array of plain words is read as it runs, as
  // a script's text is (spelt below).
  const typedArrays = command.includes('[@]}') ? literalArrays(command, command) : undefined
  const read = typedArrays?.size ? (await spelt($, at.asks, command, (await kitPipeline($, at.asks, { command, cwd: at.cwd, home: at.home })) as readonly RunCommand[], at.cwd, command, at.home)).text : command
  const w = await kitWrites($, at.asks, { command: read, cwd: at.cwd, home: at.home })
  const targets: Target[] = []
  // Whether the command names the session's scratchpad, where a round's files go (#1191).
  const scratch = namesScratchpad(command, at.session, at.temps)
  // A write, removal or putting back marked `tree`, read for the files under its folder (#2395).
  const trees: Parameters<typeof underTargets>[2][] = []
  for (const f of w.files) {
    targets.push({ word: f.word, ...(f.path ? { path: f.path } : {}), ...(f.folder ? { folder: f.folder } : {}), ...(f.values ? { values: f.values } : {}) })
    if (f.tree && f.path) trees.push({ word: f.word, path: f.path, ...(f.sources ? { sources: f.sources } : {}) })
  }
  // A removal or an emptying changes the look as surely as a write; a stamp, a folder or a mode does not.
  for (const c of w.changes)
    if (c.does === 'remove' || c.does === 'truncate') {
      // A find -delete limited to a name no look changing file can have (`-name "*.pyc"`) takes no
      // such file away, wherever it runs (seen 2026-11-13: one clearing bytecode was held for a page
      // under the folder). One whose names may be one is judged by every file under it, as before.
      if (c.names && findNamesReachNoLook(c.names)) continue
      // A removal of a variable mod-kit could not follow carries what it may hold, for freshTemp (#2934).
      const values = c.does === 'remove' && !c.path && !c.folder ? await removalValues($, command, c.word, at) : undefined
      targets.push({ word: c.word, ...(c.path ? { path: c.path } : {}), ...(c.folder ? { folder: c.folder } : {}), ...(c.does === 'remove' ? { removes: true as const } : {}), ...(values ? { values } : {}) })
      // A folder taken away in a throwaway place is never listed (#2792).
      if (c.tree && c.path && !(c.does === 'remove' && throwaway(plainPath(c.path), at))) trees.push({ word: c.word, path: c.path, ...(c.does === 'remove' ? { removes: true as const } : {}) })
    }
  // What git itself changes (#1136, Dan, 2026-10-13): a checkout of a path or a restore puts a file
  // back, git rm and git mv take it away or move it, each changing the look as a write does. A git
  // pathspec matched across folders (`:/x`, a pattern) has no path, so it is held as a write that
  // cannot be followed, or judged as a pattern. What a checkout or restore puts back is judged by the
  // lines it changes, as an edit is (#1158).
  // What git takes away is a removal as rm's is, so a name the shell fills in is held the same (#2934).
  for (const g of w.byGit ?? []) {
    targets.push({ word: g.word, ...(g.path ? { path: g.path } : {}), ...(g.does === 'write' && g.from !== undefined ? { from: g.from } : {}), ...(g.does === 'remove' ? { removes: true as const } : {}) })
    if (g.tree && g.path) trees.push({ word: g.word, path: g.path, ...(g.does === 'remove' ? { removes: true as const } : {}), ...(g.does === 'write' && g.from !== undefined ? { from: g.from } : {}) })
  }
  // What a git move brings into the working tree (#3279), asked of git before it runs; a checkout's
  // one name that is a path is the restore of it from the index it is, all under it.
  const moves = await movedTargets($, command, at)
  // #3337: where git's own files may land somewhere other than the reader placed them, each one
  // that may change the look is held, saying why: a name with no extension, which may be a whole
  // folder, a pattern, a look changing name, and any TypeScript file, which is a mod's hook file in
  // the right folder.
  if (moves.misplaced !== undefined)
    for (const g of w.byGit ?? [])
      if (!/[^/.]\.[A-Za-z0-9]+$/.test(g.word) || isPattern(g.word) || shapeKind(g.word) !== null || /\.[mc]?ts$/i.test(g.word))
        targets.push({ word: g.word, unread: `where the command ${g.does === 'remove' ? 'takes away' : 'writes'} ${g.word} could not be followed: ${moves.misplaced}` })
  targets.push(...moves.targets)
  for (const r of moves.restores) {
    targets.push({ word: r.word, path: r.path, from: '' })
    trees.push({ word: r.word, path: r.path, from: '' })
  }
  for (const x of trees) targets.push(...(await underTargets($, at.asks, x)))
  // Each script file the command runs that the guard reads (#2847, #2855, scriptsRun below), with
  // what mod-kit's write reader gives of its text, read once here for both uses below. A shell
  // script's text goes to mod-kit's readers as it is written: they keep a `[[ ]]` test whole and read
  // a trap's text as the commands it runs (#3021), which this guard did for itself before (#2924).
  const runs = await scriptsRun($, command, at)
  // The command and every script text read for it, for #2991's madeTemp: a variable another script it
  // reads in may set is held to every assignment in any of them, and a TMPDIR the command sets
  // (`TMPDIR=app bash suite.sh`) counts as one the script sets.
  const scriptsText = [command, ...runs.map(r => ('unread' in r ? '' : r.text))].join('\n')
  const readings = new Map<ScriptRun, { read: ScriptReading & Awaited<ReturnType<typeof $.modkit.writes>>; commands?: readonly RunCommand[]; text?: string }>()
  for (const s of runs) {
    if ('unread' in s) continue
    const cwd = s.folder ?? UNPLACED
    if (s.lang !== 'shell') {
      readings.set(s, { read: await kitWrites($, at.asks, { command: asProgram(s.lang, s.text), cwd, home: at.home }) })
      continue
    }
    const plain = (await kitPipeline($, at.asks, { command: s.text, cwd, home: at.home })) as readonly RunCommand[]
    const { text, commands } = await spelt($, at.asks, s.text, plain, cwd, scriptsText, at.home)
    readings.set(s, { read: await kitWrites($, at.asks, { command: text, cwd, home: at.home }), commands, text })
  }
  // #2924: a shell script that cannot write what it is handed (rules.ts closedScripts: every file its
  // own commands write named in its own text or a temporary file it made, nothing run later from a
  // value, no other script run, every file it sources the same), whose arguments are therefore not
  // judged as writes. On 2026-11-13 milestone-candidates.sh handed an issue title naming page.html
  // was held as writing a file of that name.
  const closed = closedScripts(runs, s => readings.get(s), scriptsText, at.home)
  // A script file the command runs (#1586, measured live on 2026-10-23: `python3 gen.py app/page.tsx`
  // and make-settled.py handed a page under docs/design were not held): what it writes cannot be read
  // before it runs, so each file it is handed as an argument is judged as a write of it, as an Edit of
  // that file would be. What it writes that no argument names, a path in its own code, is read below
  // since #2847 for a python or node script.
  // The spool helper's note writes none of what it is handed (#1747, rules.ts spoolNote).
  for (const r of w.runs ?? []) {
    if (spoolNote(r, at.home)) continue
    // Its own text read whole, a shell script that cannot write what it is handed (#2924); a tool or
    // module (npx, python -m) has no file of its own here, and is judged as before.
    if (r.path !== undefined && !r.tool && closed.has(r.path)) continue
    for (const a of r.args) {
      // A pattern the shell matched against no file, every pattern character quoted (#1951: the
      // search term '*push*' a sweep script was handed), reaches a script file as its characters, so
      // it is judged as the one file they name, as every other argument a script is handed is
      // (#1586): what a script then matches itself is what it chooses, which is not read, as with a
      // folder it is handed. Read so only where that name is no look changing file, no mod's hook
      // file and holds no group (#1773 reads groups as the names they spell); otherwise, and for a
      // tool, which expands its own operands (#1815), it is the pattern it was.
      const literal = a.quoted && !r.tool && a.folder ? `${a.folder}/${a.word.split('/').pop() ?? ''}` : undefined
      if (literal && shapeKind(literal) === null && !isModHookTs(literal) && !isModHook(literal) && !isGroupPattern(literal.split('/').pop() ?? '')) {
        targets.push({ word: a.word, path: literal, run: r.path ?? r.script, quoted: true })
        continue
      }
      targets.push({
        word: a.word,
        ...(a.path ? { path: a.path } : {}),
        ...(a.folder ? { folder: a.folder } : {}),
        ...(r.tool ? { tool: true as const } : {}),
        // Only the reader's own `true` (#3620): anything else there is no mark, and the word is
        // judged as one the shell may fill in.
        ...(a.unexpanded === true ? { unexpanded: true as const } : {}),
        // #3323: a program the reader does not know, with the reader's own words for it.
        ...(r.unknown ? { unknown: { why: r.why ?? `${r.script} is ${r.what}`, remedy: r.remedy ?? '' } } : {}),
        run: r.path ?? r.script,
      })
    }
  }
  for (const u of w.unnamed) {
    // #2727: a program whose judge could not read it only for a module or file it loads by a name
    // built at run time (`require(process.argv[1])`), with no write, process or code built at run
    // time in its own text, writes nothing of its own: a node script printing a JSON file's keys was
    // held as writing the file it read. Judged as one loading a local module by a fixed name is,
    // whose module no reader follows, as the area check reads it since #2920.
    if (u.onlyLoads) continue
    // A program whose text names every file it writes is judged by those files (#830).
    if (u.targets) {
      for (const t of u.targets) targets.push({ path: t, word: t })
      continue
    }
    // A program the reader read is judged by its own text, in the folder it runs in (#1151): the
    // command's other heredocs are another command's data (a design round's spec naming its
    // stylesheet), and a bare name lands where the program runs, never in the session's folder.
    // After a cd the reader cannot follow, a bare name's place is unknown, and is held as such.
    // Only the names it can open count (#1165): mod-kit's `code` blanks what it holds only as data (a
    // comment, a block spanning lines it puts in a file), so test data quoting app/page.tsx is not a
    // write to it. Where mod-kit cannot tell data from code it gives none, and the whole text is read.
    if (u.program !== undefined) {
      // Its own words count too: a file handed to it as an argument (`python3 - app/site.css <<EOF`,
      // read as sys.argv) is one it may write (lessons review of #1151). A -c program is one of its
      // words, read as its code instead.
      const read = [u.code ?? u.program, ...u.words.filter(x => x !== u.program)].join('\n')
      targets.push(...(await programGuesses($, read, u.folder, at, scratch, command)))
      continue
    }
    // A patch git apply, git am or patch reads from files is judged by the files it changes (#3022,
    // patchTargets), never by every name its text mentions.
    if (u.what === 'a patch') {
      const changed = await patchTargets($, u, command, at)
      if (changed) {
        targets.push(...changed)
        continue
      }
    }
    // Otherwise what the command, and any patch or script file it reads, mentions is the guess. One it
    // reads from a device or a fifo is never opened (#1765), as a missing one never was: the read
    // waits for ever, and one fed on standard input is the heredoc, already in the command.
    const texts = [command, ...(await inputTexts({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) }, u.inputs))]
    const named = scratch || texts.slice(1).some(t => namesScratchpad(t, at.session, at.temps))
    // A patch or script file is read in pieces, and each guess at a name it holds reads the whole text
    // again, so both pause as they go (#2948): a 2,234 line patch of captured pages held the hooks
    // worker past its heartbeat.
    const pace = pacer(Date.now, pauseTurn($))
    for (const t of texts)
      for (const m of await namesInPieces(t, mentionedLookFiles, pauseTurn($))) {
        const g = await guessAt($, m, at.cwd, at, named, t, command)
        if (g) targets.push(g)
        await pace()
      }
  }
  // #3021: a command mod-kit marks `unread` (eval, a command a value names, an alias, ssh, a trap
  // whose text the shell expands, a word rtk's proxy splits) runs what its words do not say, so its
  // words were read as writing nothing: `eval "printf 'a{}' > app/site.css"` ran unasked. Judged as
  // a program the reader could not read is, by the look and mod hook files its words name, each
  // placed in the folder mod-kit says it runs in, and held as could not check where that is unknown.
  // One naming no such file passes as before (`"$@"`, `eval "$(ssh-agent -s)"`).
  for (const u of w.unread ?? []) targets.push(...(await programGuesses($, u.words.join('\n'), u.folder, at, scratch, command)))
  // A write the words do not name, or a destination the reader could not follow, may be the record
  // when the command names the plugin store at all: refused, failing closed as ask before saving does
  // for lasting memory (lessons review of #991).
  // A python or node script file the command runs (#2847), and since #2855 a shell script, a script
  // it runs and a module a script imports (scriptsRunIn), read for what its own code writes, as
  // mod-kit reads inline code: each file its code names and writes is judged as a write of it. Where
  // its code does not name every file it writes, each mod hook file its text names is judged too, as
  // a shell write to it is (read again once it ran, so one only read passes), and so is a look
  // changing file it names from the top of the disk or the home folder. A relative look changing name
  // in such a script is not: over 14 days of this Mac's commands every one was usage text, a docstring
  // or a fixture for a scratch repository (make-switcher.py's `<out.html>`), never a write, where an
  // inline program's names are its own (#1151); since #3279 one in a script kept in a temporary
  // folder is held as could not check, below. A file its code names where the folder it runs in
  // cannot be followed, or a script that cannot be read, is held as could not check, and so since
  // #3214 is one that cannot be found, named through a variable the command never sets. A script whose
  // writes are not all named and whose text names the plugin store may write the guard's record,
  // refused as a command naming the store is.
  let scriptStore = false
  for (const s of runs) {
    if ('unread' in s) {
      targets.push({ word: s.word, unread: s.unread, inScript: s.word })
      continue
    }
    const read = (readings.get(s) as { read: Awaited<ReturnType<typeof $.modkit.writes>> }).read
    const named = scratch || namesScratchpad(s.text, at.session, at.temps)
    // #2855: a shell script's own commands, read as mod-kit reads a command line: each file they write,
    // take away or empty by a name the reader places is judged as a write of it. A name placed only
    // under a folder that cannot be followed is held as could not check. A destination named by a
    // variable the script does not set to one value, a pattern or a command's output is not judged
    // (over 14 days of this Mac's commands such names were a test's fixture folder or the script's own
    // arguments, which #1586 judges already), and nor is what git puts back there.
    if (s.lang === 'shell')
      for (const f of [...read.files, ...read.changes.filter(c => c.does === 'remove' || c.does === 'truncate')]) {
        if (!f.path) continue
        if (f.path.startsWith(`${UNPLACED}/`)) {
          const rel = f.path.slice(UNPLACED.length + 1)
          if (shapeKind(rel) !== null || isModHookTs(rel)) targets.push({ word: rel, unread: scriptUnplaced(s.word, rel), inScript: s.word })
          continue
        }
        targets.push({ path: f.path, word: f.word, inScript: s.word, ...('does' in f && f.does === 'remove' ? { removes: true as const } : {}) })
      }
    // #3416: a program the write reader does not know, handed a file in the script's own text
    // (rules.ts handedToUnknown, the reader's #3323 rule for a command typed whole): `bash fmt.sh`,
    // fmt.sh holding `prettier --write app/page.tsx`, ran unasked, where that line typed whole was
    // held. Each such file is judged as a write of it, naming the script and the program, and one
    // placed only under a folder that cannot be followed is held as could not check, as a file the
    // script's commands write there is. How deep this goes is the script reading's own depth
    // (SHELL_DEPTH): `runs` holds the script the command runs and each script that one runs.
    // A call of a function the script's own text defines is first read as that function's own
    // commands with the call's words in place (rules.ts withoutOwnCalls; Dan, 2026-11-22), so a
    // helper that only compares and prints what it was handed is no program handed a file, and one
    // that hands it on, or that the text does not surely define, is judged here as it was.
    if (s.lang === 'shell') {
      const mine = readings.get(s)
      const cwd = s.folder ?? UNPLACED
      const left =
        mine?.commands && mine.text !== undefined
          ? await withoutOwnCalls(
              {
                pipeline: async (command, assignments) => (await kitPipeline($, at.asks, { command, cwd, home: at.home, ...(assignments ? { assignments: true } : {}) })) as readonly RunCommand[],
                writes: async command => (await kitWrites($, at.asks, { command, cwd, home: at.home })) as Awaited<ReturnType<Parameters<typeof withoutOwnCalls>[0]['writes']>>,
                // A file the script reads in, read from the disk now (rules.ts readInFile; Dan,
                // 2026-11-22: "Read the files a suite reads in (Recommended)"): one beside the script
                // or below its folder, by a path the guard can work out, that neither the command
                // nor any script it runs writes by a name the reader places. A link is not read.
                sourced: (c, beside) =>
                  readInFile(
                    {
                      stat: async path => (await $.fs.stat(path, { resolve: true })) as { kind: string; size?: number; isLink?: boolean },
                      read: async path => String(await $.fs.read(path)),
                    },
                    c,
                    beside,
                    s,
                    at.home,
                    path => {
                      const file = runs.find(r => !('unread' in r) && r.path === path && r.lang === 'shell')
                      const had = file && !('unread' in file) ? readings.get(file) : undefined
                      return had?.commands && had.text !== undefined ? { path, text: had.text, commands: had.commands } : undefined
                    },
                    [w, ...[...readings.values()].map(r => r.read)].flatMap(r => [...r.files, ...r.changes].map(f => f.path)),
                  ),
              },
              mine.text,
              mine.commands,
              read.runs,
              p => shapeKind(p) !== null || isModHook(p) || isModHookTs(p),
            )
          : read.runs
      for (const h of handedToUnknown(left)) {
        if (h.path.startsWith(`${UNPLACED}/`)) {
          const rel = h.path.slice(UNPLACED.length + 1)
          if (shapeKind(rel) !== null || isModHookTs(rel)) targets.push({ word: rel, unread: scriptUnplaced(s.word, rel), inScript: s.word })
          continue
        }
        // #3602: with the reader's mark on a word whose every $ the shell hands on as written.
        targets.push({ path: h.path, word: h.word, inScript: s.word, run: h.program, unknown: { why: h.why, remedy: h.remedy }, ...(h.unexpanded ? { unexpanded: true as const } : {}), ...(h.ownUnfollowed && isSuiteScript(s.word) && !s.written && !s.sentOn && !s.stale ? { ownUnfollowed: true as const, suite: s.path } : {}) })
      }
    }
    // #3036: a command in the script that mod-kit marks `unread` runs what its words do not say, so
    // the reading above gives no write for it: `bash fix.sh`, fix.sh holding the eval #3021 holds
    // typed whole, ran unasked. Judged as that one is, by the look and mod hook files its words
    // name, each placed in the folder its command runs in (a variable the script sets followed
    // through the script's own text), and held as could not check where that folder is not known.
    // Such a script's writes are not all named, so its text naming the plugin store counts too.
    if (s.lang === 'shell')
      for (const u of read.unread ?? []) {
        scriptStore ||= mentionsStore(s.text)
        const folder = u.folder === undefined || u.folder === UNPLACED || u.folder.startsWith(`${UNPLACED}/`) ? undefined : u.folder
        for (const t of await programGuesses($, u.words.join('\n'), folder, at, named, s.text))
          targets.push(t.path ? { ...t, inScript: s.word } : { word: t.word, unread: scriptUnplaced(s.word, t.word), inScript: s.word })
      }
    for (const u of read.unnamed) {
      if (u.targets) {
        for (const p of u.targets)
          targets.push(p.startsWith(`${UNPLACED}/`) ? { word: p, unread: scriptUnplaced(s.word, p.slice(UNPLACED.length + 1)), inScript: s.word } : { path: p, word: p, inScript: s.word })
        continue
      }
      scriptStore ||= mentionsStore(s.text)
      const text = u.code ?? u.program ?? ''
      const pace = pacer(Date.now, pauseTurn($))
      for (const m of await namesInPieces(text, mentionedModHookFiles, pauseTurn($))) {
        const t = await guessAt($, m, s.folder, at, named, text, '')
        if (t) targets.push(t.path ? { ...t, inScript: s.word } : { word: t.word, unread: scriptUnplaced(s.word, t.word), inScript: s.word })
        await pace()
      }
      // #2991: a name the program only adds onto a folder in its own variable (`ch +
      // "/app/index.html"`, read here as `/app/index.html`) passes only where that variable is shown to
      // hold a temporary folder the script made itself (rules.ts inScriptTemp: bound to sys.argv[N],
      // handed `$X` there, X assigned only from `mktemp -d` or a name inside such a folder, and since
      // #3022 the variable or its f-string starting the path, rules.ts startsPath), as
      // test-score-adapters.sh's pages are. Anywhere else (`ch = "."`, a `$(pwd)`, `root + ch + ...`,
      // a value the guard cannot read) it is judged where guessAt places it, as before.
      const look = await namesInPieces(text, mentionedLookFiles, pauseTurn($))
      for (const m of look.filter(x => /^(\/|~\/)/.test(x))) {
        const t = await guessAt($, m, s.folder, at, named, text, '')
        if (t?.path && !inScriptTemp(text, m, u.program ?? text, u.words, scriptsText)) targets.push({ ...t, inScript: s.word })
        await pace()
      }
      // #3279 (Dan, 2026-11-19, "Hold the narrow case"): a relative look changing name in a python
      // or node script kept in a temporary folder or the session's scratchpad (rules.ts keptInTemp)
      // is held as could not check. Such a script is one a session wrote to run once, and the name
      // may be joined onto any folder or opened after a change of folder: on 2026-11-19 one doing
      // either rewrote app/globals.css with nothing asked. Over 32 days of this Mac's commands 3
      // ran such a script; a script kept anywhere else (854 commands) is read as before, above.
      // A name that is a test by its own file name (`page.test.tsx`) is one wherever it is joined,
      // and a test is never held; one under a folder named tests may be joined above a checkout.
      if ((s.lang === 'python' || s.lang === 'node') && keptInTemp(s.path, at.temps))
        for (const m of look.filter(x => !/^(\/|~\/)/.test(x) && !isTestPath(x.split('/').pop() ?? ''))) targets.push({ word: m, unread: scriptHidesWrites(s.word, m), inScript: s.word })
    }
  }
  // A quoted pattern read as its one name (#1951) is still one the script may match itself.
  // A script file's own targets (`inScript`) are left out: their store is asked of the script's text above.
  // A command whose effect cannot be read (#3021) is one whose writes the words do not name.
  const unfollowed = w.unnamed.length > 0 || (w.unread?.length ?? 0) > 0 || targets.some(t => (!t.path && t.inScript === undefined) || t.quoted)
  return { targets, storeMentioned: (unfollowed && mentionsStore(command)) || scriptStore }
}

// The files a patch command changes (#3022), read through mod-kit's patch reader and placed as the
// command places them: git apply, and a git am naming neither its repository nor its working folder
// apart, from the top of the checkout they run in (its -C folder, else the folder the command runs
// in), a git am naming either from the folder git says its files land in (#3337, below), patch in
// the folder it runs in, each below the command's own folder argument. Undefined, so every name the patch's text mentions is judged as before, wherever
// that cannot be told whole: a patch on standard input (the heredoc, read in the command), a patch
// file that is missing or no ordinary file, one the reader cannot read whole (a hunk that does not
// add up, no file named), or a command whose folder cannot be followed.
// #3337: git am lands its patch in the working folder the command names (--work-tree,
// GIT_WORK_TREE; measured with git 2.51.1), so its files are placed where git itself says they land
// (namedApart), and where the guard cannot tell that folder each file the patch changes that may
// change the look is held, saying why: a value it cannot follow, a repository git cannot answer for,
// and GIT_DIR or GIT_WORK_TREE written anywhere in the command but as a setting on a git command
// itself, which an export may hand to it and this reading does not follow. git apply is placed as before: measured, it
// changes the folder it runs in whatever working folder is named. The words of a patch command can
// stand twice in one call with different settings or folders, so every such run is placed and the
// patch is judged in each place, never all by the first one's.
const patchTargets = async ($: EngineInterface, u: { words: readonly string[]; inputs: readonly string[] }, command: string, at: Where): Promise<Target[] | undefined> => {
  if (!u.inputs.length) return undefined
  const texts = await inputTexts({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) }, u.inputs)
  if (texts.length !== u.inputs.length) return undefined
  let git = false
  let args: readonly string[] = u.words.slice(1)
  // Where each run of these words lands its files, or why the guard cannot tell.
  const lands = new Map<string, { base: string } | { why: string }>()
  // A folder or checkout mod-kit or the disk cannot answer for is judged as before (lessons review).
  try {
    const commands = (await kitPipeline($, at.asks, { command, cwd: at.cwd, home: at.home })) as readonly RunCommand[]
    const runs = commands.filter(c => JSON.stringify(c.words) === JSON.stringify(u.words))
    if (!runs.length || runs.some(run => run.folder === null)) return undefined
    const elsewhere = namedElsewhere(command, commands)
    for (const run of runs) {
      const key = JSON.stringify([run.folder ?? at.cwd, run.env ?? []])
      if (lands.has(key)) continue
      const folder = run.folder ?? at.cwd
      const g = await kitGit($, at.asks, { words: [...u.words], ...(run.env ? { env: [...run.env] } : {}) })
      if (g?.sub !== 'apply' && g?.sub !== 'am') {
        lands.set(key, { base: folder })
        continue
      }
      git = true
      args = g.args
      const dir = g.dir === undefined ? folder : resolvePath(g.dir, folder, at.home)
      if (g.sub === 'am') {
        const told = toldElsewhere(g, elsewhere)
        if (told !== undefined) {
          lands.set(key, { why: told })
          continue
        }
        const apart = await namedApart($, g, dir, at.home)
        if (apart !== undefined) {
          lands.set(key, 'why' in apart ? { why: apart.why } : { base: apart.tree })
          continue
        }
      }
      lands.set(key, { base: (await kitTree($, at.asks, { path: dir })) ?? dir })
    }
  } catch {
    return undefined
  }
  const look = (p: string) => shapeKind(p) !== null || isModHookTs(p)
  const out: Target[] = []
  for (const text of texts) {
    const read = readPatch(text)
    if (read.unreadable || !read.files.length) return undefined
    for (const p of patchedPaths(args, git, text))
      for (const land of lands.values()) {
        if ('base' in land) out.push({ path: resolvePath(p, land.base, at.home), word: p })
        else if (look(p) && !out.some(t => t.word === p && t.unread?.endsWith(land.why))) out.push({ word: p, unread: `where the command writes ${p} could not be followed: ${land.why}` })
      }
  }
  return out
}

// #3057: a script's text as its commands run where it names them through an array of plain words
// (`G=(git -c user.name=t)`, `"${G[@]}" -C "$W" add src/feat.tsx`), which mod-kit marks unread as a
// command a value names, so its words were judged as look changing names in the folder it runs in:
// test-check-duplication.sh was held as writing src/feat.tsx into the checkout. Each such array
// (rules.ts literalArrays, held against `all`) is written out where it starts a command
// (spellArrays), and the spelt text is used only where mod-kit's pipeline reads it as the same
// commands with the array's words in place (spelledOnly); otherwise the text as written, and its
// commands as `plain` gives them.
const spelt = async ($: EngineInterface, asks: SecondAsk, text: string, plain: readonly RunCommand[], cwd: string, all: string, home: string): Promise<{ text: string; commands: readonly RunCommand[] }> => {
  const arrays = text.includes('[@]}') ? literalArrays(text, all) : new Map<string, string>()
  const out = arrays.size ? spellArrays(text, arrays) : text
  if (out === text) return { text, commands: plain }
  const after = (await kitPipeline($, asks, { command: out, cwd, home })) as readonly RunCommand[]
  return spelledOnly(plain, after, arrays) ? { text: out, commands: after } : { text, commands: plain }
}

// The look changing and mod hook files a program's text names (#1151, #2847), each as guessAt places
// it in the folder the program runs in, as a guess at a file it writes.
const programGuesses = async ($: EngineInterface, read: string, folder: string | undefined, at: Where, scratch: boolean, command: string): Promise<Target[]> => {
  const out: Target[] = []
  const pace = pacer(Date.now, pauseTurn($))
  for (const m of [...(await namesInPieces(read, mentionedLookFiles, pauseTurn($))), ...(await namesInPieces(read, mentionedModHookFiles, pauseTurn($)))]) {
    const t = await guessAt($, m, folder, at, scratch, read, command)
    if (t) out.push(t)
    await pace()
  }
  return out
}

// #2847, #2855: each script file a command runs whose own text is read for what it writes (rules.ts
// scriptsRunIn, the one reading, which the #2855 sweep ran over this Mac's commands): python and node
// scripts and the local modules they import, shell scripts and the scripts they run, a script named
// through a variable the command sets, and one the command writes first from a heredoc. Here only how
// it reaches mod-kit's pipeline and the disk: a stat that fails is nothing there to read, and a read
// that fails says why, for a refusal that could not check it.
const scriptsRun = ($: EngineInterface, command: string, at: Where): Promise<ScriptRun[]> =>
  scriptsRunIn(
    {
      pipeline: (line, cwd, assignments) => kitPipeline($, at.asks, { command: line, cwd, home: at.home, ...(assignments ? { assignments: true } : {}) }),
      writes: (line, cwd) => kitWrites($, at.asks, { command: line, cwd, home: at.home }),
      stat: async path => (await $.fs.stat(path, { resolve: true })) as { kind: string; size?: number },
      read: async path => {
        try {
          return String(await $.fs.read(path))
        } catch (err) {
          throw new Error(message(err))
        }
      },
    },
    command,
    at.cwd,
    at.home,
  )

// Whether a Swift file is a SwiftUI view: the text the call carries, beside the file as it is now.
// Text that cannot be had (a file the shell writes, a file that cannot be read) counts as one. A file
// that is no ordinary file (a fifo, a link to a device) is never opened (#1814), counts as one, and
// says why, for the refusal to carry.
const swiftView = async ($: EngineInterface, t: Target, tool: string, input: Record<string, unknown>): Promise<boolean | { unreadable: string }> => {
  const texts: string[] = []
  if (t.text !== undefined) texts.push(t.text)
  // The text an edit carries (Edit's, each of MultiEdit's), judged beside the file as it is now.
  const carried = tool === 'Bash' || t.text !== undefined ? [] : textsOf(input)
  texts.push(...carried)
  if (t.path && t.text === undefined) {
    if (!(await $.fs.exists(t.path).catch(() => false))) return !carried.length || isSwiftUI(texts.join('\n'))
    let now: Current
    try {
      now = await targetNow($, t.path)
    } catch {
      return true
    }
    if ('unreadable' in now) return { unreadable: now.unreadable }
    if ('text' in now) texts.push(now.text)
  }
  return isSwiftUI(texts.join('\n'))
}

type Place = { main: string; repo: string; branch: string; isDefault: boolean; issues: readonly number[]; root: string }
// Where a checkout stands, by mod-kit's one reading of it (#978), and the project's name by its one
// reading of a repository (#951); why not, with the project where git named it.
const placeOf = async ($: EngineInterface, asks: SecondAsk, tree: string): Promise<Place | { why: string; main?: string; repo?: string }> => {
  const b = await kitBranch($, asks, { path: tree })
  if (b === null) return { why: `${tree} is in no git checkout` }
  const main = b.main ?? tree
  const repo = (await kitRepo($, asks, { root: main, remote: null })).name ?? main
  if ('unreadable' in b) return { why: b.unreadable, ...(b.main ? { main, repo } : {}) }
  return { main, repo, branch: b.branch, isDefault: b.isDefault, issues: b.issues, root: b.root }
}


// What Dan's answers about a checkout are kept under: the one reading the judge and his Settled for a
// named project share, so a project is never read one way to hold an edit and another to settle it
// (#1010). With `issue`, that issue in the project, which git names even on a detached head.
const subjectsIn = async ($: EngineInterface, asks: SecondAsk, tree: string, issue?: number): Promise<{ subjects: DesignRoundSubject[] } | { why: string }> => {
  const place = await placeOf($, asks, tree)
  if (issue !== undefined) {
    if (place.main === undefined || place.repo === undefined) return { why: 'why' in place ? place.why : 'no project named' }
    return { subjects: subjectsOf({ main: place.main, repo: place.repo, session: '', issue }) }
  }
  if ('why' in place) return { why: place.why }
  return { subjects: subjectsOf({ ...place, session: await $.session.id() }) }
}

// Dan's answer kept under `key`, when it is one and still counts: one kept under an issue counts only
// from the fixed branch reading on (rules.ts answerCounts, #1322), so an answer an agent branch's
// digits misfiled before #1306 is read as none, and nothing is deleted to get there.
const recordOf = (v: unknown, key: string): DesignRoundRecord | undefined => {
  const r = v as Partial<DesignRoundRecord> | undefined
  return r && (r.kind === 'settled' || r.kind === 'skipped') && typeof r.label === 'string' && answerCounts(key, r.reading) ? (r as DesignRoundRecord) : undefined
}

// Dan's answer for a subject: its own, or, for an issue a linked worktree's later branch names, his
// skip on that worktree's starting worktree-agent branch (#1740, rules.ts worktreeKey). Every reader
// of whether a subject is answered asks here, so a carried skip never lets an edit through that the
// pending list or the skip question would still call open. A store that cannot be read throws, as
// each reader already handles.
const answerOf = async ($: EngineInterface, s: DesignRoundSubject): Promise<DesignRoundRecord | undefined> => {
  const own = recordOf(await $.store.get(s.key), s.key)
  if (own || s.carriedFrom === undefined) return own
  const carried = recordOf(await $.store.get(s.carriedFrom), s.carriedFrom)
  return carried?.kind === 'skipped' ? carried : undefined
}

// Dan's Not a look change for this very call (#1010). A store that cannot be read here is read again
// by the judgement that follows, which refuses saying so.
const passKey = (key: string) => `pass:${key}`
// A call as it is known: its key and its whole text, from its tool and input, in the folder it runs
// in, in this session.
type Called = { key: string; call: string }
const keyOf = async ($: EngineInterface, tool: string, input: Record<string, unknown>): Promise<Called> => {
  const at = { cwd: await $.session.cwd(), session: await $.session.id() }
  return { key: callKey(tool, input, at), call: callText(tool, input, at) }
}
// His word authorises a call, so it is judged on its age when used (L567): the call is resent within
// moments of his answer, and an hour on, the same call is asked about again.
const PASS_LASTS_MS = 60 * 60 * 1000
const passed = async ($: EngineInterface, c: Called): Promise<boolean> => {
  try {
    const p = (await $.store.get(passKey(c.key))) as Partial<DesignRoundPass> | undefined
    // The key is a hash, so the record holds the call itself, which must be this one exactly.
    if (p?.kind !== 'not-look' || p.call !== c.call || typeof p.at !== 'number') return false
    return (await $.clock.now()) - p.at < PASS_LASTS_MS
  } catch {
    return false
  }
}

// What git puts back in a file a checkout or restore names (#1158): the text at `from` (mod-kit's
// spelling: a ref, '' for the index, ':2' or ':3' for a side of a conflict), read in the checkout the
// file is in. Why not, in words, where git cannot say: the ref is missing, git fails or cannot run, or
// its answer is too long to read whole. Never read as no change, nor as the file as it is.
const putBack = async ($: EngineInterface, path: string, tree: string, from: string): Promise<{ text: string } | { why: string }> => {
  const spec = `${from}:${relTo(path, tree)}`
  const said = `git cat-file blob ${spec}`
  // git would read a source spelled like an option as one (lessons review).
  if (from.startsWith('-')) return { why: `the command names its source as an option (${from}), which is never handed to git` }
  try {
    const r = await $.process.run(['git', '-C', tree, 'cat-file', 'blob', spec], { timeoutMs: 5000 })
    if (r.exitCode !== 0) return { why: `${said} exited ${r.exitCode}: ${r.stderr.trim().split('\n')[0] || 'with no message'}` }
    if (r.isStdoutTruncated) return { why: `${said} gave more than could be read whole` }
    return { text: r.stdout }
  } catch (err) {
    return { why: `${said} could not be run: ${message(err)}` }
  }
}

// #2704: what git puts back, and what it is judged against, read for a file a merge may have left
// unmerged. Such a file has no copy in the index to put back (`:<path>`, stage 0, which git refuses
// with exit 128), only the sides of the conflict: ':2', this branch's own, which is what the file was
// before the merge, and ':3', what is merged in. The file on disk is then the conflict as git wrote
// it, no screen at all, so the change is judged against this branch's side (`ours`), never the disk.
// With no side named ('') git refuses the path, or with -m or --conflict writes the conflict again,
// settling nothing either way, so the text it is judged as leaving is this branch's side too;
// --ours leaves that side; --theirs leaves the other, judged against this branch's side where that
// can be read and against the disk, as before, where it cannot. Stage 2 being there is itself what
// says the file is unmerged, so git's words are never parsed. With neither the index's copy nor
// this branch's side to read, the reason names both reads and what git said of each, and the whole
// file is judged as before. A ref (HEAD, main) is read as putBack reads it.
const putBackOrOurs = async ($: EngineInterface, path: string, tree: string, from: string): Promise<{ text: string; ours?: string } | { why: string }> => {
  const back = await putBack($, path, tree, from)
  if (from === '') {
    if ('text' in back) return back
    const ours = await putBack($, path, tree, ':2')
    return 'text' in ours ? { text: ours.text, ours: ours.text } : { why: `${back.why}; nor this branch's side of a merge: ${ours.why}` }
  }
  if ('why' in back || (from !== ':2' && from !== ':3')) return back
  if (from === ':2') return { text: back.text, ours: back.text }
  const ours = await putBack($, path, tree, ':2')
  return 'text' in ours ? { text: back.text, ours: ours.text } : back
}

// The line git opens a conflict with in a file a merge could not settle. A file whose text holds
// none is never asked about below, so an edit beside no conflict costs no git call, and a file
// already resolved on disk but not yet staged is read as it stands, never as the side it replaced.
const CONFLICT_OPENS = /^<{7} /m

// #3920: this branch's side of the files a merge left in conflict in the checkout `tree`, for an
// Edit, MultiEdit or Write that resolves one, as #2704 reads it for a checkout (putBack ':2', whose
// being there is what says the file is unmerged). Such a file on disk is the conflict as git wrote
// it, which no reader follows, so a mod holding one cannot be read whole and every edit in it would
// be held, a resolution that draws nothing new among them. `of` gives the side of the file at a
// path, each asked of git once; `beside` gives a mod's hook files (in `dir`) with each one holding
// a conflict read from that side, and as it stands where the side cannot be read. Nothing is read
// during a rebase, where git's stage 2 holds the branch rebased onto and this branch's work is the
// other side, nor where git cannot say whether one is under way. `whys` names every read that
// failed, for the refusal to say (conflictUnread).
type OursSide = { of: (path: string) => Promise<string | undefined>; beside: (dir: string, files: readonly ModFile[]) => Promise<ModFile[]>; whys: string[] }
const oursSide = ($: EngineInterface, tree: string): OursSide => {
  const whys: string[] = []
  const read = new Map<string, Promise<string | undefined>>()
  let rebasing: Promise<string | undefined> | undefined
  const rebase = async (): Promise<string | undefined> => {
    const r = await askGit($, tree, ['rev-parse', '--verify', '--quiet', 'REBASE_HEAD^{commit}'])
    if ('out' in r) return "a rebase is under way, and in a rebase the side git keeps as this branch's is the branch being rebased onto"
    // rev-parse --verify --quiet says nothing and exits 1 where no rebase has stopped here.
    return r.code === 1 ? undefined : `whether a rebase is under way could not be read: ${r.why}`
  }
  const ask = async (path: string): Promise<string | undefined> => {
    const stopped = await (rebasing ??= rebase())
    const side = stopped === undefined ? await putBack($, path, tree, ':2') : { why: stopped }
    if ('text' in side) return side.text
    if (!whys.includes(side.why)) whys.push(side.why)
    return undefined
  }
  const of = (path: string): Promise<string | undefined> => {
    const known = read.get(path) ?? ask(path)
    read.set(path, known)
    return known
  }
  const beside = async (dir: string, files: readonly ModFile[]): Promise<ModFile[]> => {
    const out: ModFile[] = []
    for (const f of files) out.push(CONFLICT_OPENS.test(f.text) ? { name: f.name, text: (await of(`${dir}/${f.name}`)) ?? f.text } : f)
    return out
  }
  return { of, beside, whys }
}

// What a refusal says of an Edit, MultiEdit or Write of `file` judged with a conflict standing in
// it or in a hook file beside it, because this branch's side could not be read, and why.
const conflictUnread = (file: string, whys: readonly string[]): string =>
  `A merge left conflict markers in or beside ${file}, and the design round guard could not read this branch's side of every such file (${whys.join('; ')}), so it judged the edit against the text as it stands, conflict markers included, rather than against this branch's side.`

// #1933: which of the files at `paths` in the checkout `tree` git has never tracked, by its own index
// (`git ls-files`, which names a tracked file, a staged one included, and prints nothing for any
// other). Matched literally, so a name holding a pattern's characters is no pattern, and in any case,
// as this Mac's disk finds a file. Anything git cannot answer counts as tracked, so the removal is
// judged as before rather than passed.
// Since #3022 git is asked once for every file in one checkout (a pathspec each, as many as fit one
// run's words, ARGS_CHARS), never once per file: rm -rf of a large screen folder spawned hundreds of
// git calls. A file is tracked when git names it or a file inside it (a pathspec matches a folder's
// files too). Each path's answer is the same as asking for it alone.
const ARGS_CHARS = 128 * 1024
const neverTracked = async ($: EngineInterface, paths: readonly string[], tree: string): Promise<Set<string>> => {
  const out = new Set<string>()
  const rels = paths.map(p => relTo(p, tree))
  for (let i = 0; i < rels.length; ) {
    const batch: number[] = []
    for (let size = 0; i < rels.length && (batch.length === 0 || size + (rels[i] as string).length < ARGS_CHARS); i++) {
      batch.push(i)
      size += (rels[i] as string).length + 20
    }
    let tracked: Set<string>
    try {
      const r = await $.process.run(['git', '-C', tree, 'ls-files', '-z', '--', ...batch.map(k => `:(literal,icase)${rels[k]}`)], { timeoutMs: 5000 })
      if (r.exitCode !== 0 || r.isStdoutTruncated) continue
      tracked = new Set<string>()
      for (const name of r.stdout.split('\0')) {
        if (!name) continue
        const parts = name.toLowerCase().split('/')
        for (let k = 1; k <= parts.length; k++) tracked.add(parts.slice(0, k).join('/'))
      }
    } catch {
      continue
    }
    for (const k of batch) if (!tracked.has((rels[k] as string).toLowerCase())) out.add(paths[k] as string)
  }
  return out
}

const trackedAmong = async ($: EngineInterface, paths: readonly string[], tree: string): Promise<Set<string>> => {
  const out = new Set<string>()
  const inside = paths.filter(p => p.startsWith(`${tree}/`))
  if (!inside.length) return out
  try {
    const r = await $.process.run(['git', '-C', tree, 'ls-files', '-z', '--cached', '--', ...inside.map(p => `:(top,literal)${relTo(p, tree)}`)], { timeoutMs: 5000 })
    if (r.exitCode !== 0 || r.isStdoutTruncated) return out
    const named = new Set(r.stdout.split('\0'))
    for (const p of inside) if (named.has(relTo(p, tree))) out.add(p)
  } catch {
    return out
  }
  return out
}

const endingOf = (name: string): string | undefined => {
  const parts = name.split('/').filter(p => p !== '' && p !== '.')
  return !name.startsWith('/') && parts.length > 0 && parts.every(p => p !== '..' && /^[A-Za-z0-9_@%+=,.-]+$/.test(p)) ? parts.join('/').toLowerCase() : undefined
}

const endsNoFile = async ($: EngineInterface, names: readonly string[], tree: string): Promise<Set<string>> => {
  const out = new Set<string>()
  const asked = names.flatMap(name => {
    const ending = endingOf(name)
    return ending === undefined ? [] : [{ name, ending }]
  })
  for (let i = 0; i < asked.length; ) {
    const batch: typeof asked = []
    for (let size = 0; i < asked.length && size < ARGS_CHARS; i++) {
      const a = asked[i] as (typeof asked)[number]
      batch.push(a)
      size += a.ending.length + 24
    }
    try {
      const r = await $.process.run(['git', '-C', tree, 'ls-files', '-z', '--cached', '--others', '--', ...batch.map(a => `:(top,glob,icase)**/${a.ending}`)], { timeoutMs: 5000 })
      if (r.exitCode !== 0 || r.isStdoutTruncated) continue
      const found = r.stdout
        .split('\0')
        .filter(Boolean)
        .map(f => `/${f.toLowerCase()}/`)
      for (const a of batch) if (!found.some(f => f.includes(`/${a.ending}/`))) out.add(a.name)
    } catch {
      continue
    }
  }
  return out
}

// Why what git puts back cannot be read before a shell call runs, or undefined when it can (lessons
// review of #1158): putBack reads the source as it stands now, and any other command on the line may
// change what that source names first (`git switch x && git checkout HEAD -- f`, `git add f && git
// restore f`, a script that runs git). So a line that is one git checkout or restore alone, a cd
// before it aside, is measured, and with `named` one beside only commands that cannot change its
// source (#2777, #2830, below); anything else is judged whole, saying so. So is git told to read
// another index, repository or setting: a GIT_ variable set on the line (which the command reader
// drops from a command's words), or any of git's own options before the subcommand but -C, whose
// folder mod-kit already follows (lessons review).
// A `&` that runs what is before it in the background: not one of `&&`, nor a redirection's (`2>&1`,
// `&>`, `|&`). One inside quotes reads as one too, so such a line is judged whole, as before.
const BACKGROUND = /(^|[^&>|<])&(?![&>])/
// With `named` (#2777, #2830), a restore beside other commands on its line is measured too, wherever
// nothing that runs before it, or beside it in a pipe or the background, can change what it puts
// back: every such command only reads (rules.ts leavesGitAlone) or is another restore of named paths
// (rules.ts pathRestore), which moves no ref. Nothing run after it in sequence can change what it
// puts back. Two restores where one puts back from the index (`sources`, every source the line's
// restores name) stay whole, since one may change the index the other reads, and so does a line
// writing inside .git. Only a settled design record keeps the strict rule of one restore alone.
// Until #2830 the restore had to run first, be the line's only one and run in no pipe or background.
// With `sequenced` (#3280, asked only for a file put back exactly as the default branch holds it), a
// pipe between commands that run once the last restore has finished is no longer read as running
// beside it (rules.ts runsAfter): `restore && test | tail` is a builder's ordinary line, and nothing
// in it runs before the restore is done. Only on a plain line (rules.ts plainLine): a command piped
// from the restore or from anything the guard cannot place after it, and every command on a line
// that groups commands or puts one in the background, is still read as beside. The reading of a
// restore by its lines is unchanged. `found.before` says whether the command it names runs before the
// last restore, for the refusal's way out (#3280, exactRestoreWay); it changes no answer.
const restoreAlone = async ($: EngineInterface, asks: SecondAsk, command: string, named = false, sources: readonly string[] = [], sequenced = false, found: { before?: boolean } = {}): Promise<string | undefined> => {
  const notAlone = 'the command runs more than this one git checkout or restore, and what runs first may change what it puts back'
  try {
    const read = await kitPipeline($, asks, { command })
    const all = read.filter(c => c.words[0] !== 'cd')
    if (all.length !== 1 && !named) return notAlone
    const gits: (Awaited<ReturnType<typeof $.modkit.git>>)[] = []
    for (const c of all) gits.push(await kitGit($, asks, { words: c.words }))
    const restoring = all.map((_, i) => all.length === 1 ? ['checkout', 'restore'].includes(gits[i]?.sub ?? '') : pathRestore(gits[i]))
    if (!restoring.some(Boolean)) return notAlone
    for (const [i, c] of all.entries()) {
      const g = gits[i]
      if (!restoring[i] || !g?.sub) continue
      const before = c.words.slice(1, c.words.indexOf(g.sub, 1))
      if (/(^|[^\w$])GIT_\w*=/.test(command) || !before.every((w, k) => k % 2 === 1 || w === '-C') || before.length % 2)
        return `the command sets how git reads its repository (${before.length ? before.join(' ') : 'a GIT_ variable'}), so what it puts back may not be what this checkout holds`
    }
    if (all.length === 1) return undefined
    if (/(^|[\s/'"=])\.git(\/|\s|$)/.test(command)) return 'the command writes inside .git, which may change what the git checkout or restore puts back'
    const beside = all.some(c => c.pipedFrom !== undefined) || BACKGROUND.test(command)
    const last = restoring.lastIndexOf(true)
    // #3401: the reader's own account of the line (`read`, a cd included) is what shows a quoted
    // parenthesis or brace to be text; without it, any such character reads as grouping.
    const later = sequenced && plainLine(command, read) && !BACKGROUND.test(command) ? runsAfter(all, last) : undefined
    for (const [i, c] of all.entries()) {
      if (restoring[i] || (later ? later.has(i) : !beside && i > last) || leavesGitAlone(c.words, gits[i])) continue
      found.before = i < last
      return `\`${c.words.join(' ')}\` runs ${beside ? 'beside' : 'before'} the git checkout or restore and may change what it puts back`
    }
    if (restoring.filter(Boolean).length > 1 && sources.some(indexSource))
      return 'the command runs more than one git checkout or restore, and one puts back from the index, which another may change first'
    return undefined
  } catch (err) {
    return `mod-kit could not read the command: ${message(err)}`
  }
}

// #3280 (Dan, 2026-11-21, "Allow exact restore (Recommended)"): the sources of a call's restores of
// named paths, where every one of them is written as its source and its paths alone (rules.ts
// wholeRestoreSource). Null where one is not, or the command cannot be read: no file such a call
// puts back is read as put back whole.
const wholeSources = async ($: EngineInterface, asks: SecondAsk, command: string): Promise<Set<string> | null> => {
  const sources = new Set<string>()
  try {
    for (const c of await kitPipeline($, asks, { command })) {
      const g = await kitGit($, asks, { words: c.words })
      if (!pathRestore(g)) continue
      const source = wholeRestoreSource(g)
      if (source === undefined) return null
      sources.add(source)
    }
  } catch {
    return null
  }
  return sources
}

// #3280: whether the file a git checkout or restore names ends up byte for byte as the default
// branch holds it, so it changes no look that has not shipped: the default branch's ref and the
// commit it stands at, for the log, or undefined, when the restore is judged as before. Decided here
// from git, never from the command's words. The default branch is the one mod-kit reads from the
// checkout's own record of its remote, at the commit last fetched (rules.ts defaultBranchRef),
// as #3279 reads it; nothing here reaches the network. Three questions that change nothing:
// the commit that ref stands at and the commit the command's source names (rev-parse, which must
// agree, so a tag, another branch, a stash, a local main that is ahead and a local branch somebody
// named origin/main are all told apart by the commit they are), and what that commit holds at the
// path (ls-tree, rules.ts holdsAsFile). Undefined, so judged as before, for a restore written with
// anything but its source and paths, one from the index among them, which names no source
// (`sources`, wholeSources), one beside a command
// that may change what its source names or what git writes (`beside`, restoreAlone's answer), a
// checkout with no record of a default branch or one never fetched, and wherever the branch
// reader or git fails, cannot run, runs past its time or prints more than can be read.
const exactRestore = async ($: EngineInterface, asks: SecondAsk, t: { path: string; from: string }, tree: string, sources: ReadonlySet<string> | null, beside: string | undefined): Promise<{ ref: string; sha: string } | undefined> => {
  if (beside !== undefined || !sources?.has(t.from)) return undefined
  let ref: string | undefined
  try {
    const b = await kitBranch($, asks, { path: tree })
    ref = b === null || 'unreadable' in b ? undefined : defaultBranchRef(b.defaultBranch)
  } catch {
    return undefined
  }
  if (ref === undefined) return undefined
  const tip = await commitOf($, tree, ref)
  if ('why' in tip) return undefined
  const named = await commitOf($, tree, t.from)
  if ('why' in named || named.sha !== tip.sha) return undefined
  const rel = relTo(t.path, tree)
  const held = await askGit($, tree, ['ls-tree', '-z', tip.sha, '--', rel])
  return 'out' in held && holdsAsFile(held.out, rel) ? { ref, sha: tip.sha } : undefined
}

// What a call changes in a React screen file (rules.ts judgedByText), as the text before and after it:
// an Edit, MultiEdit or Write naming one existing file, from the text the call leaves; a git checkout
// or restore, from what git puts back (#1158), or why that could not be read (`notAlone`, restoreAlone's
// answer for the call). Undefined for anything else (a shell write, a new file, a file that cannot be
// read, a call naming more than one file), which is never judged by its lines and is asked about. A
// file that is no ordinary file (/dev/stdin, a fifo, a link to a device) is never opened (#1814) and
// is `unreadable`, with why, for the refusal to say. An Edit, MultiEdit or Write of a file a merge
// left in conflict is judged from this branch's side of it to the text the call leaves (#3920),
// so a resolution showing what this branch has not is still asked about: `side` is the reader of
// that side, and `ours` says the file's own was read, without which it is judged against the
// conflict as it stands.
type Change = { before: string; after: string; side?: OursSide; ours?: boolean } | { unread: string } | { unreadable: string } | undefined
const changeOf = async ($: EngineInterface, t: Target & { path: string }, tree: string, tool: string, input: Record<string, unknown>, notAlone: string | undefined): Promise<Change> => {
  if (!judgedByText(t.path) || (tool === 'Bash' ? t.from === undefined : pathsOf(input).length !== 1)) return undefined
  let before: string
  try {
    const now = await targetNow($, t.path)
    if ('unreadable' in now) return { unreadable: now.unreadable }
    if ('absent' in now) return undefined
    before = now.text
  } catch {
    return undefined
  }
  if (t.from === undefined) {
    const after = editedText(before, tool, input)
    if (after === undefined) return undefined
    if (!CONFLICT_OPENS.test(before)) return { before, after }
    const side = oursSide($, tree)
    const ours = await side.of(t.path)
    return { before: ours ?? before, after, side, ours: ours !== undefined }
  }
  if (notAlone !== undefined) return { unread: notAlone }
  // A file a merge left unmerged is judged against this branch's side of it (#2704), never the disk.
  const back = await putBackOrOurs($, t.path, tree, t.from)
  return 'why' in back ? { unread: back.why } : { before: back.ours ?? before, after: back.text }
}

// Whether changing a React screen file from `before` to `after` changes nothing on screen, the one
// rule an edit and a git checkout or restore are judged by (#1158): a component's data prop (rules.ts
// dataOnlyChange), or, in a mod's own hook file, logic outside what it draws (rules.ts
// modHookLogicOnly, #1138); judged whole, else one run of changed lines at a time (rules.ts
// changedRuns), as the separate edits a restore puts back were each judged. Since #1823 a change to a
// mod's hook file held only for a drawing word is read beside the mod's other hook files, as a .ts
// one is, and passes where it touches nothing the mod draws (rules.ts modHookDrawingUntouched); hook
// files that cannot be listed or read leave it held. A message's words are never looked at here
// (#2845): the caller names them for the record (modWords).
// Since #2294 a caller handing `read` also has an app's React screen file (no mod's hook file) pass
// where the guard's own reading finds the change touches only logic (rules.ts logicOnlyChange), and
// `read.logic` set says that reading is what let it pass, so the caller records the pass and Dan is
// never asked. A caller handing none (afterShell) is unchanged.
// A caller handing `side` (an edit of a file a merge left in conflict, judged from this branch's
// side) has the mod's other hook files in conflict read from that side too.
const nothingShown = async ($: EngineInterface, path: string, tree: string, before: string, after: string, read?: { logic?: boolean }, side?: OursSide): Promise<boolean> => {
  // Only a real Claude Code mod's folder, whose plugin.json says so; one that cannot be read is asked.
  const modHook = isModHook(relTo(path, tree)) && (await $.fs.exists(modManifestOf(path)).catch(() => false))
  const name = path.slice(path.lastIndexOf('/') + 1)
  let files: ModFile[] | null | undefined
  const modFiles = async (): Promise<ModFile[] | null> => {
    if (files === undefined) files = await hookFilesBeside($, path, side)
    return files
  }
  // The logic reading (#2294) judges only the whole change, never a run at a time: its whole file
  // rules (an import swapped for another) would let through two runs each holding half of one.
  const shows = async (b: string, a: string, whole = false) => {
    if (dataOnlyChange(b, a)) return false
    if (!modHook) {
      if (read && whole && logicOnlyChange(b, a)) {
        read.logic = true
        return false
      }
      return true
    }
    if (modHookLogicOnly(b, a) || commentOnlyChange(b, a, true)) return false
    const others = await modFiles()
    if (!others) return true
    await readAhead($, readWith(others, name, b, a))
    return !modHookDrawingUntouched(others, name, b, a)
  }
  if (before === after || !(await shows(before, after, true))) return true
  const runs = changedRuns(before, after)
  if (runs.length < 2) return false
  for (const [b, a] of runs) if (await shows(b, a)) return false
  return true
}

// The mod's other hook files beside the hook file `path`, each by name and text, or null where the
// folder cannot be listed or one of them read. With `side`, each one a merge left in conflict is
// read from this branch's side of it (oursSide).
const hookFilesBeside = async ($: EngineInterface, path: string, side?: OursSide): Promise<ModFile[] | null> => {
  const dir = path.slice(0, path.lastIndexOf('/'))
  const name = path.slice(dir.length + 1)
  try {
    const read: ModFile[] = []
    for (const e of await $.fs.list(dir))
      if (e.kind === 'file' && e.name !== name && /\.(ts|tsx|mts|cts|jsx)$/i.test(e.name) && !/\.d\.[mc]?ts$/i.test(e.name)) read.push({ name: e.name, text: String(await $.fs.read(`${dir}/${e.name}`)) })
    return side ? await side.beside(dir, read) : read
  } catch {
    return null
  }
}

// The words of a message a person reads that a change nothingShown passed makes to a mod's TSX or JSX
// hook file (#2845, rules.ts messageWords), which the automatic pass's record names; empty where the
// mod's hook files or its messages cannot be read; undefined where no message's words change, or the
// file is no real mod's hook file.
const modWords = async ($: EngineInterface, path: string, tree: string, before: string, after: string, side?: OursSide): Promise<string | undefined> => {
  if (!isModHook(relTo(path, tree)) || !(await $.fs.exists(modManifestOf(path)).catch(() => false))) return undefined
  const others = await hookFilesBeside($, path, side)
  if (!others) return ''
  const name = path.slice(path.lastIndexOf('/') + 1)
  await readAhead($, readWith(others, name, before, after))
  return messageWords(others, name, before, after)
}

// Whether a call's change to a mod's plain TypeScript hook file (rules.ts isModHookTs) changes what the
// mod draws (#1275, rules.ts modHookTsChange): 'held' when it does, or when the mod's hook files cannot
// be listed or read; `words`, the words rules.ts messageWords names, where only a message's words
// change, which passes and is recorded (#2845); the
// reason, for a git checkout or restore whose lines could not be read, judged whole; 'pass' otherwise,
// and for a folder no plugin.json makes a mod. What a call leaves: a Write's content, an Edit's or
// MultiEdit's text applied to the file, what git puts back (#1158). A shell write, which cannot be read
// before it runs, passes into `watch`, to be judged by the file it leaves once it ran (afterShell): one
// to a file that drew nothing since #1296, and since #1576 one to a file that draws too, so a shell
// write and an Edit making the same change are judged alike. Any other call that cannot be read before
// it runs (an edit that would not apply, a call naming several files) is held where the file draws
// now and passes where it does not; an Edit or MultiEdit so held that would not
// apply at all is then told so instead (judged, #1954). A change to its comments alone passes (rules.ts commentOnlyChange,
// #1341). An Edit, MultiEdit or Write of a file a merge left in conflict is judged from this branch's
// side of it to the text the call leaves, beside the mod's other hook files in conflict read from
// that side too (#3920, oursSide), so a resolution drawing what this branch does not is still held;
// with the file's own side not to be read it is judged as it stands, and `unmerged` is given every
// read that failed, for a hold to say.
const drawingChange = async (
  $: EngineInterface,
  t: Target & { path: string },
  tree: string,
  tool: string,
  input: Record<string, unknown>,
  notAlone: string | undefined,
  watch: Watched[],
  beyondOf: (dir: string) => Promise<ModFile[] | null>,
  unmerged: string[],
): Promise<'held' | 'pass' | { unread: string } | { words: string }> => {
  if (!(await $.fs.exists(modManifestOf(t.path)).catch(() => false))) return 'pass'
  const dir = t.path.slice(0, t.path.lastIndexOf('/'))
  const name = t.path.slice(dir.length + 1)
  let files: ModFile[] = []
  try {
    for (const e of await $.fs.list(dir))
      if (e.kind === 'file' && /\.(ts|tsx|mts|cts|jsx)$/i.test(e.name) && !/\.d\.[mc]?ts$/i.test(e.name)) files.push({ name: e.name, text: String(await $.fs.read(`${dir}/${e.name}`)) })
  } catch {
    return 'held'
  }
  // What modHookTsChange answers, the folders inside the hooks folder read only where it needs them (#3027).
  const changeOf = async (before: string | undefined, after: string | undefined): Promise<HookChange | undefined> => {
    await readAhead($, readWith(files, name, before, after))
    const first = modHookTsChangeUnread(files, name, before, after)
    return first === BEYOND_UNREAD ? modHookTsChange(files, name, before, after, await beyondOf(dir)) : first
  }
  let now = files.find(f => f.name === name)?.text
  let after: string | undefined
  if (t.from !== undefined) {
    if (notAlone !== undefined) return { unread: notAlone }
    const back = await putBackOrOurs($, t.path, tree, t.from)
    if ('why' in back) return { unread: back.why }
    after = back.text
    // A file a merge left unmerged is judged against this branch's side of it (#2704), never the
    // conflict on disk, which is no TypeScript and draws nothing.
    if (back.ours !== undefined) now = back.ours
  } else if (tool !== 'Bash' && pathsOf(input).length === 1) {
    // The call edits the file as it stands on disk, whatever it is then judged against.
    after = tool === 'Write' ? editedText('', tool, input) : now === undefined ? undefined : editedText(now, tool, input)
    if (now !== undefined && CONFLICT_OPENS.test(now)) {
      const side = oursSide($, tree)
      const ours = await side.of(t.path)
      if (ours !== undefined) {
        now = ours
        files = await side.beside(dir, files.map(f => (f.name === name ? { name, text: ours } : f)))
      }
      unmerged.push(...side.whys)
    }
  }
  if (after === undefined) {
    // Held where the file draws now. One that only sends a message passes (#2845), unrecorded: what
    // the call would change in it cannot be read, so no words can be named.
    if (tool !== 'Bash') {
      const change = await changeOf(undefined, now)
      return change && 'look' in change ? 'held' : 'pass'
    }
    // A shell write is judged once it ran, against the folders inside the hooks folder as they stood
    // before it, so they are read now, whatever the judgement after needs.
    const beyond = await beyondOf(dir)
    await readAhead($, [...files, { name, text: now ?? '' }])
    // A file whose drawing cannot be read now could not be judged after either: held, unless its
    // mod draws nothing (#3017), when what the command leaves is judged as an edit there would be.
    if (drawnParts(files, name) === null && !drawsNothing(files, name, now, now, beyond)) return 'held'
    // Once per file, however many of the command's words write it (lessons review).
    if (!watch.some(x => x.path === t.path)) watch.push({ path: t.path, tree, name, before: now, files, beyond })
    return 'pass'
  }
  if (now !== undefined && commentOnlyChange(now, after, /\.(tsx|jsx)$/i.test(name))) return 'pass'
  // #1756: a change made in more than one edit can leave a bracket open between them, as the #1747
  // builder's Edit giving a loop its opening brace did. That text is no TypeScript, so it draws
  // nothing: the edit leaving it passes, and the one closing it is judged against the file as it was
  // before the first, so a look change made across the edits is still held. Only by Edit, MultiEdit
  // or Write: a shell write to such a file is held whole, as before (git's put back never gets here).
  if (t.from === undefined && /\.(ts|mts|cts)$/i.test(name) && now !== undefined) {
    const was = midEdits.get(t.path)
    const nowOpen = bracketsOpen(now)
    if (!nowOpen) midEdits.delete(t.path)
    if (bracketsOpen(after)) {
      if (!nowOpen) await readAhead($, files)
      if (!nowOpen && drawnParts(files, name) !== null) {
        if (midEdits.size >= MID_EDITS_MAX) midEdits.delete(midEdits.keys().next().value as string)
        midEdits.set(t.path, now)
        return 'pass'
      }
      if (nowOpen && was !== undefined) return 'pass'
    } else if (nowOpen && was !== undefined) {
      const change = await changeOf(was, after)
      if (change && 'look' in change) return 'held'
      midEdits.delete(t.path)
      return change ?? 'pass'
    }
  }
  const change = await changeOf(now, after)
  return !change ? 'pass' : 'look' in change ? 'held' : change
}

// The code files in the folders inside a mod's hooks folder `dir` (a mod-kit copy, say), each named by
// its path below `dir`, as rules.ts drawsNothing reads them (#3017): a surface named only there makes
// the mod one that draws. Null where any folder or file cannot be listed or read, which proves nothing.
// Five folders deep at most, past which the mod is not shown to draw nothing either.
const hooksBeyond = async ($: EngineInterface, dir: string): Promise<ModFile[] | null> => {
  const out: ModFile[] = []
  const walk = async (sub: string, depth: number): Promise<boolean> => {
    for (const e of await $.fs.list(`${dir}/${sub}`)) {
      const rel = `${sub}/${e.name}`
      if (e.kind === 'dir') {
        if (depth >= 5 || !(await walk(rel, depth + 1))) return false
      } else if (e.kind === 'file' && /\.(ts|tsx|mts|cts|jsx|js|mjs|cjs)$/i.test(e.name) && !/\.d\.[mc]?ts$/i.test(e.name)) out.push({ name: rel, text: String(await $.fs.read(`${dir}/${rel}`)) })
    }
    return true
  }
  try {
    for (const e of await $.fs.list(dir)) {
      if (e.kind === 'dir' && !(await walk(e.name, 1))) return null
      // A plain JavaScript file beside the hook files, which drawingChange's own list leaves out (lessons review).
      if (e.kind === 'file' && /\.(js|mjs|cjs)$/i.test(e.name)) out.push({ name: e.name, text: String(await $.fs.read(`${dir}/${e.name}`)) })
    }
  } catch {
    return null
  }
  return out
}

// The file a command copies whole into `path`, when the command is one cp alone with no option, naming
// its source and destination in plain words (no variable, pattern or brace the shell would change), so
// the source as it is now is what lands (#1524); else why what it leaves cannot be read before it runs.
const copiedFrom = async ($: EngineInterface, command: string, path: string, at: Where): Promise<string | { why: string }> => {
  const shell = { why: 'a shell command, whose result cannot be read before it runs unless it is one plain cp alone' }
  let cmds: Awaited<ReturnType<EngineInterface['modkit']['pipeline']>>
  try {
    cmds = await kitPipeline($, at.asks, { command })
  } catch (err) {
    return { why: `mod-kit could not read the command: ${message(err)}` }
  }
  const only = cmds.length === 1 ? cmds[0] : undefined
  const [cp, src, dest, ...more] = only?.words ?? []
  if (!only || cp !== 'cp' || src === undefined || dest === undefined || more.length || only.pipedFrom || only.heredocs || only.xargs || only.substitution) return shell
  if ([src, dest].some(w => w.startsWith('-') || /[$`*?[\]{}]/.test(w))) return shell
  if (resolvePath(dest, at.cwd, at.home) !== path) return shell
  return resolvePath(src, at.cwd, at.home)
}

// What a call leaves in a settled design's place under docs/design (#1524), read before it runs: a
// Write's content; an Edit's or MultiEdit's change applied to the file as it is; what a git checkout or
// restore alone puts back (putBack, `notAlone` being restoreAlone's answer); what a cp alone copies in
// whole, read from its source. Anything else is why it cannot be read.
const recordText = async (
  $: EngineInterface,
  t: Target & { path: string },
  tree: string,
  tool: string,
  input: Record<string, unknown>,
  at: Where,
  notAlone: string | undefined,
): Promise<{ text: string } | { why: string }> => {
  if (tool !== 'Bash') {
    if (pathsOf(input).length !== 1) return { why: 'the call names more than one file' }
    let before = ''
    if (tool !== 'Write') {
      try {
        const now = await targetNow($, t.path)
        if ('absent' in now) return { why: 'the file is not there to change' }
        // Never opened (#1814): a read of /dev/stdin or a fifo waits for ever.
        if ('unreadable' in now) return { why: `the file could not be read: ${now.unreadable}` }
        before = String(now.text)
      } catch (err) {
        return { why: `the file could not be read: ${message(err)}` }
      }
    }
    const after = editedText(before, tool, input)
    return after === undefined ? { why: 'what the call writes could not be read from it' } : { text: after }
  }
  if (t.from !== undefined) {
    if (notAlone !== undefined) return { why: notAlone }
    const back = await putBack($, t.path, tree, t.from)
    return 'why' in back ? { why: back.why } : { text: back.text }
  }
  const src = await copiedFrom($, String(input.command ?? ''), t.path, at)
  if (typeof src !== 'string') return src
  // What it copies, never opened when it is /dev/stdin or a fifo (#1814): a read of one waits for ever.
  try {
    const from = await targetNow($, src)
    if ('unreadable' in from) return { why: `${src}, which it copies, could not be read: ${from.unreadable}` }
    if ('absent' in from) return { why: `${src}, which it copies, could not be read: it is not there` }
    return { text: String(from.text) }
  } catch (err) {
    return { why: `${src}, which it copies, could not be read: ${message(err)}` }
  }
}

// Whether a call writes a settled design under docs/design exactly as make-settled.py wrote and sealed
// it (#1524, Dan, 2026-10-23: "Let it through"): true, judged by the design rounds skill's own check
// of the text the call leaves (rules.ts sealCheck), never by the blocks being there, since a hand edited
// file still carries them. Otherwise what the refusal says of the file: the check's own reason, why the
// text could not be read first, or why the check could not be run, each held, never passed.
const settledRecord = async (
  $: EngineInterface,
  t: Target & { path: string },
  tree: string,
  tool: string,
  input: Record<string, unknown>,
  at: Where,
  notAlone: string | undefined,
): Promise<true | string> => {
  const file = relTo(t.path, tree)
  const r = await recordText($, t, tree, tool, input, at, notAlone)
  if ('why' in r) return settledUnread(file, r.why)
  return sealed($, file, r.text, at.home)
}

// Whether `text` is a settled design exactly as make-settled.py wrote and sealed it, by the design
// rounds skill's own check (rules.ts sealCheck): true, or what the refusal says of `file`, the check's
// own reason or why it could not be run, each held, never passed. The one reading a call's text before
// it runs (settledRecord) and a script run's after it ran (sealedAfter, #1593) share.
const sealed = async ($: EngineInterface, file: string, text: string, home: string): Promise<true | string> => {
  const argv = sealCheck(home)
  try {
    const run = await $.process.run(argv, { stdin: text, timeoutMs: 10_000 })
    if (run.exitCode === 0 && run.stdout.trim() === 'sealed') return true
    const said = run.stdout.trim().replace(/^not sealed: /, '')
    if (run.exitCode === 1 && said) return settledNotSealed(file, said)
    return settledUnchecked(file, `${argv.join(' ')} exited ${run.exitCode}: ${run.stderr.trim().split('\n')[0] || 'with no message'}`)
  } catch (err) {
    return settledUnchecked(file, message(err))
  }
}

// What a script run left in a settled design's place under docs/design (#1593), read once it ran:
// undefined while it is still a settled design exactly as make-settled.py sealed it, else what the
// refusal says of it. One the run took away is no settled design.
const sealedAfter = async ($: EngineInterface, w: Watched, after: string | undefined): Promise<string | undefined> => {
  const file = relTo(w.path, w.tree)
  if (after === undefined) return settledNotSealed(file, RECORD_REMOVED)
  const s = await sealed($, file, after, (await $.env.get('HOME')) ?? '')
  return s === true ? undefined : s
}

// `stale`, the file an Edit or MultiEdit that would not apply names (#1954), which is told so rather
// than held for Dan.
// `auto`, on a pass, what would have waited on Dan but for the guard's own reading that only logic
// changed (#2294), or, in `worded`, that only a mod message's words changed (#2845): judge records it
// before the call goes ahead.
type Auto = { files: string[]; subjects: DesignRoundSubject[]; trees: string[]; worded: Worded[] }
type Verdict =
  | { pass: true; watch?: Watched[]; auto?: Auto }
  | { forged: string }
  | { stale: string }
  // `unfollowed` (#2847): `why` is a write the guard could not follow, never an issue or branch it could not tell.
  // `merge` (#3932): a git merge brings one of the files in, which changes only what the refusal says.
  | { unsure: string[]; why: string; unfollowed?: true; merge?: true }
  // #3279: a git move the guard could not read; with `remedy`, there is a way to run it that it can.
  | { unreadMove: { said: string; why: string; remedy?: string } }
  | { unreadable: { files: string[]; subjects: DesignRoundSubject[]; why: string } }
  // `unrecorded`: why an automatic pass could not be recorded, for a change held only for that (#2845, L11).
  | { missing: { files: string[]; subjects: DesignRoundSubject[]; trees: string[]; unread: string[]; unrecorded?: string } }

// Keeps an automatic pass under `auto:<call key>` (#2294, #2845), saying why; throws where it cannot.
const keepAuto = async ($: EngineInterface, called: Called, tool: string, auto: Auto): Promise<void> => {
  await $.store.set(`auto:${called.key}`, {
    kind: 'no-screen-change',
    at: await $.clock.now(),
    tool,
    files: auto.files,
    subjects: auto.subjects.map(s => s.label),
    why: autoPassWhy(auto.files, auto.worded),
    call: called.call,
  } satisfies DesignRoundAutoPass)
}

// The judgement every call gets, the main session's and a subagent's alike. Dan's Not a look change
// for this very call (#1010) is looked up only for a call that would otherwise wait on him, so no
// other call pays a store read for it (lessons review of #1010).
// Since #2294 a pass the guard's own reading made (`auto`) is kept under `auto:<call key>` before the
// call goes ahead, when the call has an id: one with none is a preview, which runs nothing and is
// recorded nowhere. A pass that cannot be kept is not made: the call waits on Dan as before, unless
// he already let this very call through (#2348), which is looked up as for any other held call.
const judge = async ($: EngineInterface, asks: SecondAsk, tool: string, input: Record<string, unknown>, id = ''): Promise<Verdict> => {
  const v = await judged($, asks, tool, input)
  if ('pass' in v && v.auto) {
    const { auto, ...pass } = v
    if (!id) return pass
    let called: Called | undefined
    try {
      called = await keyOf($, tool, input)
      await keepAuto($, called, tool, auto)
      return pass
    } catch (err) {
      $.ui.log(`design-round-guard: an automatic pass could not be recorded, so the call waits on Dan's own answer: ${message(err)}`, { to: 'debug' })
      const missing: Verdict = { missing: { files: auto.files, subjects: auto.subjects, trees: auto.trees, unread: [], unrecorded: message(err) } }
      try {
        return (await passed($, called ?? (await keyOf($, tool, input)))) ? pass : missing
      } catch {
        return missing
      }
    }
  }
  if (!('unsure' in v || 'missing' in v)) return v
  return (await passed($, await keyOf($, tool, input))) ? { pass: true } : v
}

const judged = async ($: EngineInterface, asks: SecondAsk, tool: string, input: Record<string, unknown>): Promise<Verdict> => {
  // Only the shell, and a tool carrying a file path it may write, can change a file at all.
  if (passesByShape(tool, input)) return { pass: true }
  const at = await whereOf($, asks)
  const { targets, storeMentioned } = await targetsOf($, tool, input, at)
  // By its path, or by its name where the reader could not follow the folder (lessons review of #991).
  const own = targets.find(t => isOwnRecord(t.path ?? t.word))
  if (own) return { forged: own.path ?? own.word }
  if (storeMentioned) return { forged: 'the plugin store, which this command names' }

  // The look changing files, each with the checkout it is in; a file in none is in no project.
  const byTree = new Map<string, string[]>()
  // Per checkout, what a refusal says of a git checkout or restore whose lines could not be read (#1158),
  // or of a shell write to a mod hook file, which cannot be read before it runs (#1341).
  const unreadIn = new Map<string, string[]>()
  // restoreAlone's answer for this call once asked, strictly for a settled design record, whose
  // refusal says a restore alone goes through, and with a restore beside commands that cannot change
  // what it puts back for a file judged by its lines (#2777, #2830); null until then.
  let notAlone: string | undefined | null = null
  let notFirst: string | undefined | null = null
  // For a file put back exactly as the default branch holds it (#3280), once asked: wholeSources'
  // answer (undefined until then), and restoreAlone's with what runs after the restore left out
  // (null until then).
  let whole: Set<string> | null | undefined
  let notBeside: string | undefined | null = null
  // Whether the command notBeside names runs before the restore, and the look changing files such a
  // restore would have put back exactly but for it, whose refusal says how (exactRestoreWay).
  const besideFound: { before?: boolean } = {}
  const sayHow = new Map<string, string>()
  const unsureFiles: string[] = []
  // The mod .ts hook files a shell write passing now may change, read again once it ran (#1296).
  const watch: Watched[] = []
  // The files in the folders inside each mod's hooks folder (hooksBeyond), read the first time this
  // call's judging needs them and kept for the rest of the call (#3027).
  const beyondRead = new Map<string, Promise<ModFile[] | null>>()
  const beyondOf = (dir: string): Promise<ModFile[] | null> => {
    let got = beyondRead.get(dir)
    if (!got) {
      got = hooksBeyond($, dir)
      beyondRead.set(dir, got)
    }
    return got
  }
  // The mod hook files the call changes only in a message's words (#2845), by path, with their
  // checkout and the words: never held, and recorded where their issue has no answer from Dan.
  const wordedIn = new Map<string, { tree: string; words: string }>()
  // Each file an Edit, MultiEdit or Write names, with the checkout it is in, read for an edit that
  // would not apply (#1954).
  const editedIn = new Map<string, string>()
  const passing = (auto?: Auto): Verdict => ({ pass: true, ...(watch.length ? { watch } : {}), ...(auto ? { auto } : {}) })
  // #2845: an automatic pass for the files changed only in a message's words, added to `base` (the
  // #2294 one, where there is one): each whose checkout's issue has no answer from Dan, as the skip
  // question would name it, or one whose answers cannot be read. A checkout whose issue cannot be
  // told has nothing to record it under, and one Dan answered for would not have waited.
  const withWords = async (base?: Auto): Promise<Auto | undefined> => {
    const auto: Auto = base ?? { files: [], subjects: [], trees: [], worded: [] }
    for (const [path, { tree, words }] of wordedIn) {
      const at = await subjectsIn($, asks, tree)
      if ('why' in at) continue
      let open: DesignRoundSubject[]
      try {
        open = []
        for (const s of at.subjects) if (!(await answerOf($, s))) open.push(s)
      } catch {
        open = at.subjects
      }
      if (!open.length) continue
      const file = relTo(path, tree)
      auto.files.push(file)
      auto.worded.push({ file, words })
      if (!auto.trees.includes(tree)) auto.trees.push(tree)
      for (const s of open) if (!auto.subjects.some(x => x.key === s.key)) auto.subjects.push(s)
    }
    return auto.files.length ? auto : undefined
  }
  // The React screen files the guard's own reading found change only logic (#2294), and that
  // reading's answer for the file being judged.
  const logicOnly = new Set<string>()
  let read: { logic?: boolean } = {}
  let why = ''
  // Whether `why` is a write the guard could not follow (#2847), so the refusal says that rather than
  // an issue or branch it could not tell (L11); set with `why`, by the cause that first set it.
  let unfollowed = false
  // The first git move in the call that could not be read (#3279), which holds the whole call.
  let unreadMove: { said: string; why: string; remedy?: string } | undefined
  const notFollowed = (said: string) => {
    if (!why) unfollowed = true
    why ||= said
  }
  // Which files taken away git has never tracked (#1933, #2991), asked once per checkout for every
  // file the call takes away there (#3022), the first time a removal in it needs the answer.
  const removed = [...new Set(targets.flatMap(t => ((t.removes || t.ownUnfollowed) && t.path !== undefined ? [t.path] : [])))]
  const untrackedAsked = new Map<string, Promise<Set<string>>>()
  const untrackedIn = (tree: string): Promise<Set<string>> => {
    let got = untrackedAsked.get(tree)
    if (!got) {
      got = neverTracked($, removed.filter(p => p.startsWith(`${tree}/`)), tree)
      untrackedAsked.set(tree, got)
    }
    return got
  }
  const suites = [...new Set(targets.flatMap(t => (t.suite === undefined ? [] : [t.suite])))]
  const suitesAsked = new Map<string, Promise<Set<string>>>()
  const trackedSuitesIn = (tree: string): Promise<Set<string>> => {
    let got = suitesAsked.get(tree)
    if (!got) {
      got = trackedAmong($, suites, tree)
      suitesAsked.set(tree, got)
    }
    return got
  }
  const handedNames = [...new Set(targets.flatMap(t => (t.ownUnfollowed ? [t.word] : [])))]
  const endingAsked = new Map<string, Promise<Set<string>>>()
  const endsNoFileIn = (tree: string): Promise<Set<string>> => {
    let got = endingAsked.get(tree)
    if (!got) {
      got = endsNoFile($, handedNames, tree)
      endingAsked.set(tree, got)
    }
    return got
  }
  for (const t of targets) {
    // A file or folder taken away in the session's scratchpad or the session notes folder (#2792)
    // takes no screen away: by its path, or for a pattern by the folder it is matched in, where the
    // pattern cannot climb out of it.
    if (t.removes && throwaway(t.path !== undefined ? plainPath(t.path) : t.folder !== undefined && !/(^|\/)\.\.(\/|$)/.test(t.word) ? `${plainPath(t.folder)}/x` : undefined, at)) continue
    // A whole folder whose files cannot be listed (#2395), and a script's own write that cannot be
    // placed or a script that cannot be read (#2847), may hold a look changing file: held, saying why.
    if (t.unread !== undefined) {
      // A git move the guard could not read (#3279) is told so in its own words, below.
      if (t.move) {
        unreadMove ??= { said: t.move.said, why: t.unread, ...(t.move.remedy === undefined ? {} : { remedy: t.move.remedy }) }
        continue
      }
      unsureFiles.push(t.word)
      notFollowed(t.unread)
      continue
    }
    // A name the shell expands as a pattern (#1015) is judged by every name it may expand to, and in
    // the checkout its folder is in, wherever mod-kit's write reader could place it (#1123): relative
    // or spelled from the top of the disk or home, a cd before it followed. A folder in no checkout is
    // in no project, whatever the name. A group (`x.(css|md)`) is read as a name by mod-kit, which
    // gives it a path.
    // A name a command's output fills in, handed to a tool through npx or a module through python -m
    // (#1815: `npx prettier --write $(git ls-files src)`), is judged the same way, as a name no rule
    // reads. So is one a script file is handed (#1832), unless every substitution in it is
    // `git rev-parse` run alone, the one output Dan trusts to name no file (2026-10-27, picker
    // answer "git rev-parse only"): `--sha "$(git rev-parse HEAD)"` passes, a test scope list
    // (`$(cat scope.txt)`) is held.
    // #2934: a removal whose name a variable the command never sets or a command's output fills in
    // reached no rule, so `cd /w/slate && rm -rf "$TARGET"` ran unasked. Its value may be any file
    // anywhere, a cd into the session notes folder included, where it may climb out: it is judged as
    // a script's such argument is, held as one the guard cannot follow wherever mod-kit gives it no
    // folder, and the rev-parse Dan trusts names the checkout itself to rm. A variable every
    // assignment gives bare mktemp output names a new file (#2171), and one set to a plain name has a
    // path, judged by it.
    // #2960: and one the variable it starts from names a folder in (`$D/sub`), where the rest stays in it.
    if (t.removes && !t.path && tool === 'Bash' && t.values && freshTemp(leadingVariable(t.word) ?? t.word, t.values, String(input.command ?? ''))) continue
    // What the command does to the file, as a refusal says it.
    const does = t.removes ? 'takes away' : 'writes'
    // #2960: a removal under a folder such a name fills in (`rm -rf "$ROOT/app"`) may take a screen
    // folder away whatever its last part is called, so it is held the same, wherever it runs. Only
    // where mod-kit gave no folder: a pattern in a folder it follows is judged by that folder below.
    const filled = t.removes && !t.path && t.folder === undefined && tool === 'Bash' ? removalFilledIn(t.word) : null
    const folderFilled = filled !== null && !nameFromOutput(t.word) && !nameFromVariable(t.word)
    const output = (!t.path && nameFromOutput(t.word) && (t.tool === true || t.removes === true || !outputTrusted(t.word))) || filled === 'output'
    // A name a shell variable fills in, handed to a script or a tool (#1953: `P='app/*push*'; python3
    // sweep.py $P`), is judged the same way, as a name no rule reads: mod-kit gives a path where the
    // command sets it to a plain name, and judged by that path it is any file; otherwise its value is
    // a glob the shell expands (placed in its folder by mod-kit), a loop's words or what a read takes
    // in, none of which the guard reads. A folder variable ($PWD, $HOME) names no file.
    // One whose every $ is quoted or escaped (a regex 'x$', prose 'costs $5') holds no value at all.
    const variable = !output && ((!t.path && (t.run !== undefined || t.removes === true) && !t.unexpanded && nameFromVariable(t.word)) || filled === 'variable')
    // #3144: a run's word mod-kit placed in a folder, a pattern once the variables the command sets
    // are read (`T=<table>; <cli> -q "select * from $T"`), is judged by that spelling, as the same
    // word written out is, wherever every variable in it has one literal value with no space.
    const spelled = variable && t.run !== undefined && !t.removes && t.folder !== undefined ? spelledThrough(String(input.command ?? ''), t.word) : undefined
    if (tool === 'Bash' && (output || variable ||(t.path ? isGroupPattern(t.word.split('/').pop() ?? '') : isPattern(t.word)))) {
      const folder = t.path ? t.path.slice(0, t.path.lastIndexOf('/')) || '/' : t.folder
      let tree: string | null | undefined
      if (folder !== undefined) {
        try {
          tree = await kitTree($, asks, { path: folder })
        } catch (err) {
          unsureFiles.push(t.word)
          why ||= `the disk could not say which checkout ${folder} is in: ${message(err)}`
          continue
        }
        if (tree === null) continue
      }
      // #3602: a word a script's own text hands a program, which mod-kit marks `unexpanded` (every $
      // and backtick in it the shell hands on as written), holds no command substitution, so its
      // `$(` is text and it is read as the name it spells. Four of this repository's suites hand
      // their helpers a command as such a word, to be judged by the gate under test and never run,
      // and nine plain runs of them were held on 2026-11-24 and 2026-11-25 as naming a file a
      // command's output fills in.
      // #3620: the same word typed whole on a command line carries the same mark and was still held
      // (`mystery "x \$(a | b) y"`, and the suites' own lines typed whole). It is read by the mark
      // there too, whichever run is handed it (a program the reader does not know, a script file, a
      // tool), with one thing kept as it was: typed whole, a word that names a look changing file
      // anywhere in its text is judged as before, since a program that runs what it is handed as a
      // command (a remote shell, a helper that evaluates its argument) would write that file, and
      // such a word was held only by this reading (`mystery "cp x app/page.css; echo y/\$(a|b)"`).
      // A word with no mark, or with anything but the reader's own `true` for one, is judged as before.
      const asWritten = t.unexpanded === true && t.path !== undefined && (t.inScript !== undefined || mentionedLookFiles(t.word).length === 0)
      const may = spelled !== undefined ? patternMayBeLook(spelled) : variable || folderFilled ? 'unread' : patternMayBeLook(t.word, asWritten)
      if (may === 'not') continue
      const shown = t.path ?? (folder === undefined ? t.word : `${folder}/${t.word.split('/').pop() ?? ''}`)
      // In a checkout, a pattern there waits on that issue's answer as a named file does, and one in a
      // test folder passes; Dan's answer covers it. Read nowhere else: no Swift text, no edit.
      if (tree) {
        if (isTestPath(relTo(shown, tree))) continue
        const files = byTree.get(tree) ?? []
        if (!files.includes(shown)) files.push(shown)
        byTree.set(tree, files)
        continue
      }
      unsureFiles.push(t.word)
      notFollowed(
        folderFilled
          ? `where the command ${does} ${t.word} could not be followed, and the folder it names is ${output ? "a command's output" : "a shell variable's value"}, which the design round guard cannot read before it runs, so it may hold look changing files`
          : output
          ? `where the command ${does} ${t.word} could not be followed, and its name is a command's output, which the design round guard cannot read before it runs, so it may name a look changing file`
          : variable
          ? `where the command ${does} ${t.word} could not be followed, and its name is a shell variable's value, which the design round guard cannot read before it runs, so it may name a look changing file`
          : may === 'unread'
          ? `where the command ${does} ${t.word} could not be followed, and its name is a pattern the design round guard cannot read, so it may name a look changing file`
          : `where the command ${does} ${t.word} could not be followed, and its name is a pattern that may name a look changing file`,
      )
      continue
    }
    const kind = shapeKind(t.path ?? t.word)
    // A mod's plain TypeScript hook file may build what the mod draws (#1275), judged below by that.
    const modTs = kind === null && t.path !== undefined && isModHookTs(t.path)
    if (kind === null && !modTs) {
      // A destination the reader could not follow, spelled with no look changing name, may still be
      // one when the command names a look changing file anywhere: held, as ask before saving holds
      // lasting memory (lessons review of #991). A command naming none runs. Only a name the shell
      // fills in itself (a variable or a command's output in its last part) may be one: `$D/spec.json`
      // is a spec wherever $D is, so what its heredoc's data names is data (#1151).
      // One whose every $ and backtick the shell leaves as written (mod-kit's unexpanded: a search
      // pattern "a|\$[0-9]|b") holds no value, so it is the name it spells (#3051).
      const unknownName = !t.unexpanded && /[$`]/.test(t.word.split('/').pop() ?? '')
      // A variable alone that only ever holds bare `mktemp` or `mktemp -d` output names a new file
      // outside every screen path (mod-kit's scriptvars.ts freshTemp; Dan, 2026-11-04, #2171).
      if (!t.path && tool === 'Bash' && t.values && freshTemp(t.word, t.values, String(input.command ?? ''))) continue
      const named = !t.path && tool === 'Bash' && unknownName ? mentionedLookFiles(String(input.command ?? '')) : []
      if (named.length) {
        unsureFiles.push(t.word)
        notFollowed(`where the command ${does} ${t.word} could not be followed, and the command names ${listed(named)}`)
      }
      continue
    }
    if (!t.path) {
      unsureFiles.push(t.word)
      notFollowed(`where the command ${does} ${t.word} could not be followed`)
      continue
    }
    let tree: string | null
    try {
      tree = await kitTree($, asks, { path: t.path })
    } catch (err) {
      unsureFiles.push(t.path)
      why ||= `the disk could not say which checkout ${t.path} is in: ${message(err)}`
      continue
    }
    if (tree === null) continue
    if (tool !== 'Bash') editedIn.set(t.path, tree)
    // A test of a screen passes (Dan, 2026-10-08: "On, but let tests through"), judged by the path
    // inside its project, so a folder named tests above the checkout lets nothing through.
    if (modTs ? isTestPath(relTo(t.path, tree)) || !isModHookTs(relTo(t.path, tree)) : lookKindIn(t.path, tree) === null) continue
    // #1933: taking away a mod hook file git has never tracked (a scratch copy made there by mistake)
    // takes no words of the mod as it ships away, and passes. Since #2991 the same holds for every look
    // changing file: one git has never had in its index (never committed, never staged), such as a
    // throwaway copy of the mods folder a builder made in its worktree to check one mod, is no screen
    // of the product, so taking it away (rm, or the source mv moves) passes. What the same command
    // writes, the destination of that mv included, is a target of its own, judged as ever.
    if (t.removes && (await untrackedIn(tree)).has(t.path)) continue
    if (
      t.ownUnfollowed &&
      t.suite !== undefined &&
      (await trackedSuitesIn(tree)).has(t.suite) &&
      !modTs &&
      !isModHook(relTo(t.path, tree)) &&
      !(await $.fs.exists(t.path).catch(() => true)) &&
      (await untrackedIn(tree)).has(t.path) &&
      (await endsNoFileIn(tree)).has(t.word)
    )
      continue
    // #3280 (Dan, 2026-11-21, "Allow exact restore (Recommended)"): a file a git checkout or restore
    // puts back byte for byte as the default branch holds it changes no look that has not shipped,
    // and is not asked about, whatever kind of look changing file it is; the guard decides that
    // from git (exactRestore), and writes each one to its log. Only a restore of named paths: what
    // a move brings in (#3279) is asked as before, and so is the changed file put back afterwards.
    if (t.from !== undefined && !t.moved) {
      const command = String(input.command ?? '')
      if (whole === undefined) whole = await wholeSources($, asks, command)
      if (whole?.has(t.from)) {
        if (notBeside === null) notBeside = await restoreAlone($, asks, command, true, targets.flatMap(x => (x.from === undefined ? [] : [x.from])), true, besideFound)
        const exact = await exactRestore($, asks, { path: t.path, from: t.from }, tree, whole, notBeside ?? undefined)
        if (exact) {
          await $.ui.log(restoredSaid(relTo(t.path, tree), t.from, exact.ref, exact.sha), { to: 'debug' })
          continue
        }
        // Held only for a command before it (Dan, 2026-11-21, "Keep it held, say how (Recommended)"):
        // still judged as before below, and its refusal says how, where the restore on its own would
        // go through.
        if (notBeside !== undefined && besideFound.before && (await exactRestore($, asks, { path: t.path, from: t.from }, tree, whole, undefined))) sayHow.set(t.path, relTo(t.path, tree))
      }
    }
    // A settled design make-settled.py wrote, under docs/design exactly as it sealed it, passes unasked
    // whatever the issue's answers (#1524, Dan, 2026-10-23: "Let it through"): it changes no screen of
    // the product, and the design it holds was settled on the issue it came from. Any other text there,
    // a hand edit included, is judged as before, and the refusal says why it was not let through.
    // One a script run is handed (#1593), check-decision-map.py and make-settled.py among them, runs and
    // is read again once it ran (afterShell): what a script writes cannot be read before it runs. One
    // that cannot be read now could not be judged after either, and is held, saying so.
    if (!modTs && (t.run ?? t.inScript) !== undefined && isDesignRecord(relTo(t.path, tree))) {
      let before: string | undefined
      try {
        before = await textNow($, t.path)
      } catch (err) {
        const notes = unreadIn.get(tree) ?? []
        const said = shellUnread(relTo(t.path, tree), message(err))
        if (!notes.includes(said)) notes.push(said)
        unreadIn.set(tree, notes)
        const files = byTree.get(tree) ?? []
        if (!files.includes(t.path)) files.push(t.path)
        byTree.set(tree, files)
        continue
      }
      if (!watch.some(x => x.path === t.path)) watch.push({ path: t.path, tree, name: t.path.slice(t.path.lastIndexOf('/') + 1), before, files: [], record: true })
      continue
    }
    if (!modTs && isDesignRecord(relTo(t.path, tree))) {
      if (tool === 'Bash' && t.from !== undefined && !t.moved && notAlone === null) notAlone = await restoreAlone($, asks, String(input.command ?? ''))
      const sealed = await settledRecord($, { ...t, path: t.path }, tree, tool, input, at, t.moved ? undefined : (notAlone ?? undefined))
      if (sealed === true) continue
      const notes = unreadIn.get(tree) ?? []
      if (!notes.includes(sealed)) notes.push(sealed)
      unreadIn.set(tree, notes)
    }
    // Only now is a Swift file read for SwiftUI, so a test is never read, nor held when it cannot be
    // (lessons review of #991).
    if (kind === 'swift') {
      const view = await swiftView($, t, tool, input)
      if (view === false) continue
      // One that is no ordinary file (#1814) is held, saying why.
      if (view !== true) {
        const notes = unreadIn.get(tree) ?? []
        const said = targetUnread(relTo(t.path, tree), view.unreadable)
        if (!notes.includes(said)) notes.push(said)
        unreadIn.set(tree, notes)
      }
    }
    // A restore whose lines are measured may run beside commands that cannot change its source,
    // rather than alone (#2777, #2830).
    if (t.from !== undefined && !t.moved && (judgedByText(t.path) || modTs) && notFirst === null)
      notFirst = await restoreAlone($, asks, String(input.command ?? ''), true, targets.flatMap(x => (x.from === undefined ? [] : [x.from])))
    // What a git move brings in (#3279) was read only where nothing before it on its line can change
    // it (movedTargets), so its lines are measured as a restore's are, whatever else the line runs.
    const measured = t.moved ? undefined : (notFirst ?? undefined)
    if (modTs) {
      const unmerged: string[] = []
      const drawn = await drawingChange($, { ...t, path: t.path }, tree, tool, input, measured, watch, beyondOf, unmerged)
      if (drawn === 'pass') continue
      if (drawn !== 'held' && 'words' in drawn) {
        wordedIn.set(t.path, { tree, words: drawn.words })
        continue
      }
      if (drawn !== 'held' || unmerged.length) {
        const notes = unreadIn.get(tree) ?? []
        const said = drawn !== 'held' ? unreadPutBack(relTo(t.path, tree), drawn.unread) : conflictUnread(relTo(t.path, tree), unmerged)
        if (!notes.includes(said)) notes.push(said)
        unreadIn.set(tree, notes)
      }
      const files = byTree.get(tree) ?? []
      if (!files.includes(t.path)) files.push(t.path)
      byTree.set(tree, files)
      continue
    }
    // An edit whose one change is a component's data prop changes nothing on screen (#1010), nor
    // does one to a mod's hook file that touches none of what it draws (#1138), nor a git checkout or
    // restore putting back only such lines (#1158). One whose lines git could not give is judged
    // whole, and the refusal says why.
    // restoreAlone is asked above, once per call, and only of one that puts back a file judged by its lines.
    const change = await changeOf($, { ...t, path: t.path }, tree, tool, input, measured)
    if (change && 'unread' in change) {
      const said = unreadPutBack(relTo(t.path, tree), change.unread)
      const notes = unreadIn.get(tree) ?? []
      if (!notes.includes(said)) notes.push(said)
      unreadIn.set(tree, notes)
    } else if (change && 'unreadable' in change) {
      // A file that is no ordinary file (#1814): never opened, judged whole, saying why.
      const said = targetUnread(relTo(t.path, tree), change.unreadable)
      const notes = unreadIn.get(tree) ?? []
      if (!notes.includes(said)) notes.push(said)
      unreadIn.set(tree, notes)
    } else if (change && (await nothingShown($, t.path, tree, change.before, change.after, (read = {}), change.ours ? change.side : undefined))) {
      // Let through by the guard's own reading that only logic changed (#2294): held like any other
      // file below, and passed unasked, recorded, only where every file the call waits on is one.
      // A mod's hook file passed with a message's words changed is recorded naming them (#2845).
      if (!read.logic) {
        const words = await modWords($, t.path, tree, change.before, change.after, change.ours ? change.side : undefined)
        if (words !== undefined) wordedIn.set(t.path, { tree, words })
        continue
      }
      logicOnly.add(t.path)
    } else if (!change && tool === 'Bash' && t.from === undefined && isModHook(relTo(t.path, tree)) && (await $.fs.exists(modManifestOf(t.path)).catch(() => false))) {
      // A shell write to a mod's TSX or JSX hook file, which cannot be read before it runs (#1341), is
      // judged by what it leaves once it ran, by the rule an Edit there is (#1576, afterShell). A file
      // that cannot be read now is held whole, saying so.
      let before: string | undefined
      try {
        before = await textNow($, t.path)
      } catch (err) {
        const notes = unreadIn.get(tree) ?? []
        const said = shellUnread(relTo(t.path, tree), message(err))
        if (!notes.includes(said)) notes.push(said)
        unreadIn.set(tree, notes)
        const files = byTree.get(tree) ?? []
        if (!files.includes(t.path)) files.push(t.path)
        byTree.set(tree, files)
        continue
      }
      if (!watch.some(x => x.path === t.path)) watch.push({ path: t.path, tree, name: t.path.slice(t.path.lastIndexOf('/') + 1), before, files: [], tsx: true })
      continue
    } else if (t.run !== undefined && !isDesignRecord(relTo(t.path, tree))) {
      // A file a script is handed (#1586): the refusal says why it was judged as a write of it. A
      // settled design's own reason is said above, with the way that goes through.
      // One handed to a program the write reader does not know (#3323) says which program, why it
      // was read as a writer and what to do, in the reader's words, and since #3416 which script
      // hands it over, where it is a script the command runs that does.
      const notes = unreadIn.get(tree) ?? []
      const said = t.unknown ? programUnknown(t.run, relTo(t.path, tree), t.unknown.why, t.unknown.remedy, t.inScript).trimEnd() : scriptUnread(relTo(t.run, tree), relTo(t.path, tree))
      if (!notes.includes(said)) notes.push(said)
      unreadIn.set(tree, notes)
    } else if (t.inScript !== undefined && !isDesignRecord(relTo(t.path, tree))) {
      // A file a script file's own code writes (#2847), said the same way, naming where it was read.
      const notes = unreadIn.get(tree) ?? []
      const said = scriptNamesFile(t.inScript, relTo(t.path, tree))
      if (!notes.includes(said)) notes.push(said)
      unreadIn.set(tree, notes)
    }
    // An edit of a file in conflict held with a side of the merge unread says so. Never one the
    // logic reading let through: a note here would hold a call that goes ahead unasked.
    if (change && 'side' in change && change.side?.whys.length && !logicOnly.has(t.path)) {
      const notes = unreadIn.get(tree) ?? []
      const said = conflictUnread(relTo(t.path, tree), change.side.whys)
      if (!notes.includes(said)) notes.push(said)
      unreadIn.set(tree, notes)
    }
    const files = byTree.get(tree) ?? []
    if (!files.includes(t.path)) files.push(t.path)
    byTree.set(tree, files)
  }
  // A git move that could not be read holds the call whatever else it writes (#3279): what it brings
  // in is unknown, never nothing.
  if (unreadMove) return { unreadMove }
  if (!byTree.size && !unsureFiles.length) return passing(await withWords())

  const missingFiles: string[] = []
  const missingPaths: string[] = []
  const missing: DesignRoundSubject[] = []
  const missingTrees: string[] = []
  const unread: string[] = []
  let merged = false
  for (const [tree, paths] of byTree) {
    const shown = paths.map(p => relTo(p, tree))
    const at = await subjectsIn($, asks, tree)
    if ('why' in at) {
      unsureFiles.push(...shown)
      why ||= at.why
      merged ||= targets.some(t => t.move?.merge === true && t.path !== undefined && paths.includes(t.path))
      continue
    }
    const { subjects } = at
    const lacking: DesignRoundSubject[] = []
    try {
      for (const s of subjects) if (!(await answerOf($, s))) lacking.push(s)
    } catch (err) {
      return { unreadable: { files: shown, subjects, why: message(err) } }
    }
    if (!lacking.length) continue
    missingFiles.push(...shown)
    missingPaths.push(...paths)
    missingTrees.push(tree)
    unread.push(...(unreadIn.get(tree) ?? []))
    for (const s of lacking) if (!missing.some(m => m.key === s.key)) missing.push(s)
  }
  // #1954: an Edit or MultiEdit held here that would not apply to the file as it stands changes
  // nothing, since the tool refuses it, and what it would change cannot be read: it is told so, to be
  // sent again with the file's own text, rather than held for Dan as a change it may not make. The
  // #1951 builder's slip, a comment's parenthesis lost from its old text, was held for Dan as a change
  // to a message's words. Only for a file whose checkout is known, read as it stands now.
  if ((unsureFiles.length || missing.length) && (tool === 'Edit' || tool === 'MultiEdit')) {
    for (const [path, tree] of editedIn) {
      const now = await textNow($, path).catch(() => undefined)
      if (now !== undefined && editWouldNotApply(now, tool, input)) return { stale: relTo(path, tree) }
    }
  }
  if (unsureFiles.length) return { unsure: unsureFiles, why, ...(unfollowed ? { unfollowed: true as const } : {}), ...(merged ? { merge: true as const } : {}) }
  // #2294: a call waiting on Dan only for files the guard's own reading found change only logic goes
  // ahead unasked, for judge to record. Anything else waiting, a checkout or issue that could not be
  // read (unsure, above), or a note on what could not be read, keeps the whole call held as before.
  // Files changed only in a message's words never wait (#2845), and join the record of a pass.
  if (missing.length && !unread.length && missingPaths.every(p => logicOnly.has(p))) return passing(await withWords({ files: missingFiles, subjects: missing, trees: missingTrees, worded: [] }))
  // A file held because a git move brings it in (#3279) says so: the command itself names no file.
  // One the default branch holds as the merged commit does says why it was asked about all the same (#3990).
  const moved = [...new Set(targets.flatMap(t => (t.move && t.path !== undefined && missingPaths.includes(t.path) ? [movedSaid(t.move.said), ...(t.move.kept === undefined ? [] : [t.move.kept])] : [])))]
  // A restore held only for what runs before it says how to put the file back in its own call (#3280).
  const how = [...sayHow].flatMap(([p, rel]) => (missingPaths.includes(p) ? [exactRestoreWay(rel)] : []))
  if (missing.length) return { missing: { files: missingFiles, subjects: missing, trees: missingTrees, unread: [...unread, ...moved, ...how] } }
  return passing(await withWords())
}

// The grey card Dan sees, drawn by mod-kit as every guard's is. One that cannot be drawn does not
// change the refusal, which Claude reads whatever happens to the card.
const drawCard = async ($: EngineInterface, toolUseId: string, reason: string, safeWay: string) => {
  try {
    await $.modkit.blocked({ toolUseId, guard: GUARD, reason, safeWay })
  } catch (err) {
    $.ui.log(`design-round-guard: the card could not be drawn: ${message(err)}`, { to: 'debug' })
  }
}

// What a refused call is told, and the card drawn for it; a missing round is kept waiting on Dan.
const refuse = async ($: EngineInterface, v: Exclude<Verdict, { pass: true }>, call: { id: string; tool: string; agent: boolean; called: Called }): Promise<string> => {
  if ('forged' in v) {
    await drawCard($, call.id, "This would change the design round guard's own record.", 'Only your answers to its two questions write it.')
    return forged(v.forged)
  }
  // An edit that would not apply asks nothing of Dan (#1954): no card, nothing left waiting.
  if ('stale' in v) return stale(v.stale)
  // A git move the guard could not read (#3279): with another way to run it, nothing is asked of
  // Dan and no card is drawn; with none, the card says Claude is stuck on it.
  if ('unreadMove' in v) {
    const m = v.unreadMove
    if (m.remedy === undefined) {
      const c = moveUnreadCard(m.said)
      await drawCard($, call.id, c.reason, c.safeWay)
    }
    return moveUnread(m.said, m.why, m.remedy)
  }
  if ('unsure' in v) {
    const c = unsureCard(v.unsure, v.unfollowed === true)
    await drawCard($, call.id, c.reason, c.safeWay)
    return unsure(v.unsure, v.why, v.unfollowed === true, v.merge === true)
  }
  if ('unreadable' in v) {
    const u = v.unreadable
    const c = unreadableCard(u.files)
    await drawCard($, call.id, c.reason, c.safeWay)
    return unreadable(u.files, u.subjects, u.why)
  }
  const { files, subjects, trees, unread, unrecorded } = v.missing
  const waiting: DesignRoundPending = { id: call.id, tool: call.tool, files, subjects, trees, key: call.called.key, call: call.called.call, ...(call.agent ? { agent: true as const } : {}) }
  await update($, pendingRef, p => [...(p ?? []).filter(x => x.id !== call.id), waiting])
  const c = card(files, subjects, unrecorded)
  await drawCard($, call.id, c.reason, c.safeWay)
  return call.agent ? agentRefusal(files, subjects, call.id, unread, unrecorded) : refusal(call.id, files, subjects, unread, unrecorded)
}

// The session's scratchpad on the disk (#1296): `<temp>/claude-<uid>/<project>/<session id>/scratchpad`,
// found under each temp folder Claude Code may use, or undefined where it is in none.
const scratchpadOf = async ($: EngineInterface, at: Where): Promise<string | undefined> => {
  for (const root of at.temps) {
    const tops = await $.fs.list(root).catch(() => [])
    for (const c of tops) {
      if (c.kind !== 'dir' || !/^claude-\d+$/.test(c.name)) continue
      for (const p of await $.fs.list(`${root}/${c.name}`).catch(() => [])) {
        const dir = `${root}/${c.name}/${p.name}/${at.session}/scratchpad`
        if (p.kind === 'dir' && (await $.fs.exists(dir).catch(() => false))) return dir
      }
    }
  }
  return undefined
}

// What a file holds now, by mod-kit's one reader of a file a call writes (#1814): one that is no
// ordinary file (/dev/stdin, a fifo, a link to a device) is never opened, since a read of one waits
// for ever and the call never runs, and is unreadable with why, never empty.
const targetNow = ($: EngineInterface, path: string): Promise<Current> =>
  currentText({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) }, path)

// A file's text as it stands, undefined for one not there. One that is no ordinary file throws why
// (#1814), which each caller says as a file it could not read.
const textNow = async ($: EngineInterface, path: string): Promise<string | undefined> => {
  const now = await targetNow($, path)
  if ('unreadable' in now) throw new Error(now.unreadable)
  return 'text' in now ? String(now.text) : undefined
}

// Puts back one mod hook file a shell write made draw (#1296, Dan, 2026-10-17: judge after, and undo),
// keeping what the command wrote first: written to the session's scratchpad and read back before
// anything is overwritten; put back only while the file still holds exactly what the command wrote;
// and a put back that fails is said, never called undone. A file the command made is taken away.
const undoOne = async ($: EngineInterface, w: Watched, after: string | undefined, file: string, keep: string | undefined): Promise<ShellOutcome> => {
  if (keep === undefined) return { file, unkept: "the session's scratchpad could not be found" }
  try {
    // `$.fs.write` makes the folders it needs (the engine's contract: "creating it and its
    // directories as needed"), so the scratchpad's design-round-guard folder is made here; and the
    // copy is read back, so one that did not land stops the undo rather than going unnoticed.
    await $.fs.write(keep, after ?? '')
    if (String(await $.fs.read(keep)) !== (after ?? '')) return { file, unkept: `the copy at ${keep} read back different from what the command wrote` }
  } catch (err) {
    return { file, unkept: message(err) }
  }
  let now: string | undefined
  try {
    now = await textNow($, w.path)
  } catch (err) {
    return { file, failed: `it could not be read again before putting it back: ${message(err)}`, kept: keep }
  }
  if (now !== after) return { file, changed: keep }
  try {
    if (w.before === undefined) {
      const rm = await $.process.run(['rm', '-f', '--', w.path])
      if (rm.exitCode !== 0) return { file, failed: rm.stderr.trim() || `rm exited ${rm.exitCode}`, kept: keep }
      if (await $.fs.exists(w.path)) return { file, failed: 'it is still there after rm', kept: keep }
    } else {
      await $.fs.write(w.path, w.before)
      if ((await textNow($, w.path)) !== w.before) return { file, failed: 'it read back different from its earlier text', kept: keep }
    }
  } catch (err) {
    return { file, failed: message(err), kept: keep }
  }
  return { file, undone: keep }
}

// After a shell call the guard let through (#1296): each mod hook file it may have changed, read again
// (a .ts file since #1296, a TSX or JSX one and one that already drew since #1576), and each settled
// design under docs/design a script run was handed, by its seal (#1593). One whose change
// shows, by the rule an Edit of it is judged by, in a checkout whose issue Dan has not answered for (and not his Not a look
// change for this very call), is put back (undoOne) and the call waits on him as a refused edit does,
// its result withheld for the guard's words; one that cannot be read is said and waits alike. A mod
// hook file the command changed only in a message's words stays as the command left it (#2845), and is
// recorded as an automatic pass where its issue has no answer, when nothing else is held; a pass
// that cannot be recorded is not made, and the file is put back and waits as a look change does.
const afterShell = async (
  $: EngineInterface,
  asks: SecondAsk,
  r: Awaited<ReturnType<EngineInterface['tool']['call']>>,
  watch: readonly Watched[],
  call: { id: string; tool: string; agent: boolean; input: Record<string, unknown> },
): Promise<typeof r> => {
  if (r.deny !== undefined) return r
  // `why`, for a settled design (#1593), what the refusal says of it: the seal check's own reason.
  // `words`, for a hook file changed only in a message's words (#2845), the words, for the record.
  const changed: { w: Watched; after?: string; unread?: string; why?: string; words?: string }[] = []
  for (const w of watch) {
    let after: string | undefined
    try {
      after = await textNow($, w.path)
    } catch (err) {
      changed.push({ w, unread: message(err) })
      continue
    }
    if (after === w.before) continue
    // A settled design a script run was handed (#1593), by the skill's seal check of what it left.
    if (w.record) {
      const why = await sealedAfter($, w, after)
      if (why !== undefined) changed.push({ w, after, why })
      continue
    }
    // A TSX or JSX hook file by the rule its Edit is judged by (#1576); one made or taken away is a change.
    if (!w.tsx) {
      await readAhead($, readWith(w.files, w.name, w.before, after))
      const change = modHookTsChange(w.files, w.name, w.before, after, w.beyond ?? null)
      if (change) changed.push({ w, after, ...('words' in change ? { words: change.words } : {}) })
      continue
    }
    if (w.before !== undefined && after !== undefined && (await nothingShown($, w.path, w.tree, w.before, after))) {
      const words = await modWords($, w.path, w.tree, w.before, after)
      if (words !== undefined) changed.push({ w, after, words })
      continue
    }
    changed.push({ w, after })
  }
  if (!changed.length) return r
  // #2845: the files changed only in a message's words, each with what its issue would have waited on.
  const autos: { c: (typeof changed)[number]; open: DesignRoundSubject[] }[] = []
  // What each waits on: its checkout's issue, unless Dan has answered for it.
  const lacking: DesignRoundSubject[] = []
  const trees: string[] = []
  const held: typeof changed = []
  // As the judgement before it ran (judged): a checkout whose issue cannot be told, then a record
  // that cannot be read, each said with its own reason, before any issue Dan has not answered for.
  const unknown: { files: string[]; why: string[] } = { files: [], why: [] }
  const unread: { files: string[]; subjects: DesignRoundSubject[]; why: string[] } = { files: [], subjects: [], why: [] }
  for (const c of changed) {
    const at = await subjectsIn($, asks, c.w.tree)
    const file = relTo(c.w.path, c.w.tree)
    let open: DesignRoundSubject[] = []
    // Words only: never held. Recorded under its issue when Dan has not answered for it (or his
    // answers cannot be read); a checkout whose issue cannot be told has nothing to record it under.
    if (c.words !== undefined) {
      if ('why' in at) continue
      try {
        for (const s of at.subjects) if (!(await answerOf($, s))) open.push(s)
      } catch {
        open = at.subjects
      }
      if (open.length) autos.push({ c, open })
      continue
    }
    if ('why' in at) {
      unknown.files.push(file)
      unknown.why.push(at.why)
    } else
      try {
        for (const s of at.subjects) if (!(await answerOf($, s))) open.push(s)
      } catch (err) {
        unread.files.push(file)
        unread.subjects.push(...at.subjects)
        unread.why.push(message(err))
        open = at.subjects
      }
    if ('why' in at || open.length) {
      held.push(c)
      if (!trees.includes(c.w.tree)) trees.push(c.w.tree)
      for (const s of open) if (!lacking.some(x => x.key === s.key)) lacking.push(s)
    }
  }
  if (!held.length && !autos.length) return r
  const called = await keyOf($, call.tool, call.input)
  // Why the automatic pass could not be recorded, when that alone is why every held file is held.
  let unrecorded: string | undefined
  if (!held.length) {
    const auto: Auto = { files: [], subjects: [], trees: [], worded: [] }
    for (const { c, open } of autos) {
      const file = relTo(c.w.path, c.w.tree)
      auto.files.push(file)
      auto.worded.push({ file, words: c.words ?? '' })
      if (!auto.trees.includes(c.w.tree)) auto.trees.push(c.w.tree)
      for (const s of open) if (!auto.subjects.some(x => x.key === s.key)) auto.subjects.push(s)
    }
    try {
      await keepAuto($, called, call.tool, auto)
      return r
    } catch (err) {
      // A pass that cannot be kept is not made (#2294, #2348): put back and asked, as a look change is,
      // though said as what the guard found, never as a look change (#2845, L11).
      $.ui.log(`design-round-guard: an automatic pass could not be recorded, so the call waits on Dan's own answer: ${message(err)}`, { to: 'debug' })
      unrecorded = message(err)
      for (const { c, open } of autos) {
        held.push(c)
        if (!trees.includes(c.w.tree)) trees.push(c.w.tree)
        for (const s of open) if (!lacking.some(x => x.key === s.key)) lacking.push(s)
      }
    }
  }
  if (await passed($, called)) return r
  const at = await whereOf($, asks)
  const scratch = await scratchpadOf($, at)
  const said: string[] = []
  for (const c of held) {
    const file = relTo(c.w.path, c.w.tree)
    if (c.unread !== undefined) said.push(shellOutcome({ file, unread: c.unread }, c.w.record))
    else said.push(shellOutcome(await undoOne($, c.w, c.after, file, scratch && `${scratch}/design-round-guard/${call.id}-${c.w.name}`), c.w.record, unrecorded === undefined ? 'draws' : 'unrecorded'))
  }
  // Dan, 2026-11-12, for #2845: a refused command leaves nothing behind, so a file it changed only in a
  // message's words is put back beside those refused, and recorded nowhere; when the command runs
  // again once Dan answers, its words pass and are recorded then.
  for (const c of changed) {
    if (c.words === undefined || held.includes(c)) continue
    const file = relTo(c.w.path, c.w.tree)
    said.push(shellOutcome(await undoOne($, c.w, c.after, file, scratch && `${scratch}/design-round-guard/${call.id}-${c.w.name}`), c.w.record, 'beside'))
  }
  const files = held.map(c => relTo(c.w.path, c.w.tree))
  const whys = held.flatMap(c => (c.why === undefined ? [] : [c.why]))
  const v: Exclude<Verdict, { pass: true }> = unknown.files.length
    ? { unsure: unknown.files, why: unknown.why.join('; ') }
    : unread.files.length
      ? { unreadable: { files: unread.files, subjects: unread.subjects, why: unread.why.join('; ') } }
      : { missing: { files, subjects: lacking, trees, unread: whys, ...(unrecorded === undefined ? {} : { unrecorded }) } }
  const refused = await refuse($, v, { id: call.id, tool: call.tool, agent: call.agent, called })
  // What the command printed is never repeated here: only the tool's own result passes the secret
  // guard's scrub, so a secret it printed would reach Claude through this text (lessons review).
  return { deny: `${said.join(' ')} ${refused} What the command printed is withheld with this refusal.` }
}

// What a check with no call id is told: the refusal the call would meet, with no id to ask Dan under.
const previewed = (v: Exclude<Verdict, { pass: true }>): string => {
  if ('forged' in v) return forged(v.forged)
  if ('stale' in v) return stale(v.stale)
  if ('unreadMove' in v) return moveUnread(v.unreadMove.said, v.unreadMove.why, v.unreadMove.remedy)
  if ('unsure' in v) return unsure(v.unsure, v.why, v.unfollowed === true, v.merge === true)
  if ('unreadable' in v) return unreadable(v.unreadable.files, v.unreadable.subjects, v.unreadable.why)
  return checked(v.missing.files, v.missing.subjects, v.missing.unread, v.missing.unrecorded)
}

// A refused call waiting on Dan, by its id: the one lookup the skip question and the settled question
// naming a call share, so both answer for the project the refused call is in (#1010).
// A refused call left waiting by the guard before #1010 kept no project, key or call text; after a
// mod reload in the same session it is not waiting, so the edit is made again rather than settled or
// let through on what it lacks (lessons review of #1010).
const waitingAll = async ($: EngineInterface): Promise<DesignRoundPending[]> =>
  ((await $.state.get(pendingRef)).value ?? []).filter(w => Array.isArray(w.trees) && typeof w.key === 'string' && typeof w.call === 'string')
const waitingOf = async ($: EngineInterface, id: string): Promise<DesignRoundPending | undefined> => (await waitingAll($)).find(x => x.id === id)

const NAME_PROJECT =
  'No refused edit is waiting, and the design round guard never takes the project from the folder this session runs in, so nothing was asked. ' +
  'Give metadata "path" with the absolute path of a folder or file in the checkout of the project this design is for (and "issue" when its branch names none), or "call" with the id a refusal named.'

// A path the settled question names that is not absolute: refused by name, never as though no path
// were given (#1046, where that read as the path being ignored), with the refused edits waiting.
const notAbsolute = (path: unknown, waiting: readonly DesignRoundPending[]): string =>
  `"${String(path)}" is not an absolute path, and the design round guard never reads a path from the folder this session runs in, so nothing was asked. ` +
  (waiting.length
    ? `Give metadata "call" with the id of the refused edit this design is for (${waiting.map(w => `${w.id}: ${listed(w.subjects.map(x => x.label))}`).join('; ')}), or "path" as an absolute path.`
    : 'Give metadata "path" as the absolute path of a folder or file in the checkout of the project this design is for.')

// The refused calls still waiting on an answer of Dan's: those whose subjects are not all answered.
const unanswered = async ($: EngineInterface): Promise<DesignRoundPending[]> => {
  const open: DesignRoundPending[] = []
  for (const w of await waitingAll($)) {
    let lacking = false
    for (const x of w.subjects) if (!(await answerOf($, x))) lacking = true
    if (lacking) open.push(w)
  }
  return open
}

// What an answer about a refused call records for: what that call waits on, the subjects the judge
// found it lacking, which is all that lets it through when it is sent again. The skip question and the
// settled question naming a call both answer through this (#1046: the settled question recorded only
// an issue it named, so the call, waiting on another, was refused again and every answer looped).
const waitsOn = (w: DesignRoundPending): DesignRoundSubject[] => [...w.subjects]
// An issue the settled question names is recorded beside them, in the call's project, never instead.
const callSubjects = async ($: EngineInterface, asks: SecondAsk, w: DesignRoundPending, issue: number | undefined): Promise<{ subjects: DesignRoundSubject[] } | { why: string }> => {
  const subjects = waitsOn(w)
  if (issue === undefined) return { subjects }
  for (const tree of w.trees) {
    const at = await subjectsIn($, asks, tree, issue)
    if ('why' in at) return at
    for (const x of at.subjects) if (!subjects.some(y => y.key === x.key)) subjects.push(x)
  }
  return { subjects }
}

// What the settled question records for (#1010, where Dan's Settled landed on the session's folder,
// Slate, while the refused edit was on trypennie): the refused call it names; else the path it names;
// else the refused calls waiting in this session, when they all wait on the same answer. Never the
// session's folder. `from` is each waiting call the answer is about.
type Found = { subjects: DesignRoundSubject[]; from: DesignRoundPending[] } | { deny: string }
const settledFor = async ($: EngineInterface, asks: SecondAsk, issue: number | undefined, call: unknown, path: unknown): Promise<Found> => {
  const noProject = (why: string) => ({ deny: `The design round guard could not tell which project this is (${why}), so nothing was asked. Try again.` })
  const forCall = async (w: DesignRoundPending, from: DesignRoundPending[]): Promise<Found> => {
    const c = await callSubjects($, asks, w, issue)
    return 'why' in c ? noProject(c.why) : { subjects: c.subjects, from }
  }
  const inTrees = async (trees: readonly string[], from: DesignRoundPending[]): Promise<Found> => {
    const subjects: DesignRoundSubject[] = []
    for (const tree of trees) {
      const at = await subjectsIn($, asks, tree, issue)
      if ('why' in at)
        return {
          deny:
            issue === undefined
              ? `The design round guard could not tell which issue or branch this design is for (${at.why}), so nothing was asked. Give metadata "issue" with the issue number, or check out its branch.`
              : noProject(at.why).deny,
        }
      for (const x of at.subjects) if (!subjects.some(y => y.key === x.key)) subjects.push(x)
    }
    return { subjects, from }
  }
  if (call !== undefined) {
    if (typeof call !== 'string' || !call) return { deny: `"${String(call)}" names no refused call: give metadata "call" as the id the refusal named, or leave it out.` }
    const w = await waitingOf($, call)
    if (!w) return { deny: `No look changing edit is waiting under ${call}: it was answered already, or the session ended. Give metadata "path" with the project's folder instead.` }
    return forCall(w, [w])
  }
  if (path !== undefined) {
    const home = (await $.env.get('HOME')) ?? ''
    if (typeof path !== 'string' || !(path.startsWith('/') || (home && path.startsWith('~/')))) return { deny: notAbsolute(path, await unanswered($)) }
    const abs = resolvePath(path, '/', home)
    let tree: string | null
    try {
      tree = await kitTree($, asks, { path: abs })
    } catch (err) {
      return { deny: `The design round guard could not tell which checkout ${abs} is in (${message(err)}), so nothing was asked. Try again.` }
    }
    if (tree === null) return { deny: `${abs} is in no git checkout, so there is no project to settle the design for. Give metadata "path" with a folder or file in the project's checkout.` }
    return inTrees([tree], [])
  }
  const open = await unanswered($)
  const first = open[0]
  if (!first) return { deny: NAME_PROJECT }
  const sig = (w: DesignRoundPending) => w.subjects.map(x => x.key).sort().join('\n')
  if (open.some(w => sig(w) !== sig(first)))
    return { deny: `Refused edits are waiting on different answers (${open.map(w => `${w.id}: ${listed(w.subjects.map(x => x.label))}`).join('; ')}), so nothing was asked. Give metadata "call" with the id of the one this design is for.` }
  return forCall(first, open)
}

// The contract newer than this guard's that a question carries, or the design rounds skill on disk
// states, if either does (#1057). A skill that is not there, or states none, is no claim; one that is
// there and cannot be read is said in the debug log and judged by the question alone.
const newerContract = async ($: EngineInterface, carried: unknown): Promise<number | undefined> => {
  if (typeof carried === 'number' && Number.isInteger(carried) && carried > CONTRACT) return carried
  const home = (await $.env.get('HOME')) ?? ''
  if (!home) return undefined
  const path = `${home}/.claude/skills/${SKILL}/SKILL.md`
  try {
    if (!(await $.fs.exists(path))) return undefined
    const stated = contractOf(String(await $.fs.read(path)))
    return stated !== undefined && stated > CONTRACT ? stated : undefined
  } catch (err) {
    $.ui.log(`design-round-guard: the ${SKILL} skill could not be read for its contract: ${message(err)}`, { to: 'debug' })
    return undefined
  }
}

type AskInput = { questions?: { question?: unknown }[]; answers?: unknown; metadata?: { source?: unknown; issue?: unknown; call?: unknown; path?: unknown; contract?: unknown; onScreen?: unknown }; agentId?: string }
type AskResult = { answers?: Record<string, unknown>; questions?: { question?: unknown }[]; afkTimeoutMs?: unknown }

export const register: Register = on => {
  // The guard's own noun (#2261): the bottom of designRound.answered, a no-op every mod reading what
  // the guard recorded hooks on its way down, as mod-kit's modkit.login is (#1205).
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    return { ...built, designRound: { answered: async () => undefined } }
  })

  // A subagent's call, judged where its loop is known: refused like the main session's, and told to
  // stop and report rather than ask Dan. One it lets through is not judged again beneath.
  on('tool.call', async ($, e, next) => {
    if (e.agentId === undefined || e.tool === 'AskUserQuestion') return next(e)
    const raw = e as unknown as Record<string, unknown>
    const id = String(raw.tool_use_id ?? '')
    const input = toolArgs(raw)
    // This call's one second ask of mod-kit (#3673), for its judgement and the look after it ran.
    const asks = secondAsk()
    const v = await judge($, asks, e.tool, input, id)
    // An empty id names no call to wait under: refused as a check with no id is (lessons review of #991).
    if (!('pass' in v)) return { deny: id ? await refuse($, v, { id, tool: e.tool, agent: true, called: await keyOf($, e.tool, input) }) : previewed(v) }
    // An empty id names no one call, so it is never marked: any other call carrying it would skip its
    // judgement (lessons review of #991). Such a call is judged again beneath, the same way.
    if (!id) return next(e)
    fromAgent.add(id)
    let r: Awaited<ReturnType<typeof next>>
    try {
      r = await next(e)
    } finally {
      fromAgent.delete(id)
    }
    // A shell write that may have made a mod's .ts hook file draw, judged by what it left (#1296).
    if (!v.watch) return r
    try {
      return await afterShell($, asks, r, v.watch, { id, tool: e.tool, agent: true, input })
    } catch (err) {
      return r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), shellUnchecked(message(err))] }
    }
  // A failure after the call was passed on (most often Claude Code replacing its hooks worker while a
  // long command ran) replays what the call settled to, outside neverThrows: it already ran, so a
  // refusal saying it was stopped would be untrue and could have Claude run it twice (#2726, #2039).
  // One before is answered as the hook would answer it where that needs no reading (caughtCall).
    // This hook judges a subagent's call alone, never its question, and is the first asked when any
    // tool.call hook here fails (hold.ts), so any other call is left to the catches below (#3655).
  }).catch(($, e, next) => cutCall('the design round guard', e, next, { mine: () => e.agentId !== undefined && e.tool !== 'AskUserQuestion', work: () => caughtCall(e, toolArgs(e as unknown as Record<string, unknown>), message(next.error), () => next(e)), held: () => ({ deny: HELD }), last: { deny: HELD } }))

  // The main session's shell call, around the tool.check judgement beneath: one that passed with mod
  // .ts hook files to read again (watching) is judged by what it left once it ran (#1296). The check
  // having run, a failure here never says the call was stopped: it ran.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    if (e.agentId !== undefined) return next(e)
    const id = String((e as unknown as Record<string, unknown>).tool_use_id ?? '')
    let r: Awaited<ReturnType<typeof next>>
    let watched: { watch: Watched[]; asks: SecondAsk } | undefined
    try {
      r = await next(e)
    } finally {
      watched = id ? watching.get(id) : undefined
      if (id) watching.delete(id)
    }
    if (!watched) return r
    try {
      return await afterShell($, watched.asks, r, watched.watch, { id, tool: e.tool, agent: false, input: toolArgs(e as unknown as Record<string, unknown>) })
    } catch (err) {
      return r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), shellUnchecked(message(err))] }
    }
    // #3655: this hook judges what the command CHANGED, after it ran. Cut there, the result is
    // replayed with the note a look that failed gives, since the files went unjudged; cut before the
    // command ran, the call is refused. The hook is registered for Bash alone, and a catch is asked
    // only about calls its hook's tool filter matches (hold.ts), so a question whose hook failed
    // never reaches this catch. `mine` says the same inside the catch, a second hold on the same
    // line should the filter ever change: a question would be left to its own catch, with no shell note.
    // The note names the failure by its kind only (cutWhy), never its own words, which can quote
    // the input the look could not read (the lessons review of this change).
  }).catch(($, e, next) => cutCall('the design round guard', e, next, {
    mine: () => e.tool === 'Bash',
    after: async () => {
      const r = await next(e)
      return r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), shellUnchecked(cutWhy(next.error))] }
    },
  }))

  // The main session's call, judged beneath every mod's tool.call hook. A call that passes goes on
  // untouched; one that is refused goes to the settings hooks first, so a call one of them refuses is
  // refused in its words and never turned into a question for Dan.
  on('tool.check', async ($, e, next) => {
    if (e.tool_use_id !== undefined && fromAgent.has(e.tool_use_id)) return next(e)
    const input = (e.input ?? {}) as Record<string, unknown>
    // This call's one second ask of mod-kit (#3673), kept with what is watched for the look after it ran.
    const asks = secondAsk()
    const v = await judge($, asks, e.tool, input, e.tool_use_id ?? '')
    if ('pass' in v) {
      const decided = await next(e)
      // Read again once it ran, by the tool.call hook around this one (#1296): only a call the checks
      // beneath let run, and never more than WATCH_MAX at once, since a check asked with an id that
      // no call follows ($.tool.check) is never taken (lessons review).
      if (v.watch && e.tool_use_id && decided.decision !== 'deny') {
        watching.set(e.tool_use_id, { watch: v.watch, asks })
        while (watching.size > WATCH_MAX) watching.delete(watching.keys().next().value as string)
      }
      return decided
    }
    const decided = await next(e)
    if (decided.decision === 'deny') return decided
    // A check asked with no call id ($.tool.check) runs nothing: it is answered as the call would be,
    // with no card drawn and nothing left waiting on Dan (lessons review of #991).
    if (!e.tool_use_id) return { decision: 'deny', reason: previewed(v) }
    return { decision: 'deny', reason: await refuse($, v, { id: e.tool_use_id, tool: e.tool, agent: false, called: await keyOf($, e.tool, input) }) }
  // A call passing by its shape is answered as above, by the verdicts beneath (#2726); every other is
  // refused, `next` there running nothing whether or not the hook had read it.
  }).catch(($, e, next) => cutCheck('the design round guard', next, { work: () => caughtCheck(e.tool, (e.input ?? {}) as Record<string, unknown>, message(next.error), () => next(e)), held: () => ({ decision: 'deny' as const, reason: HELD }), last: { decision: 'deny' as const, reason: HELD } }))

  // Dan's two questions, asked in Claude Code's own dialog. The guard words each question and its
  // answers, and reads his choice from the dialog's own result, the one place it comes from him.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const ask = e as unknown as AskInput
    const source = ask.metadata?.source
    // Read by the one rule picker manners reads too, before it writes an answer onto an issue (#2253).
    if (!guardAsks(source)) return next(e)
    const isSkip = source.startsWith(`${SKIP_SOURCE}:`)

    // What a session is told to do about a picker the shared check refuses (#3321): the guard words
    // each question, so only what the session itself sent can be reworded, and a name the guard
    // shows that is itself at fault cannot be asked about at all, which is said and never hidden (L111).
    const NAMED = "Where what is at fault is a name the guard shows (a file's or an issue's), this question cannot be asked as it stands: tell Dan in one line what is held and why."
    const SKIP_YOURS = `The guard words this question, and the part of it that is yours is metadata "onScreen": say there what changes on screen in plain words without what is at fault, and send no field beside the questions that holds it. ${NAMED}`
    const SETTLED_YOURS = `The guard words this question and its answers, so send it with no field beside the questions that holds what is at fault. ${NAMED}`
    // Asked of Dan with the guard's own question and answers; his choice read back, or why there is none.
    // He decides on the words he reads (#3321), so the call is first judged as the dialog will get
    // it, the guard's own question, header and answers in place and every field sent beside them,
    // by the one check of text a person approves in a picker (mod-kit's hooks/shown.ts): a call
    // holding what he cannot see, markup a surface hides, or more than the dialog shows whole is
    // refused before he is asked, and nothing is recorded. `yours` says which part of the question
    // the session wrote and can reword.
    const asked = async (worded: string, options: { label: string; description: string }[], yours: string, names: readonly string[] = []): Promise<{ r: Awaited<ReturnType<typeof next>>; chosen?: string; none?: string }> => {
      // Asked as labeled lines where a part of it was set in columns (#4512), which is the text
      // the check below judges and the one his answer comes back under. `names` are the files the
      // question shows, kept exactly as they are, so a run of spaces in one is never closed up.
      const question = drawnQuestion(worded, names)
      const sent = { ...e, questions: [{ question, header: HEADER, options, multiSelect: false }] } as typeof e
      const unread = askFault(sent as unknown as Record<string, unknown>, names)
      if (unread !== undefined)
        return {
          r: { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. He decides on the words he can read whole, so nothing was asked and nothing is recorded. ${yours} Then ask again, with the same metadata.` } as Awaited<ReturnType<typeof next>>,
          none: '',
        }
      const r = await next(sent)
      if (r.deny !== undefined || r.isError) return { r, none: '' }
      const out = (r.result ?? {}) as AskResult
      const shown = typeof out.questions?.[0]?.question === 'string' ? (out.questions[0].question as string) : question
      if (out.afkTimeoutMs !== undefined) return { r, none: 'Dan did not answer: the dialog closed by itself while he was away, so nothing is recorded. Ask him again when he is back.' }
      const chosen = out.answers?.[shown] ?? out.answers?.[question]
      if (typeof chosen !== 'string' || !chosen.trim()) return { r, none: 'Dan gave no answer, so nothing is recorded. Ask him again, or leave it.' }
      return { r, chosen }
    }
    // Said once his answer is written down in full for the issue (Skip them, Settled), and never
    // otherwise (#2261), so never for a one call Not a look change pass, for any mod reading
    // what the guard recorded: picker manners checks the question off on its issue only then. Said
    // after the write, so it changes nothing the guard decides. A mod listening says its own failures
    // (picker manners logs whatever its issue write meets), and the engine skips a listener that
    // throws. The call itself failing is caught here and written to the guard's log (#2288), so his
    // answer, recorded all the same, is never told to Claude as unread, and the failure is not silent.
    const recorded = (question: string, answer: string, options: { label: string }[]) =>
      $.designRound.answered({ call: String(e.tool_use_id ?? ''), question, answer, options: options.map(o => o.label) }).catch(async err => {
        try {
          await $.ui.log(`design-round-guard: the answer is recorded, but announcing it to the mods that read it failed: ${message(err)}`, { to: 'debug' })
        } catch {
          // Nowhere left to say it; the answer itself is recorded all the same.
        }
      })
    // What Claude is told beside Dan's answer, in the dialog's own result; a refusal carries none.
    const say = (r: Awaited<ReturnType<typeof next>>, text: string) => (r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), text] })
    // Dan's answer kept for each subject, one at a time: what was kept, and, when a write failed,
    // what was not and why, so a branch naming two issues is never told neither was kept when one
    // was (lessons review of #991).
    const record = async (subjects: readonly DesignRoundSubject[], kind: DesignRoundRecord['kind']): Promise<{ done: DesignRoundSubject[]; left: DesignRoundSubject[]; why?: string }> => {
      const done: DesignRoundSubject[] = []
      try {
        const now = await $.clock.now()
        for (const s of subjects) {
          // A skip on a builder's starting branch is kept under its worktree too, first, so a subject
          // is said as recorded only once both are (#1740).
          if (kind === 'skipped' && s.carryTo !== undefined) await $.store.set(s.carryTo, { kind, at: now, label: s.label, reading: ISSUE_READING } satisfies DesignRoundRecord)
          await $.store.set(s.key, { kind, at: now, label: s.label, reading: ISSUE_READING } satisfies DesignRoundRecord)
          done.push(s)
        }
        return { done, left: [] }
      } catch (err) {
        return { done, left: subjects.filter(s => !done.includes(s)), why: message(err) }
      }
    }
    // What Claude is told when a write failed: what was recorded, if anything, and what stays blocked.
    const partly = (answer: string, kept: { done: DesignRoundSubject[]; left: DesignRoundSubject[]; why?: string }) => {
      const left = listed(kept.left.map(x => x.label))
      const head = kept.done.length
        ? `Dan answered ${answer}; it was recorded for ${listed(kept.done.map(x => x.label))}, but not for ${left} (${kept.why})`
        : `Dan answered ${answer}, but it could not be recorded (${kept.why})`
      return `${head}, so edits that change the look on ${left} stay blocked. Tell him, and ask again.`
    }

    // Dan typed an answer to the skip question instead of choosing one (#1138): nothing is recorded, and mod-kit's one
    // wording (#1145) tells him so in a toast and tells Claude to say so and ask again. A mod-kit that
    // cannot (one loaded before it had the member) is said, so Claude knows Dan was not told.
    const typed = async (r: Awaited<ReturnType<typeof next>>, chosen: string, parts: { still: string; again: string }) => {
      try {
        return say(r, await $.modkit.typedAnswer({ guard: GUARD, typed: chosen, ...parts }))
      } catch (err) {
        return say(r, `Dan typed "${chosen}" instead of choosing, so nothing is recorded, and ${parts.still}; mod-kit could not tell him so (${message(err)}). Tell him that in one line, answer what he said, then ${parts.again}.`)
      }
    }

    // What Claude is told to do with a refused call once Dan's answer lets it through.
    const again = (w: DesignRoundPending) =>
      w.agent ? 'The refused change was a subagent\'s: tell that agent, or a new one, to make it again, unchanged.' : `Send the ${w.tool} call to ${listed(w.files)} again now, unchanged.`

    const decide = async () => {
      if (e.agentId !== undefined) return { deny: 'Only the main session asks Dan about design rounds. Stop and report to the main session that this waits on him.' }
      // Steps newer than this guard (#1057): the version the question carries, or the skill on disk
      // states, past CONTRACT. Read before anything is asked or recorded, so Dan is never asked a
      // question whose answer this guard would misread.
      const carried = ask.metadata?.contract
      // A contract given in any other form is refused by name, never read as no claim (lessons review of #1057).
      if (carried !== undefined && !(typeof carried === 'number' && Number.isInteger(carried) && carried > 0))
        return { deny: `${JSON.stringify(carried)} is not a contract version: give metadata "contract" as the whole number the design rounds steps state, or leave it out.` }
      const newer = await newerContract($, carried)
      if (newer !== undefined) return { deny: predates(newer) }
      const questions = Array.isArray(ask.questions) ? ask.questions : []

      if (isSkip) {
        const id = source.slice(SKIP_SOURCE.length + 1)
        const waiting = await waitingOf($, id)
        if (!waiting) return { deny: `No look changing edit is waiting under ${id}: it was answered already, or the session ended. Make the edit again, and you will be told how to ask.` }
        if (questions.length !== 1) return { deny: 'Ask Dan one question: "Skip design rounds for this issue?".' }
        if (ask.answers !== undefined && (typeof ask.answers !== 'object' || ask.answers === null || Object.keys(ask.answers).length > 0))
          return { deny: 'Ask Dan without answers already filled in: only his choice in the dialog decides this.' }
        // What changes on screen, in the session's plain words, leads the question; without it nothing
        // is asked, never the file path in its place (#1138).
        const problem = onScreenProblem(ask.metadata?.onScreen, waiting.files)
        if (problem !== undefined) return { deny: problem }
        const onScreen = String(ask.metadata?.onScreen).trim()
        // The issue a refused builder works on (#1904), read in place of its worktree-agent branch;
        // one that is no whole number is refused by name before anything is asked.
        const badIssue = skipIssueProblem(ask.metadata?.issue)
        if (badIssue !== undefined) return { deny: badIssue }
        const issue = typeof ask.metadata?.issue === 'number' ? ask.metadata.issue : undefined
        // Only what still has no answer of his is asked about and recorded: a subject he has since
        // settled keeps its settlement, never overwritten by a skip (lessons review of #991).
        // What the refused call waits on, as the settled question naming it reads it (#1046). Only
        // the label is changed by a named issue: the key, and the worktree a skip is also kept under,
        // stay the branch's, so no other checkout reads his answer (#1306, #1740).
        const open: DesignRoundSubject[] = []
        for (const x of waitsOn(waiting)) if (!(await answerOf($, x))) open.push(namedByIssue(x, issue))
        if (!open.length) {
          await update($, pendingRef, p => (p ?? []).filter(x => x.id !== id))
          return { deny: `Nothing to ask: ${listed(waiting.subjects.map(x => x.label))} already has his answer, so the edit goes through. Make it again.` }
        }
        const s = listed(open.map(x => x.label))
        const options = skipOptions(open)
        const { r, chosen, none } = await asked(skipQuestion(onScreen, waiting.files, open), options, SKIP_YOURS, waiting.files)
        if (chosen === undefined) return none ? say(r, none) : r
        // The call stays waiting until his Skip them is recorded, so an answer in his own words, a
        // Run /design-rounds he changes his mind on, or a record that failed can be asked about again
        // (lessons review of #991).
        if (chosen === SKIP_NO) return say(r, `Dan answered ${SKIP_NO}: start /design-rounds now, and ask its closing question with metadata {"source": "${SETTLED_SOURCE}", "call": "${id}"}. Nothing that changes the look is edited on ${s} until he answers ${SETTLED_YES} to it. ${ROUND_FILES}`)
        if (chosen === NOT_LOOK) {
          // His word that this one call does not change the look, kept with why (#1010, #2845): the same
          // call sent again goes through, and nothing is recorded for the issue.
          try {
            const pass: DesignRoundPass = { kind: 'not-look', at: await $.clock.now(), tool: waiting.tool, files: waiting.files, subjects: open.map(x => x.label), why: notLookWhy(waiting.files), onScreen, call: waiting.call }
            await $.store.set(passKey(waiting.key), pass)
          } catch (err) {
            return say(r, `Dan answered ${NOT_LOOK}, but it could not be recorded (${message(err)}), so the edit to ${listed(waiting.files)} stays blocked. Tell him, and ask again.`)
          }
          // Not said as recorded (lessons review of PR #2274): nothing is kept for the issue, whose
          // next look changing edit is asked about again, so its question stays open there.
          await update($, pendingRef, p => (p ?? []).filter(x => x.id !== id))
          return say(r, `Dan answered ${NOT_LOOK}: this one edit to ${listed(waiting.files)} goes ahead, recorded as his word that it does not change the look. ${again(waiting)} Any other edit that changes the look on ${s} is still held.`)
        }
        if (chosen !== SKIP_YES) return typed(r, chosen, skipTyped(waiting.files, open))
        const kept = await record(open, 'skipped')
        if (kept.why !== undefined) return say(r, partly(SKIP_YES, kept))
        await update($, pendingRef, p => (p ?? []).filter(x => x.id !== id))
        await recorded(skipQuestion(onScreen, waiting.files, open), SKIP_YES, options)
        return say(r, `Dan answered ${SKIP_YES}: edits that change the look go ahead on ${s} without a design round, until the next issue. ${again(waiting)}`)
      }

      // The design rounds skill's closing question: settled for the project of the refused call it
      // names, of the refused calls waiting, or of the path it names, and for the issue it names
      // there, which Dan reads in it. Never for the session's own folder (#1010).
      const named = ask.metadata?.issue
      if (named !== undefined && !(typeof named === 'number' && Number.isInteger(named) && named > 0)) return { deny: `"${String(named)}" is not an issue number: give metadata "issue" as a number, or leave it out to settle the design for its branch's issue.` }
      if (questions.length !== 1) return { deny: 'Ask Dan one question: "Is this design settled?".' }
      if (ask.answers !== undefined && (typeof ask.answers !== 'object' || ask.answers === null || Object.keys(ask.answers).length > 0))
        return { deny: 'Ask Dan without answers already filled in: only his choice in the dialog decides this.' }
      const found = await settledFor($, secondAsk(), typeof named === 'number' ? named : undefined, ask.metadata?.call, ask.metadata?.path)
      if ('deny' in found) return { deny: found.deny }
      const { subjects, from } = found
      const s = listed(subjects.map(x => x.label))
      const options = settledOptions(subjects)
      const { r, chosen, none } = await asked(settledQuestion(subjects), options, SETTLED_YOURS)
      if (chosen === undefined) return none ? say(r, none) : r
      if (chosen === SETTLED_NO) return say(r, `Dan answered ${SETTLED_NO}: ${settledNotYet}`)
      // A typed answer counts as Not yet, and is the next round's feedback (#1336).
      if (chosen !== SETTLED_YES) return say(r, settledTypedSaid(chosen))
      const kept = await record(subjects, 'settled')
      if (kept.why !== undefined) return say(r, partly(SETTLED_YES, kept))
      // Each refused call his answer covers in full can be sent again. It stays on the waiting list,
      // where a skip question about it is told it already has his answer.
      const done = new Set(kept.done.map(x => x.key))
      const resend = from.filter(w => w.subjects.every(y => done.has(y.key))).map(again)
      await recorded(settledQuestion(subjects), SETTLED_YES, options)
      return say(r, `Dan answered ${SETTLED_YES}: the design is recorded as settled for ${s}, and edits that change the look go ahead there. Now write the settled design file the design rounds skill describes.${resend.length ? ` ${resend.join(' ')}` : ''}`)
    }
    try {
      return await decide()
    } catch (err) {
      return { deny: `The design round guard could not read Dan's answer (${message(err)}), so nothing is recorded. Ask him again.` }
    }
  }).catch(($, e, next) => cutCall('the design round guard', e, next))

  // Dropped at session end, a /clear included: a refused call waits on Dan only in its own session.
  on('session.end', async ($, e, next) => {
    await $.state.set(pendingRef, [])
    return next(e)
  })
}
