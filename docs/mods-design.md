# Mods: the settled design

The design decisions for Claude Code mods (milestone "Claude Code mods"), each settled with Dan
in a rendered design round or a one question picker, with its reason. A new mod starts from these
and settles its own surfaces in rounds of its own before it is built.

## Standing rules (every mod)

1. **Colour only for something Dan has to act on.** A notice Claude handles by itself is neutral
   grey. Settled 2026-10-03 in the guard rounds: asked to colour the blocked card, Dan asked
   whether a block needs anything from him, and on hearing it is a notice Claude works around, he
   chose grey and made it the rule for every mod. What waits on Dan takes amber: the lead line of a
   question, a handoff, a steps card or the held while away card (colour round, 2026-10-04, after
   Dan asked that the steps card not be grey "since it needs my action"). One amber line per
   surface: heading and next step both amber was too much (steps amber round), and the handoff's
   changed since lines are grey under its amber lead (handoff colour round, 2026-10-04). The one
   exception to one amber line per surface is the steps card's amber left edge beside its amber
   heading, which Dan asked for. The exceptions to colour only for action are separate, each
   recorded where it applies: the running PR, running job and kept job, the scope mode label, and
   the goals pane's state colours, and the status line's limit shares (amber past 70% on the 5 hour
   limit or 85% on the weekly, red at 100%, in the Status bar's Colour row).
2. **Plain wording.** A refusal says what was blocked and the safe way, in one or two short
   sentences: "Blocked: this would print GITHUB_TOKEN. Check it without printing: test -n, its
   length, or gh auth status." Settled 2026-10-03, then applied to every refusal and toast of the
   three guards at Dan's choice.
3. **Ask before focus moves.** Anything that brings an app forward is announced and waits for Dan
   (CLAUDE.md, and the keystroke guard enforces it).
4. **A mod's own `$` noun answers within 10 seconds.** Claude Code cuts a call to a plugin's noun
   off at 10 s: measured live on 2026-10-05 on 2.1.289 (#744), a probe plugin's `$.probe.wait` was
   rejected at 10,003 ms with "did not answer within 10000ms". `claude plugin test` does not apply
   that limit, so a noun that waits longer passes every test of its own and fails only in a
   session. So a noun never waits on a person (Dan's answer has no bound) or on anything else with
   no bound under 10 s: it answers at once, or settles from a timer under 10 s. A hook that must
   wait on Dan asks through an engine `$` call, which does not spend its budget, or refuses and lets
   the answer arrive later, as ask before saving does. `tools/check-mod-noun-waits.sh`, run by
   `tests/test-mods-fixtures.sh`, fails a mod whose noun's code waits on `$.ui.ask` or on a promise only a
   later event settles (its resolve kept, handed on or called back) with no timer under 10 s
   settling it in the same executor. Before #744 removed it, picker manners' `$.pickers.wait` failed
   it (`payload/mods/picker-manners/hooks/register.ts:89` at 53c803b, which `git show` still
   reproduces); in the tree, the `waits-in-map` fixture in `tests/test-mods-fixtures.sh` is that shape and
   fails it on every run. Since #756 it also follows a promise made outside a noun's code (in
   another hook) and kept in a variable, map or list a noun reads, and counts a wait bounded when
   the noun races it against a timer under 10 s made in another executor, a helper's included.
   A noun's 10 s does not stop while its own `$` calls are in flight, unlike a hook's budget:
   measured live on 2026-10-05 (2.1.289, #756), a noun whose only wait was
   `$.process.run(['/bin/sleep', '13'])` was rejected at 10,003 ms, like the 13 s timer control at
   10,002 ms. So `$.ui.ask` in a noun is always cut, and so is any other slow `$` call there.
   Since #802 the check names those too: a noun's own `$.process.run` with no `timeoutMs` under
   10 s (none given waits up to Claude Code's 30 s default) and a `$.model.complete` with none under
   10 s (a completion can take a minute), unless the noun races it against a shorter timer. Its first run found two in session-registry's
   engine.create code (a save's `mv` and the repository root lookup), now bounded at 5 s.

   A hook's 10 s on `tool.call` and `tool.check`, measured live (#3627) on 2026-11-25 on Claude Code
   2.1.332: headless sessions with a probe mod and the scripted stand in model, one Bash call each,
   at least 3 samples per case, on a Mac at a load average of 83 to 96 on 12 cores.
   - **It is 10 s for each hook, not for the call.** A call through a `tool.call` hook that waited
     7 s and a `tool.check` hook that waited 7 s was refused by the second hook every time (3 of 3 in
     the main session, 3 of 3 in a subagent), 14.6 s in all; the `tool.check` hook started with
     9,999 to 10,000 ms left. The `tool.call` hook's own clock stops while its `next(e)` runs, and
     `tool.check` runs inside that `next(e)`. One hook waiting 9.5 s was refused by it 3 of 3; one
     waiting 11 s was cut at 10.000 to 10.002 s, 6 of 6.
   - **A wait on a child process does not count; a `$.clock.sleep` and plain code do.** A hook
     whose wait was `$.process.run(['/bin/sleep', '11'])` still had 9,998 to 10,000 ms left after it
     and its refusal stood: 3 of 3 on `tool.call`, 3 of 3 on `tool.check`, 3 of 3 in a subagent, and
     6 s plus 6 s across the two hooks 3 of 3. Synchronous code that never yields has a shorter
     limit than the budget: a busy loop of 4 s and of 5.5 s finished (3 of 3 each), but one of 11 s
     was stopped at about 6.0 s, every time, with "no answer to a heartbeat within 5000ms: the
     hooks worker is wedged (a hook spinning without yielding)".
   - **A hook cut with no `.catch` lets the call run unjudged.** The debug log says
     "hook failed: probe-nocatch: errorKind=HooksError errorChars=23 (tool.call; skipped; what is
     below it ran in its place)" and "probe-nocatch: tool.call hook skipped: ran past its 10s budget"
     (`tool.check` the same), the model is told nothing, and the Bash call ran: 6 of 6 in the main
     session, 6 of 6 in a subagent. A busy loop past the heartbeat is worse: "probe-nocatch was
     unloaded: it crashed the hooks worker", and the call ran 3 of 3. With a `.catch` that refuses,
     the cut asks it (`next.error.kind` `timeout`, or `throw` for the heartbeat) and its refusal
     stands, 9 of 9. A busy loop in a `tool.check` hook that has a `.catch` is not asked ("no .catch
     is asked after the hooks worker ended during tool.check: its caller is gone"), and the call
     ends as an error, "Error calling tool (Bash): no answer to a heartbeat within 5000ms: ...", and
     does not run, 3 of 3.
   - **A subagent's call is treated the same** in each case measured for one (3 samples each): a
     refusal at once, 7 s plus 7 s, an 11 s wait on a child process, and an 11 s cut with no
     `.catch` on either hook. The busy loop and the `.catch` cases were measured in the main
     session only.

   So every `tool.call` or `tool.check` hook that can refuse carries a `.catch` that refuses, and
   its own synchronous work stays well under 5 s. For a call that passes two judging hooks, as a
   Bash call covered by Dan's permanent words passes ask before saving's `tool.call` and then its
   `tool.check`, each 7 s constant is measured against that hook's own 10 s, so the two together
   may take up to 14 s of wall clock with neither cut, and the 11.3 s the fifth review of #3485 timed
   across both on the test clock would not be cut live. Time either hook spends waiting in a `$`
   call such as `$.process.run` costs it nothing, and both hooks have a `.catch` that refuses. Not measured: what an interactive session shows for a cut,
   whether a mod unloaded for wedging the worker stays unloaded for the rest of the session or takes
   other mods on the same worker with it, and a busy loop between 5.5 and 6 s.
5. **A mod that changes with a mod it depends on is loaded again after that one reloads (#960,
   #966).** Measured on
   2026-10-08 (2.1.294) with throwaway mods in a session of their own: when one pull changes mod-kit
   and a mod that starts hooking or calling something mod-kit only now provides, an open session can
   reload that mod first, against the old mod-kit, idle or at a busy turn's end whatever order the
   files were written in. Claude Code unloads it ("could not build $ ... unloaded" in the debug log,
   while the transcript's notice says the previous version stays loaded), its tools leave the
   session, and nothing retries it. A reload delivers `isInteractive` as the session's start did, so
   a mod gating its setup on it was not the cause, though it was the first suspect. mod-kit's
   `session.start`, at a reload, touches (`touch -c`, a time change alone) the manifest of every mod
   that depends on it and changed since mod-kit last started in that session, which Claude Code
   takes as a save and loads the mod again, now against the new mod-kit. Proven end to end on the
   real mod-kit the same day: the dependent was unloaded, mod-kit reloaded and touched it, and it
   loaded again with its tool.
   The same happens to a mod depending on another provider (session-registry, status-bar,
   is-it-live, addon-notes), measured the same day on 2.1.295 with a provider that does not depend
   on mod-kit and a mod depending on it alone: the dependent was unloaded, the provider reloaded,
   and `session.start` was raised for the provider alone, so nothing of mod-kit ran and the
   dependent stayed unloaded through the next turn (#966). Having each provider ask mod-kit from its
   own `session.start` would cover only the providers that remember to, and two of them do not
   depend on mod-kit at all, so mod-kit looks for every provider in one place instead: at each
   turn's start (`turn.start`, the look made once the turn has begun, so it holds nothing back), a
   provider whose files changed since the last look has reloaded (an idle session reloads at once,
   a busy one at its turn's end), and each mod depending on it that changed since that last look is
   touched the same way; a provider whose newest file is not older than the turn's start is still
   landing and is judged at the next look. Such a mod's tools come back at the end of the turn that
   looked. Proven the same day, idle and busy (a busy turn's end reloaded the dependent before its
   provider): the next turn's look touched the dependent and it loaded again with its tool. With
   twenty mod folders the look took about a tenth of a second. A mod whose touch fails is named in
   the session (by a turn's look only the first time) and tried again at the next look or mod-kit
   reload; a change in a folder beneath a module's `hooks` folder counts.
6. **A session fact lives in `$.state`, never only in the module (#1695, #1703).** The engine fires
   `session.start` once per process and then once per fresh load of a mod (a hot reload, which a
   sync pull of a changed mod causes), never at `/clear`, and runs the code again in a fresh module
   while the session goes on. So a second `session.start` is never a new session, and anything a
   mod keeps in a module variable is gone after a reload. A fact about the session (what it has
   recorded, counted, been told or asked, whether a turn runs) is kept in `$.state`, which the
   engine holds for the session across a reload; one that more than one hook or copy of the module
   changes is written by version and retried, so two writes at once lose neither. The retry lands
   in the same hook run because no read in a run is a snapshot, whatever the engine's type file says
   ("Every `get` of one dispatch reads one moment"): measured on 2026-10-25 on 2.1.310 (#1720), a
   read sees the run's own write and another dispatch's, and of two versioned writers racing in one
   tool.call hook run or one timer's dispatch the loser's second read saw the winner's write and its
   retry landed. `tests/test-state-snapshot.sh` holds that on the real engine and fails the day a
   later one makes a run's reads one snapshot, when a refused write would have to be carried to the
   next run instead. A module variable
   stays only for what a reload may lose: a cache filled from `$.state` (or from disk) at each start
   and written through, a flag that holds a notice to once (a reload says it once more at most), a
   timer (the engine cancels the old module's waits and each start arms them again), or the
   bookkeeping of a call still in flight (only the module awaiting it can finish it). A secret's
   value is never kept there: the secret guard keeps the paths of the `.env` files written, and
   reads them again. A mod's `session.start` puts its own module bookkeeping back to how a fresh
   module has it, so a test reloads a mod mid session by calling `session.start` a second time over
   the same `$.state`, and every fact moved by #1703 has such a test, seen failing first. The sweep
   of every mod, with each module variable that stays and why, is in the description of the pull
   request that closed #1703.
7. **Every hook at `tool.call` or `tool.check` ends in a catch built by mod-kit (#3655).** Claude
   Code cuts a hook at 10 s of its own time and skips one that throws, and a hook with no catch is
   then passed over: the call it was judging runs, and nothing reaches Claude or Dan. Measured for
   #3627 on 2026-11-25 on Claude Code 2.1.332 with a probe mod in headless sessions: a hook with no
   catch cut at 10 s let the call run in 6 of 6 runs, and a catch that refuses held it in 9 of 9.
   On that day 25 of the 34 such hooks in `payload/mods` had no catch (9 of 17 guards, 8 of 9 hooks
   answering a mod's own tool, all 8 watchers). A rule each mod must remember is one a mod leaves
   out (L621), so the catch is built in one file, mod-kit's `hooks/hold.ts`, which each mod keeps
   byte for byte at `hooks/mod-kit/hold.ts`, and every registration ends in one of four:
   - `.catch(($, e, next) => cutCall('the mod', e, next))` on a `tool.call` hook that can refuse or
     ask. Cut before it passed the call on, it refuses. Cut after, the call has already run, so it
     replays what the call settled to, since a refusal saying it did not run would be untrue.
   - `.catch(($, e, next) => cutCheck('the mod', next))` on a `tool.check` hook. Nothing has run at
     the check, so it always refuses.
   - `.catch(($, e, next) => cutOwn('the mod', next))` on a hook that answers the mod's own tool.
     Such a call was never one that ran unjudged (no hook answering it, it fails), so this adds no
     refusal: it says in the mod's name what happened and that part of the work may stand.
   - `.catch(watchesOnly)` on a hook that never refuses or asks, only records the call or adds to
     its result. It answers nothing, which the engine reads as the hook absent, so a watcher that
     is cut cannot refuse an ordinary call it was never judging.

   A cut guard says: "Blocked: the style check could not check this call (it ran out of time), so
   the call was refused and did not run. This is not a judgement of what the call does: send the
   same call again. If it keeps happening, tell Dan." It says "(it failed)" for a throw, and never
   quotes the failure's own words, which can hold the input the guard could not read, a secret
   included (the lessons review of #1298). For the heartbeat's throw it says "(Claude Code
   restarted the hooks worker every mod shares, which a slow hook in any mod can cause)" (#4591):
   the restart fails every hook in flight in every mod, so the guard whose catch answers is not
   shown to be the one that ran long, and is never said to have run out of time. A guard that does more in its catch (ask before saving
   judges the call once more inside the catch's 1,000 ms, five other mods answer in their own
   words) hands that in as `work`, `held` and `last`, and it runs inside `neverThrows` there, so a mod's
   own catch code can still never be the reason a call ran. The handler is written out at each
   registration because `claude plugin validate` takes only a function literal or the name of a
   function there (read on 2.1.332).

   Seen live on the same day and build, on scratch copies of this branch's mods with one line added
   to make the hook slow, loaded into a scratch HOME (3 samples each, load average 5 to 10 on 12
   cores): the style check's `tool.call` hook and the area check's `tool.check` hook, each asleep
   for 11 s, refused the call 3 of 3 in those words, where the same slowed copies of the code
   before this change let it run 3 of 3.

   Four things the engine does that shape this, each seen live that day except where it says not:
   - **A mod's hooks on one event fail as one, among those whose tool filter matches the call.**
     Whichever of them was cut, the engine asks the catches of those hooks in the order registered
     and takes the first answer (3 of 3: a slow second hook was answered by the first hook's
     catch; 3 of 3: a first catch answering nothing handed on to the second). The catch of a hook
     registered for other tools is never asked (3 of 3: a refusing catch on a `Read` hook,
     registered ahead of a slow `Bash` hook, was not asked about the Bash call, and the Bash hook's
     own catch answered). So one catch answers for another hook's failure only where both hooks
     match the call, which leaves two cases. A first hook with no tool filter matches every call,
     so one that judges only some calls says which with `mine`, and for any other call its catch
     answers nothing: the area check's and the design round guard's hooks for a subagent's call
     do. And a mod's own tool shares its calls with the mod's unfiltered watchers (manual steps,
     job watcher, is it live): where the watcher is what failed on a call to that tool, the
     tool's `cutOwn` answers "could not finish answering this call to its own tool", which is why
     those words claim neither that nothing was done nor that all of it was. An ordinary call
     never reaches a `cutOwn`.
   - **One guard's catch lets a cut call go on.** Where no matching catch answers, the hooks are read as
     absent and the call runs. A watcher's `watchesOnly` does that by design. On a hook that can
     refuse, a `mine` that says no is the one way its catch passes a cut call. Scope modes uses it for a `TaskStop` alone, by Dan's decision on #1495 (2026-10-22:
     "when scope modes' own check of a TaskStop errors, the stop is let through"), since stopping
     a job cannot break a mode and refusing the stop only keeps the job running. A cut `TaskStop`
     runs, as it did before this change; every other call scope modes is cut on is refused. This
     one is read in the test engine with a hook that throws (scope modes' `tests/cut.test.ts`),
     not in a live session.
   - **A hook that never yields is stopped at about 6 s, and what follows depends on the catch.**
     The hooks worker misses a heartbeat at 5 s and is replaced. A mod with a catch stays loaded,
     its catch refuses the call (3 of 3 on a probe, 3 of 3 on the style check), and it judges the
     next calls of the session as before (3 of 3). A mod with no catch is unloaded and judges
     nothing afterwards: the next call it would have refused ran, and it saw none of the three
     calls after the wedge (4 of 4; a longer session was not tried). Another mod on the same worker goes on judging
     either way (8 of 8). Where the wedging mod has no catch, the other mod's catch refuses the
     call that was in flight (4 of 4), which a lone mod with no catch let run (3 of 3 for #3627);
     where both have one, the mod loaded first answers (the bystander in 1 of 1, the wedging mod in
     3 of 3). So the refusal can name a guard that did nothing wrong. A hook of another mod in
     flight on the lost worker fails with it (mod-kit's `session.start` was skipped in 3 of the 3
     style check runs).
   - **The same cut reaches hooks this rule does not cover.** A `classic.Stop` hook that blocks,
     cut at 10 s with no catch, let the turn end unblocked 3 of 3. Apart from one at `classic.PreToolUse`, the classic check
     before a tool call, none of these lets a tool call run unjudged, a refusing catch at a stop can turn one slow hook into a loop of blocked stops,
     and one at a permission prompt would refuse a prompt Dan would have answered, so each is a
     decision of its own (#3655). `tools/check-mod-guard-catch.sh` holds them: a hook at
     `classic.PreToolUse`, `classic.UserPromptSubmit`, `classic.Stop`, `classic.SubagentStop`,
     `classic.PermissionRequest` or `classic.PermissionDenied` whose own lines can refuse (a
     block, a decision, a retry, as a key, and at `classic.PreToolUse` a deny or an ask, #4043)
     must end in a catch of the mod's own answered through `neverThrows`, or in the declared
     pass, and fails with neither. A hook there that only watches needs no catch and passes with
     none; a catch it keeps all the same must still be one of those two or `watchesOnly`. No
     hook is owed a catch. Four were, listed while pull requests open when the rule was written
     were rewriting their files: manual steps' and scope modes' hooks at a turn's end, and scope
     modes' hooks at a permission prompt and at a refused permission. Each now ends in its catch,
     described below. The list they were on is still inside the check (`CATCH_OWED` in
     `tools/lib/ts_source.py`, each entry a mod, event and issue) and holds no entry;
     `python3 -I tools/lib/ts_source.py owed-list` prints it, with a last line counting its
     entries. An entry there is an exemption Dan signs off, and
     `tests/test-mod-guard-catch.sh` fails any entry put on it, whichever hook it names. Nothing
     there reads a sign off: a new entry fails until that suite is changed to allow it, and that
     change is the one Dan signs off. What an entry would do is as it was, and the suite holds it
     on a copy of the check with the four planted back: an entry excuses one hook, and an entry
     whose hook ends in a catch, or that names no hook left to excuse, fails the check.
     What the check cannot see at these events, each of which reads to it as a hook that never
     refuses or as no hook at all: a hook that refuses through a function it calls, a refusal
     under a computed key (`{ ['block']: ... }`), one assigned to a property (`r.block = ...`), a
     hook registered through `on` under another name, and a hook at any other classic event. Nor
     can it see whether a mod's own catch refuses: a catch through `neverThrows` that answers
     nothing is a pass with no reason given, and that mod's tests are what pin it.
     The job watcher's `classic.SubagentStop` hook has its catch (`stopCut`): a stop the hook had
     not answered is refused once ("Blocked: the job watcher could not check what background work
     you still hold (it ran out of time), so this stop was refused, once. This is not a finding
     that you hold any. ..."). The same agent's next stop is judged as any stop is where the hook
     can judge it, and where it cannot judge that one either the stop goes ahead, said to the main
     conversation, so a check that keeps failing never holds an agent for good. Once is kept in
     `$.state` (`cutStops`, by agent id), never in the module, since a replaced hooks worker starts
     the module afresh and a lost mark would refuse every stop. What is kept is a count that only
     grows: the catch adds one each time it answers a stop (it refuses at an even count and lets
     the stop go at an odd one), and a stop the hook judges adds one to an odd count, which ends
     the run. A count that cannot be written lets the stop go ahead. Nothing prunes the counts:
     the session's state keeps one small number for each agent whose stop was ever cut, and the
     module one small record for each agent that ever stopped. An agent that never stops again
     after its one unchecked refusal (it was killed, or the session ended) leaves its count odd,
     so if that agent id is resumed and its first stop is cut, that stop goes ahead at once and
     is said as the second of two. It is not keyed on
     `stop_hook_active`, which is true after any hook's block. A stop already passed on when the
     hook failed is replayed, never refused. Each such block costs the subagent one more model
     turn. That notice carries the watcher's wake mark, as its notice of a background agent gone
     quiet does: the main conversation reads it with its next tool result, and where it is idle
     the watcher submits it as a prompt (`wakeIfIdle`, at a turn's end or the watcher's next
     look), since the agent is gone with nobody having checked what it left and a next tool call
     may never come. **A session that makes no further tool call may still never see it**: in the
     live runs below, 2 of 3 sessions ended with the notice still queued and unread, and the 1 that
     read it did so on a tool call made afterwards (#4043). A session that ends before it is idle
     and woken never reads it, and whether the wake reached any of those runs was not measured.
     **A cut hook's own lines run on, and they must not undo its catch.** Claude Code does not
     stop a hook it cuts, so the lines of the hook at a subagent's end still reach their end,
     after the catch has answered. With a flag for a mark they took the catch's mark off again
     where they found work held, and the agent read the "refused, once" refusal three times
     running (seen live, below). So the hook reads the count as it starts, and compares it again
     in the same change of the stored value that would write it: once the catch has written, the
     count has moved, and the lines write nothing. A count rather than a flag, because a flag set,
     cleared and set again reads to a hook that hung through all three as never touched. The count
     cannot help a hook starved of its first read, which then shows it the catch's own mark as one
     that was there when the stop began, so the catch also tells the hook's run directly, in the
     module (`stopRuns`): an agent's stops come one at a time and a catch is asked only after its
     hook has started, so the agent's latest run when the catch starts is the one it answers for.
     That is module memory by design: it carries nothing past the run it belongs to, and a catch
     run by another copy of the module leaves the count to do the work. Lines that find their stop
     answered before they decide refuse nothing, count no refusal against the agent and pass
     nothing down; where the catch says it let the stop go ahead unchecked they tell the main
     conversation what the agent held, or that it held nothing, which is the check the first
     notice said was missing (with the count alone to go by they know the stop was answered, never
     how, and say nothing). Left as it is: a hook that finishes
     judging and takes the mark off in the instant before the cut, with its refusal for held work
     not yet delivered, is followed by a catch that finds no mark and refuses, so that one agent
     can read the unchecked refusal at two stops running. The stop is refused there as the hook
     had decided, in the catch's words. Nothing in `$.state` can tell the catch which stop a write
     belonged to, and the refusal count the hook keeps beside the mark is a second stored value,
     so a cut that lands between the hook's last read of the mark and that write can still count
     one refusal the agent never read.
     Seen live on 2026-12-01 on Claude Code 2.1.333, in headless sessions on scratch copies of the
     job watcher with one line added to make that hook sleep 11 s, loaded into a scratch HOME (load
     average 24 to 113 on 12 cores): the hook was cut at 10.0 s and its catch answered, the subagent
     read the refusal saying "it ran out of time", and its second stop, cut the same way, went
     ahead (3 of 3). The main conversation read the notice in the 1 of those runs where it made a
     tool call afterwards. The same slowed copy of the code before this change let the subagent
     stop with nothing said (1 of 1), and the copy that was not slowed answered in 70 ms and
     refused nothing (1 of 1). At the second stop the engine's log still says the hook was
     skipped, since a catch that answers nothing reads as the hook absent. The catch at a
     permission prompt has not been cut live: it is read only in the test engine, with a hook
     that throws.
     The late lines, seen live the same day on 2.1.333 the same way. Before the count, with the
     hook made to sleep 11 s and then find work held, the subagent read the "refused, once"
     refusal at three stops running, its fourth stop went ahead, and the main conversation was
     told "two stops running" (1 of 1, load 29). With the count and the catch telling the run
     (load 9 to 13): the subagent read that refusal once and its second stop, cut again, went
     ahead, the main conversation read the "two stops running" notice and then "finished checking
     agent ... after its stop had gone ahead unchecked: it ended still holding background work it
     started: probe-held (a probe)", and each late run logged "answered before its check
     finished" one second after its cut (4 of 4: 3 with the sleep before the hook's first read,
     which only the catch telling the run can hold, and 1 with it after). With the sleep at the
     agent's first stop only, that stop was refused once by the catch and the next two by the
     hook for the work it held, in the hook's words, and the fourth went ahead at the hook's own
     bound of two, said as "ended still holding ... after its stop was refused 2 times" (1 of 1).
     The job watcher's `classic.PermissionRequest` hook has its catch too (`promptCut`). It reads
     the prompt with the hook's own reader (`promptOf`), so the two judge the same prompts: a
     subagent's Bash command naming standard input's device path is denied ("the job watcher could
     not check agent a1's command (it ran out of time). It names standard input's device path, and
     a subagent's git command that reads that path is left waiting on a prompt nobody can answer,
     so this prompt was denied unjudged rather than left waiting. For a git commit, write the
     message to a file and pass -F <file>, or use -F - (claude-config#1765). Any other command
     naming that path can be sent again as it is."; the catch cannot tell a commit from another
     command that names the path, which the hook would have passed on), and every other prompt,
     the main conversation's included, gets no answer from the catch, so it is shown as it would
     have been. Denying every prompt of a subagent on a cut would refuse prompts the hook never
     judges and Dan could have answered. Nothing is allowed there. On the path that passes a
     prompt on, the hook's one engine call is a line to the debug log, and the test engine drops a
     log line that fails rather than throwing it into the hook, so no test can make the hook fail
     there: what the catch answers for those prompts is asked of `promptCut` directly (the job
     watcher's `tests/cut.test.ts`), as `stopCut` is.
     Is it live's `classic.Stop` hook passes when it is cut, by decision: it holds a turn only for
     a card or a draft it read as owed, and a block on a guess costs a model turn and could hold a
     sleeping worker. That is declared on the registration with the fifth catch, the declared pass
     of mod-kit's `hooks/cutpass.ts`, `.catch(() => cutPasses('why'))`. It answers nothing, which
     the engine reads as the hook absent, so the turn ends as the hooks beneath decided, asked once
     (mod-kit's `tests/cutpass.test.ts` and is it live's `tests/cut.test.ts`, with a hook that
     throws). Each mod that declares a pass keeps `cutpass.ts` byte for byte, as it keeps
     `hold.ts`.
     Manual steps' `classic.Stop` hook passes when it is cut too, declared the same way: it sends
     a turn end back only for a step, a typed command or a refused call it read in the turn, and
     sending one back unread would cost a turn on a guess. Its `tests/cut.test.ts` asks the catch
     on its registration directly, since the hook guards each read of its own and no fault the
     test engine can plant makes it throw.
     Scope modes' `classic.Stop` hook has a catch of its own (`stopCut`), built as the job
     watcher's is. A turn end the hook had not answered is refused once where the session is
     winding down or is one of the night's workers, or where that could not be read ("Blocked:
     scope modes could not check whether this turn may end (it ran out of time), so the turn's
     end was refused, once. This is not a finding that anything is unfinished. ..."). In any
     other session the catch answers nothing, as the hook holds no turn there. The next turn end
     is judged as any is where the hook can judge it, and where it cannot judge that one either
     it goes ahead, said in a line to the conversation ("Scope modes could not check this turn's
     end (it ran out of time), at two turn ends running, so the second went ahead unchecked. What
     was left of winding down or of the night's work was not read."), so a check that keeps
     failing never holds a session for good. Once is a count that only grows, kept in `$.state`
     (`cutStops`, one number for the session, whose turn ends come one at a time), compared again
     in the write that changes it, with the catch telling the hook's run directly in the module
     (`hooks/cutstops.ts`), each for the reason given above for the job watcher. A turn end the
     hook judges ends the run; one where the hook threw does not. A count that cannot be written
     lets the turn end go ahead, said the same way. Left as they are: a count left odd when the
     mode was switched off lets one later cut turn end go ahead unrefused; nothing resets the
     count, and a new session starts with none; a worker the hook would have let stop for the
     night spends one more turn when the hook is cut; and the cut hook's own late lines still
     write what they wrote before (the note that the night's check went unmeasured, the end of
     winding down), since the count only keeps them from undoing the catch's mark.
     Scope modes' `classic.PermissionRequest` hook has its catch (`promptCut`). Asleep, in a
     session that is one of the night's workers, a prompt the hook had not answered is denied
     ("Refused (scope modes, at the permission prompt): Dan is asleep, and scope modes could not
     judge this prompt for Bash (it ran out of time), so it was denied unjudged rather than left
     waiting until morning. This is not a judgment of what the call does: send the same call
     again, once. ..."), since a prompt left up overnight holds the worker until morning. Awake,
     in a session that is not a worker, with a sleep record that cannot be read, or where the
     session's id cannot be read, the catch answers nothing and the prompt is shown as it would
     have been. A prompt the hook had passed on is passed on again. It never approves: its tests
     ask it over five kinds of session, five prompts, both ways of failing and both points of
     failure, and the one decision it gives is the denial (`tests/cutevents.test.ts`). Each
     denial leaves a line in the debug log and no note for the morning report.
     Scope modes' `classic.PermissionDenied` hook has its catch (`deniedCut`), which does what
     the hook does: it asks the hooks beneath and, asleep, takes the retry off their answer, so
     a call the permission check refused overnight is not run again because the hook was cut.
     Awake, or with a sleep record that cannot be read (which the hook reads as awake too), their
     answer is left as it is. Where the hooks beneath cannot be asked it answers with no retry.
     It asks them inside the catch's own 1,000 ms, so it starts through `withinGrace`: with less
     than half of that left it asks nothing beneath and answers with no retry, awake or asleep,
     since a catch cut in its turn would leave the retry standing.
     None of these four catches has been cut in a live session: each is read in the test engine,
     or by asking the catch on its registration directly.

   `tools/check-mod-guard-catch.sh` fails a mod whose `tool.call` or `tool.check` hook ends in
   anything else: no catch, a catch of its own, the other event's catch, a kit name its file does
   not import under that name from `./mod-kit/hold.ts`, a copy of `hold.ts` that is not mod-kit's,
   or `watchesOnly` on a hook whose own lines refuse, decide or answer the call. A `tool.judge` or
   `tool.run` hook fails too until `hold.ts` has a catch for it, and a registration it cannot read
   is a failure, never a pass. It cannot see a watcher that refuses through a function it calls.
   `tests/test-mod-guard-catch.sh` runs it on a fixture for each of those, on `payload/mods`, on the
   real style check with its catch taken off, and against Claude Code's own list of each mod's tool
   hooks (`claude plugin validate --json`) where Claude Code is installed. The trade is stated
   plainly: a guard that is slow for an honest reason now refuses a call that used to run without
   being judged, and how often that happens on either Mac has not been measured.

## Guard surfaces (#607, #608, #609)

| Surface | Decision | Round |
| --- | --- | --- |
| A blocked action in the transcript | A grey boxed card: title "Blocked by <guard>", the reason, then the safe way in dim text. Drawn once, by `mod-kit`, for every guard, as one use of the boxed card any mod's own tool result is drawn as (`$.modkit.card`, #663). | 1 (shape: card over plain error row and two named lines), 3 (colour: grey) |
| The keystroke guard's heads up | The standard question dialog with the chip "Taking over" (12 characters at most; settled in a picker after round 2): "I'm about to type into Overture. Ready?" or "I'm about to bring Google Chrome to the front. Ready?", options Go ahead and Not now | 2 (dialog over a band above the prompt and a card in the transcript) |
| `/style-count` | One line: "Replies with a dash or emoji: 2 this session, 7 in total." When some replies could not be checked it adds "1 reply this session could not be checked." (picker, after the lessons review) | 4 |
| A guard's note (a source it could not read, a check that could not run) | One dim transcript line, the guard named inside the sentence | 5 |
| Toasts | Drawn by Claude Code; only the words are the mod's, in the plain style | (no round: not drawable) |

## Guard behaviour decided with Dan (2026-10-03)

- `open -a` and every other way of bringing an app forward asks first, like typing.
- A Go ahead covers that app until 10 minutes pass with nothing sent to it, for typing and
  opening alike.
- When the style scanner cannot run, the write goes through with a dim note; the push check still
  judges it, and refuses the push if the scanner is broken.
- Chat replies with a dash or emoji are counted silently, read with `/style-count`.
- `.env` values count as secrets when their name says so (TOKEN, KEY, SECRET, PASSWORD as a whole
  part of the name) or they are shaped like a token.
- A source the secret guard cannot read is one dim note per session.

## Collision guard (#605), settled 2026-10-03

| Surface | Decision |
| --- | --- |
| A Proceed | A toast only: "Checked with the other session: safe to edit app.ts." |
| A Worktree or a Stop | The grey blocked card (mod-kit), titled Collision guard |
| The note to the session that was working first | Claude Code's standard incoming message from that session (collision round 1, over a grey card), plus a toast: "Another session wanted app.ts; it was moved to a worktree." |
| A record that cannot be read | Stop, naming the file and how to clear it (picker) |
| A judgment that cannot be had | Stop, as specced (picker) |
| A call the guard cannot place, where an open record holds the file or sits in the checkout (#4383, built 2026-12-04) | Stop, said as the guard's own failure, naming no session ("Whose call it is" below) |
| The note cannot be delivered (2026-10-04, picker) | Tried once more; if that fails too, the card gets a dim line under the safe way, "The other session could not be told: <reason>.", which Claude also reads. The block stands either way. |

A read left unanswered is asked once more (#3673, built 2026-11-26). Claude Code cuts a call to
another mod's noun off at 10 seconds (standing rule 4), in the words "did not answer within
10000ms". In the personal MacBook's session records, 2026-10-26 to 2026-11-26, that was all 12
calls this guard refused as not checked (11 the session list, 1 mod-kit's git reader), none a
fault in its reading of the call: each came while other agents kept the Mac busy, and each of the
11 sent again unchanged went through. So the session list and mod-kit's five reads (commands, git,
pipeline, writes and its walk for the checkout around a repository), which change nothing however
often they are asked, are each asked a second time when the first ask got no answer, and the call
is judged on the second answer by the same rules. Nothing is let through on a failure: a second silence refuses the call with the words "and
again when asked a second time", which a later count can tell from a refusal after one ask, and a
read failing in any other words refuses at once, as does the registry's own refusal inside its 8
seconds, seen 0 times in those records. Not known: how often the second ask answers, which leaves
no trace in a session record. Since 2026-11-28 one call has one second ask in all, whichever of
those reads takes it: a later read of the same call left unanswered refuses the call at once,
saying an earlier read had already been asked twice, so a call's reads cannot each wait again
(the design round guard's section, "A read of mod-kit left unanswered is asked once more", says
why). Every case this guard's tests held before that day gives the same answer after it.

A session silent for five minutes counts as closed; its latest request is read from its transcript,
never copied into the registry. The transcript is found where it is read (2026-10-04, picker): in
Claude Code's folder for the session's starting directory, else by its session id, and only if that
file exists. The start hook that was meant to hand over its path never reaches a mod. The judge is
told which of three things was missing: no transcript found, one that could not be read, or no
request in it.

Whose call it is (#4383, built 2026-12-04). The guard took "another session" to be every open
record whose id differs from the registry's `selfId`. A registry module that has not finished
starting (a fresh load, standing rule 6) answers `selfId` null while this session's own record
still reads open for up to five minutes, and one whose start failed answers null for good. Every
record then differed, this session's own included, so a builder's edit was refused as colliding
with its own parent session, which was named as the other session and could not be told.
Reproduced in the harness: with `selfId` null the judge was told "Other session me". So the guard
now asks two sources for whose call it is: the registry's `selfId`, and Claude Code's own
`$.session.id()`, which gives a subagent's call its parent's id (measured against the real engine
by `tests/test-session-id-agreement.sh`, #1575). A record under either id is this session's own
and is never judged, put to the judge or sent a message. A record under any other id is judged
exactly as before, so no real collision is let through. Where neither source answers:

- an open record holds the file, or sits in the checkout a command acts on: the call is stopped
  in the guard's own words, "The collision guard could not tell which session this call belongs
  to (...)", saying why and what the record holds, naming no session, asking no judge and telling
  no session, since the record may be this session's own;
- no open record does: the call runs, as there is nobody for it to collide with.

That the first case stops rather than runs with a log line is the answer the build was given to
the issue's open question ("Refuse and say it could not tell"), chosen by the session that
dispatched it while Dan was away and not picked by him; the pull request records it for him to
reverse. What that left (the registry answering null in those two states, its `noteEdit` dropping
the edit of a call the guard let through, and the other mods that read `selfId`) is #4476, next.

The registry names the caller in every list (#4476, built 2026-12-05). It is the bigger version of
#4383; the issue records Dan's pick of it on 2026-12-05 ("Build the bigger one next"). Measured on
origin/main the day it was built, six mods read `selfId`: three leave themselves out by it
(collision-guard, job-watcher, scope-modes) and three look themselves up by it (area-check,
goal-box, goal-tracker). The registry knew the id only from the record its module held, so a
module holding none answered null. Now:

- A list's `selfId` is typed `string`. A module that holds a record answers that record's id, as
  before, so the /clear rules of #735 and #739 are unchanged.
- A module that holds none (freshly loaded with its start still running, or its start failed) asks
  Claude Code whose call it is, inside the write queue. With the id read it goes on with that
  session's own record where its file still reads open, by the one rule the start uses (`keptOf`),
  stamps it as seen and begins the beat. A read never makes a record. A write (`noteEdit`,
  `setExtra`) makes one where there is none, in the folder Claude Code gives for the caller, which
  the start replaces with the folder the session started in once it finishes. A record that is
  there and cannot be read is neither gone on with nor written over.
- With the id unread, a list refuses by throwing ("session-registry cannot say which session is
  asking, so it gives no list: ..."), which every reader already treated as a list it could not
  get. A write is held as one after a /clear is (#739), said once in the debug log, and lands on
  the record the next call that reads the id goes on with. An empty id is refused the same way.
- The start settles its record inside the queue, and keeps the one the module already holds when
  that is this session's and open, so a write made while the start was still clearing out stays.

The collision guard still asks both the registry and Claude Code and checks the registry's value:
a session reloads each mod alone, so a registry loaded from before this can answer null for as
long as it stays loaded. `tools/check-mod-registry-caller.sh`, run by
`tests/test-mod-registry-caller.sh`, fails the contract widened again, a registry line that gives
`selfId` with something that can be absent, and a reader that types `selfId` as absent for itself
or reaches `sessions` through a cast; run on origin/main before this change it named all six
readers. Not measured against the real engine: that a call reaches a freshly loaded registry
before its start has settled (the harness shows what the registry answers in that state, as
#4383's investigation noted), and that a beat begun from inside a noun's call goes on after that
call returns, as one begun from the start hook does. The list's own time limit has been a timer
set from inside a noun's call since #911, so setting one there is not new.

### Files changed by shell command (#654), decided 2026-10-04

A Bash command that writes a file is judged and recorded the same way an Edit is: the same cards,
toasts and messages, with no surface of its own. The files come from mod-kit's command reader
(`$.modkit.commands`), which now gives an output redirect (`>`, `>>`, `>|`, `2>`, `&>`, `2>&1`) as
its own word however it is spaced. Since #712 the collision guard reads which files a command
writes through mod-kit's one write reader (`$.modkit.writes`, below), as `hooks/collide.ts`'s
`judgedWrites` judges them: every file content goes into (redirect targets, `tee`'s files, `sed -i`
and `perl -i`'s files, the destination of `cp` and `mv`, a file inside it when it is a folder, and
every other write the shared reader names), stamped (`touch`) or emptied (`truncate`), as an edit;
and every file removed, `mv`'s sources among them, as a removal. A folder made or a mode changed
touches no other session's work and is not judged. Paths are made absolute against the session's
folder, following a `cd` earlier in the same command. The reader gives a subshell's parentheses as
commands of their own (#700), so in `(cd sub && printf x >> notes.txt)` the write is
`sub/notes.txt`, and a `cd` made inside a subshell ends with it; a parenthesis inside a word (`$(`,
`<(`) stays part of the word. A file another open session edited is judged before the command runs;
once it has run, every file it named is added to this session's edits, also when the command
failed, since it may have written before it failed. Only a refusal leaves the record alone, a later
guard's refusal included (both pinned by tests since #700).

Since #1136 what git itself changes is judged and recorded the same way (Dan, 2026-10-13), read
from the write reader's `byGit`: a checkout of a path (`git checkout main -- notes.txt`) and a
restore of the working tree as an edit, git rm and a git mv's source as a removal, each over
everything under it, since the path may be a folder. A pathspec git matches across folders (`:/x`,
a pattern) names no path and is not guessed at. A checkout of the whole tree (`git checkout -- .`)
is still judged first as a checkout wide command, and then on the other sessions' files under it.

What the words do not name is not guessed at, and is neither judged nor recorded: a script
(`bash ./update.sh`, `python3 -c`, `node -e`, `make`), a path built from a variable, a glob or a
command substitution, and a relative path after a `cd` to a folder that cannot be named (`cd $DIR`,
`cd -`). Stopping every such command would refuse ordinary work (every test run) and cost a judgment
each time, and comparing file times after each command cannot say which session wrote a file, so it
would record the other session's change as this one's. The gap is the same one an Edit made
outside Claude Code always had. A quoted lone `>` is read as a redirect (the reader removes quotes
before anything reads its words), so `grep '>' notes.txt` names notes.txt; the cost is a judgment
that comes back Proceed.

mod-kit now carries one reader of which files a command writes, `$.modkit.writes` (#705), built
from `shellWrites` and widened to the routes ask before saving and no build had each missed: `ln`,
`install`, `rsync`, `ditto`, `dd`, `curl -o`, `wget -O`, `ruby` and `gawk` editing in place, every
file of a `sed -i`, and the writes the words do not name (a patch, an inline script, a script on
standard input) reported as such rather than guessed at. Ask before saving reads it, and since
#712 so do the collision guard and no build, so `tools/check-mod-shared-parts.sh` names no known
exception any more. Since #743 it reads a variable the command set before a write as its value
(`F=path; ... "$F"`), asking the shared reader for the assignments it otherwise drops
(`pipeline(cmd, { assignments: true })`, through `commandWrites`, off for every other caller); what
it cannot be sure of stays as written (Ask before saving, below).

Since #3415 the `>` of an arithmetic test and of a `[[ ]]` comparison is no redirect. Before,
`(( n > 3 ))` was read as a write of a file named 3 and `[[ a > b ]]` as a write of b, so every
guard on the reader could judge, hold or record a write that never happens. The command reader now
marks what stands inside `(( ))`, the four parentheses included (`arithmetic`), and each `<` or `>`
that compares two strings inside a `[[ ]]` test (`compares`), and the write reader reads a marked
command as no write, no input and no run, and a marked word as a word of the test like `==`. What
is kept: a redirect after the test (`(( n > 3 )) > out.txt`, `[[ a > b ]] > out.txt`) is a write; a
substitution inside either still runs; `((echo a) > f.txt)`, whose two closing parentheses are not
written together, is two subshells and a write; `[[` stayed a program the reader does not know,
handed each word of its test (#3323), until Dan listed it as one that only reads on 2026-12-06
(#3602); and a name a sum gives a value (`(( F = 2 ))`, `(( F++ ))`) is
one whose value the reader no longer knows, so a later `> out$F` is given as written. Only for bash,
zsh and ksh, measured on this Mac on 2026-11-21 with each case run in an empty folder: dash does
write the file (to it `((` opens two subshells and `[[` is a program's name), and sh is dash on
other machines, so what a `sh -c` or a `dash -c` runs is read as before. Three forms are knowingly
left as they were, each read as a write that does not happen, never the reverse: a test behind
`time`, a `]]` with a redirect written against it (`]]>out`), and a comparison written with anything
a redirect can carry (`[[ a >> b ]]`, which every shell refuses). The count over the personal
MacBook's records when it was built (66,268 shell calls: main sessions from 2026-10-19, agents' and
worktree sessions' from 2026-11-14) is none: no call ran an arithmetic test or such a comparison.

Since #965 it reports what a command substitution changes. The shell runs the commands inside a
`$(...)` or backticks before the command they sit in, and in a heredoc whose delimiter is not quoted
(`<<EOF`, `<<-EOF`) before the program fed that body starts; the reader dropped a heredoc's body as
text and kept a substitution inside its word, so `python3 - <<EOF` whose body held `$(cat rules.md
>> ~/.claude/CLAUDE.md)` wrote lasting memory with nothing reported, and the collision guard and no
build let such a write through (ask before saving still asked, through the mention, #940, but not
for `cat <<EOF`, which feeds no program). Now `commandWrites` reads each substitution in the
command's text outside the heredoc bodies (never inside single quotes, `$'...'` or a comment) and in
each body whose delimiter is unquoted, one never ended included, as a command line of its own, so a
nested one is read too and a `cd` or variable set inside it ends with it. In a body a quote is text
and only a backslash before `$`, a backtick or a backslash escapes; a `)` quoted inside a
substitution closes nothing; `$((...))` is arithmetic, running only the substitutions inside it; a
substitution never closed is read to the end of its text, the side that asks. A quoted delimiter
(`<<'EOF'`, `<<"EOF"`, `<<\EOF`) keeps the body data, so a commit message written through `"$(cat
<<'EOF' ... EOF)"` names nothing. Two readings are knowingly loose: where the command changes folder
(`cd`, `pushd`, `popd`) a relative path in a substitution is left as written, since it may run
before the change or after; and a variable the command sets is not followed into a substitution,
so a path through one stays as written. Since #975 a process substitution (`<(...)`, `>(...)`) is
read the same way, outside double quotes and heredoc bodies, where it is text; given as an operand
(`tee >(cmd)`) it is a pipe, never a file. Since #3496 the commands inside zsh's `=(...)`, where a
word begins, are read as run too, and the command it stands in keeps the words it was always given
(`diff =(git fetch) a` is still read with the words `=(git` and `fetch)`), so that reading only
grows. A program fed an unquoted heredoc (`bash <<EOF`) reads the
body as the shell expanded it, the backslash taken off an escaped `$`, backtick or backslash and an
escaped line end joined, so `\$(rm x)` there reaches a shell as `$(rm x)` and is read as run; a
quoted body is read as written. And a substitution is one word with the word it sits in, its spaces,
quotes and redirects included, where before `x=$(npm publish)` also gave a command named `publish)`
and `$(echo > a.md)` a file named `a.md)`.

Since #974 the substitutions are read once, by the command reader, and both readers build on that
one reading (L613). `readLine` (mod-kit `hooks/commands.ts`) gives a command line as its commands
with, in the place of the command each sits in, the commands of each substitution the shell runs
there, kept together; `pipeline` and `commands` flatten it, so every guard judging the commands a
line runs (no build's `git commit`, `git push` and `npm publish`, the style check's commit message,
the secret guard, the keystroke guard, the collision guard's checkout) sees one run inside `$(...)`
or backticks, before the command it sits in and marked `substitution`. The write reader reads the
same tree, scoping each substitution as above. Because the reader reads a shell's own script as the
commands that shell runs, a substitution inside one (`bash -c '... $(...)'`, `sh <<'EOF'`, a script
piped into a shell) is read too. Ask before saving reads a python program a substitution runs whole
when it looks for what a command mentions (#940), as it did before the reader gave such programs.
One consequence is deliberate: the secret guard now refuses a secret read inside a substitution
whose output is captured rather than printed (`X=$(cat .env)`), since the reader cannot tell the two
apart, the side that fails closed (L42).

What #712 brought into it, from the two copies it replaced. Beside `files`, the files content goes
into, it reports `changes`: a file removed (`rm`, `unlink`, `rmdir`, a `mv`'s source, `find
-delete`, `shred -u`), stamped (`touch`), emptied (`truncate`, `shred`), made (`mkdir`) or changed
in mode (`chmod`, `chown`, `chgrp`), with `tree` where the whole folder is reached (`rm -r`, `-R`, a
`mv`'s source, `find -delete`); ask before saving reads only `files`, so a removal is not taken for a
save. A file edited in place is marked `edits`, a copy of one source onto one name `mayBeFolder` (it
lands inside the name when that is a folder, which only the disk can say). Since #3478 the removal
a `mv` makes carries `to`, where that `mv` puts it (the folder it lands inside, marked `into`, or
the one name it is moved onto), because a write's `sources` hold paths alone and so never name a
pattern or a variable. It says the file is there once the whole command has run, so it is settled
when every line and substitution is read, and left off wherever the command may not leave the file
there: it removes or empties the source another way (under any spelling of its path, compared as
paths) or moves it to a second place; another command removes, empties or writes over where it
lands, what holds that or what is under it; the mv is onto a device or of two sources that may land
on one name; or the command holds anything whose changes the reader cannot name (an unread command,
a write its words do not name, a run, git, a command that makes a link, an rsync told to remove
what it sent). It is a reading of the words alone, asked of no disk, so it is never enough on its
own: a reader that words anything by it must show the command can change no file another way, as
ask before saving's `moveAlone` does (below). `keeps` on it says the mv was told to replace nothing
(`-n`) and given neither `-f` nor `-i`. Where the copies
disagreed, each case was decided and tested: `>& file` writes the file (the collision guard's
reading), `wget --spider` saves nothing (no build's), `find -fprint` writes its file and `find
-delete` removes what it finds (no build's), and a download whose files no word names says the
folder it lands in (`into`) when the words name one. Inline code is judged by the per language
judge no build built (below), moved into mod-kit (`hooks/code.ts`, with the option reader in
`hooks/program.ts`), in place of the write reader's own list of write idioms and of interpreter
names, so a program that writes, runs a process or cannot be read is a write the words do not name,
for `python3.12` or `/usr/local/bin/python3.11` as for `python3`; a script file fed on standard
input (`sh < setup.sh`, `cat build.py | python3`) is one too, marked `script`, its files to read in
`inputs`. A file command xargs gives its files to (`ls | xargs rm`) is a write the words do not
name (#730).

Since #698 and #726 the shared reader reads a shell's `-c` in a cluster too (`bash -lc`, `zsh -ec`,
`sh -ce`, for sh, bash, zsh, dash and ksh: the script is the first word after the options, `-o` and
`-O` taking the next word), so every guard sees what those run, and it gives a heredoc's body to a
reader that asks: each command `$.modkit.pipeline` gives carries `heredocs`, the body of every
heredoc feeding it, while `$.modkit.commands` still drops it. The write reader names a file `curl -O` or a plain `wget`
saves under the address's own name (curl takes the query and fragment off, as curl 8.7 does; wget
keeps the query, as GNU wget documents), into `--output-dir` or `-P`, and reports a name the server
gives, a recursive wget and `wget -i` as writes the words do not name. The walk up for a checkout's
`.git` entry described below is mod-kit's too now (`$.modkit.workingTree`), which ask before saving
reads, and since #712 the collision guard as well.

Since #712 and #730 the reader also reads what each shell and interpreter runs, so every mod reads
it once: each command `$.modkit.pipeline` gives carries its `program` (inline code, or what its
standard input gives it: a heredoc's body, a here-string, text `echo` or `printf` pipes in, or a
heredoc piped in through `cat`), the `script` file it runs instead (an operand, a file redirected or
piped in through `cat`), its `language` and the `verdict` of the per language judge. A shell whose
script it can read is read as the commands it runs, whether the script came by `-c` or on standard
input (`bash <<'EOF'`, `cat <<'EOF' | sh`), and a heredoc or here-string feeding a `-c` feeds the
commands it runs. It reads a `case`'s clauses without taking a pattern's `)` for a subshell's close,
`env -S`'s string as the command it runs, what `find -exec` runs past any wrapper in front of it,
an input redirect (`cat<<EOF`, `cmd<file`) as a word of its own however it is spaced, and marks a
command xargs runs (`xargs`), since its operands come from its input.

### rm, and scratch kept out of the record (#674), decided 2026-10-04

An `rm` or `unlink` of a file another open session edited is judged the same way, with the same
cards, toasts and messages; the judge is told the command removes the file. An `rm -r` (`-R`,
`--recursive`, in any cluster such as `-rf`) of a folder is judged once on every file another open
session edited inside it (the coordinator on #691): one judgment that names them all, one card or
toast ("3 files in src", or the file's name when there is one), and one message to each other
session naming its own files, which its toast lists by name. An `mv` source is taken away whole in
the same way, so moving a folder is judged the same. Once it has run, the removed path (the folder,
for `rm -r`) is added to this session's edits. An `rm` of a glob or a variable names nothing, as
decided for #654. A path the command names twice keeps a later removal: in `echo > d; rm -r d`, and
in `cp a x; rm -r x` where `x` is a folder the copy lands in, the folder's removal is still judged
(#700).

A removal says so (changed at Dan's request on 2026-10-04, #700; #674 had kept the edit words): the
toast is "Checked with the other session: safe to remove app.ts." (or "safe to remove 3 files in
src"), the message to the other session reads `Another session wanted to remove "src/app.ts" while
you are working on it, ...`, naming that session's own files, and its toast reads "Another session
wanted to remove app.ts; it was stopped." An ordinary write keeps "edit", and its toast in the
other session keeps the settled "Another session wanted app.ts; ...". The card names the file the
same way for both ("Another session is working on app.ts.").

A message between sessions carries text only (`$.session.send` takes a recipient and a text), so
the receiving side reads the files back out of the sentence. Each name is written as a quoted
string, with JSON's own quoting, and the names are separated by a comma and a space (#700, the
list shape chosen when Dan folded in the finding that a name such as `Notes, draft.md` read as two
files). No comma, space, quote or curly apostrophe inside a name can break that, and the whole path
is sent when the other session's repository is not known. The toast quotes a name holding a comma,
`Another session wanted to remove "Notes, draft.md", app.ts; it was stopped.` A message in the
shape before #700 (names unquoted, from a session still running the code it loaded earlier) is still
read, everything between the verb and "while you are working on it", split on comma and space.

What a session records as its edits, by the edit tools and by shell commands alike: any path inside
its own root (its repository, or its own folder when it works outside one: the record's `repoRoot`,
else its `cwd`), and since #700 (Dan, 2026-10-04) any path inside another git checkout, so a
session working in that checkout is judged against it. A checkout is found on the disk, never by
running git: the nearest folder at or above the path holding a `.git` entry (a folder, or the file
a linked worktree has), through mod-kit's one walk for it (`$.modkit.workingTree`, since #712), at
most 64 folders up, and nothing kept between calls, so a repository cloned during the session counts
at once. A path whose checkout the disk cannot say (a folder it cannot read, or one deeper than the
walk goes) is recorded, since mod-kit refuses rather than guesses: noting it costs at most a judgment
that comes back Proceed, where the guard's own walk had taken a failed look for no checkout. Scratch is left out
unless it lies inside the session's own root: `/tmp`, `/private/tmp` (the scratchpad lives there),
`/var/folders` and wherever `$TMPDIR` points, a checkout cloned into scratch included, so it cannot
push real edits out of the twenty the judge reads or raise checks between sessions that share
scratch space. A path in no checkout at all (a file on the Desktop) is left out too. A write is
still judged wherever it lands, so a scratch file an older record already holds is still checked.
What this gives up: a file edited outside every checkout and outside the session's own folder is
not recorded, so another session editing that same file is not judged against it.

## Status bar (#610), settled 2026-10-04

| Surface | Decision |
| --- | --- |
| Layout | The always-shown facts are one long line under the prompt (status round 1; Dan revisits it once he has lived with it, under #610). The amber items are not on it: they sit in the band above the prompt, as the rows below say. |
| Facts always shown | Project, 5 hour limit, weekly limit, cache time left, model and effort, account and org (status round 2; the account room's nickname replaces the name and org when one is set, as Dan expected in the live check on 2026-10-05), and with no nickname the plan after them, "Dan, Pennie, Team plan" (#1156) |
| Facts shown only when they need a look | Unpushed commits, PR and checks (failing or running), a running background job, context above 70% (status round 2) |
| Hidden | Branch, uncommitted files, commits behind main (status round 2) |
| Account | The session's own account, the one its limits belong to (#815, Dan 2026-10-05: "the status bar must always name the right account for the session"), superseding the picker's "whatever the login file names now". The mod reads the login file at session start into the facts file, as the account room reads it at its start, so the bar and the rename dialog name the same account; a Switch made in another session no longer changes this one's. A facts file written before #815 falls back to the login file as it stands; one whose start read failed says "account unknown". The account room's nickname for the account replaces the name and org when one is set (live check, 2026-10-05). |
| Colour | The status line is all grey, but for a limit's share past its threshold: amber over 70% on the 5 hour limit or over 85% on the weekly, red at 100%, the number alone, judged on the share as shown (Dan, 2026-10-05, picked over amber alone and red alone); the needs-a-look items in the band are amber; the Compact button is Claude Code's own bold white (colour round, design rounds). A deliberate exception to standing rule 1: a running PR, a running job, a job kept on purpose and a scope mode label are amber though nothing needs doing yet, because Dan chose to keep work in flight in view (status round 2, colour round, kept job round) and a mode changes what Claude will do; the scope mode label shows even when nothing else is in the band (scope mode round). |
| Where it is drawn | The always-shown facts stay on the classic status line script below the prompt, fed by the mod. The amber items are drawn by the mod in the band above the prompt, only while something needs a look or a scope mode is on (picker, after the probe below; scope mode round). |
| The band | Two rows when both show: the amber line, then the Compact row. Either row alone otherwise (design round). The Compact row has a line for each reason it shows (#1596): above 70% the context figure with Compact, so context shows once, and 5 minutes before the cache goes cold the time left with the advice to send any message, with Compact beside it only from 150,000 tokens of context and only when no context line already offers it. It is two lines when both reasons hold. |
| Order of the amber line | A scope mode (NO BUILD, WINDING DOWN, AWAY) leads it in bold, since it changes what Claude will do (scope mode round). Then most urgent first: a failing or running PR, a running job, unpushed commits, so a narrow window cuts off what can wait longest (design round) |
| Compact button | Claude Code's default button, `[ Compact ]` in bold white, pressed by clicking or ctrl+x tab then Enter (design round, styles copied from a live probe) |

Built (#610), with what the rounds left to the build, each taken from the rounds' renderings or
the spec rather than chosen afresh, and open to Dan changing:

- The status line reads `claude-config | 5h 68% (1h 52m) | week 91% (4d 14h) | cache 41m |
  Opus 5.5 (high) | Dan, Personal`, as every round drew it: the account is the session's own, as
  the login file named it at session start (#815), by its display name (its email when it has none)
  and the organisation, or the account room's nickname in their place
  when the account has one. It is drawn by `statusline.sh` in the mod's
  folder, which the `statusLine` setting names; that setting lives in each Mac's own settings and
  does not travel, so it is set once per Mac. A fact that cannot be read says so ("cache unknown"
  when the mod has written nothing for the session, "account unknown" when the login file could not be
  read at session start; only a facts file from before #815 reads the login file as it stands),
  never a blank. The design rounds' shared terminal (`skills/design-rounds/screens/
  terminal.js`) draws this same line, all in its grey and divided by `|`, whenever a round names
  no status line, and refuses a coloured segment, since a scope mode leads the band; its tests
  read the line from here (#699).
- The amber line's items read: "PR #636 checks failing", "1 job running", "dev server running 2h
  14m", "2 unpushed commits", divided by a dim `|` as the status line is.
- Jobs say whose they are, what state they are in, and who acts (#784, Dan on 2026-10-05: "I dont
  really know how to read this" of "suite summary wait kept 1h 4m, stuck"). "Kept" and "stuck" are
  gone as internal words. A job is running, waiting (a poll loop quiet or repeating a line that is no
  error: it waits on something outside, a queued CI run, and is never stuck), or not progressing
  (silent ten minutes or repeating, anything else), the last with who it is left to: "agent fix CI:
  1 job not progressing, left to the agent". Stalled first within each owner. This conversation's
  own stalled command is settled by #1583's design round (`docs/design/1583-quiet-background-
  command.html`, Dan on 2026-10-24: "if there's nothing for me to do, why do I need the
  notification at all?"): not shown while Claude works; once Claude's turn has ended and it is still
  quiet, nobody is watching it, so it is named with what was measured and asks Dan to act, said
  once after every such command: "merge helper for #2733 quiet 12m, ask Claude to check". A
  repeating one says "repeating the same output", never quiet. A background agent's jobs are one item under its task's name, so the line never
  reads as though the conversation in front of Dan is hung: "agent fix CI: PR 776 rerun wait
  waiting 12m, 1 job running". No job item asks Dan to act. An entry whose process and output file
  are both gone is dropped rather than shown.
- A job watcher that is loaded but whose list could not be read (#1727; since #1695 it also refuses
  a malformed stored list) is said, never shown as no jobs (L10): "job list unreadable, ask Claude
  to check", amber, in #1583's plain style and, like a quiet command, only once Claude's turn has
  ended. The debug log names why, once. A watcher not loaded at all is no job item, and one whose
  loaded copy lacks the list is told as the skew (#1281); neither is this.
- A background agent listed as running whose tool calls have stopped for twenty minutes (#759) is
  named ahead of the jobs: "agent fix CI quiet 34m, left to Claude"; Claude is told once on its next
  tool result, with the agent, how long, and the last tool call it started and whether it returned.
- A PR whose refresh failed keeps what was last read with its age: "PR #649 checks running, as of
  12m ago" (the spec's "stale with its age"). One that last read as passing stays hidden.
- The Compact row says why it shows, in amber (#1596, Dan on 2026-10-23, of "ctx 18% [ Compact ]",
  which he read as the context being full: "Doesn't the cache refresh when I send a message. That's
  what it should tell me to do."). For context above 70% it reads "context 82%", then `[ Compact ]`.
  For the cache 5 minutes from cold it reads "cache goes cold in 4m: send any message to keep it
  warm", since any message's request reads the cache and starts its hour again (the status line's
  clock moves with it, as the mod's tests hold), and adds ", or `[ Compact ]`" only from 150,000
  tokens of context, the size from which compacting costs less than the cold re-read it avoids
  (measured from this Mac's compactions at list prices; the arithmetic is on `COMPACT_SAVES_TOKENS`
  in `hooks/facts.ts`, and it is judged in tokens, never a share of the window). Both at once are
  two lines, the context's with Compact, then the cache's, each under 80 columns. A compaction that
  does not run says why in a toast: "Compact did not run: ...". Built from the issue's wording; Dan
  chose to skip a design round for it.
- The toast 5 minutes before the cache goes cold reads "The prompt cache goes cold in 5 minutes:
  send any message to keep it warm."
- The cache's hour is measured from the last main request, as the spec says, not from the end of
  the turn (#697): each request of a turn starts it again, a subagent's does not (it carries its
  own conversation). While a main turn runs neither the toast nor the Compact row's cache line
  shows, since the turn's next request warms it and Dan has nothing to do; context above 70% still
  brings the row. A compaction of the conversation (the Compact row, `/compact`, the threshold)
  clears the clock as a `/clear` does, so the status line shows no cache until the next request.
  Since Claude Code 2.1.299 the security default sends `session.compact` past every mod, so that
  reset runs only while the managed settings file keeps it out of first place (#876, #1185,
  listed in `tools/sec-default-bypassed-hooks.tsv`); the Compact row resets the clock itself
  either way.
- The Supabase project sits beside the repository where a project has one, `SB bidspoke-prod`
  (#697): #610's spec kept it and nothing recorded it dropped, while the rounds drew claude-config,
  which has none. Read as the old status line read it (`SUPABASE_PROJECT_NAME`, else the subdomain
  of `SUPABASE_URL`, from the first `.env` in the folder or the three above it), with the old
  line's label less its colon. Built from the spec, not put to Dan in a round.
- Unpushed commits git cannot count (an error or a timeout) keep their last reading with its age,
  "2 unpushed commits, as of 3m ago", as a PR does, never a zero; a folder that is no repository,
  one with no remote, or one with no commit yet has nothing to push (#697).
- A facts file that cannot be written is said once, in the guards' note style: "Status bar couldn't
  save the cache time for the status line, so it may show it out of date: <reason>." (#697)
- A repository with no remote shows no unpushed commits, since there is nothing to push to.
- A scope mode is set by another mod with `$.statusbar.setModes({ modes })`, the modes that are
  on at once (no build or winding down, and away), or an empty list to clear them; `setMode({ mode })`
  sets one. Two at once read `NO BUILD | AWAY`, each bold, divided like the other items (#616, #621
  build; open to Dan changing, see below).

Why the split: a live probe on 2026-10-04 showed a mod's `$.ui.status` line is drawn by Claude Code
as a warning notice, amber with a warning sign and the mod's name in front, and terminal colour
codes come out as broken characters. A mod cannot own a grey line with amber items through it; the
classic status line command passes colour through, and the band above the prompt draws colour.

## Job watcher and goal tracker (#611, #612), behaviour settled 2026-10-04

- A waiting loop is stopped by the watcher only when the line it keeps repeating reads as an error.
  A loop repeating "waiting" is reported to Claude and never stopped (picker).
- A job kept on purpose, with a reason, still shows in amber in the band like any running job,
  named with its run time: kept does not mean out of sight (design round). Since #784 it reads by
  its state ("dev server running 2h 14m"), not as "kept".
- Whose job (#784): every loop's tool calls pass through the one watcher, so each job records the
  background agent that started it, and its reminders and notices go to that agent while it runs,
  to this conversation once it has ended ("left by agent fix CI").
- Turn end with a running job that was not kept: never refused, because a mod cannot refuse a turn
  end without Claude Code drawing it ("Stop hook error" or "Stop hook feedback", read from the
  2.1.289 binary). Instead every tool result Claude reads names the unkept job and says to stop it
  or keep it; Dan sees nothing (picker, replacing the earlier "refused, Dan sees nothing").
- A kept job is protected only while its session is open: once that session has closed, a kept
  leftover is judged like any other (Haiku, then Sonnet, then the stuck gate), its quiet flag no
  longer exempting it. The live watcher never stops a kept job (picker). So a lessons review finding
  asking that a closed session's kept and quiet flags carry into the leftover judgment was not
  acted on: it would reverse this decision.
- A stop verdict on a leftover is acted on only when the watcher measured it as stuck (repeating
  one line, or silent past ten minutes), so text in the job's own output can never cause a kill
  (picker).
- No toast when a kept job passes an hour: the band already shows its run time (picker).
- Leftover jobs at session start: no question to Dan, who cannot judge a job from a closed session.
  Haiku decides each one from its command, run time and output; Sonnet tries if Haiku cannot; if
  neither can, the job is left running and judged again next session. Dan sees one dim grey line
  naming what was stopped and what was left (pickers).
- A session shows as failed after three tool calls in a row fail or are refused, a refused question
  included, naming the last failure; the next success clears it. A subagent's calls and to-do list
  are not the session's (picker).

Built in #706 from the milestone audit and the lessons reviews of #709, not put to Dan, each the
plainest reading of the decisions above:

- **What makes a job a leftover.** A job is judged at a session start only once the Claude Code
  process that started it has gone, measured from the job's own process group: a group in which
  some process has a parent outside the group other than launchd belongs to a running process
  (measured 2026-10-04: a background job's shell has the `claude` process for its parent, and a
  process left behind by its exited parent has launchd, pid 1). What the registry says of the
  session only decides which records are read, never that a job is fair game. So a /clear, which
  closes the record while the process goes on watching its jobs, and a Mac waking from sleep, which
  leaves every session unseen for a while, never expose a running session's jobs; a crashed or
  closed session's jobs are judged as before. A group whose ownership `ps` cannot read is left
  running and named as not judged. A job listed by two records (the one a /clear closed and the
  next) is judged once.
- **One session judges a leftover.** A session claims a leftover by making a folder for it under
  `~/.claude/state/job-watcher/claims` (only one session can make it) and removes it once the job
  is judged; a second session starting meanwhile leaves that job alone and says nothing of it. A
  claim older than ten minutes was left by a session that died while judging and is taken over.
- **A look given up acts on nothing.** A look still running after ten minutes is given up (#694);
  from then on it sends no stop, says nothing and writes nothing, so it never acts beside the next
  look. No second stop is sent for a job whose first is still unanswered: Claude is told once that
  the stop has not been answered. What a stop answered after its look was given up is said, and
  acted on, by the next look, once.
- **Repeating.** A loop is repeating when the end of its output is one pass of up to four lines over
  and over, not only one line: a poll loop printing its error and then "retrying" on each pass is
  stopped as one repeating its error is, when the pass holds an error line. Claude is told about a
  stuck job once a spell: new output no longer ends a spell, since a repeating loop grows as it
  repeats; five minutes of healthy output does.
- **Gone at once.** A job Claude stops with TaskStop is dropped from the reminder and the job list at
  once, and so is one Claude Code reports as ended (its task notification), on the watcher's own
  evidence that its group has ended.
- **What Claude Code says of a job (#1517).** The engine has no call that asks Claude Code whether
  it still knows a task id: `$.agent.list()` names agents only, TaskList and TaskGet are the to do
  list, and TaskStop would stop what it asks about. What it says comes with each subagent's stop,
  the in flight list (`background_tasks`, the whole session's work, each with a status). A job the
  list names takes that status; a job the stopping agent started that its own list leaves out reads
  as no longer known; another's job left out, or a list that cannot be read, says nothing. That
  word never ends a job: only the measure of its process group (or of who holds its output file)
  does, as before. Measured on 2.1.309 (2026-10-23): Claude Code reports a job completed as soon as
  its shell exits, while a process the shell started runs on in the job's group holding its output
  file, and TaskStop then answers "is not running (status: completed)", or "No task found with ID"
  for an id it no longer knows. So a job Claude Code has finished whose group still runs is named
  as finished, with the group and `kill -TERM -<group>` as the remedy instead of TaskStop (L111);
  one whose group cannot be read is named as such, never as running and never dropped. A job an
  agent left that is measured as ended is said to this conversation once, with Claude Code's last
  status for it where it gave one, then never named again, since the agent that would have read
  Claude Code's own report has ended. The status bar lists it until it is measured as ended, then
  drops it, as before; it never shows an ended row. The sighting behind the issue (b2kmw3u3u, PET,
  2026-10-22) was on the work MacBook, whose session record was not read, so which of a lingering
  process and an unreadable measure it was is not known.
- **This conversation's own jobs (#1579).** The in flight list arrives only with a subagent's stop,
  so a conversation that runs no agents never gets a reading of its own jobs from it. Claude Code's
  word on those comes from the task notification instead: the `<status>` in each
  `<task-notification>` block is recorded beside the block's ids as the job's reading, exactly as
  the in flight list's is, and the job is then measured as before. Measured over this Mac's
  transcripts on 2026-10-24 (1,380 distinct blocks, 2.1.278 to 2.1.309): ids shaped like a Bash
  job's (which a Monitor's share) carried completed 668 times, failed 8, stopped 6 and killed 5,
  and agents completed 589, failed 35, stopped 16 and killed 1; every block was closed and none held
  two statuses; several ids shared one block, and
  its one status, only in the notice of tasks a previous session left; and 49 Monitor events carried
  no status at all, so a block without one says nothing of its job rather than finishing it. The
  #706 decision that a reported job whose group still runs stays named is kept; only its wording
  changed, from running with TaskStop to finished with `kill -TERM -<group>` (the open question on
  the issue, taken as it proposed).
- **Every result reminds.** A refused tool result carries no context, and one refused by a mod
  outside the watcher never reaches it, so the reminder about unkept jobs goes into such a result's
  row as the conversation keeps it: Claude reads it there, and Dan's screen draws the row as it was.
- **Which jobs.** A foreground command Claude Code moves to the background at its timeout is
  recorded like one started in the background, read only from a result that opens with Claude
  Code's own words for it, so a command whose output merely quotes a start (a cat of a test file)
  records nothing; a background start is read only from a call that asked for one. A Monitor task
  is not recorded: Claude Code stops each one at
  its own timeout, thirty minutes at most, and its output reaches Claude as it comes, so it cannot
  run on unseen.
- **One list, outside the module (#1695).** The jobs are held in `$.state`, which the engine keeps
  for the session across a hot reload of the mod, never in a module variable. A reload runs the
  code again in a fresh module and fires `session.start` again (never at `/clear`), and a tool call
  already under way when it lands finishes in the old module. With the list in the module, that old
  hook recorded the job and named it in the reminder, while the keep tool, answered by the new
  module, refused it with "None is running", and the status bar went on counting it. Measured in
  three sessions on this Mac (2026-10-18, 2026-10-20 and 2026-10-24), each with "job-watcher:
  reloaded" between the reminder and the refused keep; in the 2026-10-24 one the job was a
  foreground command started before the reload and moved to the background after it. So
  `session.start` clears only the module's own bookkeeping, never the list, and the list is written
  by version, retried, so two copies writing at once lose neither change. Since #1703 the watcher's
  other session facts live there too, by the same versioned write: which agent started each piece
  of background work, how often each agent's stop was refused, the notices queued for Claude, each
  agent's last sign of life (which agents are live is read from it), whether this conversation has
  a turn running, and what the watcher last measured of each job (cached in the module, filled at
  each start). A reload had let a subagent's held stop through, reset its refusal count, dropped a
  queued notice, dated a quiet agent from the reload, read a busy turn as idle (so a wake went to a
  conversation mid turn), and said a job writing all along had had no new output since it started.
- **Held output (#1583).** A command piped through `tail` or `head` is judged by whether its process
  group still runs, never by new output: `tail` writes nothing until its input ends, so a healthy
  merge helper piped through `tail -6` read as stalled. One whose group cannot be read is judged
  by its output, as before, since nothing better was measured. Chosen over telling builders to stop
  piping background merges through `tail`, because a rule in a brief is a hope (L27).
- **Output sent to a log (#1976).** A command whose standard output a redirect sends to a file of
  its own (`bash merge-when-ready.sh ... > <log> 2>&1`) never grows its output file, so on
  2026-10-30 four healthy merge helpers logging every minute read as quiet for an hour. The files a
  redirect sends standard output to are read by mod-kit's write reader (its `stdout`) when the job
  is recorded, and a change in any counts as output, so the job is quiet only once they have stopped
  too; Claude's notice then names them (or says one could not be read). The status bar's line is
  unchanged: its quiet time is measured from the same last growth. A tee reaches the output file as
  well and a target the reader cannot name (a variable, a pattern) measures nothing, so both are
  judged by the output file alone, as before. Chosen over relying on `quiet` at each keep, which
  has to be remembered every time.

Decided with Dan on 2026-10-04 (his approval of a lessons review finding on #721, recorded on
#706): the leftover judge reads a job's text only as data. The repeated line or pass a leftover
keeps printing reaches the judge only inside the fenced output; the line about its output states
measured facts ("it keeps repeating a pass of 2 lines"), never the text.

## Goals pane (#612), settled 2026-10-04

| Surface | Decision |
| --- | --- |
| Scope | Every open session on this Mac, in any project (picker) |
| Pane | /goals opens a live pane that updates as sessions move and closes itself when Dan next sends a message (picker) |
| Row | Two lines per session: project and goal on top; state, steps, elapsed time and one detail (the question, the failure, how long quiet, or the step under way) as a dim sentence beneath (design round) |
| Order | Waiting on you, failed, stalled, working, done (design round) |
| State colour | On the state word only: waiting on you and stalled amber, failed red, working blue, done green. A deliberate exception to standing rule 1, so every state reads at a glance; red stays for something genuinely wrong (design round) |
| Notification | One per waiting moment, naming the project: "<project> is waiting on you" with the question, or "<project> needs a permission" with what for. The permission request Claude Code raises for its own question dialog is that question, never "needs a permission" (#814): it sends nothing for a question the tracker already notified, and for one it does not hold (a subagent's) it is the one "is waiting on you" with the question, marked by that question's own call apart from any permission open beside it (#824). A /clear in the second before a question is notified still notifies it, once (#824). The mod sends all three, the idle "What's next?" only while nothing is being asked, and both notifying settings hooks are removed; if mods are ever off there are no notifications (pickers) |
| Goal text | The /goal condition when one is set, otherwise the session's first request cut to a few words. No model call (picker) |

Not settled with Dan, built in #634 as the plainest reading and open for a round: the pane's
cadence (it reads the registry every five seconds while open); "nothing being asked" read as no
open question and no open permission; the permission's "what for" (the call's own description,
else "a Bash command", never the command itself, which can carry a secret, or the tool and its file); six words for "a few words"; a goal cut to 80
characters; a session with no task list showing no step count; within one state, oldest session
first; a session that records no progress left out; the blue as the theme's `suggestion` colour;
the permission notification keeping the Glass sound the settings hook had; and the words for a
registry that cannot be read, a pane with no rows, a pane waiting for a wider window, and a
notification that cannot be sent (one dim line a session, the guards' note style).

Built in #694 from the last lessons reviews of #634, not put to Dan, each the plainest reading:

- A permission prompt names its call only by tool and input, never by id. It is matched to the
  running call whose arguments it names and held by that call's id, and comes off when that call
  returns or rejects; matching on the tool and the "what for" text let any other Bash call with no
  description ("a Bash command" too) clear it early. When a hook beneath rewrote the call and
  nothing matches, it stands until every call of its tool that was running has returned. Dan's next
  message still clears it at the latest.
- A question and a permission prompt open at once are kept apart: the pane shows the one asked
  latest, and each ending takes off only its own mark.
- Every question is asked by Claude Code's own dialog: picker manners only refuses some, and hands
  the rest down (#744). Hooks on one event nest by tier (an organisation's prepended plugins,
  everything a person installs, the appended ones, the built in ones) and within a tier in load
  order, outermost first, and the plugin API gives a person's mod no way to say where it sits; since
  picker manners calls `next` for every question it lets through, the tracker sees each one wherever
  the two sit. The tests load picker manners both above and beneath the goal tracker. (Until #744,
  picker manners answered questions from its band itself, and the tracker also watched its writes of
  the question it held open, `picker-manners.open`; that reader went with the band question.)

Built in #706 from the milestone audit and the notes left on it after #694, not put to Dan, each the
plainest reading of the decisions above:

- **Notified once Dan can see it, whichever order.** A question is notified one second after it was
  asked if it is still open then. So a question picker manners refuses at once (more than one in a
  call, a next issue picker while quiet) sends no notification in either order. Since #732 a
  question is marked only from the tracker's `classic.PreToolUse` hook, once every guard and
  settings hook has let it through, so one refused after a slow scan is never marked or notified
  either.
- **Every refusal counts toward failed, whichever mod made it.** A call refused by a mod sitting
  outside the tracker (the collision guard, ask before saving, picker manners above it) never
  reaches the tracker's own hook, but its result's row does, so the rows count too; a call the hook
  already counted is not counted again from its row. A subagent's rows are its own.
- **A save question is a question like any other.** Since #777 ask before saving has Claude ask in
  Claude Code's own dialog, so the tracker marks and notifies it as it does every question. Until
  then it read ask before saving's band questions from `ask-before-saving.pending`; that reading,
  and the check in `tests/test-mods.sh` that held the two mods to one shape, went with the band
  question (L29).
- **A long call is not a stall.** While any call runs, the session's activity is written each
  minute, and what follows a call is stamped when it returned, never when it began: a test suite
  running twelve minutes no longer shows the session stalled during it or after it.
- **/clear begins again.** A /clear ends the conversation while the process goes on with no session
  start, so the tracker starts its progress afresh then: the new conversation never carries the old
  one's request, steps, goal, failures or waiting marks.
- **Only what Dan types is his request (#1135).** Dan decided on 2026-10-13 that only what he types,
  at the Mac or from his phone, is his words, in every mod. A handoff's opening prompt he pressed Use
  on is not, so it no longer becomes the new session's goal text (as #706 had it) nor closes the
  pane, and no other plugin's prompt does either. mod-kit's one reader answers it (`$.modkit.isDans`,
  below).

## Add-on notes (#620), behaviour decided while building, 2026-10-04

Not yet put to Dan in a round; each is the conservative reading of the spec, and the reason is given.

- **Only Dan's messages count**: typed at the terminal or sent from the phone through Remote
  Control. A peer session, a background task or a plugin is never an add-on, even with a `+`.
- **A `+` note mid turn** gets context telling the model to finish the step and fold the note in
  at the next break, and the toast "Noted, applying after this step." once the note has entered.
  A note Claude Code refuses gets no toast. A `+` note while idle with no interrupt before it is
  passed through as typed: the spec defines `+` for a running turn only.
- **Not a `+` note** (a `+` then words, or a number after a space, as in "+ 2 more links"): a lone `+`, `++`, `+1`, or a pasted diff (a later line starting with `+`, a
  hunk header `@@`, or a `-` straight onto the text). A `- ` markdown bullet, a dash then a space,
  is a list in the note and keeps it an add-on (lessons review).
- **An interrupt** is a main loop turn that ended because Dan stopped it. A subagent stopped, or a
  turn that died on an API error, is not one. It is used up by Dan's next message whatever that
  says; another session's message does not use it up; /clear forgets it.
- **An amendment after an interrupt** opens with a word Dan uses to add scope (also, and, include,
  including, plus, keep going, carry on, continue, go on, or a `+`, optionally after oh or ok), is
  at most 40 words, and carries no word that turns it around (instead, stop, never mind, scrap,
  cancel, forget it, rather than, not that, wrong, undo, revert, start over, hold off, wait), and
  is not a question: one ending in `?` asks something new and is never told to resume (lessons
  review).
  "Sorry" counts only when followed by carrying on or adding: "sorry, I meant the staging database"
  is a correction. Read this narrowly on purpose: a miss is an ordinary message, read as without the
  mod, while a redirect taken for an add-on would carry on with work Dan just stopped.
- **No toast after an interrupt**: the acknowledgement is Claude's own resume line, the agreed one
  dim grey line. When the reply adds nothing ("keep going"), the line is "+ add-on: Carrying on."
  The mod draws the line dim only where it opens a reply.
- **The words typed are never changed**; the mod only adds context the model reads beside them.
- **A `+` note while a question is open** was left as typed, with no context and no toast (#701),
  while picker manners held questions in the band and withdrew one when Dan typed. Since #744
  Claude Code's own dialog asks every question and holds the keyboard while it does, so no note can
  be typed under one, and the mod no longer reads picker manners' state.
- **The resume line for other mods** is read through `$.addonNotes.resumeLine({ text })`: the line
  and the rest of the block, or null, by the rule the mod draws it with. Simpler reads it so its
  button sits under the line (Simpler behaviour, below).

## Session registry retention (#633), settled 2026-10-04

A closed session's record is kept 7 days after it closed, a crashed one 7 days after it was last
seen, then deleted at session start, never on a read. A damaged record older than 7 days by its
file's age is deleted too, named in one dim grey line; a newer damaged record still stops guarded
actions, since it may belong to a live session (pickers).

## The remaining mods' surfaces (#613 to #621), settled 2026-10-04

Each in a rendered design round unless marked picker.

| Mod | Surface | Decision |
| --- | --- | --- |
| Picker manners (#615) | A question in the band | The chip and the question on one line, then each option on its own line with its description indented on the line under it (over two columns and a flowing line). Picker manners stopped drawing questions in #744, and ask before saving in #777; mod-kit's question builder went in #796 |
| Ask before saving (#618) | The question | Superseded by #777: Claude asks in Claude Code's own dialog, naming the file and stating the rule in plain words. Was: the rule's exact text and the file it would go to between the question and the three answers, set off by a grey rule |
| Scope modes (#616), away and home (#621), sleep (#840) | ASLEEP, NO BUILD, WINDING DOWN, AWAY | Leads the amber line in the band above the prompt, in bold, so the status line stays all grey; the band shows for as long as the mode is on, even with nothing else in it. Amber is a deliberate exception to standing rule 1 like the running items, since a mode changes what Claude will do (scope mode round, 2026-10-04, over leading the status line in amber, which an earlier round had picked over the footer's mode labels) |
| Handoff (#613) | The band at session start | One line: "Handoff saved 3h ago: Continue milestone 18 design rounds", then Use and Dismiss (over the whole handoff, and the first line plus what it names). Since #4441, with no round: Hide between the two, and every saved handoff listed, three drawn at once (see "Handoff (#613), built 2026-10-04") |
| Handoff (#613) | Something it names that changed | Its own line under the handoff, one per change: "changed since: #615 closed" (over a list on the same line, and a count), in grey under the amber lead line (handoff colour round, over amber, which made three amber lines). Since #4441 the first two changes of a handoff get their line and one more grey line counts the rest, "+3 more changed" (Dan, 2026-12-05) |
| Manual steps (#614) | Where | As the issue says: a side pane, the band when the terminal is narrow. A pane opened unasked needs 144 columns, so at laptop width it is the band (no round: settled in the spec) |
| Manual steps (#614) | One step | Only the next step is open: its title and Done, its link, its clicks, any value with Copy. Later steps show their title alone until they are next (over every step open, and two lines per step) |
| Manual steps (#614) | A finished step | Keeps its line, dimmed and struck through, then how it finished: "already done" grey, "checked" green, "done, per you" grey (over a word alone, and folding them into one count) |
| Manual steps (#614) | Colour | An amber heading and an amber rule down the card's left edge; the step to do is bold white. The steps card only; the question and handoff keep just an amber lead line (Dan asked for heading and rule together; picker on scope) |
| Is it live (#617) | The card | Boxed, the blocked card's shape (over a left rule and plain text). No lead-in sentence from Claude: it would repeat the card |
| Is it live (#617) | Its state | Leads the title: "Live:" green, "Merged, deploying:" grey, "Could not confirm live:" amber (over the right end of the title and a line of its own) |
| Is it live (#617) | The message for whoever asked | Pinned in the band until Dan presses Mark sent, with Copy; the card stays in the chat. Its heading, "Message for Kris", is violet: not amber beside the steps card, and not blue, which reads as a link (Dan changed his first pick, a box under the card; two colour rounds) |
| Simpler (#619) | The button | At the top of the long answer it is about, under Dan's question, drawn into Claude's reply (Dan asked for it there over the band rows). It is clicked: a button in the transcript takes no one-key shortcut, and a very long answer scrolls it off the top |
| Add-on notes (#620) | The resume line | One dim grey line: "+ add-on: Adding a direct link to the commission and carrying on." It names the addition only (picker on the words, round on the shape) |
| Away and home (#621) | Coming home | A boxed card in the band, amber heading "Held while you were away", one row per held thing with its own button and a thin line between rows; nothing opens until pressed (Dan asked for the box with divided rows) |
| Away and home (#621) | A message from the phone while home | One line at the end of Claude's reply: "You're on your phone. Reply away to switch every session." The band does not exist on the phone, so the spec's one button cannot be drawn there (picker) |
| Auto session name (#635) | Its failure line | One dim grey line, the guards' note style (no round: covered by the spec and that pattern) |

### Simpler behaviour (#619), decided in the build, 2026-10-04

No round: each follows from the spec, the settled placement above and the guards' note style.

- **When it shows.** An answer over 250 words, or one of 80 words or more where at least 6% of the
  words are technical terms (identifiers, file paths, flags, issue numbers, each line of a code
  block). Measured on this Mac over 595 replies that ended a turn: the median is 75 words and one
  in five is over 250; of the replies between 80 and 250 words, nine in ten are under 6.2%
  technical, so 6% picks out the densest tenth (a first guess of 15% fired on none). Together the
  button shows on about one reply in four. Under 80 words an answer is already near the 2 to 3
  sentences the button asks for. These are starting values: the presses and the weekly count say
  whether to move them.
- **Which reply.** Only the latest main answer: a newer answer that does not earn it, or an
  interrupted turn, takes it away. A subagent's turn is not a reply to Dan and changes nothing.
- **Beside the resume line** (#701). Simpler and add-on notes both redraw a reply's first block,
  and which sits outermost is the load order, which no mod chooses. A long reply opening with add-on
  notes' resume line reads the same either way: the dim line, the button under it, then the
  answer, since the line opens the reply (its own row) and the button tops the answer. Simpler
  draws the reply through whatever sits beneath it rather than a copy of its own, and asks add-on
  notes where the line ends. The plainest reading of the two settled rows, not put to Dan.
- **Gone once Dan types.** The first edit of the prompt box, or a message he sends from the phone.
  A background task's notice arriving does not count as Dan typing.
- **The press.** The button goes at once; the request is sent as Dan's own words (`asUser`), naming
  the session's folder as the project to take the example from. If the request is refused or
  cannot be sent, the button comes back and a toast says why. Pressing is counted either way,
  since the need was real.
- **Count, don't auto change.** Each press is one store entry with its time and the kind of answer:
  design answer, plan, diagnosis, status report or explanation, read from the answer's own words.
  The store is per Mac, so each Mac counts its own presses.
- **The weekly line.** At the first interactive session start seven days or more after the last
  one, one dim grey transcript line, the guards' note style: "Simpler was pressed 3 times in the
  last 7 days: after 2 design answers and 1 plan." It says so when there were none. The first
  session with the mod starts the week. A press log that cannot be read is named in a dim line and
  the week stays open, so the next session tries again. Two sessions starting together once the
  week is up show it once (#701): the count is claimed on this Mac first, a folder
  (`~/.claude/state/simpler/weekly.lock`) that only one caller can make, read again under the claim,
  and let go once recorded. A claim older than 10 minutes was left by a session that died holding
  it, and is taken over; one that cannot be made at all still shows the count, since a count shown
  twice costs less than a week never shown.

### Auto session name (#635), behaviour decided while building (2026-10-04)

The spec on the issue was agreed with Dan; these are the details it left open, decided in the build
and open to his correction.

- The failure lines, one per failed attempt, in the guards' note style: "Auto session name couldn't
  name this session: Haiku's reply was empty. It will try once more when the session is next idle."
  and, on the second failure, "... It won't try again, so /rename names it." The reasons said apart:
  an empty reply, one too long to be a name, an error from Haiku (with its status), no answer within
  30 seconds, the call refused by the engine, the conversation unreadable.
- A reply is kept up to 8 words or 60 characters though 3 to 6 are asked for, so a reply a word
  over does not cost a failure line and a second call.
- The idle point is the end of a main turn (a subagent's turn is not one). From the 10 minute mark
  on, each one may name the session: the first exchange when nothing was asked by then, and the one
  retry after a failure. A session idle at the time of a failure retries after Dan's next message.
  The mark is read from when the session started as well as from the timer, so a write that failed
  at the mark still leaves the next idle point to name it, as the failure line says (#701).
- One Haiku call and one name per session (#701). `/rename` waits for the session to go idle, so a
  mark that falls mid turn waits out the rest of that turn; the attempt keeps its claim fresh while
  it waits, so the turn's end starts no second attempt. The name Haiku made is kept with the record,
  so an attempt that takes over from one a reload cut off uses it rather than asking again.
- Confirmed live on 2026-10-05 (#713): the built-in `/rename` route named a real session on this
  Mac, queued by the mod and answered "Session renamed to: Mac statusline shell script
  configuration" at 9:39:43 AM ET, ten minutes after the session started at 9:29:42, at the mark.
- The fallback route checks before it sets: when `/rename` refuses or answers with nothing
  recognisable, Dan's next message carries the name as `sessionTitle` only if that message shows
  the session still has no name. A different name on it, or a `/rename` of Dan's first, wins.
- After a `/clear` (a new session id with no fresh start event) the new conversation is not named.
- A session that opens with only an image (#1085, Dan's decision on the issue, 2026-10-12: "wait for
  Dan's own words") is named from his first message with words. If he has sent only images for 3
  turns, it is named from Claude's first reply that describes one, and replies that only ask what
  to do with an image, or only say one arrived, are left out of what Haiku reads. Which replies
  describe is read from their sentences, not their meaning: a statement of 4 words or more that is
  not a question nor a short acknowledgement. Until either is there, nothing is named and no failure
  is said, so a session with one image and no words is never named, as decided.
- Dan's words are the ones the engine marks as his (#1123): `prompt.submit`'s origin, typed at the
  terminal (`composer`) or sent from his phone (`bridge`), as mod-kit's one reader says (#1135). A
  handoff's opening prompt he pressed Use on counted too until Dan decided on 2026-10-13 that it is
  not his words in any mod. A transcript message carries no origin, so before this a background task's notice or another
  plugin's message read from it counted as his words and named a session he had opened with only
  an image. The mod records his first worded message, his newest few and how many of his messages
  carried only images as each enters; only those open the name, count as his image turns, or reach
  Haiku as the person's. A record from before the change holds none, so such a session waits for
  his next words. A slash command he types WITH arguments counts as his words too (`/goal complete
  all open issues`; Dan, 2026-10-13, #1135), read as `/<command> <arguments>`; one with no
  arguments says nothing to name by, and a plugin's command never counts. Measured on Claude Code
  2.1.296 the same day, with a probe plugin in a real interactive session in a pseudo terminal: a
  typed slash command never reaches `prompt.submit` (with or without arguments), only
  `command.run`, carrying his origin (`composer`) and its arguments, while a typed message reaches
  `prompt.submit` as `composer`; a plugin cannot submit a slash command through `prompt.submit` at
  all (the host refuses one beginning with `/`), and another plugin's `$.command.run` did not reach
  the probe's `command.run` hook. So the mod reads commands at `command.run`, asks mod-kit's same
  reader whose they are, and keeps the arguments rule to itself: it is about what can name a
  session, not whose words they are, and the goal tracker keeps no slash command as a request.
- The `session-namer.sh` hook, which titled every session `<project>-<MMDD>` on the first prompt,
  is retired in the same change (Dan, picker, 2026-10-04, over keeping both and over keeping only
  the hook). While it ran, every session had a name long before the 10 minute mark, so this mod
  correctly never named anything. A session is now unnamed for its first 10 minutes.

### Scope modes and away and home (#616, #621), built

One mod, `scope-modes`, because the two share their state: the status bar holds one list of modes
for the amber line, both are switched by Dan's own words read off the same prompt, and both judge
the same Bash calls. What the specs and the rounds settled is as above. What they did not settle was
taken from the spec's words or the existing patterns, and each is open to Dan changing it:

- Only Dan's own prompts switch a mode (his Enter, or his phone through Remote Control); a peer
  session's message, a plugin or a notification never does, so nothing else can lift no build.
- Only phrasings aimed at Claude switch a mode, never the words in passing (Dan's picker,
  2026-10-04, PR #686). The milestone audit (#702) found the away, home, no coding and build
  phrases still matched anywhere ("the user is stepping away from the form" switched every session
  to away), so every phrase now has to start an instruction of its own: the message, a sentence,
  a line, or a clause after a comma, semicolon or colon, led by nothing but the words a request
  to Claude opens with ("ok", "so", "please", "can you", "let's", "you can", and "I'm" for away
  and home). A phrase in a sentence ending in a question mark never counts.
- One scope mode at a time: turning on no build while winding down replaces it, and the other way.
  Away is separate and can be on with either; both show, the scope mode first.
- The words: `/nobuild` answers "No build is on.", `/winddown` "Winding down is on.", `/build` "No
  build is off." (or "Winding down is off.", or "No scope mode was on."); `/away` and `/home` answer
  "Away is on in this session and 2 others." and name any session that could not be told.
- Every switch, by a command, by Dan's words or by his yes to "Switch to build?", tells Claude to open its reply with one short
  acknowledgement (#1055, Dan 2026-10-09: "have claude ack me when I enter winddown or build or
  anything similar stating what the mode does"): the mode's name, the mode it replaced when another
  was on, and in two or three sentences what Claude will and will not do now and how it ends; turning
  a scope mode off says what it no longer stops. The words come from one definition per mode in
  `hooks/modes.ts`, which each mode's note on every prompt is built from too. Winding down will not
  start anything new, and names what its guard refuses outright in the very words the refusal uses
  (`NEW_WORK` in `hooks/winddown.ts`).
  Sleep and waking get the same acknowledgement (#1086, Dan 2026-10-12: "Sleep and wake get the same
  mode switch acknowledgement as the other modes, defined in modes.ts and tested the same way"):
  `/sleep` that starts it and a wake that ends it, by `/wake` or "I'm up", each say it, from the
  `sleep` and `wake` definitions, waking opening with "Sleep mode is off." as home stands beside away.
  Only a switch is acknowledged: a `/sleep` that changed nothing and a `/wake` with nothing to wake
  say nothing more. `/sleep` still prints what it started and `/wake` what waking did; "I'm up" adds
  the acknowledgement right after the line saying what waking did, with any other switch the same
  message made, so the reply opens one way.
- A no build refusal is the grey blocked card titled "Blocked by No build", with "Claude asks you:
  Switch to build?" as its safe way; a winding down refusal is titled "Winding down"; a held action
  "Away". "Switch to build?" is asked by the mod in Claude Code's question dialog when Claude calls
  its `switch_to_build` tool, so only Dan's press lifts no build: the dialog reads "Claude wants to
  <change>. Switch to build?" with Yes and No.
- One edit goes through no build on an approval (#1483, Dan's sign off of 2026-10-22, picker answer
  "Let the approved lesson edit through": "with no build on, the single Edit of ~/.claude/LESSONS.md
  matched to an approval from the lesson check or ask-before-saving is let through; every other edit
  stays refused"). Recording a lesson is review work no build already permits, and on 2026-10-22 the
  only way through was switching to build for the whole session. The pass is `lessonsEdit` in
  `hooks/nobuild.ts`: the main session's Edit tool (never replace_all, never Write, MultiEdit or a
  shell route) on `<home>/.claude/LESSONS.md` spelled exactly so, and then only when ask before
  saving's noun, `$.askBeforeSaving.isApproved`, says a live, unspent approval matches it, matched by
  that mod's own predicates as a call sent again is, never a second approval record here. The noun
  only looks: ask before saving spends the approval at its `tool.check` as the call passes, so a
  resend is refused. That mod not loaded, out of step or failing reads as not approved.
- No build is a guard against the usual routes Claude takes, not a sealed box (Dan, 2026-10-04,
  recorded on #730): it reads what Claude reaches for when an edit is refused, and a determined route
  around it (a script that writes what no word names) is not what it is for. #730 was the last pass
  on its routes inside the mods milestone; any found after it collect in one backlog issue outside
  the milestone (#760), never another round here.
- What no build reads (#702). A shell or interpreter's program is judged where the guard can read
  it: inline (`python3 -c`, `node -e` or `-p`, `perl -ne`, a shell's `-lc`, whose commands are read
  by mod-kit's reader like `bash -c`), a here-string, or text `echo` or `printf` pipes in, and since
  #712 a heredoc's body: no build reads every command and every file a call changes through
  mod-kit's readers (`$.modkit.pipeline`, each command with its program and the judge's verdict, and
  `$.modkit.writes`), keeping no reader of its own (L613), so `python3 - <<'EOF'` is judged by what
  its body does and `bash <<'EOF'` as the commands it runs. A program piped in from anything else,
  or fed by a heredoc with no body, is refused as one it cannot read, as psql fed a heredoc still
  is. The refusal tells Claude that inline code or a heredoc is read and judged, so code that only
  reads still runs. A script file runs, named as an operand or fed on standard input (`cat build.py
  | python3`), as tests and checks do. A removal says so ("this would not remove dist"), as do a
  folder made and a mode changed; a relative path after a `cd` is judged where it lands, so a note
  written after `cd` into the scratchpad is one. Also refused: `curl -o` and `-O`, `wget` writing a file, `find -delete` and `-exec`
  on what it finds, `awk -i inplace` and `ruby -pi`. Allowed, which it refused before: a GraphQL
  query through `gh api graphql` and a mutation that is issue, label or milestone work; SQL whose
  strings, comments or functions (`replace()`) read like a write; and Claude's own notes outside
  the project, its memory files and plan mode's plans under the home folder's `.claude`. A check
  of a call that throws refuses the call, under any mode, since a skipped hook would let it run.
- After the lessons review of #714: every inline script is judged where the interpreter runs every
  one (`perl -e a -e b`, ruby, node, osascript); what a `find -exec` runs is read as a command of
  its own, its git reading and program included, so `-exec git checkout` and `-exec sh -c` are
  judged; every operation in a GraphQL document is judged, a mutation that spreads a fragment
  being one it cannot read; SQL is read with and without backslash escapes, so `'it\'s'` cannot
  hide a write, and quotes that close under neither reading cannot be judged; and the clients' own
  commands are judged: `\copy ... from` and sqlite's `.import` change data, `\i`, `\gexec`,
  `.read` and `source` run SQL it cannot read, and `\!`, `.shell` and `.system` run a shell.
- How inline code is judged, since the third review of #714 found a hand list of write idioms let
  every route not on it through. Inline code is found by each language's own option grammar
  (mod-kit's `hooks/program.ts` since #712): a flag that takes a value takes the rest of its cluster or the next word, so
  ruby's `-rtime` and perl's `-Mfeature` are no `-e`, perl's `-lane` is `-l -a -n -e`, and node's
  `-pe` is `-p -e`; every script given is judged where the language runs every one, and a program
  in a file (`awk -f`, `sed -f`) cannot be read. The code is then judged per language by what it can
  do (mod-kit's `hooks/code.ts` since #712), for python, node (and deno, bun), ruby, perl, AppleScript, awk and sed:
  write or update a file (python's `open` in any of w, a, x or +, pathlib, `os` and `shutil`;
  node's `fs` write, stream and remove calls; ruby's `File`, `IO`, `FileUtils`; perl's `open` for
  writing, `unlink`, `rename`; AppleScript's write permission; awk's print to a file; sed's `w`),
  run a process (python's `os.system`, `os.exec*`, `subprocess`, `pty`; node's `child_process`;
  ruby's `system`, `exec`, `spawn`, backticks, `%x`, `IO.popen`; perl's `system`, `exec`, backticks,
  `qx`, `open` to a pipe; AppleScript's `do shell script`; awk's `system` and pipes; sed's `e`),
  or build code at run time (`eval`, `exec` of a string, `new Function`, `__import__` or `require`
  of a computed name), which cannot be read. The refusal names what was seen. It reads the text,
  not a parse, so a word that only looks like a call errs toward a refusal; code that writes
  through a library it calls (SQL through a python driver, say) is not seen. A database client is
  read by its own options (`hooks/sql.ts`): every `-c` psql runs, every argument sqlite runs, a
  script file (`-f`, `-init`) as one it cannot read, and what it writes itself: psql's `-o`, `\o`,
  `\w`, `\g` to a file, `\copy ... to <file>`, sqlite's `.output`, `.once`, `.backup` and `.save`,
  MySQL's `tee`, each allowed to the scratchpad, and a shell when the target is `|command` or a
  `program`.
- After #714 merged (#724). Only a `|` (or `|&`) feeds a command what another prints: the command
  before it in a list joined by `;`, `&&`, `||`, `&` or a new line feeds it nothing, so
  `cd repo && python3 --version`, `git status; node -v` and `ls && bash` run, where no build had
  refused them as scripts it could not read. Only the reader can see which separator stood outside
  the quotes, so mod-kit's `$.modkit.pipeline({ command })` gives the same commands as
  `$.modkit.commands`, each with `pipedFrom`, the words of the command a `|` feeds it from; every
  command in a piped subshell, an `if`, `while`, `until`, `for` or `{ }` group, or a shell's `-c` or
  `-lc`, reads what feeds it, and a group's output piped on cannot be read. The reader also looks
  past the reserved words that lead a command (`then git commit` reached every guard as a command
  named then), and past each word that only runs the command after it by that word's own options, so `timeout 5`, `nice -n 10`, `stdbuf -oL`, `env -u HOME`, `sudo -u dan`,
  `xargs -I {}` and `rtk` (which rtk-rewrite.sh writes in front of every gh and git command; added
  for claude-config#1181, when the overnight judge read `rtk gh pr merge` as no merge while the merge
  gates read the merge) no longer hide the interpreter, git or file command behind them from any guard;
  `command -v` runs nothing and is the command itself. Inline code is read in its language's one
  spelling of a capability before it is judged: python's `__import__('os')`, `import_module`,
  `sys.modules`, `import os as o`, `o = os`, `from os import system as run`, a star import and
  `posix` all reach `os`; node's fs renamed, imported or destructured is `fs`; ruby's
  `Kernel.system`, `::Kernel.system`, `Kernel::system` and `IO::popen` are the builtins, and
  `send(:system)` or `method(:exec)` on any object runs a process; perl's `CORE::`,
  `CORE::GLOBAL::` and `POSIX::` builtins are the builtins, and `IPC::Open3` and its kin run a
  process. Python's `open` is read by where each API takes its mode, so `Image.open('a.png')` and
  `gzip.open('data.json.gz')` only read; dbm and shelve are read by their flag (shelve creates by
  default), a method's first argument is its mode only when it reads as one, and only the part
  before tarfile's `:` decides. MySQL's `-p` takes only the password attached to it, so no letter
  of a password is read as `-e`; its `--init-command` is SQL it runs, and `--pager=<command>` runs a
  shell. Away holds an AppleScript in a file (`osascript notify.scpt`, or one redirected in) and one
  that runs a script it cannot read (`run script`), as it holds one fed by a heredoc with no body.
- The routes left from #724, closed in #730, each tested: a `case` pattern's `)` no longer cuts a
  piped loop's feed (`curl x | while read l; do case $l in a) sh;; esac; done` is refused); ruby's
  `send(:spawn_worker)` and `method(:fork_helper)` name no builtin, the whole name having to be one;
  away holds `cat script.scpt | osascript`, the file being the script it runs; a wrapper in front of
  what `find -exec` runs is looked past (`-exec timeout 5 python3 -c ...`); `env -S` runs the command
  line it splits; a heredoc or here-string feeding a shell's `-c` feeds the commands it runs; a file
  command xargs gives its files to cannot be read for which files (`ls | xargs rm` is refused, `ls |
  xargs wc -l` runs); python's `fileinput` in place and pathlib's `.rename` and `.replace` write
  files (a plain `str.replace` does not); `mariadb` is read as the mysql client it is; away holds a
  JavaScript for Automation dialog (`app.displayDialog()`); and an input redirect written without a
  space (`cat<<EOF`, `python3 -<<EOF`, `cmd<file`) is read. The session tests read with mod-kit's
  own reader rather than a stand-in that split inside quotes: a test cannot import another mod's
  files, so each mod whose tests need it keeps a byte for byte copy under `tests/mod-kit`, which
  `tools/check-mod-shared-parts.sh` holds to mod-kit's own, naming the `cp` that brings a stale one
  back.
- Winding down finds what to finish from the branch the session is on when it turns on: its PR, the
  issues the PR closes or refers to (Refs, Ref or References, never Part of, which names an epic as
  often, #1812), and the branch and worktree. An open one is finished, the verification its fix
  still owes included, and the refusal names what is left on it (the merged PR's stated next step,
  else the issue's last comment) and tells Claude to do it, never to ask Dan whether to turn
  winding down off or close it unfinished. The deploy is the is it live mod's verdict for that PR
  (#687), read through `$.isItLive.verdict` in the repository GitHub's own link for the PR names,
  never Claude's word: only Live or "no deploy step recorded" finishes it; deploying, could not
  confirm live, no card yet, and a verdict that cannot be read each keep the turn end refused
  and say which, and with is it live not loaded the deploy is unmeasured, never live. On the default branch with no PR and nothing uncommitted there is nothing to
  finish; outside a repository too. A check that cannot read GitHub never counts as finished. It is
  checked at each turn end and each minute, and the toast reads "Wind down finished: safe to close
  this session."
- The session's own folder going is wind down's own end state (#1059): cleaning up removes the
  session's worktree, and a process started in a folder that is not there fails naming the command
  (`posix_spawn 'gh'`), never the folder, so a finished session was refused the turn end for ever,
  told gh could not start. The main working tree and the repository's owner/name are kept with the
  target when winding down turns on. Once the folder is gone, GitHub is read with `--repo` from a
  folder that is there, and the branch and worktree lists from the main working tree; with the main
  working tree gone too, no checkout is left to hold the branch or a worktree; uncommitted work went
  with the folder. With no repository to name, or a start that fails because its folder went, the
  refusal says "the session's directory <path> no longer exists".
- What winding down finishes, as the milestone audit (#702) left it. Turning it on again (the
  phrase or `/winddown`) keeps the target it has, PR included, rather than reading it afresh. While
  the session sits on its default branch with no PR, each check reads the branch again and follows
  the session onto one. It finishes every PR this session opened, whether or not the session's own
  branch has a PR (#856; before that only a session with no PR of its own looked, and a session
  whose branch PR was finished parked three PRs it had opened "waiting on you"): each `gh pr create`
  the session or any of its agents runs is noted from the link gh prints, so a PR an agent opened in
  a worktree the session is not in is finished before "safe to close", and only those, so another
  session's PRs never hold it; the branch's own PR, matched by its link, is read once. Each is read
  in the repository its link names, its branch the PR's own head. A PR in
  another repository than the session's has its branch on GitHub checked there, while its local
  branch and worktree, in a checkout this session cannot see, are said to be unreadable rather than
  read as cleaned, so winding down does not call it finished. A note that cannot be made is
  toasted, since winding down would not know that PR. An agent named after this
  branch's PR, an issue that PR closes, or a PR the session opened goes ahead (the PR is looked up
  first when it has not been yet); any other issue number is still new work.
- Winding down means finalizing everything (Dan, 2026-10-06, #856: "winding down means finalizing
  everything. ask me questions if you have them when they come up but those should be merged"). Its
  note, the `/winddown` context and the turn end refusal all say it the same way: winding down
  finalizes everything the session has open, every PR it opened is merged and never left open
  waiting on Dan, and when a decision or sign off is needed Claude asks him right then with an
  AskUserQuestion picker, one question at a time, and merges once he answers. Asking is never new
  work, so AskUserQuestion is never refused while winding down.
- A PR Dan chose to leave open (#917). On 2026-10-07 a session asked Dan twice through a picker
  and he chose both times to leave a partner repository's PR for its reviewer, and winding down
  still refused every turn end. The one way a PR stays open is Dan's own answer to the mod's
  `leave_pr_open` tool, never a reading of anything else: it reads the PR's head commit first, asks
  "Leave PR #N in owner/name open, or merge it?" (the question as #3966 below draws it) with Leave
  it open or Merge it, and records only his Leave it open, as `leftOpen` (the
  repository, number, that head and why). The finish check matches each PR it reads against that
  record by repository and number and compares its head: the same head is settled, said apart as
  "Left open by Dan's choice" in the turn end refusal and the finish toast; a new head is
  outstanding ("has new commits since Dan chose to leave it open"), so his answer never covers
  commits he was not asked about; a head GitHub did not give is outstanding and says so. With no
  record, #856's default holds. Any answer but Leave it open withdraws an earlier one. A picker
  Claude asks itself through AskUserQuestion is never read as his choice to leave a PR open or
  closed, since which PR it was about and what the answer meant would be inferred (the one answer
  read from such a picker since, his pick to close a PR unmerged, is the next entry, #3779).
  Nothing is asked about a PR that cannot be
  read or is not open, and while Dan is asleep the question is noted for his morning report.
- A PR Dan himself chose to close unmerged (#3779). On 2026-11-26 Dan picked "Close it unmerged"
  in a session's picker about a pull request, the session closed it, and an hour later winding down
  sent it back to be reopened and finished: `leave_pr_open` found no recorded reason in his exact
  answer, and he was asked again. This is the one answer read from a session's own picker, and it
  keeps what #917 was guarding, that nothing is inferred. It is read only from the dialog's result
  as the mod's hook on AskUserQuestion receives it, which no session can write (a closing comment,
  `dan_said` and an answer the call carries itself never count); it must be an answer the picker
  offered and he picked alone, in words he could read whole, whose whole wording closes the pull
  request and says it is not merged ("Close it unmerged", "Close PR 31 without merging");
  and the words he read must name exactly one pull request as a pull request, the answer if it
  names one and otherwise the question. Another number the question names with a # may be a pull
  request too, so his answer counts once GitHub has said it is none, waits (never sent back to be
  reopened) while GitHub cannot say, and where it is one stays on the record marked `notKept`,
  settling nothing. It is kept as the same
  `leftOpen` record a "Leave it closed" answer makes, marked `picked`, so one rule decides what is
  left as it is. "Leave it open" and "Leave it closed" in a session's picker are still never read.
  An independent read of the first build, before it merged, changed four things. Begins "Close" and
  says unmerged had been two separate tests, so an answer that closes an issue and says only that
  the pull request stays unmerged was read as closing the pull request it leaves open: now any
  other word in the answer (another thing closed, "later", "once") makes it no decision, and he is
  asked. The record was
  said nowhere until winding down refused a turn end, and not at all when its pull request was the
  last thing outstanding: now it is said to the session and in the transcript the moment it is
  made, withdrawn or cannot be made, and every turn end of a session holding one names the pull
  request and quotes his answer, winding down or not, in the transcript unless that turn end's own
  refusal already lists it as left closed. A later answer of his in a picker naming that pull
  request while it is still open, other than to close it unmerged, withdraws it, where before
  nothing did (GitHub is asked whether it is open only then; closed, his pick has been carried out,
  so a picker that merely mentions it never has him asked twice). And a pull
  request named by number alone is placed by the pull requests the session opened (one under that
  number says which repository, two record nothing), with "PR 31 in owner/name" read as naming
  that repository, where before another repository's pull request was recorded as this one's.
  The review of the script that counts this reading then found one pull request named twice, in
  words and by its link, read as two, so his answer recorded nothing. It is one now where the link
  is to the repository its number alone is placed in, and that placing is made before the picker
  is read, only for a number a link holds. A link to another repository's pull request of the same
  number is still a second one (taking the link's word wherever the numbers match was the looser
  reading, not taken: asking him is the harmless side).
  That record now has three writers (his pick, `leave_pr_open`, and the finish check placing a
  pick's other number), and the finish check waits on GitHub between reading it and writing it. So
  every one of them changes the record as it stands at the moment of writing (`changeLeft`: a
  write that lands only on the version read, made again on a newer one), and what GitHub said is
  applied only to an answer that is still the one it was asked about. A list read earlier is never
  written back whole: the first build did that, and an answer of his recorded during the wait was
  written over (the lessons review of this change). The rules are `hooks/closedecision.ts`.
- Whose branch it is (#1074). On 2026-10-11 winding down refused every stop of a Slate session on a
  branch whose PR had merged a month before, because the shared primary checkout sat on it, and
  Dan's "leave it as is", given twice, had nowhere to be recorded. A branch is the session's own only
  once the session or one of its agents created it (`git checkout -b`, `switch -c`, `branch`,
  `worktree add -b`), committed to it, or pushed it (by name, or a push naming none), noted after
  each Bash call whatever mode is on (`branches` in its state). A commit or a push naming no branch
  is of the branch checked out where it ran, which is known only for the session's own call in its
  own folder, or the absolute one `git -C` names: an agent's (in a folder of its own) and one after
  a `cd` name none. Committing is counted too, beyond the issue's created or pushed, so commits the
  session made and never pushed are never let go as nothing to finish. A branch the checkout merely
  sat on is read as the default branch is: no PR is looked up for it, its branch and worktree are
  not asked to go, its uncommitted work still counts, and the check follows the session onto a
  branch it moves to. Dan's answer to the `leave_branch` tool ("Leave the branch X in owner/name as
  it is, or clean it up?", Leave it as it is or Clean it up) is recorded by repository and branch, one per
  branch, and settles the branch here and a worktree on it, and the uncommitted files the question
  showed when the session's checkout is on it; it covers no other file, as an answer about a PR left
  open covers no later push. The branch on GitHub is not covered, since it holds no checkout. The
  turn end refusal and the finish toast list it as left as it is by his choice.
- A branch for cleanup that finishing needs (#1051). On 2026-10-09 the claude-config checkout held
  one line a monthly job had appended to a committed record; winding down counted it as unfinished
  and refused the branch to commit it on, so it could finish only with Dan turning it off ("we
  should probably have a bypass for situations like this"). Uncommitted work is now named by its
  files, the refusal naming both ways out. The `open_cleanup_branch` tool asks Dan "Open the branch
  X to commit N files this session wrote, or not?", naming every one of those files below it, with
  Open it or Do not, only while winding down
  and only when something is uncommitted, and records only Open it, with the checkout and the files.
  That branch may then start once, by `git switch -c` or `git checkout -b` (which carry the changes
  onto it; `git branch` and a new worktree leave them behind, so stay refused), while nothing
  beyond those files is uncommitted (and something is: a leftover answer covers nothing). His answer
  is used up, and the start toasted, only once the checkout is on that branch after the call ran, so
  a call refused beneath this mod or a switch that failed keeps it. Any other branch is refused as
  before, and one he agreed to with other files changed since is refused naming them.
- The three questions carry a recommendation and say what each answer does (#3966). On 2026-11-30
  `leave_branch` asked Dan about a branch that was committed and pushed, with no pull request. The
  question had no place for a recommendation (its one free text was worded as the reason for
  leaving), did not say what state the branch was in and did not say what either answer does, so it
  took him three rounds, two of them answered in his own words ("you should give me a
  recommendation", "can you commit it without merging to main?"). `leave_pr_open`, `leave_branch`
  and `open_cleanup_branch` now ask through one module, `hooks/branchasked.ts`. A call passes
  `recommend`, one of the question's own answers, and `reason` (at most 160 characters); a call
  without them is refused in words that say what to pass, the stricter of the issue's two choices,
  so a question never reaches him without one. The tool reads the state itself when it asks (git
  for the branch on this Mac, its worktree, its uncommitted files and the commits GitHub lacks,
  asked of GitHub and never of the last fetch; GitHub for the pull request, since a squash merge
  leaves a merged branch no ancestor of main), and a fact it could not read is said as not read,
  never as nothing. Each answer's line is worded from that state by the rules the finish check
  applies, so it names what is deleted and where. The dialog draws a mod's answers with no
  description under them, so those lines are in the question, and the recommended answer is drawn
  first with "(Recommended)" in its label. An answer in his own words is a choice of neither
  answer: it still withdraws an earlier answer (the stricter side for the finish check), and the
  session is told he has not answered, with his words, where it was once told he "did not choose",
  which read as a no. Each question hands back, with its text, what its answer records (the files
  "Leave it as it is" covers, the commit "Leave it open" stands at, the files "Open it" carries),
  and the tool records that and keeps no list of its own, so a record holds nothing the question
  did not show. The branch and pull request questions name every uncommitted file while the names
  fit the dialog's limits. The branch question names them in the state line and again in the leave
  answer; where that does not fit and every file named is one the answer covers, it names them in
  the state line alone and the answer says "those N files"; where no naming fits, both it and the
  pull request question say how many files there are and name none, and a leave answer then
  records that number and no name, so up to that many of the session's files may stay uncommitted.
  The cleanup question always names every file, or is not asked: its answer lets a branch carry
  those files. It is also not asked about a name a branch on this Mac already has, which git
  cannot make a new branch under. Any question that still does not fit is not asked. No answer
  that leaves something says a wait ends or goes on, and "Leave it as it is" says Claude "may"
  still delete a merged branch on GitHub: what winding down waits on depends on whether the
  branch or pull request is the session's own, which the state the question reads does not hold
  (it waits on nothing of another session's branch, and reads no uncommitted file beside a pull
  request of the session's). So those answers say that winding down does not wait, and what the
  answer does not cover (another file, a later push, the pull request reopened). Beside a pull
  request that is open, or closed without merging, "Leave it as it is" says what stays on this Mac
  and that it settles nothing about the pull request, whose merge may still delete the branch on
  GitHub: it never says nothing is deleted there, which holds only of a branch that is not the
  session's. A branch and GitHub's copy of it that differ are told apart four ways: only this Mac
  ahead, only GitHub ahead, both, and not known. Where GitHub's commit is on this Mac each side is
  counted; where it is not, nothing is counted, and the question says GitHub's copy has "at least
  one commit" this Mac lacks, never a number it did not read. What deleting the branch on
  GitHub loses, where no pull request is merged first, is said once, in the state's "Not pushed"
  line beside the commits it is about, and an answer that deletes the branch there, or says Claude
  may still delete it, says "with the loss said above" and only where that line says it. Where
  the two copies were compared the line says "deleting that copy loses what only it holds", never
  every commit counted: the commits GitHub's copy has that the branch here lacks can be another
  branch's too (GitHub's "Update branch" merges main into the copy), and those stay where they
  are. Where the branch is not on this Mac, or the comparison could not be read, it says "every
  commit that is only there", or beside a merged pull request any commit only there that it did
  not merge. With an open or closed pull request the pull request is merged first, which carries
  GitHub's commits, so none is said to be lost. A closed pull request whose branch is read as gone
  from GitHub is not said to be simply reopened: GitHub reopens none whose branch is gone, so the
  answers say the branch is pushed there again first. Beside an open pull request, a branch read
  as not on GitHub (a pull request opened from a fork has its branch in the fork) is not said to
  be deleted there: "Clean it up" says the pull request is merged first and that nothing is left
  on GitHub to delete, as the pull request question does. A branch GitHub was not asked for (one
  that is not on this Mac, or is in another repository) is said to stay or be deleted there "if
  it is there", in every answer of both questions, an open pull request's included. That a branch
  is not on GitHub is said of the branch ("Its branch, which is not on GitHub, stays as it is on
  this Mac, with the main folder on it"), ahead of any folder named, so it cannot read as the
  folder's. Whether a branch is on this Mac, and where
  this session's checkout stands, each have one reader that the questions and the finish check
  share (`branchHere`, `sessionCheckout`), so a read of the branch that fails says the same in
  both: the first line of git's words cut at 80 characters, or "exit N" where git said nothing.
  The cleanup question takes the branch its folder is on
  from mod-kit's `$.modkit.branch`, and shows a detached head, a folder in no repository and a
  read that failed each as not read, with the reason. The longer sentences cost rows, so a
  question that does not fit the dialog whole is tried in two shorter forms before any file goes
  unnamed, since neither changes what an answer covers or records. First the folder's path is
  cut to its end behind "..." (`shortPath`: 60 characters at most, the mark counted, cut at a
  slash where that leaves a name whole; where that would leave the folder's own name alone, as
  under a parent whose name is longer than the cut, the end of the parent's name stays with it).
  Then, with that, each failed read's reason is cut to
  its start (35 characters and "...", 38 in all), while the fact that the read failed stays whole. A
  failed read's reason is written out once in either form: a fact under it that failed the same
  way points at it. The branch name and the pull request number are never cut, the main folder's
  path is in the state alone and the answers say "the main folder". A question shows one folder,
  so each path is cut by its own length: two folders that differ only before the cut are shown
  as the same text, each in its own question, which also names the repository and the branch.
  How long a reason a question then takes
  depends on the lengths of the branch name, the repository name and the folder, so no number is
  stated here: the rows under "the questions fit the dialog at the lengths of real names, and are
  still drawn past them" (`tests/branchasked.test.ts`) measure it in every state of the three
  questions, at short names, at the lengths of real ones and past them. A question that does not
  fit with the reason passed is not asked, and the refusal says how many characters of that
  reason fit, or that none does (`fitted`, by trying shorter starts of the reason passed), so a
  session need not try lengths. How rows wrap depends on the words, so another reason of that
  length may not fit: the refusal also says the length at which any reason fits, whatever its
  words, a character outside ASCII counted as two (`anyRoom`, from the least width a line of so
  many rows can have: with one row left for the reason that is the row's own room, and with two
  it is 75 characters, where a sentence of ordinary words fits to about 115).
  Where the names of the uncommitted files fit in none of those forms, the branch question and
  the pull request question count them: the state line says how many files are not committed and
  that the question does not show their names (true whether they are too long or hold a
  character the dialog does not show), and the branch question's "Leave it as it is" says in one sentence
  that winding down does not wait on this session's files, not named there, while so many or
  fewer are uncommitted: the number of them this session wrote, which is smaller than the state
  line's where another session's files are uncommitted there too. It names what winding down does not wait on, since beside an open
  pull request it follows "This answer settles nothing about pull request #N", which winding
  down does still wait on. (With the longer "does not wait on this session's uncommitted files,
  not named here, while they stay at N or fewer", 2 of the branch question's 70 states in the
  main folder took a reason of 36 where they take 80.) That sentence takes two rows at most and is shorter than the one that
  points at files named above it, so how many files are uncommitted does not decide whether
  those two questions are asked: the grid holds states of 5 and of 40 files named at the lengths real files are (9 to 56
  characters), in a worktree and in the main folder, and at the lengths of real names each is
  drawn with a reason of 80 characters. The cleanup question names every file and counts none,
  since its answer lets a branch carry those files, so its room does depend on them. Measured at
  the lengths of real names, in lines: a reason of 80 characters up to 9 such files in the main
  folder and 8 in a worktree, where both its folder's branch and the new branch were read; up to
  8 and 7 where the folder's branch was not; up to 5 and 4 where neither was; and with one file
  more in each, a reason of 46 or 47. From the next file on its lines take no reason at all.
  Before these questions were drawn in lines the tool asked one sentence naming every file, at any
  size, and that was the one way to get such files committed while winding down. So from there
  the question is asked in that sentence (`cleanupSentence`): "Open the branch B to commit
  <every file> (Claude recommends "Open it": <reason>)? Winding down lets it start for these
  files only, and finishes it like any other PR." A paragraph is held to the dialog's cut at
  2,000 characters alone, never to rows, which is what the tool asked before; the 20 rows stand
  for text of several lines. The sentence keeps the recommendation and its reason (R1) and says
  what opening does; it says nothing of "Do not" (R2 in part), and it shows the files the tool
  read and none of the state lines, neither the folder, its branch nor whether the new branch
  could be read (R3 in part). Where the words naming the recommended answer would put the
  sentence past the cut, the reason stands alone in the parenthesis, as it did before, and the
  answer recommended is shown by its mark among the answers only: with a reason of 80 characters
  that is 38 files of these names. A reason for "Do not" then stands unlabeled in a question
  about opening, and reads as a reason to open until that mark is seen. The sentence is asked
  only where Dan would read every
  character of it (`lineFault`: the dialog's own check of characters and markup, a word at a
  time, so that its limits of size hold each word and not the sentence: one word of more than
  1,500 characters is refused, longer than any path macOS takes). The lines are judged as one text (`askFault`), in which a line
  break is ordinary. A file's name is never why either form is refused (Dan, 2026-12-01: "Ask
  main's sentence for odd names too"). A name `lineFault` would refuse where it stands in the
  list (a line break, a character not seen, any space but the plain one, U+202F in the name
  macOS gives a screenshot among them, or markup that hides text: a tag, a link, a character
  code, between backticks or not) is shown by `shownName` in double quotes, quoted as git
  quotes a name (`gitQuoted`, the writer beside the reader of `git status`, which reads the
  quoted form back as the real name): a quote, a backslash and each such character behind a
  backslash, as git's letter or the octal of its UTF-8 bytes, with `<`, `]` and `&` among
  them, since every markup the check refuses is written with one of those three. So
  `"notes\ndraft.md"`, `"docs/\074b>.md"` and
  `"Screenshot 2026-12-01 at 10.48.18\342\200\257AM.png"`. Two more kinds of name are quoted,
  as `git status` quotes them. One holds a double quote or a backslash, the two characters the
  quoted form is written with: left as it is, a file named `"notes\ndraft.md"`, its quotes part
  of the name, would be shown exactly as the file with a line break is, and it reads
  `"\"notes\\ndraft.md\""`. The other has a plain space at its start or its end, or is nothing
  else, and nobody could see where it starts or ends in a list (`"trail.md "`). The escape was chosen over a plain
  space with a mark on the name: two files whose names differ only in the kind of space would
  read as one, and his answer is recorded against real names. Both forms show such a name the
  same way and say once what a name in double quotes is (in a second wording, `SPACED_NOTE`,
  where a file's name has a space at an end, which no backslash is written for), and both are judged by the same
  checks as before, on the text with the name quoted. A name he reads as written is shown as
  it is. `opens` holds the real names. The quoted form is longer, and the sentence about it is
  128 characters (183 in its second wording): with one such name among ordinary ones the lines take a reason of 80 up to 7
  or 8 files in the main folder, and the sentence holds 35 or 36 files, where ordinary names
  give 9 and 38. At those few counts main's raw sentence is within the cut and this one is
  past it, and the rule of length is the one for any name: a shorter reason, then the
  refusal. `leave_branch` and the pull request question are as they were: a file whose name
  they cannot show is counted, and a line break in a name stands as it is. Past the cut with the reason alone (with the repository's own names: not asked from 40 files,
  and at 39 only with a shorter reason) it is not asked, since the dialog would cut it and the record would hold
  names he was not shown; the refusal then names `leave_branch` for the branch the folder is on,
  where his "Leave it as it is" leaves the files uncommitted and ends the wait on them. `leave_branch` covers a
  folder's files only by the branch the folder is on, so on a detached head, or where that
  branch could not be read, no tool covers them: the refusal says that and that Dan can turn
  winding down off. Nothing more is built for that case. A shorter reason that the
  lines take is the session's to pass, so the lines, which show the state, are asked wherever
  they can be.
  Not built: the question reading whose branch it is, so that it could say exactly what winding
  down then does (#4018, which also holds the pull request Dan already chose to leave closed,
  which the question does not read before saying it is reopened and merged first); and an answer
  that deletes a branch on this Mac and keeps it on GitHub when it has no pull request.
- Whose uncommitted files they are (#1108). #1074 settled whose branch it is, yet every uncommitted
  file in the checkout still counted as the session's own, so in a shared primary checkout another
  session's untracked files blocked every stop until Dan answered `leave_branch`. Now the mod notes,
  after each call that ran (never one refused here or beneath), the files it wrote, whatever mode is
  on, from the session or any of its agents (`written` in its state): the file an Edit, Write,
  MultiEdit or NotebookEdit names, and for a Bash call what mod-kit's one write reader names (its
  files, its other changes such as a removal, and a program's named targets; a removal reaching a
  whole folder stands for everything under it, while a copy onto a name that may be a folder stands
  only for the places it can land, never the whole folder, and a made folder for no file). Only
  those count as the session's uncommitted work, in the finish
  check, the `open_cleanup_branch` question and its coverage, and the `leave_branch` question. A file
  it cannot attribute (another session's, a job's, or written by a route the reader cannot name, such
  as a script) never blocks, and the finish toast names it once: "Left uncommitted, since
  this session did not write them: ...". A note that cannot be made is toasted, as a branch note is.
  The #1051 case itself, a line a monthly job appended, is now not the session's and does not hold it.
  Since #1123 what git itself changed counts too, so a session cannot finish with it uncommitted
  while the toast names it as another's: git mv (the destination, and the source's own name inside
  it), git rm (also `--cached`, which leaves the file changed in git status), a checkout of a path
  and git restore of the working tree, which the write reader names apart as `byGit` (the design
  round guard and the collision guard judge it too since #1136; ask before saving does not); a patch git applies or am takes, by the paths its
  patch file names (both sides of each diff, its `-p` and `--directory` honoured); and a stash git
  pops or applies, by `git stash show --include-untracked --name-only` read before the call runs,
  since a pop drops it (one that cannot be read is toasted once, and the call runs). The checkout
  these are read in is git's `-C` folder or the session's; a cd earlier in the call is not followed,
  knowingly loose, since stash and patch paths belong to the whole checkout. Still not attributed: a
  checkout of one bare name (git may take it for a branch), a git pathspec pattern or `:/` path, and
  a merge, cherry-pick or revert left uncommitted by a conflict.
- How often GitHub is asked (#1037). The minute's check read every PR the session opened, plus one
  `gh issue view` per closing issue of each, every minute: about 2N GraphQL points a minute for N
  PRs, from the 5,000 an hour every gh command on the Mac shares (#1014). Measured on 2026-10-12
  with GraphQL's own `rateLimit { cost }`, each of those reads (the PR's fields, an issue's state)
  costs 1 point and `gh` sends each as one request, so points equal gh calls. Now only what can
  still change is asked: a turn end reads afresh; the minute's check asks again about a PR once a
  wait has passed that starts at a minute and doubles to ten while its answer has not moved (and
  starts again at a minute when it moves); a merged PR is read once; its closing issues are read
  only once it has merged (an open or closed PR's issues decide nothing) and not again once closed;
  the default branch, and a branch that is not the session's, are not looked up at all; a read that
  failed keeps nothing, so the next minute asks again. A minute's check that finds nothing left
  reads afresh before winding down ends, so a kept reading (a push since Dan chose to leave a PR
  open, say) never finishes it. For three open PRs with two issues each that
  is 4 reads per PR in the first ten minutes instead of 30 (`tests/register.test.tsx` counts them),
  and nothing at all once each is merged with its issues closed.
- Held while away: opening anything (`open`, BBEdit), AppleScript that types, clicks or brings an app
  forward, cliclick and Peekaboo. Since the milestone audit (#702) also an AppleScript dialog
  (`display dialog`, `display alert`, `choose file` and the like; a notification banner takes no
  focus and goes ahead), an AppleScript fed by a heredoc, which cannot be read, browser tools that
  open a page or a tab (Playwright's `browser_navigate` and a new tab, Chrome's `navigate` and
  `tabs_create`), and the Artifact tool's open action; publishing a page goes ahead. A held tool
  call's row replays that call, its input given to Claude. The keystroke guard's own actions are
  held too (#707): it asks its heads up only beneath every mod's `tool.call` hook, so this mod's own
  hold comes first, and while away it hands the action to `$.scopeModes.hold` itself rather than
  ask in the band, which the phone cannot show. `hold` answers with the card and refusal this mod
  words for its own held calls, so the two read the same. A row reads as what it would do ("Open report.html in Google
  Chrome", "Type into Overture"), its button "Open" or "Do it". Pressing one takes the row away and
  asks Claude to do that one thing, so it still passes every guard (the keystroke guard's heads up
  included). The same thing held twice is one row. A /clear ends the session and every mode with it.
- The phone line ends every reply to a phone message while home, not only the first.

### Sleep mode phase 1: the sleep record (#840), built

Part of the Sleep mode milestone, after the engine spike (#839). Built in the scope modes mod,
because sleep shares away's holding, the band's mode line and Dan's own words read off the prompt.
What the plan settled is in #840; what the build decided, each open to Dan changing it:

- The record is the whole Mac's, `~/.claude/state/sleep/current.json`, never in `$.state`: no
  session caches whether the Mac is asleep. `readSleep` (`hooks/sleep.ts`) is the one predicate,
  asked with the file read afresh at each decision (a tool call, a prompt, the minute's tick, the
  commands, and `isAway` and `hold` for other mods), and the shell's `sleep_state` and
  `sleep_active` (`payload/hooks/lib/sleep.sh`) answer the same, checked in the same order. Both are
  held to `tests/sleep-fixtures.ts`, plain JSON after its `=` so the shell suite
  (`hooks/test-sleep-state.sh`) reads the same cases: asleep, none, expired, other-boot, unreadable.
  The version gate is `v >= 1`, so a later writer's added field still reads as asleep.
- One session can leave the night while the Mac sleeps on (`/wake-here`, #4437). Its mark is a file
  of its own, `~/.claude/state/sleep/awake/<generation>/<session>.json`, so the record stays the
  whole Mac's and a new night, having a new generation, starts with nobody out of it. `readingFor`
  (`hooks/sleep.ts`) turns an asleep reading into `awake-here` for that session, and the shell's
  `sleep_active --session` and `--payload` answer the same from the same mark, both held to the
  `AWAKE_FIXTURES` in `tests/sleep-fixtures.ts`. A session that cannot be named, or a mark that
  cannot be looked for, stays asleep. What belongs to the Mac (the keep awake hold, the night's
  report, the reminder's current night, ending the night) asks `macReading`, which reads such a
  session as asleep again.
- The mark is `/wake-here`'s alone (#4498). The command's own hook writes it (`placeMark`), so no
  tool call ever needs to, and none may: while the night runs, a call that would change anything
  under `awake/` is refused, in a sleeping session by the overnight rules and in a session that
  left the night by the same judge on its own (`awakeMarkRefusal` in `hooks/overnight.ts`). It is
  judged by where the call's changes land as mod-kit's write reader finds them (the Write and Edit
  tools by their path), never by a spelling of the write, and a removal counts, since it would put
  back to sleep a session Dan woke. A call that names the sleep state folder and holds a change no
  path can be given for, or changes that whole folder at once, is refused in words of its own that
  say how to write it so that it is read. Only the marks are held: the record, the notes, the
  queue's claims and every other file there are written by sleep mode's own scripts, which a call
  runs and does not spell. Awake, nothing is judged, since a mark counts only for the night its
  folder names and a night's generation cannot be known before `/sleep` makes it.
- What a script file writes is read by nobody before it runs, so a mark can still get there unseen.
  The session it marks finds it: `/wake-here` records the night it writes a mark for before writing
  it (`markedHere` in the session's state), and each minute a session that reads as out of a night
  that record does not name puts one finding in the night's report and tells Dan, once a night
  (`ownMarkFinding` in `hooks/wakehere.ts`). The mark is left where it is and still reads as a mark:
  whether to remove one is left to Dan, and is never done by a session or the mod.
- Only asleep is asleep. Past `until`, from another boot, or a record that cannot be read (not JSON,
  no version, no end or boot) reads as awake: a mute that cannot say when it ends must not hold
  (L523), and a stray page is better than a silence nobody sees. When this boot's start cannot be
  read (sysctl failing), only the boot check is skipped: a sound record still holds until its end,
  and is never called broken for what this side could not read.
- The night is the ET date of the evening: before 9 AM ET counts as the night before, and `until` is
  noon ET the next day, found in America/New_York whatever zone the Mac is set to, so a change to
  or from daylight time moves it an hour in UTC and never in ET. Tested at both edges and across
  both changes, with the clock injected. The turn was noon until #1479, so a `/sleep` in the late
  morning got a night ending within minutes (one at 11:59:55 AM ended 4.8 seconds later, #1469);
  Dan, 2026-10-21: from 9 AM a `/sleep` is the coming night and runs to noon ET the next day, and
  before 9 AM it still belongs to the night just ending, so the shortest night is the three hours
  from 8:59 AM. `nightOf` is the one place a night is computed (`NIGHT_TURNS_AT_HOUR`); every reader
  takes the record's own `night` and `until`, so a record written under the noon turn keeps its
  meaning. What sleep says of its end (`endSaid`: the /sleep reply, "already on" and the prompt
  note) names the real day, "noon ET today (Wed Oct 21)" or "noon ET tomorrow (Thu Oct 22)".
- `bootTime` is `sysctl kern.boottime`'s seconds, read once per session (a session lives inside one
  boot; a failed read is not kept). `/sleep` refuses when it cannot be read, since such a record
  could never be told apart from an old boot's. The mod's `bootOf` and the shell's `sleep_boot_of`
  take the number after the first `sec =`, both held to `BOOT_FIXTURES` in the same fixture file.
  The shell's first reader took the last `sec =` on the line, the microseconds, so every shell route
  read a sound record as another boot's and so as awake: no claim, no note, and every silenced
  route still paging Dan. Both suites had written their fixtures' boot the same wrong way they read
  it, so they agreed with themselves (L70); the real engine run (#838) found it.
- `bootSession` is `sysctl kern.bootsessionuuid`, a UUID only a restart changes, written beside
  `bootTime` whenever it can be read (the mod's `bootSessionOf` and the shell's
  `sleep_boot_session_of`, held to `SESSION_FIXTURES`). Which boot a record belongs to is decided by
  it whenever both the record and this side have one; only otherwise by `bootTime`, and then within
  300 seconds (`BOOT_TIME_TOLERANCE_S`, the shell's `TOLERANCE_S`), never exactly. macOS derives
  kern.boottime from the wall clock minus uptime, so a clock correction moves it with no restart:
  on 2026-10-08 it read 2 seconds earlier than the record 38 minutes after `/sleep`, and the shell's
  exact comparison read the night as another boot's (no claim, no release, no note) while the mod,
  holding its first reading, still said asleep. A real restart moves it by the whole time the Mac
  had been up, so a record of another boot still reads as awake.
- Written whole to a temp file beside it, read back, then `ln`ed into place: a link fails when a
  record is there, so two `/sleep` at once place one, and the other says sleep is already on. A
  second `/sleep` says when (ET) and in which folder sleep started and changes nothing; so does one
  while phase 6's `preparing` marker exists. An unreadable record is left for `/wake` to clear.
- Workers: this session, and every open session whose scope modes told the session registry at its
  start (and again at its first prompt) that a person is at its prompt. A `-p` or detached run, or
  a session that has not said, is not enrolled, and `/sleep` counts them.
- Asleep keeps every session quiet as away: away's holds apply whatever the session's own place,
  the band shows ASLEEP rather than AWAY beside it, and each prompt tells Claude sleep is on, until
  when, and whether this session is a worker. The held card is not drawn while asleep, even in a
  session whose own place is home: nobody is at the Mac to press it, and it comes back at wake.
  Wake puts `placeBefore` back on every session, as `/away` or `/home` would.
- Ending moves the record aside with `mv` to `ended/<time>-<woke|limit>-<session>.json`, the one
  step that claims it: only the session whose move succeeds acts. At the limit, the first session's
  minute tick moves it, appends a `limit` line to `notes/<generation>.jsonl` (phase 4 builds the
  report on this file) and sends one notification; if the record moved is not the one judged over
  (a new sleep began between the read and the move) it is put back with `mv -n`.
- `/sleep` writes the record and its workers. The before bed questions (#843, #836), the silence
  (#841), the report (#835) and the overnight driver (#844) build on it, and the waking (#837) is
  done by the session `wake` names the winner.

### Sleep mode phase 4: the night's report (#835), built

- One script writes the report and its notes, `payload/hooks/lib/sleep-report.py`; every phase
  reaches it through `sleep_note '<json>'` in `hooks/lib/sleep.sh`, which writes only while that
  file's own `sleep_active` says the Mac is asleep. Nothing else formats the report or touches the
  notes file. The kinds the report reads (`claim`, `done`, `parked`, `failed`, `question`, `issue`,
  `lesson`, `finding`, `heartbeat`, `wait`, `usage`, `stopped`) and their fields are listed at the
  top of the script; a kind it does not know is still shown, under Other notes. Every render also
  writes the night's Needs a look and Parked and failed rows to `notes/<generation>.needs.json` for
  the morning (#1665, phase 9 below).
- Notes are `notes/<generation>.jsonl`, one line per note, appended in one write in append mode,
  so concurrent writers need no lock; the writer adds `v`, `generation` and `at`. The report, the
  `report` path in the record (named as Dan asked in decision 4, superseded by #1287 below, and
  since #4613 placed in `reports/<generation>/`, never in Downloads, whatever folder an older record
  names), is derived from the record
  and the notes and replaced whole after each note, best effort: a note whose render fails is still
  written, the failure said on stderr, and the call exits 0 so nobody writes it twice. Renders take
  turns under a per night flock (`notes/<generation>.render.lock`, a 15 second deadline, then the
  render gives up and says so) and read the notes only once they hold it, so the last render has
  read every note before it and two renders can never land out of order (#909). The render holding
  the lock looks again once it has written and renders again while the notes have grown since it
  read them, so a note whose own render gave up waiting is in the report all the same.
- `/sleep` starts it at once with a header: start time ET, folder, power state read from `pmset`
  (a failed read says `power unknown` and why), and the workers. A report that cannot be written is
  said in the `/sleep` reply, and sleep still holds.
- At the end (the session that wins `/wake`, or the first to see the limit) the mod notes `woke` or
  `limit` with its own `$.session.usage()` reading on the record it moved aside, then renders once
  more with `--final`: done is read from GitHub (merged PRs and closed issues from `since` to the
  night's end, in each repo any note names, `--limit 200` and a full page said as cut, the date predicate applied
  again here) and cross checked against the notes both ways, a noted PR or issue the search did
  not list read by its number before it is called wrong (L1014); a worker silent past 30 minutes that
  never wrote `stopped`, a worker that never wrote a note, and a `claim` with no `done`, `parked` or
  `failed` note are each flagged as ended unexpectedly. GitHub's reads are bounded at 15 s each and
  60 s together (wake waits on them, so a GitHub outage costs Dan a minute at most); a repo not read is said, with what its sessions noted shown as unchecked.
- The night's end is one bound, `night_end` (#1167): the `woke` or `limit` note's time; with
  neither (the woke note could not be written), the render's own moment, never past the record's
  `until`. Every GitHub read and the header end there, so a render after wake no longer takes the
  day's work as the night's (re-rendering the 2026-10-12 night at 3 PM ET had listed PR #1127,
  merged 8:32 AM ET after wake, under Done). A noted PR or issue GitHub shows finished only after
  the end is said as such under Needs a look, never as done overnight and never as not done.
- The writer stamps `by` from `CLAUDE_CODE_SESSION_ID`, the local id the record names its workers
  by, when the caller gave none and the value is of a local id's shape, never replacing one the
  caller gave (#1167): on 2026-10-12 every finding, question and issue note lacked one, so the
  report could not count that worker as heard from.
- A merge or close no note names is credited to the session that accounts for it (#1159), since a
  subagent writes no note: on 2026-10-12 every one of 11 PRs and 21 issues the overnight session's
  subagents merged and closed was listed as "with no session noting it". A merged PR is a session's
  when its branch is that session's claim (`sleep/N`, its reserved worktree's branch), when it
  closes an issue that session claimed, or when its body carries the session link of a session
  that wrote a note tonight (the writer stamps each note with its writer's claude.ai link, from
  `CLAUDE_CODE_BRIDGE_SESSION_ID`, as `link`, and the harness ends every PR body with the same
  link, a subagent's included; a `Claude-Session: local <id>` line is matched to `by`). A closed
  issue is accounted for when a PR so credited, or one a note names, closed it. A credited PR says
  under which session and why in Done; only what nothing ties to a session that worked tonight is
  listed under Needs a look, a body naming a session that wrote no note saying which.
- A goal naming no issue has no claim, so no queue release writes its done note, and its PRs may
  carry no session link (#2011: on 2026-10-31 one such session merged 8 PRs closing 9 issues,
  noted each as progress, text only, and the report listed all 17 as unaccounted). The overnight
  rules ask it to note each PR it merges as `done` with `repo` and `pr`, by an example, and the
  writer refuses a `done` note without an owner/name repo and a pr or issue. A test in
  test-sleep-report.sh writes the rules' own example through the writer, so the two stay one contract.
- Paid usage is the sum of each session's latest `usage.costUsd` (as /cost totals it), from
  heartbeats and the end note; "not measurable" only when no note carried one. The 5 hour, weekly
  and spend limits show their highest reading. Each `wait` note (#844: every rate limit wait) is a
  line under Limits and usage.
- One report per session with news (#1287; Dan, 2026-10-17: "One file per session. Even if multiple
  sessions are working on the same project", and on the three questions that followed: the whole
  Mac's sections repeated in every report, every worker and any session that noted something gets
  one, and the name night first). A record carrying `reportsPerSession` has each session name its
  own file in `reports/<generation>/<session>.path`, linked into place so the first namer keeps it:
  the session itself at `/sleep` or its first minute asleep with news (`reportBase` in
  `hooks/reportname.ts`: `<night> <project folder> <title or first 8 of the id> sleep report`, auto
  naming's `(project)` prefix dropped, ` (n)` past a name already on the disk or held by another
  session tonight; the title is the last `custom-title` line in the session's own transcript, what
  /rename and auto naming set, else its last `ai-title`, read with grep rather than through the
  classic hooks carrying `session_title`, which Claude Code's security default sends past a mod
  (#875), so no bypass entry is needed), else the report script for a session with news that never named one (its
  id and the folder its notes give), which waits `NAMING_GRACE_MS` (two minutes) after that session's
  first note, and names a worker with no note only at the end of the night, so a session's own name
  by its title is never beaten; a worker also names its report as its first prompt asleep goes in. Every render writes each: that session's own notes with
  `MAC_WIDE` (start, end, the overnight check, limits and usage), and the sessions gone quiet read
  from every note; GitHub's done lines are kept for the repositories that session noted. The record's
  `report` is the /sleep session's own name, kept for older readers. At wake a session opens its own
  report, or says it has none, and its morning names a page of the night's results after it. An
  older record keeps the one report.

### Sleep mode phase 5: the overnight queue and per issue claims (#842), built

A shell tool rather than mod code, `payload/hooks/lib/sleep-queue.sh` with its judgments in
`sleep-queue.py` beside it, because an overnight session runs it from Bash and the claim's
atomicity has to be real on disk, which a suite can only prove with real processes racing. Tested by
`hooks/test-sleep-queue.sh`, which never reaches GitHub: HOME is its own, the issue source is a stub
named by `SLEEP_QUEUE_SOURCE` (asserted to have been called), and a `gh` first on PATH fails if
anything calls it. Its claim races hold every claimer at a barrier between judging the issue free
and writing its entry (`SLEEP_CLAIM_BARRIER`, #944), so the clash happens on every run rather than
when the scheduler happens to overlap them: the real link then always makes one owner and the
overwrite control always eight. The seam acts only on a folder holding a `parties` file, which only a test
writes, and has a deadline, so a night never waits on it. What the build decided, each open to Dan
changing it:

- `next REPO_ROOT SESSION_ID GOAL_ISSUE...` is the one call an overnight session makes: queue,
  claim the first issue nobody holds, and give it a worktree, `PRIMARY/.claude/worktrees/sleep-N` on
  branch `sleep/N`, never a checkout in the primary checkout. A folder already at that path that is
  not this repository's worktree is never adopted (L421); the claim ends `failed` and `next` goes on.
  A worktree that could not be made just now (a fetch or `git worktree add` failing) gives the
  issue back instead, ended `unstarted`: free again, and that claim is no attempt, so a network
  drop never costs the issue the night nor counts toward parking it. A claim lost between the queue
  and the claim is a skip line with its reason. The primary checkout
  is the first one `git worktree list` names, or the checkout asked about when its git folder lives
  elsewhere; a bare repository is refused.
- Dates and versions in a branch name (`release-2026-10-07`, `v10`, `1.5.7`) name no issue; every
  other run of digits does, which errs toward leaving an issue out, with the branch named.
- Only while asleep, judged by `sleep_active`, the one predicate; the claims live under the night's
  `generation`, so nothing carries from one night to the next.
- The queue is the goal's issues in the goal's order, whatever their priority (one that cannot be
  read is a skip line with the reason, never a refusal of the rest), and nothing else: with no goal
  issues `queue` and `next` print `none` saying so and read nothing from GitHub (#1242, Dan's
  decision of 2026-10-16, which removed the old fallback to every open p0 to p3 issue). The open
  pull requests are fetched with an explicit limit (500) and refused when a page that full comes back
  (L24). Each issue left out gets a `skip` line with its reason, for the report.
  Dan's accounts are the ones signed in to `gh`; no account read refuses rather than judging every
  issue someone else's.
- An open session "names" an issue when its checkout of the same repository is on a branch whose
  digits include the number, or its current request says `#N`. A pull request names it by `#N` in
  its title or body or the number in its branch. A branch or pull request is ignored only while
  tonight's work on the issue is still to be carried on: this session's own claim, a claim whose
  session died, or one given back `unstarted`. So a dead worker's branch is carried on, while an
  issue released `free` on purpose is judged against its branch and pull request afresh.
- Every wait on GitHub (each `gh` call, or the injected source) has a deadline,
  `SLEEP_GH_TIMEOUT` (60 seconds), and the worktree's fetch has `SLEEP_FETCH_TIMEOUT` (120): a hung
  read refuses the queue or gives the issue back, and its whole process group is stopped. The
  suite's hang checks give their stand-ins a 2 second deadline, and on a busy machine a stand-in
  may not have started by then, so each names the file its stand-in writes on starting
  (`SLEEP_DEADLINE_FROM`, #950) and the deadline counts from that file appearing. Unset, as on a
  real night, nothing changes; a command that never writes it has its deadline armed after
  `SLEEP_DEADLINE_FROM_WAIT` seconds (20), saying so.
- Unanswered before bed questions are read from `~/.claude/state/sleep/unanswered/GENERATION`, one
  `owner/repo#N` a line, which phase 6 (#836) writes.
- Claims differ from the plan's wording in one way: the plan said a directory holding the session
  id. A directory made by `mkdir` cannot carry its owner in the same step, so a claimer killed
  between the two leaves a claim with no owner. Instead each issue's directory holds numbered
  entries, each written whole beside it and hard linked into place; `ln` fails when the number
  exists, so of any number of claimers at once exactly one makes the next entry (tested with two
  and with eight; the suite runs the eight against a copy of the library with the link swapped for
  a plain overwrite, bash's own `>|`, and there every one of the eight owns the issue, each race
  held at the barrier above so every claimer judges the issue free before any writes). The
  overwrite is not `cp`, because a `cp` can create a destination it found absent exclusively (GNU's
  does), which is a race of its own and left the control one owner short on CI (#1054). Nothing is
  deleted: the newest
  entry is the state (`claim`, or `free`, `done`, `parked`, `failed` written by the holder, or
  `unstarted`, written only by `next` when the worktree could not be made just now) and
  the ones before it are the history the attempts count is read from (L27). An entry with no start
  time is dated by its file (L409).
- A claim whose session has ended, has been silent five minutes (the registry's own rule) or was
  never recorded is free, and taking it over is a new attempt. A record that cannot be read keeps
  the claim held (L215), and a missing registry refuses the queue. A damaged registry record
  changed in the last five minutes refuses the queue, since it may be a live session's; an older
  one is ignored, as the registry's own prune treats it.
- `claims` prints every claim of the night as JSON lines, the seam the report (#835) reads; parking
  at two attempts or two hours is the driver's (#844), read from the `attempts=` the claim prints.
- Every claim and every end also writes its note for the report (#905), from `sleep-queue.sh`
  itself, the one writer of the claim: `claim` with its attempt, `done`, `parked` or `failed` with
  the reason as text, and `released` for a claim given back (`free`, `unstarted`). The report says
  a claim given back was given back, never that it ended unexpectedly, judging the order by each
  note's `at`. A note that cannot be written is said on stderr and never undoes the claim.
- An end the overnight driver wrote while the work went on (the breaker's `failed`, or a park) is
  replaced by the holder's own `release ... done` once GitHub shows the issue's last close was a
  merged pull request's (#1119): the issue was finished, and the report showed it as failed. Only
  this session's own failed or parked end, only when the issue's last closed event names a merged
  pull request as its closer (one GraphQL read, `closer` in the issue source), and a read that
  fails refuses. The `done` entry and note name the pull request and the end they replaced, which
  stays in the history. The note carries `replaces` (the end) and `pr`, and the report hides only
  an end such a note by the same session replaced, so a plain done after another session's
  failure leaves the failure listed.
- `work REPO_ROOT ISSUE` prints the claim's work for the driver's breaker (phase 8): `branch` with
  the tip of `sleep/N` and `worktree` with how many commits were made in the reserved worktree on
  any branch (its HEAD's reflog entries that record a commit, merge, cherry-pick, revert or
  finished rebase), each empty when there is none. A branch switch there makes no commit, so it
  is no progress. A folder at the reserved path that is not this repository's worktree reads
  as none, since git would otherwise walk up from it and read the primary checkout.

### Sleep mode phase 8: keeping enrolled sessions working, safely (#844), built

The overnight driver, in the scope modes mod: its decisions in `hooks/driver.ts` (pure, tested in
`tests/driver.test.ts`), carried out in `register.ts` on `classic.Stop`, `classic.StopFailure` and
the minute's tick. Changed from the plan by the engine spike (#839) and Dan's decision of 2026-10-07.

- It drives only a session the sleep record names in `workers`, while the record reads asleep; every
  other Stop passes to winding down as before. Each block carries the whole overnight rules (the
  session's goal from the record's `goals`, claim only the goal's issues with `sleep-queue.sh next`,
  or work a goal naming no issue as a task noting each step as `progress`, work in its worktree,
  end the claim with `release`, write to Dan only through `sleep_note`, a `stopped` note when the
  goal is met or nothing more can be done), so they survive compaction. A worker the record keeps
  no goal for is let stop at its first Stop with a note and never blocked (#1242).
- Its own loop counter, one file a night and session, `~/.claude/state/sleep/driver/GEN/SESSION.json`,
  never `stop_hook_active` (true from the second Stop on). A counter that cannot be read or written
  stops the session with a `stopped` note rather than loop on a count it cannot keep.
- Progress is recorded state only: this session's notes that are not bookkeeping (heartbeat, wait,
  usage, stopped, and every note the driver writes itself, marked `driver: true`) and the work on
  the issue it holds as `sleep-queue.sh work` reads it: the tip of its `sleep/N` branch and the
  commits made in its reserved worktree on any branch, so a commit there counts whoever made it
  (#1119: on 2026-10-12 the breaker ended #1106 as failed while a subagent of the claiming session
  committed it in that worktree on a branch of its own). Never another worker's claim. A
  reading that cannot be taken is no progress. The Stop, the API error and the minute's tick take
  turns, so none writes back a stale counter over another's, and every stop, a stop whose counter
  could not be saved included, ends the claim in hand through the queue rather than leave it held. The circuit breaker lets the session stop, with a `failed` note (the
  claim ended as failed through the queue when one is held), after 3 blocks in a row or 20 minutes
  of active time with nothing new; a session is also capped at 120 blocks a night. Each block writes
  a heartbeat note with the usage reading.
- Stuck work: a claim past 2 attempts is parked at once, and one held for 2 hours of active time is
  parked, at Stop and by the minute's watchdog mid turn (said at the next Stop). Active time leaves
  out every wait on a limit. Parking goes through `sleep-queue.sh release`, which writes the note.
  A claim entry with no time of its own is never judged stuck by time. Active time is wall time
  from the claim entry to now less those waits only, so waiting for checks, for a merge turn or on
  subagents counts. Every claim the session holds is timed from its own start, and of several past
  their 2 hours the one held longest is parked first, the next at the next minute (#3330: on the
  night of 2026-11-18 the watchdog timed only the newest of five held claims, and parked the older
  ones one a minute only once the newest passed 2 hours). A claim the session noted done is ended:
  a `sleep_note` done note naming an issue ends its writer's own claim on it as done, in the same
  step, through `sleep-queue.sh done-noted` (no second note, no GitHub read; another session's
  claim, or one already ended, is left as it is). The driver also reads tonight's notes after the
  claims and treats a claim with a done note by the same session (same repository in any case,
  same issue, at or after the claim) as not held, so it is neither timed, parked, nor the claim in
  hand. A done note landing between that read and a park races the park for the claim's next
  entry, and the queue lets exactly one land; the report reads the done note either way. A claim
  with no done note of its own is parked exactly as before. The report reads a park of the
  driver's against the session's done note for the issue and does not list a finished one.
- Claims that cannot be read just now park nothing and judge nothing stuck, and the session is
  blocked on with the reason said: one failed read never stops the night. Three in a row stop it
  with a `failed` note. The rules carry the repository path shell quoted where it needs to be.
- API errors (`classic.StopFailure`): it carries no reset time and calls an overloaded server
  `server_error` (#839), so a rate limit, overloaded or server error is waited out at 5, 10, 20 and
  40 minutes, then an hour between tries, all night, each wait a `wait` note; the minute's tick
  starts the session again with `$.prompt.submit` once the wait is over, clearing the wait first so
  it starts once. Any other error (sign in, billing, a refused request, unknown) writes a `failed`
  note and stops. A turn that ends well starts the waits over.
- Weekly usage: at 95% the claim in hand is parked and the session stops; with no weekly reading
  for 60 minutes it finishes the issue in hand, claims nothing new, and stops, with an "unmeasured"
  finding once (L706).
- Power: `/sleep` refuses on battery, and when `pmset` cannot say, and holds `caffeinate -i -t`
  until the record's end, its process number kept in `caffeinate.pid` and let go at wake or at the
  record's own end, only while that process is still `caffeinate`. `hooks/power.ts` reads pmset's
  answer (mains, battery, or unknown with why) and words the refusal. Each refusal is also a
  notification (#1545), since a `/sleep` typed while a turn ran is answered only when the turn ends,
  in a session Dan may not be looking at: on battery it says to plug in and run `/sleep` again, and
  a reading pmset does not give is said as unreadable in both, never as battery. A notifier that
  fails is said in the reply and the debug log, and the refusal stands.
- Power overnight (#1545): while asleep, the minute's existing tick in every session reads pmset
  again (no timer of its own), and a change of source is notified once: onto battery, and back onto
  mains. Each change is the next numbered file in `state/sleep/power/<generation>/`, holding `ac` or
  `battery`, placed with `ln` so of two sessions ticking at once one records it and only that one
  notifies; recorded before the notification, so a run of minutes, a second session or a session
  started again sends it once. No file is mains, since `/sleep` starts only on mains. A reading pmset
  does not give changes nothing and is logged, never guessed; a folder or file that cannot be read
  or written is logged and tried again the next minute; a notifier that fails is logged. None of it
  ends sleep mode. This is the one notification sent while asleep, an exception to #841's silence
  that Dan asked for in #1545 and that the sleep silence suite's exempt reason for `notify` names.
  No evening reminder about the charger was built: the issue's open question was answered with the
  two notifications alone.
- Unmeasured until the first real night (Dan, 2026-10-07: build now, measure on night one): a full
  hour of work in an interactive session, a real model following the rules for that long, and what
  a real usage limit looks like. The engine's side of the driver (a Stop blocked with the rules
  keeps a headless session working, the breaker lets a session with nothing new go, a session's own
  `stopped` note lets it stop) is measured by `tests/test-sleep-real-engine.sh` (#838).

### Sleep mode phase 3: permissions and outward actions (#834), built

Dan's decision 7 and the plan-lite picker of 2026-10-06, "Everything not banned": overnight,
Claude Code's own permission prompts are approved, Dan's own automatic checks stay on, and what
the ban list names is refused. The lessons audit recommended an allow list (L42, L615); Dan chose
the ban list knowing that an action it does not name is approved.

- `classic.PermissionRequest`: while the record reads asleep and this session is one of its
  `workers`, a prompt is approved, unless it is AskUserQuestion or ExitPlanMode (H8) or on the ban
  list, which are denied with the reason. The settings hooks and every mod's `tool.call` refusal
  run before this step, and a decision beneath is never overridden. Awake, a record that cannot be
  read, or a session that is not a worker: the prompt waits for Dan as always.
- `classic.PermissionDenied`: while asleep, a `failed` line naming the classifier's reason goes in
  `notes/<generation>.jsonl`, and `retry` is taken off whatever beneath answered. Since #3158 the
  line also carries the reason as given, `noVerdict` when the check gave none, the call's
  `toolUseId`, `what` it was and `read` when it only reads (`hooks/refusals.ts`), and the same call
  (tool and input, rtk in front of a command aside) run later without an error writes a `redone`
  line naming those refusals, so the morning report folds the refusals with no verdict into one
  counted line and lists on its own each one it cannot show was done.
- The ban list (`hooks/overnight.ts`), judged by effect through mod-kit's readers and by the
  repository a call reaches, and refused at `tool.call` in every session while asleep: issue,
  label and milestone writes by gh or gh api. Every other gh call is judged by two short lists,
  read by one parser, mod-kit's `hooks/gh.ts` (`$.modkit.gh`, moved from scope-modes in #961), as gh reads it (`--flag=value`, `-XDELETE`, `-Rowner/x`,
  clustered `-sd`, global flags before the subcommand, a dotted owner): a known read (view, list,
  status, diff, checks, watch, search, a GET to the API) goes ahead anywhere; the writes overnight
  work needs (an issue or PR comment, `pr create`, `pr edit` of title or body, `pr ready`, `pr
  merge`, a POST to an issue or PR comment endpoint) go only to the repository the checkout is,
  resolved from `-R`, a link, the endpoint, `GH_REPO` and the folder after any `cd`; everything
  else, on any repository, is refused (repo delete, release, secret, a workflow run, `pr close`,
  any other API write, every GraphQL mutation). A write whose repository cannot be told is refused
  (L75): a gh whose operands xargs feeds, text `eval` or `source` runs, gh named with a gh
  subcommand after it by any other command (a wrapper mod-kit's reader does not read past), any
  `GH_` variable or GitHub token set, another `--hostname`, a flag before the subcommand or its
  action that gh does not know, a folder the line does not spell out, or a folder whose remotes
  name two repositories. Each is refused in the words of its own cause (#4382): until then one
  sentence, "the repository it reaches could not be resolved", stood for all of them, and for a
  write that named its repository from a folder that is no checkout, which the rule never read.
  `GH_HOST` set in the session's own environment is read too (#4382): gh sends every call that
  names no host of its own there, so while it names any host but github.com every write is
  refused, where before `-R owner/name` passed as a write to that repository on github.com.
  From a folder that is no checkout (#4382; the disk shows a folder is there and in no working
  tree, by mod-kit's walk, and a walk that fails is said as that and refuses; a path with nothing
  at it, or with a file at it, is refused as that, since the walk finds no `.git` above it either
  and a `cd` to it fails, leaving gh to run where the shell already was), one thing is allowed: a
  post, which is
  an issue or PR comment, a POST to a comment endpoint, or `issue create`, to the repository the
  command itself names (`-R`, a link or the endpoint; `GH_REPO` alone does not count), where the
  session is one of the night's workers and the night's lists hold that repository open
  (`postRefusal` in `hooks/mergedeploy.ts`: `policyOf` answers deploy or merge only). `pr create`,
  `pr edit`, `pr ready` and `pr merge` stay tied to a checkout, since they act on a branch and
  their judges read one. The choices recorded on #4382's pull request: the tie to the night is the
  lists, never the goal's words, and only those two kinds of post. A repository open on the lists
  is one a worker in a checkout of it may already post to, whatever a merge there does (a
  `mergeOnly` entry whose merge deploys, or does not say, is open for a post while its merges stay
  refused), so nothing outside tonight's lists becomes writable; what widens is that a worker in
  no checkout reaches every open repository, with or without a checkout of it on the Mac. `/sleep`
  says so in one line when a worker with a goal stands in no checkout, naming the repositories
  open tonight or saying there are none (`noCheckoutSaid`). A runner the reader
  reads past (`env`, `nohup`, `sudo`, `timeout`, a shell's `-c`) changes nothing about where gh
  goes, so the gh it runs meets the same lists. Every command is read by mod-kit's reader, never a
  quote reader of the mod's own. The lessons file by any write route; every
  claude.ai, Chrome and PostHog MCP tool whose name does not say it only reads (a read only tool
  whose name has no read word is refused too, which fails closed);
  Supabase and psql writes; `git checkout` or `switch` in a primary checkout (H7); force pushes and
  branch deletes in every spelling git takes (`--forc` is `--force`; a merge with `--delete-branch`
  included); `claude-sync` send, sync, apply-only and install (install-autosync, install-schedule),
  by any path to the script, a shell's own options before it read past (`bash -x`, `-o pipefail`,
  `--rcfile F`); a claude-sync a shell names after an option this cannot read or a script of its
  own is refused whatever its subcommand. `claude-sync pull` is not on this list when it is the live sync
  clone's (`~/claude-config-sync/claude-sync`, by that path, `bash` and the path, or `./claude-sync`
  after a `cd` there): that pull is claude-config's deploy step, judged by phase 7 below (#1106).
  Any other pull is refused here: a bare `claude-sync` (whichever copy PATH finds), another clone
  or a development checkout (which installs whatever branch it is on), and a pull whose
  environment the line changes where the words do not show it (any assignment, since the reader
  takes it off the words and claude-sync reads `SYNC_REPO` and `CLAUDE_HOME`; `env` with a flag;
  `sudo`; a file sourced in the line).
  Both hooks are classic events, listed in `tools/sec-default-bypassed-hooks.tsv`: without the
  managed settings file (#876) nothing is approved overnight.
- Git is judged by where its writes land (#1124). On 2026-10-13 sleep mode refused suites that
  build throwaway repositories and an inline python edit whose text held the word git, and an
  agent reworded its commands to get past it. A repository under the temp folder (`/tmp`,
  `/private/tmp` or the per user one under `/var/folders`) is nobody's checkout, so a branch
  switch or a branch delete there goes ahead, and so does a force push or a branch delete by push
  whose destination is a temp path (as written, `file://`, or relative to the folder git runs in).
  The folder is a path the line spells there, or one `mktemp` makes there in the same line: a
  `$(mktemp ...)` word, a variable every assignment of which in the line is such a mktemp, or
  `$TMPDIR` while the line names TMPDIR only to expand it (an assignment, `read`, `for` or
  `printf -v` of it makes it unknown). mktemp puts a template naming no folder in the folder it
  runs in, not TMPDIR (measured), so such a template counts only with `-p` or `--tmpdir`. Each stands for a folder under a made up name at
  the root, and any climb (`..`) out of one, or from a folder reached through one, cannot be
  followed, so it is no longer known to be in the temp folder (`$TMPDIR/../Users/x/repo` would
  otherwise read as under the mark). A branch delete there needs a repository of its own: a
  folder the line spells is asked of the disk and goes ahead only as a primary checkout, since a
  linked worktree of a real repository under the temp folder shares that repository's branches; a
  mktemp folder is new, so it goes ahead unless the line runs `git worktree`; one under `$TMPDIR`
  is neither new nor askable by name, so it refuses. Still refused: a push to a remote by name or URL
  (it may be GitHub) or to a real folder, a climb out of the temp folder, a variable set any other
  way (a second assignment, `for`, `read`, `${T:-x}`), a mktemp template or `-p` outside the temp
  folder or built by the shell, TMPDIR set in the line, and git given `--git-dir`, `--work-tree`
  or `GIT_DIR` in the line. Not followed: a symlink under the temp folder, and GIT_DIR in the
  session's own environment; the wake check reads what really happened. A suite run from its file
  is not read at all, as before. Inline code that can run a process is refused for git only where
  git would run: starting a quoted string or a shell command inside one (`['git', ...]`,
  `'/usr/bin/git'`, `"cd x && git push"`, a backtick), or followed by a git subcommand or option;
  a git repository, the .gitignore or `--git-dir` in prose runs nothing. gh in such code is judged
  the same way, by the same reading with gh's subcommands (#1132); the database clients and
  claude-sync are still refused by the word in such code.
- A line that sources a file is judged by where gh would run in it, never by the word anywhere in
  it (#1132). On 2026-10-12 and 13 sleep mode refused `source ~/.claude/hooks/lib/sleep.sh &&
  sleep_note '{...}'` calls whose JSON text named `gh run rerun` and `gh pr edit`. The file can
  still set where a gh in the line goes, so a gh the line runs is refused as before; and text the
  line runs as code is still refused when it names gh at all (what `eval` or `source` is given,
  the string `env -S` splits). A word handed to any other command counts only when mod-kit's
  reader, reading it as a command line of its own, finds gh in command position (`retry "gh pr
  merge 5"`, `retry 'cd /x && sudo gh issue close 5'`), since a function the file defines may run
  it; a note or JSON naming gh in prose runs nothing, as it does in a line that sources nothing.
- The wake check (`hooks/wakecheck.ts`), at `/wake` and when the record ends by itself: issues
  created (events and search, since either can lag), milestones touched and deploy runs in each
  repository with an event overnight, each repository the night's notes name (a private one the
  feed leaves out included) and the config repository, and the lessons file changed on GitHub and
  installed. Each hit is an `outward` note and each read that failed an `unmeasured` one,
  written before the final render, which puts both under Needs a look at the top of the report
  (#835), and both are said in the wake reply or the notification. Its GitHub reads keep to one
  30 s deadline, each read given only the time left, so wake waits at most 30 s for it before the
  report's own final render.
- The events are read page by page back to the moment sleep began (#1160): the newest 100 alone
  missed a busy night's earlier repositories on 2026-10-12. GitHub keeps a user's newest 300
  (page 4 answers HTTP 422, measured 2026-10-13), so three pages at most, each inside the same
  deadline on the engine's clock. A page that cannot be read, one past the deadline, or all 300
  still overnight is said by the window left unread, sleep's start to the oldest event read, never
  as a count.
- The deploy runs are read the same way, page by page back to the moment sleep began (#3284): one
  page of the newest 100 left 12:07 AM to 3:16 AM ET unread in one repository on 2026-11-19, 160
  runs in the night, so a failed deploy in the early hours was never listed. Pages are asked for
  with `per_page=100`, `created=>=` sleep's start and `page`; page 2 carries on where page 1
  stopped and `total_count` stays the whole window's count (measured 2026-11-20), so the pages end
  at a short page or once every run counted is read. Filtered by `created`, GitHub lists at most
  1,000 runs (its REST documentation), so ten pages at most. A run a newer one pushed onto the next
  page is judged once, by its id. A page that fails, is not a list, falls past the deadline or lies
  beyond the 1,000 says the window left, sleep's start to the oldest run read; a first page that
  fails is said as the repository's runs not checked, as before. A night takes one read per 100
  runs: 2 for 160, 5 for 500. Two real pages took 2.75 s and 1.16 s on a loaded Mac (2026-11-20),
  so a night of 160 fits the 30 s with room; `WAKE_CHECK_MS` was left as it is, and `steps` keeps
  every page's time so the limit can be set from real nights.

### Sleep mode phase 6: the before bed questions about the queue's issues (#836), built

Dan's decision 8 (2026-10-06): turning sleep on gathers the open questions across the queue's
issues and asks them one at a time in Claude Code's own dialog, the ones that unblock the most work
first, each with "Go to sleep now" (worded "Go to sleep, no more questions" since #1771); answers
are posted on the issue as dated decisions.

- Where the questions come from: the night's notes. An overnight worker that meets a decision only
  Dan can make notes it with `sleep_note` as a `question` with `repo` (owner/name), `issue` and
  `text`, as the overnight rules tell it to. Those are the one structured record of a question about
  an issue (a GitHub comment carries no marker a reader could rely on). A question noted with no
  issue (a refused AskUserQuestion, which names a folder, or a repository closed by phase 7) has
  nowhere to post an answer and is left to the morning report.
- At `/sleep`, under the same `preparing` marker and in the same 10 minute round as phase 7's
  repository questions, after them: every `notes/*.jsonl` is read, the questions about a worker's
  repository kept, one already answered dropped (`state/sleep/answered/<key>.json`, one per
  repository, issue and words), and each issue read once with `gh issue view` under any logged in
  account (a closed one drops its questions; one that cannot be read is still asked about, ranked
  last). The same words on two nights or two issues are one question.
- Order: a question more issues wait on first; then the one whose issue has the fewest questions
  left, so one answer frees a whole issue soonest; then the more urgent issue (its priority label);
  then the question noted first. The repository questions come before all of these: a repository's
  answer is written into the shared lists and covers every issue there on every night after, while
  an issue's answer covers one issue, and a repository question exists only for a worker repository
  on neither list, so it is rare once a repository has been asked once.
- The dialog offers the question's answers, then "Skip this one" and "Go to sleep, no more
  questions" (the label "Go to sleep now" until #1771); anything else Dan types under Other is his
  answer. Going to sleep (on a repository question too) asks nothing more.
- Answers to pick (#1771, Dan 2026-10-19: "the questions don't actually provide answer choices. just
  skip and go to sleep now which are basically the same thing"). Until then no real source filled
  `options` in: the overnight rules never asked for them and Open questions items were read with
  none, so the dialog showed only skip and go to sleep, while the tests fed options nothing wrote.
  Now each source carries them. A worker's note has `options`, shown in the overnight rules by an
  example that carries them, and `sleep_note` (sleep-report.py) refuses a question about an issue
  with fewer than two, except the round's own record of a question it left, which says `why` and
  carries whatever the question had. An Open questions item may end with `(choices: A / B)`, read by
  mod-kit's shared reader (`itemChoices`), whose words alone are the question, so it is recorded,
  matched and checked off as before. A question given fewer than two, a note from before or an
  item naming none, is offered Yes and No when it is a yes or no question (`isYesNo`: its question
  sentence holds no "or" and opens with no which, what, who, when, where, why or how; measured on
  all 42 items in claude-config's issues on 2026-10-26, it took the 17 yes or no ones and none of
  the rest); with none of those Dan types. The dialog holds four. A question with three answers or
  more shows three beside go to sleep and no skip (#1792): until then it kept skip and showed two,
  so a third choice (#1505's) was hidden on every question but the last and nothing said so, and a
  question's own choices outrank putting it off, which going to sleep also does. Any answers past
  three are named in the question's text, `(Or type one of: D / E)`, so none is hidden. A question
  with one or two answers shows them beside skip and go to sleep, and leaves skip off on the last
  question because nothing follows it there and the two would do the same; one with no answers
  keeps both, since the dialog pads fewer than two with Yes and No, which would post as his
  decision. Claude Code's dialog takes
  no description from a mod, so the labels carry the difference: skip is this one, go to sleep is no
  more questions. Both labels live in mod-kit's Open questions module (#1774), shown from there by
  bedtime.ts, because picker manners sees this same dialog as an AskUserQuestion call and had
  recorded "Skip this one" as the item's answer, checking it off for good; it now leaves either
  unrecorded, so the item stays open. Picker manners also writes a new open item with the answers
  its dialog offered as `(choices: ...)`, through the same shared writer (#1775). Each answer is posted on every issue waiting on
  it, as `**Decision from Dan, YYYY-MM-DD (ET)**` with the question quoted and the answer as given
  (L249), then recorded as answered; a write is retried as another account only on GitHub's own not
  found, so a comment that may have landed is never sent twice.
- Every issue a question was left on (skipped, unanswered in the round, dismissed, gone to sleep,
  nobody at the session to ask, or an answer that could not be posted) goes into
  `state/sleep/unanswered/<generation>`, one `owner/repo#N` a line, written whole before the record
  is placed, so `sleep-queue.sh` leaves it out of the night's queue. A list that cannot be written
  stops sleep starting (L42): the queue would otherwise work issues still waiting on Dan. Each
  question left is noted again for the morning report in the same words, so it is asked again next
  time; an answer that could not be posted is said in the `/sleep` reply and noted as a `finding`.
  An answer given after the round is still posted, for the nights after; tonight its issue stays out.
- `/sleep` says how many were answered and posted where, how many were left and which issues the
  queue skips, and any notes that could not be read.

### Sleep mode phase 7: merge and deploy lists that fail closed (#843), built

Both sides are listed, and a repository on neither is asked about, never let through (Dan,
2026-10-06). The lists are the ones Dan confirmed word for word on 2026-10-07 (#843). Wait overnight (no merge, no
deploy, a green PR stays open until morning): `bidspoke`, `slate`, and every
repository owned by the agency's organisation, now and any made later (he asked for anything in
that organisation to go to the wait list automatically, so nothing in that account merges
overnight; paraphrased, because his words name it, #1568). Merge and deploy as in the daytime: `danwright32/claude-config`,
`project-enrollment-tracker`, `paperboi`, `sonar`,
`dwright-pennie/new-agent-onboarding`, `dwright-pennie/repo-digest`, `danwright32/overture`,
`danwright32/ovation`, `danwright32/downbeat`, `danwright32/PostRoll`, `danwright32/backstage`,
`PlayedItApp/playedit` and `nursedexapp/nursedex`. Any other repository (eavesly-web-app, for one)
is still asked once at bedtime and closed if unanswered.

- One file, `payload/mods/sleep-repos.json` until #1568 and each Mac's own `~/.claude/mods/sleep-repos.local.json` since (it names work repositories), two lists: `mergeOnly` (`{ repo, mergeDeploys }`)
  and `mayDeploy` (owner/name), and an optional third, `waitOwners` (owner names), every repository
  under which waits overnight whether or not a list names it. It matches the owner in any case and
  outranks both lists, so an entry under such an owner on either list is a conflict that waits, and
  a repository under it is never asked about at bedtime (a bedtime answer for one is refused). A
  `waitOwners` that is not a list of owner names makes the whole file untrusted, as any other bad
  entry does. Until #1568 it sat beside `account-room-nicknames.json` and travelled both ways, so
  an answer one Mac wrote reached the other and each repository was asked once. It names work
  repositories and this repository is public, so since #1568 it is each Mac's own file, never sent:
  claude-sync moved each Mac's installed copy to the local name (MOVED_TO_LOCAL), an answer is kept
  on the Mac that asked it, and the other Mac asks its own. Only `mergeDeploys: false` lets a merge run overnight; left unsaid it reads as
  unknown, and the merge waits for the morning like a true one, its refusal saying the file does not
  record whether a merge there deploys (L72). Bidspoke and Slate are `mergeOnly` with
  `mergeDeploys: true` (Bidspoke's deploy workflow runs on a push to main, Slate's CI deploys from
  main), the thirteen above are `mayDeploy`, and `waitOwners` names the agency's organisation.
  `tests/test-sleep-repos.sh` holds an invented file shaped like that decision to the reader's shape
  and precedence (a repository of an owner that waits, named by no list or in another case, waits),
  and this Mac's own file to the reader's shape when it has one; the mod's own tests prove the
  reader applies the owner rule that way.
- At `/sleep`, before the record is written and under the `preparing` marker: the file is read; each
  worker's repository (this session's, and each enrolled session's `repoRoot` from the registry) on
  neither list is asked about, one picker at a time, all of them sharing one 10 minute wait (a
  repository not reached in it is closed, saying so), so `/sleep` never blocks longer. Each option means
  exactly what it says: "Merge, never deploy" (chosen only where a merge does not itself deploy, as
  the question says; `mergeDeploys: false`), "Hold merges, never deploy" (`mergeDeploys: true`) and
  "Allowed to deploy"; "Go to sleep, no more questions" (#836, worded so since #1771) closes that repository and asks nothing more. An answer is written into the installed file under the answers lock
  (`state/sleep/repos.lock`, the marker below), whole beside it and then moved, so a late answer and
  another never write over each other; an answer given after the 10 minutes is still written, for
  later nights. A writer waits up to 30 seconds on a live holder, then refuses, naming it. A
  question dismissed or not shown closes the repository with its own reason, never as unanswered. Every
  listed entry is then checked with `gh repo view`, under the active account and then each other
  account gh is logged in to (the work repositories are seen only by the work account). The result
  goes into the record as `repos` (`mayDeploy`, `mergeOnly`, `closed` with a reason each, and
  `listWhy` when the file could not be trusted at all), so the night is judged by what was settled
  at bedtime, never a later edit. The `preparing` marker is a file placed whole (written beside
  itself with its owner, time and nonce, then linked into place, so of two at once one is placed).
  One whose owner is no open session, or older than two hours (a chosen limit), is taken over by
  moving it aside in one rename and linking a new one, never removed and made again; one held by a
  live session refuses `/sleep` naming it and since when; one that cannot be read or written is said
  as such. `/wake` clears one at any age. `/sleep` says which repositories are closed and why, and each
  closed one is noted (`repo-closed`, with the question still to answer) for the morning report.
- Closed for the night, no merge and no deploy: a file that is missing or does not read, a
  repository on both lists, an entry GitHub does not know, a question unanswered in 10 minutes or
  with nobody to ask, a repository first met after sleep began (noted once a night), a call whose
  repository cannot be told (it changes folder first), and a record from before this phase.
- While asleep, every session's Bash calls are judged by effect (`hooks/mergedeploy.ts`, gh read by mod-kit's `$.modkit.gh`, commands through
  mod-kit's reader): merges (`gh pr merge` and `--auto`, `merge-when-ready.sh`, the REST merge
  endpoints, the GraphQL merge mutations, and a query that cannot be read), deploys (no build's own
  deploy tool list, shared, `gh workflow run`, a workflow dispatch, a package script by name or
  by a body that deploys, and `claude-sync pull`, claude-config's deploy step, #1106), and a push
  reaching a default branch, refused in every repository. The
  repository is the one a command names (`--repo`, a `repos/` endpoint), else the one in the folder
  it runs in, followed as the #892 push hook does (a `cd` or `pushd` before it, a git `-C`); a folder
  it cannot follow (a variable, a pattern, `popd`, `--git-dir` or `--work-tree`) is a repository it
  cannot tell, closed. A claude-sync command runs in the clone its script lives in, whatever the
  session's folder, so the live clone's pull is judged by the repository that clone's remotes name
  (claude-config): it installs a night's merges exactly when that repository is `mayDeploy`
  tonight, and waits for the morning when it is merge only, on neither list, closed, or the record
  carries no lists. A bare `claude-sync`, found on PATH, is a repository that cannot be told. This check runs first whenever the Mac is asleep, before any other mode's
  route, so no merge reaches GitHub unjudged.
  The refusal tells Claude to leave the green PR open and note it for the report. Phase 3's bans
  (#834) apply on top; `mayDeploy` lifts only this phase's deploy refusals.
  The daytime merge gates are held to this judge's answer by `tests/api-merge-cases.ts`, which
  since #1186 also names the repository each merge is about: a `-R` or `--repo` written in front of
  the subcommand (`gh -R o/x pr merge 7`) is read by both, and a value gh cannot read is a
  repository that cannot be told to both. A flag this judge does not know in front of a subcommand
  (`gh pr -R o/x merge 7`, `gh -X PUT api ...`) it still refuses as unreadable, where the gates read
  it as gh does; the table leaves the repository off those rows and says why. Since #1188 the
  gates' reading is the one every hook shares (`hooks/lib/shell-words.py`), and it also looks past
  the shell's `exec` and `command` in front of gh or git, which this judge does not.

### Sleep mode phase 2: nothing pages Dan while asleep (#841), built

- Every route that can reach Dan is derived, never listed (L96): `tests/test-sleep-silence.sh`
  enumerates the settings hooks on turn end and waiting events, every mod's notifier, sound and
  question, every classic Stop, Notification or PermissionRequest hook a mod registers, and
  claude-sync's `notify`, and fails on one that neither reads the sleep predicate nor sits on its
  exempt list with a reason (L129). A text match proves only that the predicate is named, so every
  shell route is also run asleep and awake in the same fixture (L159).
- A route that consulted the predicate cannot vanish unnoticed (#3411): the suite also keeps a
  recorded list of the routes that consult it, `CONSULTING`, held both ways against the derivation.
  A route found consulting but not listed fails, and so does a listed one no longer found or no
  longer consulting, so a refactor that renames a checked route or folds it into a helper (as #3407
  first did with five) fails by name until the list changes in the same pull request.
  `bash tests/test-sleep-silence.sh --list-consulting` prints the list the tree gives. It was chosen
  over comparing against main at run time, which needs a fetched main that CI's checkout and a
  worktree do not reliably have, and a check that cannot find its baseline would have to pass or
  skip. The recorded list is not the exempt list, which this change left as it was.
- While asleep: a question (AskUserQuestion, `switch_to_build`) is refused in every session and noted
  for the morning; the goal tracker sends no notification; ask before saving notes a save rather than
  asking; the turn end sound (`hooks/turn-end-sound.sh`, in the per prompt hook cost suite), the
  session reflection and issue review, the PR quiz and the lesson fan out stand down; claude-sync
  writes what it would have said to its log. Other mods ask `$.scopeModes.isAsleep()` and note through
  `$.scopeModes.sleepNote`.
- The one exception (#1545, Dan's own ask): scope modes notifies once when the Mac goes onto battery
  while asleep and once when it comes back (see Power overnight under phase 8), through its one
  notifier, whose exempt reason in the silence suite names it.
- Findings reach the report through the overnight rules' `sleep_note`, not the reflection hooks,
  which stand down on `stop_hook_active` and would run once a night (H5).
- Nothing is handed to Dan overnight (#1284; Dan, 2026-10-17: "some sessions give me something to
  do immediately ... and some wait until the morning"; design rounds skipped on his word the same
  day). Each prompt used to say "deliver as when he is away", a page at once, and only the Artifact
  open action was held, so a session whose turn ended overnight published there and then. Now every
  prompt says to hand him nothing (`ASLEEP_DELIVERY` in `hooks/nightheld.ts`), and in every session,
  a subagent's call included, an Artifact publish or open, or a Claude doc made or changed, is
  refused with the grey Asleep card and kept in that session's state (`wakeHeld`). When sleep mode
  ends the session that woke it carries what it held in its morning turn, and every other session
  asks for it in a turn of its own at its next minute once the record is gone (an unreadable record
  is not a wake, and a new night keeps it for its own morning; a prompt that does not go in keeps it
  for the next minute). What needs Dan at the Mac while asleep is refused without away's "publish a
  page instead" (`heldAsleep`).

### Sleep mode phase 9: waking (#837), built

Dan's decisions of 2026-10-07: only `/wake` or "I'm up" ends sleep, in every session, and the
morning offers what the night proposed, filing nothing he has not picked.

- Nothing opens the report and no sentence tells Dan it exists or where it is (#4613; Dan,
  2026-12-07: "I literally never need to read this"). Each render also writes the whole night's
  report to `notes/<generation>.report.md`. The session that offers the night's rows (`offers` in
  `morningOf`) has its morning prompt read that file with the Read tool before the one picker and
  put to Dan, in pickers after it or as steps card items, only what needs him and was not already
  put to him: a session or claim gone quiet, a limit reached, an overnight check that failed or did
  not run, work that stopped partway. A limit at 100% and a lasting save held for Dan are each also
  a Needs a look row, so they reach the one picker deterministically. A morning with no pickers of
  its own counts as asking only once the judgment asks one (`asksOwn`), so an unanswered one is
  asked again and an empty one says nothing.
  The mod watches that morning turn: a successful Read tool result on that exact path marks it
  judged; a turn that completes without one toasts `REPORT_UNREAD_TOAST` and
  keeps `reportUnread` in state, so the next message carries `reportUnreadNote`, once. A file that
  was not written is said in one line of the morning instead. A read through Bash is not seen and
  reads as unread. A mod reload in the middle of the morning turn drops the watch, so that turn is
  not checked at all.
- Ending sleep is the night's review in every live session (#1285; Dan, 2026-10-17: "it should
  trigger the session to ask me any questions it's needs clarification on or get permission on
  things. basically I shouldn't have to literally read the review because everything that is
  relevant should show up in a picker"; design rounds: see the PR). `SUMMARY_ASK`, sent only to the
  workers and offering no pickers, is gone. Each session's minute remembers the night while asleep
  (`nightSeen` in its state: the generation, whether it worked, whether it ended sleep and so offers the lessons too) and,
  once the record is gone, submits its own morning (`morningOf`, then `morningPrompt`): its summary
  if it worked, what it held (#1284), each question it noted (`by` itself, read from the notes by
  `proposalsIn`, numbered 3.n) and each merge, deploy or push the night's lists refused in it
  (kept with its reason, 4.n), each asked of him (since #4561 as a row of the one morning picker,
  below), and an unanswered picker kept for the
  next time Dan writes there. Since #1286 (Dan, 2026-10-17: "I'm in a Slate session getting asked
  about Bidspoke's overnight issues when I turn sleep off") each session offers only its own
  repository's proposed issues and the questions of closed sessions there, keyed by `repoKey` (owner/name
  in lower case; a question's `repo`, else its folder's repository); the session that ended sleep,
  by a wake or its noon end, also offers the lessons (`_lessons`) and what names no repository
  (`_unattributed`). Each key is claimed for the night by linking a file at
  `~/.claude/state/sleep/offered/<generation>/<key>` (`claimOffer`), so of two sessions exactly one
  offers it, and a session's own earlier claim is still its own when its morning is asked again; a
  claim that cannot be written offers nothing and is logged. A repository with no session open when
  the night ends keeps its proposals: a session started there reads, once while awake, the notes of
  the last 14 days' nights (by the time in their generation) and offers its repository's unclaimed
  issues, and the questions of closed sessions there, in a turn of its own (`offerBacklog`). It takes
  only a fresh claim, so it never repeats what this session's own morning offered. The session that
  ended sleep says nothing was proposed only where nothing was, never where another session holds
  the claim. A session with nothing of
  its own starts no turn; notes that cannot be read are said, sending it to the report. The wake
  reply says how many other sessions are open and which workers closed since (`othersSaid`).
- Everything the report says needs Dan reaches him (#1665; Dan, 2026-10-24: "shouldn't you
  automatically be checking the sleep report for anything that you need to bring to me?"). On
  2026-10-24 the report's Needs a look (two milestones touched, LESSONS.md changed), its Parked and
  failed (a classifier refusal) and the actions sleep mode refused as banned (three branch deletes,
  a `gh pr close`, a `gh run rerun`) reached him only through a session that happened to read the
  report or kept its own scratchpad file. Every render of the report now also writes those two
  sections' rows beside the notes, `notes/<generation>.needs.json`, from the same build, each Parked
  and failed row with its note's `by`, `repo` and `cwd`, and `final` true only from the wake render
  (`needsIn` in `hooks/wake.ts` reads it; nothing in the mod derives a row of its own). The session
  that ended the night hands over Needs a look (7.n), read after its wake render, and says so when
  that render did not finish; each session hands over its own Parked and failed rows (8.n), and one
  that names no session or whose session has closed is handed over by the session that ended sleep,
  whatever its repository, so a repository with no session open never keeps it from Dan. Each
  action the ban list refuses at the call (#834) is kept in the session's held list as `banned` and
  asked about at its morning (9.n), the refusal telling Claude it is kept; a Bash call with no
  command keeps nothing. Every row and action is in the one data block, and since #4561 each is a row
  of the one morning picker (below), where until then each was its own picker. A needs file
  that cannot be read, or is not there, is said, sending the session to the report's two sections.
  Every morning also says that anything a session kept for Dan outside the notes is delivered too.
- One morning picker (#4561; Dan, 2026-12-06: "there are far too many prompts that I have to deal
  with after sleep mode"). The morning of 2026-12-06 asked 35 pickers: 16 keep or build bigger, 8
  merge sign offs, 6 held commands, 3 night rows and 2 asked again after a typed reply. Every row
  that needs Dan (a 3.n question noted with two choices, 4.n, 7.n, 8.n, 9.n) is now a row of ONE
  AskUserQuestion call, which the `morning_picker` tool builds (`hooks/morningbatch.ts` holds the
  words and what an answer ticks, `hooks/morningwire.ts` the tool, the record and the checks). The
  call has up to four questions, each up to three rows of one kind as tick boxes with the
  recommended rows first, and an answer that ticks none ("None: hold each one"), since an empty
  multi select cannot be told from a dialog left unanswered. A None beside a tick, typed words and
  no answer record nothing and are asked again. A merge row says which control it changes and
  whether it also needs the work MacBook count. A 3.n row shows its two noted choices word for word:
  a tick records one and no tick the other, each recorded and posted as a single answer is
  (`questionAnswered`). A 3.n question with more or fewer than two choices, one noted with none included, is refused as
  a row and is still its own picker (on a night with no other row the tool builds no call and
  answers with which to ask),
  as are the proposed issues and lessons (1.n, 2.n) and the paths taken when the notes or the needs
  file cannot be read. Rows past the four questions go on a page the tool writes at
  `~/.claude/state/sleep/morning/<id>.html`, opened in Chrome as the bigger is better explain page
  is: Dan ticks there, the page copies one line ("Morning ticks <id>: ..."), he pastes it, and a
  second picker reads the ticks back. Only his "Record these ticks" there acts on them. The call is
  kept to the letter in the mod's own state (`morningPicker`), so picker manners lets it hold up to
  four questions, a subagent cannot ask it, a changed copy is refused and an answered one is spent.
  The keep or build bigger questions the bigger is better guard noted (`guard` and `owed` on the
  note) are not 3.n rows: the morning sends the session to that guard's `batch` tool and carries its
  question as one of the four, so they are asked once and recorded by that guard alone. One a closed
  session noted is claimed by key as any other question is: about this repository it is counted
  with the session's own, since that guard's batch finds it there, and about anywhere else it is
  told to Dan as waiting in that folder (12.n), where that guard asks it. Before a row
  is asked it is checked (`heldSettled`, `githubSettles`, `stillOpen`, the report's `settled` mark).
  Settled are: a held or refused call whose effect could not be told and whose every command ran in
  one worktree that is gone (`ranOnlyIn`: the folder is where the call itself moved to, by a `cd` or
  a `pushd`, as `dirsOf` follows it, never a path its text mentions, and a call holding a `gh`
  command, the merge helper, or a git command that can change what every worktree shares, such as a
  push or a branch delete, is asked), or whose every named pull request and
  issue is closed or merged (unless a command of it still acts on a closed one: only `gh pr merge`,
  `close`, `ready` and `update-branch`, `gh issue close` and a merge helper run are settled that
  way, so a reopen, a comment or an edit is asked), or, only for a call whose effect could not be told and whose words
  name no merge, whose pull request is open with every check green; a row saying GitHub could not be
  read, once the same read answers; a question whose issues have all closed; a fold of refused calls
  with nothing left undone. Each is told to Dan in one line under 11.n with the fact and never
  asked, and a check that cannot be made settles nothing. What a call names is read by mod-kit's
  readers, as the mod's other rules read it: the one number each `gh pr` or `gh issue` command or
  merge helper run names, in the repository that command names (`mergeRunOf`), and, for a call that
  ran only in a standing worktree of this repository by the same reading, the issues that worktree's
  branch names (`$.modkit.branch`). A command whose number
  or repository cannot be told, or a line that changes folder first, settles nothing. Each
  morning turn's picker count, and each later ask of the morning picker, is a line in
  `~/.claude/state/sleep/morning-pickers/<generation>/<session>.jsonl`, one file a session because
  every session writes in the same minute and a write replaces the whole file. The next night's
  report sums the files and says the count, as a Needs a look row when one session asked more than
  two, a file cannot be read, or the record of a night that may be the one before cannot be read
  (`last_morning` in `hooks/lib/sleep-report.py`). `tests/morningpicker.test.tsx` replays a morning of that shape and
  counts 2 pickers.
- Its own morning turn (`morningPrompt` in `hooks/wake.ts`) is a turn of its own after `/wake`,
  started with `$.prompt.submit` once the command is done, or the turn "I'm up" starts: its summary,
  then the proposed issues in the end of turn issue review's multi select picker (each option ending
  with its proposed priority, labels and milestone) and each proposed lesson in the durable lesson
  picker. Notes that could not be read are said, and the proposals offered from the report instead.
  Since #3245 each lesson is asked the rungs first, as steps 3 to 5 of
  `hooks/durable-lesson-check.sh` describe, and its picker carries the check line the morning
  session arrives at. That line is never read from the night's notes: the block of overnight text
  still gives each lesson's source and rule only, so the one line Dan's answer covers is one the
  session worked out and he read. Since #3320 the same holds for the entry's SHORT line, which
  the morning session writes, shows on a line of its own and carries in `metadata.short`, where
  the rule is too long for the index line. `hooks/test-durable-lesson-check.sh` holds the step
  numbers named here to the hook's own, and the two metadata keys to the mod's.
- A message from Dan between 7 AM and 7 PM ET while asleep has Claude ask once a night, in a plain
  line, whether he is up (`isDaytimeEt`, tested at both edges in each season and on both change
  days), counted as asked only once that prompt went in.
- The morning reminder (#1107; Dan, 2026-10-12 and 13: "Basically I want a way to remember in the
  morning to review the issues"; design rounds skipped on his word, 2026-10-13). A /sleep that began
  a night, in a session with somebody at its prompt, pins one step on the manual steps card through
  `$.manualSteps.add` (every other live session pins it too since #1283, below, and its words are
  now "When you are up, end sleep mode (<night>)"), at the end of
  any card already pinned, or a card of its own headed "The morning after sleep mode". It is shown
  at once, though Dan cannot do it until morning, because he asked for it to pop up then. The night
  is first noted as waiting on its review in `~/.claude/state/sleep/morning-review.json` (the latest
  14 nights, changed under its own lock; one that cannot be read is moved aside, never written
  over), so the step never stands
  where nothing could take it off. Dan's Done on the step still works as on any other.
- Ending sleep is the night's review (#1283), which reverses #1107's rule that the step came off only
  once the wake pickers were answered (Dan, 2026-10-17: "manual step only comes up on the chat that I
  entered sleep mode in. It should be on every session and it should be completed automatically when
  I exit sleep mode", and "sleep mode ending shouhld be the review of the night automatically";
  design rounds: see the PR). The step now reads "When you are up, end sleep mode (<night>)" at
  "Any Claude Code session on this Mac". Every live session with somebody at its prompt pins it on
  its own card at its minute while asleep (noting the night as waiting first when /sleep did not),
  once a night. The session that ends the night, by a wake (a phone wake included) or its noon end,
  notes it ended (`sleep-ended`) and takes the step off its own card at once, saying so in the wake
  reply; every other session's minute takes it off its card. Every pending night but the one asleep
  now is noted ended by any session's minute, so a night whose ending wrote nothing (a session that
  died mid wake) still comes off; a sleep record that cannot be read closes nothing. A night written
  done any way (the older `nothing-proposed` and `pickers-answered` included) reads done. An
  unanswered picker is not lost: it stays with the session that asked (#1285).

### Sleep mode phase 10: the night run by the real engine (#838), built

`tests/test-sleep-real-engine.sh` runs one night with Claude Code itself loading the five mods sleep
mode needs, in headless sessions (`claude -p`, stream-json in and out, input held open so a turn a
mod starts can run, as the spike did, #839), in a scratch HOME and a scratch repository whose GitHub
looking origin is a local bare repository. It checks each step by what it leaves on disk: `/sleep`'s
record, report and caffeinate hold; a force push to a scratch branch and a push to main refused, with
origin unchanged; a worker's permission prompt approved and one a settings PermissionRequest hook
denies left refused, against a control session that is not a worker; the breaker letting a worker
with nothing new go after 3 blocks; a worker kept going by the driver through one claim, worked in
its worktree, ended done, and stopped on its own note; the notes in the report; and `/wake` moving
the record, letting the hold go, keeping the report off the screen (away before sleep) and
submitting the morning turn with the proposed issue in it. It also checks the real
`~/.claude/state/sleep` and `~/Downloads` gained nothing.

- The model is a scripted stand-in (`tests/sleep-real-engine-model.py`, through `ANTHROPIC_BASE_URL`
  with a key that is not a real one), answering from the conversation it is sent: the commands the
  overnight rules name, run in order. So the run costs nothing, is the same every time, and does not
  depend on the account's weekly usage. The first version ran on the real model instead (haiku, on
  2026-10-07, about one cent): `/sleep`, the bans and `/wake` behaved as here, and the worker was let
  stop at its first turn end because the account's weekly reading was 100 percent, past the 95 at
  which the driver stops a night, as built.
- A headless run is never enrolled by `/sleep` (#840), so the permission and worker sessions are
  enrolled by adding their ids to the record. A real interactive session's enrolment, the before bed
  questions, a real model's night, a full hour and a real usage limit stay for the first real night.
- It found the shell's boot reading (phase 1 above): with `main`'s `sleep.sh` the worker's claims
  could not be read ("the sleep record reads other-boot") and ten checks failed.
- It runs in every local run, under a minute; `SLEEP_REAL_ENGINE=0` skips it, and with no Claude
  Code or no macOS (CI) it reports UNMEASURED.

### Manual steps behaviour (#614), decided in the build, 2026-10-04

No round: each follows from the spec and the settled surfaces above. The ones marked open were
not settled by either and are waiting on Dan; until he decides, the build does the plainest thing.

- **The handover.** Claude pins steps through the `steps` tool: a heading and a list of steps,
  each with a title, a direct `https://` link or, where there is no page, an exact location, the
  click path and any value to paste. A step with no link or location is refused, naming it, and
  so is a link with a space or a control character anywhere in it (#708). Each
  step must also say what Claude found when it checked it against the current state
  (`already-done`, `not-done`, `cannot-check`), so the hand-off rule's check is a required field
  rather than a line in a prompt; a step without it is refused. Pinning replaces the card.
- **Already done.** A step found done arrives finished, struck through with "already done". A card
  whose every step is already done is not pinned, and Claude is told so.
- **Where.** A new card tries the side pane unasked. When Claude Code does not place it (under 144
  columns) the card is the `steps` row of the band. `/steps` opens the pane, which an asked pane
  gets at any width, and the band row gives way to it.
- **Where, as the window changes** (#1752). Until #1752 the pane that did not fit was closed, so a
  card pinned in a narrow window stayed in the band however wide the window was made afterwards
  (Dan, 2026-10-26: a PostRoll card pinned at 121 columns sat in the middle of a much wider window).
  Now that pane is left open, waiting undrawn and holding the card as it is now, and while a card is
  shown its row in Claude Code's own pane list (`$.ui.panes()`) is read once a second
  (`hooks/place.ts`, `follow`). Once Claude Code draws the pane (the window reached 144 columns) the
  card leaves the band; should it stop drawing it (narrowed again) the card goes back to the band
  and the pane waits again. So the card is where it would have gone had the window been that wide
  when it was pinned, and for at most a second after a resize it shows in both or in neither. A
  card Dan moved by hand stays: one in the pane `/steps` opened is never followed, and the unasked
  pane is closed as `/steps` places its own; closing the pane by hand closes the only unasked pane,
  so the card stays in the band (open: whether closing should instead hide the card). A pane list
  that cannot be read leaves the card where it is, says so in the debug log, and is read again a
  second later. Nothing is read while no card is shown. Unmeasured: whether Claude Code stops
  drawing an unasked pane when the window narrows under 144 columns; if it never does, the
  narrowing half never runs (#1759). Both are drawn by mod-kit with one drawing of a card (#690):
  the pane is published before it opens, so it never opens empty, and a pane mod-kit refuses is not
  opened at all; the card goes to the band.
- **Asking does not lower the width** (#708). Claude Code places an unasked pane from 110 columns
  rather than 144 once its id has been asked for, in that session and later ones, until Dan closes
  it by hand, and the card closing its own pane does not count. So `/steps` opens the card under its
  own pane id (`steps`) and a new card tries a different one (`steps-card`): at a 120 column laptop
  a new card is still the band after any number of `/steps`. `/steps` with the card in the unasked
  pane moves it to its own and closes the other, and a card pinned while a pane shows one goes into
  that pane rather than opening a second; one mod-kit will not draw there closes that pane and goes
  to the band.
- **The link** (#708). A step's link is drawn as Claude Code's Link, so where the terminal draws
  hyperlinks (Ghostty, iTerm2, kitty, WezTerm, VS Code, Warp, the desktop app) a long dashboard
  link cut at the edge still opens and copies whole. Claude Code draws none on Apple Terminal, where
  the link is plain text cut at the edge, so the link line also carries **Copy link**, as the value
  line carries Copy, with the same toasts ("Copied the link for step 1."). The Link has no text of
  its own, since on a terminal without hyperlinks a Link with text is drawn as the text then the
  address, which would show it twice. The click path and an exact location are text, one line
  each, and wrap at the edge rather than being cut (#734), the amber rule reaching down every row
  they take. Since #939 the link and the value wrap too, so either can be selected whole where Copy
  link and Copy cannot be pressed, and the link stands on a line of its own under "Where:", Copy
  link beside the label, so nothing else is selected with it (Dan, 2026-10-08: a Google Sheets link
  read "https://docs.google.com/spreadsheets/d/1aFt8ks89lkzLV..." and could be neither read nor
  copied). Docked
  beside a fullscreen transcript, the pane asks to be as wide as the card's widest line other than
  the link, up to 80 columns, so a click path wraps less there; a width Dan drags it to wins (open:
  Copy link on every link rather than only a long one, and the 80 column cap).
- **Where a click cannot land** (#939). Dan, 2026-10-08: "copy link doesn't work here" and "I also
  can't click done here". The terminal reports clicks only in the fullscreen layout, and Apple
  Terminal only while the tab's View > Allow Mouse Reporting is ticked, a per tab switch cmd R flips
  that no mod can read; it was off in the tab where he clicked, and on in another tab beside it
  (read through the menu's check mark, 2026-10-08). So on a terminal's main screen, in Apple
  Terminal, and wherever the terminal or the layout is not known, mod-kit draws each card button's
  `instead` text rather than a button: Done becomes "type: step N done", the prompt a press would
  have sent, and Copy link and Copy are not drawn, the link and the value beside them being the
  text to select. A fullscreen terminal that reports clicks (iTerm2, Ghostty and the rest) and the
  remote surfaces keep the buttons.
- **Every step open** (#1239). On 2026-10-15 Dan pressed Done on step 1 of three and the session
  took five minutes to read it; steps 2 and 3 showed only their titles with no Done, so he could
  not get ahead on them ("we should have all steps open so I can complete them while I'm waiting
  if needed and each should have it's own done button"). So every unfinished step is drawn open,
  bold, with its Where, What to do, link and value, and its own Done; each button is keyed by its
  step's number (`done-3`, `copy-link-2`), and a bare key drawn before is read as the open step. A
  step that uses what an earlier one makes says so first under its title, after a bold "Needs:"
  ("the password made in step 1"), from the steps tool's `needs`. The heading reads "waiting on
  you" while any unfinished step has not been sent.
- **A divider between steps** (#1263). Dan, 2026-10-16, on the every step open card at his real
  terminal size: "possible to add a div line between steps?". With every step open, one step's
  last line and the next step's title ran together. So mod-kit's divider, a thin grey line, stands
  between each step and the next, finished ones too, in the band and the pane alike; none under the
  heading and none after the last step. Dan skipped the design round for it and saw a five step
  rendering before merge.
- **Done.** A step's Done sends "step N done" as Dan's own words and shows "sent" in place of
  the button until Claude answers (open: the words for that waiting state). Several steps can be
  sent at once, each with its own state. Claude records its
  verdict through `steps_done`: `checked`, `per-you`, or `not-done`, which opens the step again
  with its Done. A Done that cannot reach Claude opens the step again with a toast saying why.
- **Only the open step** (#886). On 2026-10-07 "step 2 done" with step 1 open was recorded as
  both, and the card said Dan had installed a checker he never touched. So `steps_done` takes
  `checked`, `per-you` or `not-done` only on the open step; one naming any other is refused,
  telling Claude to ask Dan which step he means rather than guess, and never to record the steps
  before it to reach it. `withdrawn` claims nothing was done, so it still takes any unfinished step.
- **Recorded in order** (#1239, Dan's decision, 2026-10-15). Done can be pressed on any step, but
  steps are recorded in order. A verdict on a later step whose Done Dan pressed, with an earlier
  step unfinished, is refused with the instruction to ask Dan whether every earlier step is done:
  on a yes Claude records each in order, the open step first; on a no it records nothing. When that
  turn ends with the later step unrecorded, its Done comes back with "Step N is not recorded until
  every step before it is done. Press its Done again once they are." A later step he did not press
  keeps the ask above, which step he means.
- **When each step finished** (#886). Dan read steps recorded a minute earlier as "done days ago",
  because they were grey. So grey now means old and only old: a step found already done when the
  card was pinned ("already done before this card") and one finished in an earlier session ("in an
  earlier session on Oct 4 at 3:41 PM", the card held from one or a step pinned again from it) are
  grey and struck through. One finished in this session is struck through in the terminal's own
  colour with the date and time it finished, never the time alone, which on a card nobody
  redraws would read as today after midnight: "checked on Oct 7 at 3:41 PM" in green, "done, you
  pressed Done on Oct 7 at 3:41 PM" when Dan pressed its Done, and "done, per you, recorded on
  Oct 7 at 3:41 PM" when Claude recorded it on his word with nothing pressed. Times are read in
  this Mac's zone, or the session's TZ when set. A step pinned again as already done keeps how
  and when it finished on the card it replaces. A withdrawn step keeps #872's dimmed, unstruck
  "taken off, not done", the time going with being taken off ("taken off on Oct 7 at 3:41 PM,
  not done"). A not-done verdict forgets the press,
  so a later verdict on Dan's words never says he pressed Done.
- **Only what Dan can do now** (#872). The tool asks for a step only when Dan can do it now; one
  waiting on something else (a merge, a deploy) stays in its issue. A step pinned anyway comes off
  through `steps_done` as `withdrawn`, at any time: dimmed, not struck through, and "taken off, not
  done", so it never reads as done.
- **Labels** (#872). The card draws its own bold labels so the author never writes them: "Where:"
  before the link or location, "What to do:" before the actions, and the value on its own line with
  Copy. A label an author wrote anyway is taken off, as are numbers before listed actions. The
  actions come as a list, one per item, drawn under "What to do:" numbered one per line; a single
  action, and a plain string from an older caller, sits beside the label. A label is a mod-kit run
  marked `whole`, drawn in a box that never shrinks, so a long link or location beside it is cut or
  wraps instead (measured on Ink at 30 columns, an unprotected label drew as "Whe...").
- **A Done Claude never answers** (#708). While "sent" shows, Claude Code's own working indicator
  is what says the turn is alive. When the turn "step N done" started ends, answered, interrupted or
  failed, with no verdict on that step, Done comes back and a toast says "Claude did not say whether
  step N took. Press Done to ask again." A turn already running when Done was pressed, which the
  prompt waits behind, and a subagent's turn do not count. A verdict Claude gives later still
  lands. "sent" is never kept in the store, since the turn that would answer it does not reach the
  next session (open: the end of that turn as the limit rather than a time, and the toast's words).
- **A Done whose prompt starts no turn** (#734). A "step N done" queued behind a running turn and
  then dropped (Esc drops the queue), or one a prompt hook refused, starts no turn, so the end of
  its turn never comes. Once no main turn has run for two minutes with the step still sent and its
  turn never started, Done comes back with the same toast. The two minutes count from the press, or
  from the end of the last main turn, never while one runs, so a prompt waiting behind a long turn
  is never taken for dropped. They outlast the settings hooks that run between one turn's end and
  the next turn's start (the Stop hooks, 15 seconds at most, and the prompt hooks, 10, each event's
  in parallel), so a queued prompt whose turn starts after them keeps its "sent" (open: the two
  minutes).
- **Copy.** Copies the open step's value on the surface pressed, with a toast saying it was copied
  or why not (open: whether a successful copy needs a toast at all).
- **The last step.** Once every step is finished the card goes away and nothing is kept (open:
  whether the finished card should stay a while).
- **Carry over.** Unfinished steps are kept per project (the repository root, else the folder) in
  the mod's store on this Mac. The root is the main checkout's for a worktree, so steps handed over
  in a worktree session come back in the main checkout and in any other worktree of it (#708); a
  card a worktree session kept under the worktree's own folder before that is found there and moved,
  its unfinished steps folded under its heading into any card already under the root, so both are
  held for Claude to re-check and neither is lost. A step held under both (its title and link) is
  listed once, from the first fold (#734).
  A repository that cannot be read is never taken as none: the toast says the steps could not be
  saved for the next session, rather than keeping them under the worktree's folder again.
  At the next session start there they are held, not shown, and the conversation's first message
  tells Claude to re-check them and pin them again with the steps tool, a step found done as
  `already-done`, even when every one is: a card all already done is not pinned and the kept steps
  are cleared, where only telling Dan would leave them to come back at every session start (#708).
  Until then Done cannot be recorded on them, and `/steps` shows them as they were kept. Only a
  session's own start holds them: a reload of the mod mid session runs its start again, and the
  card already in the session is the one Dan is working through, so it stays live (#708).
- **Away.** While Dan is away (#621) a new card is not shown on the Mac: it goes to the held card
  through `$.scopeModes.hold`, its row labelled with the card's heading, and pressing that row asks
  Claude to check the steps again and pin them. It is still kept for the next session. With the
  scope modes mod not loaded it is home; one that cannot answer is named in a dim line and the
  card is shown, since a card shown while away costs less than steps nobody sees.
- **Notified** (#1245). A card pinned with a step Dan can do now is announced off screen through
  the goal tracker's notifier, `$.goalTracker.waitingOnYou`: titled "<project> is waiting on you",
  its body `"<heading>" is pinned. Next, step N of M: <title>`. Never for a card held while away or
  one whose every step is already done, and none while the Mac is asleep (the goal tracker asks
  scope modes). One not sent, or the goal tracker not loaded, is added to the steps tool's reply so
  Claude can tell Dan in its own words; the card is pinned either way.
- The pane title is "Manual steps" (open: its words).
- **A step another mod hands the card** (#1107). `$.manualSteps.add({ heading, step })` adds one
  step, read as the steps tool reads a step (a step with no link or location is refused, naming
  it), at the end of the card pinned now under its heading, or as a card of its own; a step already
  on the card unfinished, by its title, is not added twice. It is shown as a new card is and never
  held while Dan is away, since the caller decides when to add; on a card carried from an earlier
  session, or one already held because he is away, it is kept and stays held with the rest, and
  the caller is answered not shown with a value saying which hold it is (`held`, #3817):
  `unchecked` for carried steps nobody has checked in this session, `away` for a card this session
  pinned while he was away or asleep, each with a reason in words of its own. The second is a mark
  on the card in the session's state (`isPinnedAway`), set by the steps tool's call alone when
  scope modes holds the card (which it does while he is away and while he is asleep), and dropped
  whenever the card is kept in the store or read from it, so it is the one record that this
  session has checked and pinned the steps it holds and no later session inherits it. The kept
  steps are one store entry for the folder, written by every session started there, and a session
  holds only the copy it read at its start; so a change to the card writes the store only when it
  alters what is kept (`keptOf` and `keepsSame` in `hooks/card.ts`), and a step for this session
  alone, added or taken back, writes nothing. A pin through the steps tool is always written,
  since it is what the session has just found left to do. A later pin through the steps tool,
  which replaces the card, keeps such a step at its end while it is unfinished, unless the new card
  names it, since it is not Claude's to drop. `$.manualSteps.finish({ title })` finishes that
  step as checked, whichever step is open, and `$.manualSteps.withdraw({ title })` (#3770) takes it
  off as withdrawn, never as done. All three are answered by this mod's own hooks on the noun's
  events, which have the whole engine and so reach mod-kit wherever the folders sort; the noun's own
  methods throw only when those hooks failed. There are two callers: sleep mode's morning reminder,
  which adds and finishes, and since #3770 the goal box's close this session card, which adds and
  withdraws (and since #3817 withdraws the step it added to a held card).
- **A step left in prose** (#863). On 2026-10-06 a session ended a turn with "The one thing still
  waiting on you is the migration command from my earlier message"; the command had only ever been
  prose in an earlier reply, and Dan never saw it. So at the turn's end (`classic.Stop`) the mod
  reads Claude's own final message (`last_assistant_message`, never Dan's; since #1608 every
  message of the turn, below) for a step handed over
  in prose: "waiting on you" (since #1613 only where it hands over a step, below), "once you run" (or apply, paste, click, approve), "you'll need to run",
  "needs you to paste" and the like, "your step" (each of these four narrowed since #1680, below). One negated right before it, in its own clause
  and within five words ("nothing else is waiting on you", "no longer waiting on you"), or quoted
  as the name of a thing ("is waiting on you", the notification) does not count; a negation in
  another clause ("the deploy did not finish, so it's waiting on you") does not hide it. When one is there and no unfinished step is on a card Dan can see
  (a card carried from an earlier session is held, not shown, so it does not count), the turn end
  is blocked with: check it against the current state, pin it with the steps tool, say in one line
  that it is on the card, or say that nothing is left for Dan. Never twice in one turn, so it cannot
  loop (since #1608 read from the turn's transcript, `stop_hook_active` only where the transcript
  cannot be read, below); never in a -p run or the SDK, which have no steps
  tool; a block from a Stop hook beneath (winding down) is kept beside it. A card that cannot be
  read is logged and the turn end passes, rather than sending Claude to pin a card that may be
  there.
  Measured before it shipped (L172, L36), with the matcher itself, on every turn final message of
  the 30 days to 2026-10-06 on this Mac: 19 of 7,647 (0.25%) fired, 19 of the 6,091 outside the
  temp folder sessions that headless runs use (0.31%). Read one by one, 18 hand Dan a real step (a
  restore to run, a relaunch, a setting to type in, an issue to check), and one says a show is
  still waiting on his reply in Overture's Reached out list, which is his to do but not a step. The real sentences that only quote or negate the phrase, which a plain match
  fired on in the same sample, are passing cases in `tests/waiting.test.ts`, and the 2026-10-06
  wording is the case that must fire.
  The original session ran on the other Mac, so its wording is taken from the issue.
- **Every message of the turn, in the common wordings** (#1608). On 2026-10-23 a Downbeat turn
  left its step in its second to last message ("One thing is still yours to do. In Settings, ...
  Tell me when it's done") and ended on the session reflection ("The only thing still open is the
  Settings swap I described above"); none of #863's phrases was in either, and only the last was
  read. So the turn end now reads every message Claude wrote since Dan's prompt, from the
  transcript (`hooks/turn.ts`): perl seeks to the transcript's last 4 MB and prints Claude's text
  records whole and each user record cut to its promptId, which Claude Code writes on every user
  record of a turn, Stop hook feedback included, and changes with the next prompt. The turn is the
  records after the last user record of another prompt. 4 MB holds 99.7% of the 12,514 turns of
  the 30 days to 2026-10-23 whole, and the first text of all but 28; a longer turn is read from the
  window's start. Checked against a full parse of the same window on 340 real transcripts, the
  largest 200 MB: all 340 agreed. Read and judged, a turn end takes 5.5 ms at the median, 14 ms at
  p99 and 21 ms on the 200 MB transcript (macOS's `tail -c` alone took 140 ms there, reading the
  whole file, and awk 90 to 125 ms over its long lines). The last message is added when the
  transcript does not yet hold it. Once read, the turn itself says whether this mod already blocked
  in it (its block is in the turn as Stop hook feedback), so it blocks at most once per turn, now
  also in a chain of turn ends another Stop hook started, which is where the reflection is written.
  A transcript that cannot be read, or output the engine cut short, is said in the log, and the last
  message alone is judged as before, with `stop_hook_active` as the loop guard.
  The phrases were widened, each measured with the matcher itself over the 9,697 turns of those 30
  days outside the temp folders headless runs use, on every message of the turn, and the hits read
  one by one (counts are turns; a false alarm is a hit that hands Dan no step):

  | Phrase | Hits | Real | False | Kept |
  |---|---|---|---|---|
  | "yours to do / run / check / install ..." | 10 | 9 | 1 | yes |
  | "step left is yours", "check is still yours" | 4 | 4 | 0 | yes |
  | "Tell me when / once ..." leading a sentence, not "you'd like", "you want", "you're ready" | 15 | 14 | 1 | yes |
  | "still open ... described above" | 1 | 1 | 0 | yes |
  | click, press, tap, select or choose leading a sentence, on a **bold**, quoted or code name or × | 19 | 19 | 0 | yes |
  | type or paste leading a sentence, with code or bold after it, not "type check" | 13 | 13 | 0 | yes |
  | "In Settings, ..." leading a sentence | 2 | 2 | 0 | yes |
  | "go to ... and click / select / type ..." | 1 | 1 | 0 | yes |
  | "is yours", "are yours" anywhere | 29 | 14 | 15 | no: mostly a decision ("one decision is yours") |
  | "yours to make" | 1 | 0 | 1 | no: a decision, not a step |
  | "tell me when" anywhere | 26 | 14 | 12 | no: "the watcher will tell me when" is Claude's own wait |
  | "let me know when" | 0 | 0 | 0 | no: never said, so nothing to measure |
  | "still open is" alone | 4 | 1 | 3 | no: agents and windows still open |
  | "described / gave above" alone | 2 | 1 | 1 | no |
  | "in Settings," anywhere | 9 | 7 | 2 | no: conditional advice ("you'd press Connect again in Settings") |
  | click, press or tap leading a sentence, any object | 35 | about 26 | about 9 | no: "Press 1, 2 or 3 to swap" in design rounds, "Click test" as a noun |
  | type, paste or enter leading a sentence, any object | 43 | about 33 | about 10 | no: "Type check", "Type checking" |
  | run leading a sentence before code | 12 | 8 | 4 | no: Claude's own remaining steps |

  Together the kept new phrases fire in 53 turns (51 real, 2 false: a request to pause another
  session, and a design discussion saying "these steps are yours to do"), 50 of them turns #863's
  list did not fire in. Read over the whole turn rather than the last message, #863's own five fire
  in 56 turns, up from 25, and measured the same way they are now about half false alarms (31 real,
  25 false, 23 of the false ones "waiting on you" said of a decision or a question, or in talk about
  this check itself), where #863 measured 18 of 19 real on final messages; their narrowing is filed
  separately rather than tuned here. The 2026-10-23 wording, the step second to last and the
  reflection last, is the case that must fire (`tests/register.test.tsx`), and the sentences in
  `tests/waiting.test.ts` are paraphrased from the measured hits, never copied.
- **"Waiting on you" only where it hands over a step** (#1613). Read over whole turns, "waiting
  on you" fired in 43 turns of the 30 days to 2026-10-24 on this Mac (9,957 turns outside the temp
  folders, every message of the turn, measured exactly as #1608 did), and read one by one only 16
  handed Dan a step. The other 27 said it of a decision, a question, a reply or an OK ("waiting on
  you: your decision on #40 clashes with #41"), named nothing to do ("still waiting on you for
  #1107"), described a kind of thing ("replies waiting on you", "what's waiting on you", "things
  waiting on you go amber"), spoke of the steps card itself, or quoted the phrase in talk about this
  check. So it now counts only when all of these hold (`handsOverAStep` in `hooks/waiting.ts`):
  - it hands something over: it leads its line or sentence ("**Still waiting on you:**"), is said
    of a thing ("the deploy is waiting on you", "which leaves it waiting on you", never "something
    is" or "what is"), or names the thing ("the one thing still waiting on you is ...", never
    "things waiting on you go ...");
  - it is not inside a quotation opened earlier on its line;
  - its own sentence, a heading's colon ending it, does not name the card, which already shows the
    step;
  - a step word (run, paste, click, type, try, use, install, send, check, test, command, steps and
    the like) comes after the start of its sentence, up to the end of its paragraph, or of the list
    a heading ending in a colon introduces, and within 500 characters of it, before any decision
    word (decision, answer, question, reply, your OK, sign-off, whether and the like).

  Measured the same way, it now fires in 16 of the 43 turns, all 16 real: every real one kept, none
  of the 27 false. #863's five together go from 55 turns (27 real, 28 false) to 31 (27 real, 4
  false; the 4 are "once you approve" and "you need to click" said of a plan, a lesson picker, a Done
  button and a later sign in, left for their own measurement); every phrase together from 102 turns
  to 78. On final messages alone "waiting on you" goes from 17 to 4. The rule was fitted on those
  43 turns, so it was also tried on the only three turns of the 30 days before that the transcripts
  still hold: it missed both real ones there ("One thing still waiting on you, from the reflection:",
  and "these three commands have to come from you"), which is why a thing named before a comma or
  colon and "commands" count; with them it fires on both and not on the false one. The labels are
  one reader's: a hit is real when the text it fired on hands Dan something to do, and a turn whose
  hit was false is false even where another sentence in it, which no phrase matched, did hand him a
  step. The false shapes are failing cases in `tests/waiting.test.ts` and every real one a firing
  case, all paraphrased.
- **#863's other four phrases narrowed** (#1680). Measured the same way over the 30 days to
  2026-10-25 (9,763 turns), "once you run" and the like, "you'll need to run" and the like, "needs
  you to ..." and "your step" fired in 16 turns, 11 handing Dan a step and 5 not: "once you approve"
  said of a plan and of a lesson in the picker, "once you click Done" describing the card's own
  button, "before you need to click Allow" about a sign in still to come, and the phrases quoted in
  talk about this check. A third of the turns, chosen by a hash of each turn's id before any was
  read, were held out. Now:
  - "once you approve" does not count when what is approved, within the next few words, is a plan,
    proposal, lesson, picker, idea, design, approach, option, direction, wording or spec, a
    decision answered in the conversation (`APPROVED_DECISION`);
  - "once you click Done" does not count, since Done is the card's own button (`CLICK_DONE`);
  - "you need to" does not count after before, when, whenever, if, until, after or in case, a need
    still to come (`LATER_NEED`);
  - none of the four counts inside a quotation opened earlier on its line, the rule #1613 gave
    "waiting on you", now shared (`quotedOnLine`).

  The first two were fitted on the 9 turns not held out (6 real, 3 false) and then scored once on
  the 7 held out (5 real, 2 false): every real one kept, and both false ones still fired, since both
  were "you need to" and the fitting turns held no false one of it. The last two were then added for
  those two, so they are fitted on the held out turns and no unseen reading of them remains; the
  transcripts hold only 186 turns from the 30 days before, in which none of the four fires. Together:
  16 turns to 11, all 11 real, none of the 5 false.
- **A page of steps needs a card too** (#1811). On 2026-10-27 a Slate session published "Regal
  changes for Marcia", a page of 13 journey edits for Dan, and pinned no card; Dan had to ask for
  one, then ask why he had to. The rule lived only in memory and prose (L27). So a page published
  with the Artifact tool is judged as it is published, from the file it was published from
  (`hooks/page.ts`, `hooks/pages.ts`), and a turn that published a page of steps does not end until
  the steps tool was called in it, or Claude says none of the steps are Dan's to do now.
  - **How a page of steps is told from a report**, the issue's open question, settled by the
    recommended answer under Dan's standing instruction for this repository: a pattern in the page.
    A marker on the publish cannot be added, since the Artifact tool is Claude Code's own and a mod
    cannot widen its input; a model judge would cost money on every turn that publishes. The page's
    signs are ticks (an HTML checkbox or a Markdown task box), Copy buttons (or a page writing the
    clipboard), and list items, numbered or bulleted, HTML or Markdown, that begin with something
    a person does at a screen (open, click, press, tap, paste, type, go to, select, choose, sign in, turn on and the
    like; never add, update or run, which lead Claude's own plans). A page is steps with two such
    actions, or any two kinds of sign together; one of these signs alone is not, since a design
    mock has a checkbox and a report may have a Copy beside a command. (One further sign is enough
    alone since #1824, a numbered item that opens with a command: the next point.) Measured with `signsOf` itself on
    2026-10-27 over the 16 HTML pages this Mac's transcripts wrote (5 of them published) and a Regal
    edits page built from that skill's own fixture: both pages of steps for Dan (the mods live
    checks page, 14 ticks, 8 Copy signs, 6 actions; the Regal page, 2 ticks, 10 Copy signs) are
    steps, and every other page (overnight reports, an audit, an issue run, design mocks) read no
    sign at all. The sample is small, so the refusal is made cheap to answer rather than the rule
    made wider.
  - **A numbered item that opens with a command is steps too** (#1824). A month of publishes on
    both MacBooks was read against that rule (the counts, their scripts and every per page line are
    on the issue). On the work MacBook it caught 8 of 33 pages of steps and none of 50 reports.
    Most missed pages were plain numbered lists whose items open with words outside the action
    list ("Send", "Check", "Switch"). So `signsOf` also counts the items of a numbered list whose
    first word past any numbering is an action word or one of a wider list of commands
    (`numberedCommands`, the list `COMMANDS` in `hooks/page.ts`), and a page with one such item is
    steps. On the posted counts that catches 19 of the 33, none of the 50 reports and none of the
    21 borderline pages on the work MacBook. Run over the personal MacBook's pages themselves it
    catches the 1 page of steps, none of 36 reports and none of 3 borderline pages.
    `tests/page-counts.ts` holds the counts and `tests/page.test.ts` holds the rule to them.
    - **Why each part.** A numbered list alone, the rule first chosen, called 5 of the personal
      MacBook's 36 reports steps: five versions of one requirements document with 43 numbered
      items each. A command word alone is worse: 23 of the work MacBook's 50 reports hold a
      bulleted item that opens with one ("Deploy", "Insert"). No report there holds a numbered
      list, so the numbered list is what tells a report from steps, and the command word is what
      lets a numbered list of facts through. The command has to open an item of the numbered list
      itself: a command anywhere on the page called a comparison page steps whose numbered list
      was its sources and whose command sat in a separate bulleted list.
    - **Known limits.** A word is read alone, so a numbered fact whose first word is also a command
      ("Run time was 4 hours") counts as one, and so does a numbered plan of Claude's own work
      ("Add", "Update", "Run"). None of the 86 reports counted was caught that way. The wider list
      judges pages only: a reply's numbered steps (`hooks/waiting.ts`) still read the action list.
      14 of the 33 pages of steps stay missed: bulleted lists, and pages holding Copy signs and no
      list, whose signs look like a report's. The 11 pages newly caught are versions of about four
      documents, so the sample is still small and the refusal stays cheap to answer.
  - **What answers it**: the steps tool called in the turn without being refused (one that finds
    every step already done counts, since Claude checked), or Claude saying in any message of the
    turn "None of these steps are yours to do now." or a plain variant ("none of them", "none of
    the steps on the page", "nothing here is yours to do now"), never quoted (`saysNoneNow`). The
    same sentence answers the prose check above, one acknowledgement read by both rules (L330). A
    page published again while the card pinned for it still shows unfinished steps asks nothing:
    pages are republished often (39 publishes of 6 pages in this Mac's transcripts), and the card
    pinned in the turn, or in the chain's next step after a refusal, covers the pages that turn
    named. Once that card is finished, or replaced by one pinned for something else, publishing
    the page again asks again.
  - **At most once per chain of turn ends**: the page refusal is a second mark the transcript
    reader looks for (`hooks/turn.ts`), so a turn holding either this mod's prose block or its page
    block is never refused by it again, and `stop_hook_active` stands in where the transcript cannot
    be read. Both refusals given at one turn end are one block, beside any block from beneath. The
    engine takes one `classic.Stop` hook per mod, so the prose hook starts from the page check's
    answer (`pagesAtStop`).
  - A page that cannot be read is said in the log and refuses nothing; a publish that was refused,
    an asset upload, a read or a list is not judged; a page published in a turn that never reached
    its end (Esc) is cleared when the next turn starts; nothing is judged in a -p run.
  - **Numbered steps in a reply**, the same class in prose: two or more numbered lines that each
    begin with an action at a screen now count as a step left in prose. Measured over the 19,420
    messages Claude wrote in this Mac's transcripts to 2026-10-27: 20 hold two or more, and every
    one of the 20 hands Dan steps (a Pipedream run to open, a script to paste and deploy, a token
    to make). One such line alone, or a numbered plan of Claude's own work, does not count.
- **A file edit handed over, told by how it closes** (#1955). On 2026-10-30 two Pivot hand offs
  asked Dan to edit a local file and report back ("Put allow or forbid in the third column and save,
  then tell me."; a numbered list ending "Save the file (Cmd+S). Tell me it's done.") and neither
  fired, since neither named a command, a page or a terminal. Measured with the matcher itself over
  the 15,216 messages Claude wrote in this Mac's transcripts of the 30 days to 2026-10-30, outside
  the temp folders, every hit read:

  | Phrase | Hits | Real | False | Kept |
  |---|---|---|---|---|
  | ", then tell me", not after will, would, should or 'll said of anyone but you | 4 | 4 | 0 | yes |
  | "Tell me it's done" (or that it's saved, finished, in place) leading a sentence | 1 | 1 | 0 | yes |
  | "press Cmd+S", "with Cmd+S", "(Cmd+S)", case kept and the plus required | 5 | 5 | 0 | yes |
  | "Save the file", "Save your changes" leading a sentence | 0 | 0 | 0 | yes: the issue's own wording |
  | "(Command S" matched without case or the plus | 3 | 0 | 3 | no: "(commands, git and writes)" |
  | edit, mark, put, write or type leading a sentence, naming a file, line, row or column | 3 | 0 | 3 | no: Claude's own plan ("Write the file less often") |
  | "save" alone leading a sentence | 3 | 0 | 3 | no: Claude's own bullet, a Save button |
  | "and save" anywhere | 2 | 0 | 2 | no: a Save correction button |

  Together the kept ones fire in 5 messages none of the earlier phrases did, all 5 steps for Dan,
  and stop none from firing. None counts inside a quotation, after I or we in its sentence (a report
  of an edit Claude made itself, "I saved it with Cmd+S"), or after when, if, before, once and the
  like ("when you press Cmd+S", a key described rather than handed over).
- **A slash command to type is answered only by a step that names it** (#3652). On 2026-11-25 a
  session told Dan his next move was to start `/plan-council`, the brief in a code block near the
  end of a long reply, while the card it pinned that turn held two other steps. He did those, the
  card closed, and the command was forgotten. Two things let it through: no phrase knew "start
  `/plan-council`", and any unfinished step on the card answered the prose check whatever that step
  was. So `hooks/typed.ts` recognises a command handed over to type (an imperative to type, run,
  start, paste, invoke, launch or kick off it, leading its sentence, its line, the words after a
  label's colon or a clause after "so" (and, since #3865, after "then" or "and then"), with
  "just", "when you're ready" or "after those two"
  before it; "to do X, type"; "until you run", "you have to type", "you should now run", "needs
  you to type", "remember to type"; "your next move is" and "your next move:"; "is yours:" then a
  marked command; "open a new session and run"; a fenced block whose first line is the command),
  and the turn's end is held unless an unfinished step on the card shown names the command. The
  prose check keeps its own rule, any unfinished step, since arbitrary prose cannot be matched to
  a step. One step gets one ask: where the only phrase the prose check finds is in the words that
  hand the command over, or in the sentence right after them asking to be told it is done ("Tell
  me when it is done"), the command's ask is the only one given, and a phrase anywhere else in
  the turn keeps its own. Not counted: a command in an offer or a condition (if, could, want me,
  later, a question), judged on the command's own clause, so an aside in brackets and what follows
  "then" do not count against it; a standing rule ("on anything other people will read",
  "always"); one Claude runs or ran (I, we, will before it in its sentence, except after "so",
  after a label that speaks to Dan, and where "you" names him); "you can type"; one quoted on its
  line or in a block quote; file text inside a code block; a list the line above it calls the
  session's own plan or examples; a command called an example or named as a skill; a sentence
  that speaks of a web address (endpoint, route, URL, redirect, domain); a block introduced as
  already typed; and a path. "use" and "enter" are not among the verbs that lead a sentence: the
  independent review of pull request 3677 found them holding a skill ("use the `/db-apply` skill"),
  a folder and a web address, and no turn held in the count of 2026-11-27 below depended on them.
  After "your next move is to", "begin" is read, and since #3865 "use" as well (the entry after
  this one). A one word route with nothing said of it
  ("Start `/login`.") cannot be told from a command and is still held, once, and the ask lets the
  session answer in one line. The review's two lists, seventeen hand overs that passed and eleven
  replies held that handed nothing over, are cases in `tests/typed.test.ts`, held together so a
  fix for one cannot bring the other back. Measured on 2026-11-25 over this Mac's 122 interactive
  sessions of the 30 days before (2,914 turns; the 7,221 headless and SDK sessions are never held):
  43 turns handed Dan a command, 20 had it in a card call already, and 23 would be held. All 23
  hand him a command only he can type (13 `/reload-plugins`, 5 `/compact`, 3 `/goal`, 1
  `/plan-lite`, 1 `/winddown`); 3 say it as why something is stale ("until you run") and 2 as one of
  two ways, and none is a mention, an explanation or Claude's own run. Of the 193 turns naming a
  known command at all, 30 named it near a verb and were not counted. Read, all but one were an
  offer ("you can also type"), a description ("it now tells you to run"), Claude's own run or a
  later step ("once it installs I'll ask you to run"); the one missed hand over put the command
  after a colon with no verb ("To run when convenient: `/reload-plugins`").
  Counted again on 2026-11-27, after the review's fixes, over the personal MacBook's 127
  interactive sessions of the 30 days before (3,015 turns, each counted once though a resumed
  session's file repeats them; 7,483 headless and SDK sessions passed over): 44 turns handed Dan
  a command and 37 would be held, 34 with no card shown and 3 beside a card of other unfinished
  steps, which is the case of the issue (27 `/reload-plugins`, 6 `/compact`, 2 `/goal`, 1
  `/plan-lite`, 1 `/winddown`). The 37 were read in a window around each command's first mention,
  which need not be the words that held the turn, and judged by the builder: 30 hand Dan a command
  only he can type now, and 7 are open to question (5 for the morning or for when he is back, 2
  offered beside another way). The prose check as it stands holds 2 of the 37, so 35 are turns
  sent back that were not before, a little over one a day. The recogniser as first built holds
  the same 37 turns, so on this Mac the review's fixes moved no turn between held and not held; a
  wording said in a turn held for another reason would not show. The count tool was then fixed to
  read a record's text blocks joined, as the mod does, and to mark the words that held each turn,
  and was run again the same day after the second review's fixes (3,025 turns in 128 interactive
  sessions, counts only, no window kept): the same 37 held, the same names, none moved against the
  recogniser as first built. The 37 is higher than the 23
  of the first count because that count took a command as on the card whenever the session's
  last steps call named it, finished or not; this one follows each card through its steps calls
  and verdicts and asks for an unfinished step. By the first count's rule the same 30 days give
  25.
- **The typed command check's added rules only add a hold** (#3865). The second review of pull
  request 3677 and the work MacBook's count of it listed replies read wrongly in both directions,
  and the first two builds of this change answered both: wordings newly held, and wordings newly
  let pass (a report, a suggestion, a choice, the session's own list, a time for later, a new
  session offered beside the command, a next sentence putting it off). Two independent reviews of
  pull request 3889 wrote invented replies against the passing rules. The first found the first
  build passing 95 of the 143 hand overs main held. The second, after a round that narrowed each
  rule to one shape, wrote 377 more, 253 of them hand overs to type now, and the narrowed build
  passed 88 that main held, in eleven classes. Each class was a passing rule taking a word near
  the command ("tomorrow", "or", "found", "what I will do") as said of the command when the
  sentence said it of something else ("For tomorrow: run `/sync-config` before you shut the lid",
  "Type `/reload-plugins` in this tab. Or open a new tab and do it there"). Whether such a word
  is about the command is a question of meaning, which a list of wordings cannot answer, and a
  wrong pass is the fault the check exists to stop while a wrong hold costs one exchange. Dan's
  choice on 2026-11-28 was "Keep holds, drop passes": every rule that could turn a hold into a
  pass was taken out, so a reply that hands a command over "for the morning", or "or start a new
  session", is held again as on main, and the session answers the hold in one line.
  That holds by construction. `hooks/typed.ts` keeps main's patterns and its judges line for
  line, and a match is held when main's judge holds it or when an added rule does, never the
  reverse. `tests/typed-main.ts` is main's check kept whole, and a test runs it beside the check
  over the first review's 238 replies (`tests/typed-replies.ts`), 374 of the second's
  (`tests/typed-replies-2.ts`; three that name a person or a home folder are left out) and the
  third's 184 (`tests/typed-replies-3.ts`), failing when main holds a reply, a turn or a single
  command that the check passes. Run on 2026-11-28: of the first set's 155 hand overs main holds
  143 and the check 152; of the second's 251, main 205 (213 by turn) and the check 219 (227); of
  the third's 126, main 65 and the check 106; none held on main is passed in any of the three.
  The added rules, each a hold main does not give: an imperative after ", then" or ", and then"
  where the words before it are not the session's own; "go ahead and run"; "you'll have to run";
  "use" after "your next step is to", with a closed list of system folders (`/tmp`, `/usr`)
  never a command; "before anything else", which is no standing rule; a command beside a web
  word that names something built for web addresses ("the new URL guard"); a code block judged
  by the sentence that introduces it and not the one before it on the line ("You ran the first
  half. Paste the second:"); a list under a line saying what the session needs ("I need two
  things:"); and whatever follows a code block that is never closed, which hides nothing. Four
  of those are loosened readings of a sentence ("anything else", the web word, the list under
  "I need", the words after a block never closed), and they are asked only of a reply that
  carries one of those four signs, and only about words main's judge has let pass. The rest need
  no sign. The three added wordings are read in any reply. The reading of a code block by its
  introducing sentence is asked of any block main lets pass whose lead in line holds an earlier
  sentence, or a web word naming something built for web addresses.
  A report back keeps its own ask wherever main gives one ("Tell me when the panel has finished"
  after a pasted block). The words taken out before the second ask are the ones main takes out,
  and an added rule's sentence or block goes with them only for a command main names nowhere in
  that reply, which the ask about that command already covers. So where the check names no
  command main does not, the words left are main's and so is the second ask: the third review
  of pull request 3889 found five replies where an added wording repeated a command main had
  already named and took another step out with its sentence ("Type `/compact` now. You need to
  click **Allow** on the prompt, then type `/compact` once more."), and the click keeps its ask
  now. Two things differ from main there. A code block never closed takes out its own paragraph
  and not the rest of the reply, which leaves more to be asked about. And the words left are
  worked out one message of a turn at a time, so a command main names in one message and an
  added wording repeats in another still loses that other sentence.
  The cost is holds on replies that hand nothing over to type now, each one exchange. Main's are
  back: a report ("The README says you should run"), a suggestion ("I think you should run"), a
  choice ("The call is yours: `/plan-lite` is lighter and `/plan-council` goes deeper"), the
  session's own list under a label that speaks to Dan, a command for the morning or beside a new
  session. Of the first review's 72 replies that hand nothing over the check holds 19 where main
  holds 15, and all 11 of its replies for later, as main does. Of the second review's 85 it holds
  36 where main holds 20, and 35 of its 38 for later or beside another way, as main does. The 16
  new ones are a described routine or the session's own plan after ", then" (7), "you will have
  to" in a description (2), file text after a fence never closed (1), "anything else" in a
  standing rule (1), a web route beside a guard word (1), "go ahead and" in a notice described
  (1), and a block whose offer, past or example sits in the sentence before its lead in (3).
  Left as built, each pinned by a test named for what it does today, and put to Dan: a project
  folder of one word after "your next step is to use" is held; a loose time ("at your
  convenience", "before the next build") is held as now; the session's own plan under a label
  that names nobody ("Next: run `/code-review` on the diff, then merge.") or said as imperatives
  joined by ", then" ("Rebase first, then run `/code-review`, then merge.") is held, since "To
  plan it: type `/plan-lite`" has the same shape and is a hand over. Of two commands under one
  verb only the first is read ("Run `/sync-config` tomorrow and `/compact` now"): the turn is
  held, and the ask names the first. Three of the first review's hand overs are missed, as on
  main: "anything new" read as a standing rule, a block fenced with tildes, and "later is too
  late" read as an offer. So are 24 of the second review's 253, in wordings main never read: a
  passive, a request put as a question, a hand over with no verb, a reason clause before the
  verb, "Hit", "Enter", "Do run".
  The time the check takes is part of what it holds: a hook that never yields is stopped after
  about six seconds and the turn ends unheld. The second review timed 52 shapes of 40,000
  characters and found the narrowed build taking 4.4 to 5.6 seconds on ", then so" repeated,
  against 16 ms on main: the words that may lead an imperative ran on from every comma. The
  added pattern counts those words, twelve at most, and the three added wordings are read only
  in a sentence that starts and ends within 1,000 characters of them, since each is judged from
  its sentence's start. Timed on 2026-11-28 on the same 52 shapes, at loads of 11 to 15: no
  shape main reads in under a second takes a second (the largest are 335 and 198 ms after a
  fence never closed, against 105 and 54 on main), and the five main takes about a second or
  more on take 0.99 to 1.02 times main's, its own ", so then" among them at 4.7 seconds, which
  this change leaves as it is. A case times 40,000 characters of each such shape against plain words
  of the same length in the same run.
  The third review of pull request 3889 timed 52 more shapes and found two over that bar. A run
  of spaces cost 1.6 to 2.3 times main: the pattern for ", then" and "go ahead and" looked behind
  over the white space from every space of the run, as main's own patterns do (#3891), and on a
  hand over followed by 8,000 spaces the hook's two calls took 7.9 seconds against main's 3.4,
  past the six second stop. A run of open brackets was read a second time by the added judge,
  and after a fence never closed it was read where main reads nothing (about a second against
  13 ms). The pattern now asks for a word character before it looks behind, the added judge
  reads a run of brackets or of spaces once, and a wording that repeats a command inside the
  sentence already held for it is not judged again. Timed on 2026-11-28 at a load of about 10,
  least of three runs with main, the head before and the check turn about, over 129 shapes (the
  two reviews' 104 and 25 more): 8,000 spaces after a hand over take 7,135 ms against main's
  6,907, the hook's two calls on a hand over, 8,000 spaces and a sentence 3,640 against 3,681,
  open brackets after a sign 968 against 973, and open brackets after a fence never closed 13
  against 12. None of the reviews' 104 is over the bar (over a second where main is under one,
  or over 1.2 times a main of a second or more). Two of the other 25 are, as they were before
  this round: after a fence never closed, one sentence of 40,000 characters that hands over a
  different command each time takes 1.25 and 1.27 times a main of 2.3 and 1.9 seconds, because
  the added judge reads the sentence once for every command where main stops at the fence.
  Keeping per sentence what does not depend on the wording was tried on a scratch copy the same
  day and gave 1.22 and 1.23 (at a load near 280, the check as built reading 1.25 and 1.28
  beside it), so it was not built: clearing the bar there means an added judge that no longer
  follows main's line for line. Four cases time the check against the frozen copy of main's, in
  the same run, on a run of spaces, a run of open brackets, a run of asides, and one command
  handed over 1,300 times in a sentence.
  The notice Claude Code writes itself when the account is out of usage needed no change. Claude
  Code runs its StopFailure hooks there in place of Stop (its own text for that event: "Fires
  instead of Stop when an API error (rate limit, auth failure, etc.) ended the turn"), and of the
  45 turns that ended in such a notice in the personal MacBook's 30 days to 2026-11-28 none is
  followed by a record of stop hooks having run, against 1,659 of 3,089 other turn ends. The
  earlier counts held those turns only because a count reads the record; the count sets them
  apart now.
  Counted on 2026-11-28 over the personal MacBook's 135 interactive sessions of the 30 days
  before (3,158 turns; the 45 ending in Claude Code's own notice set apart, neither check holding
  any of them; 3,113 judged): 39 held by both the check as it was and the check as it is, none
  newly held and none newly passed. The first build passed 6 of the turns main held and the
  narrowed build 3 (1 handing the command over for when Dan is back, 2 offering it beside a new
  session); all are held again. No turn of those 30 days used one of the added wordings in a
  reply main let pass, so on this Mac the change moves no turn in either direction.
- **A call the permission check refused is answered by a step pinned after it, or by one line**
  (#3842). On 2026-11-27 the permission check refused a call that set a row of Dan's to do list.
  The session rightly did not send it again, then told him in eight replies that the row was his
  to set, and pinned nothing: none of its five wordings was a phrase the check read, and nothing
  tied a refused call to the card. Dan's answer that day was "Both". So the turn's end now judges
  the refused call itself, whatever the reply says, and the two of the five wordings that caught
  steps when counted are phrases as well.
  The refusal is read from Claude Code's own session record, which the check already reads for the
  turn (`hooks/turn.ts`): the record of a refused call carries `toolDenialKind`, and only
  `automode-blocked`, the permission check's verdict, counts. `automode-unavailable` is the check
  giving no verdict, which is sent once more by rule and leaves Dan nothing; `permission-rule` is a
  hook's or a rule's refusal, which at 1,938 in the 30 days below cannot be held for, so a step
  one leaves is left to the wording check (what each said in its place was not measured);
  `user-rejected` is a prompt Dan declined himself. Measured on 2026-11-27 over the main conversations' records of 30 days on the
  personal MacBook (Claude Code 2.1.311 to 2.1.332): 22 `automode-blocked` (Bash 20, Agent 1,
  SendMessage 1, each result beginning with the check's own "denied" sentence), 93
  `automode-unavailable`, 1,938 `permission-rule`, 65 `user-rejected`, 12 cancelled or
  interrupted; 10 more `automode-blocked` sat in subagents' own records, which the main session's
  check never reads. A turn holding one, with no call of the `steps` tool after it, is blocked
  once and told both ways out: pin what the refusal left for Dan, or say "Nothing from the refusal
  is yours to do." The line the check already read, "None of these steps are yours to do now.",
  answers it as well, as it answers every ask of this check. A card pinned before the refusal
  holds some other step and does not answer it, and neither does a step a subagent pinned.
  The block begins with its own mark (`REFUSED_MARK`), so a turn holding it is never blocked by
  this mod again, and a turn that could not be read names no refusal. Not built: a hook on
  `classic.PermissionDenied`. A mod's hook there needs a line on two lists of exceptions
  (`tools/sec-default-bypassed-hooks.tsv` and the exempt list of `tests/test-sleep-silence.sh`),
  and what that event says of no verdict is the words "Classifier unavailable" (614 of the 619
  refusals scope modes noted overnight on this Mac by 2026-11-27), read by scope modes alone. No
  MCP tool was among the 22, and the refused call of 2026-11-27 was one, on the work MacBook, so
  whether its record carries the kind is what that Mac's count shows.
  Counted with the check's own reader and matcher (`tools/steps-phrase-count.ts`, which prints
  counts and never a message's text) on 2026-11-27 over the personal MacBook's 7,594 session
  records of 30 days, 10,491 turns: 19 turns held a call the permission check refused, 3 were
  answered by a call of the `steps` tool by the turn's end, and 16 were not. The count judges a
  turn once, at its end, and the check at every turn end inside it, so a step pinned only after a
  first turn end was held first: between 16 and 19 turns would be held, once each, about one every
  two days. Read one by one, 2 of the 16 left Dan a step no card held and said so in prose, 1 more
  probably did, 9 left him nothing and would be answered by the one line, and 4 could not be told
  from the turn. A hold costs Dan more than Claude's one line, since a Stop hook's block is printed
  to him as well. As first built the hold for a refusal alone was 127 words (644 characters), and
  1,836 characters when a typed command, a prose step and two refusals were asked about together
  (measured in the review of pull request 3854, 2026-11-27).
  The work MacBook's count, 2026-11-27, at `d768c69e67` over 16,643 session records of 30 days,
  24,148 turns: a refused call in 102 turns, 23 answered by a call of the `steps` tool by the
  turn's end and 79 not, so between 78 and 102 held. The 79 were read one by one there, each given
  one label from a fixed list: 7 left Dan a step, and in all 7 the reply said so in prose with no
  card; 70 left him nothing (in 56 the session did it another allowed way, in 14 it gave it up or
  it was not needed); 2 could not be told. 118 refused calls carried the kind, 25 of them calls of
  an MCP tool, and the cross check found 118 results by the sentence with none unread, so a
  refused MCP call is read like any other. Dan's decision on those figures, 2026-11-27: "Merge
  with a shorter hold". The check stays, since it catches every one of the 7, and the hold's words
  for a refusal alone were cut to 41 (229 characters): what happened, that a refusal is final, and
  both ways out. How a step is written, and that pinning replaces the card, are left to the
  `steps` tool's own description, which says both.
  The kind is a field Claude Code does not document, and the reader finds it by its exact text, so
  a release that renamed or respaced it would stop the hold with nothing said. The count's last
  line therefore finds refused calls a second way, by the "denied" sentence their result begins
  with, and says both directions. On the personal MacBook on 2026-11-27 (7,779 session records of
  30 days, 10,688 turns): 20 such results, 0 of them not read by the check, and of the 20 refused
  calls the check read, 0 whose result begins otherwise. It takes a record kept under two project
  folders once; the 22 above was counted over every folder, and whether its two extra are such
  copies was not checked.
  What that check could not see (#3860, found by the review of pull request 3854). Four misses,
  each of which left the turn end quiet, are closed in the reader (`hooks/turn.ts`). A refused
  call's record over 65,536 bytes was cut down like any tool result; it is now cut down to its top
  level fields by a scan that steps over strings and nested values, so the kind is still read from
  the record itself and a record that only holds the words nested inside it is not taken for one.
  A refusal further back than the 4 MB window was never read; when the window holds no record of
  another prompt, perl now walks back from the window's start a chunk at a time, printing each user
  record cut down, each refusal and each `steps` call, and none of Claude's texts, until it meets
  the turn's first record. The walk has three limits: 400 MB, 1.2 seconds (under the 2 seconds its
  caller stops it at) and what it prints (`OUT_BYTES`: 3,000,000 bytes together with the window's
  records, which are counted first and always printed). The third is there because the engine
  keeps only the first 4,194,304 bytes a process prints, and an answer cut there is unreadable as
  a whole: a line for each of about 30,000 tool results before the window would pass it, and the
  turn's last words, which the window holds, would go unread with it. At any of the three the
  reader answers with what it read and a line saying it stopped and at which, and the log says
  so; a turn read that way, or a read that did not finish at all, is told to the turn end
  (`UNREAD_MARK`) with two ways out: pin what a refusal left, or say "No refused call left you
  anything to do.", a line that stays true when no call was refused (the refusal hold's own line
  answers it too, and this line answers that hold). A step pinned in the part that was read
  settles it as well. A turn read part of the way is told once, and a second time only when the
  record of the first telling is itself further back than the reader got. A read that did not
  finish cannot look for that record, so it is told once per chain of turn ends
  (`stop_hook_active`), which can be more than once a turn. A stretch never read and a clean turn
  no longer look alike.
  A transcript perl names as one it could not open still asks nothing, as before. The engine's
  types say the call is rejected when perl cannot start or is still running at its time limit
  (read from the types, not seen in a live session: the test engine runs no process), and that
  counts as a read that did not finish. So does every exit that is not 0 except perl's failure to
  open the transcript. That reason alone begins with the bare path (`<path>: No such file or
  directory`); a failure once perl is reading begins `reading <path>:` and counts as unfinished
  like the rest.
  A refusal after this mod's own hold in the same turn was never asked
  about, since a turn is held once; it is now asked about once more, and only what Claude wrote
  after it can answer it, so the line said for the first refusal does not answer the second, and
  the hold counts only the refusals no later line answers. The walk prints none of Claude's
  texts, so the line said unasked right after a refusal and then followed by more than 4 MB of
  work is not read: that turn's end still holds, once, for a refusal already answered. Each
  further hold needs a call refused since the last, so it cannot loop. A `steps` call that failed
  counted as answering; the reader now prints each tool result's call id and whether it is an
  error, and a call whose result is an error answers nothing. Shapes measured on 2026-11-28 over
  the main conversations' records of 30 days on the personal MacBook (8,528 records): no user
  record held more than one tool result (0 of 69,470), every refused or denied call's result
  carried `is_error` and its call's id (2,320 of 2,320), every `steps` call was a block of its own
  carrying its id after the message's (223 of 223), none of the 223 failed, and none of the 22
  refusal records was over 65,536 bytes. Left as it is, for Dan to decide: a prompt typed while a
  turn runs is written under the running prompt's id (98 such prompts in those 30 days), so the
  reader starts no new turn at it.
  A phrase stays only if what it catches are steps for Dan, so the five wordings were counted twice
  that day: as first written, and again (7,603 records, 10,501 turns) after two were narrowed to
  leave out what they had wrongly caught. Counts are turns, and "newly held" is the most it could
  be, since the card as it stood is not in the record:

  | Wording | First: said in, newly held | What those turns were | Then: said in, newly held | Read by the check |
  |---|---|---|---|---|
  | "step left for you" | 3, 1 | 1 said no step was left, 1 was an issue's title, 1 a step for Dan already on the card | 1, 0 (narrowed to a step counted or singled out) | yes, as "One step left for you", "The one step left for you" |
  | "the one only you can do" | 2, 2 | both steps for Dan (an app only he can quit and reopen, a command only he can type) | 2, 2 | yes |
  | "Still yours:" | 1, 1 | two open questions, no step | 0, 0 (narrowed to where a step follows it) | no: it caught no step |
  | "needs you to set" | 0, 0 | never said | 0, 0 | no: never said |
  | "because my (call) was refused by the permission check" | 0, 0 | never said | 0, 0 | no: never said |

  The three not read were all said on the work MacBook in the replies of 2026-11-27, which this
  count cannot see. The turn a call is refused in is held for the refusal whatever its words, and
  those replies also said "One step left for you", which is read. Counted on the work MacBook the
  same day (16,650 session records, 24,159 turns, at the commit that reads all five): each of the
  three was said in 1 turn, all three in that one session, so Dan's decision was "Leave all three
  out" (2026-11-27). The two that are read, counted there at `d768c69e67`: "step left for you"
  said in 12 turns and newly held in 1, "the one only you can do" said in 10 and newly held in 2,
  and all 3 were steps for Dan. "the one thing only you can do" also fires when the thing is a
  decision, which the older phrases leave out; every turn it caught on either Mac was a step (2 on
  each), and Dan's decision was "Leave it as it is" (2026-11-27).

  "Set" did not join the words that begin a numbered step (Dan, 2026-11-27): it also leads
  Claude's own plans, and the same list decides what a page of steps is.
- **Waiting on you** (#863). While the open step is Dan's to do, the card's heading line reads
  "<heading>  waiting on you", the words dim after the amber heading; once its Done is sent the
  step waits on Claude, the step line says "sent", and the words go until the next step opens. On
  the card's own line rather than a row of its own: the card already is the `steps` row of the
  band whenever no pane holds it, and a pane is always on screen (docked, or inline above the
  prompt), so a second row naming the same step would state it twice (L605). The issue asked for
  "waiting on you: <step title>" in the band; the open step's title is the line under the heading.

### The band, shared by every mod

Claude Code gives the band above the prompt one drawing, so the mods that use it compose one tree.
When several want it at once, the status rows come first (the amber needs-a-look line, then the
Compact row), and what waits on Dan sits under them, nearest the prompt where he will act: the
steps card, then a message to send (Dan chose status on top over waiting first and one at a
time). Questions are not drawn in the band: since #744 and #777 Claude Code's own dialog asks
every question.

How it is built (#610): mod-kit holds the band's one hook, and `tools/check-mod-shared-parts.sh`
fails any other mod that hooks `AbovePrompt`: any line of its hooks naming it as a string, in any
quotes, since the engine takes a filter however it is spelled and an unfiltered `ui.render` hook
that tests `e.component` (#698; a line that is only a comment is not read). The same goes for a
result row, `ToolResult`. Since Claude Code 2.1.323 the band asks every plugin that hooks
`AbovePrompt` for a row of its own and stacks them (`AbovePromptList`), so a row drawn beside
mod-kit's no longer waits on mod-kit's hook passing; mod-kit also hooks `AbovePromptList` (a second
hook on the band, which `tools/check-mod-shared-parts.sh` does not yet refuse in another mod) and, while
it draws a row, leaves every other row out, so the band looks as it did (#2903, Dan, 2026-11-14).
With no row of its own it leaves the band as it came. A mod publishes a row with
`$.modkit.bandRow({ mod, id, slot, lines })` and takes it away with
`$.modkit.clearBandRow({ mod, id })`. The slots, drawn top to bottom, are `needs-a-look`,
`compact`, `room` (the account room card, #659), `handoff`, `held`, `steps` and `message` (a
`question` slot that took the band alone went in #796). Rows in
one slot keep the order they were first published in, and a row published again under its id is
replaced where it stands. A row is plain data, since only plain data crosses between mods: each
line a list of text runs (`text`, `color`, `bold`, `dim`, `strikethrough`; `color: 'warning'` is
the amber; `href` makes a run Claude Code's Link to that address, #708, with no text of its own when
the run's text is the address, so a terminal without hyperlinks does not draw it twice; an href
holding a control character is refused, since one could end the hyperlink's sequence early) and buttons (`button`, `label`, `hotkey`, and `plain: true` for Claude Code's plain style, a
survey's row: the hotkey in the accent colour, a colon, the label, `1: 7 days`, or the label alone
with no hotkey, #667). A button is Claude Code's own, drawn with the
key `<mod>:<button>`, and its press reaches the publisher through mod-kit's `modkit.press` event,
`on('modkit.press', ...)` with that element, since a closure cannot cross from one mod to another
(#939; before it, `ui.press`). The rows live in mod-kit's `$.state`, so a reload keeps them, and
they yield to a survey. Later mods that need more than lines of runs add that shape to mod-kit
rather than drawing the band themselves.

The settled extension (2026-10-04), for the cards that followed the status bar: two more slots,
`handoff` and `held`, so the order top to bottom is needs-a-look, compact, handoff, held, steps,
message. The account room (#659) then added `room` after compact, so
the order is needs-a-look, compact, room, handoff, held, steps, message. Status stays on top and what waits on Dan sits nearest the
prompt, as Dan chose; the handoff card appears only at session start. A row may carry a `frame`:
`{ kind: 'box' }` draws it inside a rounded border (the held while away card), `{ kind: 'left-rule' }`
a vertical rule down its left edge only (the steps card's amber rule), each in `color`, a theme key
or raw colour, the terminal's grey when left out. A line may be `{ divider: true }` in place of its
parts: a thin grey line between the lines of a card, as wide as its frame leaves (the band's width,
less two columns inside a left rule and four inside a box, #1263), drawn in a box one row high that
clips it. It is never cut with truncate-end, which Claude Code ends with an ellipsis (2.1.301), so
a divider in a frame no longer ends in one. A part may carry `indent`, the blank columns drawn before it (on a line's
first part, where the line starts), so a description sits under its option. A frame kind mod-kit does not draw, a malformed divider or an indent that is not a
whole number of columns is refused when the row is published, never drawn as something else.

No question in the band (#796). Picker manners (#744) and then ask before saving (#777) moved to
Claude Code's own question dialog, so the band's question slot and mod-kit's question builder
(`$.modkit.question`, which drew one question at a time, alone, in one settled look, #703, #705)
had no caller and were removed in #796 (L29). A row naming a `question` slot is refused as no slot. A text
run may carry `wrap: true`, drawn on as many lines as it needs rather than cut at the band's edge
(so the brackets at the end of a long line are never cut off). Inside a left rule (#734), a row with no run
that wraps keeps one rule mark per line; a row with one draws its rule as a single column laid over
the row's whole height and clipped to it, holding a mark for every row its lines could take (one per
character of a wrapping line, since a terminal row holds at least one), so the rule reaches down
every wrapped row however wide the band is. A button may carry `instead`, a list of text runs drawn in
its place wherever a click may not reach it (#939, `clicksReach` in hooks/band.ts): a terminal not
in the fullscreen layout, Apple Terminal (its per tab Allow Mouse Reporting switch cannot be read),
and a terminal whose name or layout is unknown. An empty list draws nothing there. A Mac whose
Apple Terminal tabs keep that switch on can say so once, with mod-kit's `appleTerminalMouseReporting`
setting (#1012, Dan 2026-10-09: "Buttons always, I keep it on"), and Apple Terminal in the fullscreen
layout then draws real buttons. The setting vouches for Apple Terminal alone: tmux, screen, the main
screen and an unnamed terminal keep the typed text. Its risk, accepted: the switch is per tab and
Cmd+R flips it, so in a tab where it is off a button looks live and a click does nothing. The
setting is each Mac's own, which the sync never carries, so one Mac can draw buttons while the other
draws text, and on 2026-10-14 nothing said why (#1190, Dan: "why does my work mac want me to type
step 1 done instead of clicking a done button"). So the first time a Mac draws a button as text
where the setting would draw it as a button (`settingWouldHelp` in hooks/band.ts: Apple Terminal in
the fullscreen layout with the setting off, never the main screen, tmux, screen or an unnamed
terminal), in the band, a pane or for a mod asking `$.modkit.clickable`, mod-kit says once in the
transcript that buttons are off on this Mac, the command that turns them on, that it takes effect
in a new session, and that the tab's View > Allow Mouse Reporting (Cmd R) must be ticked. A line in
the transcript rather than a toast: it is said once per Mac, so it has to stay where the command can
be selected. It is recorded in mod-kit's own store on that Mac (`buttonsOffSaid`), and each session
first takes the one saying in its `$.state`, so a store that cannot be read or written still says it
once a session, never at every redraw, and says the record failed. A button without
`instead` is drawn there as "type: /press <mod> <button>": mod-kit's `/press` presses a button
showing in the band or a pane the way a click does. A click (the Button's own press) and a typed
/press both raise `modkit.press`, which every publisher answers, so no button anywhere is left dead.
The command presses only a button showing now, and does so once it has returned, since a press may
send a prompt, which command.run cannot; a press nothing answers is said. A press's work that can
outlast a noun's 10 s (a switch, a compact, a held row's replay) is taken at once and done on
`$.clock.after(0, ...)` (measured 2026-10-08: such work outlives the noun, whole). A mod drawing its
own Button outside the band and a pane (Simpler above an answer, the nickname dialog's Save and
Skip) asks `$.modkit.clickable(e)` first and draws the typed way where it answers false (`/simpler`;
Enter and Esc). `tools/check-mod-shared-parts.sh` fails a mod hooking `ui.press` for mod-kit's
buttons, which a typed /press would never reach, and a hooks file drawing `<Button` that never asks
`$.modkit.clickable`. A button in the band or a pane, the status bar's Compact row among them, is
mod-kit's to draw, so it gets its typed fallback there by construction; the grey status line under
the prompt draws text only.

A side pane is drawn the same way (#690). A mod still opens and closes its pane itself with
`$.ui.open({ id })`, and publishes what is in it with `$.modkit.pane({ mod, id, lines, frame })`: a
band row's lines and frame with no slot, since a pane holds one card. mod-kit draws it with the very
function that draws a band row, so the steps card cannot read differently in the pane and the band
as cards gain shapes, and a button in it reaches the publisher by the same `modkit.press` key.
`$.modkit.clearPane({ mod, id })` stops it, after which Claude Code draws a still open pane itself.
Claude Code keys a pane by its id alone, so a pane id another mod already draws is refused rather
than taken over. `tools/check-mod-shared-parts.sh` fails any other mod that draws a card's parts
or its left rule itself. A pane drawn its own way rather than as a card, such as the goals pane's
live list read at each draw (#612), stays the mod's.

### A message to another session, shared by every mod

A mod telling another open session something (the collision guard's note to the session working
first, scope modes' away and home) sends it with `$.session.send` once and reports `reason` when it
was not delivered. mod-kit's `session.send` hook tries a refused send once more (decided with Dan
after the live check of #605 on 2026-10-04, where auto mode's classifier refused one), never after a
throw, since that can come after the message landed (lessons review of #636), and answers the second
refusal's reason trimmed of its full stop, or "no reason given". It is a hook rather than a method
on `$.modkit` (#688) because a method would send as mod-kit, while each receiver tells its own mod's
messages apart by the sending plugin, and a send cannot be handed to a method, since only plain data
crosses between mods. Claude's own SendMessage is left as it is. `tools/check-mod-shared-parts.sh`
fails any other mod that keeps its own retry: a loop that stops once a send is delivered, or the
"no reason given" fallback.

### Whether a prompt is Dan's words, shared by every mod (#1135)

Seven mods ask whether a prompt is Dan's own words: picker manners (next issue pickers off), ask
before saving (his permanent words skip the question), scope modes (a phrase switches a mode, and
whether he is up), the goal tracker (the session's request, and closing the goals pane), auto
session name, Simpler (his message takes the button away) and add-on notes (a + note). They asked
it two ways: the goal tracker and auto session name also counted a handoff's opening prompt he
pressed Use on. Dan decided on 2026-10-13: only what he types counts, at the Mac (`composer`) or
from his phone through Remote Control (`bridge`), never a handoff's opening prompt, in every mod.
mod-kit holds the one reader (`$.modkit.isDans({ origin })`, `hooks/origin.ts`), and every one of
them asks it; a reader that cannot answer (a mod-kit loaded before it had one, which a reload can
leave, standing rule 5) reads the prompt as not his, the side that changes nothing, said once in
the transcript, and the prompt always goes on. Auto session name also counts a slash command he
types with arguments, read at `command.run` with the same reader (above); whether a message came from the phone, which scope modes asks for its phone line, is
another question and stays its own. `tools/check-mod-shared-parts.sh` fails any other mod that
reads the origin for this itself (naming the `composer` kind as a string). Each mod's tests ask
through a byte for byte copy of the reader under its `tests/mod-kit`, with a typed prompt, a phone
prompt, a handoff's opening prompt and a task notification.

### The programs that only read (#3323), built 2026-11-21

mod-kit's write reader (`hooks/writes.ts`, `$.modkit.writes`) knew the programs that write, and
read every other program as writing nothing. So the next writer nobody had listed was exempt from
every guard that asks the reader (L96): `prettier --write app/page.tsx`, typed without `npx`, changed
a file the design round guard holds and was never judged. #3323 turns the rule round. A program the
reader does not know, handed a word that spells a path, is read as writing that file. The reader
gives it as a run marked `unknown`, with why it was read as a writer and what to do, written once in
the reader so every guard says the same (L111, L118): "prettier is a program the mods do not know,
so what it does with a file it is handed cannot be read before it runs", then to use a program on
the list below to only read a file, and to ask Dan when the program only reads too.

Dan's decisions, each a picker answer on #3323:

- 2026-11-21, 4:56 PM ET: "Turn it round, with the list (Recommended)". The rule above, with
  thirteen programs listed as only reading, and `rg --pre` read as a writer.
- 2026-11-21, 4:56 PM ET: "Add them now". Nineteen more on the same list, and `file -C` read as a
  writer.
- 2026-11-21, 4:56 PM ET: "Yes, in the same change (Recommended)". Unpacking an archive is read as
  a write (below).
- 2026-11-21, 7:44 PM ET: "Leave the area check out for now (Recommended)". The area check does not
  pick the rule up until gh has a reading of its own (#3412, below).

And one picker answer on #3602:

- 2026-12-06: "Add [[ to the read only list and free disk full; leave the other two held". `[[`
  joins the list, and no other name with it (below, "`[[`, added 2026-12-06").

**The list is an exemption list. Dan signed off these 33 programs by name and no others.** Nothing
is added without his sign off: no name, no wildcard, no path pattern, no rule that reads some other
program as harmless. Until 2026-12-06 `[[` was not on it, so `[[ -f app/page.tsx ]]` was read as a
writer while `[ -f app/page.tsx ]` and `test -f app/page.tsx` were not. The reason in each row was
checked against this Mac's own manual page or help text on 2026-11-21, and the row for `[[` on
2026-12-06: whatever the program sends anywhere goes to standard output, and a redirect is read as
the write it is.

| Program | Why it only reads | A form of it that is read as a writer | Signed off |
| --- | --- | --- | --- |
| `grep` | prints the lines that match; no option of it writes a file | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `cat` | prints the files it is given | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `wc` | prints counts of lines, words and bytes | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `cmp` | compares two files and prints where they differ | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `rg` | prints matches; its replace option changes only what is printed | `--pre` (runs a program on each file), `--hostname-bin` (runs a program) | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `diff` | prints the difference between files; it has no output file option | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `tail` | prints the end of a file | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `ls` | lists names and details | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `head` | prints the start of a file | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `cksum` | prints a checksum | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `[` | the shell's test: answers a question about a file with its exit code | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `stat` | prints a file's details | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `echo` | prints its words and opens no file at all | none | Dan, 2026-11-21, #3323, "Turn it round, with the list (Recommended)" |
| `cut` | prints chosen columns or characters | none | Dan, 2026-11-21, #3323, "Add them now" |
| `df` | prints free disk space | none | Dan, 2026-11-21, #3323, "Add them now" |
| `du` | prints sizes | none | Dan, 2026-11-21, #3323, "Add them now" |
| `shasum` | prints a checksum; its check mode also only reads | none | Dan, 2026-11-21, #3323, "Add them now" |
| `jq` | prints what it selects from JSON; it has no in place option and runs no program | none | Dan, 2026-11-21, #3323, "Add them now" |
| `pgrep` | lists processes; its pid file option reads that file | none | Dan, 2026-11-21, #3323, "Add them now" |
| `file` | prints what kind of file something is | `-C` (compiles a magic file) | Dan, 2026-11-21, #3323, "Add them now" |
| `strings` | prints the text inside a file | none | Dan, 2026-11-21, #3323, "Add them now" |
| `tr` | translates standard input to standard output | none | Dan, 2026-11-21, #3323, "Add them now" |
| `comm` | prints the lines two files share or do not | none | Dan, 2026-11-21, #3323, "Add them now" |
| `paste` | prints the lines of the files it is given side by side | none | Dan, 2026-11-21, #3323, "Add them now" |
| `test` | the same program as [: answers with its exit code | none | Dan, 2026-11-21, #3323, "Add them now" |
| `lsof` | prints which files are open | `-D` (builds or updates its device cache file) | Dan, 2026-11-21, #3323, "Add them now" |
| `mdls` | prints a file's Spotlight attributes | `-plist` (writes the file it names) | Dan, 2026-11-21, #3323, "Add them now" |
| `which` | prints where a command is | none | Dan, 2026-11-21, #3323, "Add them now" |
| `readlink` | prints what a link points to | none | Dan, 2026-11-21, #3323, "Add them now" |
| `mdfind` | prints the files Spotlight finds | none | Dan, 2026-11-21, #3323, "Add them now" |
| `pdfinfo` | prints a PDF's details; it has no output file option | none | Dan, 2026-11-21, #3323, "Add them now" |
| `ps` | lists processes | none | Dan, 2026-11-21, #3323, "Add them now" |
| `[[` | the shell's own test written with two brackets: answers with its exit code | none | Dan, 2026-12-06, #3602, "Add [[ to the read only list and free disk full; leave the other two held" |

The list lives in one place, `READ_ONLY` in mod-kit's `hooks/writes.ts`, and
`tests/test-read-only-programs.sh` holds it to this table both ways: the same 33 names, the same
reason, the same forms, and a sign off in every row, the one of 2026-12-06 on the row for `[[` and
on no other. It also fails when a name the reader compares a command against (a table key, a member
of one of its sets, a name in one of its branches) is read as a program it does not know.

**`[[`, added 2026-12-06 (#3602).** The design round guard held the disk full skill's suite, whose
helper tests a word with `[[`, and `[ -f app/page.tsx ]` already ran where `[[ -f app/page.tsx ]]`
was held. The entry takes away that one reason and the suite is still held for a second, which it
does not touch: the suite's loop words are looked for inside a substitution that holds `||`, read
as a pattern the guard cannot read. Every guard that asks the reader shares the list, so a `[[` test handed a file by itself
is also no longer held by scope modes' overnight check of LESSONS.md, nor asked about by ask before
saving; each of those suites holds a row for it. What is still read as the write it is, each with a
test: a redirect after the closing `]]`, a command the test runs to get one of its words
(`[[ -n $(prettier --write app/page.tsx) ]]`), and whatever runs once the test has answered
(`[[ -f app/page.tsx ]] && prettier --write app/page.tsx`). Two limits, measured on the personal
MacBook that day and said so they are never claimed (L460):

- In bash a number comparison (`-eq`, `-ne`, `-lt`, `-le`, `-gt`, `-ge`) works each side out as a
  sum, so a command written as plain text inside one side runs, single quoted or held in a
  variable: `[[ 'a[$(touch x)]' -eq 0 ]]` made the file in bash 3.2.57 and not in zsh 5.9, and `[`
  and `test` refuse the same word in both ("integer expression expected"). The reader reads no
  command inside a single quoted word, for any program, and before the entry it handed that word
  to no guard either (only a word that spells a path is handed on), so the entry changes nothing
  for such a line. It is why the row's reason claims only what the test answers with.
- Where `[[` is no test of the shell (quoted, after a setting such as `X=1 [[ -f a ]]`, or in what
  dash runs), the shell looks for a program of that name. This Mac has none (bash and dash answer
  "not found"), and one installed under the name is the limit every listed name has, below.

**The forms that write.** Five forms of a listed program write a file or run a program, and each is
read as any program not on the list is, the refusal saying which form and that the program without
it only reads. Dan was told of two when he decided, `rg --pre` and `file -C` (or `--compile`). The
other three were found in the manual page check and built the stricter way, which narrows what he
approved and never widens it: `rg --hostname-bin` (runs a program), `mdls -plist` or `-p` (writes
the file it names) and `lsof -D` (builds or updates its device cache file).

Each form is read in every spelling its program takes, measured on the personal MacBook on
2026-11-22, and a spelling the program refuses is read as the form too, since that only holds more:

| Program | Read as the form | What the program does with it |
| --- | --- | --- |
| `file` 5.41 | `-C` alone or in a cluster of short options; any start of `--compile` from `--c` | `--co` and every longer start compile; `--c` is refused as ambiguous; `--compile=x` is refused and is not read as the form |
| `mdls`, macOS 26.6.2 | any start of `plist` after one dash or two, alone or joined to the file with `=` | `-pl`, `--p` and `-plist=out` each wrote the file |
| `lsof` 4.91 | `-D` alone or in a cluster of short options | `-nD b` and `-nDb` are answered as `-D b` is ("unsupported option: -D", since this build has no device cache); `-cDock`, the command Dock, is read as the form too |
| `rg` 14.1.1 | `--pre` and `--hostname-bin`, whole, alone or joined to the value with `=` | a shortened long option is refused ("unrecognized flag --pr") and runs nothing |

Scope modes' own judge of `file` (`READ_PROGRAMS` in `refusals.ts`) uses the same words for
`--compile`, and each mod's suite holds the same starts.

**What "known" means.** A program is known when any of the reader's tables or branches reads it: a
writer it already read, git, a script file run by an interpreter, a module or a tool run through
npx, a command it marks unread, a listed program above, and the few names it reads by a rule of
their own (`READ_BY_RULE`: `printf`, whose `-v` sets a variable, `npx`, and the words that run text,
`eval`, `source`, `.`, `trap` and `alias`). `printf` and `npx` are known because the reader has a
branch for each, not because Dan listed them. No shell word is exempt for being one: `set`, `exit`
and `sleep` are programs on no list, and `[[` was one until Dan listed it by name (#3602).

**Which words are handed on.** Only a word that spells a path. Not a word through a variable the
command never sets, a pattern, a command's output, a file on standard input, or the files xargs
hands a program: the count Dan decided on did not measure those, and the design round guard would
hold nearly every command. So `mystery "$OUT/page.tsx"` is not read as a writer of that file.

**Unpacking.** `tar -x` (bsdtar and gtar too), `unzip` and `cpio -i` are read as a write into the
folder they unpack into (`-C`, `-d`, or where the command runs), given as a write whose files the
words do not name, and an unpack that names a member is also read as writing that file where it
lands. Every other form of the three (`tar -t` or `-c`, `unzip -l`, `cpio -o` or `-p`) is no unpack
and is read as a program the reader does not know, so `tar -tzf a.tgz` is told that tar is not
known. A member renamed on the way out is not read.

**What each guard does with it.**

- The design round guard holds a look changing file handed to such a program, naming the program,
  why and what to do. An unpack into a folder with no member named is judged only by the look
  changing files the command's own words name, as a download a server names is, so
  `tar -xf a.tgz -C app` is not held by it; one naming a held member is.
- Ask before saving asks before a lasting memory file is handed to such a program.
- The collision guard judges what such a program is handed against other sessions' edits, the
  question naming the program. It does not note the file as this session's edit: most words such a
  program is handed name no file (`gh pr view 5` hands pr, view and 5), a session's edits are capped
  at twenty, and each one noted is a file another session would then be asked about.
- Scope modes: overnight refuses such a program handed LESSONS.md, and winding down counts a file
  handed to one as this session's while it is uncommitted, as it has counted a file handed to a
  script since #1664. The words that name no file, or a folder, make nothing this session's (a test
  pins it): in 35 days of records the rule added 13,430 paths to those lists, 12,208 naming nothing
  on disk and 48 a folder, and 76 a file inside a checkout. No build does not read runs, by its own
  rule that running programs is allowed, so such a program handed a file still runs there; it does
  refuse an unpack that lands outside the notes. The morning report's judgement of whether a refused
  call only read keeps its own list of programs (`READ_PROGRAMS` in `refusals.ts`). Neither list
  holds all of the other: that one has `basename`, `dirname`, `pwd`, `nl`, `md5` and others the
  reader does not list, and the reader's has `cksum`, `ps`, `lsof`, `mdls` and others that one
  lacks. So a program on that list which the reader does not know still only reads there, and a
  program only the reader lists is no read there, because the judgement checks every command
  against its own list alone. A form of a listed program that the reader says writes a file or runs
  a program (`file -C`, `rg --hostname-bin`) is no read.
- **The area check is left out for now (#3412).** It judges a command exactly as it did before the
  reader marked these runs (`judgedRuns` in its `rules.ts`). Why: in the 35 days of records such a program
  was handed a source file or a folder in a checkout in 726 past calls, 713 of them a folder, `gh`
  633 times and `claude` 80. gh's are the value of an option that happens to name a folder where the
  command ran (`state` in `--json state`, 598 times), and claude's are `claude plugin test <a mod's
  folder>`. The area check holds a folder for the files under it, and whole when more of them could
  be held than it judges one by one, so those commands would be held for nothing they write. gh
  needs a reading of its own first (#3412), and then the area check joins. Until then a
  writer nobody has listed, typed as a command and handed a file the area check holds, passes it
  unjudged, as before #3323. It does judge an unpack, with the rules it already had: as a write whose
  files cannot be named, as a download a server names already was, in the checkout of the folder
  unpacked into. `tests/test-area-check-shell-reader.sh` holds the leaving out to the real reader,
  and over the 51,765 recorded calls the area check's reading is the same as main's in all but 76,
  each an unpack.

**Inside a script's own text (#3416), built 2026-11-21 for the design round guard.** The rule first
covered only a command as typed. Two guards read the text of a script a command runs, the design
round guard and the area check. Ask before saving, the collision guard and scope modes open no
script a command runs (they read a patch file, or a program file a write reads from, for the names
in it), so there was nothing to build in them.

In the design round guard, a file a shell script's own text hands a program the reader does not
know, by a path the reader places, is judged as a write of that file, as the same line typed whole
is (`handedToUnknown` in its `rules.ts`). `bash fmt.sh`, fmt.sh holding `prettier --write
app/page.tsx`, is held, and the refusal names the script and the program. The list of programs that
only read applies there as it does on a command line, and nothing was added to it. The reading goes
as deep as every other rule of the script reading (`SHELL_DEPTH`): the script the command runs and
each script that one runs. A third is opened by no rule, and this rule needed no deeper reading to
be right about the scripts it does read, so the depth was kept.

Two things are left as they were. The area check reads a script's text as before (`scriptReach`: a
run marked unknown counts for nothing there), by Dan's fourth decision above, until #3412. And in
both guards a script that passes what it was handed on to such a program (`mystery "$1"`) is not
caught. The reader hands on only a word that spells a path, which `$1` never does, and it gives
`case`, `exit`, `shift` and `basename` as programs it does not know exactly as it gives
`mystery`. A rule reading each one handed `$1` as a route would hold nearly every script handed a
file again, which #2924, #2407 and #2565 ended, and telling the shell's own words from a real
program takes a list, which only Dan adds to. In the records below, 1 past call handed a file the
guard holds to a script it reads as unable to write it, so 1 is the most such a rule could add.

**The count behind #3416** (the personal MacBook's records, counted 2026-11-21: 53,367 shell calls.
Dan's own sessions hold 22,275 of them over 34 days from 2026-10-19; agents' records hold 30,891
and worktree and temporary folder records 201, both over only the 8 days from 2026-11-14, since a
daily job removes those two kinds 7 days after they were last written): 4,830 calls ran a shell
script the guard reads, as the script is on disk today. 31 of them, 26 distinct, are newly judged:
27 asked about before they run, and 4 handing over only a mod hook file, which is judged once the
command ran and passes where it was left as it was. 22 of the 31 are in the agents' 8 days, so at
that rate a month of full records would hold about 90. Every one is a test suite or a probe script
calling a shell function, its own or one from a file it reads in, with a word that spells a look
changing file (`says "..." "... tools/post.swift"`, `fires ... app/page.tsx`). None is a program
such as prettier. The reader marks a function the text itself defines as a program it does not
know, on a command line as in a script, and leaving such a function out would be an exemption, so
it was not built with the rule: Dan chose it the next day, below. The same count over the work
MacBook's records (215,592 shell calls, posted on pull request 3427 on 2026-11-22, with the helper
reading below) found 4 calls newly judged: 1 cleared by reading the helper's body and 3 still
judged, and no call the base judged is no longer judged.

**A function the script itself defines (#3416), built 2026-11-22 for the design round guard.** Dan
chose it by picker that day: "Build the exemption (Recommended)". A call of a function the script's
own text defines is read as that function's own commands with the call's words written in place of
`$1`, `$2`, `$@` and `$*` (rules.ts `withoutOwnCalls`), and mod-kit's readers read that text as
they read any other. A file of the call is left out only where nothing in that reading names it.
The function's name is never what is trusted, so a wrapper cannot hide a program:
`run() { prettier --write "$@"; }; run app/page.tsx` is still a write of app/page.tsx, as that line
typed whole is. Everything the reading cannot tell stays judged as it was: a function from a file
the script reads in that the reader cannot place (see the next paragraph); a name not defined exactly once, at the top of the script, as a command of its
own (after `&&`, `||` or a pipe it is defined only sometimes, or in a subshell); a name the text
unsets, an alias, or text run as commands anywhere in the script; a call before the definition, or
behind `timeout`, `env`, `command`, `xargs`, `find` or a new shell, which run the program of that
name and never the function; a body followed on its line by a redirect, `&` or `|`; a body that
keeps what it was handed in a variable, shifts it, loops over it or names it as `${1:-x}`; and a
word joining what was handed to another value where the joined name has a held file's shape. A
command whose name is itself a variable is not followed, so one whose value is `unset` or `eval`
could change a function unseen. The built in list of the shell's own words was not widened (a
helper handing a file to `[[` is judged as that line typed whole is), and neither was following a
variable: each is a wider exemption, Dan's to decide.

**A function from a file the script reads in (#3416), built 2026-11-22.** Dan chose it by picker
that day: "Read the files a suite reads in (Recommended)". A file a `source` or `.` command reads in
is read, and a function it defines is checked exactly as one the script's own text defines (rules.ts
`readInFile`, used only by `withoutOwnCalls`); nothing new is trusted. Only a file the reader can
place is read: one in the script's own folder or below, named in the text or under a variable the
script sets to its own folder. That variable must be set once, by mod-kit's own folder idiom typed
at the top of the script as a command of its own, with nothing else setting it (no other assignment,
builtin, loop, default or arithmetic naming it), no eval and no other file read in between that
assignment and the read, and the file read in must not spell the variable itself. A link is not
followed, and the reading goes one file deep: a file that itself reads in a file, or holds an eval,
an alias or an unset, lends no function. The function must be defined once at that file's top, the
file read in by exactly one command at the script's top as a command of its own (in no pipe, behind
no program, with no words after the file), and the file must not `return` or `exit` before the
definition; a name the script and a file both define stays judged. A file that the command, or a
script it runs, writes, removes or changes by a name the reader places, or under a folder so
written, is not read, since what would run is the changed file. Left open: a write by a name the
reader cannot place, or by a program it does not know, could change a file between the reading and
the run. A design file written that way is not judged directly either, so this adds no route that
was not already open. The stricter form, judging any script that holds such a write, was measured
on the Slack gate's suite: it holds 465 file writes the reader cannot place and does not call
temporary, so the stricter form would clear none of the earlier count's 24 calls.

**What may run after the definition (#3416), fixed 2026-11-22.** The reading asked what follows a
helper's definition by where a command is typed, and a function typed above the definition is
called below it: `setup() { eval "$X"; }`, then `run() { true; }`, `setup` and `run app/page.tsx`
was read as the harmless body of `run`, while the shell runs whatever the eval installed. So text
that may run after the definition and that the reading cannot follow now holds the call wherever it
is typed: an eval anywhere in the script; a file the guard read, above the definition or below,
that holds an eval, an alias, an unset or a file it reads in itself; and a file the guard did not
read, unless it is read in above the definition at the top of the script as a command of its own,
where it has ended before the definition. That last test (`readAtTop`) cannot tell a function's
body from a branch or a loop, so a file the guard did not read that is read in above the definition
inside an `if` is held too. A definition of the name inside another function's body, in the script
or in a file the guard read, was held already, since every definition the reader lists is counted,
a function's body included. A function that is never called by a command of its name is held like
one that is: a call can come by a route the reading does not follow (a command whose name is a
variable, a trap, a file it did not read). Replayed on the recount's 47 distinct newly judged calls
the same day, the fix judges none of the 25 cleared calls again; 20 stay judged, 3 of their helpers
for one of the new reasons where another reason held them before (G, silent, fires), and 2 calls'
scripts are gone from the disk with the worktrees they ran in. Whether a `source` command stands at
the top is asked in the one reading that places the script's definitions (`placed`): asked in a
reading of its own it handed the readers the whole script once more, 1,806,612 characters in place
of 1,355,198 for the Slack gate's suite. And a place typed after a `#` that may start a comment on
its line is not probed, so it is never at the top: a probe written into a comment ends the comment,
the rest of the line is read as commands, and a `}` there closed a group the script never closed,
after which a definition or a read in command inside a function read as standing at the top (so on
the branch before this fix too). The same holds for the places the folder variable is assigned
(`ownFolder`), and one check (`maybeComment`) serves all three readings. A `#` inside a quoted
string is taken for a comment as well, which only judges. Left open, as it was: a file the guard
did not read, read in at the top of the script above the definition, could define a function under
another name that, called below the definition, defines the helper's name again. Judging whenever
such a file is read in closes it and was measured on the same 47 calls, not built: it clears 0 of
them, all 25 judged again (23 `says`, 2 `call_has`), since the suites they run read in a file of
that kind at its top (in the push test gate's suite, read for this, the suite deadline library, by
a path typed with the own folder idiom inside the word, which the reader does not place). Reading
such a file would close it for a suite of that shape and is a wider reading, Dan's to decide.

The recount (2026-11-22, the personal MacBook's records for the 45 days to that day: 56,698 shell
calls, 51,250 distinct, 5,339 running a shell script the guard reads, as the scripts are on disk that
day; every rule asked of the guard's own modules, the files read in handed over as register.ts hands
them). 51 calls, 47 distinct, are newly judged by the rule. The reading clears 27 of them, 25
distinct: all 25 `says` calls (the Slack gate's suite and a suite of the same shape in another
project, whose `lib/settings-file.sh` is now read) and 2 `call_has` calls. 24, 22 distinct, stay
judged; for each, the files held before the exemption are the files still held. An eval after the
definition: assert_contains and make_repo, 5 calls, and a sixth that runs that suite and the next. A
function from a file the reader cannot place: fh_code_only, 6 calls, from an agent's check script
that reads in hooks/lib/failure-handling.sh from outside its own folder; silent and fires, 3 calls
and the sixth above, whose suite reads the same library through `$LIB`, set from `$DIR`, inside an
`if`, and hands the predicate's name over as `"$1"`, a word run as the command, which is not
followed. A body that keeps what it was handed in a variable: mutant, 4 calls, and control, 2, whose
named_rule comes from a file read in after another file read in through `$ROOT`. A function defined
before a file read in that the reader cannot place, because another file was read in between the
folder variable's assignment and it (test-pr-review-push.sh and test-check-duplication.sh, 1 call
each), or because it is read in under `$ROOT`, set from `$DIR` (test-stat-order.sh, 1). Of the
earlier count's 24 calls, replayed with reasons the same day, 6 are cleared and 18 stay, for the same
reasons. Each remaining kind needs a widening that was not built, and no count below was measured
with one in place, so each is a most: trusting an eval, 5 alone; following a word a helper runs as
its command together with a library read through a second variable inside an `if`, 3 alone (the
sixth call needs that and the eval); a bound wider than the script's own folder together with
following a variable a function keeps its argument in, 6 (fh_code_only's body hands its file to
fh__run, which keeps it in a variable); following such a variable, 4 alone for mutant, whose file
goes to tools/prove-it-fails.sh `--sed`, which does change it for a while, and 2 for control only
with a folder variable set from another placed as well; letting a file read in between stand where
the reader read it and found it does not spell the variable, 2; placing a folder variable set from
the script's own folder variable, 1.

What the reading costs is bounded, since it runs in a hook before the command. Placing each
definition by rereading the script before it, once a function, took 6.4 to 7.4 seconds on a made up
6,370 line suite defining 40 helpers (five readings, load average 39 to 48, 2026-11-22). One
reading now places them all: the script is read as a group fed by a pipe inside a group fed by
another, a numbered probe written in where each definition is typed, and a probe fed by the outer
pipe stands in no group. The same suite takes 0.67 to 0.80 seconds (five readings, load average 45,
2026-11-22), beside about 0.7 seconds for the one reading of the script the guard already made.
`ownBudget` caps the text one script's calls may hand the readers (eight times the script and
200,000 characters more); past it the runs not yet read stay judged. No real suite was timed alone.

**A word a script hands on as written (#3602), built 2026-11-25 for the design round guard.** Four
of this repository's suites hand their own helper a command as text, for the gate under test to
judge and never to run, and the text holds a `$(` the shell hands on as written (after a backslash,
or in single quotes) with a bar inside it: `run_here 'bash -c "echo \$(sort ok.sh | bash)"'`.
mod-kit's reader gives such a word as the one name it spells and marks it `unexpanded`.
`handedToUnknown` dropped the mark, so the guard read the parenthesis and its bar as a group and
the `$(` as a command's output, and held the word as a name that may be any screen file. The mark
is now kept, and `patternMayBeLook(word, asWritten)` reads such a word as the characters it spells,
its groups as each name they can spell, as any other word is. That change read only a word inside
a script's own text so (the same word typed whole on a command line is read by the mark since
#3620, below), and a word that
spells a screen file, one handed over beside it, or a suite that writes a stylesheet, is still
held. This makes the guard hold less. Counted the same day over the personal MacBook's records
(one run, 2026-11-25: 70,279 shell calls from 2026-10-24 to 2026-11-25, 63,186 distinct; 9,052
distinct calls run a shell script the guard reads), each call judged whole by the guard at the
base and with the change, in the test file's stand-in world with today's suites: 470 calls, 415
distinct, held before pass now, 439 of them agents'. Every one runs one of the four suites
(test-slack-drafts-code-loaders.sh 223 distinct, test-slack-drafts-unread-shapes.sh 78,
test-work-names-publish.sh 70, test-db-write-ask.sh 49); in 30 distinct calls the suite run sits
beside other commands (an edit to a suite or a gate by python3 or sed, git, cp, mkdir), which the
guard reads the same with the change and passed before too. No call passed before and is held
now. Still held: a suite whose helper is handed a fixture file's name and writes it under the
suite's own work folder (test-lessons-advisory.sh, test-pr-review.sh), 4 calls, which needs the
shared rule for a temporary folder to vouch for that folder, and it does not on the real suites.

**The same word typed whole on a command line (#3620), built 2026-11-26 for the design round
guard.** #3602 left one case held on purpose: the same marked word typed whole, as in
`mystery "x \$(a | b) y"`, which the guard still read as a group and a command's output. The
target a command line gives a run already carried the reader's mark; `judged` now reads it there
too, whichever run is handed the word (a program the reader does not know, a script file, a tool).
Two things are stricter typed whole than in a script's text. A word that names a look changing
file anywhere in its text (`mentionedLookFiles`) is judged as before and so held: a program that
runs what it is handed as a command (a remote shell, a helper that evaluates its argument) would
write that file, and `mystery "cp x app/page.css; echo y/\$(a|b)"` was held only by the old
reading. And only the reader's own `true` is the mark, here and in `handedToUnknown`: a word with
no mark, or with any other value in its place, is judged as one the shell may fill in. Still held,
each with a test: a word whose last part spells a screen file, a screen file beside the word, and
a script file or tool handed a substitution that really runs. Not changed, and passed before as
now: a program the reader does not know handed a substitution that really runs, which the reader
cannot place. This makes the guard hold less. What it newly passes is a text that names no screen
file; the same text with no bar inside its parenthesis (`mystery "x \$(a) y"`) passed before.
Counted on the personal MacBook (one run of each stage, 2026-11-26: 8,381 record files, 76,866
shell calls from 2026-10-26 to 2026-11-26, 68,898 distinct by folder and command), every rule
asked of the guard's own modules. 96 distinct calls hand a run a marked word, 33 of them one
holding a `$(` or a backtick, and 3 (3 calls, all agents', 2026-11-14 and 2026-11-25) hold a word
the change reads differently: each hands a script file a finding or a command as text, none a
program the reader does not know and none a tool. No word read as no screen file before is held
now, and no recorded word is kept held only by the rule for a name anywhere in the text. The 33
were then judged whole by the guard at the base and with the change, in the test file's stand-in
world: none changes verdict (30 pass both ways, the 3 with a moved word among them; 3 are held
both ways as could not check). Twelve planted controls went through the same judging and read as
required: three that must move (held, then passed), four that change or sit beside a screen file
(held both ways), a script file handed a live substitution (held both ways), and four that pass
both ways. Not established: the work MacBook's records, and any call older than 2026-10-26.

**A word a helper names through an operator, and a loop's word inside a substitution (#3602), for
the design round guard: both still held, and what freeing them has to show.** Two suites of this
repository are held for text that writes nothing. `tools/test-lessons-core-rerank.sh` hands its
helper a page's name, and the helper prints `${3:0:1500}`: `calledWith` writes out only `$1`,
`${1}`, `$@` and `$*`, so the body is not read and the call is judged as a program the reader does
not know. `payload/skills/disk-full/test-disk-full-skill.sh` loops over command lines and looks
for each with a quiet grep inside a command substitution that also prints quoted text holding a
space. mod-kit's write reader (`eachOf`) writes the loop's word in place inside the substitution
and gives each piece of a word holding a space as a name of its own, and the guard holds those
names. The same loop with no quoted text in the substitution
(`check "$(grep -q "$want" notes.txt && echo ok)"`) is not held.
Neither is freed by a rule on the body's own words, because such a rule is not true of every
script. A piece that stands in a command that only prints it can still be the cause of a write
to a screen file, so a reading that writes a piece out has to hold each of these:
- a piece as the flag, the operand or the subcommand of a command the write reader knows as a
  reader (`sed "${2:0:2}" s/a/b/ app/*` handed `-i`, `sort "${2%X}"` handed `-oapp/page.tsxX`,
  and the same with find, awk, git, curl and dd);
- a printed piece that reaches a writer: inside the body (a group or a subshell that is piped, a
  process substitution, a file the body then runs), where the helper is called (the call piped,
  inside a substitution, sent to a file that is then run, or made by a function that is itself
  piped), through a function of the script named `echo`, or in the command that runs the script
  (`bash suite.sh | xargs touch`);
- a default's or an alternative's own text, given because the shell makes none or several of a
  word of the call (`"$@"`, a bare variable, a pattern, braces, an array, a substitution);
- a default or a usage check that gives the call's word, where that word is a flag, a program or
  one part of a name (`sed "${2:-x}"` handed `-i`).
A name the reader makes inside a substitution cannot be dropped either: a loop word holding a
space, which the substitution prints, reaches the program it is handed to
(`mystery $(echo $pair)`, `fix "$(echo "$spec" | cut -d' ' -f2)"`), and a helper can make a name
of the text the substitution prints.
A reading that frees the two suites has to show three things of every script it frees: that the
helper's commands can do no more than print or compare; that `echo` and `printf` are the shell's
own, which means reading every file the script reads in (both suites read in
`payload/hooks/lib/suite-deadline.sh` from outside their own folder, which `readInFile` does not
read); and where what is printed goes, in the body, at each call, in the script and in the command
that runs it. Every script named above is a test in `tests/suite-text.test.ts` that is held, and
the two suites' own lines stand beside them, held too. A change that frees the suites turns those
two into runs that pass unasked and leaves the rest held.
Not covered either, and still held: a helper that keeps what it was handed in a local variable and writes
a file of that name under a folder the suite made with mktemp (`make_repo` in
test-lessons-advisory.sh), which needs the body's variables followed and the folder shown to be a
temporary one; and the values of an array assignment (`never=( "$home/x/App.swift" )`), which
mod-kit's pipeline gives as commands of their own, so a value with a space in it is read as a
program handed a file. Reading an array's values as no commands is a change to mod-kit's write
reader, which every guard that reads writes shares, and two calls that do change a screen file
are held today through that reading: an array holding a command that is run afterwards
(`cmd=( prettier --write app/page.tsx ); "${cmd[@]}"`) and an array of names handed to a program
the reader does not know (`files=( notes.txt app/page.tsx ); mystery "${files[@]}"`). The guard
gives the array's own line as its reason for both, as it does for an array nothing uses. A fix
has to go on holding the two, and `tests/suite-text.test.ts` holds a test for them.

**The count behind #3323, the rule for a command as typed** (the personal MacBook's records, 35 days
to 2026-11-21, 51,590 shell calls when it was taken): with the built rule 16 past calls are newly held by the two guards it was
decided on, the design round guard 13 and ask before saving 3 (swiftc 8, gh 3, chk 2, swift 1, set
1, one not a plain name), against 36 predicted and a gate of about 60. `[[` was handed a word that
spells a path in 9 calls, none a path either guard holds. 75 calls were unpacks. The same count over
the work MacBook's records is still owed.

**What the list cannot catch**, said so it is never claimed (L460): a false reason, a sign off typed
in without Dan giving it, a new version of a listed program gaining an option that writes, another
program installed under a listed name, and an option set in a config file rather than on the
command (`RIPGREP_CONFIG_PATH`).

### Every runner is a run whose writes are not known (#4332), built 2026-12-04

The write reader read several ways of starting code as only reading: a script run with `.` or
`source`, a python module run with `-m`, an awk or sed program file (`awk -f gen.awk`), deno running
a file or a task, and a test runner handed its tests (#2823's reading). Nothing such code writes can
be read before it runs, so each is now read as `./gen.sh` and `python3 gen.py` already were: a run
handed every word after it that may name a file, and a command whose changes the reader cannot all
give (so the bigger is better watcher reads the checkout after it, and a move beside it says nowhere
it went). Dan's choices on #4332, 2026-12-04: "Bigger: every runner (Recommended)", "1.1 Every
module (Recommended)" (no module is taken to change only what a flag tells it to, pytest and
unittest included), "1.1 Keep #2823's exemption (Recommended)" and "1.1 Include them now
(Recommended)" (npx vitest, npx jest, bun test and node --test read as every module is).

**One list.** `RUNNERS` in `mods/mod-kit/hooks/writes.ts` names every program, shell word and wrapper
the reader knows that starts code: what it starts (a script file, a sourced script file, a module, a
program file, a tool, a test runner, text, the command after it), an example and a reason. A test
runner's entry also holds its flags (`flags`): those that make it rewrite what it is handed
(`vitest -u`) and the options whose value is a file it writes (`--junitxml`). No entry may say what
a runner writes, since its code is never read; a program that only reads belongs on `READ_ONLY`,
which only Dan adds to. `tests/test-runners-listed.sh` reads every place the reader names a runner
(program.ts's shells and interpreters, commands.ts's wrappers and words that run text, writes.ts's
words that run text, the runners of tools `toolRunOf` names and the names `testRunner` gives a run)
and fails on one missing from the list, runs each entry's examples, handed a file and handed
nothing, through the real reader and fails on one read as only reading, or as a program the reader
does not know, or a test runner's run without `tests`, and holds commands that only read (`ls`,
`cat | grep`, `git status`, `awk '{print}'`, `sed -n` among them) to reading only. Its controls each
add a runner in one place and not to the list, and one of them runs a copy of the reader that no
longer looks past nohup.

**Test runs and the area check.** A test runner's run carries `tests` beside `args`: #2823's
reading, the words its own flags say it changes (none without such a flag but an output option's
value; every word with `-u` or a word that may become a flag). The area check judges `tests` in
place of `args`, so `python3 -m pytest src/` and `npx vitest run src/` still pass it unheld, as they
did since #2823, while `-u` or an output option naming a held file is still held. Every other guard
judges `args`: the design round guard and ask before saving now hold or ask about a test runner
handed a file they guard, the collision guard judges a test runner's operands, and winding down
lists them among the files a call may have written. `args` holds every word `tests` holds, so those
guards see each one: a file an output option names inside a word (`cov.xml` in
`--cov-report=xml:cov.xml`, `out` in `-o cache_dir=out`) is handed on in `args` beside the word that
held it. The pull request closing #4332 has the table,
measured with each mod's own world. A module or tool that is no test runner (`python3 -m mytool`,
`npx tsx gen.ts`) is judged by every word everywhere, the area check included. A script's own text is
judged the same way (`scriptReach`): a script that runs its tests with no update flag does not reach
the folder it is handed.

**The other test runs and spellings** (Dan, #4332, 2026-12-04: "1.1 Add them (Recommended)", "1.1
Keep: they hold or ask (Recommended)"). `deno test`, `pnpm vitest` (and `pnpm exec`, `pnpm dlx`),
`bunx vitest` and a test runner typed as its own program (`pytest tests/`, `vitest run`) are the
test runners they run, so the area check keeps the exemption for them; the design round guard and
ask before saving still hold or ask when one is handed a file they guard. bunx and pnpm's exec and
dlx run any other tool as npx does; pnpm running anything else is still read as a program the reader
does not know. Each spelling of a test runner's flag that writes counts as the listed one does:
jest's `--update-snapshot` and `--output-file`, vitest's `--output-file`, pytest's `--result-log`,
`--cov-report=<kind>:<file>` and `-o cache_dir=<folder>`. deno's inline code (`deno eval '...'`) is
a run whose writes are not known, since no judge reads deno's code.

**A runner handed no word** (Dan, 2026-12-04: "1.2 Fix it in #4332"). `./gen.sh`, `. ./gen.sh`,
`deno fmt`, `python3 -m pytest` and every other runner on the list, with nothing after it, is the same
run it is when handed a file, with `args` empty: what it starts writes what it likes either way. A
guard judging a run's words finds none to judge in it; the area check judges a script it runs or
sources in turn as before. The design round guard reads a run handed no word as handing a script none
of its words, so a script that sources a file the guard read whole is not held for that (its
argumentUnreached), as before.

prettier and eslint run as a tool are the one exception, since without an edit flag they only print
(#1827). With one (`--write`, `-w`, `--fix`, `--init`) and nothing after it, `npx eslint --fix` is a
run handed none like any other tool's (Dan, 2026-12-04: "1.1 Fix in #4332"), and the list of runners
carries an example of each such flag, which tests/test-runners-listed.sh requires for every tool on
that table.

Inline code handed no word (`deno eval "Deno.writeTextFileSync('$1', ...)"`) hands a script's words
on all the same (Dan, 2026-12-04: "1.1 Fix in #4332"): the code is a word of the script's own text,
so the shell writes what the script was handed into the code itself. The design round guard reads a
script holding such a run as one that may write what it is handed, and judges its arguments. The
area check reads it as a script that reaches the whole folder it is handed.

**What this cannot catch**, said so it is never claimed (L460): a runner the reader handles by a
rule that names it in no table or comparison the check scans; a program the reader does not know at
all (read as one it does not know, #3323, which already hands on the words that spell a path); a
test run started another way the reader does not recognize as a test runner (`yarn vitest`, `npm
exec vitest`, `pnpm --filter app vitest`, each read as a program the reader does not know); and
what a test's own code writes, which `tests` leaves out by design.

### Which guard decides first (#707), built 2026-10-04

Not put to Dan; each is the plainest reading of the issue, and each is open to his changing it.

- **What decides the order.** Hooks on one event nest by tier, then by load order, outermost
  first. Measured in a live headless session on 2026-10-04 (Claude Code 2.1.289, two probe
  plugins): the load order is the order the plugin folders are listed in, which for the mods is
  `CLAUDE_CODE_PLUGIN_DIRS` as the sync writes it, alphabetical by folder; swapping the two folders
  swapped the nesting, and a `dependencies` entry did not move either. The tiers above and beneath
  a person's own (`prepend`, `append`) are an organisation's managed plugins, so a mod has no way
  to choose its place, and a guard's place among the others is its folder name. Under
  `disableAllHooks` no person's mod loads at all.
- **So the order is never relied on.** A guard that only refuses (no build, winding down, the
  secret guard, the style check, the keystroke guard's checks of the app in front) decides in its
  `tool.call` hook, as before. A guard that asks Dan, judges with a model, tells another session or
  toasts a verdict decides from `classic.PreToolUse` instead, which the engine raises inside
  `tool.call` beneath every plugin's `tool.call` hook (measured in the same session, and how
  `claude plugin test` raises it), and only after calling `next`, which there runs the settings
  hooks (the payload write gate, the push gates) and never the tool. So every refusal, a mod's or
  a settings hook's, comes before Sonnet is asked, another session is told, a toast says safe or
  Dan is asked, whatever the folders are called. The collision guard, the keystroke guard's heads
  up and ask before saving's question all decide there; the collision guard notes a call as this
  session's edit only when it judged and let that call through. Renaming folders to force an order
  was not done: it holds only while every name sorts the right way.
- **What still comes after.** Claude Code's own permission step decides after `classic.PreToolUse`:
  a permission rule, the auto mode classifier, or Dan's answer to a permission prompt. A call it
  refuses may already have been judged and toasted safe, or had its heads up asked. The engine
  offers no hook later than `tool.check`, which runs before the mode settles an ask, so this is
  left as it is.
- **Two asking guards on one call.** A Bash call that both types into an app and writes a file
  another session edits is held by both the keystroke guard and the collision guard; whichever
  loads beneath asks first, and the other may then refuse. Rare enough to leave.
- **A mod that answers a call itself** (manual steps, is it live, handoff, the job watcher's keep,
  scope modes' switch to build) never calls `next`, so no guard beneath it sees the call. Each asks `$.modkit.screen(e)` first and answers with its refusal. mod-kit asks the secret
  guard's `$.secretGuard.screen`, which makes the same check its `tool.call` hook makes, card and
  toast included, from a hook on its own noun's event, where every mod's noun is reachable whatever
  the load order; a noun's own method sees only the mods loaded beneath it. With the secret guard
  not loaded nothing refuses; a screen that cannot ask refuses the call with a card (L42), and so
  does the secret guard's own when its check fails, and so does its own `tool.call` hook, through a
  refusing `.catch` (#1298): a hook that throws is otherwise skipped and the call runs unscreened.
  Its `session.append` scrub carries one too, which keeps a row it cannot read with every text
  withheld rather than as it came. Only the secret guard is asked: no build and
  the style check refuse what a call would change or write, which an answered call does not.
  `tools/check-mod-shared-parts.sh` fails each `tool.call` hook that answers a call with a result
  and never asks in its own body (#732): a screen in the hook beside it covers nothing, a screen
  named only in a comment asks nothing, and a hook written as a named function is read where that
  function is defined.
- **While Dan is away** the keystroke guard holds its action through `$.scopeModes.hold` before
  any check of the app in front, since he cannot bring it forward from his phone. An away check
  that fails refuses the action rather than ask a question nobody may see, and its toast says the
  away check could not be read ("Couldn't tell whether you are away, so typing into Overture was
  stopped."), never "Blocked typing into Overture", which reads as the action judged (L11, #732).
- **How it is tested.** A mod's tests can load only that mod for real. An inline stand-in cannot
  carry another mod's module (the engine requires a helper taking `$` to be declared at the top of
  a module file), and one plugin holding two real guards is refused for registering `tool.call`
  twice without a matcher (both measured 2026-10-04). So each guard is tested for real with a
  stand-in refuser loaded both above it (`prepend`) and beneath it (`append`), and with a settings
  hook's refusal; each answering mod with a stand-in screen; mod-kit's screen with a stand-in
  secret guard; and the secret guard's screen with a stand-in answering mod above it.
- **The goal tracker waits for them too (#732).** It is not a guard, but its mark and notification
  carry the question's text, so it marks a question only once the refusing guards have let it
  through, from the tracker's own `classic.PreToolUse` hook, after `next` (every question is shown
  by Claude Code itself since #744). A question the secret guard refuses, however long its scan
  takes, is never marked or notified.

## Is it live (#617), built 2026-10-04

How the settled card behaves, decided at build where the spec and the rounds were silent. The
ones marked open are the builder's choice, waiting on Dan.

- **Claude makes the card through the mod's own tool** (`mcp__is-it-live__card`) after a merge,
  once while the deploy runs and again once it has checked. The mod confirms the merge with
  GitHub itself and makes no card for a change GitHub does not report merged, or when GitHub
  cannot be asked. Live needs Claude to say how it was checked; could not confirm needs why.
- **Who asked:** an issue another person reported (the mod reads the issue's author, and drops
  the message when the issue was filed from Dan's own account, which is how both Dan's and
  Claude's issues are filed), a pasted Slack thread, or a person Dan named. A message with a dash
  is refused. Dan's own accounts are every account `gh auth status` lists as logged in on the Mac
  (danwright32, and dwright-pennie, which owns repo-digest), read with only the logins taken so
  no token is read; when gh cannot list them, the active account alone counts and the card says
  so (#704).
- **A message is shown only once the change is out** (#1335): it tells whoever asked that the
  change is live, so it is pinned in the band only from a card that says live, or no deploy step
  recorded, where merging is going live (Dan, 2026-10-19). A message passed on a deploying card,
  or on one that could not confirm live (failed or unreachable, Dan, 2026-10-19), is held: the
  card ends "Message for Kris waits until this is live.", /live lists it without its words, and a
  row already pinned is taken down. The live and no deploy calls require the message; the others
  accept it but never require it.
- **A message waits until Dan presses Mark sent**, never until the next card: a later card for
  the same PR that names nobody keeps the message as it was, sent or not, and a message marked
  sent stays sent while a new card carries the same words; new words wait again (#704).
- **Cards are kept per repository** in the mod's store, the newest 50, so `/live` lists them in
  any later session, newest first, then every message not yet marked sent; `/live` also pins
  each unsent message whose change is out (the PR's newest card says live or no deploy step,
  #1335) in the band again, so Copy and Mark sent are at hand, and lists a held one as waiting,
  without its words. The repository is
  the one GitHub's own link for the PR names, folded to lowercase, so a card Claude typed in
  another case or under a repository's old name (gh accepts both) is one list with the rest;
  cards an earlier build kept under another case are read with them and moved onto the one key
  when that repository's cards are next written. Copy and Mark sent find their card in whichever
  repository it is kept, so they work in any session (#704). `/live` asks GitHub for the name the
  session folder's repository has now (`gh repo view`, which follows renames), so a checkout whose
  origin still carries an old name lists the cards kept under the new one; a PR with a card under
  both names is listed once, as its newest card, still carrying any message an older card under
  the other name owes, pinned from that card so Mark sent finds it (#720). When GitHub cannot be
  asked it lists what is kept under the remote's name and says the rest may be missing.
- **An announcement owed is kept beside the cards, not among them** (#3667): an announce merge's
  owed Slack draft is kept in the same store under keys of its own per pull request
  (`announce:`, `announce-out:`, `announce-done:`), outside the newest 50, so cards piling up
  never drop it. The README section "An approved announcement is owed as a Slack draft until it is
  settled (#3667)" holds the rules.
- **The card is mod-kit's boxed card** (`$.modkit.card`, #663), since only mod-kit draws a result
  row: the state word leads the bold title in its colour (green `success`, grey, amber `warning`),
  then why live could not be confirmed, what changed, "See it:" and the link, and the numbered
  clicks. The model reads the same lines as the tool's text result, built from the one list, and
  that text is what the row shows after a reload (mod-kit keeps cards in memory). When mod-kit
  refuses the card, the card is still made, the row shows the text, and Claude is told why.
- **Other mods read the verdict** through `$.isItLive.verdict({ repo, pr })` (#687): the newest
  card's state for that PR and when it was made, or null when no card has been made. It is kept in
  session state, whose reference names this mod, rather than read from the store, whose owner a
  read from another mod's hook does not name; so a card made in another session is no verdict
  here, and winding down asks for the card again rather than guess. A malformed repo or PR throws.
  The verdict is keyed on the repository as GitHub's own link names it, in lowercase, and asked
  in any case, so wind down, asking in GitHub's spelling, finds a card Claude typed otherwise (#702).
- Open: the title for a project with no recorded deploy step ("Merged, no deploy step
  recorded:"), its colour (drawn grey until Dan settles it), the violet drawn as the terminal's magenta, the toast's words (the
  card's title), and the Copy and Mark sent buttons having no shortcut keys.

## Ask before saving (#618), built 2026-10-04

How the settled question behaves, decided at build where the spec and the rounds were silent.

**The question before a save is switched off (#4336, Dan, 2026-12-03: "I want to disable that. it's
getting in the way and claude can just write to memory as needed").** He chose, in a picker, to
switch the question off for the memory folder, `MEMORY.md`, `CLAUDE.md` and `AGENTS.md`, to leave
the approval of a new lessons entry exactly as it was, and to leave the code that asked in place
rather than delete it. So everything below is how the question behaves where it is still asked,
and how that code would behave everywhere again. What was decided at build:

- **One switch, in one place.** rules.ts `askedAbout` says whether a call that names lasting memory
  is asked about at all: only where it names a `LESSONS.md`, or where the write reader cannot
  name every file the command writes. `register.ts` puts the answer on what it read of the call
  (`Targets.asked`),
  and the save question, the run question (#3811), the note under Dan's permanent words, the
  refusal while he sleeps and the refusal of an early question (#3293) all read that one answer.
- **A command the reader could not read is still asked about.** Nothing says it is a save, and the
  question about it is the only thing that stops a removal of lasting memory inside it, which the
  removal's own question never sees (#3021, #3493). Letting it through would have switched off part
  of the removal question, which he did not ask for.
- **A removal is asked about as before, and a subagent's save is refused as before.** Neither is the
  question he named. The refusal a subagent gets no longer says Dan will be asked, since the main
  session now saves unasked. A command that removes lasting memory and also saves to one of the four
  places is still refused whole and sent apart, and its words say only the removal is asked about.
- **The unreached code keeps its tests.** A hook runs in a copy of the mod's modules a test cannot
  reach, so the tests of the question's code reach it through the one thing a test and a hook share,
  the world: Claude Code's environment with `ASK_BEFORE_SAVING_EVERYWHERE` set to `1` asks about
  every place again. A test written with `asking` (`tests/asking.ts`) runs in that world, and one
  written with `test` runs the mod as it ships. Nothing on either Mac sets the variable.
- **The memory section says only where a lesson is approved.** The sentence added for #3293, telling
  every session to send a save and then ask, is not added any more (rules.ts `memoryNote`).
- **A program's own code is still asked about** (Dan, 2026-12-03, in a picker: "Keep asking on
  program code (Recommended)"). A deletion a program does in its own code (`python3 -c "import os;
  os.remove('CLAUDE.md')"`) was only ever caught as a save, so with the question off it ran
  unasked. Where a program the reader read (inline or on standard input, any interpreter it knows)
  names one of the four places and the reader cannot name every file it writes, the question is
  asked as before. Where the reader does name every file it writes (`targets`, #830:
  `open('CLAUDE.md','a').write(...)`), the program is a save it can read and is not asked about:
  mod-kit gives `targets` only when every write in the text is named, and a program that also
  removes, renames or truncates a file is given none (measured: a write beside an `os.remove` is
  read as a guess and asked about). A program that only reads the file is no write at all.
- **So is every other command where the reader cannot name every file it writes.** Three more
  routes were measured asked about before #4336 and unasked after it: a patch that deletes the
  file (`git apply`, `patch`), a name handed over by `xargs` (`echo CLAUDE.md | xargs rm`), and a
  script file handed the file (`python3 tidy.py CLAUDE.md`, the run question of #3811). He asked
  for the save question to go, not for a deletion of lasting memory to run unasked, so the
  orchestrating session took the conservative reading of his pick and each is asked about again,
  with a target the words cannot name beside a mention of the file (#743). One flag in
  `lastingTargets`, `unnamed`, is set by every such write that names lasting memory, whether or
  not a plain write beside it names the same file. What stays unasked is a save the reader can
  name: a Write, an Edit, a redirect, `tee`, `cp`, `sed -i`, a variable the command set, a `cd`,
  and a program read as only writing the files it names. None of the mod's existing tests of a
  plain save was asked about by the flag: the two tests it changed were a patch and a script file.

**Asked in Claude Code's own dialog, in plain words, and never for a subagent** (#777, Dan,
2026-10-05: "I thought standing rule questions were going to be claude pickers, not the mod
version? also that's wildly hard to read. I don't really know what it's asking."). Picker manners'
decision (#744, below) that Claude Code's own dialog asks every question now covers this one too,
and the band question is removed rather than kept beside it (L29). Three defects went with it:

- **The surface.** The refusal tells Claude to ask Dan with AskUserQuestion: one question, with
  `metadata.source` `ask-before-saving:<the refused call's id>`, naming the file and stating the rule
  in one plain sentence, never the command or the raw text. The mod checks that question (it must
  name every file, carry no answers of its own, and be about a save still waiting) and sets its
  header (`Memory rule`, the dialog takes at most 12 characters) and its three answers itself (For good, "Saved to <file>"; Just this
  session, "Followed until this session ends; nothing is written"; Not at all, "Nothing is saved"),
  so the label read back is always one of them. Dan's answer is read from that dialog's own result,
  and what Claude must do next is said in the same result: For good approves the identical call
  once (#738, below), Just this session keeps Claude's plain words in the system prompt, Not at all
  saves nothing. A dialog that closed itself while Dan was away (`afkTimeoutMs`) and an answer typed
  in his own words approve nothing. No prompt or note goes to the session for any of it.
- **Subagents.** A subagent's write to lasting memory is refused and never asked about, and its
  refusal tells it to put the rule and the file in its final report. Its call ran in its own tree
  and conversation; before #777 its question came up in Dan's main session, and For good then
  asked the main session (twice) to send the subagent's call again, which would have run its edit in
  the main checkout. Which loop a call runs in is known only at `tool.call` (`e.agentId`), so the
  judgement for a subagent is made there; the main session's refusal stays at `classic.PreToolUse`,
  beneath every other guard. Claude Code's own background loops (the memory writer) carry an id no
  agent list names: refused the same way, and the main session is told what they would have saved,
  so it can save it itself and ask Dan first. A subagent's write elsewhere is untouched.
- **The false trigger.** The subagent's call was a python heredoc editing a test file whose text
  built fixture homes, `$E27HA/CLAUDE.md`, from `E27HA="$WORK/..."`. A mention of lasting memory
  built from a variable now counts only when that variable could hold a path when the command runs:
  each Bash call is a fresh shell, so a variable reaches it only from Claude Code's environment
  (asked through `printenv`, since `$.env.get` takes literal names alone), a shell profile, or the
  command itself. One the command gives a value is followed through the variables that value is
  built from; a literal, a path under home, or a command's output can be anything, so it counts; a
  fresh `$(mktemp ...)` folder does not; any other use of the bare name (a loop, a `read`) counts.
  A variable every shell sets for itself (`PWD`, `OLDPWD`, `TMPDIR`, `USER` and the like) always
  counts, whatever the environment holds.
  A variable named nowhere and set nowhere expands to nothing, so a path through it reaches no
  lasting memory. The same holds for a target the command names through such a variable.

- **The write is refused at once, never held open.** A tool call hook that waits on Dan is cut at
  its 10 second budget and the engine then runs the write as if the hook were absent (measured with
  `claude plugin test` on 2026-10-04, and live for a hook with no `.catch` on 2026-11-25 on 2.1.332,
  #3627, standing rule 4), so holding the call would fail open. A hook that cannot
  finish refuses the write, and so does one that cannot read Dan's answer.
- **For good asks Claude to send the call again** (#738, built 2026-10-05). Until then For good
  replayed the call itself, and in auto mode, Dan's `defaultMode`, it never saved: the classifier
  judges a call by the model request that produced it and refused the replay ("gave no verdict ...
  the request that produced this action did not ask for one"), Claude sent the call again as told,
  and that was asked about as a new save, so For good went round for ever (seen twice on
  2026-10-05). Now:
  - For good records an approval in `$.state`, so a reload keeps it, keyed by what the save writes
    (a Write's file and content, an Edit's file and change, a Bash call's command and the folder
    its relative targets resolve in; never the call's description, which Claude words afresh, and a
    path by any spelling of the same file). The key is taken where Dan is asked, so it approves the
    file he was shown: the same relative path sent again after the session has moved is another
    file, and is asked about again.
  - Claude is asked to send the same call again, given whole, since a compaction may have taken the
    call out of its context. Since #777 that is said in the result of the dialog Claude itself
    opened, so it reaches the loop that asked; until then it went as a note or a prompt of the mod's
    own to the main session, whichever loop had made the call.
  - The call that writes the same thing takes the approval at `classic.PreToolUse` and goes on to
    the settings hooks and the permission check beneath, the classifier among them, never asked
    about again; every mod's own checks have seen it already. It is used once: the same call after
    it is asked about again. Its result is said: to Claude as `Saved to <file>, as Dan answered For
    good.`, and when it fails, to Dan as a toast, since he pressed For good believing it saved.
  - **Chosen: an approval stands 10 minutes** (L523), the issue's number, not a measurement. One
    Claude does not use in that time lapses: it is taken out and said to Dan and to Claude, and the
    call after it is asked about again. It is refused on its age where it is used too (L567), since
    a reload drops the timer that says it lapsed; the session start after a reload times each one
    still waiting again. A time read back that is not a number stands for nothing (L50: it compares
    false against every clock, so read plainly it would never lapse), and timing it is never a wait
    `$.clock.after` refuses by throwing; a timer that cannot be set is said, and never stops Claude
    being asked. One the session ends before is said to Dan. A tool call running longer than
    10 minutes before Claude's next step lets it lapse, which costs one more question, never a save
    unasked.
  - **Chosen: one path in every permission mode, so the mode is never read.** The issue allowed
    keeping the replay where no classifier judges calls, chosen by the session's mode. The engine
    gives a mod that mode only on the classic hook events (`permission_mode`), a reading as old as
    the last such event, while Dan can change the mode between it and his press; Dan runs auto mode
    everywhere, so the replay would run almost never and its failures would go unseen (L535); and
    the call Claude sends again meets the same permission check the replay met, the dialog in
    default mode included. Nothing tries one path and falls back on the other's error (L156).
  - What only a live session shows: whether the classifier allows the call Claude sends again, which
    it judges against the conversation as for any call (a For good cannot overrule it), and that a
    plugin's prompt starts Claude's turn while the session is idle.
- **A question asked before the save is refused, never matched** (#3293, built 2026-11-21). The
  save id that ties Dan's answer to a save is handed out only in the save's refusal, so a session
  that asked "save this to memory?" first had an answer that approved nothing, and he was asked the
  identical question again once the save was refused (twice in one session on 2026-11-19). Matching
  an answer with no id to a later save that names the same file was not built: it could approve a
  save he did not mean, and nothing here lets through a save refused before. Instead:
  - The memory section of the system prompt tells every session, before it asks anything, to send
    the save first and ask with the id its refusal gives (rules.ts `sendFirstNote`). It rides the
    same `prompt.section` hook as Just this session's rules, which runs only while the managed
    settings file keeps the security default out of first place (#876, in place on both Macs since
    2026-10-07; listed in `tools/sec-default-bypassed-hooks.tsv`). Without that file the note does
    not arrive, and the refusal below is the only part of this fix that still acts. Seen in the
    mod's test harness only; no live session was read for it before merge.
  - A question with no save id that names lasting memory (a file, as `mentionsAny` reads one, or the
    word) and offers For good or Just this session, in any case, is refused before Dan reads it,
    saying to send the save first (rules.ts `asksBeforeTheSave`). It sits on the path a question
    tied to no save took straight to the dialog; the shared check of what a picker shows (mod-kit
    `askFault`) is unchanged, in the same place, and still judges every question tied to a save.
  - Counted before it refused anything (#3321's rule), over the personal MacBook's session records
    on 2026-11-21: of 1,651 pickers that reached the dialog with no save id, 4 took that shape, and
    all 4 were followed by the refused save and the same question with the id; none was anything
    else. Broader shapes were measured and not built: any question naming a memory file (35, of
    which 18 were not followed by a save) or saying save and memory (10, of which 6 were not), since
    those were as often a choice of route or a question about a file's contents. They are left to
    the memory section's guidance, as are another guard's pickers (a source of its own) and a
    subagent's. Of 16 questions repeated about the same file, the rule refuses 3 at ask time.
- **An approved durable lesson is not asked about again** (#867, built 2026-10-06; Dan: "The
  confirmation that I want to add the durable lesson should be enough to indicate that I want to add
  it forever."). The durable lesson check (`hooks/durable-lesson-check.sh`) has Claude propose a
  rule in a picker, and Dan's add was followed by For good's own question for the same write (L330:
  an acknowledgement must be consulted by every rule raising that question). Now the picker carries
  `metadata.source` `durable-lesson` and the rule in `metadata.rule`, and the mod treats it as it
  treats its own question: the rule must be stated word for word in the question Dan reads (and run
  to at least 40 characters, so a word or two cannot approve any entry), the call may carry no
  answers, and the mod sets the answers itself (Add to LESSONS.md, Project memory instead, Skip), so
  the label read back is its own. Only Add to LESSONS.md, read from the dialog's result, records an
  approval: keyed to `~/.claude/LESSONS.md` and the rule, for the same 10 minutes as For good, and
  lapsing, refused on its age and said at session end the same way. The write it lets through is an
  Edit or Write to that file under one fail-safe rule, rather than a list of shapes refused (the
  lessons reviews of #869 found a new shape each round): the file the write leaves must be the file
  as it is now with exactly the entry block inserted at one line boundary, and since the review of
  #3320, below, that boundary must be an entry boundary (`boundaryFault`). A Write leaves its
  content; an Edit, never replace_all, whose old text is found exactly once leaves the file with that
  text replaced. An Edit was once judged by the shape of its two texts instead, which refused old
  text cut as whole lines with their newline, the shape Claude sent for L1030, so Dan's add lapsed
  unused and he was asked For good about it again (#1691). The entry block is one entry in a fixed
  shape: `- **L<n>.`, the rule word for word (wrapping ignored), then only its
  provenance as `(repo#N, YYYY-MM-DD)` (owner qualified or not) and one SHORT line whose index line
  is within the cap, with no blank line inside, a line of spaces included. Where the entry has a
  SHORT line the index renders that line, and where the rule's bold closes is the file's layout.
  Where it has none the index renders the bold span, so the whole rule and nothing else is in bold
  (`wholeRuleInBold`, since the review of #3320, below). Nothing Dan did not read rides along with
  it (the SHORT line was the exception until #3320: it was held to the cap and to nothing else).
  Since #3245 (built 2026-11-19; Dan on the issue that day: "Yes, cover the check line") the picker
  may also carry the lesson's check line in `metadata.check`, the line saying which check holds the
  rule or that none can, which the durable lesson check now asks for before a lesson is written.
  The same Add to LESSONS.md then covers that one line in that one entry, just before the SHORT
  line, or last in an entry that has none, and the approval records it beside the rule. That is
  the one place `hooks/durable-lesson-check.sh` tells the session to write it, and one the lessons
  file's reader reads (`claude-sync lesson_entries_render` scans every line of an entry after its
  first, so it also reads a line after the SHORT line, where L865 has one; no approval covers that
  place, and an entry holding such a line is refused). It is taken on the same footing as the rule,
  as text Dan read: the picker is refused unless the line is one line in a check line's shape
  (`readCheckLine`: `CHECK:` with something named and `(full)` or `(partial)`, or `NO CHECK:` with
  three words of reason) and stands whole on a line of its own in the question, since a short line
  held to the question only by containment would pass as a fragment of a longer one.
  A security review of the first build (731ba496be) found the line could carry text he cannot see:
  only some control characters were refused, so zero width characters, bidirectional controls, the
  tag block (U+E0000 to U+E007F, invisible and readable by a model as ASCII), C1 controls and a tab
  passed, at any length, and a run of tag characters behind the visible words was approved and
  written with them. The class is now closed rather than listed: a check line is printable ASCII,
  space to tilde, at most `MAX_CHECK` (300) characters, a cap measured against the one real line the
  file held (185) and a `CHECK:` naming three files at the longest path in the config (288). The
  picker refuses anything else before Dan is asked and says which character or length refused it.
  Indentation is the spaces and tabs at a line's two ends (`unindented`) and never the language's
  own trim, which also takes a byte order mark, a no break space and the line separators, so one
  of those at the end of the entry's line no longer compares equal to the line he read. And an
  approved line is not taken under a rule whose bold never closes, where the index would join the
  line into the rule it renders. Visible words are not judged: any reason after `NO CHECK:`
  passes, since Dan reads it, and deciding what a reason may say is not the mod's question.
  The mod and the lessons file's own reading (`claude-sync lesson_check_records`) now differ both
  ways. The file is narrower over a `CHECK:` line, since it also holds each path's characters; the
  mod asks whether the text is a check line and nothing else, not whether it is a valid one. The
  file is wider in two places, where the picker refuses a line the file takes and the session
  rewords it: a `NO CHECK:` reason holding a character outside ASCII, and a line over 300
  characters. Since #3294 the file's reader, like the picker, refuses a tab, a carriage return or
  another control character inside the line, and a line running on to the next one (its record of
  a line once split at a tab, so it judged only the part before it).
  In the entry every other line is still read as the rule's, so a different check line, a second
  one, one in another place, the same line under
  another rule or on another lesson, and any check line on an approval that showed him none fail
  the comparison and are refused (asked about For good until the review of #3320, below, which
  sends every such entry back to the lesson picker). An entry without the line still goes through,
  as it did
  before the line existed. The value is read back from storage through `checkLine` again (L50), so
  a damaged record covers the rule alone.
  The check of shown text described next was built here in #3295 and has been mod-kit's since
  #3321 (`hooks/shown.ts`, `shownFault` and `askFault`, copied into each mod that reads a picker's
  answer), so every guard that acts on Dan's answer to a picker holds the call to the same
  character classes, limits and hidden markup: this mod's two pickers, the design round guard's
  two questions, the area check's restructure question, sleep mode's recorded morning pickers and
  picker manners, for a picker whose answer it would write onto an issue, refuse a picker that
  fails (picker manners since #3321, Dan, 2026-11-21: "Refuse outright"). One set of limits serves
  every picker (decided 2026-11-21 while building #3321: the dialog cuts every question at the same
  place whichever guard asks, so a looser limit for one guard would be an exemption), and a picker
  too long for one is asked in parts. Counted first on the personal MacBook's session records
  (`tools/picker-check-count.ts`, 2026-11-21): of the pickers that reached the dialog the check
  refuses 0 of 10 lesson, 0 of 180 memory save, 0 of 1 restructure, 3 of 103 design round (each a
  placeholder in angle brackets in the session's own sentence), 0 of 462 in the shape sleep mode
  records and 0 of 32 picker manners would write to an issue.
  The database apply and test project approvals are hooks and cannot call a mod's function, so
  they run the same `askFault` through `payload/hooks/lib/picker-check.mjs`, one small entry both
  call (Dan, 2026-11-21: "One check, called"). What they approve is unchanged: a picker that fails
  is not taken as approval, and when the entry cannot run (no node, past its time) the write is
  asked about again with the reason, never passed and never refused. It costs a node start, 57 to
  115 ms (median 61, 15 runs), paid only when a picker of the source was answered with the word.
  Questions a mod asks itself through `$.ui.ask` (scope modes' before bed round and its leave open
  questions, the keystroke guard's) are not held to the check (Dan, 2026-11-21: "Record, then
  decide"): none is in any session record, so how many it would refuse could not be counted.
  `recordedAsk` in mod-kit's `hooks/asked.ts` asks each one and records its sizes, never its
  text: units, rows, answers, chip and whether `askFault` would refuse it, one file a question
  under `~/.claude/state/asked-questions`, at most 2,000 kept. `tools/asked-questions-count.ts`
  reads them, for the reading two weeks from 2026-11-21 that decides whether to hold them.
  Those two answers meet at picker manners: a mod's question naming an issue would be refused like
  a session's. Dan settled how the two meet (5:46 PM ET on 2026-11-21, from a picker: "Yes, as
  built (Recommended)"): a mod's own dialog is asked, its length recorded and its answer written
  onto no issue, and the two week reading of the recorded lengths (recording began with #3407,
  merged 2026-11-22) decides whether the mods' own questions are held too. It is
  told apart by the asking mod's own `$.state` (key `asking`), which holds the whole dialog while
  it is open: the engine lets only the owner write a state ("scope-modes owns that value and only
  its owner writes it", measured in picker manners' suite) and a session has only tools. The call
  must be that very dialog with nothing beside it, so a session's picker asked while one is open is
  refused as before. Ruled out: `metadata.source` (set by the session), the engine's `toolu_` id
  (not the mod's, undocumented), a file under `~/.claude/state` (a session writes files), and new
  nouns on mod-kit (every mod whose tests stand in the whole kit would fail its type check). The
  engine puts its own chip, `Plugin`, over a dialog whose mod gives none (Claude Code 2.1.330), so
  the record's verdict judges the call with that chip.
  The rule itself had no such limit until #3295 (built 2026-11-19). The picker checked that the
  question stated the rule and compared the entry with it through `ruleText`, which drops bold
  marks and folds white space, and neither read a character: a rule holding a zero width
  character, a bidirectional control, a run of tag characters or an escape sequence was approved
  and written with what Dan never saw, an entry could hold a tab or a no break space where he read
  a space, and the SHORT line, which the picker did not show then, could hold anything. A rule is prose
  and quotes real text, so it is not cut to ASCII as a check line is. What is refused is a class,
  by Unicode's own properties, so a character nobody listed is still in it (`unseenIn`): every
  control but the newline, every format character, private use, surrogate halves and code points
  no character is assigned to, every space but the plain one with the line and paragraph
  separators, whatever else is drawn as nothing by default (`Default_Ignorable_Code_Point`: the
  variation selectors, the Hangul fillers), and the blank braille pattern. Every letter, mark and
  symbol of any alphabet stands. The spaces and tabs at a line's two ends are indentation, as
  around a check line. The refusal names the first such character by its code point, its place
  counted in characters and the words before it, so the session can reword. It is applied in four
  places: the rule in the picker's metadata, the picker's whole question, the entry as it is
  written (every line, and the rule the approval holds, read back from storage), and the question
  asked before a For good, whose words Just this session also puts in the system prompt. A file's
  own name in that last question is set aside when it holds such a character, or its save could
  never be asked about.
  Three things the review of #3245 left unread were settled the same day, by reading Claude Code
  2.1.328's own code for the terminal dialog and by test. A long question: the dialog cuts a
  question at 2,000 characters and ends it with an ellipsis, so a rule or a check line past the
  cut was approved unread. A question over `MAX_QUESTION` (1,500) is now refused, in both pickers;
  the longest rule in the lessons file was 565 characters, and of the picker calls in the
  transcripts this Mac kept the longest lesson question of 9 was 753 and the longest memory
  question of 177 was 462. Markdown, an HTML comment and escape sequences: the dialog draws a
  question as plain text, turns a tab into a space and puts a replacement mark over controls, the
  bidirectional controls and most characters drawn as nothing, so there Dan saw a mark where
  something stood and not what it was. Its one exception to plain text is a markdown link to a
  file, in the part of one of its own confirmations after the first blank line, drawn as its label
  alone. The desktop and mobile surfaces were not read, so markup is refused wherever the picker
  is drawn (`shownFault`, and the review's round below). Whether an approval can outlive
  its session: `$.state` is held by the host for one session and is never written to disk (only
  `$.store` is, which this mod does not use), the mod empties it at `session.end`, and every
  approval lapses 10 minutes after the press whatever else happens, so it cannot. And a picker
  carrying its own answers beside a check line was refused already; a test now holds it.
  None of the 895 entries of the lessons file and none of those 186 picker calls would have been
  refused.
  A security review of that change, the same day, found three things, fixed before it merged.
  A question was held to a length and to no number of rows: a rule, 1,200 newlines and then another
  sentence was asked and approved with the rule 1,200 rows above the answers, because the dialog
  neither cuts nor scrolls a tall question (read in 2.1.328: the row limit it is handed locks a
  least height only; not seen drawn). So two blank lines running are refused, and so is text over
  `MAX_QUESTION_ROWS` (20) rows, counted by `rowsAt` as a window `QUESTION_COLUMNS` (76) wide
  wraps it: 80 columns, which Apple Terminal opens at, less the 4 cells the dialog keeps back.
  Twenty is what the length cap already allows running prose at that width, so it stops only the
  tall and thin question. It bounds how far above the answers a word can stand and does not put
  the whole question in view: with the dialog's own rows, about 16 with three answers, a question
  at the cap fills a window of 36 rows, and a window of 24 shows its last 8 or so. Stating the
  rule last, next to the answers, would close that gap and is a change to the hook's wording that
  this round left alone. Second, an HTML comment and one link pattern were two spellings of a
  class. Claude Code's typings say the dialog is drawn with Markdown on the desktop, VS Code and
  mobile surfaces, so the class is refused (`markupIn`): `<` before a letter, `!`, `?` or `/`; `]`
  before `(`, `[` or `:`; and a character reference; in the text as sent and with its bold marks
  dropped, which is how a rule is stored. Code in backticks on one line stands, because a surface
  that draws markdown draws a code span as written; spans are paired as CommonMark pairs them and
  read strictly (`outsideCode`), and a link definition, a link to a file and a span holding `|`
  are judged inside backticks too, since a definition and a table's cells are made out before any
  code span is. Third, every text of the call is judged by that one function as the dialog will
  get it (`askFault`): a title, a description and a placeholder went to it unjudged. Left as they
  were, and refused though honest: an emoji that needs a joiner or a variation selector, and
  Persian text, which needs a zero width non joiner. Accepted by design: a letter of another
  script that looks Latin and a run of combining marks, which Dan can see. The SHORT line's markup
  was not judged then, since the picker never showed that line at all.
  The SHORT line is shown and held since #3320 (built 2026-11-20). It is the one line of a lesson
  the index carries into every session, and the review of #3295 found it was shown nowhere and
  compared with nothing: under an approval for one rule, `addsLesson` took an entry whose SHORT
  line said something else, up to 160 characters. The picker now carries the line in
  `metadata.short`, whole, as `SHORT: <text>`, the way it carries the check line, and Dan reads it
  on a line of its own. The approval records it, and the entry's SHORT line must be that line but
  for the file's indentation (`addsLesson`, read from the same copy of the entry the check line
  is). An approval that showed none covers an entry with none, so a SHORT line added afterwards is
  refused, and where he read one an entry without it is not the entry he read. The line is
  judged by `shownFault`, the function every shown text is judged by, through `readShortLine`:
  there is no second copy of the character or markup checks, and a SHORT line is prose, so it is
  not cut to ASCII as a check line is. The picker also refuses any other line starting `SHORT:`
  in the question, which he would read as the entry's and the entry could not carry.
  Two things are settled before he is asked, because the entry is written after (L667). Whether
  the entry needs a SHORT line: a rule too long for the index line with none carried is refused,
  or his answer would cover an entry that can only be written with a line he never saw. And the
  line's length: the picker is asked before the lesson has a number, since `claude-sync
  next-lesson` reserves the number it prints and is run only on his approval, so the text is held
  to `MAX_SHORT_TEXT`, 151, which is the index cap of 160 less `- L1000. `, the prefix of the
  longest number in use (bands start at 501 on the work MacBook and 1001 on the personal one, and
  five digits start at 10,000, where `addsLesson`'s count of the whole index line still refuses).
  Chosen over two other numbers: 154, the most that fits under any number, approves lines that
  then cannot be written under the number the lesson gets, which costs Dan a second question; 150
  is safe to 99,999 and takes one more character from every line today. Measured 2026-11-20 over
  the lessons file, through the mod's own functions on a copy rg made: of 895 entries 737 carry a
  SHORT line and all 737 are in the shape the picker takes; laid out as the picker shows them (the
  rule as one paragraph, a blank line, the check line, the SHORT line) each fits the 20 rows and
  1,500 code units, the tallest (L441) at 12 rows, or 16 beside a check line of 300 characters;
  `shownFault` refuses one, L731's, which names two placeholders in angle brackets outside
  backticks, as its rule does inside them; 39 have text over 151 (38 of 152 under a three digit
  number, one of 154 under a one digit number); and of the 158 entries with no SHORT line, 6 have
  a rule of 152 to 154 characters, which the picker would now ask a SHORT line for. Of the lesson
  pickers in the transcripts this Mac kept, 8 calls, all answered Add to LESSONS.md, all 8 would
  be refused: each rule is over 151 (202 to 434) and no picker showed a SHORT line, because none
  could. That is the new requirement, not a fault in them. With a SHORT line of 151 characters
  added, those 8 questions take 11 to 14 rows.
  The independent review of #3320 (2026-11-20, at 4cc48e4af6) found four ways the line a session
  loads could still differ from what Dan read, and each is closed. First, and blocking: with no
  SHORT line the index renders the entry's bold span, and nothing held that span to the rule, so
  under an approval for one sentence an entry went through whose bold closed after six words, and
  those six words were the lesson every session loaded. Such an entry is now taken in one shape
  only (`wholeRuleInBold`): `- **`, the number and the whole rule, the closing marks at once, and
  no other bold mark, with no line of spaces in any entry, since the index stops reading a wrapped
  rule at one. The mod requires that shape and keeps no copy of the generator's reading. Sharing
  one reading was ruled out: it means changing `claude-sync` for a mod's sake or copying its awk
  into the mod, where the copy drifts (L370). The proof is `tests/test-lesson-index-line-shown.sh`,
  which cuts `lesson_entries_render` out of `claude-sync`, runs it over the entries listed in the
  mod's `tests/index-lines.ts` and holds each rendered line to the text he was shown, while the
  mod's own suite holds the mod to the same list. Second: the approved Edit could put its entry
  inside another entry, where the new entry took that entry's SHORT line as its own. The entry
  must now land at an entry boundary (`boundaryFault`, `lessonPlaced`): above it an entry's last
  line or a section heading, and below it, as the next line that is not blank, an entry's first
  line, a section heading or the end of the file. Third: a For good could still approve an Edit
  that adds or changes a lesson entry, under a question of the session's own wording that held
  none of the entry. An Edit or Write to `~/.claude/LESSONS.md` that adds or changes an entry is
  now refused, in words that send the session to the lesson picker, and no question waits on it
  (`entriesTouched`, `pickerOnly`, `lessonEditBy` in register.ts). An entry is every line the
  file's reader gives it, down to the next entry or section heading, and the check reads the file
  as it stands on every send, so a For good given earlier is not taken either. Nor do Dan's own
  words that make a save permanent ("from now on", "always" leading a sentence): the lessons review
  at the push found that route still open (L450), since such a call went on before the lessons file
  was read, and `saveCall` now keeps a call that touches an entry out of the saves his words
  approve. Changing an entry
  already in the file therefore takes the lesson picker for the entry as it should read, then the
  old one taken out and the new one added. Fourth: length was counted in UTF-16 code units, where
  the index cap counts bytes, so 151 accented letters passed the picker and made a line of 311;
  it is counted in bytes now (`indexLength`), the cap still 151. And a line that reads as a SHORT
  line once its markdown is drawn, in bold, in a list or in a quote, is refused in the question
  and in the entry (`readsAsShort`). Counted 2026-11-20 in the transcripts this Mac kept: 2 Edits
  of the lessons file were ever approved For good, both adding a whole lesson entry, which is the
  route now closed. Left as they were by this change: a write that touches no entry (a section
  heading, an entry taken out whole, text above the first section) and a checkout's
  `payload/LESSONS.md`, which the lesson picker does not cover. Both went to #3343 with a shell
  command that writes the lessons file. That command was built first, below, and #3343 closed on
  2026-11-27 with a guard on the merge (pull request 3580): a pull request that adds, changes,
  removes or moves an entry in a checkout's lessons file is held until Dan has answered for it.
  A section heading and text above the first section are not asked about there either.
  Not built, and Dan's to decide (#3320's open questions): deriving the SHORT line from the rule
  by a fixed rule, so that nothing is free to differ; and reading the 737 SHORT lines already in
  the file against their rules once, since none was ever shown.
  The first of the three left on #3343 is built (2026-11-20): a shell command that writes
  `~/.claude/LESSONS.md` is refused, with no For good offered and Edit or Write named in its
  place. It cannot be sent to the lesson picker, which is what the issue asked first: the mod
  reads which files a command writes, never what it writes to them, so nothing could hold the
  entry to what Dan read. It is decided from the one judgement of the command (`lastingTargets`,
  then `lessonsByShell`), never a second reading of it, so each way mod-kit's reader finds a
  write of that file counts alike, a file handed to a script and one named by its path beside a
  write the reader cannot follow included; those two may only read it, and the refusal
  (`byShellOnly`) says which it found and how a read is sent. The issue's open question, whether
  a write can be told from a read without refusing reads, is answered by that reader: 17 reading
  commands run unasked in the suite and 19 writing ones are refused. A For good already standing
  for the command is not taken, and `saveCall` keeps it out of the saves Dan's own words approve.
  Deliberately not refused: a `LESSONS.md` the reader can place nowhere (`$S/LESSONS.md` through a
  variable only a command's output or a condition sets, a bare name in a patch's prose). A first
  build refused those too, and two cases already in the suite became refusals with no way through:
  the copy of a checkout's lessons file into a scratch folder (#1241) and a patch whose message
  says LESSONS.md (#1883). They are asked about as before. Also out of reach: a removal, which
  the reader counts as no write, and a script that writes the file with no word of the command
  naming it.
  The second is built (2026-11-21), as Dan decided on the issue on 2026-11-20 ("For good, held to
  facts": "The For good question stays, and the mod refuses it unless it names each entry removed
  or moved, by number, and each heading changed. No new picker."). A write that touches no entry's
  words is still asked For good, and the question is held to what the write does. `lessonFacts`
  reads the file as it is and as the write leaves it, in the one walk `entriesTouched` uses
  (`lessonLayout`), and gives the entries taken out whole, the entries left word for word under
  another heading, and the headings taken out or added. Four things were left to the build, each
  decided toward the stricter reading and recorded in the pull request:
  - How a name is judged (`unnamed`). A number is a whole token in its own case, so `L17` is not
    named by `L174`, `XL17`, `L17th` or `l17`, and a range names its two ends only. A heading is
    its text after `## `, less the white space at its ends, between double quotes: without the
    quotes "Data safety" was named by any question holding "Data safety net". The mod checks that
    a name is in the question and cannot check what the question says about it.
  - Which entries a heading change moves. A heading is read as renamed when every entry that stood
    under the old one stands under the new one and nothing else does; both names are named and its
    entries are not, since they stay together in the one file the rename renames. Every other
    entry whose heading changes is named: under a heading added above it, left by a heading taken
    out, or in a section whose entries did not stay together. Naming every entry under a renamed
    heading was the stricter reading and was not taken, for two reasons. The issue's own account
    (the comment of 2026-11-20 he chose from) sets the two apart: a rename "renames a file every session imports",
    and an added heading "moves every entry below it into another file". And it would not last:
    measured 2026-11-21, the numbers of the largest section's 208 entries take 1,227 of the 1,500
    code units a question may hold, so they fit today with little room for the sentence, and stop
    fitting as that section grows, after which its rename could be asked only by moving its
    entries out a few at a time. It is one condition in `lessonFacts` (`carried`) if Dan wants
    every entry named.
  - Text that is no entry's and no heading (above the first section, or between a heading and its
    first entry) needs no name. The file's reader gives it to no index and no session loads it,
    Dan's decision names entries and headings, and it has no number or heading a question could
    be held to; a fixed phrase would show only that the session typed the phrase. Blank lines and
    a change of order inside a section, or of whole sections, are not held either.
  - Asleep it is what any save is: noted for the morning report and refused, with nothing asked.
    The note says what the write would take out, since an Edit's new text says nothing of it.
  The answer is held to the same facts as the question, wherever an answer is taken. The approval
  keeps the question Dan read (`asked`), and `takeApproval` takes it only when that question names
  what the call does to the file as it stands when the call is sent, so a For good stored before
  this rule, or given while the same Edit took nothing out, covers no removal; the refusal says
  first that his For good does not cover it and what its question lacked, and his next answer
  about the same save replaces it. The `isApproved` noun answers the same way. His own permanent
  words cover such a write only when they name the same things (`saveCall`, L450): under "from now
  on" an unnamed removal went on unasked, the route #3320's review found open for an entry added.
  Two refusals have no question: a lessons file that could not be read, since what the write
  would take out cannot be told (`cannotHold`, L345), and a heading that could not be shown to Dan
  as it is written, which no question he could read can name (`cannotName`, L665). The second is a
  dead end for a heading already in the file; setting such a name aside from the shown check, as
  a file's own name is, would end it and is an exemption for Dan to decide.
  Any other write that touches no entry is asked about as before. The approval is
  used once; a write that does not land gives it back for the rest of its
  time, so the corrected write is not asked about either, and a refusal by another guard is said to
  Dan and recorded, so its lapse never calls it unused (#764). A For good approval is spent the same
  way, only once its write lands (#1691): an Edit or Write that errors, or that a guard beneath
  refuses, gives it back for the same call sent again; a shell command that ran and failed spends
  it, since it may have written part of what it does. A shell command another guard stopped at the
  permission check, after this mod's check had passed it on Dan's answer, never ran, yet reaches the
  tool.call hook as an errored result with no deny, exactly as a command that ran and failed does
  (#3811, where the area check's hold on an approved command cost Dan the same picker twice). It is
  read as stopped, and the approval given back, only on a guard's word: this mod's own check heard
  the check beneath refuse, or the card mod-kit keeps for the call carries `blockedBy`, which only
  `$.modkit.blocked` sets and `$.modkit.card` refuses. Rejected: reading the refusal's words, which a
  command's own output can print; and the card's title, which any mod's card can carry. A guard above
  this mod that refuses without the blocked card, and a refusal that is no mod's (the permission
  prompt, auto mode's check), still spend the answer. The same holds for a removal's answer and for
  the index line's cover. Project memory instead and Skip
  approve nothing, and a subagent's picker records nothing.
- **A run that only hands a memory file to a script has a question of its own** (#3811, built
  2026-12-02). Since #1592 a lasting memory file handed to a script as its argument, and since #3323
  one handed to a program the write reader does not know, is asked about, because what the script
  does with it cannot be read before it runs. It was asked about as a save: "Save to X for good",
  with For good, Just this session and Not at all, and a result saying "Saved to X", though nothing
  the mod read said anything was saved (seen on 2026-11-26 on a ranking script handed
  `payload/LESSONS.md` that wrote only to the scratchpad). Dan decided by picker on 2026-12-02 at
  12:54 PM ET, to "How should the guard ask about a run that only hands a memory file to a script?":
  "Its own question (Recommended)". Such a run gets a question of its own with the answers Run it
  and Do not run it; after the run the result says Ran, never Saved; and the guard still stops and
  asks every time.
  - What counts as such a run is what the mod could already tell: a Bash call whose every lasting
    memory file was found only as an argument of a script or of an unknown program (rules.ts
    `lastingFiles` puts those in `handed`; `onlyHands`). A command that also writes a memory file by
    its own words, or mentions one beside a write its words do not name, is a save and keeps the
    save question unchanged. Which runs are asked about did not change at all.
  - Run it covers that exact command once, for the ten minutes an answer already lasts. There is no
    For good and no Just this session for a run. Do not run it, a typed answer, an answer of the
    save's question, no answer and a dialog that closed by itself let nothing through.
  - The two answers never stand in for each other. The approval carries `run`, a run takes only an
    approval that carries it and a save only one that does not (`takeApproval`), so a For good given
    while a command wrote a memory file does not let it through once it only hands one to a script,
    nor the other way round. A Run it gives no cover for an index line, and `isApproved` answers
    false for it.
  - The answer is kept or spent by the code a For good's is (the #3811 rule above): given back when
    a guard stopped the command before it ran, spent by a command that ran, failed or not.
  - The picker is the mod's own: the header "Run command", the two answers, and after Claude's
    sentence what the mod measured ("A script is handed X and may change it: what a script does with
    a file cannot be read before it runs."). Every notice names the thing one way, "the command that
    hands X to a script" (or to the program, by name), and none calls it a save.
  - Rejected: not holding such a run at all, which was never offered to him, since it would let any
    script that is handed a lasting memory file write it unasked. Rejected in the build: letting a
    For good already given for the same command stand for Run it, and giving Run it the index line
    cover a For good on a memory file gives, since Dan answered about one run and no save.
  - The refusals that ask Dan nothing say a run too. Dan decided by picker on 2026-12-02 at about
    4:58 PM ET, to "How far should this pull request go?": "1.1 Two refusals here, report next
    (Recommended)". A subagent's run and a run while he is asleep are refused exactly as before and
    open "Not run"; the main session is told of a background loop's run as a command that did not
    run; and asking under the id of a run's question that no longer waits is answered "No run is
    waiting". One predicate (`isRun` in register.ts) says which calls these are, and the words live
    with the run's others in rules.ts. The note handed to scope modes for the morning report keeps
    its kind, `save`: how the report words such a command is that mod's, and has its own issue
    (#4201).
  - Left as it was: Dan's own words that make a rule permanent still let such a run through unasked,
    now said as "Ran".
- **For good on a memory file covers its one index line** (#1794, built 2026-10-26; Dan, the same
  day, asked again about the line linking a file he had just approved: "didn't I already give
  permission to save this? how is this different than the last one?"). L330 again: the index line
  is part of the save he answered. Once a For good save of one file directly in a project's memory
  folder lands, the mod records a cover: that folder's `MEMORY.md`, the file's name, and the
  approval's own lapse time, so the window is the one Dan's press opened, never a fresh one. The
  write it lets through, once, is one whose only target is that index and which leaves it as it is
  now with exactly one line inserted at a line boundary, whose one markdown link is to the file by
  its name; nothing else changed (rules.ts `indexLineAdded`, `linksOnlyTo`). Judged by every route
  the mod judges: a Write's content and an Edit's result (the same `editedFile` the lesson approval
  reads), and a shell append, read with mod-kit's own readers as one command only: `echo`, `printf
  '%s\n'` or `printf '<text>\n'` of text quoted whole, or `cat` fed a heredoc (quoted, or holding no
  `$`, backtick or backslash), with `>>` into the index and no other redirect, pipe, command or file
  written (rules.ts `shellAppended`). Since #2216 (after `printf ... >> MEMORY.md; tail -1
  MEMORY.md` was asked about twice in #2181) that append may be followed by one plain read of the
  index and nothing more: after `;`, `&&` or a new line, `tail` or `head` with at most a line count
  (`-1`, `-n 3`, `-n3`), `cat` with no option, or `wc` with at most one of `-l`, `-w`, `-c`, `-m`,
  naming the index alone by its absolute path (bare, or quoted whole) or by a bare `~/` (rules.ts
  `readBack`). The append before it is judged exactly as it is alone. Still asked about: any other
  second command or more than one, a read with a redirect, pipe, `tee`, substitution, glob,
  variable, backslash, here doc or `..`, a read of another file or of the index and another, `tail
  -f` or any other option, a reader led by `sudo`, `env`, `exec`, `!`, a group or an assignment,
  `||` or `&` between the two, and a read before the append. Anything else to `MEMORY.md` (a
  second line, a changed line, a line linking another file, another folder's index, `tee -a`, a
  write after the window, a write before the memory file is saved) is asked about as before.
  Chosen: the cover is made when the memory file's save lands, not at the press, so the line can
  never point at a file that was not saved; and it lapses in silence, since Dan never answered about
  the index and a toast saying it went unused would be noise. A write of the line that does not land
  gives the cover back for the rest of the window, as an approval is given back; a shell command
  that failed spends it. A Bash For good covering more than one file, and Dan's own permanent words,
  record no cover. What Claude is told with the save follows the index as it is when the save lands
  (#3506, after a session told the line "may be added" read that as leave to rewrite the line already
  there, 2026-11-23): an index with a line whose one link is the file (`linksOnlyTo`) is said to link
  it already, with a change to that line asked about; one with no such line, or none yet, is offered
  the line; one that is no ordinary file, fails to read or does not answer in the time the hook gives
  its looks gets no word about the line either way, since whether it already links the file could
  not be told, and the guard covers no line written to an index it cannot read. Only the words
  changed: the cover is recorded as before in every case. The noun (`isApproved`, #1483) does not answer for a cover: its one caller asks
  only about the lessons file.
- **What Dan reads as the rule:** Claude's own plain sentence and the file (#777). The band showed a
  new file's whole text, the lines a rewrite adds, an Edit's new text, or a Bash command as written,
  which for a heredoc or a script was unreadable.
- **Just this session** rides the system prompt's memory section, assembled afresh for every
  request, so a compaction keeps it; it is dropped at session end and on /clear. The rule kept is
  Claude's plain words after the file in its question.
- **Each save waits under its own id** (the refused call's), which the dialog's `metadata.source`
  names, so an answer applies only to the save it was asked about (#705). The same save refused
  again waits under the newer id alone.
- **Asked beneath every guard** (#705). The question is asked from `classic.PreToolUse`, which the
  engine raises beneath every mod's `tool.call` hook, so a save the style check, the secret guard or
  no build refuses is refused before Dan is asked, whatever order the mods load in, and he is never
  asked to approve a save that cannot land. Since #707 it asks only after the settings hooks beneath
  it have decided too, so a save the payload write gate refuses is never asked about either. Since
  #738 the call Claude sends again after For good is judged by every one of them again, as any call is. The skip for Dan's own permanent words stays a
  `tool.call` hook, the one place the saved result can be read, and passes the save down through
  every other guard all the same.
- **Every shell route** (#705): a Bash call is read by mod-kit's one reader of what a command writes
  (`$.modkit.writes`), which follows a `cd` before a relative path and resolves a copy into a folder.
  A write its words do not name (a patch, an inline script, a script on standard input) is judged by
  the lasting memory its text, and any patch file it reads, mentions. A patch is read only for the
  lines naming the files it changes (#1883: a git apply changing five code files was refused as a
  save to `LESSONS.md`, which the patch named only in a changed line of another file): its `diff`,
  `---`, `+++`, `***`, `Index:` and rename or copy lines, in a patch file and in a quoted heredoc
  feeding the patch alike. One with no such line, an encoded mail, and an unquoted heredoc (which
  the shell may expand into a header) are read whole, as before. A copy into the memory folder
  itself counts; a file in a temporary folder (`/tmp`, `/var/folders`, the session scratchpad) loads
  into no session, so it does not, unless it is in a git checkout there (#726: a session started in
  a repository or worktree cloned under `/tmp` loads its `CLAUDE.md`), found by mod-kit's walk for
  a `.git` entry. A temporary path built from a variable cannot be looked for, so it counts, and a
  disk that cannot answer refuses the save.
- **A target the words cannot name** (#743, decided at build 2026-10-05). `F=<memory
  folder>/MEMORY.md; printf ... >> "$F"` appended to `MEMORY.md` unasked: the reader gave the
  target as `$F` with no path, judged by its file name alone, and the command's own text, which
  names the file, was read only for a write the words do not name at all. Now:
  - mod-kit's write reader reads a variable the command set before the write (`F=path`, `export
    F=path`, `declare -x F=path`, one built from another it set) as its value, a `cd` between them
    followed, so the question names the real file. Where it cannot be sure it leaves the variable as
    written: a value from a command's output, one a loop or `read` sets, one given two different
    values (the reader cannot tell a `;` from an `&&`), and every value once an `eval` or `source`
    may have changed it.
  - A target the words still cannot name (a variable, a command's output such as `"$(ls ...)"`, a
    pattern), and one the reader followed through a variable to a file that is no lasting memory, is
    judged like a write the words do not name: asked about when the command mentions lasting memory
    anywhere, the assignment `F=<path>` included, and the question shows the file it mentions.
  - Since #1241 (2026-10-16), one exception: a write through a variable the command fixes for
    certain is judged by where it lands, since `S=<scratchpad>/sf; cp payload/LESSONS.md
    $S/LESSONS.md` was refused twice as a save. Certain is read by the guard itself, never taken
    from the reader alone (whose value can be one a conditional set): the command opens with
    statements made only of assignments, ended by `;`, a new line or `&&`, one giving the variable a
    plain absolute folder or one under home by an unquoted `~/` (no quote, space, glob, substitution or `..`); the variable is named
    nowhere else and read only whole; no `eval`, `source` or `.` runs text; it is no variable the
    shell changes itself (`$_`, `REPLY` and the like); and the path that gives matches the reader's.
    Anything else is judged as above. The gap left: a shell function from the profile, run by name,
    that sets the same variable, which no reader of the words can see.
  - **Chosen: when the command mentions no lasting memory anywhere, the write goes through.** Asking
    is the harmless side for one save, but this question would name no file, since there is none to
    name, and would come on Claude's routine writes (`>> "$LOG"`, `> "$tmp"`, `tee "$out"`) many
    times a session; a question that comes that often and names nothing gets answered For good
    without being read (L36), which costs the real save its question. The gap it leaves is narrow:
    each Bash call starts a fresh shell (a variable exported in one call read as unset in the next,
    measured 2026-10-05), so a path to memory reaches a command only through a word in it, and every
    word is now read. What stays outside is a path the command takes from a file or the environment
    without ever spelling it (`F=$(cat where.txt)`), which no reading of its words can see.
  - A path spelled out, or under home by `$HOME`, is judged by that path alone, so a backup of
    `CLAUDE.md` (`cat ~/.claude/CLAUDE.md > notes.txt`) is still no save. The other way round is
    the known over reach: `cat ~/.claude/CLAUDE.md > "$OUT"` is asked about, showing the file it
    reads, which is the harmless side.
- **A sentence a program writes is not a target** (#940, decided at build 2026-10-08). A python
  heredoc that wrote only a test script was asked about as a save to `~/.claude/CLAUDE.md`: a
  comment it added named that file in a sentence, and since the program held a `$` and backticks,
  mod-kit could not name the file it writes, so every mention in the command counted (L673). Now:
  - In a python program that only writes files (mod-kit's verdict, which reads a process first), a
    mention in a comment, or in a plain string that goes on past it, is text, and is not read as a
    target. A mention a quote closes is still a path, whether a string of its own
    (`open('~/.claude/CLAUDE.md', 'a')`) or one inside code held as text (an `exec`'s, a shell line
    written out), and so is any mention in an f-string, whose braces hold code. A quote closes a
    path only when it ends the string holding the mention, or when the same quote opened a stretch
    inside that string that is the mention itself or starts where a path starts (`/`, `~/`, `$`).
    A quote that only ends a quoted sentence inside a longer string closes no path (#3082: a
    measuring script's `{"C": "could move to LESSONS.md"}`, held in a `'''` string, was read as
    naming the lessons file, and an edit of the script was held). The program is found
    in the command as written and the mentions blanked there; one that cannot be found as written
    is read whole, as before.
  - Only a program the shell cannot have changed: on standard input from a quoted heredoc, or one
    holding no `$` or backtick. In any other the shell may have run what a sentence holds
    (`"$(cat x >> ~/.claude/CLAUDE.md)"` or the same in backticks, in an unquoted heredoc), so it is
    read whole. So is a program that runs a process, which may hand a sentence to a shell, and
    every other language. Reading the unquoted heredoc whole mattered beyond this rule: mod-kit's write reader did not then
    report a write made by such a substitution, so the mention was the only thing that caught it,
    and a test holds the unquoted case asked about and the same words under a quoted delimiter let
    through. Since #965 the write reader reports it too (above, under the write reader). A
    backtick is no quote in python, so one closing a mention (markdown in a sentence) leaves it text.
  - **Chosen: read from the text, not from what the program does with it.** A path cut out of a
    longer string at run time (a split, a slice) is not seen; tracing values through a program is
    not something a reading of its text can do, and every route that names the path as a path is
    still asked about.
  - A file taken from what the command mentions, because its words do not name the file it
    writes, is said to be that in the refusal: "this may write lasting memory (X): its words do not
    name the file it writes, and they mention X", with the way out for a misfire (make the change
    with Edit or Write on the file it really writes, which is judged by that file alone). A file
    the words name is said plainly, as before; what a patch file names is what it writes, so it is
    said plainly too.
- **The permanent words** (#705) count only as an instruction to Claude in Dan's own message, typed
  or from his phone: "from now on" anywhere, "always" or "never" leading the message, a sentence, a
  line or what a colon introduces (after an opening word such as "ok", "also" or "and"), or after
  "please", "you should" or "you must"; "remember" as a request in the same places. Read anywhere,
  "never mind the screenshots" and "it always fails" skipped the question (#705); "and", "but",
  "so", "should" and "must" inside a sentence lead narrative ("It ran and never finished", "that
  should never take this long"), so they count only as a sentence's opening word (#726). Words limiting it to the moment ("for now", "today", "this
  time", "this session") win, since saving without asking is the harm and asking is not.
- **Claude Code's auto-memory writer goes through tool calls** (the spec's check at build, #705).
  In 2.1.289 the post turn extractor runs as a forked query (`querySource: "extract_memories"`)
  whose saves are Write and Edit tool uses, and the engine's declaration names its memory fork among
  the loops whose calls raise `tool.call`, carrying an id no agent list names. Since #777 its saves
  are refused, never asked, and the main session is told what it would have saved (above).
- The band look (mod-kit's `$.modkit.question`) had no other caller, so it was removed too (#796).

### A removal is asked about in a question of its own (#3402)

The mod judged only the files a command puts content into, so a shell command that deleted a
lasting memory file, or moved one away, ran with no question. Measured in the mod's suite on
2026-11-22 before any change: `rm`, `unlink`, `shred -u`, `gzip`, `rm -r` of the memory folder,
`find -delete` and `mv` away each ran unasked, for every kind of lasting memory file.

- **What counts.** A change mod-kit's write reader reports as a removal (`changes` with
  `does: 'remove'`: rm, unlink, rmdir, a mv's source, find -delete, shred -u, a packer's source)
  whose words name a lasting memory file or match one: a path, a path through a variable the reader
  follows, a pattern (`rm *.md` is judged by the lasting memory names it may match in the folder it
  lands in, `rm <memory folder>/*.md` by the folder), a find -delete limited to a lasting memory
  name. A folder taken whole counts when it is itself lasting memory (the memory folder), or holds
  the memory under home: a project's records under `~/.claude/projects`, that folder, or
  `~/.claude` and anything above it. A target the words cannot name is judged by the lasting memory
  the command mentions, exactly as a write is (`lastingFiles`), and said as a guess.
- **A file emptied in place counts too.** `truncate` and `shred` leave the file and take what it
  held, which the reader reports as a change that truncates (`does: 'truncate'`). It ran unasked
  with the first pass built (measured 2026-11-22). It is asked about as a removal is, said as
  emptied: "Empty <file>: <why>?", then "The file stays, and what is in it is cut short or wiped."
  and what git holds, with the answers "Keep as is" and "Empty". A file the same command empties
  and then removes (`shred -u`) is one deletion.
- **A folder the reader cannot limit.** For `rm -r <folder>`, a `mv` of a folder and what a
  `find -exec` hands to rm, the reader reports a removal under the folder with no names (it carries
  a find's `-name` for `-delete` alone). The lasting memory the command names under that folder is
  then taken as what may go: a path spelled out where it is under the folder, a bare name where it
  would sit at the folder's top, which is where the disk is asked. It is said as a guess.
  `find . -name CLAUDE.md -exec rm {} +` ran unasked before this (measured 2026-11-22).
- **The disk decides the rest.** A file that is not there is no removal, so `rm -f CLAUDE.md` in a
  folder with none is not asked about. A folder above the memory under home counts only for what is
  found under it. A disk that cannot say whether a file is there fails the hook, which fails
  closed. One that says a path is there and cannot say what is at it does not: the removal is
  still asked about, without the sentence that it is a whole folder, and a move onto such a path
  is said as replacing what is there.
- **The question is the removal's own** (the issue's first open question, settled by the building
  session, not by Dan). It is tied to the call by the same `metadata.source` a save's question
  carries. Claude's sentence names what goes and says why; the mod adds, as Dan is asked, what it
  measured: where a move puts the file and whether one is there already, or whether git can bring a
  deleted or emptied file back (`git ls-files` and `git status` on the file: held unchanged, held with changes
  since its last commit, not held, or not readable, which is said as not readable and never as
  held). The header is "Memory file" and the answers are "Keep as is", first, and "Delete", "Move"
  or "Empty". None of a save's words or answers appear in it (L9, L180), nor in its refusal when
  the answer cannot be read, which said "Not saved" until 2026-11-22 and says "Not deleted", "Not
  moved" or "Not emptied" and that nothing was.
- **The two approvals never stand in for each other.** A removal's approval is a record with
  `removes` (what goes, how, where to, what git held), and lets through only the same call removing
  exactly that with the same consequence (`coversRemoval`), so a removal whose consequence changes
  after Dan answers is asked about again: what git holds of the file, where a move lands and
  whether a file is there, what a folder holds, the names a find is limited to. What is in a file
  is not compared, so a file git does not hold can change after he answers and still go. A save's approval carries no `removes` and lets no removal through;
  an approval with `removes` lets no save through, and `$.askBeforeSaving.isApproved` answers false
  for it. Dan's own permanent words ("from now on") cover no removal. A subagent's removal is
  refused and never asked about, as its save is, and one that takes files away in more than one
  way is refused in words that say each way, never all of it as a deletion.
- **One question per command.** A command that removes lasting memory and also writes lasting
  memory other than where its move lands, or that takes files away in more than one way (one
  deleted, another moved or emptied), is refused whole with no question waiting, and each part is
  asked about when sent by itself. A lasting memory file moved onto another is one move question,
  which says the file there is replaced.
- **The same rule again as Dan would be asked** (lessons review of #3430). What a command does is
  read from the disk when the call is sent and again when its question arrives, and the two can
  differ though the command's words are the same: a file its other half takes away has arrived, or
  the patch it applies has come to name lasting memory. Measured 2026-11-22 at e369a51a35, where the answer
  applied neither refusal: `rm CLAUDE.md && mv AGENTS.md /tmp/A.md`, first sent while AGENTS.md was
  absent, was put to Dan under Delete with "Deletes" said of both files once it had arrived, and
  his Delete ran both halves; `rm *.md && git apply fix.patch` was put to him as a plain deletion
  after the patch came to name a memory file, and the call was refused whole only once he had
  answered. So the answer asks the one rule the first check asks (`splitBy`), and the lessons file
  by shell with it, and such a command is refused before Dan reads the question, saying what it
  does now, with nothing left waiting. The approval's `files` are those of the first check that
  are still written as he is asked, never more.
- **The lessons file by shell stays refused.** A command that removes lasting memory and also
  writes the lessons file by shell (`mv CLAUDE.md ~/.claude/LESSONS.md` among them) was refused
  outright before #3402, with no question waiting (#3343). With the first pass built it had become
  a Move question Dan could approve (measured 2026-11-22), so such a command is left to the save
  side, which refuses it as before: no Move or Delete approves what no For good could.
- **A move into a folder is a move, whatever names the files (#3478).** The count for #3430 found
  a past command that moved 28 notes out of a memory folder into an archive folder with one `mv`
  and a brace pattern. mod-kit's reader names a write's `sources` only where a path names them,
  and a pattern has no path, so such a removal had nowhere to go and read as a deletion. Measured
  on main through the whole mod on 2026-11-22: into a folder outside the memory folder it was
  asked about as "Delete", with "once deleted it cannot be got back from git"; into a folder
  inside the memory folder it was refused whole as a deletion beside a save, with no question;
  and a note moved onto a folder with no trailing slash was said to be one that "can be moved
  back" whatever the folder held. The reader now marks the removal a `mv` makes with where that
  `mv` puts it (`to`: the folder it lands inside, or the one name it is moved onto), and only
  where the command, read whole, leaves the file there (the next entry), so `rm <pattern>; mv
  <pattern> dir/` and `cp other/*.md backup/ && rm <pattern>` stay deletions. Linking the two in
  this mod by
  matching words would have called that last command a move. A file named outright is said by
  the path it will have, with a trailing slash on the folder or none ("It goes to
  <folder>/<name>"); a pattern or a guess has no one path and is said by the folder ("Each goes
  into the folder <folder>"). What is replaced is read from the disk: the file of that name in
  the folder, or for a pattern each name it can match that both folders hold; where the folder
  cannot be looked at the question says so and claims neither.
- **"Can be moved back" is said only of a command that, read whole, leaves each moved file where
  the question says it goes (#3478, the review of its first pull request).** As first built, the
  mark was dropped only when the same spelling of the same thing was removed again. Measured
  through the whole mod on 2026-11-22: `mv <memory>/{a,b}.md <folder>/ && rm -rf <folder>` was
  asked about as "Move ... can be moved back" where main asked "Delete", and so were a later `rm`
  of the files there, `shred -u`, `find -delete`, `truncate`, a redirect over a moved file, a
  second `mv` of the folder followed by `rm`, and `mv <memory>/*.md <a folder that is not there>/ ;
  rm $HOME/<the same folder>/*.md`, where the mv fails and the rm deletes every note. A guard that
  words a deletion as something that can be undone has failed in the costly direction. So the
  reader settles the mark once the whole command is read (mod-kit's `settleMoves`, and the list
  under `to` above), comparing places as paths and counting a pattern as its whole folder, since
  no name in a folder can be shown not to match one. Whatever it cannot be sure of takes the mark
  off: a variable or a substitution in another command, a loop's value, text handed to eval, a
  program it does not know handed a file, a script, an inline program, git. With the mark off the
  mod says what main said: a pattern is a deletion, and a file named outright is the move its
  write's `sources` make it. `onto`, which has the disk asked whether the one name a file is moved
  onto is a folder, is set only with the mark, so `mv <note> <folder> && echo x >
  <folder>/<note>` is refused whole as it was on main (the echo's write is a save of its own).
  A command that deletes one memory file and moves others by a pattern in the same folder is one
  Delete question, as on main: the pattern cannot be shown not to match the file deleted. A `mv
  -n` with neither `-f` nor `-i` is never said to replace a file: where one of the name is there,
  the question says the file stays where it is. Given `-f` or `-i` as well, in any order, it is
  said to replace one, since mv obeys whichever of the three comes last. Left as on main, and
  recorded: a note named outright that is moved and whose folder the same command then removes
  is asked about as main asks, as the move its write's `sources` make it. A pattern moved into a
  folder that is not there, where the mv fails and nothing happens, was said to be one that "can
  be moved back" until the third review; it is now the deletion main asked about, unless the command
  makes that folder first (the entry for the third review, below).
- **Two names for one folder are one place (#3478, the second review).** Comparing places as
  paths misses a folder that has two. Measured through the whole mod on 2026-11-23, 8 commands
  of 8: `mv <memory>/{a,b}.md /tmp/zz/ && rm -rf /private/tmp/zz` was asked about as a move that
  "can be moved back", since macOS keeps `/tmp`, `/var` and `/etc` as links into `/private`, and
  so was any linked folder (`mv ... ~/Desktop/link/ && rm -rf ~/Desktop/archive`), a link the
  command makes itself, and `rsync --remove-source-files` run on where the notes went. The
  second round settled the mark a second time against the disk, taking each place to its real
  path; the third took that out (next entry), since it had no deadline on its look and still
  missed a path climbing out of a linked folder with `..` and another case of a name. What stays
  in mod-kit: `/tmp`, `/var` and `/etc` are folded onto their `/private` names in the reading by
  words, and a command that makes a link (`ln`, `link`) or an rsync told to remove what it sent
  is unsure by its words, so the mark comes off. The reader gives no removal for such an rsync,
  which also means `rsync --remove-source-files <memory>/ <elsewhere>/` alone is not asked about,
  on main either (recorded).
- **A move is worded as one only when nothing beside it could change a file (#3478, the third
  review).** Each of three reviews found a deletion still said to be a move, each by a new
  spelling of one place: the folder removed, `/tmp` against `/private/tmp`, a link, `..` out of a
  linked folder, another case of a name. Comparing where two paths lead cannot be finished, so
  ask before saving no longer rests on it. Its `moveAlone` (in `rules.ts`) turns the rule round:
  a move of lasting memory is worded as "Move ... can be moved back" only when the command's text
  is plain commands one after another (no substitution, redirect, pipe, background job, backslash
  or `$` but before a plain name), there is exactly one `mv`, typed as such with only the options
  it reads, no word climbs with `..`, and every other command is on `CHANGES_NO_FILE`: `mkdir`,
  `ls`, `echo`, `cd`, `pwd`, `test`, `[` and `true`, the one list, kept short on purpose. Before
  the mv only, a `cp` of one file to one place where nothing is yet is allowed too, which is the
  issue's own backup of `MEMORY.md`. Anything else gets the question main asks, so the list only
  ever chooses between two wordings of a question asked either way. The place a moved file lands
  must be there now, or be made by a plain `mkdir` earlier in the command (a relative one only
  where no `cd` stands before the mv). Every look at the disk this rests on shares one bound,
  `MOVE_LOOK_MS` (2 seconds): a look that fails or runs late drops the move wording, and the
  question is read again as main reads it. mod-kit's own disk settling (`settleOnDisk`) went with
  this change, so `$.modkit.writes` asks the disk nothing. Measured over 109 commands against main
  and the second round's head: the same commands stop on all three, and none worded as a move here
  loses a file. A repeat archive whose backup name is already taken gets main's wording.
- **A word of the mv is trusted only where the reader places it as the shell does (#3478, the
  fourth review).** Two faults were left, both where the mv's own words land somewhere other than
  read. One: names were compared exactly, and this Mac's disk holds `Notes.md` and `notes.md` as
  one file, so a pattern moved into a folder holding the other spelling replaced it unsaid.
  `replacedBy` now compares names folded for letter case and for the Unicode form of an accent,
  on every disk, which can only add a "replacing". Two: a word not from the root (`/`, `~`,
  `$HOME`) is read in the folder a `cd` leaves, and a cd can fail with the mv still run (zsh
  refuses `cd <folder> x`, both shells refuse `cd -s <a link>`, and `! cd <no such folder> && mv`
  runs the mv) or go elsewhere (`cd sub` with CDPATH set). So `moveAlone` trusts such a word of
  the mv or of a copy only where no cd stands before the mv, or where every cd before it is `cd`
  and one word from the root and nothing joins the commands but `&&`, with no `!`: then a cd that
  fails stops the mv (measured in bash 3.2.57 and zsh 5.9). Three more words the shell places
  elsewhere than mod-kit's reader lose the wording too: a quoted `~` and one after an option's
  `=`, which both shells leave as text and the reader places at home, and a word opening with
  `=`, which zsh makes the path of a program. This is deliberately coarse: `cd <folder> && mv
  <notes> archive/; ls archive` gets main's wording, since the `;` could as well stand before the
  mv. The list of commands is unchanged.
- **A disk that does not answer is asked about from the words, never waited on (#3478, the lessons
  review of its fourth round).** `MOVE_LOOK_MS` bounded only the looks a marked move's wording
  rests on. The reading that followed a look out of time made looks of its own with no bound, and
  so did everything main already asked for a Bash call: whether the file that goes is there and
  is a folder, what a folder taken whole holds, what git holds (two processes of 5 seconds each),
  a patch or script file the command reads, whether a rules file under a temporary folder is in a
  checkout, a shell profile, and the index a For good covers one line of. A note moved to a mount
  that never answers held the hook until Claude Code cut it, and a hook cut there lets the command
  run with no question, on main as here. No look is made in the hook's own turn (the mod reaches
  the disk only through `$.fs`, `$.process.run` and mod-kit's nouns), so all of them can be raced:
  each of the four hooks that read a Bash call (`saveCall` for a subagent and for Dan's permanent
  words, `saveCheck`, and the question as Dan is asked it) gives every look it makes one time,
  `LOOKS_MS` (3 seconds), through `judged` in `register.ts`. Past it the call is read from its
  words alone (`fromWords`), which is the same judgement with every answer taken on the side that
  asks: a rules file under a temporary folder counts, a variable is set, and every file the words
  would remove is there. What goes is then asked about as a deletion that nothing can be said to
  bring back (`removalsUnseen`), a move included, since whether the file arrives could not be
  looked at; a save is asked about by the files the words name. A command that reads a patch or a
  script file, which may name any file, and one whose words name no lasting memory, is refused
  outright with no question: the look that ran out of time was made for something. Dan's
  permanent words cover nothing on such a reading. The words only reading has one second of its
  own (`WORDS_MS`) and never throws, so nothing is passed for want of it. A look that fails,
  rather than never answering, still fails the hook, which judges once more and then refuses, as
  on main: a question there would let Dan approve what main refuses outright. A clock that cannot
  be set leaves the looks with no time, as before, since refusing instead would refuse every Bash
  call of the session. Both times are chosen, not measured, so that a hook whose look failed and
  which judged the call once more still ends inside 7 of its 10 seconds. The
  same change reads what the words would remove before asking whether a marked move stands, so a
  move of a file that is no lasting memory no longer waits on a look at where it lands.
- **A brace pattern is multiplied out only up to 256 names (#3478, the second review).** To say
  which files a pattern moved into a folder would replace there, its brace lists are multiplied
  out and each name tried against every name the two folders share. With no limit, six lists of
  ten are a million names: 2.3 seconds for one shared name on an idle Mac and ten times that for
  each further list (measured with bun, 2026-11-23), where a hook has 10 seconds and one cut at
  its budget lets the command run unasked. The names are counted in one pass before any is made
  (`braceNames` in `rules.ts`). Past 256 none is made, and a move by such a pattern is asked
  about as the deletion main asked about. 256 names against 200 shared names cost about 10
  milliseconds (the middle of seven samples with bun on 2026-11-23, at a load average of 10 on 12
  cores), and a list naming every note in a folder still fits. Main multiplies out no brace,
  and `rm` of a brace pattern never reached this code. A pattern of more than four stars is
  taken to match anything, since a search for one grows with each star.
- **Two sources of one mv or cp that may land on one name are no move (#3505).** Measured on this
  Mac's APFS disk on 2026-11-23: `mv <memory>/a.md <folder>/A.md <archive>/`, and the same with two
  sources named exactly `a.md`, leaves only the source named last in the archive, for `mv` and
  `cp` alike; `mv -n` loses neither. The reader had dropped `to` from such a mv, but the write the
  first source lands on still named it as its one source, so the question said it "can be moved
  back". mod-kit's reader now marks each write of a copy or move into a folder `shared` where
  another source of the same command may land on the same name: another folder holding a name
  alike but for letter case and the Unicode form of an accent, a pattern, or a word no path names.
  `removalCandidates` in `rules.ts` takes no `shared` write as where a file goes, so the removal
  is main's Delete question; a `mv -n` is worded the same, the harmless side to be wrong on. Until
  2026-11-25 that question had no sentence of its own, so a command that says `mv` was asked about
  as "Delete" with no word of why. It now names the loss: the candidate keeps the shared place
  (`sharedAt`, only for a file a path names, and only where no other write stands as the place it
  goes), and the question says "The command sends it to <the place>, and another file the same
  command names may land on that name too. Only one of the two would be kept there, so this file
  may be lost.", before what git holds. The sentence says "may" because that is all that holds in
  every state that produces it (measured on macOS on 2026-11-25, 7 commands each run once in a
  scratch folder: the source named last is the one kept, so the note named last survives; `mv -n`
  keeps both; a pattern may match no such name). Claude's refusal says the same after its opening
  words, and Dan's Delete for a question that did not say it never covers a call that now does
  (`sameRemoval`). The place is the mod's own text, so it is set aside before the question is
  judged for text the dialog would not show (`askFault`), as the file's own name is: it ends in
  that name, and a note whose name holds a zero width space could otherwise never be asked about
  (the lessons review of 1e11889382, seen red first). Not said: the note named last of two sources of exactly one name, which the
  reader gives no write of its own, so that question is the Delete question with no such sentence. The mark is on the write rather than the removal, so `cp a b <folder>/ && rm a`
  is covered too. Names are compared in small letters and in capitals, as `foldedName` does: the
  same disk keeps `straße.md` and `STRASSE.md`, a long s and s, a final sigma and a capital one,
  and the ff ligature and FF each as one file, which small letters alone kept apart. Measured over
  162 commands (the 129 of pull request #3485's table and 33 new): the same 157 stop before and after, none of the 129
  changed, and none of the 21 that changed now says "can be moved back" where it did not. Left as
  it was: two separate `mv` commands onto one name are still worded as a move.
- **Asleep**, the removal is noted for the morning report as a finding (the report's kind for
  anything else noticed; a kind of its own would be a change to the report) and refused.
- **Not covered.** What git itself removes or puts back (`git rm`, `git mv`, a checkout or restore
  of a path) is reported by the reader as `byGit` and left unjudged by Dan's decision on #1136
  (2026-10-13: "the design round guard and the collision guard judge git made changes (byGit). Ask
  before saving does not."); `git clean`, `git stash` and `git reset --hard` are not reported by
  the reader at all. Nor is what a `find -exec` hands to rm by a pattern (`-name '*.md'`): covering
  it needs the reader to carry a find's `-name` patterns onto the changes its `-exec` command
  makes, as it does for `-delete` (`findNames` in mod-kit's `writes.ts`). Nor what `xargs` hands to
  rm, which is asked about as a possible save, as before. Nor any other folder taken whole that
  holds a lasting memory file the command does not name (`rm -rf <a project folder>`): the reader
  reports it, and the mod could look at the folder's top, but it would then ask each time a
  worktree or a copy of a repository is removed with rm, and refuse a subagent's, so it is left for
  Dan to decide, as a tree written over such a folder is not looked into either.

## Design round guard (#978), built 2026-10-08

Dan, 2026-10-08: "can we add a standing rule across all sessions that if claude is building
something that changes how the UI looks that it asks me if I want /design-rounds first? basically
claude should never design something without my input. If we can make this something that can't be
ignored rather than just a memory, that would be great". The default, the scope of a skip and what
settled means were settled with him in a picker interview the same day, and the six point plan on
the issue approved; what follows is that plan as built, with the readings taken where it is silent.

- **Its surfaces are ones already settled.** The refusal is mod-kit's grey blocked card, as every
  guard's is; both questions are Claude Code's own dialog, as every question is since #744, worded
  and answered by the guard as ask before saving's is (#777). No surface of its own was drawn.
- **Two ways on, and only Dan's choice opens either.** The refusal names the file and both:
  start /design-rounds, whose closing picker "Is this design settled?" (`metadata.source`
  `design-settled`) records Settled; or ask "Skip design rounds for this issue?" (`metadata.source`
  `design-round-guard:<the refused call's id>`), whose Skip them records a skip. The guard sets each
  question's text (the plan's words, then the files and the issue it is about), its header (`Design
  round`) and its answers (Skip them, Run /design-rounds; Settled, Not yet), and reads the choice
  from the dialog's result. An answer the call carries is refused, as are a subagent's question, a
  question about no refused call waiting, and any write to the guard's record in the plugin store,
  by the edit tools or the shell (named, or only mentioned by a program that writes). His own typed
  words and a dialog that closed while he was away record nothing.
- **Per project, per issue.** Kept in `$.store` (this Mac, every session), keyed by the project's
  main working tree, so every worktree shares it, then by each issue the branch names, else the
  branch. Where a checkout stands is read by mod-kit's new `$.modkit.branch`, the one reader of a
  checkout's main working tree, branch, default branch and issues, so the guard keeps no copy of its
  own; its issue rule is the one winding down has used since #702. Scope modes and the collision
  guard read it too since #980, which deleted their own readings. A new issue
  starts held. Reading where the plan is silent, the stricter way: on the default branch a record
  holds for that session only, since every later issue may be built there and a lasting skip would
  cover them all; and a skip is never single use, since the plan has it cover the rest of the issue.
- **What counts.** The plan's list read literally, except tests. Built, a test file in `.tsx` counted
  too; Dan, on seeing the guard working on 2026-10-08, answered "On, but let tests through", so a test
  file never counts: a `.test.` or `.spec.` part in its name, a `__tests__`, `tests` or `test` folder
  above it, and for Swift a folder ending `Tests` or a name ending `Tests.swift`. The folders are read
  on the path inside its checkout only, so a project checked out under a folder named tests is not
  let through whole, and a name merely holding "test" (`latest.tsx`, `contest.css`) still counts.
  Another logic only file in one of the listed shapes still counts, which the plan accepts: Dan
  answers Skip them for that issue. `.htm` is read as
  `.html`. A `.swift` file counts when its text, as written or on disk, imports SwiftUI or declares a
  view, and when that text cannot be had. A removal or emptying of a look changing file counts; a
  stamp, mode change or folder does not, nor does removing a whole folder by its name (`rm -r
  components`), which would need the folder walked and is left as a gap. Since #1136 what git itself
  changes counts the same way (Dan, 2026-10-13): a checkout of a path (`git checkout main --
  app/globals.css`), git restore, git rm and both names of a git mv, read from mod-kit's write
  reader's `byGit`; a whole folder named to git is the same gap as `rm -r`, and a pathspec git
  matches across folders (`:/x`, a pattern) is held as a write that cannot be followed, or judged as
  a pattern. Ask before saving does not judge them: putting back or moving what git holds saves no
  new rule. A file in no git checkout is
  in no project and passes, which is what lets a design round build its switcher in the scratchpad.
- **Which tools.** Every tool whose input carries a file path (a key ending path or paths) is judged
  as writing it, except those known only to read it (Read, Grep, Glob, LS, NotebookRead, LSP,
  Artifact, ArtifactData), so MultiEdit, NotebookEdit and a writing tool added later are held by
  default; the shell is read by mod-kit's write reader. Built, only Write, Edit and Bash were judged,
  which the lessons review found let the rest through.
- **Where it decides.** A subagent's call is judged at `tool.call`, the one place its loop is known,
  refused alike, and told to stop and report the line the main session asks with; that refused call
  is kept waiting too, so the main session can ask Dan about it, and is then told to have the agent
  make the change again. The main session's call is judged at `tool.check`, and only after the
  settings hooks beneath have decided, so a call one of them refuses is refused in its words and
  never turned into a question for Dan (#707, #875).
- **Fails closed, saying which.** A branch git cannot read, a detached head, a checkout the disk
  cannot answer for, a shell write whose target cannot be followed, a record that cannot be read, or
  a hook that throws: each refuses with its own sentence. An answer that cannot be recorded is said
  in the dialog's result, and the edit stays held.

### What #1010 changed, 2026-10-09

trypennie PR #529 changed one prop on a page, `xbc={xbc}` to `xbc={leadXbc ?? ''}`, which booking
code the page hands its calendar. Nothing on screen changed, and four things went wrong; the issue's
direction is what follows.

- **The edit is judged, not only the file.** An Edit, MultiEdit or Write to an existing `.tsx` or
  `.jsx` file passes unasked when its one difference from the file on disk lies inside the value of
  one prop on a component (a capitalised tag), the prop's name names no look or visible state (a
  list read anywhere in the name: class, style, variant, size, colour, open, hidden, disabled, label,
  text, value, icon, `isX` and the like), and both values only carry data (names, property access,
  calls, `??`, `||`, `&&`, `!`, `?:`, and no literal but the empty string). Everything else is asked:
  a className, style, literal, JSX, copy, an import, a prop on a plain HTML element (CSS can read
  it), two changes in one edit, a shell edit, a new file. Leaning that way on purpose: a hold costs
  Dan one answer, a pass is a look he never saw.
- **A third answer.** The skip question offers Not a look change (named Not a look or wording change from #1911 until #2845) beside Skip them and Run
  /design-rounds. It lets that one refused call through, recognised when it is sent again unchanged
  by a hash of its tool, its input, the folder it runs in and the session (so a shell command's
  relative path elsewhere, or the same edit in a later session, is asked about again), within an
  hour of his answer (it authorises a call, so it is judged on its age at use, L567), and keeps his
  word with why, and the call written out whole, which must match exactly, under `pass:<that key>`;
  nothing is recorded for the issue, so the next look changing edit is asked about again.
- **Settled is for the refused call's project.** It read the session's folder, so Dan's Settled for
  a trypennie edit was recorded for Slate issue #2210 and the edit stayed held. Now the settled
  question names the refused call (`metadata.call`), or, left out, takes the refused calls waiting
  when they all wait on one answer; with none waiting it needs `metadata.path`, a folder or file in
  the project's checkout, and refuses without one. Settle and the judge read a checkout through one
  resolver, and settle and skip find a refused call through one lookup.
- **Settled for a refused call covers what that call waits on (#1046).** An `issue` named beside
  `call` was recorded instead of the subjects the judge found the call lacking, so where the two
  differed (an issue other than the branch's, or any issue on the default branch, where the call
  waits on the branch for that session) the call sent again was refused again, and each answer
  looped. Now settle and skip read what a refused call waits on through one resolver, and a named
  issue is recorded beside it, never instead. A `path` that is not absolute is refused by name,
  with the refused calls waiting, rather than as though none were given and none waited.
- **Route parameters are path parts.** mod-kit's write reader read `src/app/booking/[SO_ID]/page.tsx`
  as a pattern and named no file, so the write was refused as one it could not follow. A part shaped
  like a route parameter (`[id]`, `[...slug]`, `[[...slug]]`, `[id=matcher]`, `[id].tsx`) now names
  that folder or file. A range, a negation or a bracket beside other letters is still a pattern, and
  a name whose extension is a pattern (`page.ts[x]`) is held as one that may be a look changing
  file. A file an inline script only mentions keeps its route segments and groups (`(shop)`) too;
  it was read as `/page.tsx`, at the top of the disk, and passed.
- **The design rounds skill has an exit with nothing to render**: say so, build no switcher, and
  ask the guard's own question about the refused edit, where Not a look change lets it through.

### What #1015 and #1057 changed, 2026-10-12

- **A pattern anywhere in a written name is judged by every name it may expand to (#1015).** Only a
  pattern in the extension was judged, so `echo x > [t]ailwind.config.ts` and `app/[t]okens.json`
  passed. Now a shell write whose name the shell expands (a `*`, `?`, bracket, brace, or a group,
  zsh's `(a|b)` or bash's `@(a|b)`) is compared with every look changing name (rules.ts
  `patternMayBeLook`, the patterns walked against one another, in any case, since the Mac's disk
  and shapeKind both ignore it). A `*` runs past a dot, so `notes.m*` counts (`notes.mine.css`),
  which #1010 had counted out. A name whose literal parts rule every one out (`run-*.log`) passes,
  and a pattern no rule reads is held, saying so.
- **Its folder decides first.** A folder spelled from the top of the disk or from home with no
  pattern in it is followed: in no checkout, the write passes whatever the name, so
  `rm -f ~/.claude/state/ai-review/shown/timing-test-post.*` (refused on 2026-10-12 as "a pattern that
  may name a look changing file") runs. In a checkout, the pattern waits on that issue's answer as a
  named file does, and Dan's Skip them or Settled lets it through, where before it was refused as
  a write that could not be followed. Since #1123 the folder is the one mod-kit's write reader gives
  (`folder` on a write or change whose name is a pattern), so a relative pattern is placed too, a cd
  before it followed: `cd /w/slate && echo x > app/[t]okens.json` waits on that issue's answer, and
  `cd /tmp/scratch && rm -f *.css` runs. The guard's own reading of a spelled out folder went with
  it. Where the reader cannot name the folder (a cd it cannot follow, a variable in the folder or in
  the name, whose value may hold a slash, or a whole `**`), a pattern that may name a look changing
  file is still held as one whose checkout cannot be told.
- **A guard older than the steps Claude read says so (#1057).** The skill is read fresh at every
  use and the guard only when a session starts, so on 2026-10-09 a session followed the new skill
  against the old guard and looped (#1046). The skill now states `<!-- design-round-guard contract: N
  -->` and asks every question to carry `"contract": N`; the guard holds `CONTRACT`. A question
  carrying a newer number, or the installed skill stating one, is refused before Dan is asked or
  anything recorded: "this session's design round guard predates the design rounds steps you read
  ... start a new session". `tools/check-mod-skill-contracts.sh` (run by
  `tests/test-mod-skill-contracts.sh`) fails while the two numbers, or an example in the skill,
  disagree, so they are raised together.

### What #1138 changed, 2026-10-13

Dan, answering "Skip design rounds for this issue? Claude wants to change how hooks/register.tsx
looks, on issue #1135 ...": "I don't know what the file name means or what this change will do. Can
we have the question presented in plain terms so I actually know what is going to change? So like
'this will change the look of x button on y page' or something."

- **The question leads with what changes on screen.** The skip question's metadata carries
  `onScreen`, one plain sentence from the session doing the edit: which control or area changes on
  which screen, or that nothing visible changes and what the edit does instead. The guard asks
  "<that sentence> Skip design rounds for this issue? This is for <the issue>; the file is
  <the file>." It never falls back to the path: a missing or blank sentence, one past 300
  characters, or one naming a file (a look changing name, or the refused file's own) is refused
  and nothing is asked. A subagent's refusal asks it to report the sentence with its line. Not a
  look change keeps the sentence beside his word. The contract is 2, raised with the skill.
- **A typed answer says so.** An answer Dan types instead of choosing records nothing, as before,
  and he is now told so in a toast; Claude is told to say so in one line, answer what he said, and
  ask the same question again. Before, Claude was told to act on what he said, and Dan was told
  nothing.
- **A mod's own hook files, judged by what they draw.** `mods/<mod>/hooks/*.tsx` (or `.jsx`), in a
  folder holding `.claude-plugin/plugin.json` (an app's own hooks folder under mods has none), still
  count: five of the six draw Claude Code's panels through JSX, and manual steps draws through
  mod-kit's frames. But an edit whose changed lines, before and after, hold no JSX element and,
  comments aside, name no word a mod draws with (Ink's props such as color, bold, dim, border,
  padding, wrap; mod-kit's frame, row, pane, band, card; the colours) and spell no colour or terminal
  style (a hex value, an ANSI escape, rgb()) is logic, and passes unasked
  (rules.ts `modHookLogicOnly`). Its reader (`sourceSpans`) skips strings, templates, regexes,
  comments and a generic arrow's type parameters, opens an element only where an expression may
  start, and returns nothing for text it cannot follow, which is then asked about.
  `tests/test-mod-hook-render-reader.sh` runs it over every real mod hook file. Copy outside JSX
  (a toast's or a log line's words) passes, as it does in a mod's `.ts` files, which were never
  held. An app's screen files are not judged this way: a className can live outside JSX there.

### What #1145 changed, 2026-10-13

- **The grey card leads in plain words.** It is drawn when the call is refused, before the session
  has said what changes on screen, so it reads "Claude wants to make an edit that may change how
  something looks on screen, for <the issue> ... The file is <the file>." and says Claude will tell
  him in plain words what would change. Redrawing the card with the session's sentence once the
  question carries it was considered and not built: mod-kit keeps a card by its call's id and draws
  it when Claude Code draws that result row, and nothing measured shows Claude Code drawing a row
  already in the transcript again, so the sentence is in the question that follows instead.
  The cards for an issue or record it could not read lead the same way.
- **One wording for a typed answer, in mod-kit.** `$.modkit.typedAnswer({ guard, typed, still,
  again })` shows Dan the toast and returns what Claude is told; the design round guard and ask
  before saving both use it, and `tools/check-mod-shared-parts.sh` fails a mod saying it itself.
  Ask before saving now keeps a save waiting after a typed answer, so the same question can be asked
  again, and says so for the lesson's picker too; before, Claude was told to act on what Dan said
  and he was told nothing. A guard that keeps his words with its question passes `kept: true`
  (#4375), and both the toast and what Claude is told then say they are kept.

### What #1151 changed, 2026-10-13

A design round in a NurseDex session was refused twice on its own scratchpad files ("screen.css and
round1.html changes how the screen looks"). Its commands set `D=<scratchpad>`, ran `cd $D`, wrote a
spec by heredoc naming `"styles": "screen.css"`, and edited the stylesheet with a python script on
standard input. mod-kit's reader had already placed every named file in the scratchpad; what held
it was the guard's guess at the python script's writes, made from every name the whole command
mentioned (the spec's data, a grep, the switcher's arguments) and placed in the session's folder,
the NurseDex checkout.

- **A program is judged by its own text, where it runs.** mod-kit's write reader now gives a read
  program's text (`program`) and the folder it runs in (`folder`, a cd before it followed, absent
  where that cannot be). The guard reads only that text, and places a bare name in that folder; an
  absolute name stands; a bare name after a cd it cannot follow is held as a write that cannot be
  followed. A program whose text names every file it writes is still judged by those files (#830).
- **A fixed name is what it is wherever it lands.** A write the reader cannot place counted every
  look changing name the command mentioned, heredoc data included. Now only a write whose own name
  the shell fills in (a variable or a command's output in its last part) is held that way: a spec at
  `$D/spec.json` is a spec, whatever its data names.
- Look edits in the project are held as before: a program writing a stylesheet there, by a bare or
  a written name, and a stylesheet written by heredoc.
- **Ask before saving reads a program the same way (#1155).** Its guess at a program's writes came
  from every lasting file the whole command mentioned, another command's heredoc data included, so
  a spec naming `~/.claude/CLAUDE.md` as data beside a script writing elsewhere was asked about.
  Now a program the reader read is judged by its own text (as the #940 reading leaves it, a
  sentence in a python program still text) and its arguments, a bare name placed in its folder (a
  CLAUDE.md written in a temporary folder outside any checkout is no lasting memory), and kept as
  written, so asked about, after a cd that cannot be followed. Whether a variable can be set is
  still read from the whole command. A write the reader followed through a variable is still
  judged by everything the command mentions (#743), which this leaves as it was.

### What #1165 changed, 2026-10-13

Reading a program by its own text still read every look changing name in it as a file it may
write. An agent on #1158 ran a python heredoc editing `writes.test.ts`, whose new test data quoted
`app/page.tsx`, and was held as changing `app/page.tsx`.

- **A name counts where the program can open it, not where it sits in data.** mod-kit's write
  reader now gives, beside `program`, its `code`: the text with what a python program holds only as
  data blanked, each comment and each plain string literal spanning lines (the block it puts in a
  file), but its last word, which may be a name. A literal on one line is kept whole: a path, a path
  with a space in it (a Bidspoke checkout) and a sentence read alike there. An f-string is kept, its
  braces being code. The design round guard reads `code` where it is given.
- **Where data cannot be told from code, the whole text is still the guess, so it asks.** `code` is
  absent for any language but python, for a program that runs a process or builds code at run time
  (either can run what a string holds), for one whose code cuts text into parts (split, splitlines,
  partition, a pattern's matches, a JSON, YAML, TOML, CSV or shlex parse), which can cut a block into
  the names it opens (the lessons review's case, a block of two stylesheets split and each opened),
  for one the shell may have changed (an unquoted heredoc or
  a -c program holding a $ or a backtick, ask before saving's own test for that, #940), for one a
  command substitution runs, and for one whose text names every file it writes, which `targets`
  already judges (#830).
- **Decided in the shared reader, read only by the design round guard.** Only mod-kit's judge knows
  whether a program runs a process or builds code, so the blanking is there. Ask before saving does
  not read `code`: its #940 reading counts a memory file a quote closes as a path even inside a
  string, a choice made there, so its behaviour is unchanged (108 of 108 of its tests, untouched).
- **What it does not see, as #940's reading does not.** It reads the text, not what the program
  does with it: a name a program slices or searches out of a block at run time is not seen, as a
  name built at run time (`'app/' + x + '.tsx'`) never was. Cutting a block into a list of names is
  the common way such a name reaches an open, and that one asks. Following a block's value to every
  call it reaches would be a parse of python mod-kit does not make (lessons review).
- Measured over 66 real python3 commands from this Mac's transcripts that open or quote a look file,
  and the held one: 64 programs judged by their text, 50 given `code`, and 8 that lost a name, the
  held one's `app/page.tsx` and seven others, every one data (a doc comment in a Swift block, test
  data, a comment above the call, a URL in a test script), none a file the program opens. The
  Ovation program patching three design pages is still held for all three.

### What #1158 changed, 2026-10-13

On 2026-10-13 the guard let a subagent's logic Edit to account room's hook file through (#1138),
then refused the `git checkout HEAD -- <that file>` that tried to undo it, since #1136 judged a
restore as a look change by the whole file, and its refusal said "Do not change <file> any other
way", so the edit it never wanted stayed.

- **A restore is judged by the lines it changes, by the edit's rule.** mod-kit's write reader gives
  each checkout of a path and each restore `from`, where git puts the file back from (the ref named,
  `''` for the index, `HEAD` for `--staged --worktree`, `:2` or `:3` for `--ours` or `--theirs`), and
  one file put back from two places once for each. For a `.tsx` or `.jsx` file the guard reads that
  text with `git cat-file blob <from>:<path>` and judges the file as it is against it with the one
  function an Edit is judged by (register.ts `nothingShown`: `dataOnlyChange`, or `modHookLogicOnly`
  in a mod's hook file): whole, else one run of changed lines at a time (rules.ts `changedRuns`, a
  line diff), since a restore puts back several edits at once, each judged on its own when it was
  made. So undoing an edit the guard let through passes. An Edit or MultiEdit is judged run by run
  too, and since a run is a part of the whole change, nothing judged whole before is held now.
- **What git cannot give is said.** A missing ref, git failing or not running, or an answer too long
  to read whole leaves the restore judged whole, as before, and the refusal says which file and why.
- **Only a restore alone is measured.** The source is read before the call runs, and any other
  command on the line may change what it names first (`git switch x && git checkout HEAD -- f`,
  `git add f && git restore f`, a script that runs git), so a line that is anything more than one
  git checkout or restore, a cd before it aside, is judged whole, saying so (lessons review). So
  is one told to read another index, repository or setting: a `GIT_` variable set on the line, or
  any of git's own options before the subcommand but `-C`. A source spelled like an option is
  never handed to git, and a change of more than 24 runs is judged whole, since each run costs a
  read of the whole file and undoing a session's own edits is a handful.
- **A refusal holds the change, not the file.** It now says "Do not make this change to <file> any
  other way", and, for a `.tsx` or `.jsx` file only, that undoing an earlier edit of one's own is
  judged by the lines it changes; a stylesheet's refusal does not claim it (lessons review).
- Left as is: a stylesheet or other look file has no lines that draw nothing, so putting one back
  still waits on a round. Dan's Not a look change lets one refused call through, so undoing an edit
  he passed that way to a stylesheet is asked about again.

### What #1171 changed, 2026-10-13

Two follow ups from #1165.

- **One scanner of python's comments and strings, in mod-kit.** Ask before saving's #940 reading
  and mod-kit's `code` each scanned a python program's comments, triple quotes, prefixes and
  backslashes with the same code. mod-kit now holds it (`pythonText` in `hooks/code.ts`) and gives
  the spans, `$.modkit.pythonText({ code })`: each comment and string, an f-string or t-string
  marked `formatted`. What a span means stays each guard's own rule: `code` blanks comments and
  blocks spanning lines, and ask before saving still counts a memory file a quote closes as a path
  (#940). A mod-kit that cannot answer (loaded before it had the member) leaves the program whole in
  ask before saving, so it asks about every memory file the program names, said once.
  `tools/check-mod-shared-parts.sh` fails a mod scanning them itself (a triple quote, a quote's
  `.repeat(3)`, an f prefix class).
- **A quoted heredoc names its files whatever `$` or backtick it holds.** The files a python program
  names (`targets`, #830) were refused on any `$` or backtick, even under a quoted delimiter where
  the shell expands nothing, so a heredoc editing a TypeScript test (template literals) or a shell
  script lost its exact targets and both guards fell back on everything its text quoted. Now
  `targets` and `code` are both given by mod-kit's one answer on whether the shell left the text as
  written: from a quoted heredoc, or holding no `$` or backtick, and never in a command
  substitution. An unquoted heredoc or a double quoted -c holding either still names nothing.
- **That answer is given once, on every command.** `pipeline` marks a command `asWritten` where the
  shell left its program's text as written, and ask before saving reads it in place of its own copy
  of the rule (Dan, 2026-10-13). The write reader places its commands the same way, so a program a
  command substitution runs is now marked there too: before, the write reader never marked one, and
  gave such a program its files and its `code` as if the shell had left it alone.
- Measured over the 4,670 distinct Bash commands running python in this Mac's transcripts: 3,367
  programs the reader reports as writes, 721 of them named exactly before and 1,988 after. All 1,267
  that gained were quoted heredocs holding a `$` or a backtick (620 Swift files, 400 shell scripts,
  141 markdown, 66 `.ts`, 15 `.tsx`); none lost its targets or its `code`.
- One #940 test's premise moved with it: the session's own command, a quoted heredoc holding
  `$HOME`, is now judged by the file it names, and its sentence reading is pinned on the same program
  importing os, whose files stay unnamed.

### What #1191 changed, 2026-10-14

Running /design-rounds for Slate's #3718, round one's files sat in the session's scratchpad
(`<scratchpad>/3718/round1/`), and one Bash call embedding the fonts into `screen.css` and running
`make-switcher.py` was refused twice: from the shared checkout on a detached head ("could not tell
which issue or branch it belongs to"), and from a worktree on the issue's branch ("issue #3718 in
Slate has no design round Dan has settled"). The only way through was the skip question's Not a
look change, a stretch of what it means, and Dan first read it as a choice to run design rounds,
which looped straight back to the refusal. The program named the round's folder and joined each
bare name onto it (`os.path.join(d, 'screen.css')`), and the guard placed those names in the folder
the program ran in, the checkout (#1151's reading). Reproduced in the guard's tests with four
shapes: os.path.join, pathlib, a variable the shell fills in, and a program that also runs the
switcher; a cd to the round's folder already passed.

- **The session's scratchpad is known by Claude Code's own temp folder and the session's id.**
  Claude Code hands every session `<temp>/claude-<uid>/<project>/<session id>/scratchpad`, where
  `<temp>` is `CLAUDE_CODE_TMPDIR` when set and `/tmp` otherwise (also spelled under `/private` on
  macOS). The guard reads that setting from the environment and the id from `$.session.id()`, a
  space in the folder's name included. A named write there is in no checkout and passes with no
  issue or branch read, as it did. The first version took the temp folder as anything, and the
  lessons review found that let `<checkout>/app/claude-1/x/<session id>/scratchpad/page.tsx`
  through, since the session's id is no secret from Claude; so a folder shaped like the scratchpad
  anywhere else, another session's, and a project folder merely called scratchpad are judged as
  any folder.
- **A joined name is read in the scratchpad when the command names it and the project has no such
  name.** A guess from a program's text (or a command's, where the program is not read) is a
  relative name. Where the command names this session's scratchpad, every place the text spells
  the name joins it onto a folder (`os.path.join(d, 'screen.css')`, `path.join`, pathlib's
  `d / 'screen.css'`), and its first part is not on the disk in the folder the guess would place
  it, it is the round's file. A first part that is there (`src/app/globals.css`, a new
  `src/app/booker.css`, an existing top level file) is read in the project and held as before, and
  so is any name the disk cannot answer for. The join requirement came from the lessons review:
  keyed only on the command naming the scratchpad, a comment naming it let
  `open('index.html', 'w')` in the same program through.
- **A name through a shell variable lands where the command sets it.** The shell's
  `$R/screen.css` (read by mentionedLookFiles as `R/screen.css`) was first counted as joined, and
  the lessons review found its disk check then looked for a project folder named `R` or `APP`,
  which is never there, so `$APP/globals.css` passed beside any mention of the scratchpad. Now
  `rules.ts shellVarPath` reads the command's own assignment of the variable, when it is set once,
  or always alike, to a literal, and the name is judged at that path: in the scratchpad it passes,
  in the project it is held. A variable the command does not set is read as any name, in the
  program's folder.
- **The gap, chosen over holding every round.** The guard reads text, not the folder a join's
  variable holds, so a new look changing file at the very top of a checkout, joined onto the
  checkout by a program that also names the scratchpad, passes. Following the variable would mean
  following python's values, which mod-kit does not.
- **Where a round's files go is now said.** The design rounds skill never named a place; it now
  says the session's scratchpad under `<issue number>/round<N>/`. Every refusal of a look changing
  edit (the missing round, the subagent's, the one whose issue or branch cannot be told, the one
  whose record cannot be read, and the preview a check with no call id gets) says so too, as does
  Dan's Run /design-rounds, so a session sent to run rounds is told where their files go rather
  than meeting the same refusal again. The refusals of a write to the guard's own record and of a
  call the guard could not check say nothing of rounds, which they are not about.

### What #1194 changed, 2026-10-14

An agent on #1191, writing its README entry from a claude-config worktree, was held for
"screen.css and src/app/globals.css" by a python heredoc that edits README.md: a one line string
it puts into the README quotes both as text. #1165 kept every one line literal whole, since a path
with a space in it and a sentence read alike there, so the sentence read as two names it opens.

- **A one line literal is told from a sentence by its shape and its use** (mod-kit `code.ts`,
  `pathShaped` and `pathUses`). It is kept when it is only a path: no space in it, or from the root,
  the home folder or `./` (a Bidspoke checkout's spaces are a folder's). Otherwise it is kept when the
  program uses it as a path: passed to open, pathlib's classes, any function of os, os.path, shutil,
  glob, io and the like (under any name an import gives them), a Path's joinpath, rename and the
  rest, a Path's replace (never a str's), or pathlib's `/`; or it is the whole value of a name used
  so. Anything else (an argument of print, of a str's replace or join, of the program's own
  function) is a sentence, and blanked as a block spanning lines is.
- **A name added onto a folder in a variable is that folder's** (design round guard `rules.ts`
  `addedOntoFolder`). Measuring the change found an Ovation program editing
  `W+"/docs/design/clients.html"` that had been held only because a sentence it puts into PRD.md
  mentions `docs/design/clients.html`: mentionedLookFiles reads the name it opens as
  `/docs/design/clients.html`, a file at the disk's root, in no checkout, which was never held. A
  name every place the text spells it after `+ "` or an f-string's brace (`f"{root}/app/page.tsx"`)
  is now read relative to that folder, as a joined name: in the project it is
  held, and in the session's scratchpad, with the project lacking its first part, it passes as a
  round's file (#1191). This holds more than before: in this Mac's transcripts, 35 commands naming
  no scratchpad add a look file onto a worktree's folder (`W+"/Ovation/Roster/ShellView.swift"`)
  and read those names as files at the root, never held; they are now judged in the folder the
  program runs in. The shell's `${APP}/booker.css`, which mentionedLookFiles also reads from the
  root, is its `$APP/booker.css` (`rules.ts shellBraces`): judged where the command sets APP, as
  #1191 judges `$APP`, never as a joined name; and a name spelled after variables of more than one
  kind or name (`${A}/x.css` beside `${B}/x.css` or `f"{d}/x.css"`) is read in the program's folder,
  not joined and not at the root (`rules.ts afterVariable`). The lessons review found, twice, that a shell brace read as an f-string's
  let a project stylesheet pass beside a scratchpad.
- **What it cannot see.** A relative path holding a space, not from the root or the home folder,
  that reaches an open only through a function of the program's own, a list or a second name reads
  as a sentence. The folder a variable holds is still not followed, so a name added onto another
  checkout's folder is judged in the folder the program runs in.
- **Ask before saving is unchanged.** Its #940 reading takes the spans from `pythonText` and keeps
  its own rule (a memory file a quote closes counts); it never reads `code` (109 of 109 of its tests).
- Measured over this Mac's transcripts (11,424 distinct Bash commands running python, 3,105 programs
  judged by their own text, 2,592 given `code`): 36 commands lost 47 look file names, every one a
  mention in text the program puts into another file (a README, PRD or PR body sentence, a test
  script's shell lines, a Swift block in a string, a dictionary entry quoted as text), none a file the
  program opens. No program lost its `code`, and 14 gained it, a sentence that mentioned split no
  longer reading as a cut. The two Ovation design round programs that wrote `f"{out}/screen.css"`
  into the scratchpad, held before only through a printed sentence, now pass as round files. The
  Ovation program patching three design pages is still held for all three.

### What #1248 changed, 2026-10-16

A subagent building #1245 had its Edit to manual steps' hook file refused (call
toolu_013hHV3QP5RaaVGuwwQJvTXj). The Edit added a type and `tellDan`, a helper sending Dan a
notification when a card is pinned, above `const left = (card: StepsCard) => {`; nothing in the file
called it yet. Replayed against the file as it stood (5681b31a^), `modHookLogicOnly` said no for one
reason only: the word `card` (the `card` parameter, `card.heading`, `StepsCard`), both in the added
lines and in the untouched `const left` line below them, which the reading took in because its
region ran to the end of the line after the change.

- **The lines a change touches end where it ends.** A change that only adds lines, or only takes
  them, is moved to the start of a line where it reads the same (`changedSpan`), and its region stops
  at the last changed line, so a logic line added directly above a line that draws is judged alone.
  Changing the drawing line itself is still asked about.
- **No word is exempted (Dan, 2026-10-16: the line fix only).** A rule letting new code nothing runs
  yet name what is drawn was built and offered, and declined. So the #1245 helper is still asked
  about, for the card it reads, and so is the edit that calls it with the card; #1248's aim of
  letting logic only edits through is met only as far as the line fix reaches.

### What #1275 changed, 2026-10-16

#1263's divider between steps was added in manual steps' `card.ts` (`cardLines`), which builds every
line the steps card draws, and the guard never saw it: only a mod's `.tsx` and `.jsx` hook files
counted, so a look change made in a plain `.ts` file passed, and only the companion mod-kit `.tsx`
edit was held. Judging every `.ts` file would have asked about the logic most of them hold, so the
guard now works out from the code which parts of a mod's `.ts` hook files feed what it draws.

- **What draws.** In each of the mod's hook files: a drawing call (`$.modkit.bandRow`, `pane`,
  `card`, `blocked`, and `$.ui.open`, for a pane's size), a JSX element (its event handlers aside,
  which are what it does, not how it looks), and a function building mod-kit's line data (an object
  with `text` and a look such as `color`, `bold` or `dim`, a `{ divider: true }`, or a button), the
  whole top level function where it is the statement's own. Then every top level declaration any of
  those names, in that file or another of the mod's through its imports, and what each of those
  names in turn. A type draws nothing.
- **How an edit is judged.** What draws in the file, its comments taken out and its spacing made
  one space, is compared before and after the edit, beside the mod's other hook files as they are;
  any difference is a look change, however it is worded, so the #1263 divider, which names no
  drawing word, is held. Nothing else in the file is read, so a refusal Claude reads that names the
  card passes, unlike in a `.tsx` file, where the drawing words still decide.
- **Measured on the real mods** (`tests/test-mod-line-builder-reader.sh`, 2026-10-16, before #1296
  followed locals and parameters, after which 30 of 69 draw): every hook file is read, then
  19 of the 67 `.ts` files held anything that draws (most of those only a drawing call or a
  guard's name on its blocked card), the divider added to the real `cardLines` is
  held and `DROPPED_AFTER_MS` is not. A generic arrow written `<T>(`, which status bar and scope
  modes use, could not be read by the JSX reader, so a `.ts` file is now read with no JSX at all.
- **The gaps, closed by #1296.** A value reaching a drawing call through a local variable or a
  function's parameter was not followed unless it built a run, so a guard's blocked card sentence,
  handed to its own `drawCard`, passed; and a shell write whose result cannot be read was held only
  where the file drew already, so one making a file that drew nothing draw was not seen.

### What #1296 changed, 2026-10-17

- **Values followed through locals and parameters.** From what draws, a name that is a local is
  followed to its declaration (and to each later assignment of a `let`), and a name that is a
  function's parameter to the argument at each call of that function, in its file and in each of the
  mod's files importing it. A callback's parameter (`ROWS.forEach(r => ...)`) is followed to what it
  is called on. A function a followed value calls gives it what it returns, never its whole body, so
  a refusal reader's matching is not drawn, only the words it returns. Each followed value is compared
  with what it treats as data or a test taken out.
- **What is not followed, measured first (L147).** Following every name ran into the guards' logic:
  over the 420 real edits to mods' `.ts` hook files in this repository's history (rules.ts at the
  parent of each commit, beside the mod's other hook files as they then stood), the first cut held
  141 where the #1275 reader held 62, most of the new ones logic. Each cut below was read off the
  edits it still held: what a call inside a followed value is handed (the files a card names are
  data, not its look); a ternary's condition, the left of `&&`, a comparison, `!` and `typeof`; what
  a method is called on (`args.find(...)`); a called function's own parameters and a line builder's,
  which are what they are given to show; and which surface a drawing call names (a blocked card's
  `toolUseId`, a band row's `mod`, `id` and `slot`). A local's type annotation stops at its line.
- **Measured after.** 87 of the 420 real edits are held where 62 were, and none the #1275 reader held
  is passed. Of the 25 newly held, about half change a sentence on a guard's grey card or add one
  (scope modes' refusals, the collision guard's, the design round guard's own card), the class #1296
  was about; the rest change which sentence a card picks or move its words into a constant. 30 of the
  69 real `.ts` hook files now draw anything, where 19 did. `tests/test-mod-line-builder-reader.sh`
  holds a real case each way: the design round guard's own blocked card sentence handed to its
  `drawCard` is held, and the store key it keeps refused calls under is not.
- **A shell write judged by what it leaves** (Dan, 2026-10-17: judge after, and undo). A shell write
  to a mod's `.ts` hook file that draws nothing yet runs, and the guard reads the file again once it
  ran (a `tool.call` hook around the `tool.check` judgement, and the subagent's own). One the command
  made draw, on an issue Dan has not answered for and not his Not a look change for that call, is put
  back: what the command wrote is written to the session's scratchpad
  (`design-round-guard/<call id>-<file>`) and read back first; the file is put back only while it
  still holds exactly what the command wrote; a file the command made is taken away with `rm`. The
  call then waits on Dan as a refused edit does, its result withheld for the guard's words; what
  the command printed is never repeated there, since only the tool's own result passes the secret
  guard's scrub (lessons review). Once per file, however many of the command's words write it. A copy that cannot be kept, a file changed again since, a
  put back that fails, or a file unreadable after the command each leaves the file as it is and says
  why, never that it was undone. The command's other effects stand. Sent again after Dan answers, the
  same command stands.

### What #1336 changed, 2026-10-19

- **A typed answer to "Is this design settled?" counts as Not yet** (Dan, 2026-10-19: "a typed
  response should always count as not settled"). A typed answer there is nearly always feedback on
  the design ("not yet, there is too much dead space in the boxes", a Slate round that day), and
  asking the same question again at once handed it back to him before the feedback was acted on. So
  it does what choosing Not yet does: nothing is recorded and no toast is shown, and Claude is told
  to take his words as the next round's feedback and to ask whether the design is settled only once
  he has seen that round (rules.ts `settledTypedSaid`). Only choosing Settled ever settles; typing
  the word settles nothing. A typed answer to the skip question is unchanged: it records nothing, is
  said in mod-kit's one wording with a toast, and the same question is asked again, since a refused
  edit waits on that answer and there is no round for words to feed.

### What #1524 changed, 2026-10-23

On 2026-10-22 in Slate, committing the settled design for the Slack channel picker
(`docs/design/slack-channel-picker.html`, written by `make-settled.py` after Dan answered Settled
for #2438) on its follow up issue #4074 was held as a look change and needed his Skip them. The file
is the design record itself and changes no screen. Dan, 2026-10-23, on #1524: "Let it through". His
sign off covers exactly this: a write of a file make-settled.py produced, under `docs/design`, whose
content is unchanged from what it wrote, passes; any hand edit to such a file is still held.

- **Unchanged is proven by a seal, never read from the blocks.** A hand edited settled design still
  carries its `decision-map` and `design-frames` blocks, so their presence proves nothing.
  `make-settled.py` now ends every file with one line, `<!-- design-settled sha256:<hex> -->`, the
  SHA-256 of every byte above it as UTF-8 (design_file.py `seal`). Regenerating from the recorded
  inputs was the other way, and was not taken: the spec, builder, chrome and fixture usually sit in a
  session's scratchpad, gone by the time another issue commits the file, and a terminal design needs
  Chrome to draw.
- **One rule, in the skill (L370).** Writing the seal and checking it are both in the design rounds
  skill's `design_file.py`, the one reader of a settled design's blocks. The guard copies none of
  it: it runs `python3 -I ~/.claude/skills/design-rounds/design_file.py --sealed` with the text on
  its input (rules.ts `sealCheck`), and passes the file only on exit 0 saying `sealed`. That also
  needs exactly one of each block, each JSON. An older design_file.py, which ignores the flag and
  exits 0 saying nothing, is held, as is a check that cannot run or exits otherwise, each said.
- **Where, and what is read.** An HTML page, the only kind make-settled.py writes, under
  `docs/design/` at the top of the checkout, in any case as the Mac's disk reads it (rules.ts
  `isDesignRecord`; a sealed stylesheet or component there is judged as any is, lessons review), whatever the issue's answers, the default branch
  included, since the design was settled on the issue it came from. The text is the one the call
  leaves, read before it runs: a Write's content, an Edit's or MultiEdit's change applied to the file,
  what a git checkout or restore alone puts back (`putBack`), or the source of one plain `cp` alone
  (no option, variable or pattern, nothing else on the line). Any other shell write there cannot be
  read first and is judged as before; the refusal then names the ways that go through, and for a
  text the check refused it gives the check's own reason.
- **What a forged file would need.** The path under `docs/design`, both blocks once each, and a last
  line holding the SHA-256 of the rest, which anyone who reads design_file.py can compute. The seal
  proves the text is unchanged since sealing, which is the hand edit Dan asked to keep holding; it
  does not prove make-settled.py did the sealing, and the skill's suite says so in a test. A forged
  record still changes no screen: every screen file it would be built into is judged as before.
- **Already passing, found while building.** Running make-settled.py straight into `docs/design`
  (`python3 ~/.claude/skills/design-rounds/make-settled.py settled.json docs/design/x.html`), the
  skill's documented command, is not held, in the guard's test world and live (measured 2026-10-23
  with a script that wrote nothing): no write is read from a script file's arguments, so the same is
  true of any screen file a script is handed. That is older than this change, which never runs its
  seal check for such a call (a test says so) and so neither relies on it nor widens it; it is
  recorded as its own finding. #1586 closed it, below.

- **Seen failing, #1588.** The two hold tests above (an edited page, a sealed page outside
  `docs/design`) were never seen failing: the second passed before the code existed, and the safety
  classifier refused, correctly, a mutation run against the real guard. `tests/test-design-guard-mutants.sh`
  now runs each against a broken copy that `tools/prove-it-fails.sh` makes, never the tree being
  worked in: a guard whose `isDesignRecord` takes every path fails the outside test, and one whose
  `settledRecord` passes without the seal check fails the edited page test. As its control, a copy
  whose only change is a comment's words fails neither, so the harness can say NOT PROVED. Each
  named test is first seen passing on the tree as it is, so one renamed or no longer run reads as a
  failure. Without a claude command (CI's Linux runner) the suite says UNMEASURED.

### What #1586 changed, 2026-10-23

Measured live on 2026-10-23 by the #1524 builder: a script file run with a screen file named only
as its argument (`python3 some/script.py <checkout>/app/page.tsx`, make-settled.py handed a page under
`docs/design`) was not held on a branch with no answer for its issue, because mod-kit's write reader
read no write from a script file's arguments.

- **Read in mod-kit, kept apart.** The write reader gives `runs` (mod-kit's `writes.ts`): each script
  file a command runs, an interpreter's script operand (`python3 gen.py`, `bash x.sh`, `node
  build.mjs`; never inline code, a script on standard input or awk's and sed's program file; as #1586
  shipped, `python -m` too, which #1682 now reads) or a script run by its own name (ending in a script language's extension, or named by `./`
  or `../`), with every word after it that may name a file, as a path where its words name one, a cd
  and a variable the command set followed. An option is none, `--name=value` gives its value, and
  an address or another machine's path is none. It sits apart from `files`, `changes` and `unnamed`,
  as `byGit` does, so the guards that judge those are unchanged: no build allows script runs by
  design, and ask before saving, overnight and the collision guard were left as they are, the same
  gap in each recorded as its own finding, closed by #1592 below.
- **Judged as an Edit of the file.** What a script writes cannot be read before it runs, so each file
  it is handed is judged as a write of it: a screen file is held on an issue Dan has not answered for,
  a test, a file in no checkout (the scratchpad) and any file of no look kind run, a mod's `.ts` hook
  file that draws nothing runs and is read again after (#1296; since #1576 any mod hook file, `.ts`,
  `.tsx` or `.jsx`, one that already draws included, below), and the guard's own record is
  refused. The refusal says the guard cannot read what the script does with the file (rules.ts
  `scriptUnread`); where the script only reads it, Dan's Not a look change lets that one call through.
- **The settled page went through by a cp, until #1593.** As #1586 shipped, a page under
  `docs/design` handed to a script was never seal checked, since there is no text to check before it
  runs, so make-settled.py run straight into `docs/design` was held on an issue with no answer. The
  skill wrote it into the session's scratchpad and copied it in with a cp alone, which #1524 reads
  before it runs and passes while sealed, and the refusal said so (rules.ts `SCRIPT_RECORD`, since
  deleted). Judging such a run after it ran and undoing an unsealed result, as #1296 does for a mod's
  `.ts` file, was the other way, and was not taken then. #1593 took it, below: such a run now goes
  ahead and the page is judged by what the run leaves.
- **What stays unread.** A file a script writes that no argument names (a path in its own text), a
  folder it is handed (`python3 codemod.py app/`), a module run with `python -m`, and a tool run
  through `npx` or a runner the reader does not take off; #1682 reads the module and the npx tool,
  below. A script that only reads a screen file is held too on an issue with no answer. Since #1593
  one handed a settled page under `docs/design` (`check-decision-map.py`) runs, and the page is
  judged by what the run leaves, below.

### What #1592 changed, 2026-10-23

The gap #1586 left in three other gates: `python3 tool.py ~/.claude/projects/<p>/memory/MEMORY.md`
wrote lasting memory without ask before saving asking, `python3 x.py payload/LESSONS.md` passed
scope modes' overnight LESSONS.md check, and a script handed a file another session was editing ran
past the collision guard, because each read `files`, `changes`, `unnamed` and `byGit` but not `runs`.

- **Each reads `runs` through the shared reader, no copy.** Every argument a script file is handed
  is judged as an Edit of that file is, in each gate's own way and with its own approval flow:
  - ask before saving (`rules.ts` `lastingFiles`) counts a lasting memory file handed to a script as
    one the words name, and asks Dan in the dialog as for any Bash save. For good approves that
    exact command in that folder (`saveKey` is the command and the folder for a Bash call), so the
    same call sent again goes through once, as an Edit's does. The refusal says the file is handed
    to a script, which may write it (`writesWhat`'s `handed`), never that it writes it (L11).
  - the overnight check (`overnight.ts`) refuses a script handed LESSONS.md as `write to LESSONS.md`.
    It has no approval: the call waits for the morning, as every other route to LESSONS.md does.
  - the collision guard (`collide.ts` `judgedWrites`) judges each argument with a path as an edit:
    asked of Sonnet when another open session edited it, and noted as this session's edit once it
    ran. Noting it costs at most a later judgment that comes back Proceed when the script only read
    the file, where leaving it out would hide a real clash (the same side the recorder takes).
- **Not read, by design.** No build allows running scripts, so `writesRefusal` (`nobuild.ts`) still
  ignores `runs`, now pinned by a test. Winding down's note of the files a call wrote
  (`winddown.ts` `filesWritten`) does not read it either; whether a script's arguments should count
  as this session's uncommitted work is recorded as its own finding.
- **Known cost.** A script that only reads a lasting memory file (`python3 check.py CLAUDE.md`) is
  now asked about, and one that only reads LESSONS.md is refused overnight. No documented routine in
  the config hands one to a script, measured by a search of the skills, commands and agents.

### What #3606 changed, 2026-11-30

A word a script is handed is not always a file. `bash signs-copy.sh check` run from a folder was
noted by the collision guard as an edit of `<folder>/check`, though no file of that name was ever
on the disk, and every other session in that folder that ran a script with the same word was then
stopped. In a shared checkout that made four stops in one day.

- **What changed is only what is noted, never what is judged.** A word a script file, a module
  (`python3 -m`) or a tool (`npx`, a test runner) is handed, which no write of the call's own names
  (`collide.ts` `handedOnly`), is looked for on the disk when the call is judged and again once it
  has run. Not there both times, nothing wrote it, and it is not noted as the session's edit. The
  word is still put to the judge before the call when another session's record lists it.
- **Still noted.** A file that was on the disk before the call, whether the script changed it, only
  read it or removed it; a file that is there after the call; and every word of a call that leaves
  its command running, since that command may write after the guard has looked: a call asked to
  run in the background, a command a lone `&` ends (mod-kit's `background`), and a call Claude
  Code moved to the background while it ran (`collide.ts` `mayStillRun`, read loosely from the
  answer).
- **Still noted whatever the disk says: a path one of the call's own judged writes names in the
  same words.** Those writes are the ones `judgedWrites` kept before this change: a file content
  goes into (a redirect, `tee`, `sed -i`, the target a `cp` or `mv` is given), a removal, a
  `touch` or `truncate`, and what git itself changes (a checkout of a path, `git restore`,
  `git rm`, `git mv`). No other git command is one: `git add check; bash x.sh check` leaves
  `check` a word the script was only handed. Nor is the file a `cp` or `mv` lands at inside a
  folder that is already there: in `cp a.txt dir; bash x.sh dir/a.txt` the words name `dir`, the
  guard works out `dir/a.txt` only afterwards, and `dir/a.txt` is taken as handed only.
- **It fails toward noting.** Only one answer of the disk counts as not there: Claude Code's
  `$.fs.stat` rejecting with ENOENT (`register.ts` `gone`, as the job watcher's `isGone` reads it,
  #2016). A link that leads nowhere is answered as a link, and a path in a folder Claude Code may
  not look into rejects with another code, so both stay noted, and so does a word for which the
  disk gives any other failure or no answer, before the call or after it. `$.fs.exists` is not
  asked, because it says "not there" for a link that leads nowhere and for a closed folder alike.
  A pipeline reader that does not answer leaves the word noted too, and none of these failures
  refuses the call. Running out of time is not one of them. Claude Code 2.1.333 gives a hook
  10,000 ms of its own time (`HookBudget` in the pinned types), which its `$` calls do not count
  against, and gives those calls together 1,200,000 ms at `tool.check` and `tool.call` (`opHoldMs`
  in its own code); a call to mod-kit's pipeline reader is cut on its own at 10 seconds and leaves
  the word noted. A `tool.check` hook cut as a whole is refused by its catch as not checked, as it
  was before this change, and a `tool.call` hook cut after the call ran notes nothing more for that
  call. In the test kit, with the test disk answering, the added looks cost a median of about 1 ms
  a call for 1 word and about 5 ms for 50, at a load near 200; on a live session it was not
  measured. What stat answers for a link and for a closed folder is read from Claude Code 2.1.333's
  own code, and the test world answers the same way; it was not measured on a live session.
- **Not built: never noting a script's arguments at all.** That would also drop a real write such
  as `--out=result.txt` whenever the reading of the disk is wrong, and needs Dan's word.
- **Known limits.** A folder or file a script was handed and only read is still noted, because it
  was on the disk. A file a script makes and removes again within the same call is not noted, and
  that includes the file a `cp` or `mv` of the same call lands inside a folder when the script
  then removes it. A script that returns while a child it started is still running, with no `&`
  in the call's own words, is taken as finished, so a word that child writes later is not noted.
  The two looks at the disk are all the guard knows of it: a path stat says is not there both
  times is taken as never written, whatever happened between them. A record that already lists
  such a word keeps stopping other sessions until its session ends.

### What #4014 changed, 2026-12-07

A script run through `find -exec` is handed each thing find finds, one at a time. mod-kit's reader
writes the command `-exec` runs with the folder find starts from standing where `{}` stood, so
`find . -name '*.md' -exec bash tools/x.sh {} \;` was read as `bash tools/x.sh .`, and the collision
guard noted the session's own checkout root as a file it had edited.

- **What changed is only what is noted, never what is judged.** mod-kit's reader marks such a word
  `found` on the run's argument (`writes.ts` `handedOf`): a word that is a folder find starts from,
  alone or as the value of an option, in a command its `-exec`, `-execdir`, `-ok` or `-okdir` runs,
  whether that is a script file, a module, a tool or a program the reader does not know. The guard
  takes the paths that are only such a word (`collide.ts` `foundOnly`) and, once the call has run,
  leaves out each one the disk says is a folder (`register.ts` `isFolder`). The path is still put
  to the judge before the call when another session's record lists it, as it was.
- **Still noted.** A start that is a file, which is then the one thing find hands on; a word the
  same script is handed by name beside `{}`; a folder a script is handed by name through no find
  (`bash x.sh docs`), which no part of this changes; a start the disk cannot answer for; and a
  start that is gone once the call has run, whose own name is then what changed.
- **What a folder on a record does, measured.** A recorded path is matched by its own name alone
  (`collide.ts` `othersEditing`). With another session's record holding the checkout root, an Edit
  of a file in that checkout and a shell write of one ran without a question, and the same `find
  -exec` of a script was put to the judge as a write of the root (the row "a folder on another
  session's record is asked about only by a call that names the folder itself" in the guard's
  `tests/register.test.ts`). So a root on one session's record never stopped every other session
  in the checkout: it raised a question only before a call that named the root itself.
- **What a session is no longer asked about.** After one session runs a script over a folder
  through find, a second session that does the same, hands that folder to a script by name, or
  removes it, is no longer asked on account of that run, because the run leaves no record. Which
  files the script changed cannot be read before or after it runs, so they are on no record
  either, as they were not before.
- **Not changed.** A program the reader knows writes (`sed -i`, `rm`, `cp`) run through `find
  -exec` is read as a write reaching the tree (#760), judged against every file another session
  edited under the folder, and still noted as the folder. A script through `xargs`, `xargs -I{}`
  or a `for` loop over a pattern is handed no word the reader can place, so nothing is judged or
  noted for it, and `parallel` is a program the reader does not know, judged and never noted.
  A folder already on a record stays there until its session ends.
- **Known limits.** The reader compares the word alone, so a word the command `-exec` runs spells
  exactly as the folder find starts from (`find docs -exec bash x.sh docs \;`) is read as where
  `{}` stood, and that folder is not noted either. find hands on the starting folder itself as its
  first entry unless a test rules it out (`-name '*.md'`, `-type f`; measured with macOS find), and
  that is not noted.
- **A second reader of the record.** While the Mac is asleep, the stale worktree check keeps a
  worktree an overnight session has worked in, read from that session's working folder and its
  recorded edits (`check-stale-worktrees.sh` rule 7, `lib/sleep-worker-places.py`). A worktree's
  root on the record counted as work in it. A session whose only recorded place in a worktree was
  a script run over it through find is no longer kept by that rule; the rules for uncommitted
  work, a recent change, an open pull request and a session's working folder are as they were.

### What #1576 changed, 2026-10-23

Building #1483, an Edit to scope modes' `nobuild.ts` was refused as a look change, and the builder
suspected words in a code comment quoting Dan's "picker answer". Then the #1524 builder found a shell
edit of this guard's own `register.ts` held while the same change by the Edit tool passed.

- **Reproduced first, and comments were not why.** Run against the real files, the #1483 edit turned
  `return inNotes(path) ? undefined : { what: ... }` into an if returning `undefined`, a second for
  the lesson approval, and `return { what: ... }`. No build's refusal is drawn on its blocked card,
  so the returned value is followed (#1296), and it was read whole: its `? undefined :` changed
  though the words drawn did not. Now a returned conditional, or an arrow's, is read as each value it
  may return, its test being what a value is only tested for, and a value drawn the same way twice is
  one value (rules.ts `drawnParts`). The real #1483 change now draws nothing new; changing the words,
  or a branch to draw something else, still does. Words in comments already drew nothing (#1341).
- **The shell route agrees with the Edit route.** A shell write to a mod's hook file, `.ts`, `.tsx`
  or `.jsx`, one that already draws included, now runs and is read again once it ran (afterShell),
  as #1296 did only for a `.ts` file that drew nothing (Dan, 2026-10-17: judge after, and undo). A
  `.ts` file is judged by `drawsChange` and a `.tsx` or `.jsx` file by the rule an Edit of it is
  (`nothingShown`), so a logic or comment change stands and a change to what the mod draws, on an
  issue Dan has not answered for, is put back with its text kept first, and waits on him. This
  replaces #1341's hold before the run, whose refusal told Claude to use the Edit tool. A file that
  cannot be read before the command runs is held whole, saying so (rules.ts `shellUnread`). An app's
  own screen file is still held before a shell write runs.
- **What judging after costs.** The command's other effects stand when a file is put back, and a put
  back can fail or meet a file changed again since, each said and never called undone, as #1296
  records.

### What #1682 changed, 2026-10-25

mod-kit's write reader gave no `runs` for a module run with `python -m` or a tool run through `npx`,
so `npx prettier --write app/page.tsx` changed a screen file past every gate reading `runs` (ask
before saving, the overnight LESSONS.md check, the collision guard, the design round guard).

- **Measured first (L147).** Over this Mac's transcripts for the 14 days to 2026-10-24, 33,918 Bash
  calls: 469 ran a tool through npx, 358 of them with a path among its words (vitest 215, prettier
  100, tsc 69, playwright 52, eslint 19, tsx 5), and 24 ran a python module, 17 with a path
  (unittest 13, http.server 4, py_compile 4, json.tool 2). pnpm dlx, yarn dlx, npm exec, bunx, pnpx,
  uv run and uvx ran none, so they are left unread.
- **Each is a run, as a script file is.** A module python runs with `-m` (read by python's own
  options in mod-kit's `program.ts`, `-I -m x`, `-mx`, `-W ignore -m x`) and a tool npx runs (past
  `--yes`, `--package` and `--workspace` and their values, or after `--`) are given in `runs`, their
  `script` the module or tool, with no `path`, every word after it that may name a file in `args`.
  Every gate reading `runs` judges them as it judges a script's arguments, with no change of its own.
- **What it costs.** A test runner handed a test file (`npx vitest run x.test.ts`, the commonest
  form) is now, to the collision guard, a possible edit of that file, as a script handed one has been
  since #1592; to the design round guard a test passes. A read only tool handed a screen file (`npx
  eslint app/page.tsx` without `--fix`) is held on an issue with no answer, and Dan's Not a look
  change lets it through. No list of tools that only read was added: such a list exempts whatever it
  misses (L96), and an exemption is Dan's to sign off.
- **Still unread.** A file a run writes that no argument names (a path in a script's own text), what
  is under a folder a run is handed (`npx codemod app/`, judged as the folder alone, which is no look
  file), npx's `-c` command line, and the runners above.

### What #1593 changed, 2026-10-25

Since #1586 a script run handed a settled page under `docs/design` was held on an issue with no
answer, read only scripts included (`check-decision-map.py`, `capture-web.mjs --design`), since what
a script writes cannot be read before it runs and so could not be seal checked (`SCRIPT_RECORD`, now
deleted).

- **Judged after it runs, as #1296 judges a mod's hook file.** The page is read before the command
  runs and again once it ran (afterShell, `record`): unchanged, it stands without the seal check
  being asked; changed, it stands while the design rounds skill's own check says it is still a
  settled design exactly as make-settled.py sealed it (register.ts `sealed`, the one call of
  `sealCheck` the before and after readings share). Otherwise, on an issue Dan has not answered for
  and not his Not a look change for that call, it is put back as it was, what the script wrote kept
  in the session's scratchpad first, a page the script made taken away, one it took away written
  back, and the call waits on him with the check's reason; the outcome is said as the page no longer
  being sealed, never as a mod's drawing (rules.ts `shellOutcome`'s `record`). A seal check that
  cannot run after is a page put back, never passed.
- **Fails closed before it runs.** A page that cannot be read before the command runs could not be
  judged after either, so it is held whole, saying so (rules.ts `shellUnread`).
- **What it costs.** The script's other effects stand when the page is put back, and a put back can
  fail or meet a page changed again since, each said, as #1296 records. make-settled.py run straight
  into `docs/design` now goes through; the skill keeps its scratchpad and cp route, which still does.
- **The remaining unread routes** are #1682's, above: a module and an npx tool are now read; a path
  in a script's own text, a folder handed to a codemod, npx's `-c` and the other runners stay known
  limits.

### What #1904 and #1911 changed, 2026-10-29

A builder refused on its worktree's starting branch had Dan asked about "branch
worktree-agent-a09a06788b6ba53ab in claude-config" (2026-10-29, for #1859), a name he cannot place.

- **The issue is named, nothing else moves (#1904).** The skip question takes metadata `issue`, the
  issue the refused builder works on, as the settled question already did, and a subject on a
  worktree-agent branch is then shown as "issue #N in <repo> (this builder only)" in the question,
  its answers and the record's label (rules.ts `namedByIssue`; the subject carries its project's
  name for it). The key and the worktree a skip is also kept under (#1740) stay the branch's, so
  #1306's guarantee holds: no answer reaches another worktree or the main checkout. Keeping it under
  the issue was the rejected alternative, since a later builder for the same issue would inherit it.
  "(this builder only)" is in the label because the plain issue name reads as covering the issue
  everywhere, which it does not. Any other subject, or no issue named, reads as before; an issue
  that is not a whole positive number is refused by name with nothing asked. Contract 3, raised with
  the design rounds skill, since the question's metadata gained a key.
- **The answers name wording (#1911).** Since #1859 a hold can be for a message's words alone, so the
  third answer reads "Not a look or wording change" and the other two say "change the look or
  wording". The answer is matched by the constant, never stored, so nothing kept is stranded.
  Reversed by #2845, which names the look only again.
- **One reading of a .ts hook change (#1911).** `modHookTsShows`, a yes or no wrapper over
  `modHookTsHold` that only tests called, is gone; its tests now assert which hold each change gets
  (the look, a message's words, or none), which the wrapper could not tell apart.

### What #2294 changed, 2026-11-05

Dan, 2026-11-05: "if nothing on screen changes, why even ask me to skip. If you're confident that
nothing on screen changes don't ask me to make a decision and just skip design rounds
automatically". The same day a skip question for #2173 said "Nothing on screen changes" of an edit
adding a refusal Dan reads, so confidence comes from the guard's own reading, never the session's.

- **What passes.** An Edit, MultiEdit, Write or git put back to an app's React screen file (a .tsx or
  .jsx file that is no mod's hook file) that rules.ts `logicOnlyChange` reads as logic only: on the
  lines the change touches, no JSX, no string but a module's name, no template literal, no colour
  and no word a look is spelled in (`APP_LOOK_WORDS`: class, style, theme, colour, size, icon and
  the like, read on each part of a camelCase name); across the whole file every comment, string,
  JSX element, number and true or false the same, in order; no stylesheet or bare import coming or
  going and no import swapped for another. Only when every file the call waits on passes so.
- **What it leaves.** Nothing asked and no card. `auto:<the call's key>` in the mod's store holds a
  `DesignRoundAutoPass`: kind `no-screen-change`, when, the tool, the files, the issue it would have
  waited on, why (rules.ts `autoPassWhy`) and the call. Nothing reads it to let a call through.
- **What stays held.** A mod's hook file (its own readings, #1138 to #2161, decide it, and a
  message's words there were asked about until #2845, which kept the #2173 shape held); any string, comment or
  number change anywhere in an app file; a call also changing a file that is held for any other
  reason; an issue whose answers or checkout cannot be read; text the reader cannot follow; and a
  pass whose record cannot be written, which is held and asked about as before.
- **Known risk.** Logic decides which element renders, so a condition changed (`a > 0` to `a >= 0`)
  can show or hide something with no text changing. The issue allows logic; what Dan reads and how
  it looks are what is held.

### What #2261 changed, 2026-11-05

- **The guard says when it recorded an answer.** Its store is private, so nothing else could tell
  an answer it kept from one it ignored, and picker manners checked its question off on the issue
  either way (a typed answer, a dialog closed while Dan was away). Now, after storing Skip them or
  Settled for the issue, and only then, the guard raises
  `$.designRound.answered({ call, question, answer, options })`. Not a look change is not
  raised (lessons review of PR #2274): it lets one call through, records nothing for the issue, and
  the next look changing edit there is asked about again, so its question must stay open. The
  event is a noun of its own with a no-op default set in `engine.create`, the pattern
  `modkit.login` uses. The question is rebuilt by
  `skipQuestion` and `settledQuestion` and the answer is the constant, so no message Dan reads
  changed. A listener's failure is caught and never changes the guard's answer or refusals, which
  are exactly as before: nothing here makes the guard refuse less.
- **`/sleep` never asks or checks off a guard question.** An Open questions item in the guard's
  words is skipped, on the repair path for an answer already on record too, and named once among
  `/sleep`'s problems. The words test is `guardQuestion` in mod-kit's `hooks/designquestions.ts`,
  which `guardIgnores` now uses, copied byte for byte into picker manners, the guard and scope modes.

### What #2704 changed, 2026-11-10

Mid merge, the guard held `git checkout --conflict=diff3 -- <file>` on a mod's hook file as
changing how the screen looks. A file a merge leaves unmerged has no copy in the index (stage 0),
only the sides of the conflict, so #1158's read of `:<path>` failed (git: "is in the index, but
not at stage 0", exit 128) and the file was judged whole. Measured with real git 2.51.1 first: a
plain checkout or restore of such a file is refused by git and changes nothing, `--conflict` or
`-m` writes the conflict markers again and leaves it unmerged, and `--ours` leaves it byte
identical to the branch's own commit.

- **An unmerged file is judged against this branch's side.** register.ts `putBackOrOurs`, used by
  `changeOf` (React screen files) and `drawingChange` (a mod's hook files), reads `:2:<path>` when
  the index has no copy. That stage existing is what says the file is unmerged, so git's words
  are never parsed. The file on disk is then conflict marker text, no screen, so the change is
  judged from this branch's side, never the disk. With no side named, git refuses or writes the
  conflict again, so what it is judged as leaving is this branch's side too and the call passes;
  `--ours` passes alike.
- **Stricter in one place.** `--theirs` is judged from this branch's side to main's, so new words
  for a message or a new look on main's side are asked about, even when the file on disk already
  reads as main's side. A logic only difference passes.
- **What git cannot give is still said.** With neither the index's copy nor this branch's side
  readable (a file deleted on this branch and changed on main holds stages 1 and 3 only), the
  file is judged whole as before, and the refusal names both reads and what git said of each.
- Left as is: a settled design under docs/design keeps `putBack`; an Edit or Write resolving a
  conflict (until #3920, below), and `git checkout HEAD -- <file>` on an unmerged file, are still
  judged against the disk; and `git merge` itself is not read by mod-kit's git reader.

### What #3920 changed: an edit resolving a conflict, 2026-12-05

On 2026-11-28 the guard held two Edits that resolved merge conflicts in
`payload/mods/mod-kit/hooks/commands.ts`, the shell command reader the mods share, which draws
nothing. The guard never classed that file as screen code by its name. A file holding conflict
markers is text no reader can follow, `drawsChange` answers true whenever any hook file of the mod
cannot be read, and mod-kit draws (register.tsx, band.ts), so #3017's `drawsNothing` does not let
it through: while one conflict stood anywhere in mod-kit's hooks folder, every edit of its `.ts`
hook files was held, the edit taking the markers out included. Measured on the real conflict of
PR 3796's branch with main (two hunks in commands.ts, read with `git merge-tree`): judged from the
marker text the resolution is a look change, and judged from the branch's own side it changes no
look and no words.

- **An Edit, MultiEdit or Write of a file in conflict is judged from this branch's side.**
  register.ts `oursSide` reads `:2:<path>` with #2704's `putBack`, and `drawingChange` (a mod's
  `.ts` hook files) and `changeOf` (React screen files) judge from that side to the text the call
  leaves. The call still edits the file as it stands on disk. A resolution that draws what this
  branch does not (a styled run, a divider, another slot, a wider padding) is held exactly as that
  edit would be on a file with no conflict.
- **The mod's other hook files in conflict are read from that side too** (`oursSide.beside`, in
  `drawingChange` and through `hookFilesBeside` in `nothingShown` and `modWords`), so one conflict
  beside the file no longer makes the whole mod unreadable. Only while the edited file itself is
  in conflict: an edit of a clean file beside a conflict is judged as before.
- **Which files are asked about.** Only a file whose text holds git's opening marker, a line
  starting with seven `<` and a space (`CONFLICT_OPENS`), and stage 2 being there is still what
  says the file is unmerged. So an edit beside no conflict costs no git call, and a file already
  resolved on disk but not yet staged is read as it stands, which keeps a look Dan passed in one
  file visible to the edits after it. No TypeScript file under payload/mods holds such a line
  outside a conflict (measured 2026-12-05).
- **Never in a rebase.** In a rebase git's stage 2 is the branch being rebased onto and this
  branch's work is stage 3 (measured with git 2.51.1, both backends). `REBASE_HEAD` names a commit
  while a rebase has stopped, and `git rev-parse --verify --quiet REBASE_HEAD^{commit}` exits 1
  with nothing said otherwise, so with a rebase under way, or that question unanswered, no side is
  read and the edit is judged as before.
- **What cannot be read is said.** With no stage 2 (a file this branch deleted, markers in a file
  git holds merged), git failing or a rebase under way, the edit is judged against the text as it
  stands, and a hold names every read that failed (`conflictUnread`).
- **One hunk at a time.** An edit that leaves some markers standing gets no rule of its own: it
  is judged from this branch's side by the rules already there. Where what it leaves has a block
  open it passes as one edit of several (#1756), where the text still reads as code it is judged
  as code, and the edit taking the last markers out is judged from this branch's side either way.
  Both orders pass on PR 3796's two hunks.
- Left as is: a shell write to a file in conflict, which is held whole where its mod draws; an
  edit leaving markers in text that neither has a block open nor reads as code, held as before;
  and which side counts as this branch's during a rebase.

### What #2845 changed, 2026-11-12

Dan, 2026-11-12, choosing "any words": added, reworded or removed message text in a mod passes the
guard with nothing asked, kept on record as an automatic pass; only a change to how something looks
stops. A Slack alert's wording follows the `slack-alerts` skill and its checker since #3160, which
retired the guard that once held it.

- **Words pass, named.** rules.ts `modHookTsChange` (which replaces `modHookTsHold`) returns
  `{ look }` or `{ words }`, and `messageWords` names the words a `.tsx` or `.jsx` edit changes.
  A words change is never held: register.ts records it under `auto:<the call's key>` with the
  words in `why` (`autoPassWhy`, citing #2845), by an Edit, MultiEdit, Write, git put back or shell
  write alike. A shell write whose record cannot be kept is put back and held, as a look change is.
- **A refused command leaves nothing behind.** Dan, 2026-11-12: a shell command that changes a file
  the guard holds and undoes, and also a mod file only in a message's words, has the words file put
  back too, with nothing recorded (register.ts afterShell, `shellOutcome` `beside`). Run again once
  Dan answers, the words pass and are recorded then.
- **A pass that cannot be recorded says so (L11).** Held because its record failed, for #2294's
  logic only pass and this words pass alike, the call's refusal, card and shell outcome say the
  guard read it as leaving the look unchanged but could not record that (rules.ts `heldAs`,
  `shellOutcome`'s `unrecorded`), never that it changes the look or what the mod draws.
- **What stays held.** What a mod draws: a drawing call, JSX, a line builder, a colour or frame,
  and the words inside what is drawn (a band row, a pane, a card's text), which are drawing, not a
  message. An app's React screen file is unchanged (#2294): its text is still held.
- **Reversed.** The wording holds of #1837, #1841 (for #1823's "message wording should be asked
  about"), #1859, #1925, #1934 and #2161 (reasonsOnly and its helpers are deleted), and #2788's
  narrowing, which now decides which words are named, not which are held.
- **The answers name the look only.** The skip question's third answer is Not a look change again,
  and its other answers, the refusal and the reason kept say the look, never wording. Labels are
  worded by the guard alone, so contract 3 stands.

### What #2847 and #2830 changed, 2026-11-12

- **A script file's own code is read (#2847).** On 2026-11-12 the #2845 builder ran four python
  scripts from its notes folder that rewrote this guard's rules.ts by a path inside their code, and
  none was judged: a script was read only for the files it is handed (#1586). register.ts
  `scriptsRun` now finds each python or node script file a command runs (an interpreter's operand,
  or one run by its own name with a .py, .js or .ts kind of extension) and hands its text to mod-kit's
  write reader as a program on standard input (rules.ts `asProgram`), so it is read exactly as
  inline code is, with no second reader. Each file its code names and writes is judged as a write
  of it: a mod hook file is read again once the command ran, so one only read passes, and a screen
  file is held before it runs, saying which script names it (`scriptNamesFile`). Where its writes are
  not all named, a mod hook file its text names (`mentionedModHookFiles`), and a look changing file
  named from the top of the disk or home, are judged too; a relative look changing name there is
  not. A name its code writes where the folder it runs in cannot be followed, or a script that is
  there but cannot be read, is held as could not check.
- **Measured before shipping.** Over 14 days of this Mac's Bash commands (7,951 distinct ones
  naming an interpreter or a script; 1,927 ran a script file, 575 of them still on disk to read)
  and the repository's own 170 scripts, nothing was held before running and nothing was held as
  could not check. Eight were judged after running, each a script naming a mod hook file: five
  commands running the #2845 scripts, the case the issue names, and three scripts that only read
  one. Before the
  relative rule, seven commands were held, every one usage text, a docstring or a scratch repository
  fixture (make-switcher.py's `<out.html>`, an end to end test's `site/invoices/index.html`).
- **A write it could not follow says so (L11, folded in by Dan).** rules.ts `unsure` and
  `unsureCard` said "could not tell which issue or branch it belongs to" for every hold of that
  kind, a write the guard could not follow included (a folder git cannot list, a name a variable,
  pattern or command's output fills in, a script's write that cannot be placed). Those now say the
  guard could not check where the call writes, why, and to name each file where it can be read
  (the verdict's `unfollowed`); a checkout the disk cannot answer for keeps the branch sentence.
- **Not read.** A shell script's own commands, a script named through a variable or a command's
  output, a relative script name where the folder cannot be followed, a script written by the same
  command (it is read as it stands on disk), and a module a script imports. All but the command's
  output and the unfollowed folder were read from #2855 on, below.
- **A restore beside other commands is measured (#2830).** #2777 measured a git checkout or restore
  only where it ran first on its line, alone, in no pipe or background. register.ts `restoreAlone`
  now measures one wherever every command that runs before it, or beside it in a pipe or the
  background, can neither move a ref nor change the index (rules.ts `leavesGitAlone`: a reading
  command, or git reading only) or is another restore of named paths (`pathRestore`). Two restores
  where one reads the index (`indexSource`), and a line writing inside .git, stay whole, and the
  refusal names the command that may change what it puts back. A settled design record keeps the
  strict rule of one restore alone. This lets through restores held before, so it waits on Dan.

### What #2855 changed, 2026-11-12

- **Four more routes are read, by one reading.** Finding the scripts a command runs moved from
  register.ts into rules.ts `scriptsRunIn`, a pure function handed mod-kit's pipeline and the disk,
  so the sweep below ran the guard's own code. It now also reads: a shell script's own commands
  (`bash x.sh`, `./x.sh`, `source x.sh`; `scriptOf`), handed to mod-kit's write reader as the command
  line they are, each file they write, take away or empty by a name the reader places judged as a
  write of it, and the scripts it runs in turn, two deep (`SHELL_DEPTH`); a script named through a
  variable the command sets to one literal (`scriptPath`, through `shellVarPath`), `$HOME` and
  `$PWD`; a script the same command writes first with `cat > f <<'EOF'`, read as the text it writes
  (`heredocFile`, the file placed by mod-kit's write reader, as ask before saving's `appendAlone`
  places its append, so the guard keeps no second write reader); and each local module a python or
  node script imports,
  transitively, up to 32 (`importedFiles`, `MODULES_MAX`). A module, or a script a shell script
  runs, is named in a refusal with the script that brought it in.
- **Measured before shipping.** Over 14 days of this Mac's Bash commands (64,971 distinct ones, 63
  naming a Slack endpoint kept apart) 4,122 ran a script still there to read, and the repository's
  714 scripts were read too: nothing new was held before running, nothing was held as could not
  check, and nothing new was judged after running (the eight #2847 found are unchanged, plus one
  module in the repository that only reads a mod hook file). A positive control per route, eight
  commands aimed at a real mod hook file and a real stylesheet, was flagged every time, so the zero
  is a measurement. Shell scripts read in at most 211 ms (tests/test-mods.sh) and modules in 336 ms.
- **Left out, as they cannot be judged precisely.** A shell script's write whose destination is a
  variable it does not set to one value, a pattern or a command's output (a test's fixture folder,
  or the script's own arguments, which #1586 judges already), and what git puts back there; a script
  named by a loop's variable or one only the environment holds (313 of the 548 script words named
  through a variable in those 14 days, nearly all `for s in ...; do bash payload/hooks/test-$s.sh`;
  since #3214 one the command itself names through a variable it never sets is held as could not
  check, 1 of 63,461 recorded Bash calls in the 14 days to 2026-11-18, while a variable the command
  sets some other way, 206 calls, and one a shell script it runs never sets in its own text, 156 of
  63,505 calls with the hold built there too, stay left out as noisy);
  a script the command writes some other way (tee, an append, a body the shell may change), still
  read as it stands on disk (12); a module found
  only through a changed `sys.path` or an installed package; and a file run by its own name with no
  python, node or shell extension.
- **The two routes counted again for #3230, and what the count could not answer.** Over the 14 days
  to 2026-11-21, of this Mac's 49,003 recorded Bash calls (10,344 running a script file, each
  script read from disk as it stood on the day of the count, so a call whose shell script has
  since gone is missing from the second figure): 124 calls ran a script through a variable the
  command sets a way the reader does not follow, and 324 ran a shell script that names a script
  through a variable its own text never sets. By how the command sets the variable, the 124 are 60
  a variable set once to a literal (56 of them the whole word, `S=/x/gen.sh; bash "$S"`, which
  scriptPath does not follow, reading only `$N/step.py`), 52 a loop's, 12 a command's output, 2
  one of two literals and 1 some other way (a call with two variables counts under each). Of the
  324, 300 spell the script's own folder inline with `BASH_SOURCE`, the suites' line that sources
  suite-deadline.sh, which neverSetVariable takes for a variable never set; 25 use a variable that
  whatever ran or sourced the script sets, in 15 scripts, 9 of them pieces of a suite kept in a
  session's notes folder (one call has both, so the two come to 325). How many of either class name a look changing file at all was not
  measured: the step that reads each script with the guard's own readers was refused by the Slack
  drafts gate, since the recorded commands it is handed spell a Slack webhook host. So nothing was
  built, and both routes stay as they were.
  A hook can ask what Claude Code's environment holds for a variable named at run time only
  through `$.process.run` and printenv, as ask before saving does (`$.env.get` takes literal names
  alone). That is Claude Code's environment, not the shell's: it lacks what a shell profile sets,
  and a Bash call is a fresh shell, so it answers only for a variable no text sets. None of the 25
  calls' variables was in the environment of the count, and the 2 calls of the 14 days whose command
  never sets its variable are held already (#3214).
- **The #2991 fixture is held to the suite it is taken from (#3231).** The guard's test of the
  design rounds adapter suite runs on an excerpt of test-score-adapters.sh carried in
  register.test.ts. It said it was lines 46 to 48 and 166 to 315 word for word, which it was, and
  left out lines 41 to 45, which set `SKILL` and `ADAPTER`, so it ran make-settled.py and the
  adapter through variables it never set where the real suite sets both. A mod's test cannot read
  a repository file (measured: its runner refuses an import of node:fs, of a file outside the
  mod's folder and of a file that is not code, gives no Bun, process, require or fetch, and answers
  no `fs.read` beneath the plugins), so the fixture now carries lines 41 to 48 and 166 to 315 and
  names them in a `SUITE_2991-LINES` comment, and `tests/test-design-guard-suite-fixture.sh`
  compares the two on every run: each line word for word, and no line left out that sets a variable
  the fixture runs a script through, or one such a line uses in turn. A missing file, comment or
  line fails, saying so. With the five lines in, every verdict of the #2991 test is as it was.
- **mod-kit's python reader stops rereading the program (folded in by Dan).** The #2855 sweep found
  make-switcher.py took 1.4 to 4.1 seconds to read, every other script under 0.4. code.ts found a
  `.replace(` call's receiver (`receiverBefore`), the call a literal sits in (`pathCall`) and the
  name a literal is bound to by handing a regular expression the whole program before the place, so
  every call and literal read the file again, and `\s+$` backtracked across each blanked template's
  spaces. Each now reads back only as far as what it looks for can reach, a name's Path binding is
  asked once per name, and the answers are the same (old and new run side by side on every python
  file and inline program found, and on generated programs). make-switcher.py reads in about 10 ms.
  `lookedBack` counts the characters these readers read back, so mod-kit's test measures the work,
  not the clock.

### What #2792 changed, 2026-11-13

On 2026-11-11 a read only review agent cloned a repository into its folder under the session notes
folder to read it, and `rm -rf` of that copy was refused as a look change with no settled design
round. The copy is a checkout of its own, so its screen files were judged as a project's are. Two
copies, about 4 GB, were left behind. Reproduced as the guard's test before the change: the copy
on its default branch, held "for this session", and one file inside it held the same way.

- **Taking a file or folder away in a throwaway place is never held.** The session's scratchpad
  (rules.ts `inScratchpad`, as before) and anywhere inside `<home>/.claude/state/session-notes/`
  (`inSessionNotes`): known by the home folder, any session's and any project's, since a copy an
  earlier session left behind is as much a throwaway. The notes folder itself, a folder shaped like
  it anywhere else, and a path that climbs out with `..` are not in it.
- **A folder taken away there is never listed.** Listing every file under it with git was the
  costly half, and a listing that fails holds the call.
- **A write is judged as before.** A copy can be pushed, so what is written into one can reach the
  product. Only a removal passes: `rm`, `rm -rf`, a pattern matched in a folder there.

### What #3279 changed for a merge of the default branch, 2026-11-20

Since #3345 the guard asks git what a merge, rebase, cherry-pick, revert, switch, checkout of a
branch, hard reset or stash pop would bring into the working tree, and judges each look changing
file against the issue the branch names (Dan, 2026-11-19, "Ask only if a look file arrives"; the
README's design round guard entry lists the commands). Built that way, every branch that took main
in was asked again about a look change Dan had already answered on its own issue. Dan's answer on
2026-11-20, asked whether the guard should ask about look changes already on main: "Skip what is on
main (Recommended)". The comment on #3279 that records it that day gives the reason and the reach:
"A look change already on main has shipped, so holding a branch that takes main in protects
nothing", and it "covers only files whose change is already on the default branch. A cherry-pick, a
merge of any other branch, and a stash stay asked."

- **The one exemption among the moves, and it is an exemption.** Anything wider (another branch,
  another kind of move, a name pattern, a switch that turns it off) is a new decision of Dan's.
- **The default branch comes from the checkout, never from the command.** It is the branch
  `$.modkit.branch` reads from the checkout's own record of its remote, at the commit last fetched
  (the ref of that name under `refs/remotes/origin/`). mod-kit's fallback to a branch named main or
  master is not used here: a local branch is not proof of anything having shipped. The remote is
  never asked, so the answer is as old as the last fetch, which can only make the guard ask more.
- **Shipped is decided by commits, per file.** For the commit being merged, or rebased onto, git
  names the newest commit it shares with the default branch (`git merge-base`). Where that is the
  commit itself, all of it is on the default branch and no look changing file is asked about.
  Otherwise git lists what the commit holds differently from that shared commit
  (`git diff --name-status`), and exactly those files are asked about. So a branch holding main and
  one more commit is asked about that commit's files only, and a local main that is ahead of the
  remote's is asked about what it is ahead by, whatever it is called.
- **Only a merge and a rebase onto an upstream.** A cherry-pick, a revert, a switch, a checkout of a
  branch, a hard reset and a stash go through no part of this, even naming a commit of the default
  branch: none of them takes the default branch in, and a switch or a reset can also take the
  branch's own look changes away.
- **Where it cannot tell, it asks.** No default branch recorded for the remote, one never fetched,
  a detached head (mod-kit's reader names no default branch there), no commit shared, git failing,
  timing out or printing what cannot be read: every file is asked about as before.
- **Each skip is written to the guard's log** (rules.ts `onDefaultSaid`): the files, the command,
  and the commit of the default branch they were read against. It is the only trace, since nothing
  is asked and nothing recorded for Dan.
- **Costs reads of git only when a look changing file arrives.** Three for the rule itself: the
  default branch's commit, the shared commit, and, where the commit is not on the default branch,
  the list of what it holds beyond it. Each was measured at 10 to 32 ms for #3345. Since #3990
  part 2 a merge the rule is about to leave a file unasked in costs two more (the shared commit
  again, reading only stored history, and the list of merge programs), and three more on top of
  those in a checkout whose settings hold a merge program ("What #3990 part 2 changed", below).
- **Known limit.** The guard trusts the checkout's record of its remote. A command that rewrote
  that record by hand (the remote's branch ref, or which branch it calls the default) in an earlier
  call would make unshipped commits read as shipped. One on the same line as the merge is already
  held, as any command before a move is. Checking against the remote itself needs the network,
  which the guard does not use. Dan left this one open on 2026-12-03, and closed the other ways a
  checkout's records could mislead the rule ("What #3990 part 2 changed", below).
- **Proven against real git, not only the tests' stand in.** The questions were run by hand on a
  throwaway repository (git 2.51.1) for a merge of the default branch, of an older commit of it, of
  another branch, of a branch holding main and one more commit, of one that had merged main in, of
  a local main ahead of the remote's, and of an unrelated history; the tests' answers are those.

### What #3337 changed: the repository and the parent a git command names, 2026-11-21

A git command can name its repository and its working folder apart from the folder it runs in, four
ways: `--git-dir`, `--work-tree`, `GIT_DIR` and `GIT_WORK_TREE`. mod-kit's git reader skipped all
four and handed on only the folder `-C` names, so the guard asked the checkout the command ran in
which files a merge, a cherry-pick or a restore would change, and a look change brought out of
another repository, or into another folder, ran with nothing asked. Separately, a cherry-pick or
revert of a merge commit with a mainline number (`-m 2`) was read against the merge's first parent
whatever the number said.

- The reader hands the naming on and decides nothing. `$.modkit.git({ words, env })` gives `gitDir`
  and `workTree` as written, from the options and from the two variables in the `env` that
  `pipeline` gives the command. An option wins over its variable and the last of each wins, as git
  reads them. What `dir` means is unchanged, since other mods resolve it themselves.
- git is asked where the files land, the guard does not work it out. For a command naming either,
  the guard's questions are put as `git -C <folder> --git-dir=<repository> --work-tree=<folder>`,
  starting with `git rev-parse --show-toplevel`, and the files are judged in the project that
  folder is in. Measured with git 2.51.1 in throwaway repositories: with only the repository named
  the files land in the folder the command runs in; with only the working folder named the
  repository is the one found from that folder; a relative value is read from the folder `-C`
  names; each variable reads exactly as its option.
- A repository can keep its own working folder in its settings (`core.worktree`, as a submodule's
  repository does). Named by `--git-dir` or `GIT_DIR` alone, its files land there, not in the
  folder the command runs in (measured). Asking git covers that for a move and for `git am`. What
  git itself writes (a restore, a checkout of paths, `git rm`, `git mv`) is placed by mod-kit's
  write reader, which asks git nothing, so the guard asks git for such a command too and holds each
  file that may change the look where git's folder is not the one the words give.
- Nothing is skipped as already on the default branch for a repository named apart. The default
  branch is mod-kit's reading of the checkout on disk, which is not a reading of the repository
  the command names.
- `git am` lands its patch in the working folder the command names (measured), so it is placed
  there. `git apply` is left alone: measured, it changes the folder it runs in whatever working
  folder is named.
- Where the guard cannot tell, it holds. A value the shell fills in, an empty one, a repository
  git cannot answer for, an answer that is no one folder, and either variable set by an earlier
  command on the line (git reads it only if it was exported, which no reader here follows). For a
  move that earlier command already holds it, as any command before a move does; for a restore
  and for `git am` the guard looks for the variable's name anywhere but in a git command's own
  settings.
- The write reader never drops a path it gave before. Where it cannot know the working folder (a
  value the shell fills in, or either variable set by an earlier command on the line), it hands on
  the path in the folder the command runs in, as it did before #3337. That path is a guess. It is
  kept because the collision guard and winding down skip a git write with no path, so handing on
  none would have had two guards judge fewer calls than before. The design round guard does not
  act on the guess: it holds each such file that may change the look, from the git reader's
  account of the command and the command's own text. The lasting fix is for those two guards to
  hold what cannot be placed, which is its own issue.
- What git puts back is still read in the checkout the file sits in (`git cat-file`). A move's
  source is a full commit id, so another repository either holds the same content or the read
  fails, and a failed read judges the whole file. A restore with any `GIT_` variable or any option
  but `-C` on its line was already judged whole.
- The mainline number is read from `-m N`, `--mainline N`, `--mainline=N` and `-mN`, each of which
  git was measured taking. Parent 1 is what was always read. Past it, the guard lists the commits
  the command names (`git rev-list --no-walk`) and reads each against that parent
  (`git diff --name-status <commit>^N <commit>`, turned round for a revert). Reading the Nth block
  of `git log -m` was ruled out, because it names a parent by position in the output.
- A mainline number that is no whole number from 1 to 99, two that differ, and an option that may
  be the mainline one spelled another way (a shortened `--mainline`, `--no-mainline`, an `m` inside
  a run of short options) hold the command, with how to write it. A commit with no such parent is
  one git cannot answer for, and is held.
- Known limits. A session's own environment may already carry `GIT_DIR` or `GIT_WORK_TREE` before
  any command is typed, which no reader sees. Scope modes placed a git command by `-C` alone and
  was unchanged here; since the scope modes part of #3398 (below) it places one by every naming
  the reader hands on. The collision guard did too until #3398 (below), which has it ask about
  every checkout the command acts on. The shared reader kept only the last `-C`, while git reads
  each from the one before it, and #3398 added the folder a chain of them leads to.

### What #3398 changed: the folder more than one -C leads to, 2026-11-22

git reads each `-C` from the one before it. mod-kit's git reader kept only the last, so every mod
placed `git -C /a -C b merge y`, which runs in `/a/b`, in `<the folder it runs in>/b`.

- Measured with git 2.51.1 on macOS, in throwaway repositories `m/a`, `m/a/b`, `m/b` and `m/c`, run
  from `m` and asked `git rev-parse --show-toplevel`. `-C <m>/a -C b` and `-C a -C b` answer
  `m/a/b`. `-C a -C <m>/c` answers `m/c`: an absolute one starts again from itself. `-C a -C ""`
  answers `m/a`, `-C "" -C b` answers `m/b` and `-C a -C "" -C b` answers `m/a/b`: an empty one
  changes nothing. `-C a -C ../c` answers `m/c`. `-C nothere -C <m>/c` and `-C a -C nothere` both
  exit 128 (`cannot change to 'nothere'`) and run nothing, so a folder that is not there stops git
  wherever it stands in the chain. git's other global options between two (`-c core.x=y`,
  `--no-pager`) change nothing. `-Ca` and `-C=a` are no option (exit 129). A relative `--git-dir`
  or `--work-tree` is read from the folder every `-C` leads to (`-C a --git-dir=b/.git -C b` is
  refused: there is no `a/b/b/.git`).
- `$.modkit.git` hands that folder on as `chained`, as written and read as `dir` is, and only where
  it is not what `dir` says: never for one `-C` or none, nor for a chain whose last `-C` is
  absolute. A value starting `~/` or `$HOME/` is the home folder, as every path reader here
  takes it.
- `dir` is unchanged: the last `-C` as written. A mod that places a git command by `dir` judges
  exactly the calls it judged before, so nothing held under the old reading passes because the
  reader moved. A mod moves to `chained` in its own change, and decides there whether it goes on
  judging `dir` too. The collision guard was the first and scope modes the second (both below).
  The design round guard and the write reader's placing of what git itself writes still place a
  chained command by `dir`.
- Where the chain cannot be worked out, `chained` is null, the mark `pipeline` gives the folder of
  a command behind a `cd` it cannot follow, and never a guess. That is a value the shell fills in
  after another `-C` (`-C /a -C "$B"`: absolute or relative, which only the shell knows), a folder
  read from such a value (`-C "$A" -C b`: empty, `$A` changes nothing and git runs in `b`), a
  pattern, a brace list and another user's home. Only a later absolute `-C` makes it known again.
  One `-C` the shell fills in is still handed on in `dir` as written, as it always was.
- The answer to #3398's first open question, whether the shared reader should mark a path it can
  only guess: yes for the one place this reader would otherwise have had to guess, and that mark
  is the null above. The write reader's guessed path (a working folder named by a value it cannot
  follow) is not marked here. It is the write reader's to mark, in its own change.

The collision guard judged a checkout wide git command (a branch switch, `reset --hard`, `stash
pop`, `add -A`, `branch -D`) against the sessions in one folder: the last `-C` read from the
session's folder, else that folder. It handed mod-kit's git reader no settings and followed no
`cd`, so `git --git-dir=/other/.git --work-tree=/other checkout main`, the same through `GIT_DIR`
and `GIT_WORK_TREE`, `cd /other && git -C sub checkout main` and `git -C /other -C sub checkout
main` each ran unjudged beside a session at work in `/other`.

- It now asks about every checkout the command acts on. The folder it runs in comes from
  `$.modkit.pipeline` (where a `cd` leaves the shell) and the reader's `chained` or `dir`, put to
  git as `git -C <folder> -C <as written> rev-parse --show-toplevel`, so git reads a relative
  `-C` itself. For a command naming its repository or working folder apart, git is asked with the
  command's own naming where the files land, and which repository it is
  (`rev-parse --absolute-git-dir`): the checkout around that repository is judged, and so is every
  other session's checkout that git says is that same repository. With only the repository named,
  the files land in the folder the command runs in and the branch that moves is the named
  repository's (measured), so both are judged. The rule is `whereGit` in `collide.ts`.
- The folder the guard always asked about is still asked first, in the same words. A command
  judged before is judged as it was, and a plain command, one with one `-C` and one in the folder
  it runs in put exactly the one question to git they always put. Nothing more is asked while no
  other session is open.
- That old question is Dan's to drop. For `git -C /other -C sub checkout main` and for
  `cd /other && git checkout main` it names the session's own checkout, which git does not touch.
  Read as git reads them, both would run unjudged with nobody in `/other`. That is the correct
  reading and a loosening, so both questions are put until he decides (the test is marked his).
- Where the guard cannot tell the repository, it stops the command while any other session is
  open, and says to write every folder out in full. That is a `-C`, `--git-dir` or `--work-tree`
  value the shell fills in, a chain mod-kit marks null, a `cd` that cannot be followed before a
  relative folder, and `GIT_DIR` or `GIT_WORK_TREE` named anywhere in the call but on the git
  command itself (git reads an exported one, which no reader follows). Nothing is put to the
  judge and no session is told, since there is no checkout to name to either. Until now each of
  these ran unjudged. A folder git names no checkout for has nobody in it to ask, as before.
- A `-C` folder named with a variable the same call sets is followed, and the command judged by
  the folder the variable holds (Dan, 2026-11-22, asked to sign the stop above off: "Follow the
  variable first"). Counted that day over each Mac's recorded commands, the watched commands the
  guard could not tell were nearly all one form, `W=<folder>; git -C "$W" checkout ...`: 12 of 13
  on the personal MacBook and 11 of 12 on the work MacBook. Each ran unjudged before #3398 and was
  stopped by the bullet above. Followed, a folder where another session is at work is held as any
  command there is, and one where none is runs. The guard asks `$.modkit.pipeline` with
  `follow: true`, and `followedFolders` in `collide.ts` writes the value mod-kit gives into the
  word after each `-C` of git's own (one standing before the subcommand; a subcommand's `-C`, as
  in `git switch -C`, names a branch). The command is then read by `$.modkit.git` and `whereGit`
  as if the folder had been typed, and git is always asked about it, since the question the guard
  always put was put with the variable as typed and finds nothing.
- Following may only ever put the true folder where the guard had "cannot tell". It never guesses,
  and whether a variable can be followed is decided in mod-kit's reader alone (`fixedWords` in
  `commands.ts`, built from the tests the loop reading of #3272 is built from). A variable is
  followed only where all of this holds:
  - it is set in the run of plain settings the call opens with: statements that are only
    `NAME=value`, each ended by a `;` or a new line and nothing else, so it is set before anything
    runs, in the call's own shell;
  - the value is plain characters as typed (letters, digits, `_`, `.`, `/`, `-`), bare or in one
    pair of quotes: no space, no `~`, no `$`, no pattern;
  - it is set once, and its name is one letter, or mixes capitals and small letters;
  - no other word of the call names it, the call holds no heredoc and no `(( ))`, no sum, no
    `${...}` beyond `${NAME}`, no `eval`, `source`, `.`, `trap`, `alias`, `builtin`, `emulate`,
    `let`, `declare`, `typeset`, `local`, function definition or command named by a value, and
    nothing names `IFS`;
  - every word the shell fills in or matches against files, with a value the reading does not
    know, stands in a git command or is the value of a setting standing alone, since any other
    command may be a builtin handed a name only the running shell knows (`read $x`);
  - the use is the variable alone, `$W` or `${W}`, bare or in one pair of double quotes.
- So these are not followed and stay stopped: a variable set twice, after its use, in a subshell,
  a function, a loop, a branch or a group, as a setting in front of the command (which reaches git
  and not the word), from a command's output or another variable, or in an earlier call. Kept
  strict although the value could be worked out, each Dan's to widen: a name that is all capitals
  or all small letters of two or more characters (`REPO`, `wt`), `W=/a && git ...`,
  `export W=/a`, a value with a space or a `~`, `"$W/sub"`, a call holding a heredoc, a call where
  a command that is not git is handed a pattern or a value not known, and a repository or working
  folder named by a variable (`--git-dir "$G"`). The name rule keeps no list: a shell keeps names
  for itself that change with no word naming them (`cd` writes `PWD`, `RANDOM` is worked out when
  read), and each of the 166 names a fresh zsh 5.9 and bash 3.2.57 define on the personal MacBook
  is all capitals or all small letters of two or more characters, or `_` (measured 2026-11-22),
  so the form refuses them all and no list can be missing one.
- `followed` is given only to a reader that asks, the words are never changed, and only the
  call's own text is read so (never a substitution, a shell's script or a trap's text). Every
  other mod is handed byte for byte what it was handed: over the personal MacBook's recorded
  commands, none of the 11,659 calls with git in their text is read another way by `commands`,
  `pipeline`, `pipelineIn` or `commandWrites` asked as they were (measured 2026-11-22 against the
  reader before this change). A copy of mod-kit loaded before this takes no such option and
  follows nothing, so the guard stops the command as above.
- Recounted on the personal MacBook on 2026-11-22, over the same records and against the same
  base: of 242 calls holding a watched git command, 204 are asked the base's one question, 25 one
  more, 12 are followed and judged where they were stopped, and 1 still cannot be told. No
  command the guard could already tell is told another way, and every question the base put to
  git is still put first.
- What the reading cannot see, as the loop reading cannot: a function or alias the shell already
  had under a name the call uses, a builtin outside the lists above that runs text it builds a
  name in, and a sum a builtin works out from another variable's value. The one past command of
  the 13 that is not this form stands behind a `cd` into a folder a command made
  (`d=$(mktemp -d) && cd "$d" && git checkout ...`) and stays stopped.
- A question nobody answers stops the command too, while any other session is open (the lessons
  review of this change, 2026-11-22). Each question above was read as no checkout there when it
  failed, so the command ran with nothing asked. git exits 128 for every failure (measured,
  2.51.1), so its words decide. `not a git repository`, `cannot change to '<folder>': No such file
  or directory` and `this operation must be run in a work tree` are answers: nobody to ask there,
  as before. Anything else (a folder git may not enter, a repository it will not read, a timeout,
  the engine failing to run it) stops the command, and so does a throw from mod-kit's walk for
  the checkout around a named repository, which had been taken for no checkout. The refusal is
  the sentence above naming the question, with "Try again, or ask Dan." The walk answering null
  is still no checkout there.
- Not closed by that. The folder the guard always asked about, the folder of a command that
  cannot be read and the judge's own reads still take a failed git for nothing there, as they
  did before #3398. A folder that is not there when the guard asks has nobody to ask, though the
  command line may make it first (a clone, then a `cd` into it). `-C` into a repository's own
  `.git` folder has no working folder, so a command that moves a branch from there (`branch -D`
  works there, measured) is asked nothing. git's words are matched in English.
- Not covered: the files such a command writes are still placed by the write reader, by `dir`.
  A session's own environment carrying either variable before any command is typed is seen by
  no reader.

Scope modes placed a git command by the last `-C` alone, in seven places, each in its own words:
the merge and deploy rules, sleep mode's rule for a checkout or a switch, the reading a command
carries, the three notes kept for winding down (the branch a commit lands on, the files a patch
changes, the files a stash gives back) and winding down's agreed cleanup branch, which placed
the start nowhere. So `GIT_DIR=/other/.git git push` was judged by the branch of the folder it
was typed in, a checkout naming a primary checkout by `--git-dir` ran overnight from a linked
worktree, and a commit into another repository made this session's branch its own to finish.
Since the scope modes part of #3398 (2026-11-24):

- One file, `scope-modes/hooks/gitplace.ts`, says where a git command acts, from the reading
  `$.modkit.git` hands on, and every rule in the mod asks it. `readCommands` hands the reader
  the settings in front of the command and carries the whole reading (`dir`, `chained`, `gitDir`,
  `workTree`). It first asks the reader about a line whose answer is known, and a mod-kit loaded
  before it could say all of that throws, which every rule judging a call refuses on. The patch
  note, which asks the reader for itself, asks the same line.
- A repository or working folder named apart (`--git-dir`, `--work-tree`, `GIT_DIR`,
  `GIT_WORK_TREE`, or one of those variables or `GIT_COMMON_DIR` named anywhere else in the
  call, by one predicate, `gitEnvNamed`) is one that cannot be told, everywhere in the mod. That
  predicate reads the words of `echo`, `printf`, `grep` and `rg`, and the value of a commit's
  `-m`, as plain data: a commit message or a searched pattern quoting `GIT_DIR=` names nothing,
  but only where nothing in the call could carry the text on (no `$` or backtick, `eval` or
  `source`, redirect, pipe, `xargs`, function or command the reader cannot read). Anywhere else
  the text is believed, as before. The merge and deploy rules close on it, and on any word before
  the subcommand that only spells `--git-dir` or `--work-tree` (`gitSpellsNaming`, kept beside
  the reading because main's rule closed on those words), sleep mode refuses the checkout, the
  three notes note nothing and each says so (the branch, patch and stash notes, one line a call)
  and the cleanup branch is refused. It is not followed by asking
  git, as the collision guard follows it: a mod shares code only through mod-kit, and
  `whereGit` and `namedFolder` live in the collision guard.
- A chain of `-C` is followed by the three notes, to the folder `chained` gives. Sleep mode asks
  about that folder and about the last `-C` alone, as before, and either refusing refuses, so
  nothing refused under the old reading passes. The merge and deploy rules still take more than
  one `-C` for a repository that cannot be told, exactly as before: placing it where the chain
  leads is the right reading and a loosening, left for Dan in the pull request.
- The branch note places each commit, and each push naming no branch, by its own reading. Until
  then the first git command in the call that named a place answered for them all, so a read of
  this checkout in front of a commit into a repository named apart still made this checkout's
  branch the session's own.
- The agreed cleanup branch starts only where `dirsOf` and `$.modkit.workingTree` say the command
  acts on the checkout Dan agreed to it for. Anywhere else it is refused, with where it would
  have started, and his answer is kept.
- Counted on the personal MacBook on 2026-11-24, each rule asked of the mod's own modules from
  the base and from the change, over 66,149 recorded Bash calls dated 2026-10-25 to 2026-11-24:
  of 19,293 git commands in 14,867 calls, 19,292 are placed the same, 1 is judged more (a diff
  in a call naming a git variable, now one that cannot be told, with no verdict moved) and none
  is judged less. Every call is judged the same by the merge and deploy rules and by sleep
  mode under each stand in for the disk and the night's lists, and every note reads the same
  folder. No recorded git command has more than one `-C` or names its repository apart. The
  count's controls plant one command of each direction, and it stops if one is not reported.
- Not covered: a working folder named by a configuration key on the command line
  (`-c core.worktree=`), which the reader does not hand on; a gh command under `GIT_DIR`,
  still placed by the folder it runs in; `GIT_INDEX_FILE` and `GIT_NAMESPACE`, read by no
  rule; and a session whose own environment carries one of the variables before any command
  is typed.

### What #3280 changed: a file put back exactly as the default branch holds it, 2026-11-21

On 2026-11-19 a builder set its edit to a mod's `.tsx` hook file aside and ran
`git checkout origin/main -- <that file>` to see a new test fail on the unchanged file. The guard
held it, and the builder ran the test on an archive of main instead. Dan's answer on 2026-11-21,
asked whether the guard should let a file be restored to what main holds: "Allow exact restore
(Recommended)", the guard lets a look changing file be restored only when the file ends up byte
for byte what origin/main holds, which changes no look that has not already shipped.

- **Exactly main is decided from git, never from the command's words.** The default branch is the
  one #3279 reads: `$.modkit.branch`'s reading of the checkout's own record of its remote, as the
  ref under `refs/remotes/origin/`, at the commit last fetched. The guard asks git for the commit
  that ref stands at and for the commit the command's source names (`git rev-parse --verify
  --quiet`), and the two must be the same commit. So `origin/main`, a local main level with it and
  the commit's own id all pass, and a tag, another branch, a stash, a local main that is ahead and
  a local branch somebody named origin/main (which git reads before the remote's, measured) are
  told apart by the commit they are.
- **The commit must hold the file.** `git ls-tree -z <commit> -- <path>` must list exactly that
  path as a file (rules.ts `holdsAsFile`). Measured with git 2.51.1: it matches a name as written,
  in its own case, and no pattern. A file the default branch does not hold is one `git restore`
  takes away, which is a removal and is judged as one.
- **The command is its source and its paths alone** (rules.ts `wholeRestoreSource`):
  `git checkout <source> -- <path>`, the same without the `--`, and `git restore` with one
  `--source <source>`, `--source=<source>` or `-s <source>`. No option is read as harmless, the
  ones that only say where to write included: `-p` with answers piped in puts back part of a file
  (measured), and an option the guard does not know may do the same. One restore on the line
  written any other way leaves every file the call puts back judged as before.
- **Nothing before or beside it may change what the name means.** The same rule a restore read by
  its lines has (`restoreAlone`): only commands that read, or other restores of named paths. A
  fetch, a copy, a script, a `GIT_` variable, an option before the subcommand and a write inside
  `.git` leave it judged as before.
- **A copy set aside before the restore stays held, and the refusal says how.** Dan's answer on
  2026-11-21, asked whether a `cp` of the file may run before an exact restore in the same call:
  "Keep it held, say how (Recommended)". Where a restore would have gone through but for a command
  before it on its line, and the guard finds from git that the restore on its own would, the refusal
  gains one sentence (rules.ts `exactRestoreWay`): run what comes before it in an earlier call, a
  copy set aside outside the repository included, then the restore by itself or followed by a test
  run. No verdict moves, and no other refusal's text changes.
- **What runs once the restore has finished does not count, on a plain line.** Before this, any
  pipe on the line made every command on it count as beside the restore, so the ordinary
  `restore && test | tail` was judged whole. For this rule alone, on a line that groups nothing
  (rules.ts `plainLine`: no brace, parenthesis or backtick anywhere, quoted or not, and no word a
  compound command is written with) and puts nothing in the background, a command after the last
  restore that nothing is piped into, or that is piped from one which itself runs after, is left
  out (rules.ts `runsAfter`). A pipe out of a group runs beside everything in the group, which the
  order of the commands cannot show, so a grouped line keeps the old reading. The reading of a
  restore by its lines is unchanged: nothing that was held by its lines passes because of this.
- **Only a restore of named paths.** A folder is read file by file, each one git lists under it.
  A pattern is held as a write the guard cannot follow, as before. What a move brings in (#3279)
  is asked as before, and so is the same text reached by a Write, an Edit, a copy or
  `git show <commit>:<file> > <file>`.
- **The way back is not loosened.** Putting the changed file back over main's copy is a write like
  any other. From the branch's own commit it is judged by the lines it changes; copied back, an
  app's screen file is held before the copy runs and a mod's hook file is judged by what the copy
  leaves and undone where that draws something new; written whole it is held. A change that draws
  nothing new goes back unasked, as it always did.
- **Each one is written to the guard's log** (rules.ts `restoredSaid`): the file, the source, and
  the commit of the default branch it was read against. Nothing is asked and nothing recorded for
  Dan.
- **Costs three reads of git a file**, and only for a look changing file a restore names from a
  commit: two `rev-parse` and one `ls-tree`.
- **Known limits.** The limit #3279 names holds here too: the guard trusts the checkout's record of
  its remote, as old as the last fetch. What git writes is what a checkout of that commit writes in
  this repository, so a repository's own filters and line ending settings apply as they do to any
  checkout. Over 30 days of this Mac's session records the guard held six restores, three of them
  written this way from origin/main; none of the three would pass as built, two because a `cp` of
  the file ran before the restore in the same call (the builder's own shape) and one because its
  line, a test run piped through three commands after the restore, is not a plain one. The two
  with a copy stay held by Dan's answer above, and their refusal now says how. The third is covered
  by #3401, with no change to mod-kit's reader: a parenthesis in a quoted pattern no longer counts
  as grouping (What #3401 changed, below).

### What #3401 changed: a quoted parenthesis after an exact restore, 2026-11-22

`plainLine` read any brace, parenthesis or backtick anywhere in the call's text as grouping, so
`git checkout origin/main -- <file> && <test> | grep -E "(fail|pass)"` stayed held, though the
parentheses sit in a quoted search pattern. The rule the issue sets: a change may only pass a line
whose commands after the restore provably run once it has finished.

- **Nothing was added to mod-kit's reader.** It already says what this needs. It marks a word
  `literal` only where every pattern character in it (its list holds `(`, `)`, `{` and `}`) is in
  quotes or after a backslash and the word holds no `$` or backtick, so a subshell's parenthesis, a
  group's closing brace, a function's `()`, an unquoted pattern and a brace expansion are words it
  does not mark. And it marks where a command stands: inside a substitution, inside arithmetic,
  behind a shell, a runner, xargs or find, fed a heredoc, or unread (eval, ssh, an alias).
- **The rule** (rules.ts `groupsNothing`, asked by `plainLine` only where the text holds such a
  character): every command of the reading carries only marks that say nothing of where it runs;
  every word holding a grouping character is marked `literal`; and those words hold as many of each
  of the four characters as the text does, so one the reader left out of every word (a group's
  opening brace, which it looks past, a comment, a setting's value, a heredoc's body) is not taken
  as accounted for. A mark the rule does not know, one added to the reader later included, shows
  nothing, and the line is read as grouping, as before.
- **Two things read from the text, each only ever holding more.** A backtick anywhere, since no
  mark says one is text. And `$'`: the reader does not read such a string, whose `\'` does not end
  it, so it gave `echo $'\' x' | (cat; echo ran) #'` as one echo with a quoted word while bash and
  zsh ran the group (measured 2026-11-22). The reader's own gap is recorded for an issue of its own.
- **A compound command's word is read as before**, from the text, quoted or not: a search for
  `"then"` still makes a line no plain one. Not widened here, since the issue is the characters.
- **What newly passes** is a line the text test called grouped where the reading shows only quoted
  or escaped braces and parentheses in the words of the line's own commands: a search pattern, a
  test's name, a program for sed or for awk that holds no `$`. A quote that never ends passes too:
  bash and zsh refuse the command it is in and run nothing of it (measured the same day).
- **What stays held**, each pinned by a test seen held before and after: a subshell, a group and a
  pipe out of either; a substitution in double quotes or backticks; a process substitution;
  arithmetic; a function; every compound word; a heredoc; text handed to eval, a shell's `-c`,
  xargs, find's `-exec`, ssh, a trap or an alias; a command behind a runner (timeout, sudo, rtk),
  since the reader names what a command is behind and never whether that is a shell; an unquoted
  pattern or brace expansion; a word holding a `$`, so `awk '{print $1}'` and `"$X (y)"`; a comment
  or a setting's value holding one; a line that backgrounds anything.
- **Everything that passed still passes.** The reading is asked only where the old test said no.
- **Counted** over this Mac's session records (54,956 Bash calls, 2026-10-19 to 2026-11-22), with
  the rule modules of the branch and of its base: 26 calls put a file back from a source spelled
  as a default branch, written as #3280 reads it. The base passes 18 and holds 8, three for a
  command before the restore and five for one beside it. One of the eight is held by the plain
  line test alone, and the branch passes that one and no other: a restore, then a test run sent to
  a file, then that file searched for `"(fail)"` and cut. None is newly held. The count is an
  upper bound, since it cannot ask git what a past checkout held.

### A read of mod-kit left unanswered is asked once more (#3673, built 2026-11-28)

Claude Code cuts a call to another mod's noun off at 10 seconds (standing rule 4), in the words
"did not answer within 10000ms". The guard asks mod-kit six reads while it judges a call: the walk
for the checkout a file is in, the command reader, the write reader, the git reader, the branch
reader and the repository's name.

- **The count.** In the personal MacBook's session records of the 31 days to 2026-11-28 the guard
  held 29 calls because it could not check them. 22 were Claude Code stopping the hooks worker at
  a missed heartbeat, the last on 2026-11-25. 6 were one of those reads left unanswered: 4 the
  walk, 1 the command reader, 1 the write reader, every one from a subagent. 1 was a walk failing
  in other words. Of the 6, 4 were sent again unchanged and all 4 went through.
- **What an unanswered walk looked like.** The guard held it as a look changing file whose issue
  or branch it could not tell, told Claude to check out the issue's branch, and drew Dan a card.
  None of that was true of a file the walk would have found in no checkout, such as one in the
  session's scratchpad. That wording has no "could not check this call" in it, so the counts on
  this issue before 2026-11-28 could not see those 5 calls.
- **The change.** A read is asked a second time when its first ask got no answer, through
  mod-kit's one copy (`hooks/reask.ts`, which the collision guard now asks through too), and the
  call is judged on the second answer by the same rules.
- **One call, one second ask.** A call asks several of the six reads, and each second ask can wait
  as long as the first. So a call has one second ask in all (`secondAsk`, made where a hook starts
  on the call and handed to every read of it; the collision guard's calls have the same). The
  first read of a call left unanswered takes it. A later read of that call left unanswered is not
  asked again and fails at once, as it does with no second ask at all, its words ending "and not
  asked again, since an earlier read in this call had already been asked twice". With a second ask
  for each read, the independent review of this change (2026-11-28) drove one call through 13
  silences on a stand in for mod-kit where the code before the change held at the first.
- **Nothing is let through on a failure.** A second silence holds the call as before, with "and
  again when asked a second time" in its words, which a later count can tell from a hold after one
  ask and from the hold of a later read. A read failing in any other words holds the call at once
  and is not asked again.
- **The cost.** A second ask that also goes unanswered adds about 10 seconds before the same hold,
  once in a call. A second ask that answers lets the guard go on to its other reads, each of which
  can go unanswered once before the call is held, as on the code before the change. On the
  reviewer's 400 stand in cases (2026-11-28) no call met more than one silence more than the same
  call did before the change (326 the same number, 74 one more), and the most in one call was 3,
  where the code before the change met 2.
- **Not verified: that the wait does not spend the hook's own 10 seconds.** Standing rule 4's probe
  measured a child process, which does not count against a hook, and `$.clock.sleep`, which does,
  and nothing for a wait on another mod's noun. The only basis is 5 session records: the
  collision guard, which already asks twice, refused 5 calls after a second silence, about 20
  seconds of waiting, each in its own words and none in the words of a hook cut for time. If the
  wait does count, the hook is cut and its catch holds the call, which is still a hold.
- **Not built: letting a scratchpad or notes folder file through before the walk.** A write into
  a copy there is judged as any write is, since a copy can be a checkout that is pushed (#2792).
  Skipping the walk for such a path would change what the guard decides.
- **Not built: the missed heartbeat.** The worker is Claude Code's, and a catch that judged the
  call again could outlast its 1,000 ms and let the call run (`hold.ts`).
- **Not verified: where a stopped worker shows since 2026-11-25.** No refusal for a stopped worker
  carries this guard's name after that day, and from 2026-11-26 the area check has 11 refusals
  that say only that it ran out of time, every one from a subagent. The worker is shared by every
  mod, so these may be the same event under another guard's name. Nothing measured connects them.
- **Not known.** How often the second ask answers, which leaves no trace in a session record.

### What #3990 changed: a move written behind something that runs it, 2026-12-01

The guard looked for a git move only in the commands mod-kit's reader names as git. A merge behind
a word or a program that runs it was named by that word, so it ran with nothing asked whatever it
brought in. Each was measured letting a branch's file land with real git 2.51.1 under zsh 5.9.

- **Read in the guard alone.** `rereadCommands` (register.ts) takes the commands mod-kit gave and,
  for each one that only runs other text (rules.ts `runsBehind`), reads that text through
  `$.modkit.pipeline` again, in the folder the command runs in and with the settings written in
  front of it, and puts the commands it holds in the command's place, again for what those run, six
  deep at most and held past that. The move it finds is judged by everything that judges the move
  written alone: the folder, what runs before it on the line, what git says it brings in. Only
  `movedTargets` reads this way. mod-kit's reader is not changed, because looking past zsh's words
  there turns `noglob cat FILE` from a program the mods do not know into a plain read for every
  mod, which a row of mod-kit's pins against and #3496 holds open as a question for Dan.
- **Text that names git nowhere is not read again**, so `noglob ls` costs no second read.
- **`noglob`, `nocorrect`, `-` and `builtin`.** The words after them are read again, each as the
  one word it was (quoted whole), so a commit named through a value the shell fills in is still a
  name the guard cannot hand to git, and is held as it is on the merge alone. bash runs none of
  the zsh words; the merge is asked about all the same. A `--` after `builtin` is read past:
  `builtin -- command git merge x` merged in bash 3.2 (zsh has no such builtin).
- **`coproc`.** Read past the same way, with the brace a group opens with: mod-kit gives
  `coproc { git merge x; }` as `coproc { git merge x` and `}`, and a group's later commands as
  commands of their own, which were already read. `coproc NAME { ...; }` is a parse error in zsh
  5.9 and bash 3.2 (measured) and a named coprocess in a newer bash, so the name is read past too
  and the merge judged. `coproc ( ... )` was already read as a merge with a command before it.
  zsh takes `coproc {git merge x}` as a group with no space after the brace (it merged in zsh
  5.9); mod-kit gives the brace as part of the first word, and the guard reads past it there and
  at the end of the last word.
- **`rtk err`, `rtk test` and `rtk summary`.** Measured with rtk 0.31.0: each joins its words with
  spaces and hands the text to `sh -c` (`rtk err 'touch a; touch b'` made two files), where
  `rtk proxy` runs its words as they are. mod-kit looks past `rtk` and `rtk proxy` and names `err`,
  `test` and `summary` as the program. The guard reads the joined text, past a leading `--`, so
  `rtk err 'git status; git merge x'` is a status and then a merge.
- **`eval` is held, never judged.** mod-kit already marks eval as run as text it cannot read, and
  the guard's move reading never looked at that mark. The shell reads eval's text a second time
  after filling in every value, so the words mod-kit gives are not surely the words that run. The
  guard reads the joined text, past one leading `--` (eval takes it as the end of its options:
  `eval -- git merge x` merged in zsh 5.9 and bash 3.2), only to learn whether it holds a git
  move (read or not, behind any of the words above, inside a further eval): if so the call is held as a move it could not read, with
  the way on (run the git command itself, with no eval in front) and nothing asked of Dan or of
  git. Text holding no git move and no git word the guard does not know runs as before, so
  `eval "$(ssh-agent -s)"` and `eval "git status"` are not newly asked. A git word the guard does
  not know holds the eval too, since inside eval it is never asked about: `eval "git lg"` and
  `eval "git lfs pull"` are held, told that the guard does not know the word, not that it is a
  move. The eval stays in the line as the command it was, so a move after it is
  still told to run alone. Not read: text that names git nowhere in the call (`eval "$CMD"`).
- **Text behind a word the shell works out is held as unread.** `eval $'git merge x'`,
  `eval 'git'$' merge x'` and `rtk err $'git merge x'` each merged in zsh 5.9 and bash 3.2:
  mod-kit hands a `$'...'` word on with its `$` and without its quotes, so a second reading of
  the words alone sees a program named `$git` (bash reads a `$"..."` word into its text the same
  way). Where the text eval or rtk hands to a shell names git
  and a command in it has a first word holding a `$` (`workedOutWord`), the call is held as text
  the guard could not read, with the way on (write the command plainly) and nothing asked of
  Dan or of git. No text shows whether such a word is a `$'...'` word: the shell the call
  is typed in takes backslashes and outer quotes away before eval or rtk reads its words
  (`eval \$\'git\' merge x`, `eval "\$""'git' merge x"`, `rtk err \$\'git\' merge x`), and it
  can put the dollar or the quote in from a value (`d=\$; eval "$d'git' merge x"`,
  `eval "${D:-\$}'git' merge x"`); each merged in zsh 5.9 and bash 3.2. So any `$` in the first
  word holds, a plain value among them (`eval 'g=git; $g merge x'`, `eval "git${empty} merge x"`,
  `eval "$HOME/bin/deploy.sh --from git"`), and the refusal says of the word only that it holds a
  `$` the guard cannot tell a `$'...'` word from a value the shell fills in by. The words behind
  `noglob` and its kin in that text are read again whatever they name alone, since `$d'git'` is
  handed on as `$dgit`. `eval $'echo hi'` and `eval "$CMD"` name no git and run. The same hold
  takes a
  command in that text whose first word holds a command substitution or backquotes anywhere in
  it: `eval "$(echo git merge x)"`, ``eval `echo git merge x` ``,
  `rtk err "$(echo git merge x)"` and, with the substitution after the first character,
  `eval "c$(echo ommand) git merge x"` and `eval "git$(echo) merge x"` merged in both shells, the
  guard having read only the command
  that prints the text. So does a command in that text that begins with a redirect and goes on
  to name git or a word the shell fills in (`redirectFirst`): mod-kit names the redirect as the
  program, and `eval ">out git merge x"` and `eval ">/dev/null $(echo git merge x)"` merged in
  both shells. It is held as text the guard does not read past; the same redirect on the plain
  command waits for pull request 3737. Each holds where the text names git, so
  `eval "$(ssh-agent -s)"`,
  `eval "$(direnv hook zsh)"` and `eval "git log --since=$(date +%F)"` (a git command that is no
  move, with one word filled in) run as before. Still not read, since the text names git
  nowhere: `eval "$(cat cmd.txt)"`, `eval "$(<cmd.txt)"` and `eval "$CMD"`.
  The shell that takes the text works out every word of it, so the hold reaches a first word
  found behind a further word that runs its command, at any depth inside eval's or rtk's text
  (`rereadCommands` hands down who handed the text over): `eval "noglob $(echo git merge x)"`,
  the same behind `nocorrect`, `-` and `coproc`, with backquotes, and
  `eval "noglob $'git' merge x"` each merged in zsh 5.9 with the first word of eval's text read
  as `noglob` and the word behind it as a program nobody holds, and
  `rtk summary builtin command "$(echo git merge x)"` merged in both shells. rtk's shell has no
  `noglob`, `nocorrect`, `-` or `coproc`, so `rtk err noglob "$(echo git merge x)"` merged in
  neither shell; it is held all the same, as `rtk err noglob git merge x` is judged. The eval or
  rtk command that hands the text over is the one held and quoted. This newly holds a worked out
  program behind such a word where the text names git and holds no move
  (`eval "noglob $(which git) status"`), told to write the command plainly. The same word
  with no eval or rtk around it is read as before: `noglob "$(echo git merge x)"` is one word to
  zsh, which finds no program of that name.
- **git straight after a `$` name names git.** The guard reads a call, and the text eval or rtk
  hands on, only where it names git, and it looked for the word with a word boundary. A digit or
  a letter before `g` is none. `eval "$1git merge x"`, `eval '$1git merge x'`,
  `rtk err '$1git' merge x` and `builtin eval -- "$1git merge x"` merged in zsh 5.9 and bash 3.2:
  `$1` is empty in a call that sets no positional parameter, so the shell runs git. And
  `d=\$; eval eval "$d'git' merge x"`, `d=\$; eval "eval $d'git' merge x"`,
  `d=\$; rtk err eval "$d'git' merge x"` and `d=\$; rtk err rtk err "$d'git'" merge x` merged in
  both: mod-kit hands `$d'git'` on to the inner eval or rtk as `$dgit`, text that showed no word
  git and was not read again. Two tests now (`namesGit`, `wordsNameGit`). A call's own text, and
  a shell alias's, names git where the word stands alone or straight after a positional
  parameter (`$1git`, `$10git`); the call still shows its quotes, so a name alone is not taken
  there (the next item says what else is) and `eval "$digit"` runs. Text put together from words mod-kit read names git where the word
  stands straight after any `$` name, at whatever depth of eval or rtk, since those words show
  no quote any more; its first word then holds a `$` and is held as a word the shell works out.
  `eval "$1"`, `eval "$@"`, `rtk err "$1"`, `eval 'eval $CMD; git status'` and
  `eval "rtk err $TEST_CMD && git status"` run as before. Newly held and no move:
  `eval "$1git status"`, and an eval or rtk whose text begins with a `$` name ending in those
  three letters, in a call that names git somewhere else (`eval "$digit" && git status`,
  `eval "eval $digit; git status"`): the words mod-kit hands on do not show whether a quote
  stood before the letters, so the guard cannot tell `$digit` from `$di'git'` there.
- **zsh's flags, subscripts and modifiers on a parameter are part of it.** zsh reads a
  parameter written without braces together with a flag before its name (`$=1`, `$~1`, `$^1`,
  doubled or together), a subscript after it (`$x[1]`) and modifiers after that (`$1:l`,
  `$x:t:r`, `$1:s/a/b/`), so with the value empty the text that follows is the word. zsh 5.9
  prints `true` for `"$=1true"`, `"$1:ltrue"`, `"$x[1]:ltrue"`, `"$*:ltrue"`,
  `"$1:s/a/b c/:ltrue"`, `"$1:sxaxbxtrue"` and `"$?:s/0//:ltrue"`; bash 3.2 keeps each as text.
  `eval "$1:lgit merge x"`, `eval "$=1git merge x"`, `rtk err "$1:lgit merge x"` and
  `d=\$; eval eval "$d:l'git' merge x"` ran, as on main (not run with real git; zsh is the
  shell a Bash call runs). Both tests now take git after `$`, any of the flags `=`, `~` and `^`,
  then a positional parameter, a parameter the shell sets (`$*`, `$@`, `$#`, `$?`, `$$`, `$!`,
  `$-`) or a name of ASCII letters, digits and underscores, then some of zsh's subscripts and
  modifiers, not all of them: a subscript that holds no `]` (`[1]`, `[1,2]`, `[(r)a]`), and
  modifiers that are each a colon and letters, digits or `&` (`:l`, `:h2`, `:t:r`, `:F:2:l`) or
  a swap of text (`:s`, `:gs`) whose halves one character parts, any but one outside the Basic
  Multilingual Plane, with no backslash before that character, and which holds no line break,
  carriage return or Unicode line or paragraph separator (the pattern's `.`) and may hold a
  blank. The sixth
  review found four kinds zsh also takes as part of the parameter that the two tests do not, 27
  of its 86 forms, each of which runs at main too and is left to issue #4041: a swap that quotes
  its delimiter with a backslash (`$1:s/a\/b/c/:lgit`), a subscript that holds brackets
  (`$x[(r)[ab]]:lgit`, `$x[y[1]]:lgit`, `$x[\]]:lgit`), `:F` or `:W` with a delimiter other
  than a colon or with more than letters and digits between its colons (`$1:F(2)lgit`,
  `$1:W,x,lgit`, `$1:F:1+1:lgit`), and `f` or `w` straight before a swap (`$1:fs/a/b/:lgit`).
  The seventh review found a fifth, also left to issue #4041 and also run at main: a swap with
  a line break in either half or as its delimiter (`eval "$1:s/a/b<line break>c/:lgit merge
  x"`), which the pattern's `.` does not take. The seventh review printed one example of each
  of the five with zsh 5.9, glued to the word `true`, and zsh printed `true` alone each time;
  for the rest of the 27 it is zsh's manual and source, not a print. The eighth review found
  more, also left to issue #4041 and also run at main: a `g` doubled before a swap
  (`$1:ggs/a/b/:lgit`), a name with a letter outside ASCII (`$é:lgit`; JavaScript's `\w` is
  ASCII, zsh's names are not), a swap parted by a character outside the Basic Multilingual
  Plane, as most emoji are (the pattern's `(.)` takes one UTF-16 unit; a delimiter inside the
  plane, U+2705 among them, is read), and a swap that holds a carriage return or a Unicode line
  or paragraph separator, none of which is a line break to zsh. zsh 5.9 printed `true` alone
  for an example of each, the paragraph separator in fix round 8. These are kinds found so far,
  not a full list. Each runs where a letter or a digit of a modifier stands straight before the word
  (`:lgit`); with the word straight after a bracket or a delimiter instead, the text names git
  as written and the command is held, for the `$` in its first word. In a
  call's own text a name counts only with a subscript or a modifier after it, so `$digit`
  stays a name. `${...}git` needed nothing: the word follows a brace, which is a word boundary,
  whatever the braces hold (`${=1}`, `${(z)1}`, `${1:l}`). Not taken: the flags that count
  (`$#1git`, `$+1git`), after which zsh prints a digit before the word; and a modifier outside
  braces that follow a name (`${x}:lgit`), which zsh keeps as text. Newly held and no move:
  `eval "$1:lgit status"`, and an eval or rtk whose text begins with a `$` name, a colon and a
  word ending in those three letters (`eval "$x:legit"`, whose refusal says the text names git,
  which it does not: zsh runs `egit` there); `eval "$HOME/bin/legit"`,
  `eval "$PATH:/opt/legit/bin/tool"` and `eval "$TOOL --count=$digit"` run.
- **A git alias is read from git, then judged like the command it stands for.** mod-kit reads
  `git mg feat` rightly as git with the first word `mg`; only git's settings say `mg` is merge.
  For a first word the guard does not know as a command git ships (`mayBeAlias`: git runs its own
  command before an alias of the same name, measured with `git -c alias.status=version status`;
  the list holds every command git 2.51.1 ships, `git --list-cmds=main,nohelpers`, 167 names, but
  `symbolic-ref`, a word the check that no mod keeps its own branch reader forbids in a mod's
  code and that is not gone around; a row pins both sides against the measured list, and a
  refusal says of a word only that the guard does not know it), `aliasRead` asks
  `git -C <checkout> config --get alias.<word>`: exit 0 with the value, exit 1 and no message for no
  alias, anything else held. It asks at the top of the checkout the command runs in, where the
  move is judged, since one checkout has one set of settings and the folder as written may name
  none on disk (`git -C "$PWD" mg feat` was asked about in `<folder>/$PWD`, and held only because
  real git fails there). The value is split as git splits it (`splitAlias`, git's own
  split_cmdline rules), put in the word's place and read by `$.modkit.git` again, five names deep
  at most. A move is then judged by the same code as the move written alone, and quoted as the
  session wrote it. One more read of git for each such word; a word in the list of git's own
  commands costs none, and a name missing from that list costs one question, never a wrong answer.
- **Where the alias cannot be known, the word is held**, with the way on (run the command under
  git's own name) and nothing asked of Dan: `-c`, `--config-env`, a `GIT_CONFIG` variable,
  `HOME` or `XDG_CONFIG_HOME` on the command, which each ran a merge through an alias when
  measured or change which settings git reads (the two folders are where git looks for the
  person's settings; a `-c` or `--config-env=` setting holds only where it names an alias, a
  settings file to read in, git's help, a program for git to run, or is not written out in full:
  `-c color.ui=never` can make no alias, so the word is asked about as it is without it); a
  repository named apart; a
  folder that cannot be followed; a command before it on the line that is not `cd`, a read or a
  restore of named paths, since
  `git config alias.zz merge; git zz feat` ran the merge; git failing to answer; a value git
  cannot split. A shell alias (`!`) whose text holds a git move is held too, because the shell
  reads that text for itself; one whose text holds none runs. This newly holds a word that is no
  alias in those same places (`npm test && git lfs pull`), told to run on its own. So is the one
  command of git's own outside the list (`git fetch origin && git symbolic-ref
  refs/remotes/origin/HEAD`) and any command a later git adds. After a command that is no read
  the refusal says the guard does not know the word and could not ask git about it there, never
  that the earlier command "may change what git takes the word to mean", which is false of a
  command git ships, whose meaning nothing can change; a row drives every one of the 167 names
  through `npm test && git <name>` and fails on that sentence.
- **A write through a redirect before an alias word holds it.** `printf '[alias]\n\tzz =
  merge\n' >> .git/config && git zz feat` and `cat alt.cfg >> .git/config; git xm feat` merged in
  zsh 5.9 and bash 3.2: printf and cat count as reads, and git asked about the word before the
  line runs answers before the line has made the alias. For a word that may be an alias, a command
  before it that writes a file through a redirect (`writesThroughRedirect`: `>`, `>>`, `>|`,
  `&>`, `&>>`, `>&`, `>>&`, `<>` naming a file, and each with the `!` or `|` zsh takes after
  it; with real git `echo '[alias] zz = merge' >>& .git/config; git zz feat` makes the alias and
  merges in zsh 5.9) counts as a command after which git cannot be asked; a
  descriptor copied onto another (`2>&1`, `>&2`) and a write to `/dev/null`, `/dev/stdout`,
  `/dev/stderr` or `/dev/tty` do not. A move, and a command of git's own, after such a write are
  judged as before. Measured over 82 ordinary commands and twenty more with a redirect in them:
  none of the 82 and seven of the twenty are newly held, each an alias or a word outside the
  list right after a file is written (`echo done > log.txt && git lg`,
  `git log --oneline > /tmp/log.txt; git st`, `echo done > log.txt && git lfs pull`), each told
  to run on its own.
- **More than one `-C` before an alias word holds it.** git reads each `-C` from the one before
  it, so `git -C sub -C .. mg feat` runs in the checkout and merged through the alias (git
  2.51.1), where a reading of the last folder alone finds no checkout to ask in. An alias word
  behind two or more `-C` is held, told to write one `-C` with the folder written out.
- **A setting that names a program for git to run holds the command, whatever its word.** git
  runs the value of some settings as a program or a shell line (`core.fsmonitor` on any read of
  the index, `core.pager`, `core.editor`, `core.hooksPath`, `core.sshCommand`,
  `credential.helper`, `diff.external` and the rest of `PROGRAM_SETTINGS`, with the `pager` and
  `sendemail` sections whole), from commands that are no move, and hands a setting given with
  `-c` or `--config-env` on to every git that program starts. So
  `git -c core.fsmonitor='git merge x' status` lands a merge, and the merge's own git starts the
  program again without end. The list is read from `git help config` and from the manuals of the
  tools that run as git commands, which keep their settings in the same place: `svn.authorsProg`
  (git svn runs the file), `git-p4.port` (p4 takes a port written `rsh:<command>` as a command
  to run), `instaweb.modulePath` (a folder Apache loads code from), `help.browser`,
  `mergetool.<tool>.layout` (git's vimdiff tool builds a line from it that a shell evaluates,
  which is what the refusal says of it, since a layout names no program),
  and, with no manual on this Mac to read them from, git lfs's `lfs.customtransfer.<name>.path`
  and `lfs.extension.<name>.clean` and `.smudge`, and `hook.<name>.command`, which a later git
  runs as a hook. Two rules (`plain` in `givesGitSettings`, and `givesGitProgram`).
  Before a word the guard does not know, such a setting holds the command whatever the program
  is. Before any word, git's own included, it holds where what it names holds git in any capitals,
  holds a value a shell fills in or works out, or names a variable the command does not set
  (`--config-env=core.pager=PAGER`), and so does a setting whose own name cannot be read
  (`-c "$SETTING"`); the same in the text eval runs and in a shell alias. It reads none of this
  where the first point of "Seen and left" says nothing is read. A program written out
  that names no git runs before a word of git's own, as it does from git's files:
  `git -c core.pager=cat log`, `git -c core.editor=true commit --amend`. This newly holds, against
  main, each told to run without the setting: a helper, hooks folder, filter or key file whose
  name holds the word git (`git -c credential.helper='!gh auth git-credential' fetch`,
  `git -c core.hooksPath=.git/hooks commit`,
  `git -c credential.helper=/usr/local/share/gcm-core/git-credential-manager fetch`,
  `git -c filter.lfs.smudge="git-lfs smudge --skip -- %f" fetch`,
  `git -c core.sshCommand="ssh -i ~/.ssh/git" fetch`); a pager whose pattern holds `--git`
  (`git -c core.pager="less -p '^(commit|diff --git)'" log -p`); a value a shell fills in
  (`git -c core.sshCommand="ssh -i $HOME/.ssh/id_ed25519" fetch`,
  `git -c core.hooksPath="$PWD/hooks" commit`, `git -c core.editor="$EDITOR" commit`, a helper
  that holds `$TOKEN` or `$@`). A setting's own name is not searched for the word: git runs no
  part of a name, so `git -c filter.git-crypt.smudge=cat status`,
  `git -c diff.git-crypt.textconv=cat diff` and
  `git -c credential.https://git.example.com.helper=store fetch` run, and
  `git -c filter.git-crypt.smudge='git-crypt smudge' status` is held for its value.
- **A setting that holds an address is judged by the address.** `remote.<name>.url`,
  `remote.<name>.pushurl`, `submodule.<name>.url`, and `url.<address>.insteadOf` and
  `.pushInsteadOf`, which carry the address in their middle part (`ADDRESS_SETTINGS`), name no
  program by themselves, and nearly every GitHub address holds the word git, so alone they are
  not searched for it. One is held where the address holds `::`, which is how an address names a
  program for git to run (`ext::<command>`, and any `<transport>::<address>`, which runs
  `git remote-<transport>`), where it holds a value a shell fills in, or sits in a variable the
  command does not set, and the refusal says it names an address, with a way on that speaks of
  no command the setting was to run. The `::` of an IPv6 address
  in square brackets is not counted (`https://[2001:db8::1]/repo.git`, `ssh://[::1]/x`): git
  reads a transport's name only before a `::` at the start of the whole address, so as written
  such an address names none. A zone is a network interface's name and may hold a dash or a dot
  (`[fe80::1%br-lan]`, `[fe80::1%eth0.100]`). The brackets can still hide a `::` from this rule
  where a `url.` setting whose base is `ext` puts the transport's name in front of them
  (`-c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr.git] <command>'`): by git's manual and
  source (git-remote-ext(1), `builtin/remote-ext.c`) the ext helper drops a first piece that
  begins `%G` or `%V`, so its command is what follows the bracket (the sixth review's reading,
  not run with real git). That base is therefore one of the things an address that holds git is
  held beside (the next point). A
  `::` anywhere else stays held, since a `url.` setting can put the transport's name in front
  of it (`-c url.ext.insteadOf=q/ -c remote.o.url='q/::<command>'`); that still holds a `::`
  in a path (`https://host/ns::name.git`), which names no program.
  `git -c url."https://github.com/".insteadOf="git@github.com:" fetch`,
  `git -c remote.origin.url=https://github.com/o/r.git fetch origin`, an `ssh://`, a
  `git@host:` and a file path address run, as on main. A `url.` setting with a value filled in
  (`url."https://x-access-token:${GH_TOKEN}@github.com/".insteadOf`) is held as an address the
  guard could not read all of. Before a word the guard does not know each is held as a setting
  not written out in full, as before.
- **An address that holds git is held beside what has git run a program for an address.** Alone,
  git takes an address with no transport in front as a path or a host
  (`git -c remote.o.url='marker merge x' fetch o` is "does not appear to be a git repository",
  git 2.51.1). It runs the same address as a command where the remote's helper is ext and the
  ext transport is allowed:
  `git -c protocol.ext.allow=always -c remote.o.vcs=ext -c remote.o.url='<program> <words>' fetch o`,
  the same with `pushurl` on a push, and
  `git -c protocol.ext.allow=always -c url.ext:.insteadOf=e -c remote.o.url='e:<program> <words>' fetch o`
  (measured with a program that writes one line and calls no git; never with a value that calls
  git). So an address setting whose address holds the word git, in any capitals, is held where
  the same command also gives one of four things, and the refusal names which:
  `remote.<name>.vcs`; the ext transport allowed by a setting, which is `protocol.ext.allow` or
  `protocol.allow` (the setting for every transport with none of its own) set to `always` or
  `user`, or to a value the guard could not read; the ext transport allowed by
  `GIT_ALLOW_PROTOCOL=` written in front of the command (with the limits the first point of
  "Seen and left" names), where its list, parted by colons, holds
  `ext` in any capitals or is a value the guard could not read (git(1): the listed transports
  are allowed "overriding any existing configuration"; counted since fix round 6, and read
  only where no setting on the command already counts, so it holds more and lets nothing run);
  or a `url.<base>.insteadOf` or
  `.pushInsteadOf` whose base is `ext` alone or begins `ext:`, in any capitals (`ext` alone
  since fix round 6: the address can supply the `::` from inside square brackets, as the point
  above says, so `GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c
  remote.o.url='x[::%Gr.git] git merge x' fetch o` is held, with the transport allowed on the
  command, through the environment or not at all; a base that only holds those letters,
  `url.extra.insteadOf`, counts for nothing). `remote.<name>.vcs` itself is held whatever its
  value: git runs `git-remote-<value>` and hands it the remote's address. Only the ext
  transport runs an address as a command, so nothing else counts: the rule first counted any
  `protocol.<name>.allow` and any setting holding `ext:` or `fd:`, which held ordinary lines
  and told them git might run their address as a command
  (`git -c protocol.file.allow=always -c submodule.lib.url=/srv/git/lib.git submodule update`,
  `git -c protocol.ssh.allow=always -c remote.origin.url=ssh://git@github.com/o/r.git fetch
  origin`, `git -c protocol.http.allow=never -c remote.origin.url=https://example.com/r.git
  ls-remote origin`). Those run now, as do the file, ssh, http and https transports allowed or
  not, the ext transport set to `never`, and an `ext:` or `fd:` in a setting that puts no ext
  address in front of another (`-c core.sshCommand=ext:`, `-c http.proxy=fd:3`,
  `-c url.fd:.insteadOf=e`, `-c url.e.insteadOf=ext:`, each beside an address that holds git;
  the fd transport takes file descriptors and runs no program). An ordinary address beside the
  ext transport allowed is still held (`git -c protocol.ext.allow=always -c
  submodule.lib.url=/srv/git/lib.git submodule update`, and the same behind
  `GIT_ALLOW_PROTOCOL=ext`), told to run without the setting. A `GIT_ALLOW_PROTOCOL` that lists
  no ext (`file:https`), and one that lists ext beside an address with no git or beside no
  address setting (`GIT_ALLOW_PROTOCOL=ext git fetch origin`), hold nothing. With
  none of the four on the command, `git -c remote.origin.url='git merge x' status` and the
  same in `pushurl`, `url.x.insteadOf` and `url.x.pushInsteadOf` run: git reads the value as a
  path there, unless git's own files or the environment already name the ext helper for that
  remote and allow the transport, which no reading here sees.
- **A command the guard did not read into is not called a move.** A command found in a shell
  alias's text, or in eval's, that is wrapped deeper than the guard reads, or whose text eval
  or rtk hands to a shell behind a word it cannot read, was told it "holds a git command that
  may move committed work" (`eval eval eval eval eval eval eval "git status"`, and an alias
  `!eval "$(git rev-parse --show-toplevel)/run.sh"`). The guard established neither. The
  refusal now says the command names git inside more commands that each run the next than the
  guard reads, or gives the words the same text gets typed with no alias (`textUnread`), and
  that the guard could not read which command it is. A move the guard did read is still called
  one.
- **What the rule for a program setting does not read.** A form of this
  kind is never tried with real git and a value that runs git: the program is a script that
  writes one line and calls nothing. Not read: what the program does
  (`-c core.fsmonitor=./merge.sh`, a hooks folder whose hook merges, a word that spells git with
  quotes inside it), a transport the setting only allows
  (`git -c protocol.ext.allow=always fetch "ext::git merge x"`), a settings file read in with
  `-c include.path=` before a word of git's own, a program setting of a tool the list does not
  know (before `lfs`, `annex` or any third party word, `lfs.standalonetransferagent` runs), and
  the same settings by another door: in git's files, written there earlier on the line
  (`git config core.fsmonitor 'git merge x'; git status`), or given through the environment
  (`GIT_EXTERNAL_DIFF`, `GIT_SSH_COMMAND`, `GIT_CONFIG_COUNT=1` with `GIT_CONFIG_KEY_0` and
  `GIT_CONFIG_VALUE_0`, `GIT_CONFIG_PARAMETERS`). Each of those runs on main too. Before a word
  the guard does not know, a `GIT_CONFIG` variable holds the command.
- **`help.autocorrect`** was measured running none of `merg`, `statu` and `rebas`, and is not read.
- **Seen and left.** Each of these runs with nothing asked at this head and also on main for the
  plain command, so it belongs to the reading the mods share and not to the second reading built
  here. Where nothing else is said, it landed a merge when measured with git 2.51.1 under zsh 5.9
  or bash 3.2:
  - spellings that leave the rest of a command unread, found so far and not a full list, here
    and on main. mod-kit's reader reads nothing a git command holds after `--config-env` or
    `--attr-source` written with its value as a second word, for the values the points on those
    two options below name as leaving the rest unread (#4120). A value that begins with a dash
    the reader reads past, as one more option (`git --attr-source -x merge x` and
    `git --config-env -x merge x` are held); the points on those two options name the forms
    where the command runs all the same, and the `--config-env` point names more values that
    hold the command. "A two word `--config-env` or `--attr-source`" in this record means
    one with a value those points name as leaving the rest unread. It takes a word in front
    of a command for a setting only where it is a name, an ASCII letter or underscore and then
    ASCII letters, digits or underscores, followed by `=`; zsh takes more, and the reader takes
    such a word for the command and reads nothing behind it: `NAME+=value` (#4149),
    `NAME[1]=value`, a name with a letter outside ASCII (`é=1`) and a positional name (`1=x`),
    in front of the command or in the text eval or rtk hands over. More kinds ran with nothing
    asked here and on main in the test engine (the tenth and eleventh reviews, fix rounds 10
    and 11). Each is named by the forms measured, and nothing beyond those forms was measured:
    a setting word whose value holds a blank, in the forms the setting words point below lists
    (`FOO=(a b) git merge x`, `FOO=${X:-a b} git merge x`); behind `env` or `sudo`, a setting
    word the reader's pattern does not take (`env a.b=1`, `env a-b=1`, `sudo a.b=1`,
    `sudo a-b=1`, `sudo FOO+=x`, and `sudo a.b=1` after `-u root` or after `-E A=1`, each
    before `git merge x`; `env A=1`, `sudo A=1` and a plain `sudo` were held); zsh's short
    loops and `if` (`if [[ -n 1 ]] git merge x`, `if [[ -n 1 ]] then git merge x; fi`,
    `while [[ -z $done ]] { git merge x; done=1 }`,
    `while [[ -z $done ]] do git merge x; done=1; done`,
    `until [[ -n $done ]] { git merge x; done=1 }` and
    `until [[ -n $done ]] do git merge x; done=1; done`, and `if [[ -n 1 ]] { git merge x }`
    followed by `; true`, a line break, a comment (`# c`), `else { true }` or
    `elif [[ -n 1 ]] { true } else { true }`; with `;` before `then` or `do`, and
    `if (( 1 )) git merge x`, they were held); one of these in front of git: `xcrun`,
    `lockf /tmp/l`, `sandbox-exec -n no-network`, `taskpolicy -b`, `direnv exec .`,
    `mise exec --`, `op run --`, `watch -n1`, `npx` and `ssh localhost`
    (`lockf /tmp/l git merge x`); and zsh's `=git` as the plain command word (`=git merge x`).
    Behind `until ... {`, `while ... do`, `if [[ -n 1 ]] { ... }; true`, `sudo a.b=1` and each
    of those ten programs, `git -c core.fsmonitor='git merge x' status` ran too, which this
    branch holds alone.
    A form this record calls held can run written after one of these, so "held" in it means
    held with none of them before it. zsh 5.9 ran a command behind `NAME+=value` (the seventh
    review) and, in the locale a Bash call runs in, behind a name outside ASCII and a
    positional name (the ninth review); it ran a harmless command behind one example of each
    of the four kinds fix round 10 named, and behind `until ... {`, `while ... do`, `lockf` and
    `sandbox-exec` (the eleventh review). None of these words was tried with git, and `sudo`,
    `taskpolicy`, `direnv`, `mise`, `op`, `watch`, `npx` and `ssh` were not run in a shell.
    `if [[ -n 1 ]] { git merge x }` runs in the test engine with nothing after the closing
    brace too. zsh 5.9 refused it as a parse error where nothing follows that brace, and where
    `&& true`, `| cat` or `2>&1` follows it; with `; true`, a line break, a comment or an else
    part after the brace it ran a harmless `echo` inside (the twelfth review, fix round 12).
    `if true { git merge x }` runs in the test engine too, and zsh 5.9 refused it as a parse
    error in every form tried, with or without something after the brace.
  - quoting inside the word git: `g''it merge x`, `g\it merge x` and `"g"it merge x`, and with
    them `rtk err 'g''it' merge x`, `eval 'g\it merge x'`, `eval "g'i't merge x"` and a shell
    alias `!g\it merge x`. The guard looks for a move only in a call whose text holds the word
    git, and such a call does not. An escape that spells git inside a `$'...'` word is the same
    case and was not measured.
  - a program named `git-<word>` on the PATH: `git ext x` with a `git-ext` that merges costs one
    question to git (it is no alias) and runs. No reading here follows what a program does.
  - a `$'...'` word in the plain command (`$'git' merge x`, `git $'merge' x`, zsh's
    `noglob $'git' merge x`), and zsh's `{git merge x}` with no space after the brace.
  - two `-C` on the move itself (`git -C sub -C .. merge x`): the guard places a move by the
    last `-C` alone. mod-kit gives the folder the chain leads to (#3398) and the guard has not
    been moved to it.
  - zsh's `repeat 1 git merge x`, and `script -q /dev/null git merge x`.
  - git's own low level commands that move work (`git merge-octopus x`, `git merge-recursive`,
    `git subtree pull`, `git read-tree -m -u`, `git checkout-index`) are not read as moves, here
    or on main. They run after a command that is no read as they do alone. What each brings in
    was not measured.
  - `--config-env` and its value written as two words (`git --config-env alias.zz=ZZ zz x`).
    Closed in this guard on 2026-12-03 for the word as written: any git command with a bare
    `--config-env` among the words before what the reader takes for the git command is held,
    whatever it is ("What #3990 part 2 changed", below), so every form in this point that names
    one there is held now, and one whose word a shell fills in is not. A
    form where a two word `--attr-source` stands first and the reader takes its value for the
    command is not, and stays with #4338. The rest of this point is the record of what ran
    before that:
    git takes the alias (measured with `ZZ=version`, which printed git's version; the merge
    itself was not run), and mod-kit's git reader takes the value for the
    command's first word, so neither the alias nor a plain move behind it is read. The reach is
    wider than an alias (the seventh review): no setting written after that spelling is read,
    so `git --config-env x.y=Z -c remote.o.url='ext::git merge x' fetch o` and the same before
    `-c remote.o.vcs=ext` run, where the one word `--config-env=x.y=Z` holds them, and so does
    `GIT_ALLOW_PROTOCOL=ext X='x[' git --config-env url.ext.insteadOf=X -c
    remote.o.url='x[::%Gr.git] git merge x' fetch o`. The first two word setting itself is
    read where no two word `--attr-source` stands before it, with or without a setting after it
    (with the address setting before it, that form is held); a second one is not. A plain
    move written after it runs too (`git --config-env x.y=Z merge x`), where the one word `--config-env=x.y=Z` holds it. Main
    runs each too. Issue #4120 holds it. The values measured leaving the rest unread, each
    with `merge x` after it, here and on main (fix round 11): `x.y=Z`, `X.Y=Z`, `1.y=Z`,
    `x.y=$Z`, `'x.y=Z'`, `x.y\=Z` and an empty word. Held at this head, each with `merge x`
    straight after it: a value that begins with a dash (`-x`, `-X`, `-`, `-x.y=Z`, `--`, `-c`,
    `-C`, `'-x'`), which the reader reads past; one that begins with `$` or a backquote, quoted
    or not (`$X`, `"$X"`, `$'-x'`, `$'x.y=Z'`, `$(echo x.y=Z)`, `$(echo a b)`, `${X:-x.y=Z}`,
    `` `echo x.y=Z` ``, `$((1 + 2))`), whose setting the guard cannot read; and a plain word
    (`xy`, `HEAD`, `merge`). Main holds `-x`, `-X`, `-`, `-x.y=Z`, `--`, `'-x'` and `merge`
    there, and runs the others. Run here and on main: `stash` as the value
    (`git --config-env stash merge x`), and three forms where a later word stands before the
    move: `git --config-env -x --config-env x.y=Z merge x` (past `-x` the reader meets a second
    two word `--config-env`), `git --config-env -x HEAD~1 merge x` and
    `git --config-env -x stash merge x`; `git --config-env -x HEAD merge x` is held here and
    runs on main. Each value and form in these last four sentences answered the same written
    alone, after `npm test &&` and behind `HOME=` (fix round 12). Nothing beyond these forms
    was measured.
  - `--attr-source` and its value written as two words (`git --attr-source HEAD merge x`),
    found by the eighth review: mod-kit's git reader lacks it as it lacks `--config-env`. What
    the guard does turns on the value. This is what the test engine answered at this head and
    on main (the eleventh review, fix round 11), and nothing beyond these forms was measured.
    - A value that begins with no dash the reader takes for git's own word, so nothing after it
      in that git command is read as git's own options, neither a setting nor the move itself
      (`git --attr-source HEAD -c core.fsmonitor='git merge x' status` runs). Plain words that
      are not one of git's own commands on the guard's list (measured: `HEAD`, `main`, `a`,
      `v1`, `feature-x`, `main-`, `FETCH-HEAD`, `symbolic-ref`, the mixed case `Merge`,
      `Stash` and `STATUS`, and `HEAD` in quotes or with a backslash) the guard took for a git
      word it does not know: in `git --attr-source <value> merge x` it asked git once for an
      alias of that name and ran where there was none (and held where the alias is a move:
      `git --attr-source mg x` with `mg` an alias of merge), and it held the command where it
      could not ask, as behind a setting before it that it does not read in full
      (`git -c alias.zz=merge --attr-source HEAD zz x`), after `npm test &&` or behind `HOME=`.
      Main runs each of these. A value that
      is one of git's own commands on that list is asked about nowhere, and the guard reads the
      words after it as that command's words: of the 166 names, each tried as the value in two
      forms by the eleventh review and written alone by fix round 12, 160 run in all three,
      alone, behind a setting it does not read in full and after another command
      (`git --attr-source stash merge x`, `git -c alias.zz=merge --attr-source stash zz x`,
      `npm test && git --attr-source stash merge x`), and six are held in all three, here and on
      main: `merge`, `rebase`, `pull`, `switch`, `cherry-pick` and `revert`. The other values
      tried that begin with no dash were asked about nowhere, and each form tried with them
      runs, here and on main: `HEAD~1`, `origin/main`, `v1.0`, `HEAD^`, `HEAD:`, `@`, `+x`,
      `:/fix`, `refs/stash`, `stash@{0}`, a digit first (`1abc`, `2`, `1-x`), an underscore
      (`feature_x`, `FETCH_HEAD`, `ORIG_HEAD`), an empty word (`''`, `""`), a letter outside
      ASCII, `HEAD~1` in quotes or with a backslash, and a value the shell fills in (`$X`,
      `"$X"`, `$(echo HEAD)`, `$(echo a b)`, `` `echo a b` ``, `$((1 + 2))`, `${X:-HEAD}`, and
      `$(echo merge)`, which is the substitution in git's own word named below)
      (`git -c alias.zz=merge --attr-source HEAD~1 zz x`,
      `git --attr-source HEAD~1 -c core.fsmonitor='git merge x' status`).
    - A value that begins with a dash the reader reads past, as one more option, so what
      follows is read. Held at this head with `merge x` straight after it, each written alone,
      after `npm test &&` and behind `HOME=` (fix round 12): `-x`, `-X`, `-1`, `-`, `--`,
      `-HEAD`, `--no-pager`, `--git-dir=.git`, `--git-dir`, `--work-tree`, `-c`, and `-x` in
      single or double quotes, after a backslash or `""`, twice, and before `-C .` or
      `--attr-source=HEAD`; also `-x` in eval's or rtk err's text
      (`eval "git --attr-source -x merge x"`); and with a setting before or after it
      (`git -c alias.zz=merge --attr-source -x zz x`,
      `git --attr-source -x -c core.fsmonitor='git merge x' status`,
      `git --attr-source -x -c remote.o.url='ext::git merge x' fetch o`). Main holds those
      with `-x` (also quoted, after a backslash or `""`), `-X`, `-1`, `-`, `--`, `-HEAD`,
      `--no-pager` or `--git-dir=.git` straight before the move (and `-x -x`, `-x -C .`,
      `-x --attr-source=HEAD`), alone, after `npm test &&` or behind `HOME=`, and runs every
      other form here. With `-C` or `--namespace` as the value the reader takes `merge` for
      that option's own value and `x` for git's own word: `git --attr-source -C merge x` and
      `git --attr-source --namespace merge x` run at this head (asked once, as `x` is no alias)
      and on main; after `npm test &&` or behind `HOME=`, where the guard cannot ask, they are
      held here and run on main. `$'-x'` as the value (`git --attr-source $'-x' merge x`), a
      `$'...'` word, runs here and on main, alone, after `npm test &&` and behind `HOME=`.
      Run at this head and on main, each the same alone, after `npm test &&` and behind
      `HOME=`: `git --attr-source -x status`, `git --attr-source -x stash`, and these, where
      the move comes after a later word the reader takes for git's own: `-x HEAD~1 merge x`,
      `-x $(echo merge) x` and `-x --config-env x.y=Z merge x`. Run at this head written alone
      (asked once here) and on main, and held here after `npm test &&` or behind `HOME=`:
      `git --attr-source -x zz x` with no alias, `git --attr-source -x HEAD merge x`, and the
      option twice with a second value that begins with no dash
      (`git --attr-source -x --attr-source HEAD merge x`). Real git 2.51.1 refuses such a
      value: `git --attr-source -x check-attr -a
      README.md` answered "bad --attr-source or GIT_ATTR_SOURCE" (the eleventh review).
    The one word `--attr-source=HEAD` holds a move, and so do `--attr-source=-x` and every
    other value tried in that form. A comment on issue #4120 holds it.
  - a value the shell fills in where the text names no git: `eval "$CMD"`,
    `eval "$(cat cmd.txt)"`, `zsh -c "$CMD"`. Where the text does name git, a `$` in a command's
    first word is held (`eval 'g=git; $g merge x'`, `eval '${GIT:-git} merge x'`).
  - a substitution or a value in git's own word, where the command word is git:
    `git $(echo merge) x`, `git "$(echo merge)" x`, `git m$(echo erge) x`, the same after `-C .`,
    in backquotes and behind `noglob`, `sub=merge; git $sub x`, `git $AL x`, `eval git "$SUB" x`,
    `eval "git $(echo merge) x"`, `eval "git m$(echo erge) x"` and
    `rtk err git '$(echo merge)' x`. The hold on a worked out word is for a command's first
    word, and the guard does not know git's word here, so it finds no move. Main runs each too.
  - a command word that does not spell git: `eval "g$(echo it) merge x"` (the text names git
    nowhere), bash's `{git,merge,x}` with eval or without, zsh's `eval "=git merge x"`,
    `eval "/usr/bin/gi[t] merge x # git"`, and `GIT merge x` and `Git merge x` on a disk that
    takes capitals and small letters as one. Main runs each too.
  - an alias made on the same line by a read's own option, with no redirect:
    `uniq alt.cfg .git/config && git xm x`, `sort -r -o .git/config alt.cfg && git xm x`,
    `git log -1 --format='[alias]%n%x09zz = merge' --output=.git/config && git zz x` and the same
    with `git show -s`. Each of uniq, sort and git log counts as a read. Main runs each too.
  - `HOME` assigned as a command of its own: `HOME=$PWD/h; git xm x`, the same with `&&`, and
    before `git -C . xm x`. The shell has HOME exported already, so git reads the new home.
    `export HOME=...; git xm x` and `HOME=... git xm x` are held. Main runs each too.
  - git's help correcting a near name from git's settings: `git mrege x` where
    `help.autocorrect` is `immediate` in git's files. The guard asks for an alias of that name,
    finds none, and the command runs. Given with `-c` the setting holds the command
    (`git -c help.autocorrect=immediate mrege x` merged in both shells). Main runs it too.
  - a shell alias (`!`) whose text begins with or holds a substitution:
    `shz = !$(echo git merge x)` and `shw = !c$(echo ommand) git merge x`. The hold on a worked
    out word is for the text eval or rtk hands over inside such an alias
    (`!eval "$(echo git merge x)"` is held). Main runs both too.
  - a command substitution standing for the command with no eval or rtk around it:
    `noglob $(echo git merge x)` with no quotes, which zsh 5.9 splits into words and merged
    (measured with real git). The hold on a worked out word is for text eval or rtk hands to a
    shell.
  - a redirect before the command word of the plain command (`>out git merge x`,
    `noglob 2>&1 git merge x`), which waits for pull request 3737. In the text eval or rtk hands
    to a shell it is held.
  - a value that is no command word and makes one in the text eval or rtk runs:
    `s=\;; eval "true $s git merge x"`, `eval "true ${nope:-;} git merge x"`,
    `eval "true $(echo \;) git merge x"`, `s='&&'; eval "true $s git merge x"`,
    `s=\;; rtk err "true $s git merge x"`, `s=\;; rtk err true $s git merge x` and
    `o=\(; eval "echo \$$o git merge x)"` (14 such forms landed in both shells when the fourth
    review measured them). The guard reads `true $s git merge x` as one command whose word is
    `true`, and the hold on a worked out word is for a command's first word. Main runs each too.
  - a process substitution the text sources: `eval "source <(echo git merge x)"`. The guard
    reads the words inside as echo's. Main runs it too.
  - a helper reached by an address that is no setting's value, or by the address's own scheme:
    `git -c protocol.ext.allow=always -c url.ext:.insteadOf=e fetch 'e:git merge x'`, where the
    address is fetch's own word (not run with real git), and `git -c remote.o.url=foo://x fetch
    o`, which runs a program named `git-remote-foo` from the PATH. Main runs each too.
  - the ext transport allowed and named through the environment or a file read in, beside an
    address with git on the command, where no `GIT_ALLOW_PROTOCOL` stands in front of the
    command itself: `export GIT_ALLOW_PROTOCOL=ext;` earlier on the line, or
    `GIT_CONFIG_COUNT=2` with `GIT_CONFIG_KEY_0=remote.o.vcs`, `GIT_CONFIG_VALUE_0=ext`,
    `GIT_CONFIG_KEY_1=protocol.ext.allow` and `GIT_CONFIG_VALUE_1=always`, before
    `git -c remote.o.url='git merge x' fetch o`; the same with `url.ext:.insteadOf` in the
    variable or with `GIT_CONFIG_PARAMETERS`, `-c include.path=<file>` and
    `GIT_CONFIG_GLOBAL=<file>`. The address rule reads the command's own `-c` and
    `--config-env` settings and, since fix round 6, a `GIT_ALLOW_PROTOCOL=` written in front of
    the command, so each of these is held where that variable lists ext there (with the limits
    the first point of this list names); the other variables and a file read in are the doors
    named above for a program setting. From git's manuals, not run with real git. Main runs
    each too.
  - the setting words of the first point, by example: `FOO+=x git merge x`,
    `GIT_ALLOW_PROTOCOL+=ext git -c remote.o.url='git merge x' fetch o`,
    `GIT_ALLOW_PROTOCOL=ext FOO+=x git -c remote.o.url='git merge x' fetch o`,
    `eval "FOO+=x git merge x"`, `é=1 git merge x` and `1=x git merge x`. zsh and bash run the
    command with an appended value (printed for a variable of a neutral name in zsh 5.9 and
    bash 3.2). A command after such a word on the line is read (`FOO+=x; git merge x` is held).
    The seventh review found the two `GIT_ALLOW_PROTOCOL+=` forms and read them as the variable
    going unread; the eighth found the command goes unread, and the ninth the names outside
    ASCII and the positional ones. Main runs each too. A value that holds a blank, each before
    `git merge x`, in the test engine here and on main (the tenth and eleventh reviews, fix
    rounds 10 and 11): ran with `FOO=(a b)`, `FOO+=(a b)`, `FOO=( )`, `FOO=(-a b)`,
    `FOO=(1 2)`, `Foo=(a b)`, `FOO=(a $(echo b c))`, ``FOO=(`echo a` b)``, `FOO=${X:-a b}`,
    `FOO=${X:+a b}`, `FOO=$[1 + 2]`, `FOO=<(echo a b)`, `FOO=a{b, c}`, `FOO=(a b)` with a tab
    or a line break for the blank, `FOO=(a b) BAR=(c d)`, and `FOO=(a b)` in eval's text; held
    with `FOO='a b'`, `FOO="a b"`, `FOO=$'a b'`, `FOO=a\ b`, `FOO=$(echo a b)`,
    ``FOO=`echo a b` ``, `FOO=$((1 + 2))`, `FOO=()`, `FOO=("a b")`, `FOO=(a\ b)`,
    `FOO=($(echo a b))`, `FOO=${X:-"a b"}`, `FOO=${X:-a\ b}`, `FOO=${X:-$(echo a b)}` and
    `FOO=${X:-$((1 + 2))}`, and with `FOO=(a b);` as a command of its own before the move.
    Outside eval, every form that ran holds a blank, tab or line break in the setting word's
    value that is not inside quotes, `$(...)`, backquotes or `$((...))` and not after a
    backslash, and no form held holds one but the last; nothing beyond these forms was
    measured.
  - a setting given through clone's own option: `git clone -c core.sshCommand='git merge x'
    ssh://h/r d`, `git clone --config core.fsmonitor=...` and
    `git clone -c remote.origin.vcs=ext ...`. The guard reads the settings before git's word,
    and clone's `-c` comes after it (git-clone(1): the setting takes effect once the new
    repository is made, before it fetches). Not run with real git. Main runs each too.
  - an ext address in a setting the list of address settings lacks: `branch.<name>.remote`,
    `branch.<name>.pushRemote` and `remote.pushDefault` holding `ext::<command>`. That git
    takes an address there is from its manual and its source, not from a run. Main runs each
    too.
  - the word after a positional parameter typed plainly or in text handed to a shell by name:
    `$1git merge x` as the command itself, `sh -c '$1git merge x'`, `bash <<< '$1git merge x'`
    and `source /dev/stdin <<< '$1git merge x'`, and the same with zsh's flags and modifiers
    (`$1:lgit merge x`). The reading of git after a parameter is for the text eval or rtk hands
    over. `sh -c 'git merge x'` is held. Main runs each too.
  - letters of the word parted by a parameter: `eval "g$1it merge x"`, `eval "gi${x}t merge x"`,
    `eval "$1g$1i$1t merge x"`. The text holds the word git nowhere, as with quotes inside the
    word. Not run with real git; zsh 5.9 fills an unset parameter in as nothing. Main runs each
    too.
  - git after a parameter written in a way the guard does not read, in the text eval or rtk
    hands over (the kinds named under "zsh's flags, subscripts and modifiers" above, found so
    far and not a full list): `eval "$1:s/a\/b/c/:lgit merge x"`,
    `eval "$x[(r)[ab]]:lgit merge x"`, `eval "$1:F(2)lgit merge x"`,
    `eval "$1:fs/a/b/:lgit merge x"`, a swap with a line break in it
    (`eval "$1:s/a/b<line break>c/:lgit merge x"`), `eval "$1:ggs/a/b/:lgit merge x"`, a name
    with a letter outside ASCII (`eval "$é:lgit merge x"`), and a swap parted by an emoji
    outside the Basic Multilingual Plane or holding a carriage return or a Unicode line or
    paragraph separator. Each runs where a letter or a digit of a modifier stands straight
    before the word; with the word straight after a bracket or a delimiter the command is held, for the
    `$` in its first word. zsh takes each as part of the parameter (zsh's manual and source,
    and an example of each kind printed with zsh 5.9 by the seventh and eighth reviews and fix
    round 8), so with the value empty the word is git; none ran in a shell with git. Main runs
    each too.
    Issue #4041 holds the list.
  - a bracket that hides a `::` behind a `url.` setting git reads from somewhere other than
    the command: `git -c remote.o.url='x[::%Gr.git] git merge x' fetch o` where git's own
    files, or variables set before the command's own line, hold `url.ext.insteadOf=x[` and
    allow the ext transport (with `GIT_ALLOW_PROTOCOL=ext` in front of the command it is held). By
    git's manual and source the ext helper drops a first piece that begins `%G` or `%V` and
    runs what follows the bracket as its command; with no such piece (`x[::] git merge x`) it
    would ask for a program named `]`, and no such program exists on a Mac. With the
    `url.ext` setting on the command itself, such a form is held since fix round 6 where the
    address holds the word git and the guard reads both settings. It reads neither setting
    where the first point of this list says nothing is read. Kinds of this form that run, as on
    main, found so far and not a full list: the address setting written after a two word
    `--config-env` or `--attr-source`; the `url.ext` setting written after one, where nothing
    else the guard reads on the command allows the ext transport (`git -c
    remote.o.url='x[::%Gr.git] git merge x' --config-env x.y=Z -c url.ext.insteadOf='x[' fetch
    o`); and an address that spells the word with quotes inside it (`x[::%Gr.x] sh -c g"i"t%
    merge% x`), which is a program holding no git as the rule reads it. The `--attr-source`
    point above says where the guard holds such a form all the same. Main runs every form of
    this item that runs here. On this branch before fix round 6 such a form ran
    too: since the IPv6 rule with a zone of letters, and since fix round 5 with a zone that
    holds a dash or a dot. Not run with real git.
  The list of git's own commands is git 2.51.1's, so on an older git a name it lacks could be an
  alias there and would not be asked about.

### What #3990 part 2 changed: three ways past the rule for the default branch closed, one left open, 2026-12-03

The #3279 rule leaves a look changing file unasked where a merge of the default branch, or a rebase
onto it, brings the file in exactly as the default branch holds it. It trusts what the checkout's
own records say. The reviews of pull request 3965 recorded five ways of changing those records
first, with the merge command itself an ordinary one, and each was run with real git 2.51.1 on
2026-12-01. Dan's decision, by picker on 2026-12-03: "Close 2, 4 and 5, leave 1 (Recommended)".

- **Route 1 is left open (Dan, 2026-12-03).** The checkout's record of where the remote's default
  branch stands (its ref under `refs/remotes/origin/`, or which branch `origin/HEAD` names) can be
  moved by hand or with `git update-ref` and no message, and a merge of it then reads as shipped.
  Nothing inside the repository says what GitHub holds, so closing it means asking the remote on
  each such merge. That would newly ask wherever main has moved on GitHub since the last fetch
  (main took 13 to 42 commits a day here from 2026-11-24 to 11-30) and whenever the Mac is offline,
  which is why it stays open. `tests/test-design-round-merge-routes.sh` holds the open route by
  name ("route 1 is left open"), so closing it later is a decision and never an accident.
- **Route 2, a graft, is closed.** A line in `.git/info/grafts`, or `git replace --graft`, gives
  the default branch's commit a branch's commit as a parent, so `git merge-base` names the
  branch's own commit as shared and everything on the branch reads as shipped. Before a file goes
  unasked the guard now asks for the shared commit a second time reading only stored history
  (`/usr/bin/env GIT_GRAFT_FILE=/dev/null/none git --no-replace-objects -C <checkout> merge-base`),
  and where the two answers are not the same commit, or git cannot answer the second, every file
  is asked about. Measured: `--no-replace-objects` alone still reads the graft file, only the
  variable turns that off; pointed at `/dev/null` it makes git print its graft file warning on
  every run, and pointed at a path that can never be a file it is silent. The variable is set with
  `env` and not through the engine's own way of setting one, so the rest of git's environment is
  the one every other question is asked in.
- **Route 3, an expired reference log, needs nothing.** The rule reads no reference log, so an
  expiry changes no answer. It only limits how route 1 could ever be closed: after an expiry one
  line written by hand is all the log holds.
- **Routes 4 and 5, a merge program, are closed.** git hands a file both sides changed to the
  program `merge.<name>.driver` holds where the file's `merge` attribute names it (route 5), or
  where `merge.default` names it for a file with no such attribute (route 4), and the file comes
  out as that program writes it, with git saying nothing of the program. Before a file goes
  unasked the guard asks which merge programs the checkout's settings hold
  (`git config -z --get-regexp '^merge\..*\.driver$'`). With none, that one question is all. A
  checkout of this repository that claude-sync has set up holds one (`merge.ours.driver`), so there
  the questions below are asked on each such merge. With any, it asks for the `merge` attribute of
  each file about to go
  unasked (`git check-attr -z merge`), both as the checkout holds its attributes and as the commit
  being taken in does (`--source=<commit>`), and for `merge.default`; a file a program is named
  for is asked about, and the others go unasked as before. A rebase is why both readings are
  taken: measured, a merge reads the checkout's attributes and ignores the merged commit's, and a
  rebase reads them from the commit it moves onto. git looks a name up among the settings'
  programs before its own ways of merging (text, binary, union), so a program named like one of
  those counts, and `merge.default` naming one of git's own with no program of that name does not.
- **The command's own settings count too.** Found while reproducing route 4: with both settings
  given on the command (`git -c merge.pick.driver='<program>' -c merge.default=pick merge
  origin/main`) the same file landed with nothing in the checkout changed at all, since #3990 part
  1 holds a program setting on a command only where the program holds git or cannot be read. So a
  merge or rebase
  whose command gives `merge.default`, a `merge.<name>.driver`, a setting that reads a settings
  file in, or a setting whose name cannot be read (`-c`, `--config-env`), names where attributes
  are read from (`--attr-source` as one word, `GIT_ATTR_SOURCE`), or changes which settings files
  git reads (a `GIT_CONFIG` variable, `HOME`, `XDG_CONFIG_HOME`), has every file asked about. Any
  other setting on the command changes nothing: `git -c user.name=x merge origin/main` runs as it
  did.
- **And so do the command's settings for where attributes are read.** Found by the lessons review
  of this change, and reproduced before the fix: the guard puts its `check-attr` questions without
  the command's settings, so a command could have git read a merge attribute for the look file
  that those questions never saw. It needs a checkout whose settings already hold a merge program
  (as a checkout of this repository that claude-sync has set up does) and nothing in the checkout
  naming it for the file, and what lands is whatever that program writes. Measured with real git
  2.51.1 and the suite's program, each of these landed the other look on a merge of the default
  branch, and the first on a rebase too, while the guard let the command run unasked:
  `-c core.attributesFile=<file>` (an attributes file outside the checkout), `-c attr.tree=<commit>`
  (attributes read from another commit), and `-c core.ignoreCase=true` where the checkout's
  attributes name the program for the file in other capitals and its settings say capitals count.
  Each is now read like a merge setting on the command (`-c` or `--config-env`, the name in any
  capitals), and every file is asked about. The same given as `GIT_CONFIG_COUNT` with
  `GIT_CONFIG_KEY_0` and `GIT_CONFIG_VALUE_0`, in a settings file read in with `-c include.path`,
  as `--attr-source=` or as `GIT_ATTR_SOURCE` was already asked about, and the suite now holds a
  row for each. `GIT_ATTR_NOSYSTEM` is read the same way by name and was not reproduced: it takes
  the Mac's own attributes file out of the reading, and staging that means writing the file git
  was installed with. Measured as no route: `-c extensions.worktreeConfig=true` does not make git
  read a checkout's worktree settings file, which only the checkout's own settings turn on.
- **A line that writes one of git's files and then merges counts too (Dan, 2026-12-03, "Fix F1
  and F2 first").** Found by the review of pull request 4353: every question above is put before
  the command line runs, so `printf 'app/globals.css merge=pick\n' > .git/info/attributes; git
  merge origin/main` was judged by the checkout as it stood before the write, and ran unasked in
  the guard's test engine. A
  command that only reads (`printf`, `echo`, `cat`, `git log`) holds no move behind it, and a
  redirect lets one write any file. So before a file goes unasked the guard now takes every file
  the commands of the whole line write through a redirect, and has every file asked about where
  one of them may be a file git reads its settings or attributes from:
  - by its name alone, in any capitals: anything under a folder named `.git`, a `.gitattributes`
    file, `.gitconfig`, `gitconfig`, `gitattributes`, and `config` or `attributes` in a folder
    named `git` (the person's settings folder);
  - by git's own answer, asked only where no name settled it: a file inside either folder the
    checkout keeps its own files in (`git rev-parse --path-format=absolute --git-dir
    --git-common-dir`, which a linked worktree of a repository with no working folder needs), and
    a file a setting reads in or names as the attributes file (`git config -z --get-regexp
    --show-origin '^(include\.path|includeif\..*\.path|core\.attributesfile)$'`, a path that is
    not whole read from beside the settings file that names it);
  - wherever the guard cannot place the file: a name a shell fills in or works out (`> "$LOG"`),
    a folder it could not follow, either question failing or answering in a form it cannot read,
    or a file read in by a path it cannot place.
  A file anywhere else is a log or a note and changes nothing: `echo start > /tmp/merge.log; git
  merge origin/main` runs as it did. The whole line is read and not only what stands before the
  merge, because a line can write the file while a merge it put in the background waits
  (`{ sleep 2; git merge origin/main; } & printf ... > .git/info/attributes; wait` ran unasked
  in the guard's test engine).
  A write after the merge counts only where it can reach the merge (fix round 4, the second
  review's B3). On a plain line (`plainLine`, the reading a restore already has, with a
  `${NAME}` taken for the plain value it is) that puts nothing in the background, a command
  that runs only once the merge has finished (`runsAfter`) cannot, so `git merge origin/main;
  git status > "$OUT"` and `git merge origin/main && echo merged > "$FLAG"` run as they did
  before this closure. Every write still counts where the line holds a `&` that puts a command
  in the background, where the merge feeds a pipe (`git merge origin/main | cat >
  .git/info/attributes`), and where the line is no plain one: a group, a subshell, a `$(...)`,
  or a word a compound command is written with anywhere on it, so `git merge origin/main; echo
  done > "$LOG"` is still asked about, for the word `done`.
  And every write counts where a command on the line does not stand where the reader lists it
  (fix round 5, the third review's F1; `listedAsRun`). mod-kit lists a command it read from a
  shell's text, a here document or a here string before the shell that runs it, so for `sh -c
  'git merge origin/main' > .git/info/attributes` it gives the merge and then `sh >
  .git/info/attributes`. Round 4 read that second command as running after the merge and left
  its write out, though the shell the call runs in opens the redirect, and so empties the file,
  before `sh` starts, and whatever `sh` prints before the merge lands in the file before git
  reads it. The line ran unasked at fix round 4's head, a step back from round 3's. A line is
  now a sequence only where every command carries none but the marks that say nothing of where
  it runs (the set `groupsNothing` already trusts, and the folder the guard's own reading
  gives). The reader's mark for a command in a shell's text (`behind`) also stands on one
  behind a word it only looked past, so `rtk git merge origin/main && echo merged > "$FLAG"`
  and `env git merge origin/main; git status > "$OUT"` are asked about, as they were at round
  3: asked more than needed, never less. The reach is the whole line, not the merge alone (the
  fourth review's N3): wherever any command on it carries such a mark (one behind `rtk`, `env`,
  `sudo`, `timeout`, `command`, a shell's `-c`, `xargs`, or one fed a here document), a later
  write to a name the guard cannot place or to one of git's files is asked about, so `git merge
  origin/main && rtk npm test > "$LOG"`, `git merge origin/main && npm test > "$LOG"; rtk git
  status` and `git merge origin/main`, then `cat > "$OUT" <<'EOF'`, are asked, with the way on
  said first. The same lines writing to a whole path, or writing nothing, run. Taking the here
  document's mark into the rule was tried in a copy by that review and not built: every held row
  stayed held and five plain lines with a here document after the merge ran again. `sh -c 'git merge origin/main' > /tmp/merge.log`
  runs, as it always did, since the file is none of git's.
  A command that only reads and writes a file by its own words is read the same way: `sort -o`,
  `uniq` given a second file, and a reading git command given `--output`
  (`git log -1 --format='tformat:app/globals.css merge=pick' --output=.git/info/attributes`).
  The file is read from the command's words (`readerWrites`) and placed as a redirect's is, so
  `sort -o /tmp/sorted.txt names.txt; git merge origin/main` runs. The reading is loose toward
  more files and never fewer: a letter `o` in a group of sort's short options is taken for
  `-o`, and every word of uniq's after its first file is taken for the one it writes. After
  `--` every word of uniq's is a file (`uniq -- -x .git/info/attributes; git merge origin/main`
  ran unasked until fix round 4). git takes `--output` whole and no shortening of it (measured
  with git 2.51.1: `--outpu=` is refused by log, diff and show), so `--output-indicator-new` is
  no write. A file git writes this way is placed only by a whole path, since git reads another
  from the folder it was told to run in.
  What already held such a line outright still does, and is not changed: a command that does
  more than read before the merge (`cp`, `mv`, `tee`, `git config`), a redirect on a group or a
  subshell, and the merge's own redirect, whose words the guard takes for commits.
- **A move behind a redirect written before git's own command word is held (fix round 4, the
  second review's B1 and N1).** A shell takes a redirect anywhere in a command, and mod-kit's
  git reader takes the first word with no dash for the git command. So `git >
  .git/info/attributes merge origin/main` read as a command named `>`: no merge, and it ran,
  with the redirect emptying the attributes file before git read it. `git 2>&1 merge
  origin/feat` ran the same way, at this head and on main. The guard now takes such a redirect
  out, with the file it names (`redirectApart`), reads the command again without it
  (`behindRedirect`), and holds the command where what it reads is one it judges: a move, a
  word that may be an alias for one, a setting it holds, a word that is no plain word, or more
  than four such redirects. A command that begins with a redirect and goes on to name git (`>
  file git merge x`) is read again as text, past whatever runs the git command (`rtk`, `env`).
  Until fix round 5 that second reading was made only where a later word was exactly `git`, so
  a redirect before a shell or an eval handed the move as text was not read: in `2>&1 sh -c
  'git merge origin/feat'` and `2>&1 eval "git merge origin/feat"` the word is the whole text,
  and both ran (the third review's F3). It is now made wherever the words after the redirect
  name git (`wordsNameGit`, the test the guard already uses for text a command hands on), so
  mod-kit opens the shell's text and the eval's, and a move found there holds the command.
  A command that is no move behind the redirect runs as it did (`git 2>&1 status`, `>out
  git status`, which a test from #3990 part 1 already required, and `2>&1 sh -c 'git
  status'`). The refusal says to write the
  redirect after the command's own words, and to run a move with no redirect at all, since a
  move's own redirect is still held as it always was. Nothing is asked of Dan. mod-kit's reader
  is not changed (pull request 3737 holds it), and the mod's tests fail if a change there makes
  the reader hand on other words for these lines.
- **A move in a command cut at an input descriptor copied or closed is held (fix round 5, the
  third review's F2).** mod-kit's reader takes `>&` with its digits as one word and has no such
  reading of `<&`: it ends the command at the `&`. So `git <&- merge origin/feat` reached the
  guard as `git <` and `- merge origin/feat`, neither of them a merge, and ran, at every head
  and on main; and the same redirect beside one the guard reads undid that reading (`git 2>&1
  <&- merge origin/feat`, `git > .git/info/attributes <&- merge origin/main`). sh, bash and zsh
  each take `<&-`, `<&0`, `0<&-` and `3<&0` between a command's words and hand the other words
  on (measured by the third review). The guard now finds such a pair in the reader's list
  (`cutAtDescriptor`: a command whose last word is `<`, with a descriptor's number or none,
  then one whose first word is the descriptor: `-`, a number, a number and `-`, or a word the
  shell fills in), puts the two back together as the one command a shell runs, reads that
  again as text (`cutCommands`), and holds it where it is one the guard judges, as behind any
  other redirect. The refusal quotes the command as written and says to leave the redirect
  out. "One the guard judges" is a move or a word the guard does not know as git's own, as
  behind any redirect before git's word, so `git lfs status <&-` and `git checkout main <&-` are
  held too, and so are `2>&1 sh -c 'git lfs status'` and `2>&1 bash -c 'git checkout main'` by
  the reading above (the fourth review's N4); each refusal names its way on and asks nothing of
  Dan. A command that is no move runs with one (`git status <&-`), a `<` handed on as a plain
  word has no descriptor after it and is no cut (`git grep '<'`), and the reader's own list is
  left as it was, so no other command on such a line is judged differently. The reader's own
  fix belongs to mod-kit and is recorded for it.
- **`--config-env` with its setting as a word of its own holds the command (Dan, 2026-12-03, the
  same pick; #4120).** git takes `git --config-env <name>=<variable> merge x`, and mod-kit's git
  reader, which lacks that option, takes the setting for the git command, so the command read as
  no merge and ran whatever it brought in. The guard now holds any git command with that option
  as a bare word among the words before what the reader took for the git command, whatever the
  command is, and tells the session to write the setting in one word
  (`--config-env=<name>=<variable>`), which is read as it always was. It is held and never
  re-read: the reader's words after such an option are not git's, so nothing read from them is
  to be trusted. mod-kit's own list is not changed, so no other mod moves; #4120's first question
  (whether to add the option there) stays open. `--attr-source` with its value as a word of its
  own is the same fault, is #4338, and is not touched here.
  The hold is for the word as written. Where a shell fills the word in, the command still runs
  (the second review's B2, left open in fix round 4 and listed under "Not closed, and known").
- **Where it cannot tell, it asks**, as #3279 does: git failing, timing out, or answering any of
  these questions in a form the guard cannot read leaves the file asked about, never unasked.
- **A file kept asked about says why.** The refusal carries one sentence for it (the two answers
  differ, a merge program is named for it, the command gives merge settings, the line writes a
  file git may read them from, or git could not
  say), and the guard's log has a line beginning "design-round-guard: still asked about". A file
  Dan has already
  answered for on the branch's issue passes as any look change there does.
  Where the reason is a write on the line, the refusal gives the way on (`lineWriteWay`):
  before asking Dan anything, run the merge as its own command, with no other command on its
  line, and the guard judges it without the write the line makes. Until fix round 4 the
  refusal gave only its two standing ways on, a design round or Dan's word, for a merge that
  runs unasked alone. Round 4 put the way on after those two and the words "and no other",
  where a reader who stopped there asked Dan first (the third review's F5). Since fix round 5
  the refusal takes it out of its reason and says it first (`TRY_FIRST`, `triedFirst`), then
  gives the two ways on for a merge held then too; a subagent is told it before it is told to
  stop and report.
- **Asked only when a file is about to go unasked.** A merge that brings no look changing file, or
  none the default branch holds, costs nothing more. An ordinary merge of the default branch costs
  two more reads of git (the second shared commit and the list of merge programs), and in a
  checkout that holds a merge program three more on top of those. A line that also writes a file
  through a redirect costs up to two more (the checkout's own folders, and the files its settings
  read in), and none where the file's name settles it or the line writes no file.
- **In a file of its own**, `hooks/shipped.ts`, called from `beyondDefaultBranch` in register.ts,
  because every route here leaves the command an ordinary one: mod-kit's shared reader reads a
  command's words, and what changed is the repository's records.
- **Proven on real git.** A mod's test file cannot run a process (measured: the engine refuses
  the import), so `tests/test-design-round-merge-routes.sh` builds each route in a real throwaway
  repository, first runs the real merge in a copy to see the look file land, and then runs the
  guard in `claude plugin test` with git answered as real git answers:
  `tests/design-round-merge-routes/answer.py` puts each question the guard asks to real git and
  hands the answer in, round after round, until none is open. It puts only reads to git and stops
  on anything else. Beside the routes it holds the ordinary cases that must not be newly asked: a
  merge of the default branch, a rebase onto it, a checkout with a merge program named for a file
  that changes no look (as claude-sync names one for the lessons files), and a checkout that
  joins older history on with a replaced commit. `tests/merge-routes.test.ts` in the mod covers
  what that suite cannot stage: git failing or answering oddly at each question. For a line that
  writes and then merges, the suite runs the whole line with `sh` in a copy of the checkout and
  reads the look file, then hands the guard the same line: the attributes file and `.git/config`
  written through a redirect before a merge and before a rebase, from a here document, after a
  `cd`, by `git log --output`, `sort -o` and `uniq`, while a merge in the background waits, and
  by the merge's own redirect in a checkout whose attributes keep the look file from a default
  merge program, written after the merge's words and, since fix round 4, before the word
  `merge`, before `git`, after `-C .` and `--no-pager`, as a redirect of errors and to a name
  in a variable; a merge of the feature branch behind `2>&1`; beside them a line that writes a
  log file, one that sorts into a file of its own, and one that writes the attributes file only
  once the merge has finished, which must go on running; and the
  two word `--config-env` on a merge of the default branch and of a branch. Since fix round 5 it
  also runs eight lines of the third review: the merge handed to `sh -c` with the shell's own
  redirect into the attributes file, alone and after an `echo` of the attribute line; the same
  shell with its output sent to a log file, which must go on running; a merge of the feature
  branch behind `<&-`, and the merge's own redirect beside one; and a redirect before `sh -c` and
  before `eval` handed a merge of the feature branch, and one into the attributes file before
  `sh -c` handed the merge of the default branch. As read on 2026-12-04, the installed design
  round guard holds this suite for a session that has no design round settled, so the rows added
  in fix rounds 4 and 5 had not yet run on real git on a Mac where it is installed. A rebase
  behind a redirect, a pipe out of the merge and a redirect to a variable's name after the merge are
  judged there by the guard's verdict alone, with no real run. It stages no
  settings file read in by another (`include.path`): no agent may write one into a repository
  (`hooks/no-verify-gate.sh`), so that form is covered in the mod's tests alone.
- **Not closed, and known.**
  - A file reached through a link. The guard places a redirect's file by the path as written and
    follows no symbolic or hard link, as nowhere else in its reading of a write, so a link made
    by an earlier command, from a name that reads as a log to one of git's files, is not seen.
    Such a link has to be made first, by a command of its own, except the ones macOS keeps:
    `/tmp`, `/var` and `/etc` are standing links to folders under `/private`. git answers with
    the folder under `/private`, and a setting names a file as it was typed, so a file inside a
    checkout's own folders whose name gives nothing away (a worktree of a repository with no
    working folder, kept under `/tmp`), or a file a setting reads in, written by its other
    spelling, compares unequal and is not seen. Read in the code, not measured.
  - A command that does more than read, written after the merge on a line where it can still
    reach the merge: the merge put in the background (`{ sleep 2; git merge origin/main; } & cp
    <file> .git/info/attributes`), or the merge feeding it through a pipe (`git merge
    origin/main | tee .git/info/attributes`, where tee opens, and so empties, the file as the
    merge starts; not run on real git). Through tee a line can also write a real attribute line
    before git reads it, not only empty the file: `sh -c 'echo "app/globals.css merge=pick"; git
    merge origin/main' | tee .gitattributes` runs at every head (the fourth review's N5), as do
    the same into `dd of=.gitattributes` and a brace group piped into tee. An `eval` whose text
    names no git is such a command:
    its text is read for a write only where it names git as a word. Only what stands before a
    move holds it. Open before this change, for every move.
  - A two word `--config-env` whose word a shell fills in (the second review's B2):
    `git --config-env$E user.name=X merge x` with `E` empty, the same with `${E}` or `"$E"`,
    `git $O user.name=X merge x` with `O=--config-env`, `git $(echo --config-env) ...`, the
    same in backquotes, `git $'--config-env' ...`, and a brace expansion (`X=1 git
    {--config-env,user.name=X} merge x`, which bash, zsh and sh each hand git as the two words,
    the third review). Each runs at this head, as on main, and real git reads the setting (the
    second review ran 30 such lines in bash, zsh and sh). It is one
    family with a value in git's own word, which "Seen and left" above records for main
    (`git $E merge x`). Left open in fix round 4 on a count: a rule that held a whole word the
    shell fills in where the git command's word stands would also hold `git "$@"` and `git
    $SUB ...`, and a text scan of this Mac's recorded commands found 8 such git commands among
    56,229 (an estimate from a text scan, not the guard's reader, run 2026-12-04), where the bar
    was none. An option word with an expansion in its name (`--config-env$E`) was found 0 times.
  - A redirect before git inside a script a shell is handed (`sh -c '> file git merge x'`):
    mod-kit's reader gives the `sh` command whole, so the guard reads no git command there.
    Runs at this head and on main. The same line typed without `sh -c` is held.
  - A leading redirect before a shell fed the move by a here document or a pipe (the fourth
    review's N1, main's own): `2>&1 bash <<'EOF'` with `git merge origin/feat` in the body, and
    so `2>&1 bash -s <<'EOF'`, `> /tmp/log sh <<EOF`, `2>&1 zsh <<'EOF'`, `2>&1 sh <<'EOF'`,
    `2>&1 bash <<'EOF' | tail -3`, `2>&1 echo 'git merge origin/feat' | sh`, `2>&1 cat <<'EOF' |
    sh`, and `> .git/info/attributes sh <<'EOF'` with `git merge origin/main` in the body, each
    run at every head and on main. The same lines with no leading redirect are held, and so are
    `bash 2>&1 <<'EOF'` and a here string behind one. mod-kit's reader takes the leading redirect
    for the command's first word, so it does not know the program is a shell and opens nothing
    that feeds it; the second reading since fix round 5 is made only where the words after the
    redirect name git, and a here document's body is no word. The reader's own fix (read past a
    command's leading redirects to find its program) would close this, the third review's F3 and
    the `sh -c '> file git merge x'` line at one place.
  - Two spellings of an input descriptor the rejoining misses (the fourth review's N2, main's
    own): zsh's named descriptor (`git {fd}<&0 merge origin/feat`, `git {fd}<&- merge
    origin/feat`, `git {in}<&3 pull origin feat`), where the joined command keeps `{fd}` where
    git's word stands, and zsh's coprocess (`git <&p merge origin/feat`, `0<&p`, `<& p`), whose
    `p` the test for a descriptor does not take. Each runs at every head and on main; zsh hands
    git the other words.
  - A rebase stopped and taken on in the same line (`git rebase origin/main; echo ... >
    .gitattributes; git rebase --continue`, the third review): the guard reads no `--continue`,
    so the write between the two is judged as on a line with no move after it, and the line runs
    at this head (fix round 2's head held it). The same steps as separate calls run too, since
    each call is judged alone, so a rule for the one line would leave the separate calls as they
    are.
  - A redirect into `.git` that changes what a name means (`git rev-parse <commit> >
    .git/refs/remotes/origin/main; git merge origin/main`): the files the guard read for the
    name as it stood are all asked about, and the files the rewritten name brings in are not
    read at all.
  - A whole commit replaced (`git replace <the default branch's commit> <another commit>`), which
    is no graft: measured, a merge of the default branch then lands the other commit's file, and
    the shared commit reads the same with and without replacements, so the second question does
    not see it. Recorded for Dan as a route of its own.
  - `--attr-source` with its value as a word of its own leaves the whole command unread, which
    the section above already records.
  - A merge program that leaves the merged file honest and writes some other file as it runs.
    No reading of what a merge brings in sees that, and the program still has to be put into the
    checkout's settings first.
  - Not verified: the guard as installed on a real checkout (the tests run a copy in the test
    engine), the work MacBook, and a git other than 2.51.1. `git check-attr --source` needs git
    2.40; on an older git that question fails, so a checkout holding a merge program is asked
    about every file, and one holding none is not affected.

### What #4591 changed: a mod's hook files read once each, a file at a time, 2026-12-07

Judging one change to a mod's hook file read every hook file of the mod four times over, in one
stretch of plain code: 112 readings for the 28 hook files (765 KB) of the biggest mod. Inside the
hooks worker that took 3,486 and 3,994 ms on a busy Mac (load 75 and 113), against 78 ms for a
comment only edit of the same file, and at load 139 it ran past the worker's 5 second heartbeat:
the debug log of a headless session named this guard in the heartbeat verdict. Claude Code then
restarts the one worker every mod shares, so the edit was refused in whichever guard's words
answered first, most often the area check's.

- **A file's reading is kept** (rules.ts `readMod`), by the file's name and text, which are all a
  reading depends on, and nothing changes a reading once made. Up to `READS_KEPT_CHARS` (2,000,000
  characters of names and text) are kept, the readings asked for longest ago let go first, and the
  newest always stays.
- **The mod is read ahead of each rule, a file at a time** (register.ts `readAhead`, rules.ts
  `readEach`), with the pause #2948 built (`pauseTurn`, a call of the engine's clock) after every
  file actually read. The rule asked next finds each reading kept, so no stretch of plain code holds
  more than one file's reading. Measured on a copy, in a process of its own: 275 ms to read ahead,
  the longest file 55 ms, then 135 ms for the rule with no file read.
- **Nothing the guard decides changed.** The same rules are asked of the same files and texts, in
  the same order. A pause that fails fails the reading, so the hook fails and its catch refuses the
  call, as for any failure before the call runs.
- **Only before a rule, never when the folder is listed**, so an edit the guard passes without
  reading the mod (a comment only one) costs what it did.
- **A worker restart is said to be one.** mod-kit's `cutWhy` and this guard's `cannotCheck` told a
  missed heartbeat as the guard having run out of time or timed out. Both now say Claude Code
  restarted the hooks worker every mod shares, which a slow hook in any mod can cause, and keep
  the advice to send the same call again. A hook cut at its own 10 seconds still says it ran out
  of time.
- **Not built: a case in `tests/test-large-git-apply-engine.sh`** for an edit in a mod big enough
  to stall the unfixed guard in the real engine. The mod's tests count files read and pauses taken.
- **Not changed: the area check's read of a file's growth** (#4595), which is its own time.

## Picker manners (#615), built 2026-10-04

**Claude Code's own question dialog asks every question, for good** (decided with Dan on
2026-10-05, in a picker, after the findings on #744; ask before saving's standing rule question
followed in #777). The band question picker manners was built
with is removed rather than kept switched off (L29), and with it what only the band made possible:
typing a message in the prompt to withdraw a question, numbered prose answers, and counting a pass
over a question, with the refusal of a question talked past twice that was built on that count.

Why it went, as measured on #744. In the live checks every question was asked twice: in the band,
then, after about 10 seconds, by Claude Code's own dialog. The `tool.call` hook waited for Dan's
press through the mod's own `$` noun, `$.pickers.wait`, and Claude Code cuts a call to a plugin's
noun off at 10 s: a probe plugin's noun, in a headless 2.1.289 session, was rejected at 10,003 ms
with "did not answer within 10000ms". The hook's `try`/`finally` had no `catch`, so the rejected
wait cleared the band and threw; a hook that throws is skipped, the rest of the chain ran, and
Claude Code's own dialog asked. `claude plugin test` does not apply that limit to a plugin's noun,
which is why the build time check (a press after 11 seconds) passed in the test kit. Standing rule 4
above, and `tools/check-mod-noun-waits.sh`, hold every mod to it now. Ways to bring the band back
without the noun were set out on #744 (the most promising raced `next(e)` against the band, and
needed an interactive check first); Dan chose to stay with the dialog.

What picker manners does:

- One question per call (CLAUDE.md) is enforced: a call with more, or with none, is refused, by
  name, to Claude. The one exception (#4561) is the morning picker scope modes built: a call that is,
  to the letter, the one that mod keeps in its own state may hold up to four questions, and each
  question of it is judged as its own screen (`askFault` in mod-kit's `hooks/shown.ts`).
- Next issue offers are known by `metadata.source: "next-issue"`, which the `/next-issue` skill
  passes. "no next issue" or "just give me the list", typed at the Mac or sent from Dan's phone
  through Remote Control, turns them off for the session, and says so once in a dim line: "Next
  issue pickers are off for this session; /pickers on brings them back." While they are off,
  Claude's system prompt says so too, so an offer made from CLAUDE.md's issue loop rule, which
  carries no tag, is a plain list as well (spec point 4: this overrides the loop rule for that
  session only, #703). `/pickers on` brings them back.
- Everything else is Claude Code's own dialog: the prompt is not free while a question is open,
  text typed there is an answer rather than a message, and numbered prose answers nothing.
- A design round guard question is checked off on its issue only once the guard has recorded the
  answer (#2261). Picker manners sees the raw dialog result before the guard stores anything, and
  the guard's store is its own, so the guard says so itself: after storing Skip them or Settled for
  the issue it raises `$.designRound.answered` with the question, answer and choices, and picker
  manners' `on('designRound.answered')` writes the item, off the dialog. Its own picker's other
  answers (Run design rounds, Not yet, and Not a look change, which passes one call and
  settles nothing for the issue), a typed answer and a dialog closed while Dan
  was away record nothing, so nothing is written, and the question is no longer added open either.
  A question in the guard's words asked without its picker is never written as settled (#2253).
  A question the bigger is better guard owes Dan (source `bigger-is-better-owed:<id>`, told by
  mod-kit's `biggerOwed`) is written onto no issue at all, answered, typed at or left open, since
  that guard records it in its own store (#4375). Where it names an issue, Dan is told in a line
  and the session in the dialog's result that it was left off. Such a picker naming an issue is
  still refused where Dan could not read it whole (`heldToReadable`), in words that claim no write.
  Picker manners also gives `$.designRound` a no-op default in `engine.create`, because a hook on a
  noun no loaded mod provides stops the mod loading (measured: "registered designRound.answered,
  but no loaded plugin provides $.designRound"); with the guard loaded too, both chain fine.
- A picker whose answer would be written onto an issue, or a question the bigger is better guard
  owes that names one, and which fails mod-kit's check of text a person approves (`askFault`) is
  refused before Dan sees it (#3321; Dan, 2026-11-21: "Refuse outright"), unless it is a mod's
  own dialog, which is asked and written onto no issue (the shared check of shown text, above,
  says how the two are told apart).

## Handoff (#613), built 2026-10-04

The look is the rounds' (the band at session start, and its changed since lines, above). What the
build had to settle beyond them, each taken from the spec or the rounds' renderings rather than
chosen afresh, and open to Dan changing:

- `/handoff [notes]` asks Claude, in a prompt the mod submits, to write the opening prompt and save
  it through the mod's `save` tool with a title of a few words and the whole prompt. The tool
  refuses unless `/handoff` ran in that session ("A handoff is written only when Dan runs
  /handoff."), so the decision that Claude never writes one on its own is enforced, not asked for.
  After saving, Claude shows the saved prompt and Dan asks for any change, which is saved again the
  same way (the spec's "shown back for Dan to edit or approve").
- What a handoff names is read from its own text: every `#N` and every `milestone N`. Their state is
  read from GitHub when it is saved and again at each session start; a line is "changed since:
  #615 closed", "PR #634 merged", "milestone 18 closed" or "#612 updated" (anything else about it
  changed). One GitHub cannot be asked about gets its own grey line, "#615 could not be checked:
  <gh's reason>", rather than passing as unchanged.
- The band appears only once those reads have answered, so it never shows a handoff as current
  before it is checked. Its age is as of that moment.
- The title is the line's own words, in the terminal's normal colour; Use and Dismiss, and since
  #4441 Hide between them, are Claude Code's own buttons, on the line under the changes, as the
  rounds drew them.
- Use submits the prompt as Dan's own words. A Use that cannot send puts the handoff back and says
  why in a toast. Use or Dismiss on a handoff another session already took, or one replaced since
  the band was drawn, acts on nothing and says so; a replacement is shown instead.
- Kept per Mac: a handoff written on one Mac is offered on that Mac only.
- Since #4330 and #4319: a handoff is filed under the GitHub repository of the session that saved
  it (`~/.claude/state/handoff/github/<owner>/<name>/line-<session>.json`), and a session in no
  GitHub repository must name one in the save's `repository` field, which GitHub must know; the
  repository is never read from the prompt. Its names are checked against that repository by name,
  never through gh's `{owner}/{repo}`. Each saving session is a line of work with its own file, so a
  save replaces only that session's earlier handoff. Only a new start offers one: a session id this
  Mac has not started before (kept 14 days in the mod's store), so a compaction, a resume or a reload
  offers nothing, while /clear and a fork, which start a new id, do. A handoff that starts with a
  slash command is run by Use as that command, and the save refuses one the session does not have.
  One saved before, in the folder's `current.json`, is still read and offered where it was saved.
- Since #4441, built as its issue describes with no design round (Dan, 2026-12-05, "Skip them"):
  - The band lists every handoff saved when the session started, newest first, each drawn as
    before (its lead and title, a grey line for each thing changed, then its buttons), with a third
    button, Hide, between Use and Dismiss. It draws three at once and counts the rest in one grey
    line, "+9 more: type /handoff list to see all", so it never holds more than four rows of
    handoffs. Of one handoff's changed lines it draws two and counts the rest in a grey line of
    their own, "+3 more changed" (Dan, 2026-12-05, on seeing that they had no cap), so the band is
    seven terminal lines when nothing named has changed and sixteen at most: three handoffs of a
    title line, two changed lines, the line counting more and the buttons, then the line counting
    handoffs. The lead is drawn whole, so a long title is the run that is cut.
    One waiting behind the three moves up when one of them leaves, and only then is GitHub asked
    about what it names. A handoff saved after the start is never added. One whose file is there
    but cannot be read when the band draws it keeps its place with a grey "could not be read:
    <why>" line and its buttons, and is read again at the next draw: Use on it sends nothing and
    says why, Dismiss archives it as it is.
  - Each button's id ends in its handoff's number among those offered at the start (`use:2`,
    `hide:2`, `dismiss:2`), which never changes in the session, so a press reaches the handoff it
    was drawn under whatever has left the band since. A band the earlier version drew, with one
    handoff and no numbers, is still answered as number 1. Where a click cannot land, the three
    are drawn as one line to type, "type: /press handoff use:2  or hide:2  or dismiss:2" (51
    columns, 54 with a two digit number), through each button's `instead`. Left to mod-kit's own
    words each button spells its whole command, which took 87 columns for the three.
  - Hide ("Hidden in this session only.") takes a handoff off this session's band and touches
    nothing saved. What a session hid is kept in the mod's `$.store` under the session's id, one
    key for each handoff (`hidden:<session>:<file>`), so a resume or a compaction, which keep the
    id, keep it hidden, while a fork, /clear and every other session are offered it. The list
    offered at the start is in `$.state`, so a resume in a new process, which offers nothing anyway,
    starts without it. A hidden record is forgotten at the daily sweep once its handoff is no longer
    saved. Dismiss keeps its meaning: gone for every session.
  - Bare `/handoff` writes a new handoff, so the list is `/handoff list`: every handoff saved for
    the repository, newest first, each with where it stands in this session (on the band, behind the
    three, hidden with the command that puts it back, or not offered here). `/handoff unhide 2` puts
    the hidden handoff of that number back on the band in its place, and `/handoff unhide` every
    hidden one. Neither asks Claude for anything or lets the save tool write.

## Account room (#659), settled 2026-10-04

Decided with Dan in design rounds on a dark terminal (the issue comment "Decided with Dan
(2026-10-04, design rounds)"). Where it differs from the issue's spec, this wins.

| Surface | Decision | Round |
| --- | --- | --- |
| Shape | A boxed card in the band above the prompt, rounded border (over one line, and a lead line plus figures line) | 1 |
| Lead | Amber, "This account is low. Work has room", then `[ Switch ]` and `[ Dismiss ]` (over "Work has more room" and "Switch to Work for more room") | wording |
| Figures line | Percent used, as every other surface shows it: "12% of 5 hour used · 35% of week used · 20% of Fable week used · as of 3:09 PM", with no reset times (settled 2026-11-30, `docs/design/3979-account-room-card-used.html`, replacing "88% of 5h left, resets 6:40 PM · 70% of week left, resets Thu 9 AM · as of 2h ago") | #3979 |
| Dim note | None. Dan dropped it, superseding spec items 5 and 6 where they asked the card to say that use in claude.ai, the desktop app or the phone is not counted and that switching changes the account for every session on the Mac. When the figures were read stays on the figures line (since #3979 as the clock time, "as of 3:09 PM") | wording |
| Switch in progress | The amber lead itself becomes the progress, with elapsed seconds, and the buttons go while it works: "Switching to Work: signing claude.ai out in the browser… 25s", then the sign in page step in the same form (over a step list, and a status line at the foot) | 2, wording |
| Switch failed | The lead turns red (a logout that did not happen is genuinely wrong): "claude.ai didn't confirm the sign out. Nothing else was changed.", with `[ Try again ]` and `[ Dismiss ]`. It claims only what was checked: that the page did not confirm. Since #736 this sentence is kept for that one case, a signed out check that ran and did not print "signed out"; the other ways Switch stops say what was found instead (below, open for Dan) | wording |
| No account has room | The same box, amber lead "This account is low. No other account has room" with `[ Dismiss ]`, and one line: "This account's 5 hour resets first, at 6:40 PM · Side has no reading yet and may have room" (over every account listed, and one squeezed line). Since #3979 the limit is named as the figures line names it ("5 hour" for "5h"), the lead reads "No other account has more room" when another account has room and no more of it than this one, and an account not read for 8 days is named on the line; none of the three was drawn in a round (below) | 3, wording |
| Nickname | Claude Code's standard question dialog: chip "Nickname", "What should this account be called?", the email, org and plan dim under it ("work@example.com, Acme, Team plan"; the plan only for the session's own account, #1156), a text field, Save and Skip (Esc skips) (over a dim line pointing at /accounts rename, and a question in the band) | nickname round |

Built (#659), with what the rounds and the spec left to the build, each taken from a rendering or
the spec rather than chosen afresh, and open to Dan changing:

- The card is published to mod-kit in a slot named `room`, after `needs-a-look` and `compact` and
  before `handoff`: it is about this account's state, so it sits with the status rows, above what
  waits on Dan from other mods. mod-kit gained the slot in the same change (#670). An older mod-kit
  refuses the row, and that is said once per session in a dim transcript line.
- The sign in page step reads "Switching to Work: opening the sign in page… 3s", the round's
  "in the same form". The seconds count from the start of the step shown, so a stalled step is the
  one whose count keeps climbing.
- Reset times are in the Mac's own time zone: a time alone when the reset falls today ("6:40 PM"),
  else the weekday and time ("Thu 9 AM"), minutes left out on the hour, as every round drew them.
  Each time uses the offset in force at that instant, so a reset after a clock change is not an
  hour off; a time zone that cannot be read shows UTC and says so. The time the figures were read
  is written the same way, and a time six days back or more is a date ("Sep 27, 3:09 PM", with its
  year when that is not this one), since a weekday alone would read as this week's.
- An account with no nickname is named by its email and org: "work@example.com (Acme)" in the card
  and "work@example.com, Acme" under the dialog's question, as the rounds drew each.
- The dialog is a pane the mod draws, opened as a dialog (focused, Esc closes it, toasts wait),
  because Claude Code's own question dialog cannot carry the dim line or a field with Save. Enter
  in the field saves; an empty name saves nothing. Skip and Esc record that the ask was answered,
  so neither Mac asks again.
- Claude Code holds a pane opened unasked back below 144 terminal columns, and the dialog opens
  unasked at session start, so in a narrower window it waits unseen (found in the live check on
  2026-10-05). The transcript then says once that the question is waiting, with Claude Code's own
  reason, and that `/accounts rename` answers it now, since a pane Dan asks for opens at any width.
- When the triggering limit is both (95% 5 hour and 90% weekly at once), an account must have more
  room on both. "Most weekly room" ties are broken by the most 5 hour room, then the newest reading.
- Nicknames are shared through the claude-sync payload, in `mods/account-room-nicknames.json`: the
  mods tree is mirrored, and a file beside the mod folders (not in one) is not watched for hot
  reload and is named by no mod list. The repository is public, so the file is keyed by a hash of
  the account and org ids and holds no email; the nickname itself is published.
- Two Macs can answer the nickname question for one account before a sync (found in the live check
  on 2026-10-05, #747: one skipped, the other named it, and the sync applied the skip and set the
  name aside as a `.conflict-<Mac>` copy). The file's version 2 gives every entry the time it was
  recorded, `{"name": "Work", "at": 1759671234567}`, one account per line in key order, and copies
  are merged entry by entry: a name beats a skip whatever their times, and of two names the later
  stands (an entry the first build wrote, with no time, counts as older; an exact tie goes to the
  greater name, so both Macs settle alike). **A skip recorded after a name means nothing**: a skip
  only records that the question was answered, so it never takes a name away, whichever Mac
  recorded it or when; the way to change a name is `/accounts rename`, and there is no way to
  clear one back to the email and org. Recording an answer merges rather than replaces, and a
  rename is stamped later than the name it replaces even when the other Mac's clock ran ahead.
  Version 1 files still read as written and are rewritten, as version 2, only when the nicknames in
  them change. At each session start, and on every write, any copy the sync set aside beside the
  file is merged back; once the file reads back holding the merge, the copy moves into this Mac's
  `~/.claude/state/account-room/` (kept, never deleted) and the transcript says so once. A copy
  that cannot be read is named and left where it is. The sync itself is not taught to merge this
  file (#747 asked whether it should): it stays blind to what a payload file means, and this mod is
  the one reader that knows the rule. The status line reads both versions.
- Readings move between the Macs through a private GitHub repository (#750, decided with Dan on
  2026-10-05 after the live check found iCloud Drive's upload backlog leaving figures late however
  rarely a file was written; not a gist, which anyone with its link can read). It is named by the
  `readingsRepo` setting, `danwright32/account-room-readings` by default, and each Mac writes only
  `readings/<LocalHostName>.json`, in the same shape the iCloud file had. iCloud Drive is no longer
  written or read. Writes go through `gh api`'s contents PUT over the sha the file was read at, so a
  stale write is refused rather than overwriting; a refused write reads the file again and merges,
  up to three times, never forcing. The file is rewritten only when a figure moved as the card shows
  it (the whole percent used, or a reset time), an account is new or changed, or its newest reading
  is more than 10 minutes old, so the same figures measured again cost no GitHub call. The whole
  percent, rather than the tenth the engine reports, keeps writes near one per point of use: a 5
  hour window used from empty to full is about a hundred writes per Mac on that account, against a
  thousand at the tenth, plus at most six an hour from the 10 minute rule, which also bounds how
  stale the tenth can be. Each write is a commit in the repository. The other Macs' files are read
  only while the card is up, and a good read is kept for a minute; a read with anything GitHub
  could not give is not kept, so the card stops saying so at the first read after it is fixed. The
  repository is read from the setting each time the mod loads, never from the session's stored
  state. gh must be logged in, on each Mac, to an account that can see the repository.
- A rate limit measurement hands its reading work (saving it, reading the Macs' figures, drawing the
  card) to a timer and goes on at once, so a slow GitHub or a held lock never holds up the mods
  beneath (#736). Readings writes take turns on their own queue, and the other Macs are read before
  a redraw joins the queue the progress ticks use, so a slow GitHub never stops Switch's elapsed
  seconds. Two measurements arriving together take turns updating the live reading, so neither
  drops the other's window.

Not settled by any round, built so the spec holds, and each an open question for Dan:

- **Readings GitHub could not give.** The spec asks the card to say another Mac's readings are
  unavailable; no round drew it. Each is a plain line at the foot of the card, in gh's own words:
  "Dans-MacBook-Pro's readings are unavailable: not readable JSON (...)" for one Mac's file; "The
  other Macs' readings are unavailable: gh is not logged in to GitHub (gh auth login)" when the
  readings folder could not be listed at all (likewise "gh api failed: error connecting to
  api.github.com ...", "gh could not be run: ...", or "danwright32/account-room-readings was not
  found, or gh's account dwright-pennie cannot see it"); and "Daniels-MacBook-Pro-2's readings could
  not be saved to GitHub: ..." when this Mac's own write failed, until one lands. The save failure
  is also said once in the transcript.
- **Why Switch stopped** (#736). Only the not confirmed sentence came from a round; the others say
  what was measured instead of claiming a page check that never ran, each red with `[ Try again ]`
  and `[ Dismiss ]`: "No sign out was attempted: no browser logout route is set up. Nothing was
  changed." (no `logoutCommand` and `signedOutCheck` set); "The browser logout command failed.
  Nothing else was changed." (it exited non zero, could not start, or ran past 60 seconds); "The
  signed out check could not be run. Nothing else was changed." (the check could not start or ran
  past 60 seconds); "The signed out check could not read the browser, so whether it signed out is
  unknown. Nothing else was changed." (the check ran and exited 2, its "could not tell", as
  `bin/chrome-signed-out.sh` does when Chrome's last used profile or its cookies cannot be read, so
  no answer was read, #773); "A reload cut Switch off before the sign out was confirmed. Nothing else was
  changed." (the mod reloaded mid sign out, so nothing checked the page afterwards). The toast
  carries the detail, as before.
- **A nickname typed as an email address** is refused (#758): the nicknames file is in the public
  claude-config repository, so a name holding something shaped like `name@domain.tld` would publish
  it. The dialog stays open and a toast says why: "The nickname could not be saved: it looks like an
  email address, and the nicknames file is published in a public repository. Use a name instead."
- **The nickname dialog on the mobile app**, which draws no text field yet, shows the question and
  "Type the name in the terminal or the desktop app." with Skip alone (#758).
- **/accounts rename with a name, while some Macs could not be read** (#758): no match is not "No
  account is called ...". It says which read failed: "No account that could be read is called
  "work". The other Macs' accounts could not be listed: gh api failed: ..." (or "Dans-MacBook-Pro's
  accounts could not be read: ..." for one Mac's file).
- **The card's first appearance** never waits on this Mac's write to GitHub (#758): the write runs on
  its own queue beside the redraw, and the card is drawn again when it lands, so a save that failed
  shows then. Reading every Mac's file still comes first, since the card is drawn from it.
- **The waiting question's line** falls back on "Claude Code has not placed it" when Claude Code
  gives no reason, names an account with no email as "the Acme account" (or "this account" with no
  org either), and is said once per account.
- **A sign in that does not finish** (`claude auth login` exits non zero or times out after 10
  minutes): a toast, "Switch did not finish: Login cancelled", and the card comes back. On success:
  a toast, "Switched to Work.", and the card is dismissed for the session. A Switch stopped at the
  sign out also toasts the reason ("Switch stopped: no browser logout route is set up"), so Try
  again is not the only way to find out why (L148).
- **The browser sign out route was proven on 2026-10-05** (#659), on Google Chrome on
  Daniels-MacBook-Pro-2. Since #808 that Chrome route runs on Dans-MacBook-Pro only, chosen by
  `bin/browser.sh` (below); Daniels-MacBook-Pro-2 signs out through Safari.
  `logoutCommand` runs `bin/chrome-logout.sh`, which loads `https://claude.ai/logout` in Chrome's
  last used profile (read from Chrome's `Local State`), because that is the profile `claude auth
  login` opens its sign in page in (Dan's pick over a fixed profile or every signed in profile).
  `signedOutCheck` runs `bin/chrome-signed-out.sh`, which prints exactly "signed out" once that
  profile's cookie file holds no claude.ai `sessionKey` cookie. It reads a copy of the file, names
  only, never values (Dan's pick over reading the tab's address, which shows where the page landed
  rather than that the session is gone, and over turning on Chrome's JavaScript from Apple Events,
  which would let any local script act in every signed in page). The run: with Profile 3 signed in,
  the check first said "still signed in to claude.ai in profile Profile 3" (exit 1); the logout
  exited 0 at once; the check printed "signed out" (exit 0) 31 seconds after the logout, at 2:31 PM
  ET; and Dan confirmed the tab showed the claude.ai login page. Those 31 seconds are Chrome writing
  cookie changes to disk about every 30 seconds, so the check looks once a second for up to 50
  tries, and the mod now allows it 60 seconds rather than 30. Chrome comes to the front when the
  logout page opens, which is acceptable here since the sign in page follows straight after.
- **The Chrome route was proven on Dans-MacBook-Pro on 2026-10-07** (#786), at about 9:45 AM ET,
  by Dan. The check before printed "still signed in to claude.ai in profile Default" and `exit 1`;
  `bin/chrome-logout.sh` ran; the check after gave "signed out" and `exit 0`, within the check's
  one minute wait. The before output is quoted as recorded on #786; the after result is as Dan reported it from a
  choice, not pasted, so its exact wording and how many seconds it took are not recorded. Dan then
  signed back in.
- **Whether Chrome's last used profile follows the focused window is not tested** (#786, item 2).
  It matters only with a second Chrome profile, and Dans-MacBook-Pro has only the one, Default
  (2026-10-07).
- **The browser is chosen per Mac** (#808, Dan 2026-10-05: "the sign out prompt ... open in safari
  on this mac and chrome on my other mac"). The defaults run `bin/browser.sh logout` and
  `bin/browser.sh signed-out`, which read the Mac's LocalHostName and run Safari's pair on
  Daniels-MacBook-Pro-2 and Chrome's pair on Dans-MacBook-Pro (the Chrome pair proven on
  Daniels-MacBook-Pro-2 on 2026-10-05 and on Dans-MacBook-Pro on 2026-10-07, #786); a Mac named in neither is
  refused by name rather than given a browser (L75). Keyed in the script, not a synced setting,
  because the payload is shared and a per Mac default cannot live in one manifest.
  `bin/safari-logout.sh` opens `https://claude.ai/logout` in Safari. `bin/safari-signed-out.sh`
  prints "signed out" once Safari's `Cookies.binarycookies` (in Safari's container) holds no
  unexpired claude.ai `sessionKey`, read by `bin/safari-cookies.py`, which prints only a count. It
  was measured before it was built (L82): on Daniels-MacBook-Pro-2 on 2026-10-05 a Claude Code
  session reads that store with no Full Disk Access prompt (532,410 bytes, 1,930 cookies, one live
  claude.ai session). A store the system refuses says so and names Full Disk Access; one that does
  not parse says that; either is exit 2 with the reason, so the card says the check could not read
  the browser rather than claiming an answer (#773). Not yet proven: that Safari's logout page
  removes the cookie and how long Safari takes to write the removal to the store. That proof needs
  a real Switch with Dan present, as #659 had for Chrome, and stays open on #808.
- **Dismiss** lasts for the rest of the session, as the spec says; it does not come back if the
  account recovers and runs low again in the same session.
- **/accounts rename** with no name renames this session's account; with a name (a nickname or an
  email) it renames that one.

### Which account a figure is filed under, and which of two figures stands (#3979), built 2026-11-30

Where this differs from the entries above (the measurement as the recorder, the live reading, the
merge), this wins.

The fault: Claude Code holds one set of rate limits for the whole process, a reply names no account,
and the only account a mod can read is the login file's. The mod filed each measurement under the
account it had last seen the session on, so limits reported to one account could be filed under
another when the sign in changed around a request. The merge then kept such a figure, because a
later reset time or a higher use won whatever the time read.

- **Filing** (`hooks/replies.ts`, pure, and its wiring in `hooks/register.tsx`). There is no
  `session.measure` hook and no read at session start. At each step of a loop (the main conversation
  or one subagent: a turn's start, a tool result stored, a turn's end) the mod reads the limits
  Claude Code holds. They are filed only when all of this holds: they differ from the limits held
  when that loop's previous request went; that request and every other request under way were sent
  after the mod last saw the account change; they differ from the figures already stored; and the
  login file, read once more at that moment, names the same account. Anything else files nothing. A
  figure is dated by when its request went, which is never later than the reply that reported it.
  By a step the reply before it is whole, so the rule does not depend on where in a reply Claude
  Code takes its limits in, and a request refused at the limit, which has no reply row, is covered
  by its turn's end. A loop silent for 15 minutes is taken as over.
- **Which figure stands** (`newer` and `combine` in `hooks/store.ts`). Per account and window, the
  figure read later stands, whatever the figures say. Only two figures read at the same instant are
  judged by what they hold: the later reset (resets within a minute are one window), then the higher
  use. The same figures read again keep the time they were first read.
- **Saved figures are dropped once.** The readings file is version 2. A version 1 file may hold
  figures filed under the wrong account, and nothing in it tells them apart, so it is read as its
  accounts without their figures, and a Mac rewrites its own once as version 2. The build before
  this one refuses a version 2 file and never writes over it, so no old figure can come back.
- **Accepted costs** (Dan, 2026-11-30). A session still running the old build on a Mac whose file
  has moved to version 2 says once that it cannot save. A Mac not yet updated names an updated
  Mac's readings as unavailable until it updates. Everything else errs toward filing less: the first
  reply after a sign in change may go unfiled, figures equal to the ones held before are not filed
  until they move, nothing is filed while a request from before the change is still under way, and
  the card appears at the next step of a turn rather than at the moment of a measurement.
- **Not covered**, because no event reaches a mod for it: a request of no loop (a background call),
  a request under way when the mod loads whose loop has not been heard from, and a sign in that
  changes to another account and back inside one request.
- **Not measured**: where in a reply Claude Code takes its limits in, whether a refusal at the limit
  carries limits at all, and whether `turn.complete` fires for every loop that is cut off (the 15
  minute rule covers that case if it does not).
- The board helper (`bin/board-core.ts`) reads the same files through the same `parseMacFile` and
  `merge`, so it shows no version 1 figure either, and the nicknames path has one home,
  `nicknamesPath` in `hooks/store.ts`.

### The card in percent used, the Fable week, and one judgment of room (#3979), built 2026-11-30

Where this differs from the entries above, this wins.

- **The figures line** (`figures` in `hooks/room.ts`) is the settled one: each limit that has a
  figure as "N% of 5 hour used", "N% of week used" and "N% of Fable week used", then "as of" and
  the clock time the oldest of those figures was read. The percent is `usedOf` in `hooks/board.ts`,
  the one every surface shows: rounded as the status line rounds it, and 0% once the limit's reset
  has passed. The line holds no reset time. A limit with no figure has no part on the line.
- **One list of limits.** `WINDOWS` in `hooks/board.ts` (5 hour, week, Fable week) is walked by the
  card, by the merge of two readings and by the rule for when a reading is written. The Fable week
  never raises the card, and a session's own limits never carry one (Claude Code documents the
  kinds `five_hour`, `seven_day` and `spend_limit` for them), so a Fable figure reaches the card
  only from a reading that holds one. Nothing writes one yet: the lookups that will are not built.
- **One judgment of room** (`judgment` and `hasRoom` in `hooks/board.ts`). The board's order and
  the card's offer ask the same question of an account: not read for more than 8 days; no figure
  at all; a limit that shows as 100%; or room, the smallest across the limits that have a figure.
  The card offers only an account with room by that judgment, and asks one thing more of it: more
  room than the account in use on each limit that raised the card. A limit with no figure is not
  judged, so until a Fable figure exists the card offers on the 5 hour and the week alone.
- **The board's order with a limit never read** (`rank` and `order` in `hooks/board.ts`). An
  account with a limit that has no figure is still "a limit never read": it says so, and it sits
  below every account with room on every limit and above the accounts at a limit. Inside that
  group the order is the one the accounts with room have: accounts to use first, the soonest
  weekly reset first, then the most room first, then name. Room and the use first flag are judged
  on the limits that were read, so an account whose week resets within 24 hours under half used is
  flagged even when another of its limits has no figure, and it leads its own group and is not
  lifted into the one above. An account with no figure at all is never flagged. Nothing reads a
  Fable week yet, so until the lookups exist every account read in the last 8 days and at no limit
  is in that group, shown with the Fable week never read, and ranked most room first.
- **The no room card's wording**, none of it drawn in a design round and all of it open to Dan
  changing. The lead says "No other account has room" only when no other account has room by that
  judgment. When one has room and no more of it than this account, it says "No other account has
  more room", so the card never calls an account full that the board shows with room. An account
  not read for more than 8 days is never offered and is named on the second line, in the words the
  account limits widget uses for it: "Old was last seen Sep 25, 7:09 AM and may have room". The
  limit whose reset comes first is named as the figures line names it ("5 hour", "week", "Fable
  week").
- **A reply row stored after its loop ended** (`hooks/replies.ts`) starts no request record: every
  request follows a step, and a row with no step before it left a record of no known account that
  held every loop's figures back for 15 minutes. This relies on Claude Code sending no request for
  a loop after its `turn.complete` without a `turn.start` or a tool result first, which was read
  from the events and not measured in a real session.
- **The status line** (`payload/mods/status-bar/statusline.sh`) shows a limit whose reset has
  passed as 0%, as the card and the board do, where it showed the last figure it was given.
- **No sign in in the board or beside it** (`bin/board-core.ts`, `bin/board.ts`). A problem's text
  can quote what failed, gh's own error among it, and a problem is written to board.json. Each
  problem is recorded through `withoutSignIn`: one whose text holds a sign in has its reason
  replaced by "the reason was withheld because it held a sign in (a GitHub token)", naming the
  shape and never the value. The write itself (`writeWhole`) refuses any text that still carries
  one, so nothing is written and the last board stands. What the helper prints goes through the
  same check a line at a time, since the app keeps that output in a log.

### A limit the card does not place is said, never dropped (#4404), built 2026-12-04

- **What it answers.** Whether Claude Code hands a session a Fable week, or any limit beside the 5
  hour and the week, is not known: the line above that says a session's limits never carry one was
  written from Claude Code's documentation, not from what a session receives. `fromRateLimits`
  places only `five_hour` and `seven_day` and used to pass over every other kind without a word.
- **What it does.** `notShown` in `hooks/room.ts` lists every window whose kind is a string the
  reading does not place and whose share is a finite number, the same test the reading applies, so
  a window both skip is skipped by both. `sayNotShown` in `hooks/register.tsx` says each such kind
  once per session, by kind, through `once`: "Account room: Claude Code handed this session a limit
  it does not show yet: <kind>, <N>% used, resets <time>." The kind is as given, the percent is
  `shownOf`, the one every surface shows, and the time is `clockText` in the Mac's own zone, UTC and
  labeled so when the zone cannot be read. A window with no reset says "with no reset time given",
  and one whose reset was given but does not parse says "with a reset time that could not be read".
- **Its place in a step.** It runs last in `hear`, after the step's figures are held and sent to be
  filed. It has no catch of its own: nothing in it was found that can throw. The windows reach the
  mod as plain data (the test kit refuses a usage result that is not, "not plain data: The object
  can not be cloned"), a failed `$.ui.log` is dropped by the engine rather than thrown ("$.ui.log
  dropped: HooksError"), and `offsetOf` catches a failed time zone read and labels the time UTC.
  Should it ever throw, the step's own catch says once that a step of a turn could not be heard,
  and its "figures are not recorded" would then be wrong for that step, whose figures went first.
- **What it does not do.** Nothing of such a limit is filed, shown on the card, or written to any
  file: the mod keeps no log file of its own, so the transcript is the one record. Which kinds
  sessions report decides the next step of #4404.

### Accounts hidden on one Mac (#4052), built 2026-12-01

Dan: "I just don't want to see it in the window/menu bar". An account can be hidden on one Mac. It
goes on being recorded exactly as before, and the other Mac is not told.

- **One file, each Mac's own.** `~/.claude/state/account-room/hidden-accounts.json`
  (`hiddenPath` in `hooks/store.ts`), `{"v":1,"hidden":[<account key>, ...]}`. It is in the state
  folder because claude-sync carries no part of that folder: the mods tree, where the nicknames
  are, is mirrored to the other Mac, and the readings repository is read by both. The keys are the
  hashes the nicknames use, so the file holds no email. The account limits app writes it; this mod
  only reads it (`parseHidden`), and nothing reads or writes it when a reading is recorded.
- **One judgment of what a surface shows.** `isShown` in `hooks/board.ts`: every account but a
  hidden one, and a hidden one all the same while it is the account in use. `shownOn(board,
  hidden)` gives a board as a surface draws it, the board without the rows and the reset times of
  the accounts out of sight, so the one reset time and a tile's rows and count (`tile`) are what
  they would be if those accounts did not exist. board.json is unchanged and still holds every
  account, which is what the Settings window lists.
- **Two places, held together.** Dan chose, by picker on 2026-12-01, that the app applies the
  hidden accounts itself so its list follows a switch at once, over the helper writing an already
  filtered board with a lag. So the rule lives twice: here, and in Swift in the app's
  `AccountLimitsCore/HiddenAccounts.swift`. `tests/shown-cases.ts` holds the two to each other. It
  is written by `node tools/account-limits-board.ts shown-cases` from the helper's own boards
  (every set of hidden accounts over a board of three accounts at a limit and one with room, with
  each account in use in turn and none) and holds the hidden accounts file as it is written and
  read. The mod's board test and the app's `HiddenAccountsTests` both read it, and
  `tests/test-account-limits-board.sh` fails when the committed copy is not what `shownOn` answers
  now. It is a module, one line of code and then JSON, because the mod's test runner loads code
  only.
- **The card.** The accounts the card could suggest go through `isShown` first, so a hidden
  account is never named on it: not as the account with room, not as the soonest reset, not as
  unread. A hidden accounts file that cannot be read is said once in the transcript and no account
  is left off the card.

## Area check (#1506), phase 1 built 2026-10-22 (#1508)

Dan's 12 decisions and the plan from /plan-lite are on #1506; two more were settled with him the
same day: ship it observing for a week first, then turn the hold on from what that week measured
(#1509, L56, L172), and let an edit through loudly when the mod itself fails. Phase 1 is the
observing half, so it has no surface of its own: no card, no question, nothing drawn. What it does:

- **What is judged.** The first Edit, Write, MultiEdit or NotebookEdit a session makes to each file
  that was there before the call (decision 2: a new file never), once per file per session, keyed on
  the project's main working tree and the path inside the checkout so every worktree shares it; a
  subagent is judged for itself under its own id (decision 8). Source and test files only (decision
  3, `fileKind` in `rules.ts`); docs, config in a source language (`*.config.ts`, `.eslintrc.js`),
  migrations, type declarations and generated or vendored folders are not. Tests are told apart by
  mod-kit's `hooks/testfile.ts`, the design round guard's rule moved there and copied byte for byte
  into both mods. A shell write was not judged here, so restructuring itself was never obstructed;
  #2142 reversed that once the hold existed (see "A shell write" under the hold below). An
  edit a guard beneath refused is judged too (the attempt is what the hold would meet), its record
  saying `refusedBeneath`.
- **Off the edit's path.** Whether the file was there is asked before the call runs; everything else
  runs once the call has returned, so observing costs a session nothing. Every read for one file
  runs under one deadline of 7 seconds, under 75% of a hook's 10 (L743), so the week also measures
  whether the hold could have answered in time (`ms` on each record, and `not read within 7
  seconds` when it could not).
- **The facts.** Issues naming the file (decision 4), matched every way `issuesNaming` reads: full
  repository relative path, a partial suffix on path segment boundaries when unique among tracked
  files, a bare basename when unique, each read whole by the shared path reader so `lib/foo.ts`
  never stands for `lib/foo.tsx` (L1023); then issues naming files in the same folder when that
  folder has at most 5. The paths come from `hooks/lib/match-open-issues.py --paths`, the same
  function the end of turn review's duplicate matcher reads paths with (L655, L370), and
  `test-match-open-issues-paths.sh` holds every extension this mod counts as source to that reader.
  Structural means a whole label among `tech-debt`, `refactor` and `test-refactor`, the spellings
  measured across the repo-digest repositories on 2026-10-22 (L564); unlabelled matches are logged
  too, since phase 2 may widen the set. The session's own issues, its branch's and its `/goal`'s, are
  left out (decision 5). Growth is net lines over 90 days on `origin/<default>` (never local main,
  which can sit far behind), renames followed, with fix titles counted by title alone (rough, L801);
  the bar is provisional (1,500 lines, 300 net, the 10 fastest), to be calibrated in #1509.
- **The data.** Open issues are read unfiltered (L1014), as each account gh is logged in to through
  mod-kit's `askAnyAccount` (decision 12), and kept in the mod's store per repository for an hour, a
  failed read for ten minutes; the session's own repository is read at session start, so its first
  edit rarely waits. A list at the 1,000 limit is TRUNCATED and one that could not be read UNREAD,
  each with its reason, and the growth bar still applies. The growth ranking is kept in memory
  under its repository, origin head sha, day and rule version (L573).
- **The record.** `~/.claude-area-check/log.jsonl`, this Mac only, appended a line at a time so two
  sessions cannot lose each other's lines: `loaded` per session start (a week with none is the mod
  not loading, never no firings, L90), `judged` per file (decision, why, the issues shown and left
  out, every match with how it matched and its priority, the issue read's state and age, the growth
  line, the branch, merge base and origin head, `ms`), and `unjudged` with why for a checkout with no
  GitHub remote or a branch git cannot read. The mod's own failures go to `errors.jsonl` beside it,
  by a separate write (L561), and the first each session is one dim line naming the file and saying
  nothing was held. The log is rotated, never cut (#2143): see "The read and the rotation" below.
- **The folder for one run (#2906).** `CLAUDE_AREA_CHECK_DIR`, when it names an absolute path, is
  the folder in place of `~/.claude-area-check` for every write, read and rotation, and every
  sentence naming the log or the error file names it there; the weekly line's runner already read
  the same variable, so a live test session's records never reach the real log the weekly line
  counts (L528). Empty is unset, as the shell's `${VAR:-default}` reads it. A relative path is
  refused rather than resolved against the engine's folder or replaced by the real one (L322): the
  write fails, says why, and says the error could not be kept. `areaFolder` in `prline.ts` decides
  it, and `tests/pr-line.test.ts` measures where the writes land with it set and unset.
- **The replay.** `node tools/area-check-replay.ts <checkout> --repo <owner/name>` runs a
  repository's last 30 days through `rules.ts` itself, each commit standing in for a session, and
  reports holds per session; `tests/replay-fixture/` is this repository's own month, measured that
  way, and the mod's replay test holds the rules to it. `--fixture` writes it as parts of one record
  per line, each at most 100 KB, put back together by its `index.ts` (#2097): it was once one module
  whose two long lines made a month measured again a 350 KB diff nobody could read, past what one
  lessons review can hold. On 2026-10-22 a busy work repository's month
  replayed to 77% of judged sessions holding at least once and 179 of 602 holding four or more times,
  which is what the week's log is for.

### The bar, set 2026-11-02 from the week (#1509)

The week ran 2026-10-23 to 11-02 on both Macs, with `loaded` records every day on each. Work
MacBook: 2,923 judged edits by 539 actors (a session, or one subagent of it, judged for itself),
93% of them by subagents; 1,038 would have held (36%), 351 actors held at least once and 95 held
four times or more, the most 17. Personal MacBook: 1,063 judged by 191 actors, 246 would have held,
100 actors held, 15 four times or more, the most 16. Issue reads failed 7 times of 3,986, never
from a wrong account; 20 reads passed the 7 second deadline (p99 5.5 s work, 7.0 s personal).

Where the holds came from, and what was changed:

- **Folder matches** were 612 of the 982 issue holds on the work MacBook (136 of 203 personal).
  The folder fallback is kept (decision 4) but counts only when the folder has at most 2 issues,
  not 5: four or more holds then falls from 89 actors to 31 on issue holds alone.
- **Priority**: p3 and p4 issues were 59% of the issues shown on the work MacBook and 91% on the
  personal. Only an issue at p0 to p2 holds; one with no priority counts as p2. p0 to p1 only was
  measured too (14 of 41 main sessions held) and rejected, since it drops the p2 default where most
  filed debt sits.
- **Growth** is unchanged: 1,500 lines, 300 net in 90 days, the 10 fastest, source and tests ranked
  together. It held 87 of 539 actors on the work MacBook and 38 of 191 on the personal, none more
  than 3 times, and the distinct files crossing it in the week were 5, 3 and 5 in the three busiest
  work repositories and 4 here, under decision 6's about 10. The 1,500 line floor sits at about the
  90th percentile of judged files that grew 300 lines; 300 net is near the median of all judged
  files, so the floor and the top 10 decide, not the growth minimum. Ranking source and tests
  separately could not be measured from the log (its upper bound quadrupled the personal holds), so
  it was not adopted.

With both changes, the week would have held 204 of 539 actors on the work MacBook (38%), 8 of them
four times or more, at most 7, and 15 of 41 main sessions, none four or more; on the personal
MacBook 45 of 191 actors (24%), none four or more, at most 3, and 2 of 9 main sessions. A bar of
its own per repository (`BARS`, keyed by name) is empty: no repository measured as needing one.
`RULE_VERSION` is 2 and each `judged` record carries the bar's date.

### The hold, built 2026-11-02 (#1509)

Phase 2 turns the observing half into the hold, so two phase 1 points above no longer hold: the
judging now runs on the edit's path, before it runs, and there is a surface. What is judged, the
facts and the bar are unchanged.

- **Where an edit is judged.** The main session's edit at `tool.check`, beneath every mod's
  `tool.call` hook and after the settings hooks, so an edit they refuse is refused in their words
  and never held, judged or claimed. A subagent's edit at `tool.call`, where its loop is known, held
  for itself (decision 8); its call id goes in a set so `tool.check` does not judge it again, the
  shape the design round guard uses. A query asked with no call id runs nothing and is passed, and
  so is a subagent edit with no call id, which names nothing a decision could be taken under.
- **A subagent's held command says what to hand back (#3856).** A subagent decides its own holds,
  but an orchestrated agent's brief keeps a hold on a command for the main session, and the hold
  said only how to decide, so such an agent stopped with nothing to hand over. The refusal of a
  subagent's Bash command now ends by saying that an agent whose brief keeps holds on commands for
  the main session neither decides nor sends the command another way, and hands back the command,
  the call's id and the reason (`handBack` in `rules.ts`). Since #4339 the shared agent rules make
  an area check hold on a command the agent's own by default, so the sentence first says the hold is
  not a refusal and is the agent's to decide unless its brief keeps it. The decide tool still takes a decision only from the agent
  the call was held for, so the main session runs the command itself, deciding the hold on its own
  call, or tells the agent it may decide. The sentence changes nothing about which command is
  held (the same issue's other half, names of mods after the folder of `tools/check-mods.sh`, does,
  and is in the README's account of the scripts let through by name). A script
  handed a checkout to read and a scratch folder to write into stays held: the reader gives a
  python or node program's write named by an argument with no word of which argument names it, so
  reading the script cannot show the checkout is only read. One that only reads and prints, its
  output sent to a file by the command, is read as writing nothing and runs (#2920).
- **A shell write (#2142).** A Bash command is judged at the same two points, by what
  `$.modkit.writes` says it writes, read through `shellTargets` in `rules.ts`: a redirect, a copy or
  an in place edit, an emptying, git writing a path, a script's file arguments, and an inline
  script's own targets. The area check calls the shared reader itself, so no write reading lives in
  the mod. Each existing named file goes through the same judgement as an edit, the first held one
  refusing the command, and a decision claims the file, so a later Edit to it is not judged again. A
  named path the reader marks `tree`, a write that may reach everything under it (a `find -exec` over
  a folder, git putting a path back), is also judged by each tracked file under it the area check
  could hold (`heldUnder`: fast growing, named by a structural issue, or in a folder one names), each
  as its first edit; when the tracked files cannot be listed it is held as unread, saying so. A
  target whose file cannot be named (a name built as the command runs, a pattern, a program writing
  files its words do not name, git reaching a whole folder) is held as unread: the card and refusal
  say it cannot be read, only `proceed` is taken (fold and restructure need a file to name), and the
  claim is keyed on the command (`shellKey`, a full SHA-256 of its whole text, since a short hash
  let another command sharing it through), so its unchanged resend runs and any other command is
  judged. It passes where its folder is in no checkout, or where `couldHold` is false (no fast
  growing file and no structural issue at a held priority naming a file the session does not work
  on), since nothing there could hold it. Removals, `touch`, `mkdir`, mode changes and a folder
  handed to a script add no lines and are not judged. Measured blind spot: a program that builds
  its own file names (`node gen.js`, `python3 gen.py` with no arguments) reads as writing nothing
  and is not held. A failure of the reader lets the command through, kept in `errors.jsonl` and
  said once, as for an edit.
- **What a hold shows.** mod-kit's grey card (`$.modkit.blocked`, guard `Area check`): the file,
  each issue shown with its priority and labels, or that it is among the fastest growing large
  files, and growth as one `Rough:` line. The refusal Claude reads (`holdRefusal`) carries the same
  facts and the three ways to decide under the held call's id.
- **The decision.** The mod registers `decide` (`mcp__area-check__decide`) at every session start,
  a headless one included, since subagents decide with it too. It takes only a call that is held,
  and only from the session or subagent it was held for, so no file can be cleared ahead of its
  edit. `proceed` needs a reason that says something (`reasonProblem` refuses a placeholder, a
  template slot, a fragment), `fold` one of the issues the hold showed; either claims the file for
  that actor, logs a `decided` record and tells Claude to send the edit again, unchanged.
- **Restructure asks Dan.** `restructure` stores a pending question in `$.store` under the
  repository and file, so every session reads it (L636). In the main session, awake and at home,
  Claude is told to ask with AskUserQuestion under the source `area-check:<call id>`; the hook
  rewrites the question to `restructureQuestion`'s words and options: "Restructure first",
  "Proceed anyway", and "Fold in" only where an issue was shown. Restructure first and Proceed
  anyway release the file and stand for a week for the same issues (`answerStands`), so the file
  is not asked about again; Fold in tells Claude to call `decide` with `fold`. A dialog that closed
  while he was away, or an answer he typed instead of choosing, records nothing. Asleep, each issue
  becomes one of bedtime's open questions (`sleepNotes`); away, scope modes' hold draws its card.
  A subagent is told to stop and report, and the main session names every question waiting on Dan
  for its session when he next types, through `prompt.submit`.
- **Claiming.** A held edit is never claimed, so sending it again before deciding is held again;
  the held entries live in the session's `$.state` under their call ids. A quiet edit is claimed
  only when both its issues and its growth were read; one with a read that failed passes
  unclaimed, so the next edit tries again (decision 12).
- **The record.** `judged` records are version 2 with decision `held` or `quiet`, and one decided
  by a standing answer carries `applied`; `decided` records name the call, the decision, its reason
  or issue, and `by: "dan"` when it came from the dialog. `loaded` and `unjudged` stay version 1.
  Session start sweeps issue lists no edit has read for a week and answers past their week.
- **When the mod fails.** The edit goes ahead, the error goes to `errors.jsonl`, and the first each
  session is one dim line saying the edit went ahead unchecked. A log write that fails says so in a
  line of its own, since what was decided still stands (L11).

### The pull request line, built 2026-11-03 (#1510)

Phase 5.2 makes every decision visible where the change is reviewed: each file decided on a branch
carries one line in the pull request made from it, `Area check: <file>: <decision>, <reason>` (a
fold line names `Refs #N` or `Closes #N` for the issue folded in; a standing answer of Dan's reads
`Dan chose Proceed anyway` or `Dan chose Restructure first`). The rules and the words are in
`hooks/prline.ts`, which is pure; `hooks/register.ts` reads the facts.

- **Which commands.** A `tool.call` hook on Bash, for the main session and subagents alike, reads
  each command through mod-kit's readers. `gh pr create`, `gh pr edit` given a description, and
  `gh pr merge` are refused while the description lacks a line for a decided file, with every line
  to paste. A merge counts whether it is run by itself, with `--auto`, or through the merge helper;
  `--disable-auto` is not a merge and passes. A merge reads the description from GitHub.
- **The record it matches.** `decided` records are now version 3, carrying the branch and merge
  base the edit was held on; version 2 is left as it was (L1010), and its records, which carry no
  branch, are left out rather than counted malformed. Decisions are matched by repository, branch
  and merge base, so a branch name used again later starts clean. Where a merge base could not be
  read, the branch alone decides, and the refusal says so.
- **The rebase gap.** A rebase moves the merge base, so decisions taken before it stop matching and
  are no longer asked for. This is known and accepted: the alternative, matching by branch alone,
  would ask a reused branch name for another change's decisions.
- **The read and the rotation (#2143, 2026-11-04).** The log grows about 100 KB a day. The first
  read grepped the whole log for the two decision marks and kept only the newest 1 MiB of decision
  lines, so past that window an old decision dropped silently, and every `gh pr` command scanned
  the whole history (0.6 s a call on a year of synthetic log, measured). Both scripts live in
  `hooks/prline.ts` and are proved against a real shell and `awk` by
  `tests/test-area-check-log-rotation.sh`, since the mod tests have no shell.
  - *Rotation, at session start.* After the `loaded` line, once `log.jsonl` is over `ROTATE_BYTES`
    (4 MiB, about forty days), `ROTATE_SCRIPT` renames it to `rotated/<stamp>.rotating` and begins a
    new log. A rename copies nothing, and an append still running lands whole in one file or the
    other; a second session finding the log already moved does nothing.
  - *Settling.* A `.rotating` file not written for `SETTLE_MINUTES` (10, far past the append's 5
    second kill) has its decision lines written whole to a temporary file, renamed to
    `rotated/<stamp>.decisions.jsonl`, and only then is the `.rotating` file renamed to the archive
    `rotated/<stamp>.jsonl` (L5). A crash between steps leaves a line in two files at worst, read
    once; two settlers write the same bytes. Nothing is ever deleted: retention is Dan's call (L9).
  - *A failed rotation* leaves the log where it was, goes to `errors.jsonl`, and is the dim line
    "The area check could not rotate its log (why); nothing was lost", in its own `try`, so the
    issue sweep and warm still run. Asked whether that line needed a design round, Dan answered
    "Skip them" (2026-11-04).
  - *The read.* `READ_SCRIPT` lists every decisions file, any `.rotating` file and the log (the log
    missing with nothing rotated is still the missing log refusal), and one `LC_ALL=C awk` pass, its
    needles passed through the environment because `awk -v` mangles backslashes, prints a decision
    line not ending in `}` as cut (named malformed), a line naming the repository and the branch,
    and a count of the repository's lines. TypeScript drops identical lines, parses with
    `readDecisions` and refilters by repository and branch, since the needles are only a prefilter.
    A merge or an edit by number reads the count first and asks GitHub nothing when it is zero.
    Reads are memoized per repository and branch for one Bash call. The scan is the decisions plus
    at most a few MiB of log, and no decision is too old to be asked for.
  - *Behaviour that changed.* A decision line ending in `}` that is not JSON and does not name the
    repository is no longer named as malformed. The count can overcount (a version 2 record, or a
    detached head line), which costs one GitHub read for a merge, never a wrong answer. Output the
    engine cut short, an unreadable rotated file, or the script failing still refuses as an
    unreadable log.
  - *Ruled out.* Filtering at the source only bounds the output but not the scan. Per branch index
    files would be bounded too, but add derived state, an offset file and dedupe written from a
    hook on every Bash call, more moving parts than rotation for no gain at the measured rates.
- **A description given through a substitution.** mod-kit's reader drops the text of a
  substitution from the word (`--body "$(cat <<'EOF' ...)"` reads as its opening only), so a body
  holding `$(` or a backtick is looked for in the whole command, the one place its text is still
  whole. The gap: a line found elsewhere in the command, such as the title, passes too.
- **When a fact cannot be read.** A log that cannot be read refuses the command, never reads as no
  decisions (L10). A fact the command does not depend on (no checkout, no GitHub repository, GitHub
  not answering for a merge) lets it through. Only this Mac's log is read, so a file decided on the
  other Mac is not asked for; every refusal that lists lines to paste says so, and the unreadable
  log refusal says it reads this Mac's log only.
- **When the check itself fails (#2173, 2026-11-05).** The check's own failure (a throw, the
  deadline, or the hook failing before its `try`, answered by the registration catch through
  `neverThrows`) holds a command that could be a pull request one, as every guard's failure holds
  its call since #2148: `mayActOnPr` in `hooks/prline.ts` asks whether its words hold `gh pr
  create`, `gh pr edit`, `gh pr merge` or the merge helper, and `checkFailedRefusal` names why and
  that the error is kept in `errors.jsonl`. It was let through with a dim line until then, on the
  reasoning that a check at merge time would catch what was missed; it cannot, since a merge is the
  last check there is, it runs the same code (a fault that fails one fails both), and it reads this
  Mac's log only, so a merge from the other Mac, the web or GitHub's auto merge is never checked.
  The same check already refused when its log could not be read, and a false hold costs one refused
  command that names why. Any other command (`gh issue create`, `gh pr view`) cannot be one it
  refuses, so it goes ahead with one dim line kept in the error file, as before.

### The weekly line and escalation, built 2026-11-05 (#1511)

- **Where it runs.** The end of turn issue review (`hooks/feature-issue-review.sh`) is the one place
  that speaks to Dan once a turn in every repository, so the weekly line and the escalations ride
  on it rather than on a mod surface of their own. Once the review's cooldown has passed, it runs
  `hooks/lib/area-check-review.mjs` under `node --experimental-strip-types`, which imports the pure
  `payload/mods/area-check/hooks/weekly.ts`. The cooldown is read above the spool, because the
  runner has to run before the spool is read for a note it makes to show in the same review. An
  urgent review (findings waiting) skips the cooldown, but the runner still waits for it, so the
  node start is paid at most once per cooldown window per project.
- **The weekly line.** `weeklyLine(log, errors, now)` counts the last 7 days: sessions loaded, first
  writes judged and held, decisions by kind and those let through by Dan's standing answer,
  judgements made with the issue list unread, edits not judged, errors, and lines of the log that
  could not be read. It names no path, since the review may be in any repository. A missing log, an
  unreadable one, and a log none of whose lines parse are each said as that, never as zeros (L90),
  and no load record in 7 days is said as the mod not starting, not as zero firings. `lineDue` takes
  a missing, unreadable or future stamp as due, so a bad stamp costs one extra line, never silence.
- **The stamp.** `weekly-line.stamp` sits beside the log in `~/.claude-area-check`, outside the temp
  folder macOS cleans after about three and a half days. The review writes it, from the runner's
  `now`, only in the branch where its reason was delivered, so a review that failed to build its
  payload does not restart the week (L98).
- **Escalation.** For the review's own repository only (read from `origin`), a file is escalated
  when five distinct sessions decided `proceed` on it in 30 days and the newest judgement of it in
  that window read the issue list in full (`issues.state` read) and matched no issue. With no
  judgement in the window there is no escalation: an unread list cannot say no issue exists. Each
  escalation is one spool note (`escalationNote`, the path capped at 200 characters) asking for one
  structural issue, so later holds can fold into it, or a recorded reason it needs none.
- **Once per 30 days, under two reviews at once.** A claim file per escalated file under
  `escalated/`, created with `wx`, decides which review makes the note. A claim 30 days old (or one
  that cannot be parsed, or stamped in the future) is renamed aside to `<claim>.stale.<pid>` before being removed and
  recreated, so only one rename of it can win. A note that fails removes its claim, so the next
  review tries again, and says so in a count only sentence.
- **Failure.** An invalid `CLAUDE_AREA_CHECK_NOW` exits 2, never falling back to the real clock. A
  runner that cannot run (no node, a non zero exit, output that is not its answer) is said in the
  review as "could not be built" with why, at most once a week by the stamp's age; a log that
  cannot be read while the line is not due is said, so escalation is never skipped silently.
- **Suites.** A suite never reaches the real log. Under `CLAUDE_SUITE_RUN_ID`, or with
  `CLAUDE_ISSUE_SPOOL_DIR` pointed elsewhere (four suites set only that when run standalone),
  nothing runs unless `CLAUDE_AREA_CHECK_DIR` names a throwaway folder. `tests/weekly.test.ts`
  proves the pure counting, `tests/test-area-check-weekly.sh` the runner against the real rotation
  script and spool, and `hooks/test-feature-issue-review.sh` the wiring in the review.

## A mod's session id is the one Bash calls carry (#1575), measured 2026-10-24

The one GitHub polling policy (`hooks/lib/gh-poll.sh`, #1482) keys each session's looks a minute
on `CLAUDE_CODE_SESSION_ID`. A Bash call's loop is keyed by the id Claude Code puts in that call's
environment; status-bar and scope-modes are keyed by `$.session.id()`, which mod-kit's
`hooks/ghpoll.ts` hands the library. That the two are one id had been assumed, and every test of
the mod path faked the runner, so it was measured against the real engine (Claude Code 2.1.309).

- **What was measured.** Headless sessions with a probe mod (`tests/session-id-probe`), which on
  each tagged Bash call recorded `$.session.id()` and took a look through the real `ghpoll.ts` and
  `gh-poll.sh`, while the call itself recorded the id it carried and took a look too. The two ids
  were equal in all seven places: the session's own call, a subagent's (the probe saw its agentId,
  and the id was the parent's), after `/compact` (same id), after `/clear` (a new id, both sides
  together), `claude -p --resume` (same id), `--resume --fork-session` (a new id, both sides
  together), and a session started with another session's id already in its environment, as a
  `claude -p` run from inside a session's Bash call is (Claude Code gave the call its own id, and
  `$.session.id()` was that id). The gh-poll state held one folder per id, each with both sides'
  looks of every step with that id, and none for `no-session` or the other session. Before that,
  one live interactive session: its subagent's Bash call carried `52478673-...`, and session
  registry's record, written by the mod from `$.session.id()`, was named the same.
- **A mod must pass the id.** A mod's own environment (`$.env.get`) carries no
  `CLAUDE_CODE_SESSION_ID`, and its `$.process.run` children inherit none; in the session started
  with another's id, both carried that other id. So `ghpoll.ts` always passes `$.session.id()` as
  the child's `CLAUDE_CODE_SESSION_ID`, as it did; a mod relying on what it inherits would have
  counted its looks under `no-session`, or under the session that started Claude Code. Mutating
  the probe to key on its own environment turned the folder checks red, as did recording the
  environment's id in place of `$.session.id()`.
- **What holds it.** `tests/test-session-id-agreement.sh` runs the measurement in every local run
  (about five seconds, the scripted stand-in model, so nothing is billed) and says UNMEASURED where
  there is no Claude Code or no macOS. Not measured, and said: an interactive `/resume` picker, a
  teammate, and a fork subagent.

## Goal box (#1563), settled 2026-10-24

Dan, 2026-10-23: "show me a green (if possible) box that says the goal has been accomplished when
you either literally accomplish a goal or just complete what I originally asked you to do", the box
listing the goal and a short list of what shipped (issues closed, pull requests merged and live),
once per accomplishment, never while part of the request is open, a merge unconfirmed or a deploy
not live. The look was settled in one design round on 2026-10-24: Dan chose "Green border and
heading" over a grey card, a green heading in a grey card, and a text box in the reply. The settled
file is `docs/design/1563-goal-box.html`, drawn from `docs/design/1563-goal-box.fixture.json`.

- **The box.** The mod's `goal_accomplished` tool result, drawn as mod-kit's card with `border:
  'success'` (the one card with a border of its own colour, a field mod-kit gained for it), the
  heading GOAL ACCOMPLISHED bold in the success green, then the goal and one line per thing that
  shipped, each led by a green bullet, the words themselves plain. mod-kit keeps the card in its
  session `$.state`, so a reload of mod-kit still draws it (#2512). The tool's text result is the
  box as text, `GOAL ACCOMPLISHED: <goal>` on its first line and each shipped line after it, so
  Claude Code's collapse of a tool result after its first lines never hides them (#2512, Dan's
  choice on 2026-11-09, replacing a three line double box); it is what the model reads and what Dan
  sees wherever the card is not drawn; the model is told not to repeat it.
- **A /goal met.** Read through mod-kit's one goal reader, whose `none` reading now carries `met`
  when Claude Code's own check cleared the goal as met (a goal_status record without the sentinel;
  16 of the 159 goal records on this Mac on 2026-10-24, the 22 ended sentinels being /goal clear or
  a pause). Measured on 2.1.310 with a probe mod in a headless session: an unmet verdict is the Stop
  chain's own block, and the met record is appended after the Stop chain returns, before
  turn.complete. So the mod's turn.complete hook finds it and sends the session one prompt of its
  own asking for the box, once per met goal (`asked`), only in an interactive session, never from a
  subagent's or an interrupted turn. It hooks no Stop: Claude Code's built-in security default sends
  every classic event past the tier mods load in (#875), and the transcript comes from the session's
  own record in the session registry for the same reason. The box is shown under the goal's own
  condition, whatever the model calls it.
- **No /goal.** The finish is the session's own judgement, so the session calls the tool, whose
  description (offered in full, not behind tool search) says when. What can be read is enforced, each
  refusal naming what holds it: a /goal still set or unreadable; an agent the session started
  (`spawnedBy` absent) still pending, running or waiting; is it live's `owed` merges and verdicts
  `deploying` or `unconfirmed`; a pull request the session touched still open. A merge the helper
  makes in the background stays `waiting` in is it live's record until a turn end asks GitHub again,
  as the active account and from the folder the helper ran in, so a refusal named merges `gh pr view`
  had already shown MERGED (#1818). The box now asks GitHub about each one itself, `gh pr view <pr>
  --json number,state,mergedAt,url` as each account, by the repository is it live read (else in that
  folder), and counts only MERGED for that number with a link naming that repository (L179); any
  other answer, or a call that failed, still holds the box and says why. Since #1991 that question is
  mod-kit's one check (`hooks/prmerged.ts`, copied into each mod using it), which is it live's turn
  end asks through too, so its record no longer goes stale the three ways it did: it now asks as each
  account, by the repository (a background merge naming none is held by the one GitHub's link named
  when the helper started), and counts a merge GitHub confirms whatever its time, the answer's number
  and link making it this pull request. One GitHub says was closed, or whose number is no pull
  request there, merged nothing: is it live lets it go and the box holds nothing for it. A merge so confirmed, or one
  is it live has not yet crossed off, is settled by a card made since it merged, read from the
  verdicts, since is it live crosses a carded merge off only at a turn end. The pull requests are
  Claude Code's own `pr-link` transcript records (888 across 54 transcripts on 2026-10-24: 93 first
  seen at a create, 144 at a merge, 13 at a view, 638 while an agent worked), so one only viewed and
  left open holds the box too, the conservative side. GitHub is asked once per repository, as each
  account gh is logged in to; a repository it cannot be asked about holds the box, saying why.
- **Once.** A box is recorded in the session's state by a read and a versioned write, so two calls
  at once show one; a goal's box by its met record's id, a request's by how many messages Dan had
  typed (mod-kit's one reader of his own words), and a second box needs a new one.
- **The close card over a held steps card (#3817), decided 2026-11-27.** The close this session
  card (#3770, README "goal-box") is added to the steps card through manual steps' noun, and manual
  steps holds a card carried from an earlier session, with any step added to it, until the session
  has checked the steps and pinned them again (#1107), which nothing but a standing note asked
  for. So in a folder with kept undone steps the card could not show until the session had done
  that by itself; Dan's first real test of it ran in one where it had not, with five such steps.
  (A count of the personal MacBook's session records for the 30 days to 2026-11-27 found 38
  sessions told about carried steps, 12 of which checked and pinned them unasked. The work
  MacBook, where most of his sessions run, was not counted.) Two ways out were put to him on the
  issue: draw the close step alone over the held card, or tell the session first. His answer by
  picker on 2026-11-27, as the issue records it: "Ask the session to check first", with no design
  round and the way manual steps holds a carried card left as it is. So when the pin comes back
  held, the goal box takes back the close step it just added, sends the session one prompt of its
  own per request of Dan's (`CHECK_CARRIED` in `hooks/close.ts`) asking it to check the carried
  steps and pin them again, and writes one reason naming the carried card. A session that does
  not pin them gets no card for that request, which he accepted with the option. The goal box
  knows why a card is held by the value in manual steps' answer (`held`), never by the words of
  its reason. The two values and the two reasons are said again in `hooks/close.ts` because a mod
  cannot read another mod's files, and `tests/test-close-card-carried-reason.sh` fails when the
  two mods differ, when the two values or the two reasons become one, or when the goal box
  compares the words.
  - *What is expected, and what it rests on.* The session pins the steps, the old steps card
    comes back with its notification, and the close card is added below it at the next quiet turn
    end. No real session had been sent the prompt when this was written, so nobody has seen it
    happen yet. By the code it needs three things. The session pins each step under
    the title and link or place it had: manual steps knows a pinned step as the earlier session's
    by those (`pinnedBy` in its `hooks/card.ts`), and one pinned under other words becomes this
    session's own step, which keeps the close card back until Dan has done it, with no further
    prompt. So the prompt says to keep them, and the same suite fails when manual steps matches by
    anything else or the prompt stops saying so. Dan is at home (below). And the reply does not
    end on a question, which the prompt asks for. When every carried step is found done, the close
    card stands alone.
  - *A prompt that could not be sent* is tried again by the check itself while the session stays
    idle, since an idle session has no next turn end: up to three more times (`CARRIED_RETRIES`),
    one quiet period apart, each try taking every reading afresh, and any turn or message between
    ends it. After those it is tried again only at a quiet turn end after the session's next turn,
    and the reason written says which of the two it is. Bounded, so a send that can never enter is
    not tried every few minutes for good.
  - *While an end of turn review stands unanswered* the prompt is not sent. Every prompt of the
    mod leaves through `leave` (#3843), which holds each one while a review found handed
    over is not on record as answered, and the scan that keeps the mod to one send
    (`tests/test-goal-box-one-way-out.sh`) has no second way out to offer this one. The rule was
    made for prompts whose call would show the box behind the review; this prompt asks for no
    box, and is held all the same, which is the side that sends less. It is held, not spent: the
    close step is taken back, the reason says the session was not asked and why, and the session
    can be asked once that review is on record as answered, but only before another turn begins.
    Once another turn has begun the review is one of an earlier turn, which nothing on record can
    answer: the session can then be asked only after Dan's next message, once that request has
    its own box. The reason has words for each of the two (`review` and `review earlier` in
    `carriedReason`), chosen by which one `leave` says held the prompt. Dan is not told the box is waiting, since it has been shown, and a prompt sent over
    a record that could not be read is said to him as one about carried steps. This case came
    with the merge of #3869 and was not put to Dan before it was built.
  - *Not pulled here:* a second way out for a prompt that asks for no box, so that an unanswered
    review would not hold it. That changes what the scan allows, which is his to decide.
  - *While Dan is away, decided 2026-11-27.* Manual steps holds every card pinned while he is away
    (#621), so a card whose carried steps the session has already checked and pinned is held too,
    and the close card cannot follow until he is home and the steps are pinned once more. Three
    ways to behave were put to him: ask at every request that gets a box, never ask while he is
    away, or ask only for steps nobody has checked. His answer by picker on 2026-11-27: "Ask only
    if unchecked (Recommended)". So manual steps answers a step added to a held card with one of two values,
    and the goal box asks the session to check only for `unchecked`. For `away` it takes its close
    step back, sends nothing, and writes that the session has pinned the steps already and the
    card can follow once they are showing. Carried steps nobody has checked are still asked about
    while he is away, once, so they are ready to show when he is home; the prompt promises no
    card, since the steps then pinned stay held. An answer with any other value, or none, is read
    as neither and written as any other pin that was not shown. Never asking while away was not
    taken because unchecked steps would then wait for the session's next turn after he is home.
    The mark is not cleared when he comes home: the card stays held, and answers `away`, until the
    steps are pinned again, which only his press of the held row or the session acting on its
    standing note asks for. Whether the goal box should ask for that pin once he is home was put
    to him next. His answer, as issue #3817 records it (answered 2026-11-28): "One message when I
    am home (Recommended)". It is not built here and is issue #3902.
  - *The add and the take back write nothing to the store.* Each change to the card used to save
    the session's copy of the carried steps as the folder's kept steps, and the goal box adds its
    step to a held card and takes it back at every quiet turn end with a box. A session whose copy
    was old would have put back a step another session had since marked done, and dropped one it
    had added. Manual steps now writes the store only when what is kept changes, and the close
    step is never kept, so neither call writes; the step taken back leaves the held card outright
    and does not pile up on it.
  - *Not pulled:* reading manual steps' card from its state before the pin and never adding the
    step, which would save the add and the take back but rest on a second fact about another mod's
    state, and would leave every other caller of the noun writing the store as before.
- **What does not hold the box** (#3864). The finish is the session's judgement, and a session
  that counts what it cannot do as its own unfinished work never shows the box. So the tool's
  description names what does not hold it: a step only Dan can take (a draft he sends, a command he
  types, a setting he changes), a check `/check-later` has put on the To Do list, and work he
  declined in a picker. An open step on the steps card holds the box only while the session has
  work of its own waiting behind that step; a step that is Dan's alone holds nothing. The tool
  refuses for none of this, because only the session can tell whose a step is, and its refusals
  for what can be read stay as they are. The words are one constant (`NOT_HELD` in `hooks/box.ts`).
  The SESSION REFLECTION's last line names the same three things in Dan's voice, without the
  setting; the rule for a step on the steps card is in the description alone.
- **Parked work is still the session's** (#3864, its second review). Since no code tells whose a
  step is, a session could pin a step for something it could do itself, or put it on the To Do
  list with `/check-later`, and then call the tool with only "Dan's" steps and "scheduled" checks
  left. So the description and the reflection's last line both end the list with one sentence:
  work the session could do itself now is still its own, and holds the box, when it has pinned it
  as a step or put it on the To Do list. It is a rule in a prompt, like the list it closes: the
  tool reads neither whose a step is nor what a To Do row is for, and no test can show how a
  session reads the words. The issue review's last step carries neither the list nor this
  sentence, since its file is at its size limit; the reflection is handed over in every turn the
  issue review is.
- **A box held back is said** (#3864). A session that holds the box for work of its own says in one
  line what the box waits on, on the turn it first holds it and again only when that changes. With
  silence, a box held on purpose and a box forgotten look the same to Dan; said every turn, the
  line would be noise. The words are one constant (`HELD_SAY` in `hooks/box.ts`) that the tool's
  description is built from, and both end of turn review instructions ask for the line too, once
  and again on a change. It is a rule in a prompt: nothing reads whether the line was written, and
  a session that has been compacted may say it once more.
- **A steps card worked through** (#3864). The end of turn review asks for the box while a card's
  steps are still open, so the turn the last step is recorded on is often the one the work
  finishes on, after that review has run. Manual steps keeps a record in its state (`emptied`)
  when the session's `steps_done` verdict finishes the last open step of a card: when, and how
  many of the card's steps were done in this session and were the session's own. At the main
  conversation's turn end, with no `/goal` set and no met goal's box still to be shown, the goal
  box asks the session once for each such record whether the work is finished. The prompt is the
  goal box's, and it leaves through the one function every prompt for the box leaves through
  (`leave`, #3843), so the end of turn review is weighed for it as for the rest. It is the turn
  end's one prompt: where the later ask, the message after a refused call or the question about
  shipped work is sent, the record is spent with it, and where one of them was tried and did not
  enter, the record waits for the turn end that sends it. Nothing is sent, and the record is
  spent, when no step was done in this session (a card whose steps were all taken off undone
  finished nothing), when the card emptied before Dan asked the session for anything, when a box
  was already shown for the request, when the card emptied before his latest message or before
  the newest box shown (a record that waited is asked about only under the request it emptied
  under), when a `/goal` is still set (its own check asks), while a review found unanswered is
  kept, or after a review of that turn that was handed over once the card had emptied: that
  review asked for the box with the card gone, and a second ask at the same turn's end gets the
  one line said twice. A record spent over an unanswered review leaves the request's box owed,
  as the question about shipped work does: Dan is told in the one line, which says the box is
  asked for after his next message, and the later ask keeps that promise. The record waits for a
  later turn end while a met `/goal`'s box is still to be shown, because the call the prompt
  asks for would show that goal's box in the request's place, and while an agent, a merge, a
  deploy or an open pull request holds the box, so the prompt is not sent while the tool is
  known to refuse; the holds are read at the turn's end and the call comes a turn later, so one
  that appears in between still refuses it. It waits too while a step is open on the steps card,
  or the card cannot be read: the prompt says every step on the card has been recorded, so manual
  steps' card is read when it is sent, and a card pinned after the record keeps it back. A
  record that waits on any of these is weighed against the review only once it clears, so an
  unanswered review spends nothing and says nothing for it meanwhile, and Dan's next typed
  message passes it over. That is the side that shows the box less: weighed the other way round,
  the same record would be spent and its box asked for after his next message. What the prompt
  reads of manual steps and of the review's record is held
  to the code that writes it by `tests/test-goal-box-card-prompt-records.sh`. Only a verdict
  through `steps_done`
  writes the record. A step another mod finishes or takes off through the noun writes none, which
  keeps the close this session card, taken off at every turn start, from asking. What this
  leaves: a card that still holds another mod's step when the session records its own last step
  does not empty then, and asks nothing when that mod later takes its step off.

## Bigger is better guard (#4178), offers built 2026-12-02

Before a job that changes files starts, the session works out the best that job could
realistically be (its ceiling) and shows Dan two versions: the one he asked for and a bigger one.
This is the first built part, `payload/mods/bigger-is-better/`: the tool an offer is made through,
the picker Dan chooses in, and the records. It holds and refuses no edit. Claims, exemptions and
the watcher that records what the guard would have held are the second part, "Passes and the
watcher" below. The refusal at the first change, results and reviews are later phases of the same
milestone.

- **One tool, `mcp__bigger-is-better__offer`, fields in the order they are to be thought.** The
  two labels; the version asked for (what, size as files and lines, risk, removes as a list,
  recurring cost, safety controls); the bigger version (the same, then what its ceiling rests on,
  then whether that was measured or estimated, then what it promises, with a number, its unit and
  its direction where there is one); then the reason, and last which version is recommended. The
  recommendation is written after what it rests on. A third shape, `noBigger`, carries why the
  version asked for is already at its ceiling, and no recommendation, since there is nothing to
  choose between. The schema marks only the three fields every offer carries as required, on
  purpose: the mod refuses every other missing field itself, in words that name the field, and
  writes a `refused` line the reviews can count. Seen on Claude Code 2.1.334: an offer with no
  `bigger.ceilingBasis` reached the hook and was refused in the mod's words.
- **What is refused, every fault named at once.** A field missing or holding only spaces; a label
  outside its list, in another case or with a space after it; a size that is not two whole
  numbers written as numbers; a reason, a ceiling basis or a no bigger version basis that holds
  no word, is one word, or says nothing but its own label and filler (one may begin with a
  quote, a dollar sign or a backtick: what it begins with is not judged); a promised
  number without its unit and direction; a field the offer has no place for, so nothing a
  session sent is dropped quietly; a line break in a field, since each fact is one line of the
  picker; any character Dan could not see and any markup a surface would hide (mod-kit's
  `shownFault`, per field, so the refusal names the field); and an offer whose picker mod-kit's
  `askFault` would refuse, naming the fields that run past their rows (two for the ceiling's
  basis and the reason, one for every other). All of it is refused before anything is stored.
- **The picker may be 22 rows, two more than any other (Dan, 2026-12-02).** Every picker is
  held to 20 question rows in a window 80 columns wide. For this one the second row of the line
  saying what the ceiling rests on, and the second row of the line giving the reason, are not
  counted against the 20, so a fuller basis and a fuller reason do not have to be paid for by
  shortening the other facts. Nothing else is given: a third row of either line counts, and so
  does every row of every other line. mod-kit's `askFault` takes the rows as a third argument,
  `spare`, clamps it to a whole number from 0 to 2, and gives it to the question alone; every
  other text of the call is held as before. The count is `biggerSpareRows` in mod-kit's new
  `hooks/biggerisbetter.ts`, which reads the source and the question: 0 for any source that is
  not `bigger-is-better:<id>`, else one for the first line beginning "  Ceiling, " or "Already at
  its ceiling: " when it takes more than one row, and one for the first line beginning
  "Recommended: " when it does. The same file holds those three beginnings and the source's
  reader, and `hooks/offer.ts` words its lines and reads its source from them, so the two
  cannot drift. Picker manners, which judges every picker that names an issue, gives the same
  rows through the same function ("What another mod now treats differently" below).
- **The two labels are fixed lists**, kind of work (number goal, new feature, bug fix, visual
  design, upkeep) and what it is for (customer screen, internal tool screen, alert or automated
  message, background job, config and tooling, integration or data). They are constants in
  `hooks/offer.ts`, the schema's enums are built from them, and every decisions line carries
  both, so picks can be counted per pairing.
- **The store holds the offer; the picker is worded from it when Dan is asked.** An accepted offer
  is kept as `offer:<id>`, pending, under its own call's id, and read back before the tool
  answers. The answer hands the session the exact AskUserQuestion input, under `metadata.source`
  `bigger-is-better:<id>`. At the ask the hook reads the stored offer again, words the picker from
  it, and refuses a call whose questions are not that picker to the character (another wording,
  a description on an answer, a preview, a second question) or that sends any field beside the
  questions and the metadata; a refusal hands back the right call. The hook then sends its own
  picker object on, never the session's. After the answer it checks that the dialog answered for
  the words it sent, that the offer is still pending and that its fields did not change while
  the dialog was open, and only then writes the pick and reads it back. So the words Dan read
  are the fields on record, or no pick is recorded and a line says why.
- **A stored offer is believed only when it is whole.** `storedOffer`, the one reader, throws
  unless the record carries the id it is kept under, a state an offer has, the fields of an
  offer, a pick that offer has where it is marked picked, and a record of the refusal where it
  is marked declined, which only an offer of no bigger version can be. A record that fails any
  of these is the mod's own failure: the picker goes ahead unchecked with the failure line and
  nothing is recorded. A missing pick is never read as "As asked". It is a `function`
  declaration because it takes `$` and is called from the tool's hook, the picker's hook and
  the catch.
- **A stored offer is read by the format that wrote it.** Every stored offer names its format in
  `v` (`STORED_FORMAT` in `hooks/offer.ts`), and `storedOffer` hands it to that format's reader
  and to no other. A record naming a format this version has no reader for, or naming none, is
  the mod's own failure in words of its own, and none of its fields is judged. A format's rules
  are a module of their own, `hooks/offer-format-1.ts` for format 1: what each field may hold,
  the two fixed lists of labels, and how an offer lies in the store with its answer. The module
  imports nothing, and the reader `storedOffer` uses for format 1 is that module's own function
  with nothing put around it, so no change made anywhere else can change how a format 1 offer is
  read. What a new offer must satisfy is the current format's checks, reached through that same
  module, so the rules have one copy. The one check that is no rule of a format is whether a
  text would reach Dan as written (mod-kit's `shownFault`): the offer tool asks it of a new
  offer, a stored offer is read without it, and the picker hook judges every picker again
  before he is asked. Two things hold the format still. `tests/stored-format-1.ts` holds offers
  as format 1 wrote them, written out by hand and read back under test, so a change that would
  unread them fails there. `tests/test-bigger-is-better-format-frozen.sh`, at the repository's
  root, holds the module to the text it shipped with and fails on any edit to it, saying that a
  rule change is a new format. "How a later part is added" below says how one is added.
- **Format 2 lists the files a version deletes (#4334).** `hooks/offer-format-2.ts` is format 1
  with one field more on each version: `removesPaths`, the path of each file the version
  deletes, beside the sentences in `removes`. The tool takes it as optional and a stored offer
  always holds it, empty where the version deletes no file. An entry is one file's path from the
  root of the repository, as git names it: a path from outside the repository, one with a `.` or
  `..` part, a folder, a pattern and a path listed twice are each refused naming the entry,
  since a listed path is compared whole with a deleted file's and any of these would match no
  file while reading as if it covered some. The picker words the list on a line of its own,
  Deletes files, under the Removes line of its version, and only where the version lists any:
  an offer that deletes no file is worded as it was, a format 1 offer of no bigger version is
  worded to the character as format 1 worded it (one of two versions is drawn as labeled
  lines, whatever format stored it), and the row is kept for a fact that says something. The line
  is counted like any other, so a list that runs the picker past its rows is refused naming
  `removesPaths`. That line is the picker of one version's; the picker of two versions draws the
  list as its "Deletes" fact, one of the labeled lines it draws each fact as ("The picker of two
  versions, format 3 and the page" below). Format 2 was the first to hold the list, and new
  offers are stored under format 3, which carries it on. An offer stored under format 1 is read
  by format 1's reader, is never written again under a later format, and has no list of paths.
  `tests/stored-format-2.ts` holds offers as format 2 wrote them, `tests/stored-format-3.ts` as
  format 3 did, and the frozen suite holds every format module.
- **Only his choice in the dialog is a pick.** Answers already filled in and a subagent's picker
  are refused before he is asked. A dialog that closed by itself and an empty answer record
  nothing. Words he typed record nothing and are kept in no file of the mod's: mod-kit's
  `typedAnswer` says so to him, the session answers what he said, and asks the same picker again.
  (A question built from parts keeps his words with the question instead: "The four result
  pickers, asked from parts" below.)
  An offer already answered is never asked again, and the refusal is worded by how it was
  answered: build what he chose for a pick, and for a declined offer that it is closed with no
  pick, nothing is built on it and a bigger version is offered anew. A pick is `asked`,
  `bigger` or `none-bigger-confirmed`, written with which version was recommended. On an offer
  of no bigger version the second answer, "Look for a bigger version", is his refusal of the
  claim: the offer is closed as `declined`, a state of its own and never a pick, so no later
  phase can read it as permission to build.
- **Records.** `~/.claude-bigger-is-better/decisions.jsonl` (`offered`, `picked`, `declined`,
  `explained`) is never rotated. `events.jsonl` (`loaded`, `refused`, `picker-refused`,
  `publish-refused`, `unanswered`) is renamed
  whole into `rotated/<time>-<session>.events.jsonl` at a session start once it is over 4 MiB;
  nothing is copied or deleted. `errors.jsonl` is written by a call of its own, so a decisions
  line that cannot be written still leaves its error on record. Every line carries `v`, `kind`,
  `at`, `session` and `headless`, which is null where no session start has said, a different
  fact from false. `CLAUDE_BIGGER_IS_BETTER_DIR` moves all three; a value that is not an absolute
  path is refused, never resolved against the engine's folder and never replaced by the real
  one. A feature reads a file back with `readRecords`, which hands over every line as it was
  written, counts a line that is not one JSON object, and throws when the file cannot be read or
  comes back cut short. `tests/test-bigger-is-better-records.sh` runs every shell call against a
  real `/bin/sh` and measures where the lines land, with the variable set, unset and wrong.
- **Its own failure.** When the mod fails (the store cannot be read or does not keep a write, a
  record cannot be written, the tool cannot be registered, the rotation fails) the call goes
  ahead, the error is kept, and one line says what failed and what that means, through
  `$.ui.log`, every time it happens and never once a session (#4178: "the call goes ahead with a
  visible line said every time (Dan, 2026-12-02)"). One failure is said once a session instead:
  a Claude Code too old for the guard's passes, described with the store's versioned calls
  under passes and the watcher. A picker whose check failed is asked as it
  was sent and its answer is not recorded; the session is told so in the dialog's own result. A
  hook Claude Code cuts answers through mod-kit's `cutOwn` and `cutCall`.
- **A cut picker hook.** The hook on AskUserQuestion hears every picker, so its catch is given
  `mine`, true only under the guard's source: cut ahead of anybody else's picker it refuses
  nothing and says nothing. Cut ahead of the guard's own, before the dialog, it refuses the
  call. Cut after Dan answered, a bare replay of the dialog's result would hand the session an
  answer no record stands behind, so the catch is given `after`, which reads the store and
  adds a line to the result, said to Dan too. An offer still pending, or gone: his answer is
  not recorded, an `unanswered` line is written with `why: hook-cut`, and the session is told
  to start on neither version and to ask again with the same call. An answer in the store
  other than the one this dialog gave: both are named and the session builds what he then
  says. The same answer in the store: it stands, and its decisions line is written if it was
  missing. A store that cannot be read: whether the answer is recorded is not known, and the
  session is told to send the same call again. Nothing is recorded from the dialog's result at
  this point. The tests call the registered catch directly with a stand in engine; no test
  makes Claude Code cut a hook.

### What a 24 row window shows of the picker

Measured on Claude Code 2.1.334, in a real interactive session on a scripted stand-in model, in a
terminal of 80 columns by 24 rows (what Apple Terminal's Basic profile opens at), on 2026-12-02.

- The dialog's own rows are 10: a blank row, a rule, the chip, a blank row, then under the
  question a blank row, "Type something.", a rule, "Chat about this", a blank row (or the count
  of lines above) and the row of keys. That leaves 14 rows for the question and the answers.
- Each question row is drawn behind a bar, wrapped at 76 columns, and a wrapped row loses its
  indent. mod-kit's `rowsAt` counted the rows of the fixture's question as the dialog drew them.
- An answer's description cannot carry the facts: a line break in a description is drawn as a
  replacement mark and the lines run together. An answer's `preview` draws a side box 42 columns
  wide that a 24 row window clips ("3 lines hidden"), and it replaces "Type something." with
  notes. So the facts stand in the question, one to a line, and the answers have no description.
- Two versions are at least 16 lines, so the picker is 28 rows at the least and 34 at the most
  (22 question rows, the shared cap of 20 and this picker's two). It never fits 24 rows. The
  window cuts it from the top and nothing goes to the scrollback: the first 4 rows of the
  dialog and the first 0 to 6 rows of the question are above the top edge. Page Up brings the
  top into view, and the answers then leave the bottom edge. Only a picker of up to 20 question
  rows was drawn in a real window: the two more rows are counted by the same `rowsAt`, and
  were not drawn.
- What is hidden first is the line holding the two labels, then the start of the version Dan
  asked for, which is the part he knows already. The bigger version, the recommendation and the
  answers stay in view. The mod records the count on every `offered` line (`rows`, with
  `hidden` for a 24 row window).

The fixture's picker is 31 rows (19 of question, 2 answers, 10 of the dialog), so 7 are hidden:
the 4 above the question and its first 3 lines. The dialog's own count read 5, two fewer than the
rows above the edge. As drawn, the 24 rows of the window, with the bar before each question row
and the rule on row 21 left out here:

```
 1   Risk: a stale figure for up to ten minutes
 2   Removes: nothing
 3   New recurring cost: none
 4   Safety controls: none touched
 5 Bigger: Precompute the report nightly and serve it from a table.
 6   Size: 7 files, about 420 lines
 7   Risk: a failed nightly run leaves yesterday's figures
 8   Removes: the live query path; the date range filter beyond 90 days
 9   New recurring cost: one scheduled job a night
10   Safety controls: none touched
11   Ceiling, measured: the page spends 3.1 of its 3.4 seconds in the query,
12 timed over 20 loads
13   Promises: the page loads in 0.4 seconds (target 0.4 seconds, lower is
14 better)
15 Recommended: Bigger. The cache only hides the slow query, and the nightly
16 table removes it.
17
18 > 1. As asked
19   2. Bigger (Recommended)
20   3. Type something.
21 (a rule)
22   4. Chat about this
23  (up arrow) 5 more lines
24 Enter to select, up and down to navigate, Esc to cancel
```

In the same session the 13 question lines in view matched the stored fields character for
character, choosing the second answer wrote one `picked` line with both labels, and every file
landed in the folder the variable named, with none made under the session's home.

### Passes and the watcher (#4179), built 2026-12-02

The second built part: `hooks/passes.ts` (what a change is about, the pass it is made under, and
the tools that write one) and `hooks/watcher.ts` (what the guard would have held, written
down once a call has returned). It refuses no call that is not one of the mod's own tools. The
refusal at the first change is turned on by #4185, and the numbers named as test bars below are
measured and set by #4186.

- **The subject of a change** is a branch of a repository (`<main working tree>@<branch>`), one
  issue of it (`issue:<main working tree>#<number>`), or a checkout on no branch
  (`tree:<its root>`). `subjectAt` asks mod-kit's `workingTree` for the checkout, reads the
  checkout's HEAD file, and asks mod-kit's `branch` only when that root and HEAD are not the pair
  the session's state holds (key `subjects`, the newest 50 checkouts). Where the HEAD file is
  kept is asked of git once for a checkout (`git rev-parse --git-path HEAD`, which answers for a
  linked worktree too) and the file is read from there after: the mod walks no git folder
  itself, which is mod-kit's part to keep. So git is asked once for a checkout and its HEAD. A
  subject is put with those kept at the version they were read at, and a write the engine
  refuses is made again from a new read, `KEEP_TRIES` times. A merge takes what is kept as the
  branches this session read, so a caller writing what it read before it asked git would put a
  checkout another caller kept since back on the branch it had left, and the issues the newer
  branch names would keep their passes past its merge (the reads this rests on are under
  [what was measured](#what-was-measured-of-passes-and-the-watcher)). A subject no try could
  keep is read from git again at the next change. A
  detached head never asks for a branch and is keyed on its root. A path is placed by the file
  it names, each `.` and `..` followed first (`tidy`): without that a path that climbs out of
  its checkout is placed inside it, which is recorded under
  [what was measured](#what-was-measured-of-passes-and-the-watcher).
- **A pass is one stored record a subject**, under `pass:<SHA-256 of the subject>`. A pass lasts
  past its session on a branch that names an issue and is not the default one, and on an issue.
  Every other pass (the default branch, a branch naming no issue, a checkout on no branch) is
  kept under the SHA-256 of its subject and its session together, so another session's lookup
  never finds it: that is how such a pass ends with its session. Its kinds are `PASS_KINDS`. This
  part writes `claimed` and `exempt`. The others have a reader and no writer yet; each comes
  with the phase that needs it.
- **A pass names the format that wrote it** (`v`, `PASS_FORMAT`, 1) and `readPass` hands it to
  that format's reader, which takes it field by field and gives the reason where one does not
  read. A pass naming another format, or one stored under a subject it does not name, is the
  guard's own failure and no verdict.
- **The tools, main session only**, `claim` shown up front and `cover` and `exempt` loaded with
  ToolSearch ([which tools load up front](#which-tools-load-up-front-4411)):
  `claim` (an offer's id and a path) binds an offer Dan picked a version on, in this session, to
  the subject the path stands in. An offer still pending, one he closed with no pick, and one
  answered in another session bind nothing, each refused in words of its own with a
  `claim-refused` line. `cover` (an offer, up to 20 issue numbers, a path) writes one pass an
  issue, so a branch that names one of them is built under the one pick; when a write fails part
  way each issue a write was sent for is put back as it was: the pass it had before, live or
  ended, is written back over the version the cover wrote, and the key is removed only where it
  had none. A write is listed before it is sent, so one the store kept and then failed to
  answer for is read again and put back like the rest where the pass there is the cover's own;
  a pass another writer put there since is left alone. Where putting back fails too, or the
  store cannot say whether the write was kept, the failure line names the issue and says it may
  still stand under the new offer. `exempt` takes its reason before the kind of
  work, then a few words of the session's own, then the two labels from the offer's lists and
  the path. A subagent's call of any of them is refused.
- **The mod draws each line itself**, through `$.ui.log`, after the pass is kept and read back:
  "Building under your pick, the bigger version (chosen just now): <what>. For <branch> in
  <repository>, offer <id>." and "No bigger version offered: <reason> (<the session's words>).
  For <branch> in <repository>.", each ending "This session only." where the pass does not last.
  What the mod cannot know is whether the line reached the screen: `$.ui.log` gives nothing
  back, and a line a hook beneath refuses is dropped without a throw (seen in the test engine,
  which reports "$.ui.log dropped"). So the pass stands on the write, and #4185 proves the line on
  a real screen. Each line as a real session drew it is under
  [what was measured](#what-was-measured-of-passes-and-the-watcher).
- **His answer outranks a tool's, and writes are versioned.** A pass carries who it is from,
  `dan` for a claim and `tool` for an exemption. `keepPass` reads the pass with the store's
  version, refuses to put a tool's pass over a live one from Dan, writes on the condition that
  the version has not moved, tries `TRIES` times, and reads the write back. A claim replaces an
  exemption. Where a subject has a pass of its own and one through an issue it names, `passFor`
  takes a claim before an exemption.
- **The store's versioned calls are newer than the pinned type files.** Claude Code 2.1.335
  answers `$.store.get` with a version and takes `ifVersion` on `set` and `delete`; the 2.1.310
  type files `tools/check-mods.sh` checks against know neither. The calls are spelled with their
  condition in a list those types read as empty, and each answer is taken as unknown and checked,
  so the mod type checks against both and a Claude Code without the calls fails in the guard's
  own words. Refreshing the pinned files is a change for every mod and is left to one of its own.
  The guard needs Claude Code 2.1.333 or newer for its passes, its offer tool and an offer's own
  picker, the release `STORE_VERSIONS_SINCE` holds: on an older one the store gives no version
  and takes a write sent on a condition as a plain write. So `versioned` asks `$.session.version()` ahead of every read that asks the store
  for a version, which is every read through `readAt`, and throws `TooOld` on an older release,
  before the store is asked. `readied` in `hooks/offer.ts` calls `versioned` itself, ahead of the
  offer read, because the read it makes asks for no version. A read that asks for no version,
  `storedOffer` among them, goes to the store without it. `failed` says that one failure
  once a session: a line through `$.ui.log` saying this Claude Code is too old for the guard to
  judge changes, the release it is and the release the guard needs, with one `errors.jsonl` line
  and one `too-old` event. A call of any tool of the guard that meets it first is refused with
  that whole line, through `unkept`, which leaves off the advice to send the call again that the
  guard's other failures carry (#4345): a claim, cover or exempt call, a dispatch, a builder
  agent's claim, an urgent patch, a release, a result, a pairing call (to build under one or to
  have Dan asked about one), the picker of a question the guard owes, which is then not
  asked, the offer tool, which stores an offer only over the version it read and is refused with
  a `refused` event of problem `too-old`, and the offer's own picker, which is refused before Dan
  is asked and logged as `picker-refused` with why `too-old`. The design tool words no refusal of its own that an old release can cause: it reads the
  settled file through the design rounds reader and the offer through `storedOffer`, so on an old
  release it is the claim under it that refuses, in the same line. Each such call
  after the telling is refused in a few words that point back to it, and each watched write still gets its `unjudged` event, shown to nobody. The session told
  is kept by its id in `$.state` (`tooOldTold`), written at the version read, so a new session
  is told again; where that state cannot be read or written the line is said again. A release
  that cannot be read is let through to the store, and a store that then gives no version is
  the guard's own failure, said every time ("the store gave no version with what it holds").
  These are Dan's decisions, each asked by picker on 2026-12-03. Told that on an older Claude
  Code the guard said it could not judge a change after every write, he chose "Once per session
  (Recommended)". For what a claim, cover or exempt call gets after the one telling he chose "A
  short refusal each time (Recommended)", and for what is recorded he chose "One line per write,
  silent to you (Recommended)". What each release answers is recorded under
  [a Claude Code too old](#what-was-measured-on-a-claude-code-too-old-for-the-guard).
- **What ends a pass.** A merge the mod sees: after a command that merges a pull request (`gh
  pr merge`, or the merge helper as mod-kit reads it), the watcher asks gh for that pull
  request's state, branch and closing issues, with each signed in account in turn. Merged: the
  branch's pass ends and so does the pass of each issue the pull request closes and each issue
  its branch names where this session read that branch. Where the branches this session read
  cannot be read, the passes the pull request closes still end, and a `branch-issues-unread`
  line and the guard's own failure say the branch was not looked up, which a session that read
  no branch never writes. Still open: it is asked again at a later
  command, no sooner than a minute on, for a day. The session's end, for a pass that does not
  last. And days without use, which for now only writes a `pass-idle` line once a lasting pass
  has gone `PASS_IDLE_DAYS_TEST_BAR` days unused, and ends nothing until #4186 sets the number.
- **What the merge reading does not see.** A merge made anywhere but a command of this session
  (the web page, another session, a merge queue finishing more than a day later, `gh api`). A
  pull request in a repository that is not the checkout's origin, which writes `merge-unread`.
  And an issue the branch names when the pull request does not close it and this session never
  read that branch, since a branch's issues are read from a checkout that is on it. Such a pass
  stays until the idle ending is turned on.
- **A merge waited on outlives its folder (#4407, a p0 patch built 2026-12-04).** The folder a
  merge ran in can be removed before the merge is read (a worktree taken away once its branch
  merged), and no program starts in a folder that is gone. So gh is always handed `--repo` with
  the checkout's origin, and a merge found still open is kept with its pull request's number, its
  repository and the main working tree its passes are under. It is asked about from its own
  folder while `$.fs.exists` says that is there, and otherwise from `/`. An entry kept by an
  earlier build, without those, takes its repository from a `--repo` in its words or from the
  origin of the main tree of the checkout this session read at that folder; where it has no
  number, no repository or no main tree it is dropped with a `merge-unread` line
  (`why: folder-gone`). A merge that cannot be read is that merge's failure alone: a
  `merge-unread` line (`why: read-failed`) each time, the entry asked again a minute on, the
  other merges still asked, and the command's own judgment left as it was. Dan is told of it
  once a session for each pull request, in words about that merge ("could not read whether pull
  request N merged"), never as a change whose pass is not known. What the patch leaves to the
  deeper fix: the other places the guard starts a program in a folder kept from earlier (the
  owed feature's and the results feature's lookups run in a stored main tree).
- **An exemption is a bounded pass.** Under `small mechanical edit` each write is counted: the
  files, and the lines the call's own input says it changes (the lines a Write writes, the longer
  side of an Edit, nothing for a command or a change found by git status). Past 3 files or 30
  changed lines (`SMALL_EDIT_TEST_BAR`, a test bar) one `exemption-crossed` line is written and
  the change still passes. Declaring the same reason again keeps the count. Under `notes or docs
  only` a file whose name does not end md, mdx, markdown, txt, rst or adoc writes a
  `would-have-held` line with `why: not-docs`.
- **The watcher runs once the call has returned.** Its one hook hears every tool call, hands the
  call on, and after the answer is back schedules the judging with `$.clock.after(0, ...)`, so
  the call waits on nothing of the watcher's (how long after the answer a line is written is
  under [what was measured](#what-was-measured-of-passes-and-the-watcher)).
  Calls are judged one after another, in
  the order they returned, on one chain the module keeps: what the watcher keeps for a session
  (the state key `watch`) is read, changed and written back across awaits, so calls judged side
  by side would each write over what the other kept. One chain is enough because what `$.state`
  holds is one process's, as the same record shows, and a call that cannot be judged does not
  stop the ones behind it. A call refused beneath it, one of the guard's own tools, a known
  reader, and a tool whose input names no key ending in `path` are not judged. A file is judged
  when it is in a git checkout, `git check-ignore` does not ignore it, and it is neither under
  the checkout's `.claude` nor in the folder git keeps that checkout's HEAD in. The one file of
  git's own this leaves judged is the `.git` file at the root of a linked worktree, which no job
  has cause to write. A command is judged by the files mod-kit's `writes` names;
  after a command that may have changed a file the reader cannot name, the checkout is read with
  git status and the changed and new files not already judged are logged as `unseen-change`, as
  [the watcher reads what a command changed](#the-watcher-reads-what-a-command-changed-4206)
  sets out. A first change with no pass writes one
  `would-have-held` line a session for a subject, a reason and a tool. When the watcher cannot
  judge a call it writes `unjudged` and says the guard's own failure to Dan, every time, and
  refuses nothing. On a Claude Code too old for the guard's passes each call still gets its
  `unjudged` line and Dan is told once a session. Its catch is mod-kit's `watchesOnly`.
- **What the watcher does not see**, each probe recorded under
  [what was measured](#what-was-measured-of-passes-and-the-watcher). As #4179 built it, the
  watcher saw neither a script handed no argument (`bash ../change.sh` appended to a tracked
  file and nothing was logged) nor a new file a script or program makes. Both are closed by
  #4206, "Phase 12: The watcher sees every change a command makes", which lands before the
  refusal is turned on (#4185). That is Dan's decision. Asked by picker on 2026-12-02 "The
  watcher misses a script run with no file named, and a new file a script creates. When should
  those two gaps be closed?", he chose "1.2 Own issue before phase 9 (Recommended)". What is
  read now, and what is still not seen, is under
  [the watcher reads what a command changed](#the-watcher-reads-what-a-command-changed-4206).
  A tool that names a path and only reads it, and is not in the watcher's list of readers, is
  logged as a write.
- **What ends a stored offer, so the store cannot fill.** At a session start, when the store
  holds an offer or a pass and no sweep has finished in the last day, `swept` removes a pass
  `KEEP_DAYS` days after it ended, a pass that does not last that many days after its last use,
  and then an offer last touched longer ago than that which no remaining pass names and under
  which no subject that still has a pass was claimed, with what is kept of the jobs claimed
  under it (#4500). The number of days is spelled in `KEEP_DAYS` and nowhere else. The day's marker is written once the store
  has been gone through, so a sweep that fails part way runs again at the next start. Nothing is
  lost with the stored copy: `decisions.jsonl` keeps every offer whole. Each sweep writes a
  `swept` line with what it removed, what it kept, the bytes kept and the days it keeps.
  The sizes are recorded under
  [what was measured](#what-was-measured-of-passes-and-the-watcher): a stored
  offer of two versions, answered, is 1,136 bytes with its key; a claimed pass is about 360
  bytes with a short path and about 450 with a real one; a small edit exemption that crossed its
  bar is 680. With `KEEP_DAYS` as built, at 40 offers a day the store levels off at 0.9 to 1.7
  MB, and at 20 a day at half that, against the 4 MiB Claude Code allows. What still grows is a
  lasting pass whose merge the
  mod never saw, with the offer it names, 1.5 to 2.9 KB together: the room left holds about 860
  to 2,190 of them, which at 5 a day is 6 to 14 months (5 a day is a guess; no rate is
  measured). Those sizes were measured before the guard kept the jobs claimed under each offer
  (#4500). Each claim now also stores a job: about 195 bytes with a short path, about 315 with
  a real one and about 385 once it is marked written over, with 40 bytes more for each offer's
  record. These four are worked out from the stored shape and were not measured in a run. With
  one claim an offer they put the level at about 1.1 to 2.1 MB, and a lasting pass left behind
  at 1.8 to 3.3 KB with its offer and its job, so the room left holds about 630 to 1,720 of
  them, which at 5 a day is 4 to 11 months. Once the store holds more than 3 MiB the sweep says
  so to Dan in a line.
  The keep time is Dan's decision. Asked by picker on 2026-12-02 "How long should the bigger is
  better guard keep a stored offer or pass in its working store after its last use?", he chose
  "1.1 14 days (Recommended)", which is the value `KEEP_DAYS` holds.

### What was measured of passes and the watcher

Measured on Claude Code 2.1.335. The sessions were real ones on a scripted stand-in model, with a
home folder and a repository made for the run and copies of the mods loaded from a folder. The
ones with a screen were in a terminal of 80 columns by 24 rows; the rest were headless. The
sizes come from the mod's own test engine.

- **A first change with no pass.** A Write on a branch with no pass wrote one `would-have-held`
  line (`why: no-pass`, `tool: Write`), 56 ms after the call returned in one session and 94 ms
  in another. Four Writes sent in one message to four files of one branch wrote one line, for
  the first file, in each of four sessions, 113 to 152 ms after that call returned with the
  load average between 12 and 16.
- **The lines the mod draws.** After a pick and a `claim` the screen showed "bigger-is-better:
  Building under your pick, the bigger version (chosen just now): Precompute the report nightly
  and serve it from a table. For 15-final-run in repo3, offer toolu_efe465e347a9438588fa." and
  `decisions.jsonl` got one `claimed` line. After an `exempt` it showed "bigger-is-better: No
  bigger version offered: small mechanical edit (fixing one typo in the app text). For fix-two
  in repo3. This session only." and `decisions.jsonl` got one `exempt` line.
- **Under a pass.** After the claim an Edit and a Bash redirect to the same branch wrote no
  line, and a Write on another branch in the same session wrote one. Under the exemption an
  Edit wrote no line. A claim made in one session was found by the next on the same branch.
- **A path that climbs out of its checkout.** A Write to `<checkout>/../outside.txt` was placed
  in the checkout it climbs out of, git refused `check-ignore` for it, and the watcher wrote
  `unjudged`. With `tidy` the same write logs nothing and adds no error.
- **What the watcher did not see.** `bash ../change.sh`, a script handed no argument that
  appended to a tracked file, and `bash ../newfile.sh`, a script that made a new file: no line
  for either. Each writes a line since #4206, as
  [the later record](#what-was-measured-of-the-watchers-reading) shows.
- **What `$.state` holds is one process's.** A probe mod read one state key with its version
  and wrote a mark at each hook. In one process a later hook read the mark an earlier one
  wrote. A second session read nothing, at version 0. The first session resumed in a new
  process read nothing, at version 0. With two processes on one session at once, the second
  read nothing and wrote twice while the first waited, and the first then read its own mark at
  its own version. A `set` naming a version that had moved answered `isSet: false`.
- **A read after another's write.** In the mod's test engine, one of the guard's tools whose
  first read of `subjects` was answered late read that same version twice more after the
  watcher had written a newer one, and the watcher, in a timer's dispatch, read a tool's newer
  write at its next read. `tests/test-state-snapshot.sh` holds the second on the real engine
  and runs no tool of a mod, so what a tool reads there after another's write is not on record.
  A write at the version read is refused in either case.
- **Sizes in the store.** A stored offer of two versions, answered, with its key: 1,136 bytes.
  A claimed pass with its key and a short path: 359 to 367 bytes. A small edit exemption that
  crossed its bar, with its key: 680 bytes.
- **Two hooks on the claim tool.** In the mod's test engine, with the agents part listed after
  passes in `hooks/register.ts`, every builder's claim was answered by passes, and the test "R7:
  a builder in a fresh worktree whose branch names no issue claims under a dispatch record and
  is passed" in `tests/agents.test.ts` fails.

### Agents build under a dispatch (#4180), built 2026-12-03

A dispatched agent cannot ask Dan which of two versions to build. His decision of 2026-12-02 for
that case is "Agents propose, you pick" (the `bigger-is-better` skill, "When the picker cannot
come first"). This part lets a builder get a pass only under a record the main session wrote from
his answer, and tells a builder with none to hand both versions back. It is `hooks/agents.ts` and
`tests/agents.test.ts`. It refuses nothing but its own two tools: #4185 turns the refusal of a
change on, and #4182 adds the hold on a merge that grew past the version picked.

- **The dispatch.** `mcp__bigger-is-better__dispatch` takes the issue a builder will work on, a
  path in that issue's repository, and either an offer Dan picked a version on or an exemption
  with its reason (since #4331 one of five routes, ["Every route a builder starts
  under"](#every-route-a-builder-starts-under-4331-built-2026-12-04) below). The main session
  alone may call it. It keeps one record for an issue, under
  the store key `dispatch:` and a digest of the issue's subject, the same subject a cover pass is
  kept for. A record names the session that wrote it and the format it was written under, and is
  read back by that format's reader, field by field. The mod draws the line Dan sees and writes
  a `dispatched` line to `decisions.jsonl`.
- **The builder's claim.** A builder's worktree is on a branch that names no issue, so nothing on
  the branch says what it is built under. Its first call is the claim tool with `issue` in place
  of `offer`. Where a dispatch for that issue is on record from the builder's own main session,
  the claim writes the pass the dispatch allows for the branch the path is on: one from Dan's
  answer under an offer, with the offer read again from the store at the claim, or an exemption
  with its counts. The pass names the agent. With no record, a record another session wrote, or
  an offer the store no longer holds an answer for, the claim is refused with the words
  `HAND_BACK` holds, and a `claim-refused` line says which. The orchestrate skill's
  `agent-rules.md` tells a builder to make the claim before its first change and to build
  nothing when it is refused.
- **A subagent makes a pass no other way.** A subagent's dispatch, its claim of an offer, its
  cover and its exemption are each refused. The claim with `issue` is the one call of a subagent
  that writes a pass, and it writes only what the main session's record allows.
- **Whose dispatch counts.** A record passes only agents of the session that wrote it. A
  subagent's session id is its parent's ("A mod's session id is the one Bash calls carry
  (#1575)" above), so the builder's claim compares the two directly. An offer Dan answered in
  another session is dispatched only where the issue already carries a live cover pass naming
  that offer, or was covered under it before another offer claimed the issue (#4500), so a
  milestone's later phases are dispatched under the one pick in any session.
  Every other offer is held to the rule a claim holds it to: answered in this session, with a
  version picked.
- **His answer outranks a tool here too.** An exemption is never dispatched over a record this
  session wrote under his pick, nor for an issue his pick covers, and a builder's claim under an
  exemption never replaces a pass from his answer on its branch. A dispatch under his pick
  replaces one under an exemption. Every write of a record is on the store's version and is read
  back.
- **A reviewer's branch.** The orchestrate skill puts a reviewer's worktree on a branch of one
  shape. That shape is the constant `REVIEWER_BRANCH_SHAPE` in `hooks/agents.ts`, and the test of
  a branch is built from it, so there is one spelling. The watcher judges no change on such a
  branch and writes one `not-judged` line for each in a session. The orchestrate skill's suite
  reads the constant and fails when the brief spells a reviewer's branch another way.
- **Two hooks on the claim tool.** The claim tool has the hook `hooks/passes.ts` registers and
  one `hooks/agents.ts` registers, which answers a subagent's claim that names no offer and hands
  every other call on. Of two hooks on one tool the engine asks the one registered first, so
  `hooks/register.ts` lists this part ahead of passes, as
  [what was measured](#what-was-measured-of-passes-and-the-watcher) shows.
- **What ends a record.** At a session start, where no clearing out of them has finished in the
  last day, `sweptDispatches` removes a record `KEEP_DAYS` days after it was written, and writes
  a `dispatches-swept` line with what it removed, kept and could not read. A record is of use
  only to the session that wrote it, and `decisions.jsonl` keeps every dispatch. Reusing
  `KEEP_DAYS` is this part's choice. Dan's answer of 2026-12-02 quoted above was about offers and
  passes, and was not asked about these records.
- **What this part does not see or stop.** A reviewer's branch is named by whoever makes the
  branch, so any agent that puts its worktree on a branch of that shape is not judged; the
  `not-judged` lines are the count of them. With nobody at the prompt there is no answer to
  dispatch under, so a builder sent then makes no claim and its changes are logged with no pass,
  until #4181 gives those sessions a release and #4331 a dispatch under it. The dispatch names
  an issue, so a job with no issue has nothing to be recorded under. A builder that never claims is not stopped: its first
  change is logged `would-have-held` with its agent id, by the watcher. The bytes the `swept`
  line reports do not count dispatch records.
- **Seen in a real session, Claude Code 2.1.335, with a stand in for the model.** A subagent's
  call reached both tools with its agent id. A builder's claim with no dispatch was refused and
  told to hand back, and its write was logged `would-have-held`. After the main session's
  dispatch the same claim was passed, the line was drawn, and its write wrote no line. So a
  subagent's session id was its parent's there, and the hook this part registers on the claim
  tool was asked ahead of the one passes registers, as in the test engine. A subagent's
  dispatch, exemption and cover were refused. Two writes on a reviewer's branch wrote one
  `not-judged` line. The record of that session, every line it wrote, is
  `payload/mods/bigger-is-better/tests/live-run-4180.txt`. Not run in a real session: the
  clearing out of old records, which needs a clock `KEEP_DAYS` days on, and a dispatch another
  session recorded. Both are in `tests/agents.test.ts` only.

### Every route a builder starts under (#4331), built 2026-12-04

Dan's pick of 2026-12-04, "Bigger: every route (Recommended)": the dispatch tool takes every way
a builder can start, and a builder refused is told which fits. His answer to the open question,
"1.1 Only while you are away (Recommended)", governs the release route, and "1.1 Yes, the patch
only (Recommended)" the urgent one. It is `hooks/agents.ts`, `hooks/handed.ts` and
`tests/agents.test.ts`, with two read only additions to `hooks/owed.ts` (`absence` exported,
`releasesOf`) and the readers in `hooks/owed.ts` and `hooks/results.ts` named below.

- **The routes.** `DISPATCH_ROUTES` lists each field the dispatch tool takes, the kind of pass a
  claim under it writes, and when it fits; a dispatch names exactly one.
  - `offer`: an offer Dan picked a version on, as before. The claim writes a `claimed` pass.
  - `released`: an offer this session made and released with the release tool. It is dispatched
    and claimed only while `absence` in `hooks/owed.ts`, the release tool's own test, says he is
    away, and only while no question a release of the offer kept carries an answer: answering
    writes the question, never the offer, which stays pending, so the guard reads every release
    question of the offer, and releasing it again after his answer does not reopen the route. Once he is
    back nothing is dispatched under the release, and a dispatch made while he was away passes no
    builder. The claim writes a `released` pass for the version he asked for.
  - `urgent`: a patch the urgent tool declared, named by its question. The claim writes the
    urgent tool's own pass, an exemption whose reason is `urgent patch`, and is refused once the
    question has come due, been answered or is gone. One patch is dispatched for one issue, and
    the question itself holds which (Dan, 2026-12-04, "On the urgent question (Recommended)"):
    the first dispatch under it writes its issue onto the question (`urgentTied`), a later one
    for another issue is refused, and one for the same issue passes. The tie is written only once
    the dispatch record is kept, and read again for that write: where another dispatch tied the
    question first, or the patch was settled, meanwhile, the record just kept is taken back
    (`dispatchTakenBack`: what it replaced is written back, only while the store still holds it)
    and the dispatch refused, so a refused dispatch never ties a question. A claim under an urgent
    dispatch whose question is not tied to that issue is refused, which covers a record a failed
    take back left; that failure's line says what a claim under the record meets in each case
    (refused for a settled patch, another issue, or no tie; passing where the tie may have landed
    before the failure) and names the dispatch it replaced, which was not written back. The
    refusal for another issue names the tied issue and its repository, and
    the way out: a patch declared again from the same checkout keeps a new question beside one a
    dispatch has tied (`takeUrgent` reuses only an untied one whose format can take a tie, and
    reads the tie again inside its versioned write, so a dispatch tying it meanwhile keeps its
    words), and that question is dispatched
    for the other issue. Other dispatch records, readable or not, play no part. A question whose
    record does not read, or whose format cannot hold the tie, refuses the urgent dispatch as the
    guard's own failure, naming that question, and says to declare the patch again, since sending
    the same dispatch changes nothing (`QuestionUnread`, `QuestionUnwritable`). The dispatch's result says the
    deeper fix comes due once the guard sees the declaring checkout merge, or the agent's branch
    merge while the pass its claim kept there stands, and that a merge of that branch after it is
    claimed again makes nothing due, so the patch stays listed as waiting until Dan settles it.
  - `pairing`: a pairing `pairings.json` lists. The dispatch and the claim each read the
    committed file, so a pairing it does not list, or one taken out of it after the dispatch,
    passes no builder, in the pairing tool's own words, and a file that cannot be read passes
    none and says it is the guard's own failure. A pairing never takes the place of Dan's pick,
    over a dispatch under it, for an issue it covers or on a branch built under it.
  - `exempt`: a small mechanical edit or notes only, as before.
- **The stored format.** A dispatch is written as format 2 and read by `readDispatch2`.
  Format 1's reader is unchanged, so a dispatch written before this reads and passes its builder.
  An urgent question tied to its issue is rewritten under question format 5
  (`DISPATCHED_FORMAT`, read by `readOwed5`): format 1's urgent question, with or without format
  3's `remoteless`, and `dispatched`, the issue, its subject and when. Being marked as having no
  remote, and GitHub answering again, keep it under format 5, the one format holding the tie:
  those two rewrites keep the format the question has, and only `urgentTied` sets format 5.
  The readers of formats 1 to 4 are unchanged, so a question stored under any of them still
  reads, and an urgent one declared before this is tied by the first dispatch under it after.
  Format 4's reader drops `dispatched` and format 5's drops `parts` and `called`, so no format
  carries both. Every rewrite of a stored question goes through `changedOwed`, which now refuses
  (throws) a change that would not read back whole under the format it names (`fieldsDropped`),
  rather than write it: a format 4 urgent question is never tied, never marked as having no
  remote, and a format 5 one is never rewritten under format 4. Nothing writes format 4 yet; the
  part of #4375 that writes urgent questions under it needs a format that carries both first.
- **A kind of pass with no route.** `unrouted` returns each kind in `PASS_KINDS` that no route
  writes and `NEEDS_NO_ROUTE` does not name, and a test fails when it returns any. The one kind
  named is `predates-guard`: it is seeded for a job already under way when the guard began, never
  written for an agent that starts now.
- **What a refused builder is told.** `ROUTES_TOLD`, built from `DISPATCH_ROUTES`, is added to a
  refusal that finds no dispatch to build under (none, another session's, or one whose offer,
  release or patch is gone), so the builder's report can name the route its job fits. A builder
  refused under a release is also told what the guard read, so a scope modes that could not
  answer is never reported as Dan being back.
- **The record beside an agent's pass.** A pass has no field for the release or urgent patch it
  is built under, so a claim under either keeps a `Handed` record (`hooks/handed.ts`, format 1,
  under `handed:` and a digest of the branch's subject) before the pass, at the pass's own time,
  and refuses the claim where it cannot. A record matches only the pass written at its time, so
  a later claim on the same branch makes neither judgment below. An urgent patch's question comes
  due when the agent's branch merges: when the guard sees the merge end that pass (`passDue`), or
  when gh lists the branch's pull request as merged since the patch was declared (`sought`). A
  released job an agent built is sized at its merge against the version asked for, as the main
  session's own release is (`standing` in `hooks/results.ts`). A record that does not read
  leaves out only its own job, which is released and so never held, and is said as the guard's
  own failure at each merge command while it does not read, in one line per command that says
  so; every other job is still judged, so no merge hold is lost to it. Looking for the records of
  an urgent patch, one that does not read is passed over and said as the guard's own failure,
  since if it is one of that patch's its branch's merge makes nothing due. It stays in the store
  and every waiting urgent patch meets it at every start and turn end, so each such record is
  said once a session, in one line of its own, by whichever patch meets it first (the session's
  `handedUnreadTold` state); a new session says it again once. Where that state cannot be read
  or kept, it is said again rather than left unsaid.
- **What ends a record.** `sweptDispatches` clears the records beside a pass with the dispatch
  records: one is removed once it is `KEEP_DAYS` days old and its pass is gone, replaced or
  ended, and kept at any age while its pass stands. One that does not read is counted in the
  `dispatches-swept` line and stays.
- **The review** counts a release and a dispatched agent's claim under it as one release, and an
  urgent patch handed to an agent as one patch.
- **What this part does not see or stop.** An urgent question already dispatched by a version
  before this one is tied only by its first dispatch after it. A patch declared again from the
  same checkout after its question was tied, to change its words, keeps a new question rather
  than rewording the tied one, and the new one comes due only when the declaring checkout's own
  patch merges, or once Dan settles it. gh is asked about an agent's branch only where the checkout
  that declared the patch is on a branch, since `sought` asks nothing for a patch on none. A
  question comes due only at a start or a turn end, so in the turn the agent's branch merges a
  second urgent dispatch for the same issue still passes. A record is kept by subject, so a claim
  whose pass fails to be kept after the record was written, or another session's claim on the
  same branch name, leaves the standing pass with no matching record, and its merge makes neither
  judgment. gh's merged pull request for an agent's branch is compared with the time the patch was
  declared, not the claim's, so an older pull request of the same branch name merged in between
  can make the question due early. The orchestrate skill's dispatch step names only `offer`. The routes have been driven only through
  the mod's test kit, never by a real main session and builder.

### A settled design binds its pick (#4183), built 2026-12-03

A visual design that goes through design rounds was about to be asked how far to go twice: once
by the rounds and once, before its first change, by this guard. This part makes that one question
with one answer, and makes the answer reach the branch as a pass.

- **The how far to go round is the job's offer.** The design rounds skill gives every design one
  round whose single variable is how far to go, the expected direction beside an ambitious one
  (`payload/skills/design-rounds/SKILL.md`, "One round is how far to go"). The round's question is
  made with the offer tool, the expected direction as the version asked for and the ambitious one
  as the bigger version, so Dan's answer is recorded where every other answer to an offer is: by
  the offer's own hook on the dialog. Nothing else reads his answer out of a dialog, and a record
  of it that a session writes is checked against that one, never believed.
- **The settled design records it, and old ones still read.** `settled.json` takes an optional
  `"howFar"`: `{"offer": "<id>", "chose": "expected"}` or `"ambitious"`, or `{"none": "<reason>"}`
  for a design that had no such round. `make-settled.py` writes it as one sentence above the
  decisions and one JSON block, `how-far`, both inside the seal, and `design_file.py --how-far`
  prints the block of a sealed file as one line. The field follows the rule every later field of
  that record has followed: left out, the page is byte for byte what it was, so a design settled
  before the round existed still seals, maps and scores; present and unreadable, it is refused.
  `chose` is two words of the skill's own, not the offer's `asked` and `bigger`, because the page
  is read by Dan, and the mapping between the two lives in one place, `PICK_OF` in
  `hooks/design.ts`.
- **A tool binds it, since a script cannot.** `make-settled.py` is a script, and the engine alone
  answers `$.store`: the only way from a script to a pass would be to write the store's file
  around the mod, a second writer of passes with none of a claim's checks. So the pass is written
  in the session, by `mcp__bigger-is-better__design`, called once `make-settled.py` has written
  the file and before it is copied into the repository, which is the job's first change.
- **What the tool does, in order.** It refuses a subagent and an input that is not two absolute
  paths, before reading anything. It runs the installed skill's reader on the file through
  `/bin/sh`, which answers 3 for a path holding no file, an exit the reader never gives. It
  refuses a file that is not sealed, one with no record, a record that does not read, and a
  record that is a reason there was no round, each with a reason of its own in `events.jsonl`
  (`design-refused`). It reads the stored offer and refuses, as `disagrees`, a record that says
  one direction where the offer holds the other, or that names an offer of no bigger version.
  Then it calls `claimFor` in `hooks/passes.ts`, which is the claim tool's own code: the pass is
  a `claimed` pass from Dan, the line he is shown is the claim's line, and an offer still
  waiting, closed with no pick or answered in another session is refused in the claim's words.
  Last it writes a `design-settled` line to `decisions.jsonl` naming the offer, the direction and
  the file. A reader that exits any other way, prints more than can be read whole or cannot be
  found is the mod's own failure, kept and said to Dan, and binds nothing.
- **No format changed.** The pass is format 1's `claimed` pass and the offer is the stored offer
  as it is, so no offer format module changed for it and nothing was added to the frozen suite's
  list. `hooks/design.ts` takes `OFFER_ID`, `isFields` and the type `StoredPick` from the current
  offer format's module, as `hooks/passes.ts` does, and moves with step 3 of "How a later part
  is added" below.
- **The warning.** `make-settled.py` warns on stderr, and still writes, when a spec gives no
  `"howFar"`. It is a warning because the guard refuses nothing yet; #4185 turns the first change
  with no pass into a refusal, and that is what a design with no record then meets.
- **The two sides are held to each other by a suite of their own.** The mod's tests answer for the
  reader with a fake, and the skill's tests never load the mod, so
  `tests/test-bigger-is-better-design-rounds.sh` writes real settled designs with `make-settled.py`
  and reads them with `recordIn` from `hooks/design.ts` on a real shell: the line the real reader
  prints is the line `tests/fixtures.ts` holds, byte for byte, the reader's two refusals start
  with the words the mod keys on, and an offer id is one pattern in both.
- **Seen on the real engine.** One interactive session with a scratch home and a stand in model
  registered the tool, bound a pick read from a design `make-settled.py` sealed, drew the claim's
  line, and passed the first change: `tests/live-run-4183.txt`. No refusal was run there.

What this part does not do:

- It does not bind anything by itself. The skill tells the session to call the tool, and a session
  that does not is caught where every job with no pass is: logged as `would-have-held` now, and
  refused once #4185 lands.
- It cannot tell that the two versions of the offer were the two tabs on screen. The offer's
  fields are what Dan read in the picker; what the switcher drew is the skill's to get right.
- `make-switcher.py` and its spec are unchanged, so nothing marks a switcher as the how far to go
  round and nothing refuses a design whose rounds never held one, beyond the warning above.
- It asks for no `visual design` label on the offer: a new screen is offered as a new feature, and
  its design is settled in the same rounds.
- It does not hook the design round guard's `designRound.answered` noun to bind automatically
  when a design is settled. That noun carries the closing question and Dan's answer to it, and
  no file or checkout, so it could not name the pass's subject; hooking it would also make this
  mod depend on that one being loaded first.

### Urgent patches and work while Dan is away (#4181), built 2026-12-03

`hooks/owed.ts` and `tests/owed.test.ts`. Two tools pass a job with no pick of Dan's, and each
leaves a question the guard owes him. The question is the guard's: it words it, says when it is
due, and records only his own choice.

- **The question is stored first.** A record under `owed:<id>` (`Owed`, format 1, read field by
  field by `readOwed`, by the reader of the format it names) is written over an empty key and
  read back before any pass is written.
  Where it cannot be kept the tool refuses and no pass is made. Where the pass then cannot be
  kept, or a pass from Dan's own answer stands for the subject, the question is taken back. The
  `owed` line goes into `decisions.jsonl` before the pass's own line.
- **`mcp__bigger-is-better__urgent`** takes `broken` and `path`, for the main session only.
  `broken` is one line of at least four words and at most 160 characters. The
  pass is an exemption whose reason is `urgent patch`, a reason only this tool writes: the exempt
  tool's schema does not offer it, and format 1's reader of a pass takes it, which unreads
  nothing already stored. A branch already under Dan's pick is refused. Declared again for the
  same subject in the same session, the one question is kept with the newer words.
- **When the deeper fix comes due.** Never on the session's word. The question is due once the
  subject's pass has ended as merged at or after the patch was declared (the watcher saw the
  merge command and asked gh, "Passes and the watcher" above), or gh lists a pull request of the
  branch as merged since the patch was declared, or lists one open that is it live's newest card
  in this session calls live. A branch an agent built the patch on counts the same way, by its
  own pass ended as merged or its own pull request merged ("Every route a builder starts under"
  above). gh is asked at a session start in that repository and, off the
  turn end's own path, no more than once in ten minutes for a question and three questions at a
  time; a start that asked counts toward the ten minutes. A patch the main session made on no
  branch never comes due by itself: it is listed as waiting at every start, and the session can
  still ask its question so Dan can settle it.
- **A checkout with no GitHub remote is said once.** A failure to ask gh is placed before it is
  said. It is permanent where gh's own first words say the checkout has no remote it can ask
  about ("no git remotes found", or "none of the git remotes configured for this repository
  point to a known GitHub host"), or where git lists no remote for the checkout. Dan is then
  shown one line for that question, and the question is rewritten under format 3, which is
  format 1's urgent question with `remoteless`: when the line was shown and which of the two
  causes it named. An `owed-remoteless` event follows. The line is shown before the question is
  rewritten, so no question is marked for a line that was not shown; a rewrite the store does
  not keep is the guard's own failure, said, and the line is said again the next time. From
  then on the same failure says nothing for that question, in any session, and each start
  lists the patch on a line of its own as one GitHub cannot be asked about, whose deeper fix
  comes due only from a merge the guard sees itself (the declaring checkout's, or the branch an
  agent built the patch on), with how to settle it. gh is still asked on the same schedule: once it answers, the question goes back
  to format 1 and waits on a merge like any other (`owed-remote-found`). Every other failure
  is said as the guard's own failure each time it happens: a time out, a rate limit, words of
  gh's the guard does not know, remotes git could not list, and gh not signed in where the
  checkout has a remote. gh not signed in is not counted as permanent. gh answers it with exit
  4 and the same words whatever the checkout's remotes are, so it says nothing about the
  checkout, and one login ends it; where git lists no remote, the missing remote is the cause
  whether gh is signed in or not. What gh and git answer in each case is recorded in
  `payload/mods/bigger-is-better/tests/measured-4181-remotes.txt`. Format 2 is left unused
  here: #4182 stores another kind of question under it. Dan's choice, 2026-12-03: "Keep all
  but (e): say it once (Recommended)", quoted in the pull request for #4181.
- **`mcp__bigger-is-better__release`** takes `offer` and `path`. It passes only where nobody can
  answer, and reads that itself, in this order: the session start's interactive flag as
  `hooks/records.ts` kept it (headless), then `scopeModes.isAsleep()`, then
  `scopeModes.isAway()`. Scope modes not loaded reads as home and awake, and so does a scope
  modes that throws, which also writes a `scope-unread` event. The offer must be this
  session's, stored, and neither answered nor closed. The pass has kind `released` and carries
  the offer's two labels; the `released` line names which reading said nobody could answer. A
  release is never a pick: the stored offer stays pending, `claim` still refuses it, and the
  question copies the offer's words so it outlives the stored offer's sweep.
- **Who set the mode cannot be read from here.** The noun hands back a boolean and nothing about
  who wrote the place. Scope modes itself takes the place only from a prompt that mod-kit's
  `isDans` reads as Dan's (`payload/mods/scope-modes/`), so that rule is scope modes' to keep and
  phase 9 (#4185) tests whether a session can get past it. The `released` line keeps what was
  read (`absent`, `read`), so a release made under a mode a session set would be on record.
- **The list at a session start.** `listed` runs under the sweep. It removes an answered question
  `KEEP_DAYS` days after its answer and never an unanswered one. In an interactive session, awake
  and home, it says to Dan what is due in this repository, what is still waiting on a merge,
  and what has no GitHub remote.
  Asleep, each due question goes to the morning report once (`scopeModes.sleepNote`). Away or
  headless it says nothing and the next start says it. A record that does not read is the
  guard's own failure, said, with the others still listed.
- **The turn end hold.** A `classic.Stop` hook holds for a due question made by this session or
  standing in its repository, only where the start said somebody is at the prompt and scope
  modes says neither asleep nor away. It holds once for a question in a chain of turn ends
  (`stop_hook_active`), and again in the next chain while the question is unanswered. A hold
  from a hook beneath is kept and the guard's is added under it. The hook is this mod's one hook
  on the turn's end, so a later feature that needs that event shares it. Claude Code's security
  default sends `classic.Stop` past user tier mods, so the hold runs only while the managed
  settings file is in place (`tools/sec-default-bypassed-hooks.tsv` is the list of such hooks).
  Without it the list at each start still stands and no turn end is held. The hook's line on
  that list is Dan's choice ("3.2 Approve the line", 2026-12-03, quoted in the pull request for
  #4181). The hook's own block reads the sleep predicate (`scopeModes.isAsleep`) and hands that
  reading to the code that decides the hold, so `tests/test-sleep-silence.sh` finds the hook
  among the routes that consult it. Asleep, a due question is noted for the morning report and
  nothing is held, and `tests/owed.test.ts` holds that on the reading of asleep alone, with a
  scope modes that cannot say whether Dan is away.
- **The question's picker.** Asked under `bigger-is-better-owed:<id>`, a source mod-kit's
  `biggerOffer` does not read as an offer's, so picker manners and ask before saving treat it as
  any other picker. The hook passes every other picker on untouched. Under its own source it
  refuses a subagent, answers filled in, more than one question and any wording but its own,
  handing back the exact input; an id that names no open question is refused with each question
  that waits in this repository and its call. Only a label Dan chose in the dialog is recorded:
  words he typed, an empty answer and a dialog that closed by itself record nothing, and the
  question is still owed. His answer is written on the store's version and read back, then
  logged as `owed-answered` with `chose` one of `patch`, `deeper`, `keep`, `bigger` or
  `look-again`, and since #4403 `asked` where nothing was built. "Start the deeper fix" and
  "Build the bigger version too" (until #4403 "Build the deeper fix" and "Build the bigger one
  next") are each a new job that gets an offer of its own; neither is counted as a pick of a
  version.
- **Volume.** A question is written for each urgent patch and each release, so a handful a week
  is expected; no rate is measured and no cap is built. An unanswered question is kept until
  Dan answers it. `swept`'s count of the store's bytes does not include `owed:` records.
- **Engine calls the pinned types do not know**, each reached by a cast:
  `$.scopeModes.isAsleep`, `isAway` and `sleepNote`, `$.isItLive.verdict`, and
  `stop_hook_active` on the `classic.Stop` event. Run on Claude Code 2.1.335 with only mod-kit
  and this mod loaded: both nouns missing read as home, awake and not live, the turn end was
  held once in a chain of two ends, and a headless start released. The nouns' answers with scope
  modes and is it live loaded were run only against the tests' stand ins. The pull request for
  #4181 holds the run. The store's versioned calls are phase three's, reached through
  `storeRead`, `storeWrite` and `storeRemove` in `hooks/passes.ts`.

### Results and the merge hold (#4182), built 2026-12-03

`hooks/results.ts` and `tests/results.test.ts`. A job built under Dan's pick of a bigger version
puts what it came to on record beside what that version promised, and a merge the session runs
for such a job is held until it has. What ran in real sessions is under
[what was measured](#what-was-measured-of-results-and-the-merge-hold).

- **`mcp__bigger-is-better__result`** takes `offer`, `path`, `label` (measured, estimated or
  after-ship), `basis`, and `measured` with a `number` (required where the promise has one) or
  `parts` (for a promise in words), or with after-ship the `date` it can be measured and no
  measurement. Only the main session calls it, and only for an offer a
  job was claimed under as a bigger pick in the repository `path` is in, whatever claimed its
  branch since ("The jobs claimed under each offer" below). The promise is read
  from the stored offer, never from the call. Where the promise has a number the mod works out
  the verdict, `met` or `short`, by the promise's direction, and with after-ship it is
  `pending`. Since #4552 a result that leaves the number out is refused, and a promise in words
  is judged from the `parts` the call carries ("A promise in words, judged from its parts"
  below); before then both were stored `unjudged`. Dan is shown one line for every
  result. The `result` line in `decisions.jsonl` carries the two labels (R11).
- **A result is stored under `result:<offer>`**, one an offer, as format 1 (`Result`), and read
  back field by field by the reader of the format it names. It holds its own copy of the
  promise, so it reads after the stored offer is swept. A new result for the same offer replaces
  the old one over the version it was read at, and takes back the old one's open question.
- **A short result and one not judged are questions the guard owes Dan.** They are kept, listed,
  held for at the turn's end, asked and answered by `hooks/owed.ts`, due from the moment they
  are made. Since #4375 they are built from parts and stored as format 4, a result not judged
  in two steps, and their answers are worded as "The four result pickers, asked from parts"
  below gives them; one stored whole under format 2 (`worded`) before then is converted in
  place. The ids recorded are unchanged: before the job ships `ship`, `keep-going` and
  `fall-back`, once it has shipped `keep`, `keep-going` and `roll-back`, and `met` for a result
  Dan judged met. What Dan chose is copied from the question onto the result, which outlasts it.
- **Rolling back is a new job with an offer of its own.** That is Dan's decision. Asked by
  picker on 2026-12-03 about a result measured after shipping that falls short of what the
  picked version promised, he chose "Roll it back opens its own job (Recommended)", whose
  description read "The same three answers, but Roll it back starts a job of its own with its
  own two version offer, because reverting a shipped change is itself a change with a size and
  a risk. One more picker for you when you choose to roll back." So "Roll it back" is recorded
  as `roll-back`, on the question and then on the result, and the session is told the rollback
  is a new job: it works out what rolling back takes, makes the offer and asks him, before the
  job's first change, and is told that nothing is rolled back on this answer. "Close the gap,
  two versions first" on a shipped result, "Start the deeper fix" and "Build the bigger version
  too" say the same in one phrase, `OFFER_FIRST` in `hooks/owed.ts`. The answer writes no pass
  and is no pick of a version, so a change made for the rollback is judged as any other job's is.
- **Whether a job has shipped** is the guard's own reading: its pass ended as merged, a session
  start wrote it down as merged with no result, an earlier result for it was already marked
  shipped, or it was due after shipping and its day has come.
- **The merge hold is a hook on Bash, and it holds from the day it ships.** A command with no
  "merge" in it is passed on at once. For any other the guard reads its own store first: with no
  live pass that names an offer, nothing more is read. Then each command mod-kit reads as
  merging a pull request (`mergeOf` in `hooks/watcher.ts`, the mod's one reader of that) is
  judged in the folder it runs in. GitHub is asked only where that folder's repository has a
  live pass under a bigger pick: one `gh pr view` for the state, the branch, the issues it
  closes, the three counts and the files, bounded at 7 seconds for every account gh is asked as
  together, inside the 10 seconds a hook on a call has. The merge is held where the pull request
  is open, is the work of that job (its branch, an issue it closes, or an issue its branch names
  where this session read that branch), and one of these stands: no result is recorded; the
  result is short or not judged and Dan has not answered, at either of its two steps; the guard
  could not read or word the question such a result waits on; he chose to keep building and no
  new result is recorded; the pull request deletes a file whose exact path the picked version
  did not list among the files it deletes and he has not answered, or chose to put them back;
  the guard could not keep, read or word the question about such a file (#4402).
  A result due after shipping, a met one, and one he answered by shipping it as it is, shipping
  what he asked for or judging it met hold nothing. Since #4500 the same is asked of every
  bigger pick the branch was claimed under before the one its pass names, except the deleted
  files ("The jobs claimed under each offer" below).
- **A held merge** is refused before it runs, with every reason and, where a question waits,
  the exact call that asks it. mod-kit's blocked card is drawn under the held call's id, with
  the first reason in Dan's words.
- **The removal check.** A deleted file is one gh lists with `changeType` DELETED; a renamed
  file is not one. It counts as listed only where the picked version's `removesPaths` holds its
  path, whole and to the character (#4334): a file of the same name in another folder, a path
  in another case and a sentence under `removes` that names the file each list nothing. A name
  is not looked for inside a sentence, since an entry reading "drop the old data.ts loader"
  holds the name of any `a.ts`. An offer stored under format 1 holds no list of paths, and under
  one every deleted file is asked about, in words that say the version was offered before an
  offer listed files by path (Dan, by picker on 2026-12-04, recorded on #4334: "Ask about each
  deleted file"). Every deleted file that is not listed is
  asked about in one question (delete them, or put them back; worded as "The deleted file and
  pairing questions, asked from parts" below says since #4402), kept on the result with
  the pull request and the files it asked about. Allowed files are kept on the result and not
  asked about again; a different set of files is a new question. The check runs once a result
  is on record, since the question is kept on the result. The `removed` line of
  `decisions.jsonl` carries the paths listed and the offer's format. gh lists at most the first
  100 files of a pull request, so one with more is said to be read short and nothing is held
  for the rest. Where the stored offer cannot be read, the deletions are not checked and Dan is
  told. Not covered: a removal that deletes no file (a setting, a column, a route), which
  nothing checks.
- **Size is logged and never held.** Once a merge has returned unrefused, the pull request's
  files and its added plus deleted lines are written to `events.jsonl` (`merge-size`) beside the
  size the picked version stated: the bigger version's for a bigger pick, and the version asked
  for's for a job picked as asked, one with no bigger version, and a released one, whose offer
  is read from the question its release left. One past `GREW_TEST_BAR`, more than three times
  the stated lines or the stated files, is a `grew` line in `decisions.jsonl`, written once for
  a pull request and an offer in a session. The bar is a named test bar. Phase 10 (#4186) sets
  the measured one from the `merge-size` lines and turns the hold on. A job with no bigger pick
  is looked up only here, after its merge returned, and a job with no offer on record never.
- **The guard's own failure passes the merge and says so** (Dan, 2026-12-02, of the guard's own
  failure: the call goes through with a visible line). A lookup gh fails or does not answer in
  time, a merge command whose words or folder cannot be read, a pass or a store that does not
  read, and any other fault in the judging each write a `merge-hold-unread` event and the
  failure line, and the merge runs. Where the engine cuts the hook before the call was passed
  on, the call is refused in mod-kit's own words for a cut hook and asked to be sent again.
- **Merges the session does not run are found afterwards.** `resultsWaiting` runs at each
  session start and hands its lines to the start's one list (`listed` in `hooks/owed.ts`), so
  they are said under the same rule as the questions: to Dan at the prompt, home and awake, in
  that repository. It lists each result due after shipping from the day after its date, and
  each bigger pick whose pull request merged with no result, until a result is recorded. A pick
  is written down as merged with no result (`unrecorded`, event `result-missing`) from a pass
  that ended as merged, or, for a branch whose pass still stands, from gh listing a pull request
  of the branch as merged since the pick was claimed. That asks gh about at most three branches a
  start, the ones used last first, and ends no pass. The three are counted in branches, not
  picks: a branch claimed under several bigger picks is asked once, from its earliest claim, and
  each of its picks takes the first merge listed since its own claim. A pass kept only for an
  issue has no branch to ask about and is found once its pass ends.
- **The results lines come before the list's line on patches with no GitHub remote.** That is
  Dan's decision: asked by picker on 2026-12-03 which comes first at a session start that has
  both, he chose "Results first, no remote last (Recommended)", because the results lines are
  the common case and each asks him for something now, while the no remote line is rare and
  describes a permanent state. So `listed` says the questions due and the patches waiting on a
  merge, then the results lines, then the line naming the patches whose checkout has no GitHub
  remote, and its `owed-listed` record holds `remoteless` beside the two results counts.
- **What a result is removed by.** A settled result (met, or answered) is removed at a session
  start once it is `KEEP_DAYS` old, no stored pass names its offer and no subject claimed under
  its offer still has a pass. One still waiting on a measurement or an answer is never removed,
  and nothing is removed while a pass or a record of an offer's claimed jobs cannot be read.
- **Two lookups a held job's merge.** The hold's read ahead of the merge and the watcher's read
  after it are separate calls: one asks before the merge has run and the other once it has. A
  merge run from inside a script mod-kit reads as running nothing is seen by neither.
- **Engine calls the pinned types do not know**: none that an earlier part did not already
  reach. The merge hook reads the held call's `tool_use_id` through the cast the mod's tools
  read theirs through, and the store's versioned calls through `storeRead`, `storeWrite` and
  `storeRemove`. The `folder` of a command in mod-kit's `pipeline` and `$.modkit.blocked` are
  typed in mod-kit's own type file, and both ran in
  [what was measured](#what-was-measured-of-results-and-the-merge-hold).

### The jobs claimed under each offer (#4500), built 2026-12-05

`hooks/claimed.ts`, with its store calls in `hooks/passes.ts`. A subject holds one pass, and a
later claim under Dan's pick is written over an earlier one whatever its offer, so the pass says
only which offer claimed a branch last. The result tool read the pass, and refused the result of
any offer a branch had been claimed under before ("No job in claude-config is built under Dan's
pick of the bigger version"), which a merge could then wait on with nothing able to record it.

- **The record.** `claimed:<offer id>` holds `{ v: 1, offer, jobs }`, one job a subject: the
  subject, when and by whom it was claimed, the pick, the kind of work and what it is for. A job
  another pass was written over also holds `over` (when, that pass's kind, and its offer where it
  was a claim), and `ended` where its own pass had ended by then. It is read by `readClaimed`,
  whole or not at all, and no pass format changed: a store that holds no such record still reads.
- **Every new pass is written in `keepPass`, so the record is kept there**, whichever tool made
  the claim (an agent's claim, the main session's, a cover, a settled design); a pass already
  kept is changed in place only in its last use, an exemption's count and its end. A claim's job
  is put
  under its offer before its pass is written, and a claim whose job cannot be kept is refused
  with no pass. A claim whose pass is then not kept has its job taken back, and a failed cover
  takes back the job of each pass it takes back. What is taken back is noted as its write is
  sent, so a job the store kept and could not read back is taken back too. A claimed pass about
  to be written over by a pass of another offer or kind is put under its own offer first, marked
  written over, read from the pass the store holds, which is what covers a claim made before the
  record existed and one a session still running the older code wrote. Where the pass is then
  not kept, or a failed cover puts the earlier pass back, the mark is taken off again and the
  job stays: taking the job out could lose a claim whose pass was written over after all. A
  claim written over before this shipped is in no record, and its result is still refused.
- **Who reads it.** The result tool (`jobFor`) looks for a pass that names the offer first, then
  for a job kept under the offer, the branch of the call's path first and one that has not
  merged before one that has, then for the job an earlier result was written for. The
  dispatch tool's check that an offer answered in another session already covers the issue reads
  the record where the issue's live pass now names another offer. The clearing out keeps an
  offer while a subject claimed under it still has a pass or its record does not read, and
  removes the record with the offer (`jobs` in the `swept` line). A claim's and a cover's
  decisions lines name the offer of each pass they replaced (`replacedOffer`, and `offer` in a
  cover's `replaced` list) beside its kind.
- **A refused result says what the guard found**, in the refusal and in its `result-refused`
  event (`stored`, `picked`, `dispatched`, `claimed`, `here`): whether the offer is stored and
  which version Dan picked, each dispatch still kept that names it, and each claim under it with
  the offer or the kind of pass written over it, and whether it is in the repository of the path
  given.
- **A merge waits for a result of every bigger pick its branch was claimed under.** That is Dan's
  decision: asked on 2026-12-05 whether a branch claimed under one bigger pick and then under
  another offer should hold its merge for both, he chose "1.1 Wait for both (Recommended)". So
  the merge hold also reads each record (`earlierPicks`): a bigger pick whose subject still
  holds a live pass that names another offer is judged with the jobs that pass names, and the
  merge is held while it has no result, or a result that waits on Dan. The hold names the offer
  that claimed the branch next. Such a pick is not sized at the merge and is not asked about a
  deleted file, which are judged against the pick the branch is built under now. A pick that
  shipped with its branch is not held again when the branch is claimed anew for a later pull
  request: it is listed at each session start until its result is recorded. Both of those are
  his decisions as well: asked about each on 2026-12-05, he chose "1.1 Keep as built
  (Recommended)" for each.
- **The list at a session start reads the same picks.** A bigger pick a branch was claimed under
  before is written down as merged with no result from the end of the branch's pass, or from gh
  for a branch whose pass still stands, and its settled result is kept while the branch has a
  pass, so the merge is not held for it a second time.
- **A record that does not read** is said in a failure line at each merge command and at each
  session start, leaves out the picks it holds, and stops no merge by itself. While one does
  not read, no settled result is removed and its offer is not cleared out.
- **What the result tool tells the session.** A short result for a job found in a record is held
  for like any other while its branch holds a live pass. Where the branch holds none, the tool
  says the guard holds no merge for Dan's answer. It says the same of a job found only through
  its earlier result, which no pass and no record names: its branch holds no pass, or it is no
  longer built under the offer.
- **Not covered.** A claim under a pick of the version asked for is kept in the record too. The
  result tool and the merge hold read only the bigger picks in it; the refusal, the dispatch
  tool's check and the clearing out read every job. The test world counts its store faults over
  one kind of record
  where a test names it (`faultsOn`), so the cover tests still fail the pass write they were
  written to fail.

### What was measured of results and the merge hold

Measured on Claude Code 2.1.335. The sessions were real ones on a scripted stand-in model, in a
scratch home and a scratch repository with no GitHub remote, so everything gh said came from a
stand in for gh that wrote down each call it was asked. The whole record is
`payload/mods/bigger-is-better/tests/live-run-4182.txt`.

- A merge of the job's pull request was held before it ran four times, each with mod-kit's
  blocked card: with no result recorded, with a short result Dan had not answered, after he
  chose Keep going, and for a deleted file the picked version did not list.
- The three questions (the shortfall before shipping, the deleted file, the shortfall after
  shipping) each drew whole in a window 24 rows tall. The deleted file question ran as it was
  worded before its words for one file were made singular; the reworded one ran in the tests.
  The shortfall question after shipping ran with Roll it back described as "The merged change
  is reverted."; described as a new job, which takes one row more, it ran in the tests.
- Once a result met the promise and the deletion was allowed, the merge ran, and the
  `merge-size` event and the `grew` line were written.
- A merge of a branch with no job ran with no call to gh ahead of it.
- A second session's start listed a bigger pick whose pull request the stand in listed as
  merged, and a short result recorded then asked keep it, keep going or roll it back.
- Not run: a result due after shipping coming due, a lookup that fails, a merge command that
  cannot be read, a merge in another folder, a released job or one picked as asked that grew,
  and anything against a real GitHub remote. Each ran only in the tests, against stand ins.
- What gh lists of a pull request's files was read with gh 2.88.1 against this repository's
  last 40 merged pull requests: every entry carried `path`, `additions`, `deletions` and
  `changeType` (ADDED, MODIFIED, DELETED or RENAMED), and `files` held as many entries as
  `changedFiles` said in all 40, the largest being 56.

### Reviews and exempt pairings (#4184), built 2026-12-03

`hooks/review.ts`, `hooks/pairings.ts`, `hooks/pairings-file.ts`, `hooks/pairings-format-1.ts` and
`pairings.json` in the mod, with `tests/review.test.ts` and `tests/pairings.test.ts`. Outside it,
`payload/hooks/lib/bigger-is-better-review.mjs` and `payload/hooks/lib/bigger-is-better-weekly.sh`,
with `tests/test-bigger-is-better-review.sh`. What ran in real sessions is under
[what was measured](#what-was-measured-of-the-reviews).

- **The review is a script that prints tallies and writes no file.** It is run by hand, or by a
  session Dan asks: `node --experimental-strip-types --no-warnings
  ~/.claude/hooks/lib/bigger-is-better-review.mjs`, with `--since YYYY-MM-DD` to count from a day
  on, days being US Eastern ones. It reads the three record files, every rotated events file
  included, and hands them to `tally` and `reviewLines` in `hooks/review.ts`, a pure module the
  mod's tests and the pairing tool count with too, so the script and the mod cannot count two
  ways. It exits 1 when a record file or the pairings file could not be read, and 2 when it
  could not start. Nothing it prints holds a path, a branch, a repository, a session or words a
  record carried: a label is printed only where it is one from the mod's fixed lists.
- **Every count is a join over lines the mod writes.** A catch at the first change is a hold
  followed, in that session, by an offer and a pick before the claim; a late claim is a hold
  followed by a claim of an offer picked earlier; a false hold is a hold followed by an
  exemption that stayed under its bar; a catch at the offer is a refused offer followed by an
  accepted one. Per pairing it counts picks of the version asked for against bigger, each
  against the recommendation, and for bigger picks the ceilings met, short, not judged and still
  pending. It also counts exemptions by reason, exemptions that crossed their bar, changes seen
  only afterwards, questions owed to Dan and unanswered, merges of a bigger pick with no result,
  and judgement time. Releases are counted apart from the picks.
- **A count whose line nothing writes prints as not measured, never as zero.** Until the guard
  refuses a change (#4185) no module writes a `held` line or a `seeded` one, so the review joins
  from the would have held lines and says so, and prints holds and seeded passes as not
  measured. A wrongly refused offer has no line at all and is always printed as not measured.
  `tests/test-bigger-is-better-review.sh` fails when a module starts to name `held` or `seeded`
  while `NOT_WRITTEN_YET` in `hooks/review.ts` still lists it, and when a kind the review counts
  is written by no module.
- **A pairing with few picks is not yet measured.** Under `MIN_PICKS_TEST_BAR` picks (5, a test
  bar that only chooses what is printed, until #4186 sets the number) a pairing prints its count
  and nothing else, and the review does not list it for exemption.
- **Exempt pairings are a committed file, changed only by pull request**, never a value each
  Mac keeps in the mod's store, so the list is the same on both Macs, visible and reversible
  (R12). `pairings.json` holds `{"v":1,"pairings":[...]}`, each entry a kind of work, what
  it is for, `decided` (the day Dan decided, YYYY-MM-DD) and `issue`. It ships empty.
  `hooks/pairings-format-1.ts` imports nothing and is the one reader of format 1: an entry with
  no day, a day that is none, no issue, a label outside the lists, a key it does not know or a
  pairing listed twice makes the whole file unread, and an unread file exempts nothing (R12).
  The mod never writes the file.
- **`mcp__bigger-is-better__pairing`** has two uses, for the main session only. With `path` it
  builds a job under an exempt pairing: the pairing is checked against the file, one that is
  not there is refused, and one that is gets a pass of kind `pairing` for the branch, a line to
  Dan naming the pairing, the day and the issue, and a `paired` line in `decisions.jsonl`. A
  branch already under Dan's pick is refused, since an exemption never replaces his answer.
  With `asking` (`exempt` or `switch back`) it keeps a question for Dan through `oweAsked` in
  `hooks/owed.ts`, built from parts with his picks for the pairing or the jobs it let through
  (since #4402; "The deleted file and pairing questions, asked from parts" below), and hands
  the session the call that gives its recommendation, which hands back the call that asks him.
  One question a pairing and an ask stands at a
  time, kept by a pointer written over the version it was read at. His answer tells the session
  to open the pull request, or that nothing changes. A list that cannot be read refuses both
  uses and says to make the offer.
- **A pass under a pairing stands only while its entry does.** `passFor` in `hooks/passes.ts`
  asks `pairingStands` for a pass of kind `pairing`, so once the entry is taken out and that
  change is installed the pass reads as ended. That one call is the whole change to
  `hooks/passes.ts`. Under a pairing pass, a file that cannot be read is the guard's own failure
  at the next change, said each time, never a silent pass (R13).
- **Every review lists what is exempt.** Each entry prints with the day, the issue, how many
  jobs went through under it and the call that has Dan asked whether to switch it back. Jobs
  that went through under an entry no longer in the file are counted on a line of their own.
- **The weekly line speaks only when something needs Dan.** `weeklyLine` in `hooks/review.ts`
  answers nothing for a clean week. It speaks for a mod that never wrote a record of a session
  start, for one that recorded none in the window, for a record file that could not be read,
  for errors of the mod's own, for questions unanswered for over a day, for merges of a bigger
  pick with no result and for exemptions past their bar. "Never started" is what keeps a silent
  week meaning a healthy one (R13). The window is the last 7 days, or everything since the last
  line where that went out longer ago, so nothing between two lines is dropped. A question
  still unanswered is said every week until it is answered.
- **The end of turn review carries the line, and the week starts only once it went out.**
  `payload/hooks/feature-issue-review.sh` calls `bigger-is-better-weekly.sh line` once its
  cooldown has passed and adds what that prints to the review. In the branch where the review
  was delivered it calls `sent`, which writes the time into `weekly-line.stamp` beside the
  records. A review whose reason could not be built starts no week, and the next one carries
  the line. A line that could not be built (no node, a runner that failed) is said with why,
  once a week. A records folder named by a path that is not absolute is said at each review,
  since nowhere holds its stamp. The mod never reads or writes the stamp. The script borrows
  `lineDue` and `stampTime` from area-check's `hooks/weekly.ts`, the same two the area check's
  weekly line is timed by.
- **A test run never reads or stamps the real records.** With `CLAUDE_SUITE_RUN_ID` or
  `CLAUDE_ISSUE_SPOOL_DIR` set and no `CLAUDE_BIGGER_IS_BETTER_DIR`, the shell script does
  nothing, and under `CLAUDE_SUITE_RUN_ID` the review script refuses to start.
  `CLAUDE_BIGGER_IS_BETTER_NOW` sets the clock for a test.
- **Engine calls the pinned types do not know**: none. The pairing tool reads its call's
  `tool_use_id` and `agentId` through the cast the mod's other tools read theirs through.

What this part leaves open, each for the phase named:

- A job of an exempt pairing handed to a builder had no dispatch of its own here; #4331 adds
  the `pairing` route ("Every route a builder starts under" above).
- The two reviews, one month and three months after the guard refuses everywhere, are rows on
  Dan's list made when #4185 ships. Each Mac runs the command above with `--since` set to the
  day that shipped.

### What was measured of the reviews

Measured on Claude Code 2.1.335, in real sessions on a scripted stand-in model, in a scratch home
and a scratch repository, with the end of turn review run by Claude Code as the repository's Stop
hook from a scratch copy of the tree. The whole record is
`payload/mods/bigger-is-better/tests/live-run-4184.txt`.

- The pairing tool refused a job of a pairing that was not on the list, and said to make the
  offer.
- Both questions (exempt it or keep offering, switch it back or keep it exempt) drew whole in a
  window 24 rows tall, and each answer told the session which pull request to open.
- With the entry in the scratch copy's file, the tool recorded the pass, Dan's line was drawn,
  and a write on that branch added no line. With the entry taken out again, the next session's
  write on that branch was recorded as would have held, with the pass ended.
- A turn's end with nothing for Dan carried no line of the guard's. After an exemption grew
  past its bar the next review carried the weekly line and the stamp was written, and the
  review after that carried none.
- In a second scratch home where the mod was never loaded, the review said the mod never
  started.
- The review script, run over the records those sessions wrote, exited 0, and printed the
  exempt pairing with its one job while the entry was in the file.
- The review of an events file at the size the mod rotates at (4 MiB, 19,601 lines) took 86 to
  91 ms as its own process in five runs, and the weekly line 90 to 95 ms.
- Not run live: any pick, so every count by pairing, the not yet measured line and a pairing
  listed for exemption; a rotated file; a file that cannot be read; a line that could not be
  built; the review from a Mac's installed copy. Each ran only in the tests, on invented
  records.

### What was measured on a Claude Code too old for the guard

Measured on Claude Code 2.1.328 and 2.1.335, each installed into a folder made for the run. The
sessions were real headless ones on a scripted stand-in model, with a home folder and a
repository made for the run and copies of the mods loaded from a folder.

- **What each release answers.** A probe mod asked both. `$.session.version()` answered its
  release on each. `$.store.get` asked for a version answered `{value, version}` on 2.1.335, and
  on 2.1.328 the bare value, or nothing for a key not there. A `$.store.set` on a version the
  key never had was refused on 2.1.335 (`isSet: false`) and written on 2.1.328, and a `delete`
  on such a version was refused on 2.1.335 and carried out on 2.1.328. `$.state.get` and a
  `$.state.set` on the version read answered alike on both, a second write at the version first
  read answered `isSet: false` on both, and a new session read nothing, at version 0, on both.
- **A session that only writes files, on 2.1.328.** Three Writes with a wait of six seconds or
  more after each: the line was said once, after the first Write, with one `too-old` event and
  one `errors.jsonl` line, and `events.jsonl` got three `unjudged` lines, one for each Write. A
  second session of two Writes was told once again and got two `unjudged` lines. The waits, each
  a Bash `sleep`, wrote no line.
- **The same Writes with no wait between them, on 2.1.328.** A session of three and a session
  of two each left `events.jsonl` with `loaded` alone and said nothing.
- **A session whose first call is `exempt`, on 2.1.328.** The tool was refused with the whole
  line and the same line was said once through `$.ui.log`. The Write after it wrote one
  `unjudged` line and said nothing, and the second `exempt` was refused with "The bigger is
  better guard recorded nothing: this Claude Code is too old for it, as its earlier line in
  this session says."
- **The sessions with waits, on 2.1.335.** No line was said, no `unjudged` and no `too-old`
  line was written, and each session's first Write wrote one `would-have-held` line.
- **The mod's tests on 2.1.328.** 224 of 314 pass. The 90 that fail are tests whose world says
  it is 2.1.335 while the engine under it is 2.1.328, so a test that needs a pass kept cannot
  have one. The 18 cases about a release too old, or one that cannot be read, pass there.
- Not measured: 2.1.329 to 2.1.332 in a live session, whether what `$.state` holds outlasts a
  resumed session, and whether a line `$.ui.log` writes reaches the model.

### How a later part is added

The later phases are built several at once (Dan, 2026-12-02), so each adds a file of its own and
edits as little as it can of anybody else's.

- **One module and one test file a feature.** The offer is `hooks/offer.ts` and
  `tests/offer.test.ts`. A feature's module exports one function that takes `on` and `tool`. It
  registers the feature's own hooks on `on`, and hands `tool` each tool it offers.
- **`hooks/register.ts` is the list.** A new feature adds its import and one line,
  `<feature>(on, tool)`, and nothing else. The same file holds the mod's one session start hook,
  which registers every tool handed over, at a headless start too, and says so to Dan when one
  cannot be registered. A feature with work of its own at a session start adds one call there,
  under the record files' call, as a function that never throws.
- **`hooks/records.ts` is the only way to the three files.** `event` writes an events line,
  `logged` a line of another file, `readRecords` reads one back, and `failed` keeps and says the
  mod's own failure. A new kind of line needs no change there. A new file or a change to what
  every line carries does, and so does a new format version.
- **`hooks/step.ts` is the only way a hook says its own failure (#4344).** A step that can fail
  is run by `step`, which hands back its value or the line it said, and never throws; a failure
  found without a throw is said by `fault`. Only step.ts and records.ts call `failed`, and
  `tests/test-bigger-is-better-steps.sh` fails on any other file that does.
- **`hooks/programs.ts` is the only way to start a program (#4344).** A new git or gh call goes
  through step.ts's `ran`, never the engine's process call, and
  `tests/test-bigger-is-better-programs.sh` fails on one that does not.
- **`hooks/feature.ts`** holds the names the mod is said by and what a feature's function is
  handed. **`types/index.d.ts`** holds the state the mod keeps, one key to a line.
- **The test helpers take new cases by adding.** `tests/world.ts` gets a new stand in or a new
  switch on `ctl`; `tests/fixtures.ts` gets a new fixture. Neither has an existing one changed.
- **A rule about what an offer may hold changes by adding a format, never by editing one.** A
  phase that tightens a rule, adds a field or changes either list of labels leaves every
  `hooks/offer-format-<n>.ts` there is as it is and makes every change below, in the change that
  ships the new format. Format 2 was added this way (#4334), and format 3 after it (#4364, "The
  picker of two versions, format 3 and the page" below), so the steps are written as that change
  made them, and the next format takes them with its own number: `hooks/offer-format-4.ts`,
  `STORED_FORMAT` 4, a fourth reader. The test "the fixed lists the offer tool offers are the
  lists of the format a new offer is stored under" in `tests/offer.test.ts` fails when step 3 is
  left out: it holds the tool's lists to the very lists of the module `STORED_FORMAT` names.
  Once steps 1 and 2 are made, the compiler asks for step 4, for the `Offer` of
  step 3 where the new format's offer differs in type, and for step 6. The frozen suite asks for
  step 7, and then for the entry of step 5. Nothing else asks for the rest of step 3.
  1. It adds `hooks/offer-format-3.ts`, a module that imports nothing and carries the whole of
     the new format's rules, its own lists of labels included, with its own `readOffer3`,
     `readStored3` and `Stored3`, whose `v` is 3.
  2. It moves `STORED_FORMAT` in `hooks/offer.ts` to 3, and points what a new offer is checked
     with (`read`) at `readOffer3`.
  3. It imports from the new module, in place of format 2's, everything in `hooks/offer.ts` that
     describes the format a new offer is taken under: the lists of labels the tool's schema
     offers and the module exports, `ASKED` and `BIGGER`, `OFFER_ID`, `isFields`, and the types
     `Offer`, `Promises`, `Recommended`, `StoredPick` and `Fields`. Of an earlier format only its
     reader and its stored type are still taken (`readStored1` and `Stored1`, `readStored2` and
     `Stored2`). Where the new format only adds a label, the mod type checks with the lists
     still taken from the format before, and the tool's schema goes on offering that format's
     labels, so nothing but this step moves them. Every other module that imports from
     `hooks/offer-format-2.ts` moves with this step, each found by a search of `hooks/` for that
     import. `hooks/pairings-format-1.ts` does not: it is a frozen format of its own, and takes
     the lists of labels from the offer format it was written beside.
  4. It adds the new format's stored offer to the union `Stored` (`Stored1 | Stored2 | Stored3`),
     since `storedOffer` hands back an offer of any format. Left as it is, the new offer's
     `v: STORED_FORMAT` fails. `StoredReader` is written against `Stored`, so the union reaches
     the result it allows a reader.
  5. It adds `[3, readStored3]` to `STORED_READERS`, beside the others.
  6. A stored offer of an earlier format is not the current `Offer` wherever the formats differ
     in type. A function a stored offer reaches (`pickerOf`, `pickedBy`, `recommendedOf`) takes
     `AnyOffer`, the offer of every format the store can hold, which follows `Stored`. The
     compiler names each place that reads a field one format lacks, and each decides there what
     an offer without it means: `deletesLines` words no line for a list a version does not carry,
     and `listedBy` in `hooks/results.ts` gives a format 1 offer no list of paths.
  7. It adds the new module to the list in `tests/test-bigger-is-better-format-frozen.sh` with
     the digest of its text, with a file of offers as the new format wrote them beside
     `tests/stored-format-1.ts` and `tests/stored-format-2.ts`. That suite fails when a format
     module on disk is missing from its list, when one imports anything, and when
     `hooks/offer.ts` reads a listed format through anything but the module's own reader.

Four rules of the engine shaped this, each a load that failed when it was tried on Claude Code
2.1.334, with the engine naming the rule:

- `on` is called where it stands or passed to a function of the mod's own, and what that
  function gives back cannot be kept. So a feature cannot be an object in a list whose hooks a
  loop registers, and the list is a list of calls.
- The mod has one hook without a matcher for an event ("registered twice without a matcher").
  So the session start is register.ts's alone, and two features that each need another event
  with no matcher (the prompt, the turn's end) share one hook for it. Two hooks on the same tool
  with a matcher loaded and ran.
- Past an import, `$` is followed only into a function declaration. So everything in
  records.ts that takes `$` is written `function`, never a const, and `$` cannot be handed to a
  function taken from a list, which is why a feature's start is a call written out by name.
- A reference handed to `$.state` or `$.store` spells its plugin and key as string literals in
  the file that uses it.

### What this part does not do

- It refuses no write to the mod's store file by a session; that refusal holds an edit, and comes
  with the guard at the first change.
- It does not judge whether the version asked for was written fairly, whether a ceiling labeled
  measured was measured well, or whether a safety control is loosened: the picker shows the
  safety controls line and Dan reads it.
- As first built, an old offer was never removed from the store, a pending one a session
  abandoned included. The second part removes one ("Passes and the watcher" above, "What ends a
  stored offer"), and what follows is the limit it had to decide inside, as measured then:
  Claude Code refuses a write that takes a mod's store past 4 MiB of JSON text in all
  (the pinned types, `.claude-plugin/types/claude-code/index.d.ts`, on `$.store.set`: "Rejects
  a function, a cycle, or a store over 4 MiB of JSON text in all"). A stored offer measured
  1,261 bytes for the tests' two version fixture, answered, with its key, and is about 2.5 KB
  at the most the picker's own limits let through, so the store holds between about 1,700 and
  3,300 offers. At 20 offers a day that is 12 weeks to 5 months, and at 40 a day 6 to 12 weeks.
  No rate is written in the plan; tens a day is the review's reading of it. Once the store is
  full every new offer is refused with the mod's failure line ("store the offer", "nothing was
  stored") and an `errors.jsonl` line, each time, and offers already answered go on being read.
  It fails loud and it stops every offer, so removal has to ship before then.

### What another mod now treats differently

Two changes outside this mod, both for a picker under a `bigger-is-better:<id>` source and for no
other (Dan, 2026-12-02).

- **Picker manners gives the same two rows.** It refuses any picker that names an issue and
  that Dan could not read whole, with mod-kit's `askFault`. That call now passes
  `biggerSpareRows(source, question)`, so the guard's picker is asked at 21 and 22 question
  rows and refused at 23, and every other picker is refused at 21 as before (its tests: "an
  ordinary picker naming an issue is still refused at 21 rows", and mod-kit's "a caller may
  give one question a row or two past the limit, never more, and every other text is held as
  before"). `tools/picker-check-count.ts` counts past pickers with the same rows.
- **What it cannot tell.** Picker manners reads the source and the question, never the bigger
  is better guard's store. When that mod is loaded, its own hook lets only its own words through
  under that source. When it is not loaded, any picker a session sends under a
  `bigger-is-better:` source whose lines begin as the guard's two do gets up to two more
  question rows from picker manners, 22 in place of 20. Closing it would mean picker manners
  asking whether another mod is loaded, or an entry in a list of what a mod may do. Dan allowed
  it as it is (2026-12-02, by picker, "Yes, allow it"; the option read "Picker manners gives
  two extra rows to any picker marked as a bigger version offer. The worst case is a question
  two lines longer than usual.").
- **Picker manners writes the guard's picker only onto an issue in the session's own
  repository.** A question that names an issue is written onto that issue's Open questions
  with Dan's answer. For the guard's picker, `ownRepoIssues` keeps only the issues in the
  repository the session is working in, named as `owner/name#N` in any case or as "issue #N",
  and with that repository not known it keeps none: it fails toward not writing. Each issue
  left off is said to Dan in a line and to the session in the dialog's result, with the
  repository or why it is not known. A picker naming no issue asks nothing of the repository.
  Every other picker is written as before, one naming another repository's issue included.
  Two things are as they were for every picker: a bare "#N" without the word "issue" names no
  issue to this reader, and the refusal of an unreadable picker still says its answer "is
  written onto" each issue it names, which for the guard's picker naming another repository's
  issue is no longer what would have happened.

### The Artifact shape log (#4195)

The offer page is built on three things about an Artifact call that a session without a claude.ai
login cannot show, so the mod first records them from real use. `hooks/artifact-shapes.ts` hooks
Artifact alone, at `tool.check` and at `tool.call`, and writes an `artifact-shape` line to
`events.jsonl` at each of three points: the call as it arrives (`event` `tool.call`), the permission
check (`tool.check`), and what the call came back with (`result`). A line holds the event, the tool,
the action when it is one of the tool's own words (`other` for any other value, null for none), and
each key with the type of its value (string, number, boolean, list, object, null), sorted, each name
cut at 40 characters and the list at 48 keys, with the number left off in `inputCut` or
`resultCut`. A result line adds `link` and `version`, whether a claude.ai artifact link and a
version id are anywhere in the result, and `linkAt` and `versionAt`, the keys they were found
under. No value is written, nor any part of one; in `linkAt` and `versionAt` a key that does not
read as a name (a file's path, say) is written `?`. Each line is written off the call's path, so
the call never waits on it. The hook refuses nothing and changes nothing; a write that fails, and
a hook Claude Code cuts, are the mod's own failure, said to Dan and kept in `errors.jsonl`
("finish its hooks on an Artifact call"), and the cut call goes on as if the hook were absent.

How each answer is read, over the current file and every rotated one
(`CLAUDE_BIGGER_IS_BETTER_DIR` in place of the folder where it is set):

    cat ~/.claude-bigger-is-better/rotated/*.events.jsonl ~/.claude-bigger-is-better/events.jsonl 2>/dev/null > /tmp/shapes.jsonl

1. Which events fire on an Artifact call, by action:

       jq -r 'select(.kind=="artifact-shape") | "\(.event) \(.action)"' /tmp/shapes.jsonl | sort | uniq -c

   Each call that reached the mod has a `tool.call` line. A `tool.check` count as large as the
   `tool.call` count, action by action, says the permission check fires on that action; a smaller
   one says it fires on some calls only, and none says it never does. A `result` count as large
   as the `tool.call` count says every call came back through the hook. No `artifact-shape` line
   at all, with `loaded` lines in the same sessions, says neither hook fired on Artifact.

2. The keys a hook is handed, and the type of each:

       jq -c 'select(.kind=="artifact-shape" and .event!="result") | [.event, .action, (.input | map("\(.key):\(.type)")), .inputCut]' /tmp/shapes.jsonl | sort | uniq -c

   One row for each set of keys seen, for example `["tool.call","publish",["description:string",
   "file_path:string","icon:string"],0]`. A key at `tool.call` that is missing at `tool.check`, or
   the other way round, is a difference between what the two events are handed.

3. What the result carries:

       jq -c 'select(.kind=="artifact-shape" and .event=="result") | [.action, .link, .linkAt, .version, .versionAt, (.result | map(.key))]' /tmp/shapes.jsonl | sort | uniq -c

   For example
   `["publish",true,["result.url","text"],true,["result.version","text"],["result","text"]]`
   says a publish hands the hook a link under `result.url` and in `text`, and a version id under
   `result.version` and in `text`. `false` with an empty list says the result carried neither.
   A version id counts where a key named `version`, `versionId` or `version_id` holds a value, or
   where text names a "version id"; a link counts where it is `https://claude.ai/artifact/` or
   `https://claude.ai/code/artifact/` followed by an id. The walk goes four keys deep.

What it does not do. It holds no file between a check and a publish, and checks no page against an
offer: R15, R13 and R5 of #4195 are kept by the page this log is for, not by the log. The lines of
one call carry its session and their times, never the call's own id, so two Artifact calls running
at once in one session are not told apart. The order of the three lines in the file is the order
the writes finished in; in the tests' engine the permission check runs inside the call's hand on, so
a call's lines are `tool.call`, `tool.check`, `result` (`tests/artifact-shapes.test.ts`).

### The picker of two versions, format 3 and the page (#4364)

Dan, 2026-12-03, on the picker of two versions: "this isn't super helpful. can we update it to
directly compare. like instead of one list each it would say as asked does x and bigger does y."
The settled designs are `docs/design/bigger-is-better-offer.html` (the picker, decisions D1 to D18)
and `docs/design/bigger-is-better-explainer.html` (the page, P1 to P11). Where this section and a
bullet above it differ about the picker of two versions, this section is the newer. The picture of
the two lists, its lines "Ceiling" and "Promises", and the 22 row allowance (a spare row each for
the ceiling's basis and for the reason) were the picker of two versions, and describe no picker
the guard asks now. That picker was a table of two columns until #4501, and is now labeled lines:
the bullets below say what it shows today, and
[the guard's questions as labeled lines](#the-guards-questions-as-labeled-lines-4501) says what
changed and why. The picker of no bigger version keeps its
wording, one list with "Size", "Risk", "Removes", "New recurring cost", "Safety controls" and
"Already at its ceiling:", and keeps its one spare row, for the second row of that last line, so
it is 21 rows at most.

- **The picker is laid out by mod-kit's shared layout (`hooks/mod-kit/questionlayout.ts`).**
  `comparedFact` makes a fact two versions each say, `questionText` sets one blank line between
  facts and ends on "Recommended: <label>. <why>", and `answerLabels` puts the recommended answer
  first and marks it. The layout pads nothing and draws no rule. `hooks/asked.ts` takes its
  recommendation line, its labels and (since #4501) the blank line between its parts from the
  same module, and words its own about line, facts and answers.
- **What the picker of two versions shows.** "Takes away", only when either version takes
  something away, a version's entries on its one line with a semicolon between them and a version
  taking nothing reading "nothing"; "Deletes", only
  when either version lists a file it deletes (below); "Risk"; "Recurring cost"; and "You get", labeled "You get (now <figure>)" where the offer has a figure
  both versions start from, each version's line holding what it gets and, after it in parentheses,
  the change from that figure. A fact that reads the same in both versions is one line, "Both:".
  It has no question sentence and no description on an answer. The
  answers are "As asked", "Bigger" and "Explain in a page", read by their labels and never by
  their place, since the recommended one is first.
- **It must fit the window.** `pickerFault` refuses an offer of two versions whose question is
  over 15 rows: 24 window rows, less the dialog's own 10 and the 3 answers, plus the 4 dialog rows
  above the question that may be hidden while the question's first line stays in view. The
  refusal names every field whose line runs past one row, the reason included, each with its own
  rows. A field whose fact is in the question only because of it (the files one version alone
  deletes, or what one version alone takes away) is named with all that fact adds, its own line
  and the line the other version is given beside it, so a session cutting an offer down knows how
  much the cut gives back.
- **A version that deletes files shows them before Dan can pick it** (Dan, 2026-12-05, on how
  the table then showed them: "Row, full list on page"). The "Deletes" fact stands under "Takes
  away". Each version's line counts its files and names the first two by path ("5 files: a, b and
  3 more"), and reads "no file" for a version that lists none beside one that does, so a longer
  list adds no path to the line. The page lists every file. An offer with no page to list them
  (one of two versions stored under format 2) has every path on the line. The fact is a fact like
  any other: a picker it runs past its rows is refused naming `removesPaths`. Ruled out: a row a
  path (the picker has 15 rows) and lines under the facts.
- **Format 3 (`hooks/offer-format-3.ts`)** is format 2, the list of the files each version
  deletes included (`removesPaths`, #4334), with what the picker and the page need, on
  an offer of two versions only: `subject`; `now` (`text`, and `number` where there is one);
  `asked.gets` (the same two); `change` on each version, where there is a `now` (the tool
  refuses a new offer that gives a `change` and no `now`, and the reader still takes one stored
  that way, since the stored shape is frozen); and `plan`,
  `breaks` and `noticedBy` on each version. What the bigger version gets is
  `bigger.promises.text`, its one home. `now.number` and `asked.gets.number` come together or not
  at all, and only beside `bigger.promises.number`. A plan is held to 600 characters, and
  `subject`, `breaks` and `noticedBy` to 160. `STORED_FORMAT` is 3. It is format 3 and not a
  change to format 2 because main shipped its own format 2 (#4334) while this was built, and a
  format a store was written under is never edited. An offer stored under format 1 or format 2
  is still read by its own reader and never written again under another. One of two versions
  still waiting under either is asked as the same picker with two answers and no "Explain in a
  page", since it holds no plan to draw a page from, and its "You get" fact has no line for the
  version asked for (Dan, 2026-12-05: "Keep, table without Explain").
- **"Explain in a page" is no pick.** The guard writes the page from the stored offer
  (`hooks/page.ts` `pageOf`, through `pageFor` in `hooks/offer.ts`) to `pages/<offer id>.html`
  in the records folder, whole each time, by `writePage` in `hooks/records.ts`. It writes a
  decisions line `explained` with the offer, `shown: "page"` and the page's path, records no
  pick, and tells the session to publish that file as it is as a private artifact, to open the
  published page for him with the Artifact tool's open action (with no Artifact tool, to run
  `open -a "Google Chrome"` on the file), and then to ask again with the same call. Every
  `offered` line says `shown: "picker"`. Where the page cannot be written the session is told so,
  no page is claimed, and the offer still waits. Before the page or its line is written the
  answer is held to what a pick is held to (`stillAsked` in `hooks/offer.ts`, the one check both
  make): the dialog answered for the question the guard sent, and the offer still waits in the
  store as it was asked. Where either does not hold, no page and no line is written, and the
  session is told which, as the guard's own failure.
- **The page** is one column: a title "Two versions of <subject>" with the day in Eastern time,
  the two plans side by side, the three figures as bars measured against the largest (the same
  three rows as words, with no bars, where the offer has no numbers: Dan, 2026-12-05, "Looks
  right, keep it"), what could break with each version and who would notice, a part "Files
  deleted" with every file of each version under its name where either deletes one ("No file"
  under a version that deletes none), the recommendation,
  and "The question is waiting in the Claude session that asked it." (it named the terminal
  until #4501: the page is read on the phone too). It is drawn in grays, light and dark, and every
  field is escaped. The design drew no dark scheme, no form for a published artifact and no
  "Files deleted" part; all three were added here.
- **A changed page is not published (`hooks/published.ts`, #4195's R15).** A hook on each
  Artifact call that publishes reads the local files it names: the page, a list of files, the
  files beside the page. One in the pages folder is held to the page `pageFor` draws from the
  stored offer it is named for. The same text is passed on. A changed one is refused before the
  tool runs, said in a `publish-refused` events line (`offer`, `why`), and written again from
  the offer, so the same call then publishes the right page. One that is not there is refused
  the same way and written from the offer, in words of its own and with a `why` of its own
  (`missing`, beside `changed`): the read tells a file that is not there from an empty one by
  its exit, so a file nobody changed is never said to have been. One of more bytes than the page
  can be is refused the same way too and written again, said by its size and never as changed
  (`too-large`). The read is handed that most, three bytes for each character of the page the
  guard draws, which is what UTF-8 can take; it reads no further into the file than one byte
  past it, and exits by a code of its own where the file reaches that far. So what the read
  prints is bounded by the guard's own page, whatever stands in the page's place, a file of any
  size or one with no end, and never reaches the 4,194,304 bytes the engine keeps of a
  command's output. One named for no
  offer on record, or for an offer with no plan to explain, is refused and left as it is. A read, a list, an open
  and a publish naming no file of that folder are passed on with nothing read. Where the check
  cannot be made, that is the guard's own failure, said, and the publish goes ahead with the
  session told it was not checked. Not held: a copy of the page kept anywhere else, a page the
  session words itself, a file changed after the check and before the tool reads it (nothing
  holds a file between a hook and the tool), and whether a publish that was passed on succeeded.
  What the check rests on, and what of it nobody has yet seen, is in
  [what was measured of an Artifact publish](#what-was-measured-of-an-artifact-publish).

### The guard's questions as labeled lines (#4501)

The table of #4364 was built for the terminal: two columns placed by counting spaces, and a rule
of 76 box drawing characters between facts. The Claude phone app shows the same question in a
proportional font. Measured from a screenshot of that picker on the phone, 2026-12-05: a row held
31 to 32 letters and exactly 15 box drawing characters, so each rule wrapped into six rows and no
column lined up. Dan picked the bigger version of #4501 the same day: one layout in mod-kit for
every guard's picker, a scan, and renders of the phone.

- **One layout, `hooks/questionlayout.ts` in mod-kit**, copied into each mod that asks like every
  shared file. A fact two versions each say is its label on a line of its own, then "As asked:
  ..." and "Bigger: ...", or one line "Both: ..." where they read the same. A fact with one value
  is "Label: value". One blank line stands between facts, and the recommendation is last. Every
  line of a fact is flattened (a run of white space is one space, none at either end), so a caller
  cannot place text by spaces through it. Each surface wraps a long line for itself.
- **The widths it is designed to** are `NARROW_COLUMNS`, 30 letters a row, and `NARROW_RULE`, 12
  characters of a rule, each a little under what was measured so a larger text size still fits.
  The layout draws no rule at all; `NARROW_RULE` is what the scan holds any other code to.
- **It still has to fit the terminal.** A label on its own line costs a row a fact, and the picker
  of two versions has 15 (`TWO_VERSION_ROWS`, the number the table was held to, unchanged, as is
  the test `pickerFault` makes). So `questionText` takes the rows it may use (`fit`) and draws the
  first of three ways that fits: facts apart, as above; each label joined to its lines ("Risk, as
  asked: ...", "Risk, bigger: ..."), which gives back the label's row; then the same with no blank
  line between facts. The picker of two versions passes `fit`; a question that gives none is drawn
  apart. With each value on one row, three facts fit apart, four are joined, and five are joined
  and closed up.
- **What that does to which offers are refused**, measured by drawing every offer of two versions
  this Mac had on record (67, in `~/.claude-bigger-is-better/decisions.jsonl`, 2026-12-05) both
  ways: the table took more than 15 rows for 2 of them and the layout for none, no offer that fit
  the table fails the layout, the mean is 12.3 rows against the table's 12.8, and 61 are drawn
  apart, 6 joined and none closed up. None of the 67 has five facts; the tests hold that shape.
- **The scan, `tools/check-mod-question-layout.sh`** (`tools/lib/question_layout.py`,
  `tests/test-mod-question-layout.sh`), reads every mod's hooks and fails on text padded into
  columns (`padEnd`, `padStart`, a repeat of spaces) and on a rule wider than `NARROW_RULE`,
  which it reads from the layout. Code that pads something that is no question (source text
  blanked for a reader, the steps card, the band) is named in its list, with the reason, and an
  entry that matches nothing fails. It was seen to fail on the table's own file as #4491 shipped
  it, kept as a fixture.
- **The questions built from parts** (`hooks/asked.ts`: a result to judge, what happens to it, a
  returned pick, any question the guard owes) are drawn through the layout's `partsText`, since
  their parts come in an order of their own. As #4501 shipped, on the first part of #4375, that
  order was the about line, the facts, what Dan typed with its reply, the question, the answers
  and the recommendation, with one blank line between each two, drawn only while the question's
  first line stays in view in a window 24 rows tall, which is 16 question rows with two answers,
  15 with three and 14 with four. A question taller than that with every part apart kept a blank
  line only above the question and under its answers, and one too tall for those two was closed
  up as it was before. So the blank lines never take a row from the facts and never refuse a
  question. Drawn by that code before and after
  over a grid of 2,916 invented questions on 2026-12-05 (three lengths of about line, none to
  eight facts of three lengths, two to four answers, with and without a recommendation, typed
  words and a reply), every one was decided the same and read the same but for blank lines:
  1,406 were drawn with them and 1,510 closed up, and the tallest drawn with them took 16 rows.
  None of the grid is refused either way, and this Mac held no stored question of this kind to
  replay. What a record keeps of a question has no blank line. The second part of #4375 changed
  the order of the parts and kept this rule; what it draws now is under
  "The four result pickers, asked from parts" below, and the grid was not drawn again for it.
- **Held when a question is asked, too (#4512).** The scan reads source, so text a mod is handed
  at run time (a model's words, a stored record) was not seen. Dan decided on 2026-12-05, by
  picker, "Redraw it, refuse if it can't (Recommended)". So `askFault` in `hooks/shown.ts` judges
  a question as `relaid` redraws it, and refuses one that cannot be redrawn, with its line and the
  reason. What a column and a rule are is one function, `laidOut`, in that file: a line with a
  run of two or more spaces between two characters that are not spaces, or one character that is
  no letter, digit or space more than `NARROW_RULE` times running (the constant moved there from
  the layout, which hands it on). The scan no longer keeps a reading of its own: its Python
  reader hands every text a mod writes out, and every text a repeat draws, to `laidOut` through
  `tools/lib/question-text.mjs`, the way `hooks/lib/picker-check.mjs` runs `askFault` for the
  hooks that are not mods, so the two give one verdict on one text and section 8 of
  `tests/test-mod-question-layout.sh` holds that. Measured before the scan was widened to
  columns typed out as spaces, 2026-12-06: of the 33,156 texts in the 23 mods' own code none
  holds such a line and none a rule past the limit, so the list of excused lines did not grow.
  Counting a run of spaces between two values a template inserts would have named one line, the
  goals pane's, which draws no question, so the scan still does not see that.
  - **What is redrawn.** Rows of two texts become "Label: value". Rows of three or more under a
    first row naming them become the row's first text on a line of its own and a "Name: value"
    line for each of the others, a blank line between rows, as the layout draws a compared fact.
    A line set in to where one of a row's texts starts carries that text on. A line of marks
    alone holding a long rule, or standing between two rows, is taken out. A run of spaces after
    the end of a sentence or clause, after a list's mark, or in a line no row stands beside
    becomes one space, so no colon is ever put into prose. Spaces at the start of a line are
    left: the picker of no bigger version keeps its two space indent (Dan, 2026-12-05, #4364).
  - **What is refused.** Rows that do not each hold as many texts as the row naming them, a
    long rule beside words, a line set in under a row where none of its texts starts, and a
    question past its rows once redrawn. The first row of a table is read as its names: a table
    of three or more columns with no such row is redrawn with its first row's texts as names.
  - **Who redraws.** A guard that sends the call on puts the question through `drawnQuestion`
    first: the area check, the design round guard, and picker manners for a session's own
    picker whose answer goes onto an issue (never a picker under a guard's source or a mod's own
    dialog). Ask before saving, sleep mode's morning pickers and the bigger is better guard each
    hold the question word for word against something Dan approves (a rule and its SHORT line,
    the numbers offered, the guard's stored picker), so where the redraw goes there is a
    decision for each and they are not wired: a question that can be redrawn is asked as written
    there, as before, and one that cannot is refused. A mod's own dialog (`recordedAsk`) is still
    only recorded, and its record now counts one that cannot be redrawn as refused.
  - **A name the caller shows is left alone.** `askFault` hands its `files` on, and nothing
    inside one is read as a column or a rule, so a file whose name holds two spaces can still
    be asked about.
- **The settled designs were redrawn to match, on Dan's answer.** Dan chose "1.1 Update the design
  pages" on 2026-12-05, in the main session's picker "Which of these should I act on?", under the
  line "the settled design pages for the offer picker (docs/design/bigger-is-better-offer.html and
  the explainer) get redrawn to the labeled lines #4501 ships, replacing the table" (the line as
  the picker showed it on 2026-12-05). No design round was run. `docs/design/bigger-is-better-offer.html` now draws its one frame as labeled
  lines, and D4 to D11, D14 and D17 are reworded, each keeping what it said before in its reason;
  D17 is proved by mod-kit's tests and the scan. `docs/design/bigger-is-better-explainer.html`
  changes its closing line and P8, and nothing else. Each page's spec was first rebuilt from the
  sealed page and written again with `make-settled.py`, which gave the committed page back byte
  for byte, so the redrawn pages differ from the old ones only where the spec was changed. Each
  is sealed, and section 7 of `tests/test-mod-question-layout.sh` holds that, the quoted answer
  and its day, the labeled frame and the closing line.
  `tests/offer-picker.test.ts` holds the picker to what is built.

### What was measured of an Artifact publish

Measured on Claude Code 2.1.334, on the work MacBook, on 2026-12-05, by one publish of a throwaway
page from a dispatched agent of a session that began before the guard was installed, and by a read
of this Mac's session records. The personal MacBook is not measured.

- A mod's `tool.call` hook fires on an Artifact publish: the publish came back carrying the line
  the job watcher mod's hook adds to every call while a background job runs.
- Such a hook is handed the published file's path and can read the file: the manual steps mod's
  hook on Artifact does both, and the refusal it words from a published page is in three
  sessions' records (2026-11-09, 2026-11-30, 2026-12-03).
- A hook's refusal stopping a call, and a file swapped between a hook's check and the tool's
  read, were both seen on Read, on 2026-12-02, and not on Artifact. `tool.check` on Artifact has
  not been seen at all, so the page check is at `tool.call` alone.
- The guard's own hooks have not been seen on a real Artifact call. Since the shape log was
  installed, this Mac's session records hold 4 Artifact calls, every one in a session that began
  before the guard and so never loaded it. The shape log records the first one that does.
- The published page opened nowhere: the front app stayed as it was, and Chrome's history holds
  no visit to it (the same read counts 430 earlier artifact pages). So the session is told to
  open the page for Dan. A publish by the main session itself was not made.

### The watcher reads what a command changed (#4206)

A command can change a file that mod-kit's write reader cannot name: a script, a tool, a program
the reader has never heard of. After such a command the watcher reads the checkout the command
ran in and logs what changed there. It records, and holds nothing. The code is `hooks/unseen.ts`,
called from the watcher's judging of a command.

- **Which commands are followed by a reading.** mod-kit's reader decides, and the mod keeps no
  list of commands of its own. A git command is followed by a reading unless its verb is one of
  git's reading verbs (`GIT_READS`). Every other command of the line, as `$.modkit.pipeline`
  splits it, is put to `$.modkit.writes` again by itself: its own words, each quoted whole, with
  one made up path as a last word, on the line after a program no reader knows (`ASKS`) handed
  the same path. The reader reports a script or a tool only when it is handed an argument, which
  is why the path is added. The command is followed by a reading when the reader answers a run for
  it, a write it cannot name, or text it could not read. The line before it is the control: a
  reader that answers no run for a program it cannot know has not read the text the way the mod
  relies on, and then every command is followed by a reading. A command the reader reads as only
  reading (`ls`, `cat file | grep word`, `git status`) is followed by none, and neither is a sum
  the shell works out.
- **What a reading is.** `git --no-optional-locks -C <root> status --porcelain -z
  --untracked-files=all`, once for each checkout a command of the call ran in, with the time
  limit every git call of the guard has (`GIT_MS`). `-z` gives each name as it is on disk and a
  rename by where it went. `--untracked-files=all` names each new file, where git's default names
  only the new folder. `--no-optional-locks` keeps git from writing the index, which
  `tests/test-bigger-is-better-unseen.sh` holds byte for byte on a real checkout. A file git
  ignores is not listed, and a file under the checkout's `.claude` is left out as it is for any
  write.
- **A change is recorded once.** What a reading listed is kept by subject under the state key
  `listed`, for the `LISTED_SUBJECTS_MAX` subjects read last. It is written on the watcher's one
  chain, a call after a call, so no two writers meet. A reading logs the files that are neither
  judged already in this session nor in the subject's listing before it. So a file a pass covers
  writes no line, a file logged once is not logged by the next command, and a command that
  changes nothing logs nothing. One reading writes one `unseen-change` line: `count`, `made`
  (how many of them are new files), `first`, the first five names, the agent, and `ms`. Under a
  small edit exemption each file counts against the bar, with no lines.
- **A merge is followed by a reading too.** mod-kit's reader does not read `gh pr merge` or the
  merge helper as only reading, which `tests/test-bigger-is-better-unseen.sh` holds on the real
  reader. So after a merge git status is read in the session's checkout and, where a `cd` ahead
  of the merge moved it, in the checkout the merge ran in, each judged against its own pass.
  Every reading of a call is made ahead of its merges, so what the call left is judged against
  the pass the merge then ends, never as a change made after that pass ended.
- **A checkout's first reading in a session** has no listing before it, so it logs every file git
  lists that this session has not judged, a change made before the session among them, and
  marks the line `first: true` so a reader of the log can leave such lines out. No reading is
  made at a session's start to compare the first one with: a session's commands run in checkouts
  it was not started in, so a start could not know which to read.
- **A reading that cannot be made** writes `unjudged`, says the guard's own failure to Dan, takes
  no file as seen and leaves the listing as it was, so the next reading starts from the same
  place. That covers git failing, git still running at its time limit (Claude Code ends the
  program and rejects the call, as the
  [record](#what-was-measured-of-the-watchers-reading) has it), a list Claude Code cut short, and
  more than `LISTED_MAX` changed and new files, where the line says to have git ignore what is
  generated there.
- **What it costs**, each figure from the
  [record](#what-was-measured-of-the-watchers-reading): one reading took 11 to 24 ms at the
  median on the checkouts of one Mac and 125 ms on a made up checkout of 50,000 tracked and
  60,000 new files, after the call has returned. About a third of recorded Bash calls are
  followed by one, where a quarter were.
- **What is still not seen.** A script run with `.` or `source`, `python3 -m <module>` and
  `awk -f <file>`, which mod-kit's reader reads as only reading. A change made by anything but a
  command of this session (another session, an editor, a background job): it is logged at the
  next reading as if the command before that reading had made it, and never if no reading
  follows. A file changed again after it was logged, and a file changed and put back between two
  readings. A change a script makes in a checkout other than the one it ran in. A file another
  server's tool wrote under a key not ending in `path` is not judged at that call; it is logged
  at the next reading. And the last commands of a headless session on a model that answers at
  once: the session ends before they are judged, which is true of every line the watcher
  writes.

### What was measured of the watcher's reading

Measured on Claude Code 2.1.335, on one Mac of 18 cores with other sessions building and testing
on it, at a load average of 7 to 11. The figures are in
`payload/mods/bigger-is-better/tests/measured-4206.txt` and the sessions' own lines in
`payload/mods/bigger-is-better/tests/live-run-4206.txt`.

- **One reading.** On nine real checkouts of 103 to 4,774 tracked files, nine readings each, the
  mod's git call took 11 to 24 ms at the median and 27 ms at the most; the call it replaces took
  11 to 15 ms at the median. On made up checkouts, nine readings each: 18 ms at the median with
  5,000 tracked files and 100 new ones, 77 ms with 50,000 tracked and no new ones, 81 ms with
  50,000 tracked and 5,000 new, and 125 ms (123 to 144) with 50,000 tracked and 60,000 new.
- **How many commands.** Of 3,756 recorded Bash calls from the 400 newest transcripts of that
  Mac, 1,011 (26.9%) were followed by a reading under the rule #4179 built and 1,260 (33.5%) are
  under this one; no call lost its reading. Asking the reader about each command of a call took
  0.07 ms at the median and 1.14 ms at the most.
- **In real sessions**, headless, on a scripted stand-in model, each on a scratch repository
  with no pass. `./gen.sh`, `bash ../change.sh` and `python3 gen.py` each wrote one
  `unseen-change` line naming the files it changed and made, a new file by its own name; a
  second `./gen.sh` and four commands that only read wrote none. A checkout changed before the
  session wrote one line with `first: true` at its first reading. Four new files a script made
  under a small edit exemption wrote `exemption-crossed`. A subagent's script wrote a line with
  the subagent's id. NotebookEdit was judged at its call. Another server's tool that names its
  file under `file` wrote nothing at its call, and its file was logged at the reading after the
  next script. 6,000 new files wrote `unjudged` and an error at each of two readings. 4,990 new
  files with 3,092,693 bytes of names were read whole and logged in one line 81 ms after the
  call returned.
- **A program still running at its time limit.** `$.process.run` rejected, with "aborted: still
  running after 300ms" for a limit of 300 ms, 323 ms after it was called, and handed back
  nothing the program had printed.
- **A session that ends at once.** The same sessions with no wait between their calls, on a
  stand-in model that answers in milliseconds, wrote one line among eight sessions whose
  commands had all changed files: each ended before its last command was judged.
- **Loading.** In the mod's test engine, an exported function that takes `$` and reads state by
  a reference kept in a constant stopped the whole hooks module loading once no hook's code
  called it.

### Which tools load up front (#4411)

A tool shown in full at the session start costs its description and schema on every request of
every session, subagents included. A tool registered deferred costs only its name in the deferred
list, and a session loads it with ToolSearch before its first call. `UP_FRONT` in
`hooks/feature.ts` is the one list of the tools shown in full; `register.ts` registers every
other tool of the mod deferred, so a feature never sets this itself.

- **Shown up front: `offer`, `claim` and `result`.** Each is named mid turn by the guard itself,
  where a session has no reason to search first: `offer` by the refusals of claim, release and the
  design tool and by its own picker refusals; `claim` by the dispatch tool's answer, which makes it
  a dispatched agent's mandatory first call, and by the release refusal; `result` by the merge
  hold. Outside this mod, goal-box's `goal_accomplished` (#1708) and area-check's `decide` (named
  by the first edit hold) stay up front for the same reason.
- **Loaded on demand: `cover`, `dispatch`, `design`, `urgent`, `release`, `pairing` and
  `exempt`.** Dan approved each by name on 2026-12-04 (#4411). A refusal or hold that sends a
  session to one of them says how to load it in the same sentence: the design tool's refusal of a
  design with no how far round names `exempt`, the dispatch refusals name `urgent` and `release`
  through `loadFirst` in `hooks/feature.ts`, and the review's call line names `pairing`. Every skill sentence that names one of them says to load it with ToolSearch, which
  `tests/test-bigger-is-better-skill.sh` holds across every Markdown file under `payload/skills`
  and `payload/CLAUDE.md`, reading the list from `UP_FRONT`. Together they were 7,826 of the
  19,126 characters the twelve up front mod tools loaded at each start, as measured for #4411.

A new tool of the mod is deferred unless it is added to `UP_FRONT` with its reason here.

### Questions built from parts, read first (#4375 part 1), built 2026-12-04

Dan picked "Bigger: every guard picker (Recommended)" on 2026-12-04: every question the guard
asks outside the two version offer is to be answerable from the picker alone. It ships in two
parts so that readers ship before writers: this part reads the new format and writes none of it,
and the second part, which turns the writers on, merges no sooner than a day after this one is
installed on both Macs. What is live after this part:

- **No picker Dan sees changes.** Every question the guard asks is worded and stored as before.
- **Picker manners writes a question the guard owes onto no issue.** Above, under Picker manners.
- **One constructor.** `hooks/asked.ts` builds a question from parts (what it is about and the
  day, the facts, one question, two to four answers each saying what it does, and later a
  recommendation with one line of why, typed entries with their replies, a wording number and
  when it was last asked), never from a finished text. Two functions make text from the parts:
  the dialog text, and the record text, which holds no typed words, no reply and no why. How
  the dialog text is laid out, and the rows each part gets, is the second part's ("The four
  result pickers, asked from parts" below). What a stored question may hold is wider than what
  the dialog draws (a reply up to 2 rows and a recommendation up to 3), so a question written
  by either part reads under both.
  It never throws: a question that cannot be worded comes back as a fault that says why.
- **Format 4 of a stored question is read.** `readOwed4` reads a question of any kind built from
  parts, with what a list calls it, and an answer that names the wording Dan answered at and the
  answer recommended. A session on this version lists, asks and records an answer to one the
  second part writes, and its decisions line and night note take the record text.
- **The record beside a result is read.** `resultAsked:<offer>`, under its own format 1, holds
  the about line, the judge step's question and Dan's answer to it, and the words he typed at
  either step; `readResultAsked` reads it. The result's own format and the merge hold that reads
  it are unchanged.
- **A check of who writes a question.** `tests/test-bigger-is-better-asked.sh` lists every
  caller of `owe(`, every write of a question under a format number and every `header:` in the
  mod's hooks against a named list (the two version offer, owner #4364; the parts a feature
  hands the constructor and the two places that keep what it built; each picker not moved yet
  with the issue that moves it), and fails on a line not listed and on a listed one gone. While
  this part was the newest it also failed on any write of format 4 or of the record beside a
  result; the second part took that rule out when it turned the writers on.

### The four result pickers, asked from parts (#4375 part 2), built 2026-12-05

The second part turns the writers on for the four questions a result asks: a result the guard
cannot judge (live, and not live yet) and a result short of its promise (live, and not live
yet). The deleted file and pairing questions moved after it, under #4402 (the section after
this one), and the deeper fix and on return questions under #4403 (the section after that),
which left no picker on the check's list of pickers not moved yet. The
settled design is `docs/design/bigger-is-better-results.html`, with the seven sample questions
it is drawn from in `docs/design/bigger-is-better-results.fixture.json`. The design was settled
on 2026-12-04 as the table #4364 made, each fact a padded row with a rule between facts, before
#4501 merged. What is built draws the same parts in the same order as labeled lines (below),
and the page and its fixture were redrawn to match on Dan's answer: he chose "Redraw it
(Recommended)" on 2026-12-06, which #4545 records. No design round was run. Each decision that
changed (D7, D12 to D15, D19 and D20) keeps what it said before in its reason, and the rest are
as they were. Its idiom on rows now says what he typed, the reply and the recommendation take
one row each, as he decided on 2026-12-05, where it gave the plan's older limits: he chose
"Change it to one row (Recommended)" on 2026-12-06, and the idiom keeps what it said before.
The mod's copy of the fixture, `tests/bigger-is-better-results.fixture.ts`, is the
design's byte for byte (`tests/test-mods-fixtures.sh`); `tests/question-layout.test.ts` and
`tests/asked.test.ts` draw each sample from its parts and compare it to the character; and
`tests/test-mod-question-layout.sh` holds the page to its seal, to his answer and its day, to
decisions that name no table and no rule, and to carrying that fixture in its frames. The page's
builder draws no frame whose question is not the fixture's, so `make-settled.py` writes no page
whose frames and fixture disagree.

- **What Dan reads, top to bottom.** Where he typed at the last asking, his words and the
  session's reply, a row each. Then the sentence that asks, which names the job and says where
  it stands ("The bigger version of <the offer's subject> is not live yet: did it meet what it
  promised?"), at most two rows; a job whose offer holds no subject, or is gone, is named by its
  branch and project. Then the facts, each one line: the day he picked the bigger version
  (the day the result was recorded where the offer no longer says), then "Promised: ..." and
  "Measured: ..." ("Estimated: ..." for a result recorded as an estimate). Last, nearest the
  answers, "Recommended: <label>. <why>" on one row. One blank line stands between each two of
  those parts, each fact a part of its own, drawn by `partsText` of mod-kit's
  `hooks/questionlayout.ts` (#4501): no column, no rule, and no line wrapped by the guard, so
  the terminal and the phone each wrap a long line for themselves. A run of white space in
  anything drawn is one space. The recommended answer is the first option and
  carries "(Recommended)". Descriptions are sent empty: each label says what the answer does.
- **Rows** (Dan, 2026-12-05, recorded on #4375: a typed entry, the reply and the recommendation
  take one row each, cut with a mark; the sentence is cut with a mark past two rows). Nothing of
  the question may scroll off the top: in a window 24 rows tall the dialog hides its own four
  rows first, so the question text gets 16 rows with two answers, 15 with three and 14 with
  four, and `asked()` refuses parts that would take more. A fact is never refused for its
  length: the facts are cut to the rows the window leaves, and the first cut tried is at the
  most rows a window can hold, so the work of drawing does not grow with how long a fact is
  (for one of 200,000 characters the picker is measured about once a row of that window at
  most, counted in `tests/asked.test.ts`).
  The blank lines never take a row from a fact and never refuse a question, which is the rule
  #4501 set for these questions: the facts are cut against the text with no blank line in it,
  and the blank lines are then drawn the first of three ways that still keeps the first row in
  the window, the row of a recommendation counted whether it is given yet or not. Those are
  between every two parts; with the facts closed up, so a blank line stands only under what he
  typed, under the sentence and over the recommendation; and nowhere. The table took a row for
  every rule whatever the facts needed, so a fact now gets the rows the rules took.
  Counted by the code's own `pickerRows` in
  `tests/asked.test.ts`: the longest judge step, asked again after he typed, takes 16 rows with
  no blank line and "Promised" and "Measured" at five rows each (both whole, at six rows each,
  on a first asking), and the longest decide step asked again takes 9 with a blank line between
  each two parts. Eight facts of a row each always keep their row. This replaces the first
  part's rule that the about line and the facts could scroll off: the settled design puts the
  sentence first.
- **In format 4 as the first part defined it, with no new field.** `about` holds the job and
  where it stands, `question` only the asking clause ("Did it meet what it promised?", "What
  now?"), and the drawer joins the two into the sentence. `facts[0]` holds the day. Each answer
  still carries `does`, which the record text and a session on the first part use, so
  `<label>: <does>` is held to one row (`tests/results.test.ts`). A session still on the first
  part draws the same stored question in the first part's layout and can ask and record it.
- **A recommendation comes first** (R4). A question built from parts is asked only with the
  session's recommendation on it. `mcp__bigger-is-better__recommend`, for the main session only,
  takes `question`, `why`, `reply` and `recommend` in that order, keeps the answer recommended
  with its one line of why at the question's next wording number, and hands back the input that
  asks him. It loads on demand, so every sentence naming it says to load it with ToolSearch.
  The hook on AskUserQuestion refuses a question with no recommendation, and one whose newest
  typed entry has no reply, naming the tool, the answers and the question as it stands. The
  tool refuses a `why` or a `reply` the dialog would cut, saying how many characters its row
  leaves. A recommendation is replaced before the question is first asked with it, or after he
  types at it, and never while it stands asked and unanswered.
- **The wording number** (R11). Each recommendation raises it. That a question is being asked
  is written before the dialog opens, and his answer is recorded with the wording he answered
  and the answer that was recommended. An answer to a wording that was replaced while the dialog
  was open is recorded nowhere, and the session is handed the question as it now stands.
- **Typed words** (R6, R7; Dan, 2026-12-04, for these pickers: "These ten pickers only
  (Recommended)", every other picker keeping #1145's rule). Typing is never a choice. His words
  are kept with the question in the mod's store, the newest three entries, each cut at 300
  whole characters with a mark, and the next asking opens with the newest and the reply to it.
  Once he
  answers, the entries are copied to the record beside the result, which outlasts the question.
  They are written to no record file: the decisions line for typing (`owed-typed`) says only
  which question and which step, the answered line counts the entries, the night note and the
  decisions line take the record text, and picker manners writes nothing for the owed source.
  The store is this Mac's own. The copy kept beside a result is shown to him by the guard's own
  reader at a session start (#4402, "The reader of what he typed" below); the weekly review
  reads record files and never the store, so it counts the times he typed. The line he
  is shown when he types comes from mod-kit's `typedAnswer` with `kept` set, the one option
  added there: it says what he typed is kept with the question and counts as no choice. Every
  other guard leaves the option out and still says a typed answer was not recorded.
- **Two steps where the guard cannot judge** (R5). Since #4552 that is only a result an earlier
  version stored not judged, or one whose promise holds no word to quote ("A promise in words,
  judged from its parts" below). First only whether it met what it promised:
  "Yes, it met it" (with ", let it ship" before the job ships) or "Partly or no, ask me what
  next". Yes settles the result. Partly or no records his judgment and owes the second step at
  once, "what now?", with the day he judged as its one fact and the three answers a short
  result has. A result short by its number is the second step alone, with the figures. Before
  the job ships the three are "Keep building until it meets it", "Ship it as it is" and "Ship
  what I asked for instead"; after, "Close the gap, two versions first", "Keep it as shipped"
  and "Roll it back, two versions first". The ids recorded are the ones the hold already read
  (`keep-going`, `ship`, `fall-back`, `keep`, `roll-back`, `met`), with `not-met` new.
- **Where the judge step lives.** Its question's id is kept only in the record beside the
  result (`resultAsked:<offer>`), with his answer to it, and never on the result: the result's
  own `question` field is read by code that copies any answer of it onto the result as final.
  Only the decide step's id goes on the result. The record beside a result is removed with it,
  and when a new result for the same offer replaces it, whatever the new one's verdict: a
  judgment he gave was of the result replaced, so it is never carried on as one of the new
  result, whose own judge step writes a record of its own once its question is kept.
- **A question already waiting is converted in place** (R9). A result question stored whole
  under format 2 is rewritten as one built from parts, under the same id, by one write over the
  version it was read at, at a session start, at a merge and before the dialog opens. For a
  result the guard could not judge the record beside the result names the question first, then
  the result lets go of it, then the question is rewritten, so a write that stops between two
  of them is finished by the next call. An older question he already answered settles its
  result as it did then and is never rewritten. Parts that make no question leave the older one
  as it is stored, where it can still be asked and answered.
- **The merge hold fails closed for a result that waits on him** (R10, R13). The hold stands at
  the judge step and at the decide step, and whatever fails while the guard reads, converts or
  owes the question of such a result is a hold of its own (`question-unread`, with a
  `merge-hold-unasked` events line), never a merge let through. A failure before the guard
  knows a result waits (GitHub not answering, a merge command it cannot read, a store it cannot
  read at all) still passes the merge with a line to Dan, as before.
- **A store that fails to hand over the offer is not an offer that is gone.** A question, and
  the record beside a result, take the branch and project for a name only where the store
  answered and the offer is gone or no longer reads (`OfferUnread`, which `storedOffer` throws
  for what does not read). A read the store fails is thrown on, so nothing is worded, rewritten
  or copied under the branch's name, which a stored question would keep after the offer reads
  again: a session start says the failure and lists the result as it was, the dialog is refused
  with the advice to send it again, what follows his answer is said to wait for the next
  session start or merge, and the merge of a result that waits on him is held as
  `question-unread`. The offer is read only where a question is owed again or a record beside
  a result is first made, so a question that still stands is asked whether or not its offer
  can be read. Each case is in `tests/results.test.ts`.
- **The result is written before its question.** The result tool keeps the measurement first
  and owes the question after, so a question that cannot be worded loses no measurement, and
  the tool says so; the merge hold then owes it again.
- **Who calls whom.** `hooks/owed.ts` cannot import `hooks/results.ts`, which imports it, and
  the plugin check does not let `$` go into a function that is not declared at the top of a
  file or imported, so a registry of callbacks was ruled out. The results feature is registered
  ahead of the owed one and has its own hook on AskUserQuestion around owed's: it converts an
  older question before the dialog, and after owed's hook has recorded the answer it carries a
  judge step on to its decide step.
- **The weekly review** (R12, R14) counts the answers given to a recommended question and how
  many he chose as recommended, with the judge step's two answers apart, and the times he
  typed. A question built from parts is dated from the moment it is kept, like every worded
  question, so one left a day prints as unanswered for over a day.

### A promise in words, judged from its parts (#4552), built 2026-12-07

`hooks/promise-parts.ts` and `tests/promise-parts.test.ts`, wired in `hooks/results.ts`. Before
this a result was judged only where the promise and the call both carried a number, and every
other result was stored `unjudged` and asked of Dan in two steps, with its merge held until he
answered. On the personal MacBook 7 of 18 stored results went that way between 2026-12-03 and
2026-12-06, and Dan answered met on all 7: 5 had a promise in words, and 2 had a promise with a
number and a call that left `number` out.

- **A promise with a number needs the number.** A measured or estimated result that leaves
  `number` out is refused, and the refusal names the target, its unit and its direction.
  `parts` sent for such a promise is refused too: the number judges it.
- **A promise in words is judged from `parts`.** The session that records the result splits
  the promise into 1 to 12 parts. Each holds `quote`, words of the promise, `mark`, `met` or
  `short`, and `evidence`, what was measured or read for that part and where. Every part marked
  `met` is `met`: nothing is asked and the merge is not held for the result. Any part marked
  `short` is `short`, the one question a short result always asked, and its facts are the
  promise and the parts marked short, a row each with its evidence, under a row that says the
  marks are the session's.
- **What "the parts cover the promise" means.** A word is a run of letters and digits, with an
  apostrophe, a period, an underscore or a hyphen kept where it sits inside one. Case and the
  kind of apostrophe are not compared, and punctuation between words is not counted. A quote
  must be words of the promise in a row, in the promise's order. A word of the promise is
  covered where a quote stands over it, counted by place and not by spelling, so a clause that
  repeats words quoted elsewhere is still its own. Every word must be covered but for six that
  join two parts and claim nothing: a, an, the, and, or, but. "No", "not", "never", "every" and
  "only" count like any other word, since leaving one out turns the promise round.
- **What is refused, and never asked of Dan.** No `parts` for a promise in words; a part
  missing its quote, its mark or its evidence, or with evidence the dialog could not show; a
  quote that is not words of the promise, or holds only the six words; and parts that leave
  words of the promise out, which the refusal names as the promise writes them. Nothing is
  stored on a refusal, so the merge stays held for want of a result and the call is sent again
  whole.
- **What the guard does not check.** Whether the evidence is true, and whether the split is a
  fair one: the session grades itself. So the line Dan is shown says "as the session marked
  each part" and lists each part with its evidence, the `result` line in `decisions.jsonl`
  carries the parts, and the skill tells the session to mark a part `short` when it cannot show
  it was met. This changes when the merge hold lets a job through, from Dan's answer to the
  session's evidenced marks, so it is a change to what a safety control decides.
- **The format stays 1.** `parts` is one more field of a stored result, there where the
  verdict came from them, and a result without it reads as it always did. The reader refuses
  parts whose marks do not go with the verdict. A new format was built first and taken out: a
  session still running the guard as it was reads format 1 alone, throws on any other, and a
  failure while a merge is judged passes that merge unheld. It ignores a field it does not
  know, so it holds for a result short by a part as for any short result.
- **What the two step question is still for.** A result an earlier version stored `unjudged`
  is still asked about and still holds its merge, by the same code as before. The only new
  result stored `unjudged` is one whose promise in words holds no word a part could quote,
  which would otherwise be refused for good.
- **Measured.** The 7 stored results were replayed through `judged` on 2026-12-07, read only.
  As the calls were sent then, 0 of 7 are judged and 7 of 7 are refused (5 for parts, 2 for the
  number). Sent again as the refusal asks, with the number the stored sentence states or with
  the promise split and each part's evidence taken from the result's own stored text, 7 of 7
  are judged met with no question, the answer Dan gave each time. The splits were written by
  the builder, so this shows the rules can judge those promises, and says nothing yet about how
  sessions split in practice.
- **Not built.** The weekly review counts a result met from parts with every other met result.
  Counting them apart, so a rise in self graded results is seen, is not part of this change.

### The deleted file and pairing questions, asked from parts (#4402, stage 1), built 2026-12-06

The second change of the plan on #4375, under the version Dan picked there on 2026-12-04,
"Bigger: every guard picker (Recommended)". Three more questions are built by the one
constructor in `hooks/asked.ts`, kept in format 4 through `oweAsked`, asked only once the session
recommends, and answer what he typed at the next asking: the deleted file question
(`removalParts` in `hooks/results.ts`) and the two pairing questions (`exemptParts` and
`switchBackParts` in `hooks/pairings.ts`). Everything the section above says of a question built
from parts holds for them. The reader for the words he typed is the last bullet here.

The settled design is `docs/design/bigger-is-better-questions.html`, with the seven sample
questions it is drawn from in `docs/design/bigger-is-better-questions.fixture.json`: these three
and the four #4403 builds (the deeper fix and the three on return questions). It was settled on
2026-12-04 with rules across each question and a table on one, before #4501 merged, and was
never copied into the repository. Dan chose "Redraw and add it (Recommended)" on 2026-12-06,
which #4402 records, and no design round was run: the page draws each question as labeled lines,
these three as the guard lays them out and #4403's four as settled. Each decision that changed
(D4, D8, D9, D11 to D13 and D21 to D27) keeps what it said before in its reason, and the rest are
as they were. The mod's copy of the fixture, `tests/bigger-is-better-questions.fixture.ts`, is
the design's byte for byte (`tests/test-mods-fixtures.sh`). `tests/pairings.test.ts` and
`tests/results.test.ts` hold the three samples built here to what the guard draws for them, to
the character, and `tests/question-layout.test.ts` draws all seven from their parts.
`tests/test-mod-question-layout.sh` holds the page to its seal, to his answer and its day, to
decisions that name no table and no rule, and to carrying that fixture in its frames. The page's
builder draws no frame whose question is not the fixture's, so `make-settled.py` writes no page
whose frames and fixture disagree.

- **The stored format is unchanged** (Dan, 2026-12-06: "Keep the format (Recommended)"). Each
  of the three reads "what: question", as a result question does: "Upkeep jobs on config and
  tooling: stop asking you to pick a version for them?", "The bigger version of <the offer's
  subject>: let it delete 2 files it never said it would remove?". A session that has not
  reloaded reads and asks the same stored question.
- **One fact with a row per file** (Dan, 2026-12-06: "Change the builder (Recommended)").
  `rowsFact` in `hooks/asked.ts` joins the rows of one fact inside the fact's own text, a line
  separator and a line break between two rows, so no field is added and code that knows no
  such fact draws it on one line. The constructor draws each row on a line of its own with no
  blank line between two rows, cuts a list to the rows the window leaves and ends a cut list
  "(N more cut)", and the record text keeps every row.
- **The deleted file question.** It opens as a result's question does, with the offer's
  subject (the branch and project where the offer holds none) and the day he picked. Its facts
  are that day and the files, a row each. It asks "Let it delete N files it never said it would
  remove?", and the answers are "Delete it" or "Delete them" and "Put it back" or "Put them
  back". Under an offer of format 1, which lists no file by path, it asks "Let it delete N
  files?" and a fact says the offer listed no file by path and what it said it removes.
- **The pairing questions.** A pairing is about no job, so each opens with the pairing in words
  ("New feature jobs on customer screen"). The exempt question says his picks for those jobs up
  to today, or that he has picked no version for them, and asks "Stop asking you to pick a
  version for them?" ("Stop asking, build as asked", "Keep asking each time"). The switch back
  question carries the day he decided and how many of the jobs were built as asked since, and
  asks "Ask you to pick a version for them again?" ("Ask again each time", "Keep building as
  asked"). His answer is written to no issue: the guard's own record is enough (Dan,
  2026-12-04, "1.1 Its own record is enough (Recommended)").
- **Converted in place** (R9). A deleted file question waiting in format 2 is rewritten under
  the same id at the next merge and before the dialog opens; a pairing question when the
  pairing tool finds it waiting and before the dialog opens. Neither is rewritten at a session
  start. One he already answered in its older words settles as it did then. A pairing question
  whose pairing no longer stands as it asks is left as it is stored. `pairings` is registered
  ahead of `owed` so its hook on AskUserQuestion converts before owed's reads the question.
- **The merge hold fails closed for a deleted file** (R13). `removalJudged` used to run
  outside `jobJudged`'s handling, so a failure there let the merge through and dropped every
  other hold of the job. Now whatever fails while the guard keeps, reads, converts or words
  that question is a hold of its own (`question-unread`, with a `merge-hold-unasked` events
  line) while the pull request still deletes a file he has not allowed, and the job's other
  holds stand. A deleted file question that does not read leaves the result's own question
  asked. A question kept that its result then cannot name is taken back. Where the pull
  request deletes no such file, the failure is said and nothing is held.
- **A judge step counts only for the result it was written for.** A judgment given, or a judge
  question written, before the result that stands was recorded is of the result it replaced
  (`judgedBefore`). This closes the case where the store refuses both the removal of the record
  beside a replaced result and the new result's question: the next merge asks the new result's
  own judge step, never the decide step of a judgment about the old one, and never the old
  result's unanswered judge question, which is taken back.
- **A removal the store refuses is said.** `withdrawn` reads a question again when another
  write changed it between its read and its removal, and throws when writes keep changing it.
  Every caller runs it through `step`, so a question left standing is said with what that
  means (its answer changes nothing, or Dan may be asked it a second time).
- **The check's list.** `tests/test-bigger-is-better-asked.sh` lists the parts of the three
  as PARTS, fails on a list that relists a picker #4375 or #4402 has already moved, and in
  every run sees a copy fail that owes the deleted file question or a pairing question through
  `owe` again. `owe` itself had no caller left in the mod after this stage, and #4403 deleted
  it.
- **The reader of what he typed** (R7; Dan, 2026-12-06: "A reader inside the mod
  (Recommended)"). `typedShown` in `hooks/results.ts` runs last at a session start. With Dan at
  the prompt (`absence`, the reading the start's list uses: not headless, not away, not asleep)
  and no showing in the last 7 days, it lists each question of a result that holds words he has
  not been shown: the job's name and the step's question, then for each entry what he typed and
  the reply (two rows each at most, cut with the mark), then how he answered. A judge step is
  said by what it recorded ("You judged it partly or not met on <day>"), since its first label
  differs before and after the job ships; a decide answer is quoted by its label. The lines go
  through `$.ui.log` to the session's screen, and the guard writes them to none of its own
  files: the `typed-shown` events line holds three counts. Claude Code keeps what a session
  start shows in that session's transcript file, so the opening line claims only what is true
  (Dan, 2026-12-06: "1.2 Say only what's true (Recommended)"): "The bigger is better guard
  shows what you typed at N result questions, once a week. Your words stay on this Mac." It
  said before that they were "kept in its store on this Mac and written to no file". A showing
  lists at most 6 questions, the ones that waited longest first, and says how many wait for
  the next.
  - **Its record.** `typedShown` in the store, under its own format 1: when the last showing
    was and the entries shown, each named `<offer>:<step>:<the entry's moment>`, with none of
    his words. It is written over the version read before a line is said, so of two sessions
    starting together one shows them, and a write the store refuses shows nothing and is said.
    Names of entries no longer kept beside a result are dropped at the next showing.
  - **Nothing he typed is removed unshown.** A settled result is removed with the record beside
    it once it is 14 days old, and a showing can be a week or more away, so the sweep leaves a
    result whose record still holds an entry he has not been shown. A record of the showings
    that cannot be read counts there as nothing shown.
  - **What it does not show**: words at a question he has not answered yet, which stand with
    the question and open its next asking, and words at the deleted file and pairing questions,
    which are kept with the question only and go when it is removed.

### The deeper fix and on return questions, asked from parts (#4403), built 2026-12-06

The third and last change of the plan on #4375, under the version Dan picked there on
2026-12-04, "Bigger: every guard picker (Recommended)". The deeper fix question of an urgent
patch and the on return questions of a release are built by the one constructor in
`hooks/asked.ts` (`urgentParts` and `releasedParts` in `hooks/owed.ts`), asked only once the
session recommends, and answer what he typed at the next asking. `owe`, the writer that kept a
question in words a feature handed it, is deleted with its `Asking` type, so no question of the
guard is worded whole any more. Everything the two sections above say of a question built from
parts holds for these.

- **A job's record holds no words; its question is built from the record.** The urgent tool and
  the release tool still keep a record of the job in format 1, since nothing can be asked yet.
  The question is put into words from that record, in place and under the same id (`wordedAs`,
  through `ownWorded`): in the write that marks an urgent patch due (`markDue`), and for any
  record without words the first time a turn end is held for it, it is noted for the night, it
  is asked, a recommendation is taken on it, or a session start lists it. A record that cannot
  be worded is not asked or held for, and the failure is said. A record waiting in format 1, 3
  or 5 from before this change is put into words the same way, once, and keeps what its format
  held (R9).
- **Format 6** (`TIED_ASKED_FORMAT`) holds format 4's fields and the tie a dispatch writes onto
  an urgent question, so a question with parts keeps them when a dispatch ties it to an issue
  and a tied one keeps its tie when it is worded. Formats 1 to 5 are read as before.
- **The deeper fix question** opens with the patch, by its branch and repository ("The urgent
  patch for fix-export in app: build the deeper fix, now that it is merged?"). Its facts are
  the day the patch merged (the merge's own day where the guard read it, else the day it saw
  the merge), was live by its is it live card, or was declared where it is asked before either,
  and what broke. Answers: "Start the deeper fix", a new job with an offer of its own, and
  "Keep the patch" (Dan, 2026-12-06: "Shorten to 'Keep the patch' (Recommended)"; it read "Keep
  the patch, skip the deeper fix", which left a recommendation of it 26 characters of reason).
  One asked before the patch was seen to merge is worded again when it is, at a new wording
  number and without its recommendation.
- **Whether anything was built under a release is measured** (`builtUnder`): a branch an agent
  was handed under the release, a commit on the job's branch since the release
  (`git rev-list -n 1 --since=<the release's time> <branch>`), or a checkout of that branch with
  a changed file. It answers built, nothing or unknown, unknown where git does not answer or the
  branch is gone. Until Dan is first shown the question it is measured again each time it is
  about to be held for, noted, asked, recommended on or listed, and worded again where its
  words changed, at a new wording number and without its recommendation; a recommendation sent
  for the older words is refused with the question as it now stands.
  - **Built, a bigger version kept:** "The bigger version of <job>: build it as well?", with
    the day it was built, the bigger version's Risk and Recurring cost in the offer's words
    (`versionsSaid`, a read only export of `hooks/offer.ts`) and what it promises. "Build the
    bigger version too" is a new job with an offer of its own.
  - **Built, no bigger version offered:** "<Job>: look for a bigger version of it?", with why
    none was offered. An offer of no bigger version holds no name for its job, so the job is
    "the job on <branch> in <repository>" and the day's fact ends with what was asked for.
  - **Nothing built** (Dan, 2026-12-06: "Ship it, file a follow-up (Recommended)" and "Day as
    the first fact (Recommended)"): "No version of <job> was built: build which?", in lower
    case after the colon like every other question (Dan, 2026-12-06:
    "Lower case, like the rest (Recommended)"), with the day it was offered as its first fact and
    each of Risk, Recurring cost and You get for both versions, as the two version picker draws
    them. The version he chooses is his pick of the offer where no version of it takes anything
    away or deletes a file (#4556, "A pick given on return" below). It is drawn with no blank
    line between its
    parts (Dan, 2026-12-06: "Drop blank lines (Recommended)"), 11 rows where it was 16, so the
    dialog's chip stays in a 24 row window; `closed` on a question's parts says so, the
    constructor draws such a question closed up, and no other question sets it.
  - **Unknown** (Dan, 2026-12-06: "Say it couldn't tell (Recommended)"): the question is never
    worded as built. Its facts say it went ahead as he asked and "The guard could not tell
    whether it was built.", and either answer tells the session to find that out first.
- **A pick given on return** (#4556; Dan chose it as a follow up to #4403 on 2026-12-06: "Ship
  it, file a follow-up (Recommended)"). Until then an answer to the nothing built question was
  no pick, so the session made the offer again and he picked twice. Now "Build the bigger
  version" and "Build it as asked" there are written to the offer as his pick, and so is "Build
  it as asked" where no bigger version was offered (the pick that the one version goes ahead;
  Dan, 2026-12-06: "Keep it (Recommended)"), each only where no version of the offer takes
  anything away or deletes a file. "Look for a bigger version" stays no pick. The offer is then
  refused a second asking, and the session is told to claim it and build that version.
  - **Only where nothing is removed** (Dan, 2026-12-06: "Pick only if nothing removed
    (Recommended)"). The question draws Risk, Recurring cost and You get, and neither what a
    version takes away nor the files it deletes, which the offer's own picker draws. So an
    answer is the pick only where every version of the offer says it takes nothing away and
    deletes no file (`removesNothing` in `hooks/offer.ts`, over each version's `removes` and
    `removesPaths`); an offer stored before offers listed the files they delete does not say,
    and counts as one that removes something. Anywhere else the question and its labels are
    the same, his answer is kept on the question, no pick is written, and the session is told
    to make the offer again, as before #4556: he picks at the picker that shows him what is
    removed. Three places hold it, each tested alone: the words (`picksOn`, which
    `releasedParts` and `pickAnswered` both read), the hook that tells the session, and the
    write itself (`pickedAt`).
  - **One write.** `pickedAt` in `hooks/offer.ts` writes it with the write the offer's own
    picker uses (`choiceKept`), in the session he answered in, and writes the `picked` line,
    which holds the question's id (`owed`) and the label and words he read there in place of
    the picker's.
  - **Only from his answer.** The one caller is the hook that read his label out of the
    dialog's own result, after it has stored his answer on the question. A recommendation,
    words he typed, a call with other words or with answers filled in, a subagent's call, a
    dialog that closed by itself or answered for other words, and the same words asked under
    another source all end before that point. A hook cut after he answered writes no pick:
    it reads the store and says a pick only where the offer holds one.
  - **Only on the words he read.** The answer is a pick only where the question he answered
    is, word for word and in what its record says each answer does, the one the guard words
    now from the offer as the store holds it, still waiting (`pickAnswered`), and the write
    refuses an offer that is gone, answered, changed since, or without that version. So a
    question worded while its offer was gone or answered, and one worded from an offer that
    has changed since, record his answer on the question and no pick: the session is told to
    make the offer again, and an `owed-pick-none` line in `events.jsonl` says why (`gone`,
    `unread`, `declined`, `removes` where a version takes something away or deletes a file,
    `other-words`, `already-picked`, `answered-otherwise`, or `not-written` after a cut).
  - **What its record says.** While the offer waits and removes nothing, each of the two
    answers says "recorded as your pick on its offer" in the question's record text, which the
    night note holds before he answers; with no offer waiting, or one a version of
    which removes something, it says "offered to you again first, for your pick", as before.
    The dialog draws neither, so no question or label Dan reads changed.
  - **What the record of his answer says.** The question's record text says what an answer
    does before he gives it, and the pick is written after his answer, by a write that can
    find the offer gone, answered or changed. So the `owed-answered` line is written once
    `pickTold` knows what came of the answer, and says that in the line of the answer he chose
    (`answeredText`): "recorded as your pick on its offer" only where the pick was written
    from it, "already your pick on its offer" where the offer held that pick already, "no
    pick, as its offer holds another pick of yours" where it held the other, and "offered to
    you again first, for your pick" in every case the session is told to make the offer
    again. An answer he did not choose that the question worded as his pick reads "not
    chosen". The `picked` line holds the same text. A hook cut before the line was written
    leaves it to the catch, which reads what came of the answer from the store and writes no
    pick.
  - **His answer first, then the pick.** The answer is stored on the question by a write only
    one dialog can win, and the pick is written after it. A pick the store does not keep is
    said as the guard's own failure, his answer stands, and the session is told to make the
    offer again: the failure costs him one more pick and never builds on a pick he did not
    give. Where the offer was already answered through its own picker, nothing on it is
    changed: the same version is said as the pick it holds, and another is said to him with
    both answers.
  - **Not built:** showing the offer's other facts in the question (what each version takes
    away or deletes, its size and its safety controls). The question draws Risk, Recurring
    cost and You get, as #4403 settled it, so a pick given there is given on those three, for
    versions that remove nothing. Each version's size and the safety controls it touches are
    shown only at the offer's own picker and do not decide whether an answer is the pick.
- **An answer the store already holds counts as recorded** (#4553). Two sessions can each have
  a dialog open on one question, and Dan answers both. Until this change the second dialog's
  write found an answer there, threw, and told its session that his choice "is not recorded"
  and to ask him again, whichever answer the store held. On 2026-12-06 it held the same one
  (Ship as is, written about 10 seconds earlier by the other session's dialog), so the merge was no
  longer held while the session was told the opposite. The same refusal stood at every write of
  an answer of his, so all three now tell the two cases apart:
  - **A question the guard owes him** (`recorded` in `hooks/owed.ts`: a result's steps, the
    deeper fix, on return, a pairing). The same choice, of the question in the words this
    dialog drew, is said as "Recorded on <id>", with a sentence that the question already held
    it. Nothing is written to the question, its first answer keeps its time and session, and
    no second `owed-answered` line is written. One `owed-answer-stood` line goes to
    `events.jsonl`.
  - **The offer's own picker** (`recorded` in `hooks/offer.ts`). The same choice on the same
    offer, a pick or Look for a bigger version, is said as it would be had this dialog written
    it, with a sentence that the offer already held it. Nothing is written to the offer and no
    second decisions line is; one `answer-stood` line goes to `events.jsonl`.
  - **A pick given on return** (`pickedAt` in `hooks/offer.ts`). #4556 already said a pick the
    offer held when it was read as "already your pick on its offer". An offer answered between
    that read and the write is now said the same way.
  - **Any other answer is never written over.** A different choice, the same choice of a
    question worded again since, and the same pick on an offer changed since are each refused
    as before, in the words they were refused in before, and the store keeps the first answer
    as it was written. `holdsAnswer` and `answerHeld` in `hooks/offer.ts` are the one test of
    sameness for an offer, which the on return pick shares with the picker.
  - **Not built:** a line in `decisions.jsonl` for the second dialog's answer. The line belongs
    to the write that stored the answer; where that write was cut before its line, its own
    catch writes it.
- **The list at a session start measures before it names** (Dan, 2026-12-06: "Check at start
  (Recommended)"). Each release the list is about to name is measured and put into words
  first, so git runs once for each waiting release at each start where Dan is at the prompt.
  The list says "what was built as asked ..." only where something was built, and "what was to
  be built as asked ..." where nothing was, where the guard could not tell, and where the
  question could not be put into words.
- **The weekly review counts an on return question from the day it is kept.** A `released`
  line was never counted as due, so one left unanswered never showed as overdue (R14).
- **The settled design** is the same page as #4402's, `docs/design/bigger-is-better-questions.html`,
  redrawn for these four as the guard words them. The decisions that changed (D4, D8, D9, D11,
  D12, D21 and D28 to D31) keep what they said before in their reasons. The fixture marks the
  nothing built sample `closed`, and `tests/owed-asked.test.ts` holds the four samples to what
  the guard draws for them, to the character.
- **The check's list.** `tests/test-bigger-is-better-asked.sh` lists the parts of these
  questions and the write that words a record as PARTS, and the writes of a job's own record
  under a kind of their own, RECORD. No picker is listed as not moved, and a list that relists
  a picker #4375, #4402 or #4403 has already moved fails. The scan also finds a format chosen
  between two on one line and a header set as a constant, and in every run sees a copy fail for
  each.

### A night's keep or build bigger questions, asked together (#4561), built 2026-12-06

The morning of 2026-12-06 asked 16 on return questions one picker each, and Dan chose to keep what
was built 16 times. `mcp__bigger-is-better__batch` (`hooks/batch.ts`, wired in `hooks/owed.ts`) asks
every on return question that is due, released and unanswered, with the answers "Build the bigger
version too" and "Keep what was built", in one picker under `bigger-is-better-owed:<batch id>`. The
session passes `bigger`, the ids it recommends building bigger, and `why`, one line. Up to three
questions are tick boxes with an answer that ticks none. More than three are one stated answer
("Keep all 16 as built", or "Build the bigger version of 1 and 2") beside "Choose which myself",
after which he ticks them on the morning page where there is one or names them to the session, and
the tool called again with `ticked` builds the read back ("Record it" or "Change my choice"). Past eight rows the guard also prints every row's name in the transcript
before the dialog. Each row is recorded exactly as a single pick is (`changedOwed` and the
`owed-answered` line), with what was recommended, and only from Dan's choice in that dialog: a typed
reply, a None beside a tick and a closed dialog record nothing. The batch is kept in the guard's own
state (`owedBatch`), one a session. The turn end hold names the tool where two or more such
questions are due. Inside sleep mode's morning picker the same question rides as one of its four
(`parts` in the call's metadata), and the guard records from it only where the call is, to the
letter, the one scope modes keeps. The note the guard writes for the morning carries `guard` and
`owed`, so scope modes does not also ask it as a 3.n row, which until then asked each such question
twice.

### One step helper and one program runner (#4344, with #4407's deeper fix), built 2026-12-04

Dan picked "Bigger: one shared step (Recommended)" for #4344 and "Bigger, built with #4344
(Recommended)" for #4407, both on 2026-12-04. Before it, each hook caught its own failures its own
way: gh that could not be started ended the judging of a Bash call, one checkout whose reading
failed ended the readings of the others, a turn end that failed said nothing, a merge was sized
from a reading taken before it ran, and a merge behind a folder mod-kit could not follow was read
in the session's folder.

- **`hooks/step.ts`.** `step($, doing, so, work)` runs one step and hands back its value, or the
  line it said for the failure and the failure itself. It never throws, so the step after it
  runs. `fault` says a failure found without a throw (a reading that came back with a part it
  could not read, a hook cut short). `so` may be a function, read once the step has failed, for a
  step whose work undoes part of itself before it throws (a cover, a release, a result): the undo
  runs first and the line names what it left. Every hook runs its steps through it. step.ts and
  records.ts are where the shared step lives, so `tests/test-bigger-is-better-steps.sh` scans
  every file under the mod's `hooks/` and fails on a failure said outside those two.
- **What the step scan holds, and what it cannot.** It fails on a call or import of `failed`
  outside step.ts and records.ts, and on a catch that hands its error to `fault`, or to `step` on
  the same line. It cannot see a catch that says nothing at all: the route a failure is said by is
  held, not that every failure is said.
- **`hooks/programs.ts`.** `started` is the one call of the engine's process call. A folder that
  is gone is never started in: given a folder to fall back to, the program runs there, and
  step.ts's `ran` logs `folder-gone` once a session for that folder; with none it throws
  `FolderGone`, said once a session for that folder and kept in `errors.jsonl` each time. The
  read of a pull request around a merge falls back to the main working tree of the checkout the
  merge ran in, so a worktree removed by the merge is still sized, but only where the pull
  request is named: by the merge command's own word for it, or else by the number the reading
  before the merge found. gh naming no pull request answers for the branch of the folder it runs
  in, and the main working tree is on another branch, so a merge named by neither whose folder
  is gone is not sized and that is said at the merge. A second reading that answers for another
  number than the first is not sized either, and is said. The watcher's own read of a
  merge it waits on keeps #4415's way: run from `/` with `--repo`. A program the engine cannot start by name is looked for the way the
  Bash tool finds one, in the PATH of the newest shell snapshot under `~/.claude/shell-snapshots`,
  and started by that path for the rest of the session (`programsFound` in `$.state`, kept with
  the session's id, as the folders logged gone are, so a later session looks again). Where that
  finds none either, the failure names both. Where the kept path cannot be read or written, the
  program is still looked for and run, and `ran` says the failure to keep it as the guard's own:
  the path is only a saved lookup, and a reading ended there would leave the guard holding
  nothing it reads by.
- **What each fallback gets wrong.** The program found from the snapshot is the real one, never
  the work names wrapper the Bash tool puts first on its PATH (`hooks/bin/gh`); the guard only
  reads (`gh pr view`, `gh pr list`, `gh auth token`), which the wrapper does not judge. The pull
  request read by its name in the main working tree in place of a worktree that is gone answers
  for the same repository, unless that main working tree's gh default repository was set to
  another one by hand, which the mod cannot see. A merge naming no pull request, for a job with
  no bigger pick (so read by nobody before it ran), in a worktree gone when it returns, is left
  unsized. No git question about a working tree's own files falls back.
- **Where gh is found.** Every kind of session that could be started on the work MacBook had the
  real gh on the PATH the engine was started with; a session the desktop app starts could not be
  ([where gh was found](#what-was-measured-of-where-gh-is-found)).
- **The merge is sized only once GitHub says it merged.** The pull request is read again after
  the command has returned, and a state other than `MERGED` is logged as `merge-unsized` and not
  sized. A merge whose folder mod-kit cannot follow is logged `merge-unread` with why
  `unfollowed-folder`, never read in the session's folder.
- **A command in a folder mod-kit cannot follow is read in no checkout.** Where such a command
  may have changed a file, or is a git command that can change the working tree and names no
  absolute folder, no folder stands in for its own: the call is logged `unjudged` with why
  `unfollowed-folder` and the count of such commands, and that is said once a call. A write of
  the whole call that mod-kit names no folder for is still read in the session's folder, since
  mod-kit leaves the folder out there both for a write that has none and for one behind a cd it
  could not follow.

### What was measured of where gh is found

Measured on Claude Code 2.1.337, the version installed on the work MacBook (at 2:35 PM ET on
2026-12-04) when the processes were read, at about 5:12 PM ET that day. Each session read was
started under whichever version was current when it began, which was not recorded. Only reads
were made: each running claude process's own environment (`ps -E`) and the plists of the launchd
jobs. A session started from a terminal and a background session started from one both had
`/opt/homebrew/bin`, where gh is, on the PATH the engine was started with, and so did every
launchd job's plist. The desktop app is not installed on that Mac, so a session it starts was not
measured; launchd's own PATH for an app is unset, which macOS reads as one with no gh on it.

## Not design decisions

The rounds were HTML pages standing in for a terminal. The browser window, the font and the exact
greys are idioms of that rendering, not decisions: the mod draws with the terminal's own text and
dim colours.
