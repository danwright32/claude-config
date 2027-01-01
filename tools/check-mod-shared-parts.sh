#!/bin/bash
# check-mod-shared-parts.sh <mods dir>: what every mod shares lives once, in mod-kit, and no other
# mod keeps a copy (L613: the shared component plus the scan that fails on the next hand rolled
# copy). Before batch 2 of the mods milestone three guards each read shell commands their own way,
# and every review found a different hole in a different copy.
#
# The shared parts, each named by the code a copy cannot be written without:
#   reader    splitting a command on shell separators          use $.modkit.commands({ command })
#   quotes    tracking quote characters one by one              use $.modkit.commands({ command })
#   heredoc   reading a heredoc's opening                       use $.modkit.commands({ command })
#   card      drawing a tool result row (the boxed card)        use $.modkit.card({ toolUseId, title, lines }),
#             or $.modkit.blocked({ ... }) for a guard's refusal, which is one use of it (#663)
#   git       listing git's global options to find a subcommand use $.modkit.git({ words })
#   band      drawing the band above the prompt (AbovePrompt)   use $.modkit.bandRow({ ... })
#             Claude Code gives the band ONE drawing, so two mods hooking it fight over it (#610).
#             The band and a result row are each named by the component's name as a string, in
#             any quotes: the engine takes a filter however it is spelled (a spaced or quoted key,
#             a shorthand from a constant, the value on the next line) and an unfiltered ui.render
#             hook that tests e.component, and every one of them names it (#698: a probe of 11
#             hand rolled forms caught 3 when the scan matched `component: 'X'` on one line).
#   pane      drawing a card's parts (a run's strikethrough      use $.modkit.pane({ mod, id, lines, frame }),
#             from its data) or its left rule mark, as the      the band's row drawing in a pane, so the two
#             band does, in a mod's own pane                    cannot drift (#690). A pane drawn its own way,
#                                                               not as a card (the goals pane), is not a copy.
#   send      trying a refused message to another session again a plain $.session.send: mod-kit's
#             (a loop that stops once delivered, or the        session.send hook tries every mod's refused
#             || 'no reason given' fallback)                    send once more and tidies the reason (#688)
#   write-reader                                                use $.modkit.writes({ command, cwd, home }),
#             reading which files a shell command writes (a    the one reader (#705: three copies disagreed)
#             list naming tee, which every copy has)
#   working-tree                                                use $.modkit.workingTree({ path }), the one
#             finding the checkout a path sits in by walking   walk (#726: ask before saving needed the
#             up for its .git entry (.git standing as a        collision guard's, which no mod can import)
#             whole path part: '.git', /.git, /.git/HEAD;
#             never .gitignore or .github, #732)
#   program-reader                                              use the language, program and verdict on each
#             reading what a shell or interpreter runs, or     command $.modkit.pipeline({ command }) gives,
#             judging inline code by what it can do (naming    read and judged once (#712: no build kept the
#             nodejs, child_process or subprocess)             only copy, which mod-kit's writes then lacked)
#   remote-reader                                               use $.modkit.repo({ root, remote }), whose
#             reading a git remote's address by hand (a         github and name are the two questions the
#             pattern taking a trailing .git off, or matching   copies asked (#951: four copies drifted on
#             github.com before : or /, or splitting on [/:])   hosts, ports and a .git folder), or
#                                                               $.modkit.ghRepo({ spelling }) for a
#                                                               repository as gh spells one (#961)
#   branch-reader                                               use $.modkit.branch({ path }), whose branch,
#             reading where a checkout stands by hand: its      default branch, main working tree and issues
#             branch (--show-current, --abbrev-ref), its        are the questions the copies asked (#980:
#             default (symbolic-ref, origin/HEAD), or the       scope-modes and the collision guard each read
#             issues a branch names (a run of \d{2,6})          them their own way). Which worktrees hold a
#                                                               branch (worktree list) is another question.
#   link-reader                                                 use $.modkit.linkRepo({ link }) (#961: is it
#             reading a github.com link's repository by hand    live and scope-modes read a pull request's
#             (a pattern capturing or matching a class right    link four ways, which differed on its end
#             after github.com/)                                and on case)
#   dans-words                                                  use $.modkit.isDans({ origin }) (#1135: five
#             reading whether a prompt is Dan's own words       mods asked it two ways, two of them also
#             from its origin by hand (naming the composer      counting a handoff's opening prompt). Whether
#             kind as a string)                                 it came from his phone (bridge alone) is
#                                                               another question.
#   merge-helper                                                use $.modkit.mergeHelper(command), the gh pr
#             finding the merge helper by its file's name      merge a command runs through it, read as gh
#             (merge-when-ready\.sh in a pattern, or the        reads it (#1251: scope-modes and is it live
#             name ending a string); never a sentence that      each matched the name themselves, and took
#             only names it                                     reading the file for running it). Whether a
#                                                               line is the installed helper typed plainly:
#                                                               plainHelperLine from the copy of
#                                                               hooks/helperline.ts kept at
#                                                               hooks/mod-kit/helperline.ts (#4920)
#   goal-reader                                                 use $.modkit.goal({ transcript }), the one
#             reading a transcript's /goal records by hand      reader of a session's /goal (#1252: scope
#             (naming the goal_status record type as a          modes read it and the goal tracker did not,
#             string); never a sentence that only names it      so the goals pane kept a goal that ended)
#   typed-answer                                               use $.modkit.typedAnswer({ guard, typed, still,
#             telling Dan or Claude that an answer he typed     again }) (#1145: the design round guard and
#             was not recorded (the phrase "typed answer was    ask before saving said it two ways, and only
#             not recorded")                                    one told Dan at all)
#   python-text                                                 use $.modkit.pythonText({ code }), the spans
#             scanning a python program's comments and          of each comment and string (#1171: ask
#             strings by hand (a triple quote, '"""', "'''"     before saving and mod-kit scanned them with
#             or a quote's .repeat(3), or an f prefix class     the same code twice); what a span means is
#             [fFtT])                                           each guard's own rule
#   login-follower                                              on('modkit.login', ...): mod-kit follows
#             following a /login by hooking the login command   the /login once, with its half minute wait,
#             itself ({ command: 'login' })                     and raises the account it landed on (#1205:
#                                                               the status bar and the account room each
#                                                               kept a copy)
#   login-file                                                  use $.modkit.account(), the one reader of
#             reading the login file itself (.claude.json as    the file (lessons review of #1205: the status
#             a whole path part in any quotes: '/.claude.json', bar and the account room each read it their
#             join(home, '.claude.json'); never a sentence      own way at start)
#             that only names the file)
#   missing-reader                                              missingOf(err), errorText(err, mod) and
#             telling a call to another mod's noun that        skewNews(err, mod) from the copy of mod-kit's
#             failed because the noun or member is not there   hooks/skew.ts every dependent keeps (#1281:
#             by hand (instanceof TypeError anywhere)          five mods each read absence their own way,
#                                                               and each took a member missing from an older
#                                                               copy of the provider for the mod being absent)
#   engine-prefix                                               errorText(err, mod), which says it in words
#             reading the engine's "<mod>: $.noun.member: "    without the prefix, and errorCode(err) for
#             prefix off an error (a pattern on ': \$\.')       a caller deciding by its code (#2150: auto
#                                                               session name stripped it alone, every other
#                                                               mod showed it to Dan)
#   quoted-reader                                               quotedEnd, yamlScalar and yamlFlowList from
#             reading a quoted string that is not shell, or     the copy of hooks/quoted.ts kept at
#             a YAML flow list, by hand (YAML's '' undone by    hooks/mod-kit/quoted.ts (#2467: the design
#             /''/g, a pattern matching '(?:'' for a single     round guard read TypeScript strings its own
#             quoted scalar, or a walk to `] === q)`)            way and a since retired guard GitLab's flow
#                                                               lists; $.modkit.commands reads shell only)
#   patch-reader                                                readPatch, patchFiles, patchPlacing,
#             reading a patch by hand: git's diff line, a       placedName and patchedPaths from the copy
#             +++ header in quotes, a hunk header (^@@), or     of hooks/patch.ts kept at
#             a binary patch                                    hooks/mod-kit/patch.ts (#2992: scope modes
#                                                               and a since retired guard each read names,
#                                                               strip, folder and hunks their own way).
#                                                               Ask before saving's cut of every line that
#                                                               might name a file is another question.
#   script-vars                                                 tempWord, madeTemp, freshTemp,
#             reading a script's own variables by hand: a      ownFolderPath and withoutOwnFolder from the
#             bare mktemp substitution matched by a pattern    copy of hooks/scriptvars.ts kept at
#             (mktemp(?: -d)?), or its own folder by naming    hooks/mod-kit/scriptvars.ts (#3022: the
#             BASH_SOURCE                                       design round guard read them itself and
#                                                               the area check could not read them at all)
#   engine-keys                                                 toolArgs from the copy of hooks/toolargs.ts
#             taking the keys Claude Code carries beside a     kept at hooks/mod-kit/toolargs.ts (#3190:
#             call's own arguments off by hand (a line         eight mods did it by hand in twelve places,
#             naming both agentId and consent: a destructure   so a key the engine added had to be learned
#             or a list of the keys)                            by every copy). One key read alone passes.
#   api-merge                                                   apiMerges(api) and namesApiMerge(text) from
#             reading a merge sent through GitHub's API by     the copy of hooks/apimerge.ts kept at
#             hand: a pull request's merge address in a        hooks/mod-kit/apimerge.ts (#4788: so scope
#             pattern (pulls\/...\/merge), or the merging      modes' overnight judge and the bigger is
#             mutation's name (mergePullRequest)               better guard's merge hold read a merge
#                                                               sent through the API one way)
#   unanswered-read                                             askedTwice from the copy of hooks/reask.ts
#             reading by hand that a call to another mod's     kept at hooks/mod-kit/reask.ts (#3673: which
#             noun went unanswered: a pattern written in       failure is asked again, how often in one
#             place, or text handed to RegExp or a string      call, and what a silence then says, is
#             search (written in place, joined by +, or a      decided in one place). Told by trying each
#             const of the file), that finds Claude Code's     against that sentence, not by a spelling.
#             sentence and no other sharing its words          Not followed: text built at run time
#   press  a hooks file with a ui.press hook that names      on('modkit.press', ...): a click and a typed
#             mod-kit anywhere (any line, or a constant)        /press both raise it, so a button drawn as
#                                                               "type: /press <mod> <button>" where a click
#                                                               cannot land (#939) is never answered by a
#                                                               click alone
#
# And one a mod drawing its own Button must ASK (#939):
#   button    a hooks file drawing `<Button` must ask           draw the Button only where it answers true,
#             $.modkit.clickable in that file                   and say what to do instead elsewhere: the
#                                                               terminal reports clicks only fullscreen, and
#                                                               Apple Terminal only while a per tab switch
#                                                               no mod can read is on
#
# No mod holds a known exception: the last, scope-modes' gh argument reader, moved into mod-kit in
# #961, so every copy fails the run.
#
# A mod's tests may read with mod-kit's own readers rather than a stand-in (#730: a stand-in split
# inside quotes): a test cannot import another mod's files, so each such file is a copy under the
# mod's tests/mod-kit, at the path it has in mod-kit. Every copy must match mod-kit's byte for byte,
# or its tests read with a reader mod-kit no longer has (L422); one that differs, or copies nothing,
# fails the run, naming the cp that brings it back.
#
# One part a mod's TESTS must take from mod-kit (#1484): Claude Code's core standing in, the
# tool.check chain a call is judged by before it runs. A test raising it itself (engine.tool.check
# in its world) fails, naming the copy of mod-kit's tests/core.ts to use instead.
#
# And one every mod's tests, mod-kit's own included, must take from mod-kit (#1577): `test` itself,
# from mod-kit's tests/hang-ceiling.ts, whose limit per test only a hang reaches. The runner's own
# `test` gives each test 5,000 ms of wall clock (its setting, not a measurement) and has no file
# wide or global setting, so a file
# taking it from 'claude-code/testing' is judged by how busy the Mac is. Read by ts_source.py
# kit-test-takers, comments taken out, in any spelling of the import.
# With it (#1778), a stand-in that never answers: it comes from the same file's never(), which every
# test ends as it ends, so a mod test hand rolling a promise that never settles fails, by file and
# line, since such a hook outlives its test and finishes inside a later one.
# And no mod test waits on REAL time (#1789): the runner gives every hook 10,000 ms of real time,
# which the test clock never moves (measured on 2026-10-26: a held stand-in was cut at 10,014 to
# 10,028 ms, while a test clock moved 21 minutes past one in 220 ms), so a real timer past a 100 ms
# floor (a setting, not a measurement), Bun.sleep,
# Atomics.wait or timers from timers/promises in any mod's tests fails, by file and line, naming
# mock.clock and the condition itself instead (L290, L524). Read by ts_source.py real-waits.
#
# One part of mod-kit a mod must hold at RUN time, not ask for (#1281): hooks/skew.ts, the reader of
# a call to another mod's noun that failed because the noun or member is not there. It cannot be a
# member of mod-kit's noun, since it is needed exactly when the mod-kit loaded in the session is the
# older copy. So a mod that reads such a failure keeps it at hooks/mod-kit/skew.ts and imports it,
# and no mod reads a TypeError itself (the missing-reader part). Files under a mod's hooks/mod-kit
# are copies of mod-kit's hooks, held byte for byte like the tests' copies, and are not scanned for
# the parts above, since they ARE them; a copy no hooks file imports fails, since it reads nothing.
# Another such run time part (#1765), the input-reader: reading each file a command reads (the write
# reader's `inputs`) by hand, a loop over `.inputs`. Three guards did, and one meeting /dev/stdin or
# a fifo waited for ever on it, so the call never ran; inputTexts in hooks/mod-kit/inputs.ts never
# opens a device or anything but a regular file. Reading only the inputs' names (a spread, a some)
# is not a read, and passes. And a third (#2039), the catch: a hook registered with
# `.catch(($, e, next) => ...)` answers straight through neverThrows from hooks/mod-kit/hold.ts on
# that line, since a catch that throws is a guard failing open; only the replay of a call already
# passed on may sit outside it, as `next.called ? next(e) : neverThrows(...)`. A catch that judges
# the call once more does that inside the 1,000 ms grace the engine gives a catch, and a catch cut at
# the grace lets the call run, so a rerun straight inside neverThrows, `neverThrows(() => hook($, e,
# next), ...)`, fails: it starts through withinGrace from the same hold.ts, which holds the call when
# too little of the grace is left (ask before saving's rerunInGrace in its rules.ts, tested there).
# Since #3655 a catch may instead answer straight through cutCall, cutCheck or cutOwn, which that
# hold.ts builds on neverThrows, where its file imports the name from ./mod-kit/hold.ts; a rerun
# handed to one as `work: () => hook($, e, next)` fails as the bare one does. Whether every tool
# hook HAS such a catch is tools/check-mod-guard-catch.sh's question, not this tool's.
#
# And one shared part every mod must USE rather than must not copy (#707):
#   screen    a mod that answers a tool call itself (returns     ask $.modkit.screen(e) first, and answer with
#             a result rather than calling next) keeps the      its refusal: mod-kit asks the secret guard
#             call from every guard beneath it, the secret      wherever its folder sorts
#             guard among them
# Each tool.call hook is read on its own (#732, L135): one that answers with a `result:` must ask
# $.modkit.screen in its own body, since a screen in the hook beside it covers nothing, and a hook
# whose body is a named function is read where that function is defined (one that cannot be found
# fails, never passes). A mod that shows a call's input and then refuses without a result is held by
# its own tests (ask before saving asks from classic.PreToolUse instead).
#
# Only each mod's hooks/ is read: its tests may stand in for mod-kit, since a mod cannot import
# another mod's files. Comments are taken out first, by tools/lib/ts_source.py, the one reader of
# source every mod scan shares, and what is left on each line is read (#732): a comment is code for
# nothing, so it is never taken for a copy or a screen, and code beside a comment is still read.
#
# Exit codes, each distinct (L11): 0 none found (the count is printed, L98), 1 a copy found, each
# named with its file and line, 2 the mods folder does not exist, 3 no python3 to read the source
# with (L490: never a pass over nothing read).
dir="${1:-}"
if [ -z "$dir" ] || [ ! -d "$dir" ]; then
  echo "check-mod-shared-parts: '${dir:-<none given>}' is not a folder, so nothing was checked." >&2
  exit 2
fi
dir="${dir%/}"
if ! command -v python3 >/dev/null 2>&1; then
  echo "check-mod-shared-parts: python3 is not installed, so no mod's source was read." >&2
  exit 3
fi
# Run isolated (python3 -I) every time: python then leaves the program's own folder off its search
# path, so a file beside it named for a module it imports (tools/lib/re.py) is never loaded in that
# module's place, and it ignores PYTHONPATH and the user's site packages (#3082).
TS_SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/ts_source.py"
# Each mod's hooks/ with its comments blanked, line for line, so every match names the real line.
stripped="$(mktemp -d "${TMPDIR:-/tmp}/check-mod-shared-parts.XXXXXX")" || exit 1
trap 'rm -rf "$stripped"' EXIT
if ! python3 -I "$TS_SOURCE" strip-hooks "$dir" "$stripped"; then
  echo "check-mod-shared-parts: a mod's source above could not be read, so it was not checked."
  exit 1
fi

# name|pattern|remedy. Patterns are extended regular expressions over each source line.
PARTS=(
  "reader|split\(/[^/]*&&|\$.modkit.commands({ command })"
  "quotes|=== '\"' \|\| [a-z]+ === \"'\"|\$.modkit.commands({ command })"
  "heredoc|<<\(\?!<\)|\$.modkit.commands({ command })"
  "card|[\"'\`]ToolResult[\"'\`]|\$.modkit.card({ toolUseId, title, lines }) (a guard's refusal: \$.modkit.blocked({ ... }))"
  "git|'--work-tree'|\$.modkit.git({ words })"
  "band|[\"'\`]AbovePrompt[\"'\`]|\$.modkit.bandRow({ ... })"
  "pane|strikethrough=\{[^}]*\.strikethrough\}|'\\\\u2502'|'│'|\$.modkit.pane({ mod, id, lines, frame }) (the band: \$.modkit.bandRow)"
  "send|\|\| *['\"]no reason given['\"]|\.isDelivered\) *return|a plain \$.session.send (mod-kit tries every mod's refused send once more)"
  "write-reader|['\"]tee['\"]|\$.modkit.writes({ command, cwd, home })"
  "working-tree|[\"'\`/]\\.git([\"'\`/]|\$)|\$.modkit.workingTree({ path })"
  "program-reader|child_process|subprocess|nodejs|the language, program and verdict on each command \$.modkit.pipeline({ command }) gives"
  "remote-reader|\\\\\\.git(\\\$|\\)\\?)|github\\\\\\.com\\[|\\[(/:|:/)\\]|\$.modkit.repo({ root, remote }) (its github and name), or \$.modkit.ghRepo({ spelling }) for a repository as gh spells one"
  # #3333: --show-current ends where the option does, so git rebase and git am's --show-current-patch,
  # which prints a stopped move's patch and reads no branch, is not taken for one.
  "branch-reader|--show-current([^-[:alnum:]_]|\$)|--abbrev-ref|symbolic-ref|origin/HEAD|\\\\d\\{2,6\\}|\$.modkit.branch({ path }) (its branch, default branch, main working tree and issues)"
  "link-reader|github\\\\\\.com\\\\/[([]|\$.modkit.linkRepo({ link })"
  "dans-words|[\"'\`]composer[\"'\`]|\$.modkit.isDans({ origin })"
  "merge-helper|merge-when-ready\\\\\\.sh|[\"'\`/]merge-when-ready\\.sh[\"'\`/)]|\$.modkit.mergeHelper(command) (whether a line is the installed helper typed plainly: plainHelperLine from the copy of hooks/helperline.ts kept at hooks/mod-kit/helperline.ts)"
  "goal-reader|[\"'\`]goal_status[\"'\`]|\$.modkit.goal({ transcript })"
  "typed-answer|typed answer was not recorded|\$.modkit.typedAnswer({ guard, typed, still, again })"
  "python-text|\\.repeat\\(3\\)|'\"\"\"'|\"'''\"|\\[fFtT\\]|\$.modkit.pythonText({ code })"
  "login-file|[\"'\`/]\\.claude\\.json[\"'\`]|\$.modkit.account()"
  "login-follower|command: *[\"'\`]login[\"'\`]|on('modkit.login', ...), which mod-kit raises with the account a /login landed on"
  "missing-reader|instanceof TypeError|missingOf(err) (errorText, skewNews) from the copy of hooks/skew.ts kept at hooks/mod-kit/skew.ts"
  "input-reader|of [^ ;()]*\\.inputs\\)|inputTexts from the copy of hooks/inputs.ts kept at hooks/mod-kit/inputs.ts, which never opens a device or a fifo"
  # #2150: a pattern reading the engine's "<mod>: $.noun.member: " prefix off an error. errorText says
  # such a failure in words without it, and errorCode gives its code to a caller deciding by it.
  "engine-prefix|: \\\\\\\$\\\\\\.|errorText(err, mod) (errorCode(err) for its code) from the copy of hooks/skew.ts kept at hooks/mod-kit/skew.ts, which says an engine call's failure in words without its prefix"
  # #2467: a quoted string that is not shell, or a YAML flow list, read by hand: YAML's '' escape
  # undone (/''/g), a single quoted YAML scalar matched by a pattern ('(?:''|), or a string walked to
  # the quote it opened with (] === q)). These are the spellings the two copies used, not every one.
  "quoted-reader|/''/g|'\\(\\?:''\\||\\] === (q|quote)\\)|quotedEnd, yamlScalar and yamlFlowList from the copy of hooks/quoted.ts kept at hooks/mod-kit/quoted.ts"
  # #2992: a patch read by hand, by the spellings the two copies used: git's diff line, a +++ header
  # as a quoted string, a hunk header matched from a line's start, or git's binary patch line.
  "patch-reader|diff --git|[\"'\`]\\+\\+\\+ |\\^@@|GIT binary patch|readPatch, patchFiles, patchPlacing, placedName and patchedPaths from the copy of hooks/patch.ts kept at hooks/mod-kit/patch.ts"
  # #3022: a script's own variables read by hand, by the spellings the design round guard used: a bare
  # mktemp substitution matched by a pattern (mktemp(?: -d)?), or its own folder by naming BASH_SOURCE.
  "script-vars|mktemp\\(\\?: -d\\)\\?|BASH_SOURCE|tempWord, madeTemp, freshTemp, ownFolderPath and withoutOwnFolder from the copy of hooks/scriptvars.ts kept at hooks/mod-kit/scriptvars.ts"
  # #3190: the keys Claude Code carries beside a call's own arguments, taken off by hand: a line naming
  # both agentId and consent, as every copy did (a destructure, or a list of the keys). Reading one key
  # alone, such as whether a call came from a subagent, is another question and passes.
  "engine-keys|agentId.*consent|consent.*agentId|toolArgs (a key it takes off that is wanted, such as tool_use_id, read from the event itself) from the copy of hooks/toolargs.ts kept at hooks/mod-kit/toolargs.ts"
  # #4788: a merge sent through GitHub's API read by hand, by the spellings scope-modes used: a
  # pull request's merge address in a pattern (pulls\/...\/merge), or the merging mutation's name.
  "api-merge|mergePullRequest|pulls\\\\/[^ ]*\\\\/merge|apiMerges(api) and namesApiMerge(text) from the copy of hooks/apimerge.ts kept at hooks/mod-kit/apimerge.ts"
)

n=0
failed=0
for d in "$dir"/*/; do
  [ -f "$d.claude-plugin/plugin.json" ] || continue
  n=$((n + 1))
  name="$(basename "$d")"
  # hang ceiling (#1577): every test file, mod-kit's own included, takes `test` from mod-kit's
  # tests/hang-ceiling.ts, never from 'claude-code/testing' itself, whose 5,000 ms per test has no
  # file wide or global setting and so judged how busy the Mac was (twenty copies of mod-kit's tests
  # under load failed 20 of 20 on 2026-10-23, nothing broken). Any spelling of the import is read:
  # on one line or across lines, renamed, or the whole module; a type alone is not a test.
  # Exit 1 is a file it could not read, named among the lines; any other exit is the reader broken.
  takers="$(python3 -I "$TS_SOURCE" kit-test-takers "${d%/}")"; rc=$?
  if [ "$rc" -gt 1 ]; then
    failed=1
    echo "check-mod-shared-parts: $name's source could not be read for where its tests take test from (the reader exited $rc), so it was not checked."
  fi
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    failed=1
    if [ "${h% (cannot be read:*}" != "$h" ]; then
      echo "check-mod-shared-parts: $name's $h, so where it takes test from was not checked."
    elif [ "$name" = mod-kit ]; then
      echo "check-mod-shared-parts: mod-kit's $h takes test from 'claude-code/testing' itself, so its 5,000 ms per test judges how busy the Mac is: import { test } from './hang-ceiling.ts', whose limit only a hang reaches."
    else
      echo "check-mod-shared-parts: $name's $h takes test from 'claude-code/testing' itself, so its 5,000 ms per test judges how busy the Mac is: take it from a copy of mod-kit's tests/hang-ceiling.ts, whose limit only a hang reaches (cp \"$dir/mod-kit/tests/hang-ceiling.ts\" \"${d%/}/tests/mod-kit/tests/hang-ceiling.ts\", then import { test } from './mod-kit/tests/hang-ceiling.ts')."
    fi
  done <<< "$takers"
  # never (#1778): a stand-in that never answers comes from the hang ceiling's never(), which every
  # test ends as it ends. A hand rolled promise that never settles outlives its test: the engine cuts
  # its hook off about five seconds of real time later, and what the mod does then runs inside
  # whichever test is running, which failed the job watcher's tests at random under load. The copies
  # under a mod's tests/mod-kit are mod-kit's own, read there.
  never_from=./mod-kit/tests/hang-ceiling.ts
  [ "$name" = mod-kit ] && never_from=./hang-ceiling.ts
  rolled="$(grep -rnE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit -- 'new Promise(<[^>]*>)?\( *\( *\) *=> *(undefined|\{ *\}) *\)' "${d%/}/tests" 2>/dev/null)"
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    failed=1
    rel="${h#"${d%/}/"}"; file="${rel%%:*}"; rest="${rel#*:}"
    echo "check-mod-shared-parts: $name's $file:${rest%%:*} hand rolls a promise that never settles, which outlives its test and finishes inside a later one: use never() from $never_from, which every test ends as it ends."
  done <<< "$rolled"
  # real waits (#1789): Claude Code's test runner gives every hook 10,000 ms of real time (its
  # HookBudget setting, not a measurement), which the test clock never moves, and cuts a held
  # stand-in off there (seen on 2026-10-26), so a mod test waiting on real time is
  # judged by how busy the Mac is (L290). Read by ts_source.py real-waits, comments and strings out:
  # a timer past a small floor (a yield to the event loop passes), Bun.sleep, Atomics.wait, or timers
  # from timers/promises. Exit 1 is a file it could not read, named among the lines.
  waits="$(python3 -I "$TS_SOURCE" real-waits "${d%/}")"; rc=$?
  if [ "$rc" -gt 1 ]; then
    failed=1
    echo "check-mod-shared-parts: $name's tests could not be read for waits on real time (the reader exited $rc), so they were not checked."
  fi
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    failed=1
    at="${h%%$'\t'*}"; what="${h#*$'\t'}"
    case "$what" in
      'cannot be read:'*) echo "check-mod-shared-parts: $name's $at $what, so whether it waits on real time was not checked." ;;
      *) echo "check-mod-shared-parts: $name's $at waits on real time ($what), which a busy Mac stretches toward the 10,000 ms of real time Claude Code gives each hook and the test clock never moves: move the time the mod sees with mock.clock(on) and clock.advance, and wait on the condition itself, never a time (L290)." ;;
    esac
  done <<< "$waits"
  returned="$(python3 -I "$TS_SOURCE" returned-notes "${d%/}")"; rc=$?
  if [ "$rc" -gt 1 ] || [[ "$returned" != *$'read\thooks='* ]]; then
    failed=1
    echo "check-mod-shared-parts: $name could not be read for notes added to a submitted message's result (the reader exited $rc), so it was not checked."
  fi
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    at="${h%%$'\t'*}"; what="${h#*$'\t'}"
    [ "$at" = read ] && continue
    failed=1
    case "$what" in
      'cannot be read:'*) echo "check-mod-shared-parts: $name's $at $what, so whether its note on a submitted message reaches the session was not checked." ;;
      stand-in) echo "check-mod-shared-parts: $name's $at is a stand-in for Claude Code that hands a submitted message's context back, which Claude Code does not, so a note that never reaches the session passes its tests: return { text: e.text } and record e.context where the test reads it (#6182)." ;;
      *) echo "check-mod-shared-parts: $name's $at adds a note to what next returned for a submitted message, which Claude Code drops, so it never reaches the session: hand it down instead, next({ ...e, context: [...(e.context ?? []), note] }) (#6182)." ;;
    esac
  done <<< "$returned"
  # uncounted patterns (#3924): a file that imports counted() hands every pattern it runs through
  # it, so its tests count the steps each takes, which the Mac's load cannot move as it moves a time.
  # A pattern run without it is work no count sees. Read by ts_source.py uncounted-patterns, whose
  # last line lists the files under the rule; exit 1 is a file it could not read.
  uncounted="$(python3 -I "$TS_SOURCE" uncounted-patterns "${d%/}")"; rc=$?
  if [ "$rc" -gt 1 ] || [[ "$uncounted" != *$'counted\t'* ]]; then
    failed=1
    echo "check-mod-shared-parts: $name could not be read for patterns run without counted() (the reader exited $rc), so it was not checked."
  fi
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    at="${h%%$'\t'*}"; what="${h#*$'\t'}"
    [ "$at" = counted ] && continue
    failed=1
    case "$what" in
      'cannot be read:'*) echo "check-mod-shared-parts: $name's $at $what, so whether it runs a pattern without counted() was not checked." ;;
      *) echo "check-mod-shared-parts: $name's $at $what, so no test counts the steps it takes: write it on counted(...) where it runs, as every other pattern in that file is." ;;
    esac
  done <<< "$uncounted"
  [ "$name" = mod-kit ] && continue
  [ -d "$d/hooks" ] || continue
  sd="$stripped/$name/"
  for part in "${PARTS[@]}"; do
    label="${part%%|*}"; rest="${part#*|}"; pattern="${rest%|*}"; remedy="${rest##*|}"
    hits="$(grep -rnE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' --exclude-dir=mod-kit -- "$pattern" "$sd/hooks" 2>/dev/null)"
    [ -n "$hits" ] || continue
    failed=1
    while IFS= read -r h; do
      echo "check-mod-shared-parts: $name keeps its own $label at ${h#"$sd"}: use $remedy from mod-kit instead."
    done <<< "$hits"
  done
  # unanswered read (#3673): Claude Code fails a call to another mod's noun that got no answer in
  # the words "<noun>: <mod> did not answer within <n>ms", and which failure is asked again, and how
  # often in one call, is decided once, in askedTwice. Read by ts_source.py unanswered-readers, not
  # by a pattern over lines: it tries every pattern and every search text in the mod's hooks against
  # that sentence and against others that share its words, so a reader is told by what it finds,
  # however it is spelled, and a mod that only says the words, or reads another service's, passes.
  # What it does not follow is said where it is written (L400). Exit 1 is a file it could not read,
  # named among the lines. Exit 1 with no such line is the reader broken, as any other exit is: an
  # uncaught Python error ends in 1 too and prints no line, and that is no mod with nothing to name.
  readers="$(python3 -I "$TS_SOURCE" unanswered-readers "${d%/}")"; rc=$?
  if [ "$rc" -gt 1 ] || { [ "$rc" -eq 1 ] && [[ "$readers" != *$'\tcannot be read:'* ]]; }; then
    failed=1
    echo "check-mod-shared-parts: $name's hooks could not be read for a reader of an unanswered call of its own (the reader exited $rc), so they were not checked."
  fi
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    failed=1
    at="${h%%$'\t'*}"; what="${h#*$'\t'}"
    case "$what" in
      'cannot be read:'*) echo "check-mod-shared-parts: $name's $at $what, so whether it reads an unanswered call itself was not checked." ;;
      *) echo "check-mod-shared-parts: $name keeps its own unanswered-read at $at ($what): use askedTwice(() => \$.noun.member(...), mod, call), which asks a read left unanswered once more and gives one call one second ask in all, from the copy of hooks/reask.ts kept at hooks/mod-kit/reask.ts from mod-kit instead." ;;
    esac
  done <<< "$readers"
  # copies (#712, #730): each file under the mod's tests/mod-kit is a copy of mod-kit's own, byte for
  # byte, so its tests read with the reader every mod uses.
  if [ -d "$d/tests/mod-kit" ]; then
    copied="$(cd "$d/tests/mod-kit" && find . -type f | sed 's#^\./##' | sort)"
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      if [ ! -f "$dir/mod-kit/$rel" ]; then
        failed=1
        echo "check-mod-shared-parts: $name's tests/mod-kit/$rel copies no file of mod-kit's, so it stands in for nothing: delete it."
      elif ! cmp -s "$d/tests/mod-kit/$rel" "$dir/mod-kit/$rel"; then
        failed=1
        echo "check-mod-shared-parts: $name's tests/mod-kit/$rel differs from mod-kit's own, so its tests read with a reader mod-kit no longer has: cp \"$dir/mod-kit/$rel\" \"${d%/}/tests/mod-kit/$rel\""
      fi
    done <<< "$copied"
  fi
  # core (#1484): Claude Code's core stands in for a guard's tests once, as standInCore in mod-kit's
  # tests/core.ts. Five tests each raised the tool.check chain themselves from a tool.call hook, and
  # when 2.1.307's test kit began raising it before any such hook, four of them judged every call
  # twice. The spelling every copy had is caught (engine.tool.check, the engine handed to the
  # world); a test's own query ($.tool.check) is not, and nor is a line that is wholly a comment.
  if [ -d "$d/tests" ]; then
    while IFS= read -r h; do
      [ -n "$h" ] || continue
      line="${h#*:*:}"
      case "$(printf '%s' "$line" | sed 's/^[[:space:]]*//')" in '//'*|'*'*) continue ;; esac
      failed=1
      at="${h%:"$line"}"
      echo "check-mod-shared-parts: $name raises the tool.check chain its own way at ${at#"${d%/}"}: use standInCore(engine, on) from a copy of mod-kit's tests/core.ts (cp \"$dir/mod-kit/tests/core.ts\" \"${d%/}/tests/mod-kit/tests/core.ts\"), which raises it only for a call the test kit has not already checked."
    done <<< "$(grep -rnE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit 'engine\.tool\.check\(' "${d%/}/tests" 2>/dev/null)"
  fi
  # run time copies (#1281): each file under the mod's hooks/mod-kit is a copy of mod-kit's hooks.
  if [ -d "$d/hooks/mod-kit" ]; then
    copied="$(cd "$d/hooks/mod-kit" && find . -type f | sed 's#^\./##' | sort)"
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      if [ ! -f "$dir/mod-kit/hooks/$rel" ]; then
        failed=1
        echo "check-mod-shared-parts: $name's hooks/mod-kit/$rel copies no file of mod-kit's hooks, so it stands in for nothing: delete it."
      elif ! cmp -s "$d/hooks/mod-kit/$rel" "$dir/mod-kit/hooks/$rel"; then
        failed=1
        echo "check-mod-shared-parts: $name's hooks/mod-kit/$rel differs from mod-kit's own, so it reads with a reader mod-kit no longer has: cp \"$dir/mod-kit/hooks/$rel\" \"${d%/}/hooks/mod-kit/$rel\""
      fi
    done <<< "$copied"
  fi
  # The reader of a missing noun or member (#1281): a copy kept is a copy used.
  if [ -f "$d/hooks/mod-kit/skew.ts" ] && ! grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit "from [\"'\`]\./mod-kit/skew(\.ts)?[\"'\`]" "$sd/hooks" 2>/dev/null; then
    failed=1
    echo "check-mod-shared-parts: $name keeps hooks/mod-kit/skew.ts but no hooks file imports it, so it reads nothing: read a failed call to another mod's noun with its missingOf(err) or errorText(err, '$name'), or delete the copy."
  fi
  # picker answers (#3321): a mod whose hooks name Claude Code's question dialog and read the answers
  # it hands back acts on what Dan chose there, and his answer covers only text he could read. Its
  # dialog cuts a question at 2,000 characters and draws some characters and markup as nothing, so
  # such a mod first judges the whole call with askFault from the copy of mod-kit's hooks/shown.ts,
  # the one check of text a person approves in a picker, and does not act on a picker that fails.
  # Told by the state reached, the read of `answers`, never by one layout of the hook (L247), and
  # with comments taken out, so only code counts. What this does NOT cover, said here so a pass is
  # not read as more than it is (L400): a question a mod asks itself through $.ui.ask, whose answer
  # comes back as the call's own value and which the next rule holds to the recorder instead (its
  # size is recorded, and no limit is put on it until the numbers are read, #3321), and a hook
  # that is no mod (the database approvals, which call the same check through
  # payload/hooks/lib/picker-check.mjs and are held by their own suites).
  if grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit 'AskUserQuestion' "$sd/hooks" 2>/dev/null \
    && grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit '\.answers\b|\banswers\?\.' "$sd/hooks" 2>/dev/null; then
    if ! grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit "import \{[^}]*\baskFault\b[^}]*\} from [\"'\`]\./mod-kit/shown(\.ts)?[\"'\`]" "$sd/hooks" 2>/dev/null \
      || ! grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit '\baskFault\(' "$sd/hooks" 2>/dev/null; then
      failed=1
      echo "check-mod-shared-parts: $name reads the answers of an AskUserQuestion picker and never judges the call with askFault, so Dan's answer can be acted on over text he could not read (cut by the dialog, or holding what is drawn as nothing): import askFault from the copy of hooks/shown.ts kept at hooks/mod-kit/shown.ts (cp \"$dir/mod-kit/hooks/shown.ts\" \"${d%/}/hooks/mod-kit/shown.ts\"), hand it the call as the dialog will get it, and refuse or leave unrecorded a picker it faults, before his answer is read."
    fi
  fi
  # own dialog (#3321; Dan, 2026-11-21: "Record, then decide"): a question a mod asks Dan itself,
  # through its own dialog ($.ui.ask), is in no session record, so its size is recorded as it is
  # asked, and it reaches picker manners like a session's picker, so the mod keeps the dialog in
  # its own $.state while it is open. Both happen in one place, recordedAsk in the copy of mod-kit's
  # hooks/asked.ts, which is handed the dialog as its `ask:` member. So every line that calls the
  # dialog is that member, in a mod that imports and calls the recorder. Told from the stripped
  # copy, so a comment naming the dialog asks nothing.
  asklines="$(grep -rnE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit '\.ui\.ask\(' "$sd/hooks" 2>/dev/null)"
  if [ -n "$asklines" ]; then
    if printf '%s\n' "$asklines" | command grep -qvE '\bask: \([^()]*\) => \$\.ui\.ask\(' \
      || ! grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit "import \{[^}]*\brecordedAsk\b[^}]*\} from [\"'\`]\./mod-kit/asked(\.ts)?[\"'\`]" "$sd/hooks" 2>/dev/null \
      || ! grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit '\brecordedAsk\(' "$sd/hooks" 2>/dev/null; then
      failed=1
      echo "check-mod-shared-parts: $name asks Dan through its own dialog (\$.ui.ask) past mod-kit's recorder, so the question's size is recorded nowhere and picker manners takes it for a session's picker: ask through recordedAsk from the copy of hooks/asked.ts kept at hooks/mod-kit/asked.ts (cp \"$dir/mod-kit/hooks/asked.ts\" \"${d%/}/hooks/mod-kit/asked.ts\"; it imports the copy of hooks/shown.ts beside it), handing it the dialog as the one line \`ask: (question, options) => \$.ui.ask(question, options)\`, and call the dialog nowhere else."
    fi
  fi
  # A mod that asks through the recorder is one of the three places that must name it: the
  # recorder's OWN_ASKERS, the mod's own state (the key `asking` under its own name, which only it
  # can write), and picker manners' read of that state, spelled as a literal there because the
  # engine wants it so. One missing and the mod's question is refused as a session's picker would
  # be, or never told apart, with nothing saying so (a hand kept list, L96).
  if grep -rqE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit '\brecordedAsk\(' "$sd/hooks" 2>/dev/null; then
    askers="$(sed -n "s/^export const OWN_ASKERS = \[\(.*\)\] as const.*/\1/p" "$dir/mod-kit/hooks/asked.ts" 2>/dev/null | tr -d "' " | tr ',' '\n')"
    if ! printf '%s\n' "$askers" | grep -qxF -- "$name"; then
      failed=1
      echo "check-mod-shared-parts: $name asks through the recorder and is not among OWN_ASKERS in mod-kit's hooks/asked.ts, so nothing says a reader must look at its state: add '$name' there, refresh each mod's copy of that file, and give picker manners its read."
    fi
    if ! grep -rqF --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit -- "plugin: '$name', key: 'asking'" "$sd/hooks" 2>/dev/null; then
      failed=1
      echo "check-mod-shared-parts: $name asks through the recorder and keeps no state of its own for its open dialogs, so nothing tells its question from a session's picker: hand the recorder \`own\` as a read and a write of { plugin: '$name', key: 'asking' }, declared in the mod's own contract."
    fi
    if [ -d "$dir/picker-manners/hooks" ] && ! grep -rqF --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit -- "plugin: '$name', key: 'asking'" "$stripped/picker-manners/hooks" 2>/dev/null; then
      failed=1
      echo "check-mod-shared-parts: $name asks through the recorder and picker manners never reads its state, so its question that names an issue and fails the reading limits is refused as a session's picker would be: add a read of { plugin: '$name', key: 'asking' } to ownDialog in picker manners' hooks/register.ts."
    fi
  fi
  if [ "$name" = picker-manners ]; then
    askers="$(sed -n "s/^export const OWN_ASKERS = \[\(.*\)\] as const.*/\1/p" "$dir/mod-kit/hooks/asked.ts" 2>/dev/null | tr -d "' " | tr ',' '\n')"
    while IFS= read -r read_of; do
      [ -n "$read_of" ] || continue
      if ! printf '%s\n' "$askers" | grep -qxF -- "$read_of"; then
        failed=1
        echo "check-mod-shared-parts: picker-manners reads $read_of's state for its own dialogs, and the recorder names no such mod (OWN_ASKERS in mod-kit's hooks/asked.ts), so the read tells nothing apart: name the mod there once it asks through the recorder, or delete the read."
      fi
    done <<< "$(grep -rhoE --include='*.ts' --include='*.tsx' --exclude-dir=mod-kit "plugin: '[a-z0-9-]+', key: 'asking'" "$sd/hooks" 2>/dev/null | sed -E "s/^plugin: '([a-z0-9-]+)'.*/\1/" | sort -u)"
  fi
  # catch (#2039): a hook's registration catch, `.catch(($, e, next) => ...)`, is the guard's last
  # word on a call, and one that throws leaves the call unheld. Each answers straight through
  # neverThrows from the copy of mod-kit's hooks/hold.ts, on the same line, so this line scan can hold
  # it. The one thing allowed before it is the replay of a call already passed on, written
  # `next.called ? next(e) : neverThrows(...)`: that call has already run, so the tool's own failure
  # must reach Claude rather than a refusal saying it did not run. Every catch before next goes
  # through neverThrows. A promise's own catch takes an error, never `$`, and is not matched.
  #
  # Since #3655 the same file builds the whole catch of a tool hook, and a catch may answer straight
  # through one of those instead, `.catch(($, e, next) => cutCall(...))`, cutCheck or cutOwn, which
  # run whatever the guard hands them inside neverThrows. That spelling is the kit's only where the
  # name is the kit's, so the file must import it, under its own name, from ./mod-kit/hold.ts: a
  # function of the mod's own called cutCall, or another import renamed to it, is a mod's own catch.
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    failed=1
    echo "check-mod-shared-parts: $name keeps its own catch at ${h#"$sd"}: a guard's catch that throws holds nothing, so answer straight through neverThrows(work, fallback, last), with only a replay after next() allowed outside it as next.called ? next(e) : neverThrows(...), or straight through cutCall, cutCheck or cutOwn, from the copy of hooks/hold.ts kept at hooks/mod-kit/hold.ts, on the catch's own line."
  done <<< "$(grep -rnE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' --exclude-dir=mod-kit '\.catch\((async )?\(\$' "$sd/hooks" 2>/dev/null | grep -vE '\.catch\((async )?\(\$[^)]*\) *=> *((next\.called \? next\(e\) : )?neverThrows|cut(Call|Check|Own))\(')"
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    kit="$(printf '%s\n' "$h" | sed -E 's/.*\.catch\((async )?\(\$[^)]*\) *=> *(cut(Call|Check|Own))\(.*/\2/')"
    tr '\n' ' ' < "${h%%:*}" | grep -qE "import *\{([^}]*,)? *$kit *(,[^}]*)?\} *from *['\"]\./mod-kit/hold(\.ts)?['\"]" && continue
    failed=1
    echo "check-mod-shared-parts: $name keeps its own catch at ${h#"$sd"}: it answers through a $kit that its file does not import, under that name, from ./mod-kit/hold.ts, so it is not the shared catch: import { $kit } from './mod-kit/hold.ts', the copy of hooks/hold.ts kept at hooks/mod-kit/hold.ts."
  done <<< "$(grep -rnE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' --exclude-dir=mod-kit '\.catch\((async )?\(\$[^)]*\) *=> *cut(Call|Check|Own)\(' "$sd/hooks" 2>/dev/null)"
  # grace (#2039): a catch that judges the call once more, `neverThrows(() => hook($, e, next), ...)`,
  # runs the hook's whole judgement inside the 1,000 ms the engine gives a catch (its next.budget,
  # read 2026-11-05), and a catch cut at
  # that grace lets the call RUN. So such a rerun starts only through withinGrace from the same copy
  # of hold.ts, which holds the call when too little of the grace is left, or through a function of
  # the guard's own built on it (ask before saving's rerunInGrace). A catch answering only a refusal
  # does no slow work and is not matched. The shared catches of #3655 take the same rerun as the
  # `work` they are handed, `cutCall(mod, e, next, { work: () => hook($, e, next) })`, and run it
  # inside neverThrows, so that spelling is held to the same rule.
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    failed=1
    echo "check-mod-shared-parts: $name reruns its hook in a catch at ${h#"$sd"} with no check of the time left: a catch cut at its 1,000 ms grace lets the call run, so start the rerun through withinGrace(next.budget, () => hook(\$, e, next), outOfTime) from the copy of hooks/hold.ts kept at hooks/mod-kit/hold.ts, with outOfTime refusing in the guard's own could not check words."
  done <<< "$(grep -rnE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' --exclude-dir=mod-kit '(neverThrows\(|\bwork *: *)(async )?\(\) *=> *[A-Za-z_][A-Za-z0-9_]*\(\$, *e, *next\)' "$sd/hooks" 2>/dev/null)"
  # press (#939): a file naming the ui.press event and mod-kit anywhere in its code, however the hook
  # is laid out: its call or its filter across lines, or the filter held in a constant (lessons review
  # of #957). A click alone reaches such a hook; mod-kit's typed /press raises modkit.press, which it
  # never sees. Comments are already taken out, so only code names them.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -qE "[\"'\`]mod-kit[\"'\`]" "$f" || continue
    failed=1
    while IFS= read -r h; do
      echo "check-mod-shared-parts: $name hooks ui.press for mod-kit's buttons at ${f#"$sd"}:${h%%:*}, which a click alone reaches: answer the press in on('modkit.press', ...) instead, which a typed /press reaches too."
    done <<< "$(grep -nE "[\"'\`]ui\.press[\"'\`]" "$f")"
  done <<< "$(grep -rlE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' "[\"'\`]ui\.press[\"'\`]" "$sd/hooks" 2>/dev/null)"
  # button (#939): a file drawing its own Button that never asks whether a click reaches it there.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -qE '\.modkit\.clickable\(' "$f" && continue
    failed=1
    while IFS= read -r h; do
      echo "check-mod-shared-parts: $name draws its own Button at ${f#"$sd"}:${h%%:*} but never asks \$.modkit.clickable(e) in that file, so it shows a button a click may not reach (Apple Terminal, the main screen): draw it only where that answers true, and say what to do instead elsewhere."
    done <<< "$(grep -nE '<Button\b' "$f")"
  done <<< "$(grep -rlE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' '<Button\b' "$sd/hooks" 2>/dev/null)"
  # screen (#707, per hook since #732): a tool.call hook answering with a result that never asks
  # mod-kit's screen in its own body.
  if ! found="$(python3 -I "$TS_SOURCE" unscreened "$d/hooks")"; then
    failed=1
    echo "check-mod-shared-parts: $name's tool.call hooks could not be read, so whether each asks \$.modkit.screen(e) first is not known."
    continue
  fi
  while IFS= read -r at; do
    [ -n "$at" ] || continue
    failed=1
    case "$at" in
      '?'*) echo "check-mod-shared-parts: $name's tool.call hook at /hooks/${at#?} answers through a named function that cannot be found in its file, so whether it asks \$.modkit.screen(e) first is not known: define it in the file that registers it." ;;
      *) echo "check-mod-shared-parts: $name answers a tool call itself in its tool.call hook at /hooks/$at but never asks \$.modkit.screen(e) first there, so the guards beneath it (the secret guard) never see that call: ask it before acting on the call, and answer with its refusal." ;;
    esac
  done <<< "$found"
done
echo "check-mod-shared-parts: $n mods checked in $dir"
exit "$failed"
