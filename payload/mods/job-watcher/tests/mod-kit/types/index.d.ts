export type ModKitBlocked = {
  /** The blocked call's tool_use_id, from the tool.call input. */
  toolUseId: string
  /** The guard's name as Dan reads it, e.g. "Secret guard". */
  guard: string
  /** What was blocked, one plain sentence. */
  reason: string
  /** The safe way instead, drawn dim; optional. */
  safeWay?: string
  /** Something the guard could not do, drawn dim under the safe way; optional. */
  note?: string
}

/** A run of text on a card, in the terminal's own colours: `color` is a theme key ('success' green, 'warning' amber) or a raw colour. */
export type ModKitRun = { text: string; color?: string; bold?: boolean; dim?: boolean }

/**
 * A tool result drawn as the boxed card (#663), the blocked card's shape: a rounded grey border,
 * the title in bold, then each line. Plain data, since only plain data crosses between mods.
 */
export type ModKitCard = {
  /** The tool_use_id of the result row it is drawn for, from the tool.call input. */
  toolUseId: string
  /** One or more runs, drawn as one bold line, so a leading state word can carry its colour ("Live:" green). */
  title: ModKitRun[]
  /**
   * The border's colour, a theme key or a colour name; grey when absent, as every card but one is.
   * Named only for the Goal accomplished box (#1563), which Dan asked to see green (2026-10-23).
   */
  border?: string
  /** The lines under the title, each one or more runs; a long line wraps. */
  lines: ModKitRun[][]
  /**
   * The guard whose refusal this card is. Set by `blocked` alone, and `card` refuses a card that
   * carries it: a mod reading the card kept for a call takes it as that guard's word that the call
   * was stopped before it ran (#3811).
   */
  blockedBy?: string
}

/**
 * Called from another mod, each method answers asynchronously: await it.
 *
 * mod-kit also tries every mod's refused `$.session.send` once more, through its session.send hook
 * rather than a method here, so the message still arrives as the sending mod's (#688). A mod sends
 * once and reports `reason` when `isDelivered` is false: that is the second refusal, its reason
 * trimmed and without a full stop of its own. A send that throws is not tried again, since it may
 * have landed, and is answered as not delivered with the error's message. Claude's own SendMessage
 * is left as it is. No mod keeps its own retry (tools/check-mod-shared-parts.sh).
 */
export type ModKit = {
  /** Records that a guard blocked this call, so its result row is drawn as the grey card (one use of `card`). */
  blocked: (input: ModKitBlocked) => Promise<void>
  /**
   * Draws this tool call's result row as the boxed card, in place of the tool's own text result,
   * which the model still reads. Only mod-kit draws a result row (tools/check-mod-shared-parts.sh),
   * so a mod's own tool shows its card through this. Rejects a card with no tool use id, no title,
   * or a line or run that is not plain data of the right shape, and one carrying `blockedBy`, which
   * only `blocked` sets. Kept for the session in mod-kit's $.state, so a reload of mod-kit still
   * draws the row as its card (#2512); rejects when the session cannot keep it, and the row is then
   * the tool's text result.
   */
  card: (input: ModKitCard) => Promise<void>
  /**
   * The simple commands a Bash call would run, each as its words with quotes removed: heredoc
   * bodies dropped, assignments, the reserved words leading a command (then, do, else, `{`, `!`) and
   * sudo, env, timeout, nice, xargs, rtk and its proxy (#2983) and the like looked past, each runner by its own options, a
   * shell's -c read as the commands it runs (alone or in a cluster, `bash -lc`, `zsh -ec`, `sh -ce`,
   * for sh, bash, zsh, dash and ksh), and so is a shell's script fed on standard input (a heredoc, a
   * here-string, or what echo, printf or cat pipes in, #712), env -S's string split into the command
   * it runs, what a find -exec runs read after the find as a command of its own (#730), a subshell's
   * parentheses each a command of their own (`['(']`, `[')']`), while one inside a word (`$(`, `<(`)
   * stays part of it, a case's `case WORD in` and `esac` each a command, its patterns none, and an
   * input redirect (`<file`, `<<EOF`, `<<<text`) a word of its own however it is spaced. The
   * commands each command substitution runs (`$(...)` or backticks, on the command line, in an
   * unquoted heredoc's body or in a shell's own script, nested ones too) come before the command
   * they sit in (#974); one in single quotes, `$'...'`, a comment or a quoted heredoc body is text.
   * So do the commands a process substitution runs (`<(...)`, `>(...)`, #975), never one in double
   * quotes or a heredoc body. The one reader every mod uses (L613).
   */
  commands: (input: { command: string }) => Promise<string[][]>
  /**
   * The files a Bash call would change, read from the same commands `pipeline` gives, with `cwd`
   * the folder it runs in and `home` the home folder. `files`, the files it puts content into:
   * redirects (`>& file` too), tee, cp, mv, ln, install, rsync and ditto's destinations (a copy into
   * a folder lands under each source's name), sed, perl, ruby and gawk editing in place (every file,
   * marked `edits`), dd's of=, find's -fprint, and curl and wget's files (an output file, a file
   * saved under the address's own name by `curl -O` or a plain `wget`, into `--output-dir` or `-P`,
   * and curl's cookie jar, dumped headers and trace, wget's log; `wget --spider` saves none), each
   * relative path resolved after any cd before it, a cd in a subshell ending with it, and a variable
   * the command set before it (`F=path; ... "$F"`, `export F=path`) read as its value where the
   * reader can be sure of it (#743), an unquoted one split into words where the shell the call runs
   * in splits it (#1834: bash does, zsh does not; the shell found from CLAUDE_CODE_SHELL or SHELL,
   * and for a script a shell is given, that shell). `changes`, the other changes it makes to files (#712): removed
   * (rm, unlink, rmdir, a mv's source, find -delete, shred -u), stamped (touch), emptied (truncate,
   * shred), made (mkdir) or changed in mode (chmod, chown, chgrp), `tree` when the whole folder is
   * reached (rm -r, -R, a mv's source, find -delete). And `unnamed`, the writes its words do not
   * name: a patch (git apply, git am, patch), a program the reader's judge finds writes files, runs a
   * process or cannot be read (inline or fed on standard input, for every interpreter however it is
   * versioned), a script fed on standard input from a file (the file in `inputs`) or from something
   * that cannot be read, a command xargs gives its files to, a download the server names (`curl -J`,
   * `wget --content-disposition`), a recursive wget, or one of the addresses in a file (`wget -i`,
   * the file in `inputs`), or since #3323 an archive unpacked (`tar -x`, `unzip`, `cpio -i`: the
   * folder it unpacks into in `into` and `folder`, each member it names in `files`). The one reader
   * of what a command changes (L613); a script file named as an operand is not guessed at, and each
   * argument it is handed is given apart, in `runs` (#1586). So, since #3323, is each word spelling a
   * path that a program on none of the reader's lists is handed, its run marked `unknown`: such a
   * program is read as a writer unless it is one of the programs Dan signed off as only reading
   * (`READ_ONLY` in hooks/writes.ts; docs/mods-design.md, "The programs that only read").
   */
  writes: (input: { command: string; cwd: string; home: string }) => Promise<ModKitWrites>
  /**
   * One command's words read as git: its subcommand after git's global options, and -C's folder.
   * Undefined when not git. Since #3337 also the repository and the working folder the command
   * names apart from that folder (`gitDir`, `workTree`), from its options and, where `env` is given
   * (the `env` `pipeline` gives the command), from GIT_DIR and GIT_WORK_TREE. A reader that places a
   * git command by `dir` alone reads one naming either as being about the wrong repository. Since
   * #3398 also the folder more than one -C leads to (`chained`), where that is not what `dir` says.
   */
  git: (input: { words: string[]; env?: readonly string[] }) => Promise<ModKitGit | undefined>
  /**
   * One command's words read as gh reads them (#961, the reader moved here from scope-modes): its
   * subcommand and action past gh's global flags, each flag with its value as pflag reads it
   * (`--flag=value`, `-XDELETE`, `-Rowner/x`, a cluster such as `-sd`, the value flags known per
   * subcommand and action), its positionals, the repository it names itself (`named`), and for
   * `gh api` what it sends and where (`api`). Undefined when the first word is not gh. Ask it once
   * per command, as `git` is, beside the commands `pipeline` gives.
   */
  gh: (input: { words: string[] }) => Promise<ModKitGh | undefined>
  /**
   * The `gh pr merge` one command `pipeline` gave runs through the merge helper
   * (merge-when-ready.sh), the words after it read as `gh` reads them; undefined when the command
   * runs no helper (#1251: found here alone, never by a mod's own match on the name). Only a
   * command that RUNS it counts: its file as the program, or as the script a shell, `source` or `.`
   * runs (Dan, 2026-10-16); one that reads or names the file (cat, grep, an editor) does not. One
   * that may run it but cannot be read for certain (a program or script that is a variable or a
   * substitution, a shell fed what cannot be read, xargs, eval of a variable, inline code running a
   * process that names it) is `unreadable`, its repository null. Ask it once per command, as `gh` is.
   * A merge the command's own words do not run is given here too (#3036), since `gh` reads those
   * words as no gh command: the `gh pr merge` in eval's text, read as gh reads it, and one behind
   * ssh or in an alias being set (`alias g=gh` included, which later words finish), `unreadable`
   * with a null repository. `builtin` before eval, alias, source or `.` is looked past.
   */
  mergeHelper: (command: ModKitCommand) => Promise<ModKitGh | undefined>
  /**
   * The goal a session has set with Claude Code's own /goal, read from the transcript at this path
   * (#1252, moved here from scope-modes so sleep mode and the goal tracker read it one way): the
   * newest goal_status record decides, so a goal met with no /goal clear is none. `set` with its
   * condition, `none`, or `unreadable` with why (no transcript, a read that failed), never none.
   * A `none` whose newest goal was cleared as met by its own check, rather than ended any other
   * way, carries `met` (#1563): its condition, the check's reason, and the record's id, which tells
   * one met goal from the next.
   */
  goal: (input: { transcript: string }) => Promise<ModKitGoal>
  /**
   * A repository as gh reads one (-R, GH_REPO, a `gh repo` positional), as owner/name in lower
   * case; null when it is none (another host, more or less than owner and name). Here owner/name
   * alone IS a repository, where to git it is a local path, so a git remote is read by `repo`,
   * never this (#961). The one reading `gh`'s `named` uses.
   */
  ghRepo: (input: { spelling: string }) => Promise<string | null>
  /**
   * The repository a github.com link names (a pull request's, an issue's, a file's, its own page),
   * as owner/name the link spells it, its case kept; null for anything else (#961).
   */
  linkRepo: (input: { link: string }) => Promise<string | null>
  /**
   * The same commands as `commands`, each with `pipedFrom`, the words of the command whose output
   * a `|` (or `|&`) feeds into it, absent when nothing does. `;`, `&&`, `||`, `&` and a new line
   * link no two commands, and every command in a subshell, an if, while, until, for, case or `{ }`
   * group, or a shell's script, reads what feeds it; a piped group's output arrives as its closing
   * word (`)`, `}`, `done`, `fi`, `esac`). Only the reader can see which separator stood outside the
   * quotes, so no mod works it out from the list (#724).
   *
   * Each command a shell or interpreter runs also carries what it runs (#712): `program`, the text
   * of its inline code or of what its standard input gives it (`stdin`), or why that cannot be read
   * (`unreadable`: fed by what curl pipes into it, a heredoc with no body, a group's output, or the
   * rest of a script the shell reads); `script`, the file it runs instead, named as its operand or
   * fed on standard input (`cat x.scpt | osascript`); `language`, the language of either; and
   * `verdict`, what the program can do, judged per language (writes files, runs a process, or builds
   * code at run time and cannot be read), absent when it only reads. `xargs` marks a command xargs
   * runs, whose operands come from its input (#730); `found`, on a command a find -exec runs, the
   * folders find starts from, which its `{}` is written as and which stand for everything under
   * them (#760).
   *
   * Each command also carries `heredocs`, the body of every heredoc that feeds it, absent when none
   * does (#698), for a reader that judges what a heredoc feeds (`python3 - <<'EOF'`, `bash <<'EOF'`),
   * which `commands` drops: `word` is the place of its `<<` word in `words`, and `<<-` takes the
   * leading tabs off the body. `quoted` says whether any of its delimiter was quoted or escaped
   * (`<<'EOF'`, `<<"EOF"`, `<<\EOF`), which stops the shell expanding `$` and backticks in the body,
   * so the body is exactly the text the command reads (#831). `fd` names the descriptor a heredoc feeds when it is not standard
   * input (`3<<EOF`), absent when it is; `replaced` marks one on standard input that a later
   * redirect there (`< file`, `<<<`, another heredoc) replaces, so it is not what the command reads. A heredoc inside a word (`"$(cat <<'EOF' ... )"`) feeds no command
   * here, and one that never ends has no body (its lines are read as commands).
   *
   * `substitution` marks a command a command substitution runs (#974), given before the command it
   * sits in, so a guard can tell it from one on the command line where that matters.
   *
   * `asWritten` marks a command whose program text the shell left exactly as written (#1171): on
   * standard input from a quoted heredoc that no later redirect replaces, or holding no `$` or
   * backtick, and never one a substitution runs. Only there may a guard read the text as the
   * interpreter does; the reader's own `targets` and `code` (writes) are given by the same answer,
   * so no mod works it out from `heredocs` itself.
   *
   * Given `cwd`, the folder the call starts in, and `home`, each command also carries `folder`
   * (#2000): the absolute folder it runs in, where a cd or pushd before it leaves the shell, read as
   * `writes` reads one (relative and home folders, a variable the command set, a subshell's cd ending
   * with it), or null where that cannot be followed (a variable it did not set, cd -, a popd). A mod
   * asking about what a command acts on in its folder asks this, never the session's folder (L237).
   *
   * Given `assignments: true`, a command that only sets a value (`T=x;`, `A=1 B=2`) is given too
   * (#3093), in its place, as a command whose words are its assignments. It runs nothing, so it is
   * otherwise left out, and a guard that must know every value a line sets before a script it runs
   * asks for it. A copy of mod-kit loaded before #3093 takes no such option and leaves them out
   * without saying so, as it gives no `env` and no `behind`, so a guard relying on any of the three
   * first asks about a line it knows the answer for (`A=1; B=2 env true`).
   *
   * Given `follow: true`, each command carries `followed` (#3398): what a word that is one variable
   * alone holds, where the call's own text makes that certain. A copy of mod-kit loaded before
   * #3398 takes no such option and gives none, which reads as nothing followed.
   */
  pipeline: (input: { command: string; cwd?: string; home?: string; assignments?: boolean; follow?: boolean }) => Promise<ModKitCommand[]>
  /**
   * Where a python program holds text rather than code (#1171): each comment after its `#`, and
   * each string literal between its quotes, `formatted` for an f-string or a t-string, whose braces
   * hold code; `from` and `to` index `code`. Read as python reads it: a backslash keeps a string
   * open (in a raw string too), one with a single quote ends at its line, one never closed runs to
   * the end. The one scanner of python's strings and comments, so no mod scans them itself
   * (tools/check-mod-shared-parts.sh); what a span means to a guard is the guard's own rule.
   */
  pythonText: (input: { code: string }) => Promise<ModKitPythonText[]>
  /**
   * A /login in this session (#1205), raised by mod-kit and taken in by any mod's hook on this event:
   * `on('modkit.login', async ($, e, next) => (await follow(e.account), next(e)))`. `account` is the
   * login file's account as it reads after the command: its fields, `{}` for no claude.ai login,
   * null for a file that could not be read. Raised once the command is done, and again when the file
   * changes within the half minute after it. Raised too when a login made elsewhere (another
   * session's /login, the account room's Switch) moves this session (#1235): Claude Code keeps one
   * credential per Mac, so the login file is read again at each prompt and each re-read of the
   * context, and a login other than the one the session is known to be on (the one it started on,
   * or the last one raised and taken) is raised; a file that cannot be read then raises nothing.
   */
  login: (input: ModKitLogin) => Promise<void>
  /**
   * This session's account as the login file names it now, the one reader of that file every mod
   * uses (#1205): its fields, `{}` for no claude.ai login, null for a file that could not be read.
   * Read it at a session's start; after that `modkit.login` says when the session's account changed,
   * so a mod never reads the file again for itself.
   */
  account: () => Promise<ModKitAccount | null>
  /**
   * The git working tree an absolute path sits in: the nearest folder at or above it holding a
   * `.git` entry (a folder, or the file a linked worktree has), found on the disk, never by running
   * git, at most 64 folders up; null when there is none. Rejects a path that is not absolute, a
   * look the disk cannot answer, and a path deeper than the 64 looks reach, rather than answering
   * null. The one reading every mod uses (L613).
   */
  workingTree: (input: { path: string }) => Promise<string | null>
  /**
   * A repository read from what `$.session.repo()` gives (`root`, the main working tree, which it
   * is even for a session in a linked worktree (#996), and `remote`, the origin's address), or
   * from a remote's address alone (#951). Two answers, since
   * they are two questions: `github`, the GitHub repository as owner/name in the case written, null
   * for another host, a local path (owner/name alone is one to git) or no remote; and `name`, what
   * the repository is called, the origin's last part on any host, else the checkout folder's name,
   * a worktree under `.claude/worktrees/` naming its parent, null when neither names one. Git's own
   * reading of an address: https, ssh with a user and a port, the scp form (`git@host:o/r`), git://,
   * file:// and a local path, a trailing `.git` and slashes off. The one reading every mod uses
   * (L613); a gh command's own `-R` is read by that command's reader.
   */
  repo: (input: { root?: string | null; remote: string | null }) => Promise<ModKitRepo>
  /**
   * Where the checkout an absolute path sits in stands (#978): `root`, the checkout (found as
   * `workingTree` finds it), a linked worktree's own folder where `$.session.repo().root` is the
   * main tree (#996); `main`, its project's main working tree, which every worktree of it
   * shares; `branch`; `defaultBranch`, the one origin/HEAD names, null when it names none;
   * `isDefault`, that branch, or main or master when there is none; and `issues`, each part of the
   * branch name between a `/`, `-`, `_` or `.` that is 2 to 6 digits with at most one letter after
   * (`978-guard`, `fix/issue-41-and-52`, `961a-gh-reader`), never digits inside a word such as an
   * agent worktree's hex id (#1306), so such a branch names none, and never a plan's step, a date
   * or a version (#1475: `pr10` or `pr-10`, `guard-costs/2026-09-03`, `tsx-4.23.12`); an `i` glued
   * to three digits or more is one (`i2968-render`). Null when the
   * path is in no checkout. A branch git cannot read, a detached head, or no main working tree is
   * `unreadable`, saying which, with `main` where git named it, and `isDetached` on a detached head
   * alone, so a reader can tell that state of the checkout from a read git failed (#4469). Rejects as
   * `workingTree` does. Asked of git with four reads at once, each bounded at 3 seconds, and answered
   * again for the same checkout with no process started while its HEAD file, its origin/HEAD file and a
   * linked worktree's `.git` file read as they did (#4469). The one reading every mod uses (L613).
   */
  branch: (input: { path: string }) => Promise<ModKitBranch | null>
  /**
   * Shows a row in the band above the prompt, or replaces the row this mod already shows under the
   * same id (it keeps its place). Claude Code gives the band ONE drawing, so no mod but mod-kit
   * hooks it (tools/check-mod-shared-parts.sh); every mod publishes its rows here and mod-kit draws
   * them in the settled order of the slots. Rejects a slot not in that list, or a row with no mod or
   * id. A Button in the row is drawn with the key `<mod>:<button>`; its press, clicked or typed with
   * /press, reaches the publisher through `on('modkit.press', ...)` with that element (#939).
   */
  bandRow: (row: ModKitBandRow) => Promise<void>
  /** Takes this mod's row with that id out of the band. Clearing a row that is not there is fine. */
  clearBandRow: (input: { mod: string; id: string }) => Promise<void>
  /**
   * Draws a side pane the mod opened with `$.ui.open({ id })` as a card, with the band's own row
   * drawing, so a card reads the same in the pane and in the band (#690). The mod still opens and
   * closes the pane itself; publishing again replaces what it shows. No mod but mod-kit draws a
   * card in a pane (tools/check-mod-shared-parts.sh); a pane drawn its own way, such as the goals
   * pane's live list, is the mod's. A Button is keyed `<mod>:<button>` and its press
   * reaches the publisher through `on('modkit.press', ...)`, as in the band. Rejects a pane with no mod or id, lines or a frame of the wrong shape, and a pane
   * id another mod already draws (Claude Code keys a pane by its id alone).
   */
  pane: (pane: ModKitPane) => Promise<void>
  /** Stops drawing this mod's pane with that id; a pane still open is then drawn by Claude Code. Clearing one not drawn is fine. */
  clearPane: (input: { mod: string; id: string }) => Promise<void>
  /**
   * Whether a guard refuses a tool call, asked by a mod that answers the call itself (#707). Such a
   * hook never calls next, so the guards beneath it never see the call, and they sit beneath it
   * whenever its folder sorts first. Ask before acting on the call's input (showing, storing or
   * sending it), and answer with the refusal when there is one. The secret guard is asked, which
   * draws its card and toasts as when it refuses a call itself; null when nothing refuses or the
   * secret guard is not loaded. One that fails to answer refuses the call, with a card (L42).
   */
  screen: (call: ModKitCall) => Promise<{ deny: string } | null>
  /**
   * A press on a band or pane button (#939), raised by mod-kit and answered by the publisher's hook
   * on this event: `on('modkit.press', ($, e, next) => e.element === 'handoff:use' ? (act(), { value:
   * { isAnswered: true } }) : next(e))`. One path for both ways a button is pressed: a click where
   * the surface reports one, and `/press <mod> <button>`. Answer here rather than in a `ui.press`
   * hook, which a click alone reaches, so a typed press never misses a handler a click would reach.
   * Unanswered, `isAnswered` is false and mod-kit says nothing answered it.
   */
  press: (input: ModKitPress) => Promise<{ isAnswered: boolean }>
  /**
   * Whether a click on a Button a mod draws itself reaches it on the surface `e` names (#939): the
   * one answer, so a mod drawing its own Button (outside the band and a pane) shows it only where a
   * click lands and says what to do instead elsewhere. Pass the render hook's `e`.
   */
  clickable: (site: ModKitClickSite) => Promise<boolean>
  /**
   * Whether a prompt is Dan's own words, given `prompt.submit`'s `e.origin` (#1135): only what he
   * types, at the terminal or from his phone through Remote Control. A handoff's opening prompt he
   * pressed Use on is not, nor is any other plugin's prompt sent as his, a task notification, a
   * peer session or a schedule (Dan, 2026-10-13, for every mod). The one answer every mod asks, so
   * no mod reads the origin's kind for this itself (tools/check-mod-shared-parts.sh).
   */
  isDans: (input: { origin: { readonly kind?: string } | undefined }) => Promise<boolean>
  /**
   * Dan typed an answer to a mod's question instead of choosing one (#1145): shows him a toast
   * saying it was not recorded, and returns what Claude is told, his words quoted, `still` (what
   * stays as it was, "nothing was saved") and `again` (how to ask once more, "ask him the same
   * question again, with the same metadata"). With `kept` true, for a guard that keeps his words
   * with its question, both say they are kept and count as no choice. The one wording every guard
   * asking Dan uses, so none says it itself (tools/check-mod-shared-parts.sh). A part missing
   * throws, naming it.
   */
  typedAnswer: (input: { guard: string; typed: string; still: string; again: string; kept?: boolean }) => Promise<string>
  /**
   * Holds back mod-kit's reload of this mod while it waits on work a reload would drop (#2100): a
   * Compact it started, a prompt it sent, a question it asked. mod-kit makes a mod load again when a
   * mod it depends on reloads, and a reload cancels every wait of the copy it replaces, with nothing
   * said. A held mod is asked to load again at the first pass after it lets go. `what` names the wait
   * as Dan would ("the Compact it started"); `ms` is the longest it may hold, at most an hour, and
   * the same `mod` and `id` again renews it. A hold past its time holds nothing back, and the reload
   * it no longer holds says that `what` may have been dropped, so a copy cancelled before it let go
   * is never silent. Claude Code's own reload of a mod whose files changed is not held by this.
   * Rejects a hold with no mod, id or `what`, or an `ms` outside that range.
   */
  hold: (input: { mod: string; id: string; what: string; ms: number }) => Promise<void>
  /** Lets go of this mod's hold with that id, taken by `hold`; letting go of one not held is fine. */
  release: (input: { mod: string; id: string }) => Promise<void>
}

/** A mod's hold on its reload, as `$.modkit.hold` keeps it: until when, in ms since the epoch. */
export type ModKitHold = { mod: string; id: string; what: string; until: number }

/** A repository as `$.modkit.repo` reads it: its GitHub owner/name and its name, each null when there is none. */
export type ModKitRepo = { github: string | null; name: string | null }
/** Where a checkout stands, as `$.modkit.branch` reads it, or why that could not be read. */
export type ModKitBranch =
  | { root: string; main: string; branch: string; defaultBranch: string | null; isDefault: boolean; issues: number[] }
  | { root: string; main: string | null; unreadable: string; isDetached?: true }
/** The login file's account fields a /login is followed by, each present only where the file has it as a string. */
export type ModKitAccount = { accountUuid?: string; organizationUuid?: string; displayName?: string; emailAddress?: string; organizationName?: string; organizationType?: string }
/** A /login in this session: the account the login file names after it, or null when it could not be read. */
export type ModKitLogin = { account: ModKitAccount | null }
/** A press on a button mod-kit drew: its `<mod>:<button>` key, the surface it came from, and how. */
export type ModKitPress = { element: string; surface: string; how: 'click' | 'typed' }
/** Where a Button is drawn, as a render hook's `e` carries it. */
export type ModKitClickSite = { surface: string; viewport?: { isFullscreen?: boolean } }

/** A tool call as a `tool.call` hook receives it: the tool, the call's id, and its arguments beside them. Plain data. */
export type ModKitCall = { tool: string; tool_use_id?: string } & Record<string, unknown>

/**
 * What a side pane shows: a band row's lines and frame, with no slot, since a pane holds one card.
 * `id` is the pane's id as the mod opened it with `$.ui.open`.
 */
export type ModKitPane = { mod: string; id: string; lines: ModKitBandLine[]; frame?: ModKitBandFrame }

/**
 * One simple command, as `pipeline` reads it: its words, those of the command a `|` feeds it from,
 * each heredoc feeding it, by its `<<` word's place, and for a shell or an interpreter what it runs.
 */
export type ModKitCommand = {
  words: string[]
  /**
   * The settings the command is run with (#3093), each `NAME=value` as written and in order, and
   * `NAME+=value` as written where the value is added to what the name holds (#4873): those
   * written in front of it or given to a runner before it (`TMPDIR=x bash s.sh`, `env TMPDIR=x bash
   * s.sh`), after those of the shell running it, for a command in a shell's script or in a
   * substitution that shell runs; absent where there are none. env's own options (-i, -u) are not
   * in it, and a command that only sets variables (`F=x;`) gives none to the commands after it.
   */
  env?: string[]
  /**
   * What the command is run behind (#3093), by name and in order: each word the reader looked past
   * because it only runs the command after it (`env -C copy bash s.sh` is `['env']`, `sudo nice
   * make` is `['sudo', 'nice']`), the shell whose script it stands in (`bash -c 'make'` is
   * `['bash']`), and find for what its -exec runs, after what that shell or find is itself behind;
   * absent for a command typed as it runs. Each can change the folder or the environment the
   * command runs in with no setting written (`env -C`, `env -i`, `env -u`, sudo, a login shell),
   * and the options that do it are not given, so a guard that knows a script only by its plain run
   * takes a command behind anything as not that run.
   */
  behind?: string[]
  /**
   * Set on a second reading of a command the reader has given already as it was typed (#5762,
   * #5759), and on each command read inside one, the commands of a substitution or a heredoc's
   * body there and a command that only sets variables included: the shell or interpreter behind a
   * word that only runs the next command and that the reader names as the program (zsh's `-`,
   * noglob, nocorrect and repeat, coproc, `jobs -x`, `=bash`), the script after a lone `-` handed
   * to a shell, what a shell named its own standard input is fed, each file a shell, `source`
   * or `.` is handed, or a shell is fed on its standard input, as a process substitution that is a
   * plain cat, and each file `source` or `.` is fed on the standard input it is handed by name
   * (#5800). Every one stands after all the commands of the call, wherever in it the reading was
   * found (a substitution, a find -exec, a trap's text), the first readings left as they were and
   * where they were, and carries in `behind` the word it was found by. The folder each is placed
   * in, and where that folder is wrong (#5800), is said once, in the list "Where each reading is
   * placed" in docs/mods-design.md. They are there to be judged as well as the first readings. A
   * guard that lets a line run because of what a command is read as must leave them out of that,
   * or a line held before could run.
   */
  second?: true
  pipedFrom?: string[]
  heredocs?: { word: number; body: string; quoted: boolean; fd?: number; replaced?: true }[]
  xargs?: true
  found?: string[]
  /**
   * Marks a command rtk's proxy runs (`rtk proxy gh ...`, #2983), read past the proxy as every
   * runner is and unfiltered by rtk.
   */
  proxied?: true
  /**
   * Why what the command runs cannot be read from its words (#2983, #3021), on one that cannot:
   * one word rtk's proxy splits into the command, which the shell expands first; eval; a command
   * named by a value the shell expands (`"$@"`, `$cmd`, `$(command -v x)`), unless its name is
   * spelled after the value (`"$HOME/bin/tool"`); a command setting an alias; ssh; and a trap whose
   * text the shell expands. Its words are never all of what runs, so every guard holds or refuses
   * one as it does what it cannot read, never judging it by its words alone. A trap's text is read
   * as the commands it runs, given after the rest of what its shell runs.
   */
  unread?: string
  language?: ModKitLanguage
  program?: ModKitProgram
  script?: { files: string[]; stdin?: true }
  verdict?: ModKitCodeVerdict
  substitution?: true
  asWritten?: true
  /** On the command standing for the redirects of a shell whose text was read as commands of their own (`bash -c "..." > f`): it runs nothing. */
  redirectsAlone?: true
  /**
   * On a command a shell that splits an unquoted value into words runs (bash, sh, dash, ksh; never
   * zsh), for each word the places in it, quotes removed, of each $ outside quotes (#1834).
   */
  splits?: number[][]
  /**
   * For each word holding a command substitution, what the shell makes of it (#2141), null for a
   * word with none: `commands`, what its substitutions run, and either `text`, the word with each one
   * replaced by what it prints, worked out only where each is a plain cat of a heredoc or a here
   * string, or `unresolved`, why that cannot be known. The text is derived, never typed: a guard that
   * must tell what was written from what a command made reads `words`. An unresolved word is unknown,
   * never empty and never safe.
   */
  derived?: (ModKitDerived | null)[]
  /**
   * For each word whose only expansions are old arithmetic (`$[...]`) of whole numbers joined by
   * + - and * (#3070), the word as bash and zsh hand it on (`"x\\$[0-9]"` is `x\-9`), null for every
   * other word; absent where no word is one. dash and ksh hand such a word on as typed, so it is one
   * of two known texts and never a variable's value: a reader that judges it judges both. Since
   * #3088 a sum in `$((...))` is worked out too, which every shell does: a word holding no `$[` is
   * the one text, never handed on as typed.
   */
  worked?: (string | null)[]
  /**
   * On a command standing inside `(( ))` in a shell that works it out as arithmetic (#3415: bash, zsh
   * and ksh, never sh or dash, where `((` opens two subshells): its words are a sum's, so it runs no
   * program, a `<` or `>` in it compares two numbers, and nothing in it names a file. The four
   * parentheses are marked too, since they open and close no subshell: a name the sum gives a value
   * keeps it after them. A substitution inside one still runs, and is given as every substitution is.
   */
  arithmetic?: true
  /**
   * For each word, whether it is a `<` or a `>` comparing two strings inside a `[[ ]]` test of such a
   * shell (#3415), never a redirect; absent where no word is one. A redirect after the test's `]]` is
   * a redirect, and is not marked.
   */
  compares?: boolean[]
  /**
   * Given only when `pipeline` was asked with `follow` (#3398; Dan, 2026-11-22: "Follow the variable
   * first"): for each word that is one variable alone (`$W`, `"$W"`, `${W}`) which the call itself
   * sets, the value it holds; null for every other word; absent where no word is one. The word in
   * `words` stays as written. A value is given only where the call's own text makes it certain:
   * the variable is set once, in the plain settings the call opens with (`W=/path;` or on a line of
   * its own, the value plain characters, bare or in one pair of quotes), its name is a single
   * letter or mixes capitals and small letters (so no name a shell keeps for itself), and nothing
   * else in the call can give it another value. Never a guess: a variable set twice, after the
   * use, in a subshell, a function, a loop or a branch, after an `&&` or `||`, as a setting in
   * front of a command, from a command's output or another variable, or in a call that hands a
   * builtin a name the reader cannot read, is left with no value here, as one set in an earlier
   * call is.
   */
  followed?: (string | null)[]
  /** The folder it runs in, given only when `pipeline` was given `cwd`; null where a cd before it cannot be followed. */
  folder?: string | null
  /**
   * On a command a lone `&` ends, so the shell runs it in the background (#3770), and on everything
   * it runs, its substitutions included; a subshell's group is marked on the `)` closing it. Never
   * `&&`, a redirect's `&`, `|&` or a case clause's `;&`.
   */
  background?: true
}

/** What a word holding a command substitution becomes, as `ModKitCommand.derived` gives it (#2141). */
export type ModKitDerived = { text: string; commands: ModKitCommand[] } | { unresolved: string; commands: ModKitCommand[] }

/** The languages whose inline code the reader judges. */
export type ModKitLanguage = 'python' | 'node' | 'ruby' | 'perl' | 'osascript' | 'awk' | 'sed'
/** A command's program: its text (`stdin` when it came on standard input), or why it cannot be read. */
export type ModKitProgram = { text: string; stdin?: true } | { unreadable: string }
/** A stretch of a python program that holds text, as `pythonText` gives it. */
export type ModKitPythonText = { kind: 'comment' | 'string' | 'formatted'; from: number; to: number }
/** What a program can do that only reading does not, and the words that showed it. */
export type ModKitCodeVerdict = { does: 'run a process' | 'write files' | 'unreadable'; seen: string }

/**
 * A git command as `git` reads it. `gitDir` is the repository it names with --git-dir or GIT_DIR and
 * `workTree` the working folder it names with --work-tree or GIT_WORK_TREE (#3337), each as written
 * and absent where it names none: a relative one is read from `dir`, or the folder the command runs
 * in. With `gitDir` alone that folder is the working folder; with `workTree` alone the repository is
 * the one found from that folder. A repository can keep its own working folder in its settings
 * (core.worktree, as a submodule's does), and named by `gitDir` alone its files land there
 * instead: only git can say so (`git rev-parse --show-toplevel` with the command's own naming), and
 * the write reader, which asks git nothing, places a path in the folder the command runs in.
 * `dir` is the last -C as written. git reads each -C from the one before it (#3398: `-C /a -C b`
 * runs in /a/b), and `chained` is the folder that leads to, as written and read as `dir` is, given
 * only where it is not what `dir` says (never for one -C or none, nor where the last is absolute);
 * null where it cannot be worked out (a value the shell fills in after another -C, or a folder read
 * from one), which is no folder and never the one the command runs in. Where `chained` is given,
 * `dir` is the old reading of the command and not where git runs: a reader judges the folder
 * `chained` names, holds or asks on null, and decides for itself whether to go on judging `dir` too.
 */
export type ModKitGit = { sub: string | undefined; args: string[]; dir: string | undefined; chained?: string | null; gitDir?: string; workTree?: string }

/** The goal a session's transcript says is set now, as `goal` reads it. */
export type ModKitGoal = { state: 'set'; condition: string } | { state: 'none'; met?: ModKitGoalMet } | { state: 'unreadable'; why: string }
/** The judgement that cleared a session's newest goal as met (#1563), as `goal` reads it. */
export type ModKitGoalMet = { condition: string; reason: string; id: string }

/**
 * A gh command as `gh` reads it: its subcommand (`pr`, `api`) and action (`merge`), each empty
 * when absent; each flag with its value, or true for one that takes none; the words that are
 * neither. `named` is the repository it names itself, as owner/name in lower case (for `gh pr` and
 * `gh issue`, a github.com link standing where the pull request or issue is named; else -R or
 * --repo, else a github.com link among its positionals, else a `gh repo` owner/name): absent when
 * it names none, so gh takes GH_REPO or the checkout's, null when it names one that cannot be read.
 * `unreadable` marks a flag before the subcommand that is not one of gh's global flags, or one
 * between the subcommand and its action: what it does cannot be said, and `named` is null.
 */
export type ModKitGh = {
  sub: string
  act: string
  flags: { name: string; value: string | true }[]
  positionals: string[]
  named?: string | null
  unreadable: boolean
  api?: ModKitGhApi
}

/**
 * A `gh api` call: its method (GET unless -X says otherwise or a field or input is sent, which
 * makes it a POST), its endpoint, the values its -f and -F fields send, whether --input sends a
 * body no reader can see, `repo`, the repository its endpoint names (`repos/<owner>/<name>/...`)
 * as owner/name in lower case, absent for an endpoint outside repos/ or gh's placeholders for the
 * current repository, null for one that cannot be read (a spelling gh does not send to repos/,
 * one placeholder beside a name), and `query`, the GraphQL document its query field sends, null
 * when none can be read (none given, a body from --input, `-F query=@file`).
 */
export type ModKitGhApi = { method: string; endpoint: string | undefined; fields: string[]; input: boolean; repo?: string | null; query: string | null }

/**
 * One file a command writes: `word` as the command spells it, `path` the absolute path when the
 * words name one (absent for a path built from a variable other than HOME the command did not set
 * to a value the reader can be sure of, a command's output, a pattern, or a relative path after a
 * cd that cannot be followed), a copy's `sources`, `edits` for one edited in place, and
 * `mayBeFolder` for a copy of one source onto one name, which lands inside it when it is an existing
 * folder, as only the disk can say. A `word` holding `$F` with a `path` is a variable the command
 * set, read as its value (#743); a copy into a folder held in one keeps it (`$D/note.md`, #752).
 * A redirect's target is given as its own place in the command spells it; any other word is matched
 * to its spelling by string, so a literal word equal to a variable's value in the same command is
 * given as the variable (#752). A word with no path whose name is a pattern (`*`, `?`, a bracket or
 * a brace the shell expands) carries `folder`, the absolute folder it lands in, where its folder
 * part (or, for a bare name, the folder the command is in) is named as a path would be, a cd before
 * it followed (#1123); absent where that cannot be named or the name may reach below it (a variable
 * in it, a whole `**`). `values`, on a write with no path whose word is one variable alone (`$T`,
 * `${T}`), is every value any plain assignment in the command gives it, as written (`$(mktemp)`),
 * however many and wherever they stand (#2171); absent where it was not set before the write, where
 * anything else may set it (read, a loop, printf -v, an append, a declare with options, `${T:=x}`),
 * or where the command runs text eval, source, trap or alias may set it by.
 *
 * `shared`, on what one source of a copy or move into a folder puts there (#3505): another source of
 * the same command may land on the same name, so one of the two replaces the other and what the
 * replaced one held is gone (measured on macOS for mv and cp: the source named last is the one
 * kept). Said where the other source is in another folder and is a name alike but for letter case
 * and the Unicode form of an accent, a pattern, or a word no path names; never for two sources of
 * one folder or a command of one source. Of two sources of one path there, the one write (the
 * first source's, since a path is given once) carries it. A reader that says a file can be had back
 * from where a write put it must take a write marked `shared` as no such place, as ask before
 * saving does.
 */
export type ModKitWrite = { word: string; path?: string; folder?: string; sources?: string[]; edits?: true; mayBeFolder?: true; tree?: true; values?: string[]; shared?: true }

/**
 * One change a command makes to a file that puts no content in it: removed, stamped (touch),
 * emptied (truncate, shred), made a folder (mkdir) or its mode or owner changed; `tree` when it
 * reaches everything under a folder. `word`, `path` and `folder` as in a write. `names`, on a tree a
 * find -delete takes away, the -name and -iname patterns it is limited to: it takes away only an entry
 * whose name matches every one (-iname's ignoring case); absent wherever anything may widen it.
 * `to`, on a source a mv takes away, where that mv puts it (#3478): with `into`, the folder it lands
 * inside under its own name (a trailing slash, several sources, -t), `word` as written without the
 * slash; without `into`, the one name a single source is moved onto, which is inside it when that
 * name is an existing folder, as only the disk can say. `path` as in a write. It is the only word
 * of where a pattern or a variable goes, since a write's `sources` hold paths alone. It says the
 * file is there once the whole command has run, so it is absent on any other removal, on a mv onto
 * a device or of two sources that may land on one name, and wherever the command, read whole, may
 * not leave the file there: it removes or empties the source another way (under any spelling of
 * its path) or moves it to a second place, another command removes, empties or writes over where
 * it lands, what holds that or what is under it, or the command holds anything whose changes the
 * reader cannot name (an unread command, a write its words do not name, a run, git, a command that
 * makes a link, an rsync told to remove what it sent). Places are compared as paths, read from the
 * words alone with nothing asked of the disk: home spelled any way, a dot, a doubled slash and a cd
 * are one place, and /tmp, /var and /etc are /private/tmp, /private/var and /private/etc. One place
 * can have names paths cannot show (a link, a `..` out of a linked folder, another case of a name on
 * a disk that ignores case), so `to` is never enough on its own: a reader that words anything by it
 * must itself show the command holds nothing else that could remove, move, empty or write over a
 * file, as ask before saving does. A reader for whom it is absent says what it would say of a
 * removal with nowhere to go. `keeps` says the mv was told to replace nothing (-n, --no-clobber) and given neither -f
 * nor -i: a source whose name is taken there stays where it was. Beside either of those, in any
 * order, it is absent: mv obeys the last of the three, and the order is not read, so `mv -f -n`,
 * which replaces nothing, is read as one that may replace. Where two sources of a mv may land on
 * one name, `to` being absent does not say so by itself (it is absent of many moves nothing is lost
 * by): the write where such a source lands says it, as `shared` (ModKitWrite).
 */
export type ModKitChange = { word: string; path?: string; folder?: string; does: 'remove' | 'touch' | 'truncate' | 'folder' | 'mode'; tree?: true; names?: string[]; to?: { word: string; path?: string; into?: true; keeps?: true } }

/**
 * What a command changes: the files its words name content goes into, the other changes it makes
 * to files, and the writes its words do not name (`what` names it, "a patch" or "an inline python3
 * script"; `words` is the command as written, a variable's name left in it; `inputs` the files to read to find out, such as the patch file,
 * absolute; `into` the folder a download lands in, where the words name one; `script` when it is a
 * script file run on standard input, `sh < setup.sh` or `cat build.py | python3`, its files the inputs;
 * `targets`, for a program whose text names every file it writes, those files, absolute, so a reader
 * judges them rather than every path the text quotes, absent where the file of any write cannot be
 * named (#830) or the shell may have changed the text (#1171: as for `code`, a quoted heredoc may
 * hold any $ or backtick)).  `byGit`, present when there are any, is what git itself changes (#1123): git mv's
 * destination written (onto one name, also the source's own name inside it) and each source
 * removed, git rm's paths removed (also with --cached, which leaves each changed in git status), a
 * checkout of a path and a restore of the working tree writing what they name; `tree` where all
 * under it may change. `word` and `path` as in a write; a pathspec from the top of the checkout
 * (`:/x`) or a pattern, which git matches across folders, has no path. Kept apart from `files` and
 * `changes`, so the guards that judge those are unchanged by it; winding down reads it.
 */
export type ModKitWrites = {
  files: ModKitWrite[]
  changes: ModKitChange[]
  /**
   * For a program the reader read (inline or on standard input), `program` is its text and `folder`
   * the folder it runs in, a cd before it followed, left out where that cannot be followed (#1151).
   * `code`, for such a program whose files are not all named (no `targets`), is its text with what
   * it holds only as data blanked to spaces: each comment and each plain string literal spanning
   * lines but for a last word its closing quote ends (#1165). Given only for python the shell cannot
   * have changed (from a quoted heredoc, or holding no $ or backtick, never in a substitution) that
   * runs no process and builds no code at run time; absent, data cannot be told from code, and the whole `program` is the guess.
   * `onlyLoads`, for such a program the shell cannot have changed, says the one thing its judge could
   * not read is a module or file it loads by a computed name (`import(x)`, `require(x)`,
   * `importlib.import_module(x)`): its own text writes nothing, runs no process and builds no code,
   * as a program with a static import of a local module reads (#2920).
   */
  unnamed: { what: string; words: string[]; inputs: string[]; into?: string; script?: true; targets?: string[]; program?: string; code?: string; folder?: string; onlyLoads?: true }[]
  /**
   * `from`, on a checkout of a path or a restore, is where git puts the file back from, spelled as
   * `git cat-file blob <from>:<path>` reads it: the ref named, '' for the index, 'HEAD' for a restore
   * of the index and the working tree together, ':2' or ':3' for one side of a conflict (#1158). One
   * file put back from two places is given once for each.
   */
  byGit?: { word: string; path?: string; does: 'write' | 'remove'; tree?: true; from?: string }[]
  /**
   * A script file the command runs (#1586), present when it runs one: an interpreter's script operand
   * (`python3 gen.py`, `bash x.sh`, `node build.mjs`, never inline code a judge in code.ts reads or a
   * script on standard input), a script run by its own name (one ending in a script language's
   * extension, or named by `./` or `../`), and since #1682 a module run with `python -m` and a tool
   * run through `npx` (`script` the module or tool, with no `path`; npx's `-c` command line is not
   * read), and since #4332 every runner on writes.ts RUNNERS: a file run with `.` or `source`, an awk
   * or sed program file, a tool bunx, pnpm or deno runs, a test runner typed alone, and deno's inline
   * code (`script` 'deno eval', its `what` starting 'inline code', since nothing reads that code).
   * Each is a run even handed no word, with `args` empty, since what it starts writes what it likes
   * either way. The one exception is prettier or eslint run as a tool with no edit flag, which only
   * prints. Inline code is a word of the command's own text, so a guard reading a script's text
   * judges such a run with `args` empty too. What a run writes cannot be read
   * before it runs, so each word after it that may name a file is given in `args`: as written, with
   * its absolute path where its words name one, a cd and a variable the command set followed, or the
   * `folder` a pattern lands in; an option's value written `--name=value` is that value, and an
   * option, `-`, an address and another machine's path are none. `script` is the script's own word
   * and `path` its file. Kept apart from `files`, `changes` and `unnamed`, as `byGit` is, so a guard
   * reads it by choice: the design round guard, ask before saving, the collision guard and scope
   * modes' overnight LESSONS.md check judge each argument as a write of that file (#1592); no build,
   * which allows running scripts, and winding down's note of the files a call wrote do not read it.
   * `tool` marks a module run with `python -m` or a tool run through `npx` (#1815): a program whose
   * operands are, by its own convention, the files it works on, where a script file's arguments are
   * its own (a commit, a test's name), so a guard can judge the two apart.
   * `quoted`, on an argument given by its `folder`, marks a pattern whose every pattern character is
   * quoted or after a backslash, with no expansion in it, wherever the command spells it (#1951:
   * `'*push*'`): the shell matched it against no file, so the run is handed its characters as
   * written. A tool may still expand it itself, and so may a script.
   * `unexpanded` marks an argument whose every $ and backtick is in single quotes or after a
   * backslash, or is a $ the shell leaves as written (before a closing double quote, or before nothing
   * a name, brace, bracket or quote can start), wherever the command spells it (#1953: a regex 'x$',
   * prose 'costs $5'; #2320: a regex "bar$"): the shell hands it on as written, so it holds no
   * variable's value, and its `path` is the file it spells (#2402: "src/big.ts$").
   * A word whose only expansions are old arithmetic the reader works out (#3070: `"x\\$[0-9]"`) is
   * given twice, each `unexpanded`: as typed, which dash and ksh hand on, and with each sum worked
   * out, which bash and zsh do. One whose sums are all `$((...))` (#3088), which every shell works
   * out, is given once, worked out.
   * `found`, on an argument of a run a `find -exec` (or `-execdir`, `-ok`, `-okdir`) starts, marks a
   * word that is a folder find starts from (#4014): `{}` stood there, alone or as the value of an
   * option, so the run is handed each thing find finds at or under that folder, one at a time, and
   * its `path` is that folder, never a file the run was handed by name. Which entries those are only
   * the disk and find's own tests say; where the disk says the path is a file, it is the one entry.
   * A word built around `{}` (`{}.bak`) is given as the path it spells, unmarked. The word alone is
   * compared, so one that command spells exactly as the folder (`find docs -exec x.sh docs \;`) is
   * marked too, as a write at such a word is read as reaching the tree (#760).
   * `env` is the settings the run is given in front of it (#3093), as `ModKitCommand.env` gives them
   * (`TMPDIR=x bash s.sh`), absent where there are none.
   * `unknown` marks a program on none of the reader's lists (#3323; Dan, 2026-11-21: "Turn it round,
   * with the list (Recommended)"): what it does with a file it is handed cannot be read, so it is a
   * run like a tool's (`tool` is set, `script` is the program as written, with no `path`), and each
   * guard that judges a run's arguments judges it as writing them, but for the area check, which
   * leaves these runs out until gh has a reading of its own (#3412). Only the words that spell a path
   * are in its `args` (every one has a `path`); one built from a variable the command never sets, a
   * pattern or a command's output is not handed on, nor is a file on standard input or one xargs
   * hands over. `what` is 'a program the write reader does not know', or, for a form of a program
   * that otherwise only reads, that form and what it does (`rg with --pre, which runs a program on
   * each file`). `why` and `remedy`, on such a run only, are what a guard says of it after its own
   * words, so every guard says the same (L111): why it was read as a writer ("prettier is a program
   * the mods do not know, so what it does with a file it is handed cannot be read before it runs"),
   * and what a person can do (use a program that only reads, or ask Dan to add this one to the list;
   * for a form, "Without --pre, rg only reads."). The programs that only read, signed off by Dan by
   * name, give no run at all (writes.ts READ_ONLY; docs/mods-design.md "The programs that only
   * read"). A guard reading a script's own text by this reader leaves such a run out: the rule is
   * for a command as typed.
   * `tests`, on a test runner's run only (a test runner on writes.ts RUNNERS), is #2823's reading
   * of it: the words its own
   * flags say it changes, given as `args` gives them. Without such a flag that is only an output
   * option's value (`--junitxml=r.xml`), so often none; with a flag that updates what it is handed
   * (`vitest -u`), or a word that may become one, every word `args` holds. `args` itself holds every
   * word, as every runner's does (#4332), since a test's own code can write any file, and every word
   * `tests` holds: a file an output option names inside a word (`cov.xml` in
   * `--cov-report=xml:cov.xml`) is in both. A guard that keeps #2823's exemption judges `tests` in
   * place of `args`: the area check (Dan, #4332: "Keep #2823's exemption").
   */
  runs?: { what: string; script: string; path?: string; tool?: true; unknown?: true; why?: string; remedy?: string; args: { word: string; path?: string; folder?: string; quoted?: true; unexpanded?: true; found?: true }[]; tests?: { word: string; path?: string; folder?: string; quoted?: true; unexpanded?: true; found?: true }[]; env?: string[] }[]
  /**
   * The files a redirect sends standard output into (#1976), present when there are any: `>`, `>>`,
   * `>|`, `1>`, `&>`, `&>>` and `>& file`, each also in `files`, its `word`, `path` and `folder` as
   * there. Only the redirect says where standard output goes, so a tee, a copy, a redirect of another
   * descriptor alone (`2> err.log`), a descriptor copy (`>&2`) and a device give none. Kept apart, as
   * `byGit` is, for the job watcher, which judges a background command writing its own log by that
   * log's growth as well as by its output file's.
   */
  stdout?: { word: string; path?: string; folder?: string }[]
  /**
   * Each command whose effect cannot be read (#3021), present when there is one: the commands
   * `pipeline` marks `unread` (eval, a command a value names, an alias, ssh, a trap whose text the
   * shell expands, one word rtk's proxy splits), each with its words and why. What such a command
   * changes is unknown, never nothing: a guard holds or refuses a call carrying one as it does a
   * write it cannot place. Whatever its words still name (a redirect) is in `files` as usual.
   * `folder` is the absolute folder it runs in, as an unnamed program's is, so the names in its
   * words can be placed; left out where a cd before it cannot be followed.
   */
  unread?: { words: string[]; why: string; folder?: string }[]
}

/**
 * Where a band row sits, drawn top to bottom in this order (docs/mods-design.md, "The band, shared
 * by every mod"): the status rows first (the amber needs-a-look line, then the Compact row), the
 * account room card about this account's limits (#659), then
 * what waits on Dan nearest the prompt (the handoff card at session start, the held while away card,
 * the steps card, then a message to send). No question is drawn in the band: since #744 and #777
 * every question is Claude Code's own dialog.
 */
export type ModKitBandSlot = 'needs-a-look' | 'compact' | 'room' | 'handoff' | 'held' | 'steps' | 'message'

/**
 * A run of text in a band line, in the terminal's own colours: `color` is a theme key ('warning' is
 * amber) or a raw colour. `indent` is how many blank columns are drawn before it (after any
 * part before it on the line, so on a line's first part it is where the line starts), so a description can sit under
 * the option it describes. `wrap: true` carries a run too long for the band on to the lines under
 * it; any other run is cut at the band's edge. Refused in a row with a left rule, which draws one
 * mark per line. `href` makes the run Claude Code's Link to that address, a real terminal
 * hyperlink, so a long one cut at the edge still opens and copies whole where the terminal draws
 * hyperlinks (#708). `whole: true` draws the run at its full width however narrow the band, so a
 * label before a long run keeps every character and the long run is cut or wrapped instead (#872);
 * a run cannot both wrap and be whole.
 */
export type ModKitBandText = { text: string; href?: string; color?: string; bold?: boolean; dim?: boolean; strikethrough?: boolean; indent?: number; wrap?: true; whole?: true }
/**
 * Claude Code's own Button, `[ label ]`; `button` is its id within the publishing mod. `plain: true`
 * draws it in Claude Code's plain style, a survey's row: the hotkey in the accent colour, a colon,
 * the label (`1: 7 days`), or the label alone when it has no hotkey (#667). `instead` is the text
 * drawn in the button's place wherever a click may not reach it (#939): a terminal's main screen,
 * and Apple Terminal, whose tab only reports clicks while View > Allow Mouse Reporting is ticked,
 * which no mod can read, unless this Mac's appleTerminalMouseReporting setting says it is kept on
 * (#1012). An empty list draws nothing there, for a button whose content sits beside
 * it as text, and an instead run takes no indent, whole or wrap. Left out, mod-kit draws "type:
 * /press <mod> <button>" there, which presses it the same way.
 */
export type ModKitBandButton = { button: string; label: string; hotkey?: string; plain?: true; indent?: number; instead?: ModKitBandText[] }
export type ModKitBandPart = ModKitBandText | ModKitBandButton
/** A thin grey line across the band, between the lines of a card. */
export type ModKitBandDivider = { divider: true }
/** One terminal line: its parts, or a divider in place of them. */
export type ModKitBandLine = ModKitBandPart[] | ModKitBandDivider

/**
 * What a row is drawn inside: `box` a rounded border all round, `left-rule` a vertical rule down its
 * left edge only. `color` is a theme key or a raw colour; left out, the terminal's grey.
 */
export type ModKitBandFrame = { kind: 'box' | 'left-rule'; color?: string }

/** One mod's row: plain data, since only plain data crosses between mods. Each line is drawn as one terminal line, or more where a run wraps. */
export type ModKitBandRow = { mod: string; id: string; slot: ModKitBandSlot; lines: ModKitBandLine[]; frame?: ModKitBandFrame }

declare module 'claude-code' {
  interface EngineInterface {
    modkit: ModKit
  }
  interface PluginState {
    /**
     * The band's rows, in the order they were first published; kept in $.state so a reload keeps
     * them. `started`: when mod-kit last recorded the files it started on in this session (the
     * session's own start, or one that finished asking), so its reload can tell which mods that depend
     * on it changed since (#960). `startedOn`: the files it last started on, each with its
     * time and size, so a start on the same files asks no mod to load again (#6147), and null after a
     * start that could not list them. `askAgain`: the mods a pass could not ask to load
     * again, asked again at the next one. `manifests`: each mod's manifest as this session last read it,
     * and the time that text was first found with, so a touch, which moves the time alone, is not read
     * as a change whichever session made it (#6147). `swept`: where each provider other than
     * mod-kit was last looked at, at a turn's start (#966), `from` for one not looked at yet.
     * `buttonsOff`: true once this session has taken the one saying of why buttons show as text on
     * this Mac (#1190), so a redraw never says it twice whatever the store does. `login`: the login
     * this session is known to be on (account and org ids, '' for none, null for a file that could
     * not be read), noted at its start and moved by every modkit.login once it has been raised (#1235).
     * `holds`: each mod's hold on its reload while it waits on work (#2100), kept here so a reload of
     * mod-kit or of the holding mod keeps it. `cards`: each tool result row's card, by its
     * tool_use_id (#2512), kept here so a reload of mod-kit still draws the row as its card.
     */
    'mod-kit': { band: ModKitBandRow[]; panes: ModKitPane[]; started: number; startedOn: string | null; askAgain: string[]; manifests: Record<string, { text: string; at: number }>; swept: { from: number; at: Record<string, number> }; buttonsOff: boolean; login: string | null; holds: ModKitHold[]; cards: StateFamily<ModKitCard> }
  }
}
