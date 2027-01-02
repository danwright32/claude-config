# Design record

The README says what this tool does. This says what was tried and rejected, and where the numbers
came from, so nobody rebuilds a design that was already measured and discarded.

It is not a changelog. Everything here cost real time to learn, and most of it was previously
recorded only in a commit message, which nothing links to and nobody reads.

## Rejected approaches

### Recording what each Mac has applied as commits on the config branch

Tried and reverted. A marker commit is a commit the other Mac does not have, and the guard that
stops a Mac publishing while it is behind reads that as behind and skips every send until somebody
pulls by hand. Committing markers alongside the payload turned 27 unrelated tests red for exactly
that reason.

That guard is also the last thing that should be taught a new exception: it dropped 81 minutes of
sends on 2026-07-28 when it was wrong in the other direction.

Markers now live on their own ref, one per Mac, so two Macs can never contend for the same one and
nothing lands on the branch the guard reads. See `publish_applied_marker` in `claude-sync`.

### Keying an applied marker on the branch tip rather than on the payload

Rejected during the same work. Publishing a marker moves the branch tip, so the other Mac sees a
new commit, applies it, publishes its own marker, and moves the tip again. The two Macs republish
at each other for ever.

The marker records the payload tree instead. A marker only commit does not change that tree, so the
exchange settles after one round and then writes nothing.

### Leaving the applied marker alone on a manual push

Rejected for #511, where it was the defect rather than a choice anybody made. `.last-applied`
records which commit's payload is on this Mac, and everything that publishes upward compares
against it to tell an edit somebody made from a Mac that is simply behind. `do_send` has always
recorded it after a successful push, on the grounds that a commit made from this Mac's own
`~/.claude` is applied here by construction. `do_push` never did.

So a manual push committed, HEAD moved, the marker stayed where it was, and every path in that
commit then read as changed by the repo and not applied here. The next push held exactly those
paths back, and the repair that would have cleared it compares bytes, so a lesson written in
between made the answer no and the state became permanent. Measured on 2026-09-20: three lessons
sat unpublished across repeated pushes, each one reporting a clean send.

The record is written after a successful push, and CONDITIONALLY, which is the one place this
differs from `do_send`. That command refuses to send at all while the repo holds unapplied
commits; `push` has no such guard in front of it, so recording unconditionally would tell a clone
that really is behind that its payload is applied, and the next push would mirror this Mac's older
copy over the other Mac's newer one. The condition is `payload_fully_applied`, the same question
the marker's own repair asks, shared rather than written twice. `do_send`'s unconditional record is left
alone here, and #514 asked whether it is a hazard: it is not, because the behind check in front of
that command reconciles before the record is ever written, so the claim is true when it is made. A
file held back for a publish fault is not in that commit at all. The suite pins both, and the
section goes red if the behind check is ever removed.

### A send that keeps a file back says so

The staging holds back any path the repo has changed since this Mac last applied, and that is
right: the repo's copy is newer and mirroring upward over it reverts the other Mac. Until #511 it
said nothing. The copy loop skipped the path, nothing was staged, and `push` printed the words it
prints when there was nothing to send, so a Mac whose lessons had stopped publishing looked exactly
like a Mac with nothing to publish.

It names them now, with the remedy, and only where this Mac's copy really differs: a path the repo
moved that is byte for byte what is here has nothing waiting behind it, and naming it would put a
line on every send from a Mac that is merely behind.

It does not NOTIFY, and that is deliberate. The watcher sends on every save and this state lasts
until the next pull, so a notification here is one per keystroke for a condition the next pull
clears. The suite already held that line: the #25 control asserting an ordinary sync fires nothing
went red the moment this notified, which is the check doing its job.

The watcher has to say it too (#849). #511 made the send speak, but the watcher, which runs almost
every send, kept only the outcome marker out of what the send printed and logged "nothing to send"
whenever nothing was committed. Twice on 2026-10-06 a lesson sat held back behind that line with
the reason thrown away. A send that commits nothing because files were held now reports its own
outcome, `SEND-OUTCOME withheld <files>`, which the watcher logs as `NOT sent: <files> held back,`
followed by the send's own sentence, so "nothing to send" means only that nothing differs. Every
other line a send prints beside its marker goes into the log too, indented under the tick's summary.

### A send that catches up reports what the catch up sent (#1402)

A send has two ways into a sync: it finds this Mac behind and catches up first (#323), or its own
push is refused because the shared repo moved after it looked. Either way the sync stages, commits
and pushes this Mac's edits itself. The behind send then fell through to its own commit, found
everything already gone, and reported `nothing`; the refused send reported nothing at all, or only
the CI gate's line about the shared commit's tests, after the send over an untested commit (shipped
in #1398) had put this Mac's edit on top of it. From
2026-10-18 to 2026-10-20 one Mac's log showed receives between skipped sends and not one `sent`.

**The sync says what it did with this Mac's work, and the send reports that.** At its push step the
sync writes `.reconcile-outcome`: `published`, `nothing` (including a push of commits the shared
repo already held, which sends nothing), `push-refused` or `scan-refused`; #1398's path writes its
own kinds there as before, and a published merge of rule files after the apply upgrades `nothing`
to `published`. The lines after the first are the paths the hook suite gate held back, because the
behind catch up runs in a subshell and its own record of them dies with it. The send turns that into
its marker through `report_send_result`, the same function its direct path uses, so `withheld`,
`nothing` and `sent` mean the same thing whichever path decided them.

**The behind send no longer re-sends after a catch up that decided.** Before, it fell through to
staging and committing again, which is what found nothing; and with the gate now in the catch up
(#1403) it would also have run the gate a second time and said every held hook twice, with two
notifications for one save. Edits made while the catch up ran are not lost: the watcher sends again
for anything that arrived during a send (#262). It still asks whether this Mac is behind straight
after the catch up, whatever the catch up said, because asking repairs `.last-applied` when the
catch up's own commits moved HEAD past it, and the #514 check fails without that.

**Only for a send.** The file is written only when a send asked for it (`RECONCILE_OUTCOME_WANTED`),
so a sync typed by hand leaves nothing in the clone that nobody reads.

**Not covered:** when the sync a refused push falls back to pulls a new copy of `claude-sync` and
hands off to it (`reexec_after_self_update`), the send's process is replaced before it can print its
marker, and the watcher logs that the send did not say what it did. That is honest, rare (a race
and a tool update at once) and was the same before.

### Sending through a self merging pull request (#4675)

main's ruleset requires the `tested` commit status the tests workflow's fan in posts (#5018; it does
so once `tools/main-requires-ci.sh apply` has run), with only the admin role on its bypass list. The work
MacBook's account has write, so every direct push of its sync commits was refused with GH013 from
2026-12-05, and on 2026-12-08 seven commits were waiting in its clone. `stuck` called the refusal a
shared repo that moved, and after a failed `sync` said nothing at all, because the skipped send
record it read is cleared whenever nothing remote is unapplied. Dan chose to keep the ruleset and
send through a pull request that merges itself, from both Macs.

**One path for both Macs.** The admin Mac could keep pushing past the rule, but then the pull
request path would run only on the Mac whose sends are rarer, and a fault in it would surface days
late. `push_shared_branch`, the one push of the branch, now puts the commit on this clone's own
sync branch (`sync/<host>-<8 hex>`, named once and kept in the clone's git config as
`claude-sync.prBranch`, so two clones on one Mac never push over each other) with a lease on where
that branch stands, then finds or opens the pull request (`sync_pr_open`). It stays
the only push in the tool, which the push site scan in `tests/test-claude-sync.sh` holds; the
branch is deleted through `gh api` rather than a second push. The route comes from origin
(`send_route`): GitHub sends through a pull request, anything else pushes, which keeps every fixture
on the direct path unless it asks otherwise.

**The lease on the sync branch is a force on purpose.** The branch is this Mac's alone, and a pull
that rebases this Mac's commits onto a newer main replaces the copies the branch carried. It is
pushed only when it would carry something new: a branch that already holds this commit, or whose
merge into the main this commit was built on gives this commit's tree, is left alone, so taking in
another Mac's merge does not start this pull request's tests again. The exception is a pull request
whose tests failed or that conflicts with main: its run tested it merged with main as main was
then, so once this clone has taken main in, the same content on the new main is pushed and tested
again.

**Merged with a merge commit, never squashed or rebased.** A sync commit is a record of what one
Mac sent. A merge commit keeps each one under its own id and message, and leaves this clone's
commits ancestors of main, so the next pull finds them already there. A rebase merge would give
them new ids, and the clone would carry copies the pull has to drop; a squash would lose their
messages. The receiving side's CI gate walks main's first parent line, so a merge commit is judged
as one commit, which its own run on main tests.

**Merged by the next run, since auto merge is off.** The repository does not allow auto merge, and
turning it on is a repository setting this change does not make. So every mutating run asks GitHub
what became of the pull request (`sync_pr_advance`, at most once a minute) and merges it at the head
whose tests passed (`--match-head-commit`), and the change watcher's timer ticks on every wake while
one is open. Passed means the tests workflow's fan in check, `suite`, read by name
(`SYNC_PR_REQUIRED_CHECK`), never any check run: `deal` finishes long before `suite` has a verdict.
What main's ruleset requires is the `tested` commit status that job posts as its last step, so a
green `suite` is a head the ruleset lets through (#5018).
A pull request GitHub reports as conflicting is recorded as `conflict` at once, since GitHub runs no
checks on one it cannot merge. One a person closed is said, and its commits go out in a new one. Asking is not done by `stuck`, which takes no lock and asks nothing of the network, so
what it reports is what the last run found.

**Reported from state, not from what a run printed.** `.sync-pr` records the pull request, its
state and since when; `.send-push-refused` records why a push or a pull request step was refused.
`stuck` reads both, and the commits waiting in the clone, so a refusal is reported until a send
gets through and a failed or slow pull request until it merges. A rule refusal is said at once
(`send-blocked`); a pull request that failed its tests or whose merge was refused at once
(`sync-pr-failed`); one still open past `SYNC_SEND_STUCK_AFTER` (two hours) as `sync-pr-waiting`.
The two hours count from when the pull request opened, not from its latest commit (Dan's decision):
every send to it cancels the run in flight, so on a busy morning a pull request can wait for a quiet
spell, and that wait is what is reported. A pull request that could not be opened or read is said
at once too, as `send-blocked`.

**Assume it runs twice.** Under the sync lock one run at a time works on the pull request. A run
that pushed the branch and died before opening the pull request leaves a branch already carrying
the commit, so the next run pushes nothing and opens the one pull request; one that died after
opening it finds it open by its head branch. GitHub keeps one open pull request per head and base.

**Never merged from inside a Claude Code session.** There gh is the session's guard, whose merge
gates may refuse a merge that is fine, and a refusal would be reported as a stuck send. A run with
`CLAUDECODE` set says the pull request passed and leaves the merge to the change watcher, which
runs with no guard on its PATH and merges it on its next tick. That leaves the session merge gates
out of a sync merge, with GitHub's `suite` rule as its gate.

**Not covered:** a Mac with no change watcher running merges only from a sync typed outside a
session; its pull request is reported once it has waited two hours. A Mac asleep merges nothing
until it wakes.

### The send side hook suite gate lives where the commit is made (#1403)

`send_hook_tests` (#244, #269) was called by the send's direct path alone. The sync a behind send
catches up with stages and commits on its own, as does a typed `sync`, a typed `push`, and the
publishing of merged rule files, and #1398's send over an untested commit pushes what that sync
committed. All of them published hook edits with no suite run here. Calling the gate at each of
those sites would have left the next push site added to forget it, which is how the catch up
missed it (L370, L247), so it is called inside `commit_if_changed`, the one place any of them turns
this Mac's staged edits into a commit. A commit made earlier and pushed later went through it when
it was made.

What that costs a typed `sync` or `push` is what it already cost a send: only the suites covering a
changed hook, or a declared scan whose scope a change falls under, with verdicts reused while their
inputs are unchanged, so a typed command that changes no hook runs nothing. `SYNC_NO_SEND_TESTS=1`
skips it for one run of any of them.

A send whose own push is refused makes its commit twice, once itself and once in the sync it falls
back to, so the gate runs twice in one run. The second pass reuses the first one's verdict, and a
hold already said in the run is not said or notified again (`SEND_GATE_TOLD`), so one save gives
one sentence and one notification.

A hook held back in a catch up is not reverted by that catch up's apply: the payload keeps the
shared copy and this Mac's file differs from it, which the apply reads as an edit this Mac has not
sent (`locally_ahead_paths`), exactly as for an edit the secret scan refused.

### Designing the spill state out rather than refusing it

Considered for #513 and not done. Two refusals on the lesson minting path had no caller that could
reach them: the one that stops a number being handed out from outside its band, and the merge
declining to renumber when no number came back. Removing the states they guard, by having the
minting path always resolve its own band, would make both impossible rather than refused.

It is rejected on risk. The merge's band handling is the most delicate code here, and the same
day's work had already produced a corruption in it: a refusal swallowed by a command substitution
renumbered an entry to nothing. Keeping a fail closed refusal and proving it fires is the smaller
claim and the safer one, and it costs nothing that the design would gain.

So they are DRIVEN instead. The suite sources the tool in a subshell and calls the two functions,
using `help`, the one command that prints and changes nothing. No seam was added to the product to
make that possible, deliberately: a seam that exists only for a test is a second way for the real
path to be wrong, and the thing under test would no longer be the thing that ships.

### Judging a stale lock by whether its process is alive, and nothing else

Shipped in #25, partly reversed two hours later in #29.

Liveness alone cannot work for a folder restored from a backup: the recorded process id belongs to
a machine that is not this one, and if anything here happens to hold that number the lock reads as
held for ever and syncing never resumes. So an age ceiling was added.

Age alone is worse. A clock jumping forward (a correction, a timezone change, a wake from sleep)
makes a live lock look ancient and lets a second run start on top of a running one, which is the
collision the lock exists to prevent.

The split that survived: a lock recording THIS machine is judged by whether its process is alive,
and the clock is never consulted. Age is the fallback only for a lock from elsewhere.

The tie was broken by detectability rather than by data, and that is worth stating plainly. There is
no measurement of whether a clock jump or a restored folder is likelier here. A wedged sync
surfaces, because a sustained outage alerts. A silent collision surfaces never.

### Stopping the suite recursing with a single flag

Shipped in 45528c7 after seventeen suite processes were found spawning each other, and replaced by
#34 the same day.

A run that was already a child skipped its own subruns. It worked, but it was one flag read
correctly, and its own check had to be deleted because the child in those tests stops before ever
reaching the guard, making the assertion one that could only ever fail.

Replaced by a depth counter carried in the environment. A run past the limit refuses to start,
which closes the class rather than the instance and is reachable in milliseconds, so it can
actually be tested.

The flag itself then turned out to be the trap. It is inherited by everything a run starts, so a
grandchild read it as being about itself and ignored the section limit it was given. That is
recorded as L169 and was fixed in #37.

### Clearing the inherited flag at each spawn site

Considered for #37 and rejected, which is what the issue itself proposed. Every spawn already had
to clear it by hand, and four of them did, which is the shape of a rule that protects only the
sites that remembered it: a site added later never saw the rule (L96).

The flag is un-exported once, ahead of every spawn, so it describes the current process and nothing
else. The four hand-written clears were then removed rather than left as reassurance, because a
second mechanism that cannot fire is indistinguishable from the one doing the work.

The skip that stood in for it is gone too. #27's subruns were skipped entirely inside a filtered
run, so `SECTION_UNTIL` at or past that section quietly ran none of its checks, which are the ones
anybody iterating on the section runner would want.

### Queueing behind a run that is already going

Considered for #32 and rejected. A run that waits without saying so is indistinguishable from the
stall the issue was filed about, which is how three concurrent runs went unnoticed on 2026-08-17.

A second run refuses and names what is holding the lock, how long it has been going, and the
command that ends it. That last part is #163: the message carried only a process id for months, and
a bare pid has no visible connection to the run somebody killed minutes earlier, so an orphan
holding the lock read as a bug in the suite and cost two separate false failure investigations in
one session. A run killed from outside now kills its own children and releases the lock on the way
out, so the orphan is rarer as well as easier to recognise. The cost is real and was accepted
knowingly: a push can now be rejected because of a lock rather than because of the code.
`SUITE_NO_LOCK=1` is the escape hatch.

Revisited for #1297, and the refusal stays the default. On 2026-10-17 four builders each ran the
full runner at once, and every overlapping run got this suite back as NOT RUN, so no full run on
the merged head ever reported every suite and each was run alone instead. What #32 rejected was a
wait nobody asked for and nothing announced. So a wait is now asked for, by `run-all-tests.sh` on a
local run (`SUITE_LOCK_WAIT`, twenty minutes, never under CI), is said the moment it starts, moves
the watchdog's progress mark with the seconds waited so it never reads as a stall, ends at its
bound with the old refusal plus how long it waited, and is taken off the time recorded for the
suite. A run started by hand still refuses at once.

### Detecting a runaway by counting processes

Rejected on evidence from the runaway itself. The pile grows one process at a time, because each
run spawns the next and waits for it, so the real event peaked at seven processes and an alarm set
at six never fired once.

`claude-sync status` counts how many started independently and how deeply they are nested. A chain
of four is one independent run nested three deep, which is unmistakable, where a count of four is
unremarkable.

### A suite killing its own children from a TERM handler

Considered for #444 and rejected on a measurement. The pile of 2026-09-18 was reproduced the same
day: test-run-all-tests.sh stopped by a TERM to its own pid, which is what a caller's deadline
sends, left its runner and three fixture suites looping `sleep 3600` at zero CPU. The runner already
answers the same gap with a TERM handler, so the obvious fix was one in the suite too.

It does not work for a suite, and the reason is not obvious. The runner is sitting in `wait` when
the signal comes, which a trapped signal interrupts. A suite is sitting in a command substitution,
which it does not: bash holds the signal until the command returns. Measured while building the fix:
with a TERM trap, and equally with only the EXIT trap every suite here already has for its scratch,
the suite went on running with its child for as long as the child lived. So the handler would have
turned a suite that dies and orphans its children into one that ignores the signal outright.

What replaced it lives outside the suite: `lib/suite-deadline.sh` starts a watchdog that remembers
what the suite has started and kills whatever of it outlives the suite, and that stops the suite at
its own deadline by killing the tree under the blocked command, which is the only thing that
releases it. The fixtures that could hang for ever now hang only while the suite that made them is
alive. Both halves were watched failing before they passed.

Every suite in the repo arms it, and `test-suite-deadline.sh` fails on one that does not, listing
the suites from the runner's own discovery so the scan and the runner cannot disagree about what a
suite is (claude-config#465). Since claude-config#2330 the push asks the same question first:
`scanners-before-push.sh` judges each `test-*.sh` a push adds or changes, as the push delivers it,
through `lib/suite-arms-check.sh`, which `test-suite-deadline.sh` also calls, so a suite pushed
without a deadline is refused in seconds rather than found in CI. Arming was left to each suite for one release and only the reproduced
suite had it, which is the shape L621 describes: a behaviour each site has to opt into is a
convention until something fails on the site that did not. A fixture that copies a suite into a
throwaway tree now carries `lib/suite-deadline.sh` and `lib/kill-tree.sh` with it, because the copy
refuses to run unbounded exactly as the original does.

### Reporting any nesting at all as a problem

The first version of that report flagged every healthy machine, because one watcher is a launcher
plus the subshell it forks, and both match. What counts as normal is now measured per family. A
line printed on every status stops being read long before a real pile up appears, which is how the
seventeen went unnoticed in the first place.

### Sweeping abandoned scratch by age

Rejected for #36, which is what the issue proposed. The issue reported, on 2026-08-17, 586 abandoned directories
holding 491 MB and read them all as the suite's, because a bare `mktemp -d` produces an anonymous
name and there is nothing else to go on.

Measured before building it, on 2026-08-17: of 579 anonymous `tmp.*` directories in that folder holding 508 MB,
only 37 were the suite's, holding 475 MB. The other 542 belonged to other tools on this Mac, and a
sweep of old temp directories would have deleted every one of them.

So the scratch is NAMED at the point it is created, and swept by name from a list this tool owns.
The age floor stayed, as the second line rather than the first. The 37 already on disk carry no
name and were removed by hand once, rather than teaching the sweep to recognise directories by
peering inside them, which is a rule that would then live for ever.

The other half of that 2026-08-17 measurement is why "older than a day" was not kept: all 37 were created
within one hour and 43 minutes of each other, so a day would have reclaimed nothing at all.

### Never reading the old flat scratch location again

Rejected for #116, and it is the obvious version of that change.

Scratch used to be created directly in the temp root, so the sweep had to read the whole of it.
Measured on this Mac: 113,912 entries, 25 of them ours. #115 cut six reads of that to one and took
`claude-sync status` from 1.74s to 0.36s, measured on 2026-08-21; the read left was most of what remained, paid 270 times
by a single suite run. The cost is set by how much other software puts in that directory, which
nothing here controls and which only grows.

Moving new scratch into `$TMPDIR/claude-sync` fixes that. The question is what happens to what is
already in the old location on every Mac that has run an earlier version, and to what an
un-upgraded copy writes there during a rollout. Reading the old location on every call gives the
whole saving back. Never reading it again abandons exactly what the feature exists to reclaim, and
does so invisibly, since a leftover nobody reports is a leftover nobody reclaims.

So it is read on an interval, stamped in the new directory, defaulting to a day, and
`reap-scratch` reads it every time whatever the stamp says. Every way of failing to answer whether
it is due lands on reading it: no stamp, an unreadable stamp, an unreadable interval. What that
buys is a cost paid once a day instead of 270 times a run. What it costs is stated rather than
hidden: something left in the old location can go unreported for up to a day, and `reap-scratch`
is the way back to it that does not wait.

A one-off migration that MOVED the old leftovers into the new directory was considered and adds
nothing: finding them to move them is the same expensive read, and it would still leave nothing
watching the location an un-upgraded copy keeps writing to.

### The resident process counter (#4036)

What it does is README "The process counter"; the program is `hooks/lib/process_counter.py`. The
choices, from the plan Dan approved on #4036 on 2026-12-02 ("Approve as recommended"):

- **Resident, counting from inside itself.** A hook, a timer tick or a `ps` call is a new process,
  and on 2026-12-01 nothing new could start from 4:50 to 8:50 AM ET. A process already running can
  still read the table through libproc and sysctl. So launchd keeps one Python process alive
  (KeepAlive, RunAtLoad), installed by install-autosync from the same `agent_labels` as every agent,
  so retire removes it and status reports an out of date copy for nothing.
- **Why 300 copies.** The highest copies of one command line read on the personal MacBook were 21 on
  2026-12-02 and 22 at 00:25 AM ET on 2026-12-03 (725 processes, load average 21.8), so 300 is about
  14 times ordinary. The measured climb on 2026-12-01 was about 33 new processes a second, so 300 to
  the 10,666 limit is about five minutes, and the threshold decides false alarms rather than how much
  warning there is. The hourly log then measured it (plan step 23): in about 450 hours on the
  personal MacBook no readable command passed 161 copies, and Dan kept 300 on 2026-12-27.
- **Processes that cannot be read are not one command** (Dan, 2026-12-27: "Keep 300, leave the unread
  group out"). They were first grouped by program name, so that a runaway of half dead processes
  would show. That group is many different commands: it reached 265 in those hours, near a false
  alarm, and could hide the readable command under it. What this gives up is a warning at 300 for a
  runaway whose copies cannot be read, which now warns only at half the limit. A poll that read
  nothing cannot tell that a command has stopped, so it does not count toward ending a warning
  unless the whole total is below half the threshold. Nor does a poll in which the highest count
  plus the rise in unread processes since the warning began reaches half the threshold: on a live
  Mac something is always readable while the runaway's own copies may not be. The rise is measured
  from the fewest unread in any poll of the warning, so ones that left and others that came are not
  taken for the same. What that gives up is that a warning can outlast its runaway while the unread
  number stays high for another reason.
- **Half the per user limit as well**, so a runaway spread over many different lines is not missed.
- **Every 20 seconds.** Measured on 2026-12-03 at 00:38 AM ET while the load average was 113: 0.030 s
  of CPU per poll (median of 12, range 0.028 to 0.034), about 130 CPU seconds a day, and 29 MB
  resident. A sample at low load is still owed: the load stayed above 100 for the rest of that night.
- **The warning is a file, replaced whole.** Writing a file starts no process, so it works with the
  table nearly full; the session notice and status read it. The one Mac notification is the only
  child process, started at the first crossing while slots remain, and tried again on the next poll if
  it could not start.
- **No whole command line on disk.** A line id keyed with a per Mac secret lets two readings be
  compared without storing the line; the first word is kept only when it is plain lowercase letters
  and digits, 20 characters at most, so a token passed as an argument is not.
- **Missed run.** A dead counter is said through `claude-sync stuck`, which the per prompt sync
  notice already reads, so no new hook is needed for it (L13). Stale is ten minutes with no heartbeat
  measured from the later of the heartbeat, boot and the last wake (`kern.waketime`), so a Mac that
  slept is not reported. A failed start (program missing, no python3) is written by claude-sync,
  not by the program that failed (L561).
- **One copy at a time.** The resident loop waits on a lock file; a typed `poll` that finds the lock
  held says so and writes nothing.
- **A newer program on disk** makes the loop end itself, so launchd starts the new copy (L715), but
  never while a warning stands: losing the episode's notification state mid runaway is worse than
  running the older code a little longer.
- **Left out on purpose:** stopping or slowing any process; a daemon running as root; any Slack
  message; a warning based on how fast a line climbs; testing at the real limit.

### The daily removal of leftovers (#3235)

What is removed, and when, is README "Removing old leftovers by itself"; the rules are
`hooks/lib/keep_rules.py`. The choices behind them, measured on the personal MacBook on
2026-11-18 (notes 5.1 GB in nine days, transcripts 11.8 GB, of which agent and test runs 4.8 GB in
worktree and /private/tmp folders plus 5.1 GB of subagent transcripts):

- **Its own launch agent, written by install-autosync.** The repository already schedules through
  launchd agents that install-autosync writes from one definition (`agent_labels`), which status
  compares against what is installed, and retire removes. A third label there gets all three for
  nothing. Running it inside a sync instead would have tied it to the sync lock and to a sync that
  dies early, and a removal of gigabytes inside the lock blocks the watcher.
- **Ended is read from two sources.** The session registry alone can be wrong (a session it never
  recorded, a mod that stopped stamping), and quiet alone cannot tell an idle open session from an
  ended one, so either one keeps the folder (L345). Quiet is read from files only: a folder's own
  time moves when this job removes something in it, which would make every ended session look
  written to after its first partial run.
- **Bulky is a folder of 1 MB or more inside a task folder, or a tar file.** Measured: 475 such
  folders held 4,237 MB of the 5,142 MB of notes, and the 288 under 1 MB held 55 MB, so the
  threshold costs little and keeps any small folder of written notes. A folder that is itself a git
  checkout is kept (it may hold unpushed work); a .git deeper inside is a test fixture's repository
  and does not count, since one fixtures folder of 562 MB is full of them. A folder mostly of images
  or documents is kept and left to Dan: 26 of them, 987 MB, are photo exports and downloaded pages.
- **A folder is renamed before it is removed**, to `.keep-rules-removing.<name>`, so a run killed
  half way leaves a name the next run finishes whatever is left of it, rather than a remnant under
  1 MB that the size rule would keep for ever. A lock makes a second concurrent run stop and say so.
- **This script writes the run record, not the job**, so a job that crashes still leaves a failed
  run on record (L561); a missed run is judged from that record and the agent's install time by
  `claude-sync stuck`, a different process from the job (L71).
- **Readers of the transcripts at 7 days.** The subagent issue harvest reads a transcript within
  seconds of the agent ending; the issue spool releases a session's records after a week either way
  (CLAIM_AFTER), so a transcript gone at 7 days strands nothing; verification.py looks back 3 days;
  audit-sessions reads 14 days of top level transcripts and already skips worktree folders, so it
  loses days 8 to 14 of /private/tmp runs only; cache-usage defaults to 7 days. Shortened by it:
  agent-cap-report and wrapped-refusal-followups (subagent windows longer than 7 days come back
  short), and lesson-citations (60 days), which loses days 8 to 60 of worktree and headless sessions
  in other repositories. disk-clean's transcripts kind offers only past 90 days, unreachable since
  Claude Code's own 30, and still unreachable (L174).
- **Raised to 14 days on 2026-11-21 (#3413, Dan: "Keep 14 days").** The 7 days above were found
  cutting counts short: #3230 read one 14 day window twice, hours apart, and got 4,545 record files
  and then 4,275, because a run of this job fell between the reads, and the counts posted on #3230,
  #3323 and #3218 had only 7 to 8 days of agent and worktree records. At about 280 MB a day the 7
  more days cost about 2 GB on each Mac. Of the readers above, audit-sessions now loses nothing of
  its 14 days, and agent-cap-report and wrapped-refusal-followups come back short only past 14 days.
  What the job removes is otherwise unchanged. Counts now run `tools/record-copy.py` first, which
  reads the kinds from `transcript_files` here, refuses a window longer than the records reach, and
  copies the window to `~/.claude/state/record-copies`, so a recount reads the same set.
- **One reader states the window with every count (#5949).** The copy above was a step a count could
  skip, and three December counts did: each listed the folder itself and gave the age of its oldest
  file, a plugin's log, as its window, 261 days over transcripts kept 30 and 14. So the listing moved
  out of `tools/record-copy.py` into `hooks/lib/transcript_records.py`, which says how far back each
  kind reaches whenever it is asked for files. A kind reaches as far as the nearer of its oldest
  record and the last removal less 14 days, since an old file left behind proves nothing about the
  ones that went with its age. The counting tools under `tools/` use it.
- **The check on a script that lists the folder itself tells and never refuses (#5949).** A refusal
  was to be built only if no harmless past script would have been stopped. Of 293 past scripts that
  name the folder, the rule meets 239, and 15 of those are no count: copies of installed libraries
  and of their tests, and searches for one record. Refusing would need those told apart, which the text of a
  script does not do, or an exemption for each. `hooks/lib/count_scripts.py` holds the rule.

### A live session's scratchpad is guarded at the hand back (#4056)

The daily removal above reaches only an ended session, and a session that orchestrates for days is
never one: on 2026-12-01 such a session's scratchpad held 19 GB when the disk ran out. What it does
is README "What an agent leaves in the scratchpad" and "The low free space warning". The choices:

- **A separate guard from #3235, not a kind for disk-clean.** disk-clean judges a session from the
  outside, after it has ended, by quiet and the registry; a live session's folders are being
  written as it reads them, and only the session knows which are finished. The hand back is the
  one moment both are known: the agent is done with its folder, and the session is about to read.
- **The hand back report carries it, not a prompt hook.** A hand back that arrives while the
  orchestrating session is busy is a queued message that runs no prompt hook (475 of 843 hand
  backs in that session), so only the report itself reaches the session every time. A PreToolUse
  hook could rewrite the report (`updatedInput`), but that was not measured to work on the hand
  back tool, and a refusal there is (agent-leftovers-gate.sh has refused hand backs since #3561).
  The cost is one extra round trip for an agent when there is something to say; below 100 MB in
  its own folder and 2 GB in the scratchpad, and with the free space check answering neither 3 (under
  the floor) nor 4 (falling fast toward zero), nothing is asked.
- **Extended into agent-leftovers-gate.sh, as a second reader.** That gate already owns "what an
  agent leaves behind at its hand back" for processes; a second hook on the same event would have
  repeated its payload reading, sleep handling, spool and refusal count.
- **A hand back it cannot read is let through, saying the check did not run.** The gate reports what
  an agent left and stops nothing, and what makes a payload unreadable is not something the agent can
  change, so a refusal there would take away the hand back with no remedy (#3561).
- **Whose folder, when finished and which hand back are one question, answered from evidence.** The
  first version took a folder an agent named in any command as its own, a hand back it let through as
  the agent's end, and one count of refusals for the agent's whole life. The opening review found
  what each cost: an agent that had only listed a folder was told to remove it, a folder was offered
  as finished while a later hook sent its agent back, and a fix round was never asked. So a folder is
  owned by a write or by being the one folder the brief names, it is finished by its agent's stop
  while nobody at work names it, and the count belongs to one accepted hand back. Every doubt falls
  on the side that leaves files alone: an unread command owns nothing, and an unread folder or an
  agent with no recorded stop finishes nothing. The price is a folder nobody is asked about, which
  still counts in the total and in what is not known to be finished.
- **It never removes.** Who removes is who owns the files: the agent its own, the session the
  finished folders of its own scratchpad (L9). The refusal names what to remove first.
- **The warning rides on PostToolUse and PostToolUseFailure, not PreToolUse.** After a command
  runs, nothing a hook does can hold that command up or refuse it, which is right for a notice on
  every Bash call of every agent. The answer is reused for a minute, so the check's own readings
  are not taken every few seconds. It is a hook of its own beside the prompt's: a prompt hook's
  plain output is context and a tool call hook's is lost, so one script serving both could print
  words that reach nobody, and the scan for that (`test-hook-notice.sh`) reads a script as a whole.
- **An event says only what it measured, and reads the rest from a record.** Several events
  describe one folder or one warning (a hand back, its retry, the stop after it, a later hand back;
  a prompt and a tool call), and each is a process of its own that knows nothing of the others.
  Written as if each were the only one, they contradict or repeat each other: a stop said a report
  did not name a folder when a stop reads no report, and a tool call answered from a reading older
  than the one a prompt had just acted on. So what each event leaves for the next has one home per
  hook (the session's record in `lib/agent-scratch.py`, the hearers' records and the last reading
  in `lib/free-space-answer.sh`), every event reads and writes it, and a sentence about something the
  event did not measure is worded as what the record holds. Whether a report arrived is the one fact
  the record cannot hold: this hook runs before the others on the same event, so a hand back it lets
  through can still be refused, and the stop then kept quiet about a folder nobody had been told of.
  So the stop reads the reports that were accepted from the agent's transcript, by the same rule for
  naming a folder. It waits up to 3 seconds for an answer not yet written, since whether Claude Code
  has written it by the time the stop runs was not measured.
- **A reading that has to guess gives no owner.** The review of the first version found the same
  fault in several programs: a `-` taken for a file, an option's value for a destination, a word only
  the shell can finish for a path. Each made another agent's folder this one's, and the refusal then
  told an agent to clear it. So one function decides which word is a place, each program lists the
  options it knows, and an option outside the list gives nothing (L192).

### Keeping the test runner's boundary at one directory

Rejected for #120, and it is what the runner did for its whole life.

It discovered suites from disk rather than from a list, which is the right idea and is written into
its own header. It read ONE directory though, the one it lives in, so `tests/`, `tools/` and
`payload/skills/milestone/` were outside it. Three of those were run only because four hand written
steps in the CI workflow named them, and the fourth was named by nothing at all: 233 checks, written down
2026-08-21, that had never run anywhere, found by asking git which directories hold a `test-*.sh` rather than by
reading the workflow. The boundary WAS the hand maintained list, drawn one level up in a file
nobody opens when adding a test.

Keeping it and adding a fifth CI step was the cheap fix and it fixes nothing: the next suite is
exempt in exactly the same way. So the runner asks the repo. A directory it was told to read that
holds no suite is now a failure, because with several directories in play one of them going empty
loses a block of coverage while every remaining suite still reports green.

Two things had to come with it. A run of the whole repo now discovers the runner's OWN test suite,
which invokes the runner, so a bare re-entry is refused by name rather than by convention; without
that the first run recursed until it was killed by hand. And the score column had to read each
suite's tally rather than the last line containing the word "passed", because the sync suite prints
hundreds of per-check lines and reported its verdict as `ok: #105 even though every check inside it
passed`.

### Leaving a full test run reading its own file

Rejected for #121, and it was the state every unfiltered run was in.

Bash reads a script incrementally from a byte offset, so editing the suite while a run is in flight
makes the running shell resume at the wrong place. What comes out is not a crash: it is ordinary
looking failures in sections that are perfectly fine. Measured on 2026-08-21, three at once, in a
section unrelated to the edit, and the same run was green the moment nothing was being written.
Nothing in the output distinguishes those from real failures, and a full run takes minutes, which
is exactly the window somebody keeps working in.

The machinery already existed: a run given SECTION_ONLY or SECTION_UNTIL writes a copy into scratch
and executes that, because it has to extract sections anyway. So an unfiltered run does the same.
It sits after those two paths and before the lock, so the copy is the process that takes the lock
rather than one waiting on a parent holding it, and SCRIPT and SCRIPT_SELF are handed over
explicitly because several checks read their own source and a temp copy is not what they mean.

Doing it without a seam was considered and rejected: the two checks guarding this are only ever
seen passing, and a check nobody has watched fail is not a check. SUITE_FROM_COPY=1 skips the copy
and puts a run back in the old state, which is how both were watched going red.

### Reordering the pull failure classifier for newer git

Written, measured, and reverted the same hour, which is the reason this section exists.

When the suite first ran on a Linux runner with git 2.54, three checks about a conflicted autostash
restore failed, and the output showed the run blaming a two-Mac content conflict. The obvious
reading was that git had changed: that a conflicted autostash restore now FAILS and leaves a rebase
directory, so the content-conflict test, which comes first, had started answering for it. The fix
follows from that reading: ask the more specific question first, and read the stash before anything
aborts, since aborting destroys the evidence.

It was wrong. Measured on the runner directly, git 2.54 does exactly what the older git does: a
conflicted autostash restore prints "Applying autostash resulted in conflicts", exits ZERO, leaves
`stash@{0}: autostash` in place, and leaves NO rebase directory. Both branches of the classifier
behave identically on both versions, so the ordering could not have been the cause and the change
was reverted rather than kept as harmless.

What that leaves is the fixture, not the tool: on Linux the #22 scenario is not producing a
conflicted autostash at all, so its assertions are being answered by a different mechanism. That is
precisely the trap the fixture's own comment warns about, and it is still open.

The lesson worth keeping is the order of work. Three plausible causes were proposed and two were
acted on before anything was measured, and both were wrong: first that `claude-sync status` was
exiting non-zero and tripping the self-update gate, then that git had changed its autostash
reporting. A twenty line probe printing what git actually does settled it in one run.

### Running the suite in CI on a Mac, so it runs where it ships

Rejected for #38 on cost, after being chosen and then reversed on a measurement.

The argument for it is real: this tool only ever runs on macOS, so a Mac runner needs no porting
and tests the platform that actually matters. The argument against is arithmetic. GitHub bills
macOS minutes at 10x, the suite takes about two minutes, so a run costs roughly 25 billable
minutes. This repo took 265 commits in the fourteen days to 2026-08-17, about 19 a day, because the
watcher pushes every config edit within seconds of it happening. That is around 14,000 billable
minutes a month against a 2,000 minute allowance.

Filtering which pushes trigger a run does not save it either: at roughly 2 non-autosync commits a
day plus pull requests plus a periodic unfiltered run, it still lands near 2,250 a month, and the
filter itself is the thing L88 warns about, since the suite reads README.md and DESIGN.md and
checks every tracked file.

So the suite was made portable instead, which turned out to be two helpers and eleven call sites,
and it now runs on Linux on every push with no filter at all, for about 1,400 minutes a month at
the 1x rate, on the usage measured over 2026-08-17.

The port also found a real defect that had nothing to do with Linux. BSD `date -r ""` does not
fail: it succeeds and answers 1969-12-31. A Mac marker whose timestamp could not be read would
therefore have been reported as a confident date rather than as "an unknown date", which the
calling code already had ready and never got to use.

The GNU halves of both helpers are exercised on this Mac through stand-ins shaped like the GNU
tools, because a Mac otherwise never runs that code at all and the runner depends on it entirely.
The trap they exist for is specific: `stat -f %m FILE` on GNU means file system status, prints a
block about the filesystem and exits non-zero, so a plain `||` fallback concatenates that block
with the real answer rather than replacing it. A mutation to exactly that naive form is caught by
those stand-ins and by nothing else.

### Testing each synced file in turn for a lesson citation

Rejected for #53 on a measurement, having shipped that way with #43.

The renumber report has to say which other synced files cite a number that has just moved. The
first version walked the whole config and ran a text test plus a matcher on every file it found,
once per renumbered lesson. Against the real config on 2026-08-17 that is 800 files (747 of them
under `skills/`) at 8.4 seconds per lesson, roughly 2,400 processes. The 2026-08-17 collision
renumbered three lessons at once, so that pull would have spent about 25 seconds inside this alone,
and the watcher runs it in the background on every config edit.

One grep answers the same question: `grep -rIlE` over the same roots took 0.022 seconds. So the
scan now finds its candidates in one pass and runs the existing per-file count only on those, which
makes the cost proportional to how many files match rather than to how big `skills/` is. Measured
again after the change on the same config: 0.246 seconds against 3.235, same files, same counts.

Two things the fast path is careful about. It is deliberately a SUPERSET of what counts as a
citation, because the count strips each entry's own heading number before matching and the grep
does not, so a file whose only occurrence is its own `- **L2.` heading is a candidate and is then
correctly counted as zero. And the old walk is still reachable behind `SYNC_NO_CITATION_PREFILTER=1`
so the two can be run over one fixture and compared, rather than the fast path quietly becoming a
second definition of what a citation is (L107).

The test asserts how many files the scan OPENS, not how long it took: a wall-clock threshold on a
shared runner is noise, and a number that moved cannot say why.

### Recording an unresolved conflict as a marker under `state/`

Rejected for #45, which is what the issue itself proposed.

When a merge fails, the pull keeps your version as `<file>.conflict-<host>` and says so once. The
condition then persists and nothing says so again, because the live file matches the payload
exactly afterwards and every later check reports healthy. On 2026-08-17 that dropped a lesson out
of the loaded rules and it survived only because the one output line happened to be read.

A marker written at the moment of conflict records a judgement made then. It cannot notice the copy
being resolved by hand or deleted since, so it needs its own clearing rule, and a marker whose
clearing rule is wrong is worse than none: it either cries wolf for ever or goes quiet while the
content is still missing (L121).

So the answer is derived on every run instead, from the two files sitting on disk: what the copy
holds that the live file does not, computed by the same function that describes the conflict when
it happens (L16). The report stops the moment the entry is back in the live file or the copy is
deleted, and never before, with no state to keep in step. It costs one comparison per copy, and
there are normally none at all.

Status names both states separately rather than merely listing the file: one still holds something,
the other is safe to delete. "A conflict copy exists" says nothing about whether anything is at
stake in it (L11).
### Asking the shared repo for a number every time a lesson is written

Rejected for #44, which the issue offered as the alternative to bands.

It reads as the airtight answer, and it is not. The allocation would have to fetch, read, claim and
push while the person is mid sentence, which fails offline, fails while the repo is unreachable, and
still races: two Macs that fetch before either pushes both see the same highest number. It converts
a rare collision that the merge already settles into a network dependency on the one action that has
to work when nothing else does.

A band cannot race at all, because the number is decided by a claim made once, per Mac, in advance.
The cost is that numbers are no longer contiguous across the two Macs, which is only cosmetic: a
lesson number is an identifier, not a position.

### Deriving each Mac's band from its hostname

Considered for #44 and rejected. A hash of the hostname needs no file and no commit, and two
hostnames can land on the same band with nothing to notice it, which is the exact failure the issue
is about, arriving by a quieter route. It is also unverifiable by eye: nobody can look at a band and
say whether it is right.

The claim is a file per Mac instead, named after the Mac. One file per writer means two Macs can
never edit the same file, so a claim cannot produce a merge conflict of its own, and the whole
allocation is legible with `ls`.

Two Macs CAN still claim the same band, by claiming while unable to see each other. That is settled
on read by name order, so the rule gives the same answer wherever it runs and both Macs agree with
nobody arbitrating. The alternative, keying it on who claimed first, is not knowable: an offline
claim has no timestamp anyone else can trust.

### Letting a full band spill into the next one

Rejected while building #44 and still rejected. Spilling would put the collisions back with nothing
saying so, years after anybody remembers the mechanism.

What changed on 2026-09-20 (#512) is what happens instead. The refusal was justified by a premise:
"a band 500 wide is far past anything this will hold (174 lessons in five months), so the case is
remote". That premise expired inside a month. This Mac claimed band 1 on 2026-08-17 and had used all
500 numbers by 2026-09-20, about ten a day, and the refusal then meant no lesson could be numbered at
all until somebody hand edited a file in the sync repo. A rate measured once is not a rate (L316).

So a full band ROLLS OVER: it claims the next free band and mints from there. That spills into
nobody, needs no network, cannot race, and is the same claim the mechanism already makes once per
Mac. It costs a gap in the numbers, which this design already calls cosmetic: a lesson number is an
identifier, not a position.

The rollover skips any band that has no room, rather than taking the next free one blind. A band
NOBODY claims can still hold numbers: a Mac that moved off a band after a collision leaves its
entries behind under those numbers, and they arrive here on the next sync. The walk needs no cap,
because a band starting above every number in the tree is empty by construction.

The refusal is kept as the backstop, in the one function that hands out a number, and it no longer
names a person: every caller resolves its band through `lesson_band_with_room`, so reaching it means
a caller asked with a band it had not checked.

### Widening SYNC_LESSON_BAND_SIZE to make room

Rejected for #512, and now refused by the tool. It was what the old full-band refusal TOLD somebody
to do, and it was the one remedy that would have caused the collisions the bands exist to prevent.

The size is global and the bands are contiguous, so widening does not extend one band, it moves every
band over the one above it. With this Mac on 1 and the other on 501, a size of 1000 gives this Mac 1
to 1000 and the other 501 to 1500: this Mac would then mint L501, a number the other Mac published
weeks ago. Nothing refused, because the collision check compared band STARTS, and two overlapping
bands do not start at the same number.

Overlap is now judged on ranges, and it refuses on BOTH Macs rather than moving one. Moving is the
right settlement for two Macs that claimed the same start, because neither has minted anything the
other could not also mint. It is the wrong one here: a number already minted inside the overlap
cannot be un-minted, so the only safe answer is to stop until the size is put back (L42).

### Carrying plugin enablement in the payload

Rejected for #48, which named it as the real fix.

`enabledPlugins` lives in `~/.claude/settings.json`, and this tool carries only the `hooks` block out
of that file. Carrying the plugin block as well would mean this Mac's survey of which projects use
which plugin lands on a Mac holding different projects: the work MacBook's four work repositories
are not checked out here and were never surveyed, and at least one of them
is a plausible Vercel user. The fix would arrive there as a regression, which is exactly what the
issue warns about.

Project-scope enablement is the half that should travel, and it already does, in each project's own
repo. What is left per Mac is the user-scope list, so `claude-sync status` prints it: two Macs
diverging silently with nothing able to report it is the failure worth making visible, and the
README says plainly that this setting does not sync.

The enable direction was proven before anything was turned off, because the whole plan collapses
without it. In a real session on 2026-08-17, a directory whose project settings enable a plugin that
is off at user scope listed that plugin's skills, and a control directory without those settings did
not.

### Mods load on both Macs, the one exception to the above (#606)

The argument above is about third party plugins whose usefulness depends on which projects a Mac
holds. Mods are Dan's own cross project guards (a collision guard, a secret scrubber, a keystroke
guard), and one Mac without a guard is a hole in it, so on 2026-10-03 he chose to load every mod on
both Macs. They live in their own mirrored tree, `mods`, never under `~/.claude/plugins`, so #48's
per Mac list is untouched.

What was measured before building, on 2.1.288: a probe mod named in `CLAUDE_CODE_PLUGIN_DIRS` ran its
`session.start` hook in a real session with no prompt, both from the process environment and from a
`settings.json` env block in a throwaway config directory; the engine wrote `.claude-plugin/types/`
into the folder on every load and a top level `tsconfig.json` only where none existed;
`claude plugin validate` and `claude plugin test` exit 1 on a refusal and a failing test.

Rejected along the way:

- **Carrying the env block.** The value names absolute folders on one Mac, and the right value is a
  fact about which mod folders are present HERE, so it is derived on each apply instead (L41), and on
  each send too (#628): deriving it only on apply meant a mod loaded on the Mac it was written on
  only after that Mac's next pull. The send asks claude about the mods only when the names changed,
  since the watcher sends on every edit and each question waits up to SYNC_CLAUDE_CHECK_TIMEOUT.
- **A heartbeat mod proving every session ran the mods.** A mod cannot learn its own folder or the
  home directory, so it would have to guess where to write. The pull's check claims only what it
  measures (listed and valid), and the real run was proven once per Mac by hand. The biggest lever
  not pulled, named so a later pass need not rediscover it (L308).
- **Type checking each mod against the types Claude Code lays.** They are generated per Mac at load
  time, absent in CI, and their MCP part lists whatever tools the session had connected, so a check
  borrowing them gave one tree a different verdict hour to hour (#953). The gate type checks against
  one build's types pinned in `tools/typescript/claude-code-types` instead, beside
  `claude plugin validate`, which reads the module the way the engine will.
- **One notification for every outcome of the check (until #3759).** A mod not listed, a mod refused
  and a validation the bound stopped all set one flag, so on 2026-11-26 a validation that was merely
  slow at a load average of about 60 was shown to Dan as "a mod is not loading on this Mac". A time out
  measures `claude`, not the mod, so it is said as could not check and notifies after
  `SYNC_MOD_CHECK_TIMEOUTS_TO_NOTIFY` syncs in a row for the same mod (the number and its measurement
  are in the table of limits), counted in `.mod-check-timeouts` once per sync, by a tag naming the
  sync, since one send can check twice. One sync posts at most one notification about time outs,
  naming every mod due (six timed out in one sync on 2026-11-26). The only other notifications are for
  a record that cannot be read: once when a time out meets it, and once, not on every sync, while it
  cannot be set aside. The other two outcomes still notify at once. Waiting
  longer under load, or skipping the check, was left alone: the 30 second bound is a limit, and
  changing it is Dan's decision.
- **Treating an absent `payload/mods` as an empty one.** git cannot record an empty folder, so a
  Mac whose last mod was deleted publishes a `.gitkeep`; without it the other Mac found no tree,
  skipped it, and kept every mod.
- **Publishing that placeholder for any empty tree.** The first version did, and review caught that
  an empty folder is not evidence of a deletion: a fresh Mac's `hooks`, or a folder Claude Code made,
  is empty too, and the other Mac would have mirrored its tree down to nothing. It is written only
  for `mods`, and only when this Mac held mods at its last send or apply (`.mods-seen`), which covers
  a Mac that wrote its mods and only ever sent them as well as one that received them.
- **Leaving the placeholder in the payload alone.** The emptying Mac keeps it in its own mods folder
  too. Otherwise adding a mod deletes it from the history, and the next emptying republishes one byte
  for byte identical to a deleted file, which the guard against resurrected deletions removes: the
  second emptying never arrived (seen failing in the suite with that line removed).

### Testing the mods on Claude Code before merge, and on the newest release daily (#3297)

Until 2026-11-19 the pull request checks had no `claude`, so `claude plugin validate`, every mod's
own tests and the load test all said UNMEASURED inside a green check, and a mod change merged on
whatever its builder ran locally (#3291 and #3285 both reached main that way). A Claude Code update
also turned a Mac's suite red with no commit to blame: 2.1.328 failed two secret guard tests from
2026-11-18, and three builders each had to show it was not theirs. Dan chose, by picker on
2026-11-19, "Checks plus a daily run", three parts built together:

- **Claude Code in the pull request checks, at one version written in one file.** The mods' tests
  need only the program (measured 2026-11-19 on 2.1.328: no sign in, no key, no network). The version
  sits in `.github/claude-code-version`, read by `tools/install-claude-code.sh` alone, for the same
  reason tests.yml names its Ubuntu image rather than ubuntu-latest: main must never turn red with no
  commit to blame, so moving to a new release is a pull request whose checks say whether the mods
  still pass. It installs in every part, cached on that file, because which part runs the mods suites
  is the deal's choice; installing only in that part is the lever not pulled (L308), since a deal
  that moved the suite to a part without it would turn the mods back to UNMEASURED in silence. The
  command stays off the PATH, named to the two mods suites in `MODS_CLAUDE`: at least a dozen other
  suites start a real session when they find a `claude`, and none was written for that runner.
  `MODS_CLAUDE` also makes a missing or switched off claude a failure there (exit 6 from
  check-mods), since the install promised one and an UNMEASURED line in a green check is read by
  nobody.
- **A daily run on the newest release**, which only a schedule or a hand starts, so it can never
  turn a pull request red. A failure opens one issue, or comments on the open one, found by a marker
  in its body from the list of open issues (search lags); a clean day says nothing. Only the job that
  posts can write, and it runs no Claude Code. Rejected: posting to Slack, which would need a secret
  on the runner and Dan's sign off; and comparing against the last day's version to post only on a
  change, which a failure that persists across releases would then go quiet on.
- **A per Mac record of the build the mods last passed on**, in `~/.claude/state`, written by
  check-mods on a whole folder's pass and compared at the start of the next run. The line check-mods
  already printed compared the installed build with the one the pinned TYPE FILES came from, which
  moves only when somebody refreshes the pin, so it showed on nearly every run and could not say
  whether anything had changed since the last pass; it was reworded to name the type files first.

What only a run can show, and was not measured before the change: the install's time on the runner
and whether a headless session loads the mods there without a sign in.

### Trimming LESSONS.md rather than splitting it

Rejected for #63. The obvious way to spend fewer tokens on 180 lessons is to write them shorter, and
it is the wrong one: the body of each entry is the evidence, and a rule without the failure it came
from is routinely too short to apply correctly. Several lessons exist BECAUSE a shortened version of
them was misread.

So nothing is trimmed. The session loads a generated index of one line per lesson, and the full
entry is read on demand, by `claude-sync lesson L174` or by opening the file. Measured through the
shipping code path on the real file: 117,050 bytes to 33,549, with all 180 lessons present.

Two things this had to avoid. `LESSONS.md` is no longer imported by `CLAUDE.md`, and the set of
files that sync is DERIVED from those imports, so dropping it could have stopped the lessons file
syncing at all, leaving a generated index as the only copy anywhere. It stays because
`TOP_FILES_SEED` names it, and a test asserts the whole file still travels. And the index is
regenerated on every send and every apply rather than maintained beside the file, because a copy
kept by hand next to its source drifts silently (L41). The renumber scan skips it for the same
reason: a number in a file that is rewritten in the same run is not something to go and check.

### One index file per section rather than one file for all of them

Adopted for #473, on the belief that both limits governing a file loaded into every session are
PER FILE: the 140,000 byte budget in `hooks/test-rule-file-budget.sh` and the platform's own
large-memory-files banner at 150,000 characters. That was half right, corrected by #541 below the
next paragraph. The single index measured 100,899 characters over 702 lessons on 2026-09-19 and
was growing about 1,130 a day, so it was roughly a month from the budget. Rendering one file per
section of `LESSONS.md` put the largest at 27,713, a fifth of the budget, and at the time every file
was still imported by `CLAUDE.md`, so every lesson still loaded into every session. It saved no
tokens, which was the point: the file size problem was separated from the token cost question, which
is #474. That question was answered on 2026-09-24 by the lessons core (below, under the path scoped
rules section): with a core list set, a session imports the core instead, and the whole library
only as the fail safe when no list is set.

**The banner also has a TOTAL, and neither figure is a constant** (#541, read out of the 2.1.281
binary on 2026-09-23). The per file limit is the model's context window times 0.05 times a model
factor of 3 or 4, with a floor of 40,000; the total is the larger of 120,000 and that per file limit,
summed over the loaded instruction files that are not already over the per file limit on their own.
The memory index and a few other named files count toward neither. The 150,000 seen here is the per
file figure for a 1M window; a 200,000 window model gets the 40,000 floor and a 120,000 total. So
splitting the index into sections got every file under the per file banner and did nothing for the
total: `CLAUDE.md`, `RTK.md` and the twelve index files came to 144,957 characters on 2026-09-23,
already over the 120,000 floor and within about 5,000 of the 1M window's 150,000. What the banner
does NOT do is drop anything. A nonce probe on 2026-09-23 loaded 250,000 characters of instruction
files and every code planted at the start, middle and end arrived, so crossing either figure costs a
warning on screen and the context it takes, never a rule.

**How long the room lasts is measured, not remembered (#1060).** The total note after every pull
used to divide the room left by a constant, 1,100 characters a day, measured on 2026-09-11 while
every session loaded the whole library. Once the lessons core loaded (2026-10-09) a new lesson
entered the library rather than the loaded set, so the constant projected a deadline the loaded set
was not heading for. Now the suite reads the growth of exactly the files loaded now from git history:
the newest commit against the tree of 30 days earlier, or against the commit that last changed WHICH
files load (an import line added or removed) when that is more recent, because the growth of a
different set says nothing about this one. Under 14 days of history at the current shape, no history
here and no checkout handed in (the installed copy is measured through the clone a pull passes in
`RUN_ALL_TESTS_CHECKOUT`), or an installed copy loading a different set from that clone's history,
it says UNMEASURED and why. A set that did not grow is said to be flat, with no date. The 30 and the
14 are chosen: a re-rank moves the core at most monthly, and two weeks is the least worth a rate.

Three things this had to get right. The set of files is a LIST that changes whenever a section is
added, renamed or removed, so `CLAUDE.md` gets its import block generated from the same list rather
than maintained beside it (a file nothing imports neither loads nor travels, since the synced set is
derived from those imports). A file whose section has gone is deleted by the generator in the tree
it writes, and the payload is mirrored against `~/.claude` in the staging, so the deletion travels.
And whether a path is derived is decided by its NAME SHAPE rather than by the current section list,
because the file that turns up in a rebase conflict is exactly the sibling no current section
produces.

The single `LESSONS-INDEX.md` was retired rather than kept beside the sections. Kept, it would have
been a second copy of every rule that nothing imports, so nothing would have carried it to the other
Mac or kept it current there, and a stale index reads exactly like a correct one (L98).

### Refusing a lessons file refuses everything rendered from it

Adopted for #483. The publish gate holds `LESSONS.md` back when it carries a duplicate number, an
entry nothing can read, a line over the index cap or any of the other faults it walks. It used to
hold back only that file and copy the generated index files beside it, so the payload carried an
index naming a lesson the payload's own `LESSONS.md` did not hold, and a rendered index line is what
a session on the other Mac loads as a rule that exists (L46, L11).

The set held back is now the source plus everything rendered from it, assembled in one place and
read both by the copy loop and by the message that says what waited, so a reader cannot be told
about a different set from the one held (L679). The generated files are enumerated by name shape
rather than from the current section list, for the reason the shape rule already gives: a sibling
from a section this Mac no longer produces is still a rendering of that source. `CLAUDE.md` joins
them only when its generated list of imports would disagree with the index files the payload holds,
which is written as the condition rather than as a broader "a lessons fault holds `CLAUDE.md` too"
(L615): a name the payload has no file for makes the other Mac's pull refuse outright, and a file
the list stops naming stops loading there while its lessons are still in that Mac's `LESSONS.md`.
The sweep that removes a payload file this Mac no longer produces is skipped on the same run,
because deleting a sibling while the payload keeps a `LESSONS.md` that still has that section is the
same partial state read the other way round.

The staleness hold back counts as well as the gate. This Mac can be holding an unsent lesson while
the repo has changed `LESSONS.md` since the last apply, and then the source is left alone as stale
while the index rendered from it, unsent lesson and all, would be copied over the repo's.

### Recording the check that holds a lesson, and what was not done (#3245)

A lesson entry may carry one indented line after its rule sentence: `CHECK: <path> (full)` or
`(partial)`, naming the hook, guard, lint rule or test that holds it, or `NO CHECK: <why>`. On
2026-11-19 none of the 894 entries carried either, so nobody could say how many lessons a machine
enforces. Choices made, each reversible:

- A malformed line is a publish fault (`checkline`), walked from the same list as the others. A
  new entry carrying neither line is only warned about, as context for the session that wrote it.
  Refusing it was the other answer to the issue's open question, and the cautious one was taken.
- Only entries written from now on are asked for a line. Which ones those are comes from a frozen
  list of the numbers that existed on 2026-11-19 (`hooks/lib/lessons-before-check-lines.txt`),
  not from a date or a number threshold: the two Macs mint from separate bands, so a higher number
  is not a newer lesson, and an entry's dates are its evidence, not when it was written.
  Reversed in part by #3744, which Dan accepted on 2026-11-26: the most cited older entries are
  asked as well. On 2026-11-26 none of the 20 lessons the PR review cites most carried a line, and
  10 of 905 entries carried either, so the lessons sessions lean on hardest were the ones nobody had
  asked about. The monthly re-rank now lists the five lessons PR reviews cite most whose entry
  carries neither line, each with its review count, read from the same counts its rank reads, and
  says the next step: ask whether a lint or a test can catch it, and bring the answer to Dan in the
  lesson picker. The frozen list still exempts every other older entry from the warning, and is
  unchanged. Five, not 10 or 20, was the smaller answer to the issue's open question, so the month
  adds one short picker; `--uncovered` changes it. Whether an entry carries a line is claude-sync's
  own reading (`lesson_check_records`), run from its text by the re-rank, never a second copy of the
  pattern. A malformed line is named on its own and counted neither way, and a list that cannot be
  made (a lessons file or a review ledger that could not be read) says so, while the moves stand.
- A named check missing on disk is a warning, not a publish fault. A hook deleted in one pull
  request would otherwise hold the whole lessons file back from both Macs over a line nobody in
  that change touched.
- A check in another repository (`owner/repo:path`) is counted but not looked for: nothing here
  can read that repository, and calling it present or missing would be a claim never measured.
- An entry a check fully holds is listed as a candidate to leave the always loaded core. Nothing
  is removed: each one is Dan's call.

The line is never rendered into the generated index, so the core and index files and the rule file
budgets are unchanged by it.

### Handing the freed budget to the last suite still running

Rejected for #147, which is what the issue proposed. A full run measured 84 seconds on an idle Mac
on 2026-08-21, and 37 of its 38 suites had finished by 39 seconds, so the longest suite held the
machine alone for 45 seconds with 4 of the 8 slots idle. A grant is fixed when a suite launches, so
using that idle half means the runner telling a RUNNING suite it may take more, and the suite
splitting into more shards than it was first granted and widening its own fan-out mid run.

Two things were measured wrong on the way to the answer, and both are recorded here because the
wrong ones are more instructive than the right one.

The first was reading the growth in total section time, 256 seconds across four shards against 392
across eight on 2026-08-21, as work the extra shards added. It is not. Taking only the sections that ran the same
number of times in both, the total still rose from 244 to 376 seconds: identical work, 54% slower,
which is 8 concurrent shards saturating a budget of 8. That is L209 exactly, a quantity measured
while a co-varying component moves attaching itself to the wrong variable. Repeating the prelude
costs about 1 second per shard, not the 34 that fit implied.

The second was treating a run that hands the long suite the whole budget from the start as the
upper bound on what a handover could do. It is not that either: it runs 8 sync shards alongside the
other suites' 4 lanes, 12 processes against a budget of 8, so it pays for oversubscription through
the whole first half. A handover would stay at 4 until the others finish. That arm is worse than a
handover, not better, so it bounds nothing.

What is left is a real opportunity, correctly sized: the suite took 82 seconds at four shards and
63 at eight when it was timed on 2026-08-21, so widening only once the slots are genuinely idle should put a full run near 70
seconds instead of 84. About 15%, for a cross process protocol between the runner and a running
suite plus a suite that can widen its own fan-out mid run, in two programs every other test in this
repo depends on being correct. Judged not worth the price.

The number to watch is the fraction of a run the last suite holds alone. It is over half today. If
it grows, the trade changes.

### Declaring the dependencies between suite sections rather than removing them

Considered for #105 and rejected, and it is what the issue itself proposed: give each section an
explicit declaration of what it depends on, so a filtered run can execute a section plus its
prerequisites. The plan that came out of it had a declaration syntax, a validator for it, a static
scanner, and an exhaustive sweep that ran every section in isolation and diffed the results.

Then the dependency graph got measured instead of designed around. Written down 2026-08-21, all 73 post-prelude sections
were run in isolation: 68 passed alone, and the five that did not each read one variable an earlier
section had set. Four of the five were accidents worth about fifteen lines between them. `PSH`/`PSR`
was two lines that three separate sections all wanted, and each reached for whichever of the three
happened to run first. Two other sections borrowed a fixture from the section immediately above
rather than building their own.

So the coupling was deleted rather than declared. One real dependency is left, #17 continuing the
git history #15 leaves on disk, and it carries a `# needs:` comment. A syntax, a validator and a
fifteen minute sweep to manage one edge is machinery standing in for an edit.

The declaration is a comment and not an argument to `section`, which was the other half of the
original plan. Three derivations in the suite parse the heading line by stripping one trailing
quote. #27's would have failed loudly, which is fine. #37's would have failed SILENTLY: its marker
would still have been non-empty and would simply never have matched, leaving the check that proves
a filtered child stops where it was told passing while checking nothing, and that check covers the
runaway that filled a Mac with suite processes on 2026-08-17.

Two things that were in the plan and are NOT here, deliberately. There is no static scanner: the
constructs in this file defeat one, sixteen phantom variables live in a single quoted heredoc and
real dependencies live inside `check` expressions that are evaluated later, so it would have been
both noisy and blind. And there is no shipped exhaustive sweep: it cannot run as a mode of the suite
without either raising the nesting limit, which breaks the three checks in #34 that prove a too-deep
run is refused, or disabling the lock, which breaks the checks in #32 that prove a second run is.
What replaced both is cheaper and runs on every push: each section the push CHANGED is run on its
own, which is the only run in which a missing prerequisite shows up at all.

### Committing a refused send's edits locally so a pull can rebase over them

Considered for #947 and rejected. When the secret scan refuses a send, its staged copy stays
uncommitted in the clone and used to stop every pull. One fix is for the pull to commit that copy
locally, without pushing, and rebase it like any local commit, so it goes out on the next send that
passes. The objection is what a push carries: history, not just the tip. A commit holding a real
credential would sit in the branch, and once the credential was removed from the live config a later
commit would remove it from the tip too, the scan of the working tree would pass, and the push
would publish the commit that still holds it. Nothing unscanned may be pushed, and this would make
"scanned" mean "the tip was scanned".

What is done instead keeps the clone free of anything the scan refused. The edits were copied FROM
this Mac's own config, which every send copies again, so the clone's copy is not the work. Each is
checked against the live file, kept beside it as `.conflict-<host>` when the live file does not
hold it (an edit made in the clone by hand), and only then put back with `git checkout HEAD --`.
The apply then treats them as what they are, edits this Mac has not sent yet, with the protection
it already has for those. The stash was not used either: every worktree of a repository shares it,
and a pop takes whatever is on top.

The scan itself does not change. A sync asks for its refusal to be handed back instead of ending the
run, so the receiving half still runs, but that run commits nothing, pushes nothing (earlier runs'
commits included), says it SENT NOTHING and exits non zero.

### Ranking suites by a finer figure than whole seconds

Considered for #4116 and rejected. The test runner times each suite with bash's `SECONDS`, whole
seconds read off the clock at each end, so a suite of 1.0 to 1.9 seconds reads 1 or 2, and since
every run rewrites the record the next run sorts by, it traded places with the quick suites on about
one run in two (19 of 39 pairs of runs back to back on 2026-12-03). Timing in milliseconds would not
stop that: two suites a few tenths of a second apart would trade places by ordinary noise instead, so
a finer figure moves the boundary where the order flickers rather than removing it, and the Mac's
bash 3.2 has no fine clock without a process per suite.

What is done instead is a hold in `rank_figure`: a reading within one second of the recorded figure,
the clock's own error, leaves the figure alone, and at a larger share the floor is the reading less
one second, so a figure moves only on a reading two seconds or more away. The same run of 39 pairs
then changed order once, from the empty store to the first record. The cost is that a change of up to
just under two seconds can stand unrecorded, which no single reading could tell from no change; the
figure decides only the launch order and the deal into CI parts, and every printed time and the cost
ceiling read the run's own wall clock.

## Measured numbers

Every threshold here is a multiple of something real, measured on the date given. None is a round
number chosen because it felt safe.

Each row also CITES the check that proves its justification, and the suite requires that citation to
name a section that exists. Where the justification rests on a MEASUREMENT rather than on the code,
the row says how to take it again: the suite deadline measures itself on every run, and the retire
window is re-derived by `tools/measure-sync-gaps.sh` in one command. That distinction is the whole
point. A figure nobody can cheaply re-take is a figure nobody re-takes. The number was verified against the code long before the sentence beside
it was, and a page carrying a passing freshness check gets read as verified in full: the depth row
below asserted for months that the suite "runs itself as a subprocess in one place" while nineteen
places did, and nothing noticed, because the check compared only the number (claude-config#112).

The `Set by` column is not decoration. Each number below is also a default in the code, and nothing
kept the two in step: a limit changed in one and not the other leaves this page confidently
defending a number that is no longer true, and the day it was written is the only day anybody would
ever check by hand (L32, L41). The suite now reads every one of these defaults out of the code and
requires a row here that names it and agrees with it, so a threshold that changes and a threshold
that is added both fail until this table is updated.

| Number | Set by | What it is | Measured against | Date |
| --- | --- | --- | --- | --- |
| 1 hour | `SYNC_LOCK_MAX_AGE=3600` | A lock is broken as stale | Re-checked 2026-08-21: the payload is 4.9MB, a fresh clone from origin takes 1 second and a whole-payload copy under 1, so the original 6 second figure is conservative and this is at least 600x the slowest real run, proved by #29 | 2026-08-21 |
| 30 seconds | `SYNC_LOCK_ID_MAX_AGE=30` | A sync lock folder holding no process yet is held until it is this old, then broken as left by a run that died between making the lock and writing its pid | A setting, not a measurement: the gap it covers is one write just after the lock is made, so any run still going fills it long before, and thirty seconds sits well inside the 90 a waiting run waits (`SYNC_LOCK_WAIT`), so the rare lock left by a run that died there is recovered within one ordinary wait. A value under 5 falls back to 30, since at 0 a live run's folder would be broken just after its mkdir. The age is wall clock, so a Mac that sleeps inside that gap wakes with a live run's folder reading as older than this; the gap is one write, so that is left as a known edge rather than guarded. A folder dated more than this far ahead of now (the clock went back) or whose date cannot be read is not judged by age and is broken as a lock with no live owner was before, proved by #4728. The same age ends a `.sync-lock.break` folder left by a run that ended inside a takeover of the lock, which lasts a moment, so it delays the next takeover and never stops one, proved by #5499 | 2026-12-09 |
| 12 minutes | `SYNC_PULL_LOCK_WAIT=720` | A typed `pull` that has waited this long for a run already holding the sync lock on this Mac stops, naming that run and how long it waited; every other command keeps `SYNC_LOCK_WAIT=90` | The longest part of a send that holds the lock is the suites covering the hooks it publishes, bounded by `SYNC_SEND_TESTS_TIMEOUT` at ten minutes, and two minutes more cover the rest of that send. The run that prompted it held the lock for about six minutes on 2026-10-06. While it waits it says so every `SYNC_LOCK_WAIT_REPORT` seconds (30) and holds the place at the front in `.sync-lock.next`, proved by #850 | 2026-10-06 |
| 60 days | `SYNC_MAC_RETIRE_AFTER=5184000` | A Mac counts as retired | Re-derived 2026-08-21 by `tools/measure-sync-gaps.sh`: the worst gap either Mac showed in the window is 6.79 days, so 8.8x the longest real absence, and a holiday cannot trip it, proved by #26 | 2026-08-21 |
| 1 hour on a Mac, 30 minutes on CI | `SUITE_TIMEOUT=3600`, set to 1800 in `.github/workflows/tests.yml` | A suite run is killed after this much wall clock however well it is going | No longer the thing that catches a hang, which is why it is generous: SUITE_STALL_TIMEOUT does that. A full single process run measured 348 seconds idle and 1943 at load 160 to 188 on 2026-08-22, so the old 900 would have killed a healthy run on a busy Mac, proved by #152. It is now bounded from below as well, at twice the stall bound, or the stall can never be reached and every real hang is reported as a ceiling overrun instead, which #112 checks. The RUNNER sets its own, and it was raised from 960 to 1800 on 2026-09-19: the run also fails when its wall clock is more than half the ceiling and its own processor time is what filled it, so 960 put that refusal at 480 seconds, and the sync suite measured 470 on main that day and 485 on a branch adding one section. Main was about ten seconds from red with nothing having changed, and the workflow's own comment still recorded the run as "roughly 200 seconds" from 2026-08-30 (L210, L244). 1800 is roughly 3.7x the measured 485, which puts the refusal back at 900, about 1.9x the real run, and leaves 840 seconds over the 480 second stall bound where 960 sat exactly on its floor. The raise did not hide that growth: #492 tracked the runtime and closed on 2026-09-19 by adding a section time budget that scales with the ceiling (#501), so the section times are now totalled undivided and held to a fraction of whatever ceiling a machine was given, which speaks long before this wall clock number does. The suite itself is not faster, and the budget is what watches it, proved by #167 | 2026-09-19 |
| 20 minutes | `SUITE_STALL_TIMEOUT=1200` | A suite run is killed as hung after this long without reaching a new section | This is what actually catches a hang. Re-measured 2026-08-22 across four loads on this Mac: the slowest single section was 44s idle, 62s with another full run competing, 88s with three of them, and once 208s, so this is at least 5.7x the worst observed and 13x the heaviest load that could be reproduced. It was 600 against a 34 second measurement, and at 3x that floor sat at 624 while the real spread reached 208, so the bound and its floor had met in the middle of the distribution they judge and a busy afternoon turned the run red with nothing wrong (L172). The bound moved rather than the floor, since the floor is the safety margin and the margin was the thing that had gone. Checked against what the sections ACTUALLY take rather than against this sentence, each at the quickest of its last ten readings with this run's included, since one loaded run stretched a section to 466s on 2026-10-22 and failed the check with nothing wrong (#1541), and every run now PRINTS the margin it achieved so the next shrinkage is seen before it fails, proved by #152 and #179 | 2026-08-22 |
| 30 minutes | `SUITE_LOCK_MAX_AGE=1800` | A suite lock from another machine is broken | The same runs, so at least 6x the slowest observed, proved by #32 | 2026-08-21 |
| 20 minutes | `HOOK_TESTS_LOCK_WAIT=1200`, handed to each suite as `SUITE_LOCK_WAIT` | How long a local `run-all-tests.sh` lets a suite wait for a lock another run holds before it refuses and is reported NOT RUN | The sync suite's recorded time on this Mac was 390 seconds on 2026-10-17, so this is about three of its runs: a run queued behind two or three overlapping ones, as four builders made that day, still reports it. The stall bound never cuts a wait short, because a wait moves the progress mark with the seconds waited, and the one hour ceiling still bounds a wait plus a run (1200 plus the 1943 seconds measured at load 160 to 188), proved by #32 | 2026-10-17 |
| 4 hours | `SYNC_SCRATCH_MAX_AGE=14400` | Scratch counts as abandoned | 4x the 3600 second suite ceiling, so the longest permitted run is a quarter of the way to being swept, and 2400x the 6 second sync. It was 3600 against a 900 second ceiling, which was the same 4x, and #152 raised the ceiling alone and closed the margin to nothing. The two are now compared against each other by a check rather than by this sentence, proved by #160 | 2026-08-22 |
| 30 minutes | `SYNC_HOOK_TESTS_TIMEOUT=1800` | A run that received config stops waiting for the hook suite it just installed and reports that nothing was verified | Measured 2026-08-22: the full hook suite took between 220 and 441 seconds on this Mac, the slowest of those while forty other suites competed for it, so this is at least 4x the worst observed. Generous on purpose in the other direction too: this wait holds the sync lock, and a deadline that fires on a loaded Mac would report a healthy run as an unverified one on exactly the days the machine is busy, proved by #178 | 2026-08-22 |
| 10 minutes | `SYNC_SEND_TESTS_TIMEOUT=600` | A send stops one of the suites covering the hooks it is about to publish, with everything it started, holds back the hooks it covers, and says the suite did not finish in time | Bounded against the suites this gate can actually launch rather than against the whole set, because it runs only the suites naming a changed hook. Measured 2026-09-02 on this Mac, the slowest single suite in the tree is `test-claude-sync.sh` at 135s idle and 211s under a full parallel run, so this is roughly 3x the worst single suite observed. It cannot be the 1800s the full-suite deadline uses: this wait holds the sync lock on every hook edit rather than once per pull, and a send that hangs for half an hour blocks delivery in both directions, proved by #244 | 2026-09-02 |
| 10 seconds | `SYNC_SUITE_STOP_GRACE=10` | A suite stopped at `SYNC_SEND_TESTS_TIMEOUT` or `SYNC_HOOK_TESTS_TIMEOUT`, whose tree has already been killed, is killed outright if it has still not ended | Its tree is killed BEFORE it is asked to end, so all that is left for it is its own EXIT trap, which in every suite here removes scratch. Measured 2026-09-19 on this Mac with the #464 fixture (an EXIT trap, blocked in a command substitution with a child of its own): the whole stop, from the 1 second deadline to the send returning, took 1457ms, so the suite ended well under a second after being asked. 10 seconds is over 10x that, and it stays small on purpose because this wait holds the sync lock; a suite that runs out of it loses only its own scratch cleanup, which `reap-scratch` sweeps anyway, proved by #464 | 2026-09-19 |
| 2 weeks | `SYNC_RESOLVED_MAX_AGE=1209600` | A copy of a version dropped by an automatic conflict resolution is swept | Twice the longest real gap between one Mac's syncs, re-derived 2026-08-21 by `tools/measure-sync-gaps.sh` as 6.79 days, so a Mac away for the worst absence ever measured still comes back to find the copy there. It expires rather than being reported until somebody deletes it, because a standing report about a file nothing is at stake in is the nag #177 removed, proved by #183 | 2026-08-22 |
| 2 seconds | `SUITE_POLL_INTERVAL=2` | How finely the suite's watchdog notices a run has stopped, and how long the SUITE_SLOW_IN seam pauses in a section | One number rather than two, because these only mean anything relative to each other: the pause exists to keep a run moving faster than the watchdog can call it stopped, and they were two constants three hundred lines apart. Neither deadline is affected, both being read off a clock, so what this sets is the smallest stall the suite can STAGE. Unchanged from the constants it replaces, so a production run polls exactly as it did. The three sections that prove the deadlines set it to a tenth and scale their bounds with it, which took #152 from 35 to 13 seconds of section time measured 2026-08-30, proved by #152 | 2026-08-30 |
| 0.1 seconds | `SYNC_POLL_INTERVAL=0.1` | How finely claude-sync notices that the hook suite runner it started has ended, and that a held sync lock has been released | Beside a hook suite measured between 220 and 441 seconds, the difference between this and the two seconds it replaces is invisible, and the granularity was never load bearing. It is the whole cost in the test suite, where real pulls run against a stub runner that returns in milliseconds: measured 2026-08-30, a pull noticed such a runner 306ms after it finished against 4,203ms at a four second poll. No deadline moves with it, both being measured against the clock, which had to be made true of the lock's own ceiling in the same change because that one was counting turns of its loop, proved by #205 | 2026-08-30 |
| 1 nested run | `SUITE_MAX_DEPTH=1` | The suite's own depth allowance | Every place the suite spawns itself is one level down and nothing in it legitimately needs a run nested two deep, proved by #34 | 2026-08-17 |
| 20 minutes | `SUITE_WALL_DEFAULT=1200` in hooks/lib/suite-deadline.sh, the limit every suite arms with, overridden for one run by `SUITE_WALL_TIMEOUT` and multiplied for one run by `SUITE_WALL_SCALE` (2 in the nightly run at a shifted clock) | Any suite, started directly or by the runner, is stopped as hung, and everything it started is killed | One number for all of them, derived from the slowest suite that takes it. Measured 2026-09-18 on this Mac: test-run-all-tests.sh, the slowest of those, took 89 seconds alone at load 6 and 70 to 76 seconds with three copies at once at load 25. Re-read 2026-09-19 from the runner's own timings store (~/.cache/claude-config/suite-timings), where the slowest suite armed with this default is test-run-all-tests.sh at 90 seconds and the next is test-subagent-issue-harvest.sh at 62, so every other suite has more headroom still. The worst slowdown on record is 5.6x, the sync suite's 348 seconds idle against 1943 at load 160 to 188 on 2026-08-22, which would put the slowest of these near 500 seconds, so the limit is 13x its idle time and 2.4x that worst case. Before this only one suite had a bound at all, and 152 copies of that one were found at zero CPU the day it was measured, the oldest seven hours old. Eight suites do NOT take this default. The seven split from the sync suite (tests/test-claude-sync-changed-registrations.sh, -clones-and-merges.sh, -derived-files-and-registrations.sh, -holds-and-watcher.sh, -lessons-and-mods.sh, -shared-settings.sh and -status-and-receives.sh, #5724) arm at 2,400 seconds: they took 168 to 294 seconds in one opening check on 2026-12-24, whose suites ran at loads from 89 to 146, and even the 5.6x on top of the slowest would be 1,646. tests/test-claude-sync.sh legitimately runs for 1943 seconds under load, so it arms at its own `SUITE_TIMEOUT` plus 60 seconds, which is 30 of its watchdog's 2 second polls, so the watchdog that can name the section it stopped in is always the one that speaks at the ceiling, proved by #444 | 2026-09-19 |
| 5 syncs | `SYNC_MOD_CHECK_TIMEOUTS_TO_NOTIFY=5` | A mod whose `claude plugin validate` was stopped at `SYNC_CLAUDE_CHECK_TIMEOUT` on this many syncs in a row notifies, once per run of them; fewer are said as could not check in the output and in status, and notify nobody | Read from this Mac's whole sync log on 2026-11-26 (2.7 MB, 2026-09-09 to 2026-11-26): 677 runs in which the mod check ran (an apply, or a logged time out), 41 of them with a time out, which formed 43 runs of time outs for one mod: 33 of one sync, 9 of two, and one of four (mod-kit, 6:40 PM to 8:14 PM ET on 2026-11-25, at a load average near 60). 5 is the smallest number none of them reached, so not one measured slow answer would have notified, while a check that never finishes is heard after five syncs that check: the run of four took an hour and a half on a busy evening, and the log averages about nine such syncs a day. The count only grows on syncs that check, so a quiet day stretches it, which is the price of not notifying on load, proved by #3759 | 2026-11-26 |
| 30 seconds | `SYNC_CLAUDE_CHECK_TIMEOUT=30` | One `claude plugin list` or `claude plugin validate` asked about the mods is stopped, and the pull says the mods could not be checked | Measured 2026-10-03 on this Mac, three runs each: `plugin list --json` took 0.37 to 0.40 seconds and `plugin validate` 0.31 to 0.44, so this is about 70x the slowest. The check runs under the sync lock on the watcher's and the timer's path, so the cost of waiting too long is every sync behind a hung claude (a login prompt, a self update), while a slow first launch still fits inside it, proved by #606 | 2026-10-03 |
| 30 seconds | `SYNC_SCRATCH_DU_TIMEOUT=30` | A `du` sizing abandoned scratch is stopped and the size is reported as not known | Measured 2026-09-18 on this Mac: one `du` over 792 flat scratch items holding 950 MB in 12,124 entries took 0.2 seconds, so this is 150x that, and the 1,139 items and 1.4 GB the pile left would be under a second at the same rate. A `du` still going at 30 seconds is reading a tree something is writing, and the four found that day had run 23 to 51 minutes, proved by #444 | 2026-09-18 |
| 1 minute | `SYNC_WATCH_ASK_TIMEOUT=60` | The watcher's timer wake stops its one `git ls-remote` of the shared repo and records the repo as unreachable for that wake | A chosen number, not a measurement. One ask took 0.22 to 0.33 seconds over five samples on this Mac on 2026-11-22 at a load average of 7.5, so this is about 180x the slowest. The ask runs in the watcher's only loop, so the cost of waiting too long is every later send behind a stalled connection, while a stopped ask costs one wake, since the next wake asks again, proved by #3396 | 2026-11-22 |
| 1 minute | `SYNC_PR_TIMEOUT=60` | One call to GitHub on the sync pull request route (listing, opening, reading or merging the pull request, deleting its branch, reading the branch, reading its checks) is stopped, said as GitHub not answering, and recorded as unreadable | A chosen number, not a measurement, the same as `SYNC_WATCH_ASK_TIMEOUT`. Every one of these calls runs under the sync lock, so the cost of waiting too long is every other sync and watcher tick behind a stalled connection, while a stopped call costs one run: the next run asks again, and a list or merge that did not answer is never read as an answer. The bound itself is run_bounded, proved by #3396 for a call that never answers; this route's reading of a stopped call is row 21 of tests/test-sync-send-pr.sh (#4675) | 2026-12-08 |
| 1 hour | `SYNC_SUITE_MAX_AGE=3600` | `status` and the per prompt notice report a suite process of this repo as left running, and name it for `kill -9`; a run of the runner is judged by its newest suite instead, and named only when none under it is younger (#2106, where full runs passed the hour at load 80 to 176 while still finishing suites); a full run waiting in line for the full suite slot behind a live run holding it is not named, since the slot bounds that wait itself, while a waiter with no live holder ahead and the run holding the slot are judged as before (#4676) | Equal to `SUITE_TIMEOUT`, the ceiling of the slowest suite there is, which is the longest any suite is allowed to run at all. The slowest real run on record is that suite's 1943 seconds at load 160 to 188 on 2026-08-22, so a healthy run never reaches it. The pile of 2026-09-18 had 354 processes past 40 minutes and one at seven hours, proved by #444 | 2026-09-18 |
| 8 runs | `SYNC_SUITE_MAX_ROOTS=8` | `status` and the per prompt notice report this repo's suites as a pile when more than this many were started independently | Set equal to the runner's old ceiling on what one whole run has in flight, `HOOK_TESTS_BUDGET`, then the cores capped at 8. Since #2548 (2026-11-09) that budget is the cores up to 8, then two thirds of them (12 on 18 cores), so the two numbers no longer match on a bigger Mac. The count is kept at 8 because it counts independent STARTS, not processes, and the budget changes neither how many starts a whole run makes nor how many agents start suites; it was not re-measured on the 18 core Mac. A whole run of the runner is ONE independent start, since everything under it is nested. Measured 2026-09-18: three suites started directly at once read as three, so this leaves room for a few agents each running a suite or two, proved by #444 | 2026-09-18 |
| 10 minutes | `SYNC_SUITE_PILE_REARM=600` | The per prompt notice that this repo's suites have piled up treats a pile as a new stretch, and says it again in a session, only after this long without one | A chosen number, not a measurement: long enough that suites starting and finishing around the breadth limit read as one stretch, short enough that a pile killed and rebuilt the same afternoon is said again. The notice runs on every prompt in every project, so its cost was measured with it, 2026-09-19 on this Mac at 944 processes and load 5: 58ms median, 60ms p90 and 162ms max over 200 prompts with no pile, of which `ps` alone is 37ms median; with a 559 process pile added to that table as a fixture, 32ms median and 43ms max over 100 (no `ps`). Those figures predate the read of the full suite slot's queue (#4676). Measured again with it, 2026-12-09 on this Mac at 831 processes and load 40 on 12 cores, with the queue empty: 74ms median, 80ms p90 and 215ms max over 100 prompts with no pile, of which the queue read is about 6ms median (9ms sourcing the library and reading the queue against 3ms sourcing it alone, 100 of each). All are far inside the hook's 5 second timeout, proved by #466 | 2026-09-19 |
| 1 root | not a setting | One healthy watcher | Judged by roots alone since #604. A healthy watcher is a launcher with one child at rest (pid 13658 with 13702, observed 2026-08-17, #33), and every send it makes adds nested command substitutions carrying the same command line, so one watcher mid send read 3 or 4 deep on 2026-10-03. Depth therefore says nothing; a second watcher, including the reparented loop of a killed one, is always a second root, proved by #604 | 2026-10-05 |

The two suite figures above were 123 seconds and "roughly 7x" for eleven days, written down
2026-08-21, when the suite had 726 checks. It now has 784, and the run time has been 123, then 267, then 191 seconds as
checks were added and one of them was made five times faster. Every one of those figures was true
when written and wrong within days, and nothing noticed, because the check beside this table
compares the SETTING and not the measurement the setting was derived from. So the suite measures
ITSELF at the end of every full run and says whether the ceiling still has room over what that run
actually took. That number cannot go stale because it is not recorded anywhere.

What that self-measurement judges changed in #161. It was a floor of twice the run's own PROCESSOR
time, which was right while the ceiling was what caught a hang. #152 moved that job to
SUITE_STALL_TIMEOUT and raised the ceiling fourfold in the same change, and the floor went from
1.7x to about 7x: 262 seconds of processor time against a 3600 second ceiling, so the suite would
have had to grow sevenfold before it said anything. It was not wrong, it just could not fire, and
a check that cannot fire stops being read. The measurement now judges the WALL CLOCK, which is what
the ceiling actually bounds, and uses the processor time to say which of two different things is
happening: a run filling its own clock with its own work has grown into its deadline and fails,
while one merely waiting on a busy Mac gets a note naming the load. Both were measured on the same
tree on 2026-08-22, at 348 seconds idle and 1943 under load with only 262 of those seconds its own.

The last row is the one exception, and it is stated rather than quietly left out: what a healthy
watcher looks like is passed straight to `report_process_family` as arguments, so there is no
default for the check to read. Since #604 only its roots are judged. Depth is deliberately not
judged for the watcher, and the 64 passed there is a stand in for no limit, not a measured bound.
That makes the one root the only number here nothing verifies, which is worth knowing when
deciding how much to trust it.

Two of these are the ones where being wrong LOW is dangerous rather than merely annoying: the lock
ceiling starts a second run on top of a live one, and the retired window drops a Mac that is only
on holiday. Both are deliberately generous.

The deadline is the opposite. Being wrong low turns a contended machine into a false failure, and
an alarm that cries wolf stops being read, which would leave the suite worse off than with no
deadline at all.

## How much each guard is actually proven

Not all of these carry the same weight, and the difference matters when deciding what to trust.

**Proven by mutation**, meaning the code was broken on purpose and the right checks were watched
going red. The stale lock takeover: disabling it turns exactly the five checks covering it red and
nothing else, which is what makes the three that predated the lock into real guards rather than
decoration.

The scratch reaper, on five separate mutations, each turning red only the check written for it:
removing the age floor sweeps scratch a live run is using, widening the name list reaches another
tool's directory, adding the lock to that list deletes a lock, dropping a created name leaves it
unreclaimable for ever, and making the shared helper anonymous again hides every file it creates
from the sweep. Widening the name list ALONE does not reach the foreign directory, because the
check made immediately before the delete refuses it, which is the two independent rules doing what
they were separated for.

The un-export in #37 likewise: with it removed, the probe reports a child inheriting the flag and
that child runs the whole suite instead of the one section it was given.

**Proven by construction**, meaning the failure was manufactured through a named seam rather than
waited for. The suite deadline (a section that hangs deliberately), the depth limit (a run started
at a depth past the limit), the lock in every ownership state (locks planted live, dead, foreign
and ancient), and the process report (fixed process listings fed through a seam). Each was seen
failing before it passed.

**Proven by one observation**, meaning it was watched working once and nothing in the suite would
notice if it were removed. The original recursion flag was in this category, which is why #34
replaced it. Nothing else is currently here, and anything that lands in it should be treated as a
gap stated rather than a guard held.

**Deliberately not proven.** The retirement window's boundary is inclusive, so a window of 0
retires a marker recorded in the same second. Nothing on a Mac can show that: the marker is never
read in the same second it was written, so the previous exclusive comparison passes every check
here too. A check for it was written, watched passing against the defect, and removed rather than
kept as decoration. The evidence is the flakiness it caused instead, which is real but indirect:
the same commit produced one green run and one red run two seconds apart on a Linux runner, failing
exactly the three checks that depend on it. Proving it directly needs a seam for the clock, which
the tool does not have.

A control asserting that an empty process listing reports nothing
exists specifically because a real watcher is running while the suite executes. Without it, a
listing that failed to reach the code under test would pass quietly against the live machine, and a
stub that matched nothing is worse than no stub, because you believe the case is covered.

## Config waits for CI before it installs itself on the other Mac

Decided 2026-09-03 (#221), by Dan, from three options.

The automatic receive used to integrate whatever was on the shared repo as soon as it had a reason
to, which is before anything had judged it. 32 of 233 CI runs in the 30 days to 2026-08-29 were
red, almost all on direct pushes to main, so config that fails CI installed itself on the other Mac
FIRST and was caught only by the suite that runs after installation. Three pushes in one session on
2026-09-03 were green on a Mac and red on the Linux runner, and every one of them would have landed
there.

**The rule.** The fswatch WATCHER integrates a commit only when its checks are green. A `pull` or
`sync` typed by a person is not gated, which is the escape hatch, so there is no flag to remember
and no way to be stuck. Neither is the weekly receive timer, deliberately: a CI wait of a few
minutes is noise against a week.

**How the gate is turned on, since this paragraph said otherwise for a week.** It said the timer
was gated too, by a plist carrying `SYNC_AUTOMATIC`. Nothing writes that variable and nothing reads
it: `writeplist` puts only `PATH` in a plist's environment, and the gate turns on because
`watch_tick` sets `SYNC_IN_WATCH` itself, inside whichever `claude-sync` the job runs. The sentence
sat beside numbers that were checked and re-measured, which made it more trusted rather than less
(L210, L244), and claude-config#280 was filed on it: a whole issue about a per Mac divergence that
could not happen, because an old PLIST is not the thing that carries the gate.

What CAN diverge is which `claude-sync` a job runs. A plist records an absolute path and this Mac
has more than one clone, so a job pointed at a clone that has not been updated runs a copy with no
gate. `claude-sync status` now says which of the two launch agents are installed, which copy each
one runs, and whether that copy has the gate, so the question is answered by running one read-only
command on each Mac rather than by opening a plist. Red, still running, cancelled and unreadable each get their own sentence and their own
`SEND-OUTCOME` marker in the watcher's log, because they need different remedies: a run still going
resolves itself, a cancelled one never will, and unreadable is about `gh` on the receiving Mac
rather than about the commit.

It fails closed. Unreadable and "no check at all" skip the pull and say so, because a control that
protects somebody fails closed rather than open (L42), and because green and "nobody could tell"
must never be the same answer (L98).

**The premise, in a form that can be re-measured** rather than believed (L316). The wait this buys
is one CI run:

    gh run list --limit 20 --json startedAt,updatedAt

which priced at about four minutes on 2026-09-03, against a red commit being live on the other Mac
for the three to four minutes until its own suite says so, and longer if nobody reads the
notification. The red rate is:

    gh run list --limit 200 --json conclusion --jq '[.[].conclusion] | group_by(.) | map({(.[0]//"running"): length}) | add'

If CI becomes slow enough that the wait costs more than the exposure, or the red rate falls far
enough that there is nothing to protect against, this is the trade to look at again. Re-measure
those two numbers rather than re-reading this paragraph.

Re-measured 2026-10-20 for #1398: the last 30 runs on main took 11 to 17 minutes each, not four,
and a commit landed about every 20 minutes. The trade for what is RECEIVED was left as it is: a
quarter hour's wait on config arriving is still small against a red commit installing itself.
What the slower runs broke was SENDING, which the gate was never meant to hold, and that is the
next section.

### The gate holds back what is received, never what is sent (#1398)

Found 2026-10-20. A watcher send that finds this Mac behind runs a sync to catch up, and that sync
meets the gate. Every way the tool had of getting a push on top of the shared head went through
taking the head in, so while the head was still being tested nothing this Mac changed could leave
it. With runs of 15 to 17 minutes and a commit every 20, the head was being tested most of the
time: the watcher's log holds 64 skipped sends from 2026-10-18 to 2026-10-20, every one that gave a
reason giving "still being tested", and not one send. A sync typed by hand is not gated, which is
why one cleared it every time, and why the stuck notice's "run claude-sync sync" always worked.

**The rule.** When the head is only still being tested (a run in progress, or none created yet
inside `SYNC_CI_GRACE`), this Mac's own commits are sent ON TOP of it without it being taken in. The
commit is built with `git merge-tree --write-tree` from the objects alone and pushed as a fast
forward, so neither the clone (which is also the copy of this tool the watcher runs) nor `~/.claude`
ever holds the untested head. It is taken in later by the same gate, once its tests pass, and at
that point this clone's commits are moved onto the commit they became, so the pull replays only
what is newer.

**Only where the two sides changed different files.** The result is then the head's tree with this
Mac's files laid over it, and there is no merge decision in it for any test to have missed. Where
both changed one file, the send waits for the tests and names the file. That is the one case left
where a typed sync does something the watcher will not, and the reason is the gate's own: a merge
of two untested edits is exactly what the gate exists to keep off this Mac until something has
judged it.

**Not over a head that failed, was cancelled, or cannot be read.** Nothing here would install it
either, but the commit sent on top carries the failure, and `report_own_push_verdict` would then tell
this Mac its own push failed its tests, which would be false. Those keep counting skips, and the
stuck notice now says which of them it is.

**Measured from what already went up.** The second edit to one file while the head is still being
tested would otherwise read as overlapping the first, because the shared repo holds the first and
the comparison started from before it. `.sent-over-untested` records the last local commit sent and
what it became, and the next send compares from there.

**Rejected:**

- *Reconciling to the newest commit whose tests passed and SENDING from there.* A push has to sit on
  top of the head, so a send from an older commit is refused by git however green that commit is.
  What was rejected is the send, not the receive: since #2230 the watcher does take in the newest
  commit whose tests passed (the next section), and what this Mac sends still goes up on top of the
  head by the rule above.
- *Waiting inside the send for the run to finish.* The send holds the sync lock, and a typed pull
  would then wait up to a quarter of an hour behind it for a verdict that does not concern it.
- *Retrying the reconcile more often.* Once commits land faster than a run finishes, there is no
  moment at which the head is green to be caught, so no retry interval can work.
- *Dropping the gate on the watcher's receive.* That is what #221 decided against, and nothing in
  this case is evidence about the exposure it weighs.

**A commit with no check at all** is not a failure, it is nothing to fail, and it is applied
(Dan, 2026-09-03). The catch is that "no run yet" and "no run ever" are the same empty answer for
the first minute of a commit's life, and reading the young one as green would defeat this gate in
exactly the common case: a push whose run has not been created yet. So a commit is read as unjudged
only once it is older than `SYNC_CI_GRACE`, ten minutes by default, and until then it waits. Being
applied unjudged is said out loud in the watcher's log rather than passing silently.

**What is deliberately NOT gated.** The weekly receive timer only gets the gate once
`install-autosync` has been re-run on a Mac, because the marker lives in the plist it writes. A
four minute CI wait is noise against a week, so an old plist is not worth chasing. And the gate
asks about the head of the branch, not about each commit between: a red commit followed by a green
one is applied with the green one, which is what a person pulling by hand would get. Only a head
still being tested sends it further back, to the newest commit whose tests passed (next section).

### A head still being tested does not hold back a commit whose tests passed (#2230)

Found 2026-11-04 on the personal MacBook. From 06:23 AM ET the watcher applied nothing while #2194
and #2202 merged, and every tick said the shared repo's newest commit was still being tested. A run
on main took about 50 minutes and a commit landed every half hour or so, so the head was never green
at the moment a tick asked, and commits that HAD passed sat unapplied behind ones still running.
Main's CI groups runs by commit, so every commit on main gets its own verdict and an older one's
pass is a real answer about it.

**The rule.** When the head is still being tested (a run in progress, or none yet inside
`SYNC_CI_GRACE`), the watcher walks main's first parent line back from just below the head, over
commits this clone does not hold yet, and takes in the newest one whose tests passed, by a rebase
onto it rather than a pull, so nothing newer arrives. The head stays untaken. This Mac's own commits
still go up on top of the head by #1398's rule, now measured from the commit taken in.

- *First parent only.* A commit that passed on a side branch, or one built on the untested head,
  would bring that head with it, so it is never a candidate.
- *Walking past a commit still running, with no run, failed or cancelled is fine;* choosing one is
  not. The commit chosen is itself green, and its run tested its whole tree, so nothing untested or
  failed is applied by taking it. This is the same reasoning #221 already applies to a red commit
  followed by a green head.
- *A verdict that cannot be read stops the walk.* An answer nobody could read is not a pass (L11),
  and the head then waits exactly as before. At most `SYNC_CI_TESTED_SEARCH` commits are asked about
  (ten by default), each one a call to GitHub.
- *The record of what went up is pointed at its new ids.* `.sent-over-untested` names local commits,
  and the rebase gives them new ones; without moving it, the next edit to the same file is measured
  from before the earlier send and refused as overlapping this Mac's own work. It is re-pointed only
  when the rebase replayed every commit, and removed otherwise, which sends again rather than miss
  anything.
- *The snapshot check (#362) is skipped on this path*, because it compares with the shared head and
  resets onto it when they agree, which would check out the very commit still being tested.

**Decided: a head that FAILED still takes nothing in.** Only a head still being tested walks back.
Recorded 2026-11-04 by the session that closed #2230: it keeps the change to the starvation the issue
is about, and a red main stays visible, because a Mac that kept receiving from below a failed head
would make that failure easy to leave standing. A head still being tested resolves itself; a failed
one needs somebody to act.

## Two settings beyond the hooks block, written but never published (#772, #695)

Everything else in `settings.json` stays per Mac. Two things are written into it on every apply.

`statusLine` runs the status bar mod's script, whose path is under each Mac's own home folder, so
it cannot travel as text. On 2026-10-05 the mod reached Dans-MacBook-Pro and its line never showed,
because nothing wrote the setting there and nothing said so (#772). It is derived from the script
that arrived: written when there is no `statusLine` at all, left alone when it already names this
Mac's copy, and never overwritten when it names anything else, because that is somebody's choice
and the sync cannot tell a deliberate one from a stale one (L5, L509). Status names that case.

`payload/settings.shared.json` carries the settings Dan chose to share, starting with `ultracode`
alone (#695, chosen 2026-10-04 without reopening the per Mac rule for anything else). The repo is
its only source: it is never staged from a Mac's `settings.json`, so no three way merge is needed.
A fixed allowlist in `claude-sync` decides which keys may be written, and a file carrying any other
key is refused whole and by name, so it cannot carry the model or anything else by the back door. Off is
`false` rather than a deleted key, so the apply never infers a removal. Whether it is applied is
judged by value in `payload_path_applied`, since the file never lands under its own name.

On 2026-10-06 Dan turned ultracode off and chose to share the effort level too, at `high`. Effort
travels PER MODEL, as `modelSettings.<full model name>.effortLevel`, because that is the field
Claude Code reads and `/effort` writes: in user settings the top level `effortLevel` is a legacy key
it applies only to older models (read from Claude Code 2.1.291), so a shared top level value would
land and change nothing (L402, L644). The pull writes only that leaf, so the rest of a model's entry
and every model the file does not name stay per Mac, and "applied" is one jq definition used by both
the write and `payload_path_applied`: applying the file changes nothing. The file is refused whole
for `max` (session only, never saved), any other per model key, the top level `effortLevel`, and a
model named by an alias, since the full name is read first and an alias there would change nothing.
The repo stays the only source: a `/effort` pick on one Mac is put back by its next pull. When a new
model becomes the default, its entry has to be added here, or it runs at its own default. That
happened on 2026-11-09, when Fable 5.2 became Dan's default: `claude-fable-5-2` was added at `high`
beside the Opus entry, which stays for the builders and sessions still on Opus (#2547), and the sync
suite reads the real file to confirm status says nothing for either.

On 2026-11-10 Dan chose to share the default subagent model too, as `opus` (#2645). The same change
of default had a second effect nobody chose: an agent that names no model inherits the session's, so
the planning panel, plan-lite's agents and every ad hoc agent call moved onto Fable with it, while
the model tiers in the orchestrate skill cover only that skill's builders. Claude Code reads the
default from `CLAUDE_CODE_SUBAGENT_MODEL` in the `env` block of `settings.json`. Measured on 2.1.322
with a headless Fable run starting one agent that names no model: the agent ran on
`claude-fable-5-2` with nothing set and on `claude-opus-5-5` with the variable set, and a call
naming `sonnet` still ran on Sonnet, so it is a default and never an override (L82, L188). The `env` block is otherwise
each Mac's own (it holds `CLAUDE_CODE_PLUGIN_DIRS`, and may hold a credential), so the file may
carry that one variable under `env` and the pull writes that one leaf. Any other variable refuses
the whole file, named but with its value left out of the message, since a refusal reaches the log
and a notification. The value is an alias (`opus`, `sonnet`, `haiku`, `fable`) or a full model name:
unlike `modelSettings`, this variable takes either. Taking it out of the file leaves each Mac's
value in place, as with a model the file stops naming.

On 2026-11-14 Dan chose to stop setting a default subagent model (#2949), so an agent that names no
model runs on the session's model again. Because taking the key out would have left `opus` in both
Macs' `settings.json` for ever, the file now says the variable is unset: `null` under `env` means
remove it, and the pull deletes exactly that leaf from the Mac's `env` block, leaving every other
variable there byte for byte and creating no `env` block where there was none. The removal is
stated, never inferred from an absence, so "off is `false`, never a deletion" still holds everywhere
else. Only a variable on the allowlist may be `null`; any other is refused by name as before, so
`null` cannot be used to delete a Mac's own variable, a credential included. "Applied" is still the
one jq definition, so `status` lists the file as unapplied while a Mac still holds the variable. The
shipped file carries `"CLAUDE_CODE_SUBAGENT_MODEL": null`; once both Macs have pulled it, the entry
could be dropped, but keeping it costs nothing and covers a Mac restored from an old backup.

The main conversation's prompt cache length is shared as `promptCacheTtl: "1h"` (#4409, phase 2 of
the milestone to lower usage per request). Claude Code keeps the main conversation, headless `-p`
runs included, on the 1 hour cache only inside the plan's included usage and drops to 5 minutes on
usage credits, and in the week of 2026-11-30 43,807 interactive requests asked for 5 minutes against
11,561 for 1 hour, so a session paused for more than 5 minutes wrote its whole conversation again.
The value is `1h`, `5m` or `null`; `null` deletes the top level key, the second stated removal
beside `null` under `env`, since leaving the key out would leave each Mac's value in place. Anything
else refuses the file. `subagentPromptCacheTtl` is refused by name rather than as one more unknown
key, because putting subagents on the 1 hour cache would make each agent pay twice the input price
to write context it rarely reads back after five minutes. Claude Code ranks a variable on the launch
above the setting, measured on 2.1.336 before merge: a headless run with the setting at `1h` in its
own `--settings` and `CLAUDE_CODE_PROMPT_CACHE_TTL=5m` on the launch, as the lessons review runner
launches, asked and wrote 5 minutes, and with the setting alone at `5m` or `1h` each run asked and
wrote what the setting said. So a headless launch that sets `5m`, as
`hooks/lib/headless-claude-config.py` makes each launch here decide, stays on 5 minutes; one that
turns caching off writes nothing, and one excused by a `# prompt-cache-ok` comment now takes the
1 hour setting. Claude Code older than 2.1.242
ignores the key.

Both are written in one pass, decided on the value rather than the bytes, because `settings.json` is
a WatchPath and a rewrite for formatting alone would trigger the next sync.

Workflow agents, which the planning panel starts, were measured on 2026-11-10 (#2649): one test
workflow, run once from a headless Fable session with hooks off, started one agent in each shape
`payload/skills/plan-council/panel.workflow.js` uses. The model is read from each transcript's
assistant turns, never from what an agent says about itself:

| Agent shape | Model named | Model on its transcript |
|---|---|---|
| the parent session (`--model claude-fable-5-2`) | | `claude-fable-5-2` (5 of 5 turns) |
| ad hoc, no agent type | none | `claude-opus-5-5` (2 of 2) |
| `plan-architect` | none | `claude-opus-5-5` (1 of 1) |
| `plan-redteam` | `sonnet` | `claude-sonnet-5-5` (1 of 1) |

So a workflow agent naming no model takes the default subagent model, Opus, and does not copy its
Fable parent, and one naming a model gets it: the panel follows the default as intended. The run
had to come from a Fable session, since from an Opus one following the default and copying the
parent both read as Opus. Since 2026-11-14 no default is set (#2949), so an agent naming no model
is expected to run on its parent session's model: the ad hoc agent measured above did exactly that
with nothing set, but workflow agents have not been measured without the variable.

## rtk's excluded commands are written into rtk's own config (#1427)

rtk reads `[hooks] exclude_commands` from its own config, outside `~/.claude`, which the sync never
carried. On 2026-10-20 the personal MacBook listed grep, rg, egrep, fgrep, cat, head and tail there
and the work MacBook evidently none, so the two rewrote different commands and nothing recorded or
checked it. `payload/rtk-exclude-commands.txt` is now the list's one home (L83), edited in the repo
and never staged back from a Mac, like the shared settings.

Only that key travels. The rest of rtk's config (tracking, display, filters, limits, telemetry) is
this Mac's own, and carrying the whole file would overwrite it on the other Mac, so every apply
replaces the one `exclude_commands` entry under `[hooks]` (adding the key, or the table, when it is
missing) and prints every other line exactly as it was. rtk offers no command that sets a key
(`rtk config` only shows the file or creates the default), so the merge is a small TOML reader in
`claude-sync` that knows tables, multi line arrays, strings and comments; a file setting hooks some
other way (a dotted key, an inline table, twice) is refused by name rather than given a second
definition. Where the file is is asked of rtk itself, from the `Config:` line `rtk config` prints,
so the sync writes the file rtk actually reads (L620). Only the real install reaches it: an apply
into any other `CLAUDE_HOME`, which is every test fixture, touches rtk only through an rtk named in
`SYNC_RTK_BIN`.

The write is judged by rtk reading it back, not by the write returning: rtk must still parse the file
and the list it holds must be the payload's, or the original is put back and the pull says so (L3,
L5). A file rtk cannot parse, or cannot read, is refused before anything is written, with rtk's own
error. The first write keeps the file as it was beside it, as `config.toml.before-claude-sync`, and
never overwrites that copy, because every later copy would be one of ours; it sits outside
`~/.claude` on purpose, since a backup there is mirrored into the public repo. With rtk not
installed the pull says so and changes nothing, and verify does not count it as a difference,
because nothing on that Mac is rewritten at all.

The file is not installed into `~/.claude`, by decision: a copy there would be the list's second home.
So the hook suite reads it only in a checkout, and run installed it asks rtk for the list through
`rtk config`, with the hook's own reading of that output, and says those checks were unmeasured when
there is no rtk or no list (claude-config#4827). Until then the suite read
`"$DIR/../rtk-exclude-commands.txt"`, which exists only in a checkout, and the hook check after
every pull on the work MacBook failed 16 of 255. `tools/test-repo-only-reads.sh` now fails a hook,
test or mod under `payload/` that reads a file only a checkout has.

The lists are compared as sets, since rtk asks only whether a command is listed. `claude-sync status`
names a Mac whose list differs with both lists and `claude-sync pull` as the remedy, and `verify`
fails on it with the same sentence. That check is this Mac's only: the other Mac's rtk config is not
in the repo, so its own status and verify are where its difference shows. `payload_path_applied`
judges the file applied when this Mac's list matches, and treats a state no pull can change (no rtk,
a file rtk cannot parse) as applied, so it never holds the path unapplied for ever. rtk reads its
config on every rewrite, so a running session uses the new list at once and the pull asks for no new
session; the write is not counted as config received, because a Mac whose own list drifted receives
nothing by having it put back.

## A project's local allow rules are swept at session start, and removed only on Dan's answer (#1582)

Answering a permission prompt with "Yes, don't ask again" saves that exact command as an allow rule in
the project's `.claude/settings.local.json`, out of git and read by nothing we own. On 2026-10-21 to 23
three work projects each opened every session with Claude Code's "allows any option at its *"
warnings for one off rules, and one of them held a live Cloudflare and Supabase token in plain text.
Dan chose "Sweep and report" on 2026-10-23: flag, say once, remove only what he picks. Allowing read
only commands everywhere was offered and not chosen, so this adds no allow rule of its own.

`hooks/local-allow-sweep.sh` (SessionStart) only decides whether there is a file; the judging, the
record and the removal are `hooks/lib/local-allow-rules.py`, whose header is the full rule.

**What counts as holding a key or token is the one redactor, not a second list (L370, L655).**
`lib/review-redact.sed`, applied through `ar_redact` in `ai-review-common.sh`, is already trusted with
exactly this case (a Supabase key inside a curl rule, a work project 2026-09-24, which is why `ar_redact
--stderr` drops permission rule lines). A rule it would change holds a key. claude-sync's `scan_secrets`
was the other candidate and was not used: it lives outside the payload, so no installed hook can read
it, and it has no rule for a bearer header, which is how tokens reach curl rules. Two shapes the
redactor could not see were added to it, not to this hook, so the review's redaction gained them too
(#1585): a secret after a flag and a space (`--token VALUE`, `--api-key VALUE`, `--auth VALUE`, unless
the value starts like a path, a variable, a placeholder or the next flag), and a bare 40 character
Cloudflare API token, the shape that project's rules held. A commit id is 40 characters too, so a run
counts only when it holds a digit, an upper case and a lower case letter, and a run beside `+` or `/`
is base64 and is left alone. Measured on 2026-10-23 over the repository's 1044 tracked text files
(349,776 lines): the two rules changed only the two invented fixtures written for them, after the
base64 exclusion took out the one other line (a package lock integrity hash); and they flagged no
additional rule in the 1011 real ones counted above.

**No rule's text is ever printed, flagged as a secret or not.** Printing the text of the rules flagged
only as one off would rest the promise "a secret is never printed" on the detector being complete,
which the gap above shows it is not (L27). Until #4608 a rule was therefore named by position, tool
and the first word of its command alone (`rule 6 (Bash curl)`).

**A rule is named by its program and where its first path starts (#4608).** Named by number and kind
alone, a rule could not be recognized: on 2026-12-09 the picker offered "Remove rule N" for a rule
saved minutes earlier, neither the session nor Dan could see which rule it was, and his pick removed
it. The issue asks that each option name "the program and the start of its path, never a secret". So
the name is the tool, the first word of the command, and the start of the first path among its
words, on each offered rule's line and in each one rule option
(`"Remove rule 4 (Bash cat ~/Apps/repo/tools/check.sh)"`). This reverses the rule above that only
the first word is printed; Dan approved the reversal on 2026-12-09 ("name by program plus redacted
path start").

**Nothing reaches a name but a tool Claude Code names, a program name or a path already on disk
(#4608).** The first build of
the name showed every plain part of a path whose first folder existed. A review of it found three
things that are only text in a rule reaching the picker: a folder named for an account's address (a
cloud drive's folder is named that way), a folder named by a long run of hex, and the organization
and repository of an API path whose first name happened to be a folder of the project; and a rule
starting with a URL printed the URL's last part as its program. Dan chose on 2026-12-09 to hide any
path part holding an `@` or a long random looking run, anywhere in the path, with client folder
names still showing, and then the bigger version of that: a part is shown only if it exists on
disk, and the program name passes the same test. The conditions, each with a test that fails
without it (each was taken out of a copy of the module and the suite run against the copy):

- A rule the redactor would change shows no path at all, wherever its key sits.
- A word holding `=` is never a path (an assignment, an option's value), and neither is a word with
  no slash.
- Every part of a shown path exists on this machine: under `/` for a word starting with a slash,
  under the home folder for `~/`, under the project for anything else. The first part that does not
  exist, and everything after it, is `...`. A key written where a folder would be is not the name
  of a folder that exists, and neither is the organization in an API path:
  `gh api repos/<org>/<repo>/issues` in a project with a `repos` folder is named `Bash gh repos/...`.
- A part that exists is still `[hidden]` when it holds an `@`, 16 hex digits in a row, or 20 letters
  and digits in a row with both in them, when it is over 32 characters, or when it is not made of
  plain characters, wherever it sits in the path. The parts after it that exist still show:
  `~/Library/CloudStorage/[hidden]/...`, `~/Shared/[hidden]/out.log`. A client's folder name is
  none of those shapes and shows. The shape test is meant to hide too much (L648): hiding a real
  folder's name costs a less exact line, showing a key costs the key. A run of 20 letters with no
  digit is not hidden by shape; a key of that shape is kept out by not being a folder on disk.
- A path is shown to 64 characters, written from `~` under the home folder, so those characters
  reach the project's name.
- The program is the first word that is not an assignment (`NAME=value`), by its last name, when
  that passes the tests of a path part (plain, 32 characters at most, none of the hidden shapes)
  and is on this machine. A first word with a slash is a program only where that path exists, so
  `Bash(https://host/.../<token> ...)` is named `Bash`. The cost is that a rule for a script since
  deleted is named `Bash` too.
- A bare first word is a program only where a folder on the PATH holds a file of that name. A
  second review found the bare word shown unchecked, so a token run as a command was printed:
  `Bash(<a one time code seed> 123456)` showed the seed, and so did a first word of short runs
  between dashes, which the shape test passes. The file is asked for with the same lookup a path
  part gets, inside the same time limit, and only in PATH entries that are full paths. The cost,
  which the review put to Dan as his choice and the round was told to take: a shell builtin, an
  alias or a function is on no PATH folder, so its rule is named `Bash` alone, and so is a program
  the hook's PATH lacks. Counted on 2026-12-09 over the 16 local settings files on the personal
  MacBook: of 1690 flagged Bash rules, 1670 were named with a program before and 1636 are now; 31
  lost it to this test (8 distinct first words) and 76 distinct programs are still named.
- The command's words are read as a shell reads them, quotes honored, and only as far as the
  program. Split on spaces alone, the second word of a quoted value was taken for the program:
  `Bash(PASSPHRASE="<four words>" gpg --decrypt <path>)` printed the second of the four, and
  `Bash(TOKEN= <word> curl ...)` printed the word. So no program is shown after a word holding a
  quote or an escape, after an assignment with nothing behind its `=`, when a quote before the
  program never closes, or for a first word starting with a dash; and a first word holding `=`
  that is no assignment (a URL with a query) is the program word itself, not skipped. A quote
  left open after the program hides nothing, so a prefix rule cut inside a quoted argument keeps
  its program. 3 of the 1690 rules above lost their program to this reading.
- A third review found values a shell reads as one word and this reading split, so a word inside
  one was named as the program when it was itself a program on the PATH (`yes`, `open`): an
  unquoted `$( ... )`, backticks, `${NAME:- ... }` and an array. No token could show that way,
  only the wrong program. So no program is shown after an assignment whose value holds `$`, a
  backtick, an opening bracket, or one of `| & ; < >` (a separator ends the command inside the
  word, so the word after it is an argument of a program named there). The words are split on a
  space, a tab and a new line only, as a shell splits them: a carriage return or any other blank
  character stays inside its word, so `NAME=<word><CR><word> prog` names `prog`. That review
  listed a brace list (`NAME=a{ word , word }b prog`) with them, and the first build of this hid
  the program after an opening brace too. Measured on 2026-12-09 in bash and in zsh, a brace with
  no `$` before it ends at the space and the word after it is what runs, so that word is the
  program and is named; `${ ... }` is covered by its `$`. Counted on 2026-12-09 over the same 16
  files: none of the 1636 Bash rules named with a program lost it, gained one or changed it.
- The name before the bracket of a rule that is not a Bash rule is never shown as typed (Dan,
  2026-12-09). Until then a tool name passed the tests of a path part and was checked against no
  list, so a plain name of 32 characters or fewer was shown as written, and the third review
  showed what that let through: a one time code seed, a word of short runs between underscores
  and a plain short word before the bracket, a bare word in a rule with no bracket at all, and a
  piece cut out of a name at its first dash (`mcp__claude-in-chrome__navigate` read
  `mcp__claude`). Now one of Claude Code's own tools shows as that tool, a name starting `mcp__`
  shows as `an MCP tool`, and anything else shows as `rule`. The name is the whole text before
  the bracket, or the whole rule where there is no bracket, compared with one list in the module
  (`CLAUDE_CODE_TOOLS`): the tools reference in Claude Code's documentation, the tools declared
  in `tools/typescript/claude-code-types/claude-code-tools/`, and the names earlier versions
  used. The installed hook cannot read that types folder, which is outside the payload, so the
  list is written out. The suite, which runs in a checkout where the folder is, fails when the
  list lacks a tool that folder declares (it lacked five with lower case names when the check was
  written), and says the check is unmeasured where the folder is absent. Nothing checks the list
  against a build newer than that folder. The costs: a rule for a
  connected server's tool is no longer told apart by its server, and a tool Claude Code adds
  later reads `rule` until the list has it, which hides the tool and shows nothing typed. Counted
  the same day over the same 16 files: all 13 flagged rules of other tools are named by a tool on
  the list, as they were before, none reads `an MCP tool` and none reads `rule`.
- The label and the name are both handed to the redactor in the same run as the rules, so naming
  adds no process. A name it would change loses its path, and a label it would change loses its
  program.

**Looking a path up follows it, so the lookups have a time limit.** The first build looked up one
name per path so that a path into a disk that is not answering was never followed. Showing only
parts that exist means looking each part up, which does follow the path. So only a rule that can be
in an offer is named (a start with nothing to offer looks nothing up, where every start named every
flagged rule before), each path is asked about once, and the lookups of one sweep share a limit of
2 seconds inside the hook's 10 (both settings, not a measurement): an alarm breaks off a lookup still waiting when it passes, nothing
is looked up after it, the rules are named by what was already known, and the offer says some rules
are named by their tool alone or without their path. Past the limit less is shown, never more. A
program on the PATH is looked up the same way, in each PATH folder until one holds it, so a start
that offers asks about more paths than before (the times are under Cost below). A limit that
is not a length of time (not a number, nan, an infinity) or is longer than the timer takes is
replaced by the 2 seconds, where the sweep used to end on it. The test's stand in for
a disk that does not answer is a lookup that sleeps; the limit has not been measured against a real
mount that hangs, and a mount the system will not let a signal interrupt would still hold the hook
until Claude Code's own timeout ends it.

**One off**, by shape: a `*` anywhere but a trailing prefix wildcard; a path into `dist/` or a temp
folder (tmp, var/folders, TMPDIR, a scratchpad); and, for an exact Bash rule,
literal arguments (a quote, a path argument, a number of three or more digits such as a process id, an
env assignment, a pipe or chain, or more than four words). A prefix rule is one off only when its
prefix carries a quoted string. Measured by counts only on 2026-10-23 against the four local settings
files on the personal MacBook (Downbeat, NurseDex, PostRoll, playeditapp): 1011 rules, 688 exact Bash,
250 prefix Bash, 73 other tools. 605 flagged: 566 literal, 76 temp or dist, 33 a `*` inside, 1
holding a key (a rule can carry several). Of the literal ones, 28 fired on the word count alone and 17
on a process id alone (the process id rule was added after the first count showed 14 exact `kill
<pid>` rules passing as clean); the rest carried a quote, a path or a chain. The largest single group is exact `xcodebuild` commands (104),
which may be a repeated build line rather than a one off, which is why the picker offers removal by
kind and never removes on its own. That count was taken with a fifth temp folder in the list, an
agent worktree (any path through `/.claude/worktrees/`).

**A repository's own `.claude/worktrees` is not a temp folder (#4608, reversing the 2026-10-23 choice
above).** The rule removed on 2026-12-09 allowed one script inside a repository's `.claude/worktrees/`
and was flagged as "a path into dist or a temp folder". A worktree lives as long as its branch, and a
script kept in one is run again and again over that time, which is the opposite of a one off. The
issue asks for it in these words: "never treat a repository's `.claude/worktrees` as temp". Recounted
by counts only on 2026-12-09 over the 16 local settings files on the personal MacBook (2714 rules,
1703 one off): one rule holds a path through `/.claude/worktrees/`. It stops being temp (201 temp or
dist before, 200 after) and stays one off for its literal arguments, so no rule on that Mac stops
being flagged. The four files of the first count hold 939 rules today, none with such a path. Two
things the change leaves as they were: a worktree that itself sits inside a temp folder is still temp
by that folder, and an exact command with a worktree path as an argument is still one off as a
literal argument, like any other path argument.

**`/var/tmp` is a temp folder (#4608).** The temp pattern matched `/tmp` and `/private/tmp` only
where no name character came before them, which keeps a project's own `tmp` folder out and also kept
`/var/tmp` and `/private/var/tmp` out. Nothing showed that while any worktree path was temp by
itself: a rule for a script in `/var/tmp/<x>/.claude/worktrees/` stopped being flagged at all when
the worktree pattern went. `/var/tmp` is the system's temp folder as much as `/tmp` is, so the
pattern now takes it, with or without `/private`, and a worktree inside it is temp by that folder
like one inside `/tmp`. A project's own `var/tmp` further down a path is still not temp. Counted on
2026-12-09 over the 16 local settings files on the personal MacBook (2714 rules): none holds
`/var/tmp`, so no rule there changes category (1703 one off and 200 temp or dist, before and after).
The pattern is therefore proven on invented rules alone.

**Only a new session offers, and only a rule an earlier one saw (#4608).** Claude Code runs
SessionStart again at every resume, `/clear` and compaction, and the hook's input names which in
`source` (the field `rule-files-changed.sh` already branches on, read from the real engine by
`tests/test-rule-files-reload.sh`). The once per set record made each of those the moment a rule
saved earlier in the same session was first offered, which is how a rule minutes old came to be in a
picker. The first fix offered only at `startup`. That left the case the review of it walked: session
A saves a rule, session B starts minutes later, the rule is older than B, and B offered it. Dan chose
on 2026-12-09 to hold a rule back until it has been seen at an earlier session start, which reverses
the 2026-10-23 behavior of saying a flagged rule at the first start that finds it; his approval of
the reversal is of the same date ("offer only once seen at an earlier start").

So a new session records each flagged rule it has not met as seen and offers none of those, and a
rule is offered only from the new session after the one that first saw it: saved in A, first seen at
B's start, offered at a start after B's. A resume, `/clear` or compaction neither offers nor records,
since a compaction that recorded a rule as seen would let the next new session offer a rule minutes
old. When the source is missing or is one the check does not know, nothing is offered or recorded.
That is said only at such a start where a flagged rule is not in the record or is seen and not yet
offered, and at each one while that holds: a source that stopped arriving would otherwise switch
the check off in silence (L506). With every flagged rule already offered, such a start says
nothing. Two new sessions can still start within a minute of each other, so
"seen at an earlier start" is a count of starts and not an age; a minimum age was not asked for and
is not built.

An offer leaves out the rules first seen at that start. It lists, names and counts only the rest,
says how many newer ones there are, and no option holds one. With more than three to offer the picker
is groups, where one pick removes many rules, so the grouped option is worded
`Remove all N seen at an earlier start (M newer left out)` and its command names those N alone.
The flagged, the offered and the newer are all counted in entries of the file, so the first is the
sum of the other two when one rule is saved more than once. The lines said when nothing is offered
(the start did not say how it began, the record could not be read, the rules first seen could not
be recorded) count entries too, where they counted distinct rules and so gave a smaller number than
the offer after them.

**The record.** One file per settings file, `~/.claude/state/local-allow-sweep/<key>`, holding a 12
character sha256 prefix of the whole rule to a line and never a rule's text: a bare one for a rule
already offered, `seen:` before one seen and not yet offered, and `unjudgeable:` before the key of a
file said to be unjudgeable. The two sets share a file so that they cannot disagree, and so that a
record written before the seen lines existed reads as it always did: bare fingerprints, rules
already offered, none held back (the 758 lines of the 5 records on the personal MacBook were all in
that shape on 2026-12-09). It stays on the Mac that wrote it: claude-sync carries the folders in
`MIRROR_DIRS` (`hooks agents commands audits mods`), the skills and the top level files `CLAUDE.md`
imports, `~/.claude/state` is none of those, and neither payload holds a `state` folder.

- *Once per set.* It speaks again only when a rule seen at an earlier start has not been offered, so
  keeping the rules, or removing some, is not repeated every session.
- *A rule that is gone leaves it.* At a new session the fingerprint of a rule no longer flagged in
  the file is dropped, so the same rule saved again is new again: seen first, offered at the start
  after. Before this the record was rewritten only when the check spoke, so a rule said, removed and
  saved again was never offered a second time. For that the record is opened when nothing is
  flagged too. A file never flagged has no record and none is written for it.
- *A record that cannot be read* is no evidence that any rule was seen before. Nothing is offered,
  one line says so with its reason (there is none yet, it could not be opened, it holds a line the
  check did not write), and a new record is written over it, so the next new session offers. The
  line is said the first time a rule is flagged in a project, where having no record is the normal
  case, because a record that was lost reads the same. The record was the only copy of which rules
  were already offered and kept, so the offer after an unreadable one holds those too, once, and
  the start after that is quiet again. The one line says so ("including any Dan was already
  offered and kept"), at a first start as well, since a record that was lost reads the same as
  one never written. Not repeating them would take a second copy of the record
  and a rule for when the two disagree, which is not built: the record is written by a rename over
  the old file, so it is damaged only by something outside the check. A record that cannot be
  written is said at every start, since the rules would otherwise be new for ever and never
  offered.

A file that cannot be judged (unreadable, not JSON, allow not a list) is said once per content, in
its own words, and changes nothing (L11). A redactor that cannot run is said every session and never
recorded, since that is our install that is broken. A detached headless run says nothing and records
nothing.

**Cost.** With no local settings file, one test of a path and no process. With one, python3 reads it
once and runs the redactor once over every rule together, so three processes whatever the rule count;
the record is one small file, opened once. Measured in `test-per-prompt-hook-cost.sh` (0
processes with no file; 3 with 2 rules and with 200, clean and flagged) and by wall clock on 2026-10-23,
15 samples each at load average 85: no file 4 ms median, 40 clean rules 78 ms, 430 clean rules 85 ms,
430 flagged rules already said 84 ms.

Measured again on 2026-12-09 for the seen record and the lookups (#4608), over the 16 real local
settings files on the personal MacBook (2714 rules, 1703 flagged, the largest file 731 rules), by
counts and times only, the module run directly with its own record folder, 9 runs of each arm with
the arms alternating, at a load average of 10 to 12. Naming every flagged rule at once looks 848
paths up, gives 817 names a path and 12 of those a hidden part, and never reached the time limit.

| one session start | before, median (min to max) | after, median (min to max) |
| --- | --- | --- |
| nothing to offer, all 16 files summed, 2026-12-09 | 1119 ms (989 to 1351) | 1121 ms (997 to 1223) |
| nothing to offer, the largest file, 2026-12-09 | 98 ms (91 to 104) | 86 ms (82 to 95) |
| offers every flagged rule, all 16 files summed, 2026-12-09 | 1218 ms (1006 to 1385) | 1097 ms (1050 to 1272) |
| offers every flagged rule, the largest file, 2026-12-09 | 97 ms (91 to 123) | 106 ms (97 to 246) |

On 2026-12-09 a session paid for one file, about 70 ms on average and about 100 ms for the largest, before and
after: the differences are inside the spread between runs. The start with nothing to offer, which
is nearly every start, no longer names any rule; the start that offers is where the lookups land,
about 8 ms on the largest file.

Measured a third time on 2026-12-09 for the programs looked up on the PATH, the module before that
change against the one after, both arms starting from a record of rules seen, the same 16 files and
9 alternating runs, at a load average of 28 to 39. Naming every rule at once now asks about 4335
paths where it asked about 848, with 20 folders on the PATH, and no sweep reached the time limit.

| one session start | before, median (min to max) | after, median (min to max) |
| --- | --- | --- |
| nothing to offer, all 16 files summed, 2026-12-09 | 1288 ms (1164 to 2040) | 1284 ms (1167 to 1495) |
| nothing to offer, the largest file, 2026-12-09 | 99 ms (94 to 111) | 107 ms (94 to 177) |
| offers every flagged rule, all 16 files summed, 2026-12-09 | 1311 ms (1200 to 1616) | 1293 ms (1199 to 1776) |
| offers every flagged rule, the largest file, 2026-12-09 | 117 ms (112 to 137) | 125 ms (112 to 149) |

The start with nothing to offer runs the same code as before. On the start that offers, the largest
file's median is 8 ms higher (2026-12-09) and its fastest run is the same, so the PATH lookups cost at most a few
milliseconds there, inside the spread between runs.

**Removal (L5, L9, L237).** The picker carries ready commands naming each rule as position and
fingerprint. The remove refuses, changing nothing, when the rule at a position is not the one
fingerprinted (the file changed since the sweep), when the file cannot be parsed, or when the backup
cannot be written. The backup goes to `~/.claude-allow-rule-backups/<project>-<key>/` (folder 700, file
600) and is read back before anything changes; never inside `~/.claude`, whose sync keeps out only
names ending exactly in `.local.json` and publishes to a public repository, and never inside the
project, where git would see it. Backups are never deleted automatically (L9). The picked strings are
cut out of the raw text with the comma and spacing that went with them, so every byte outside the
allow list is unchanged; the result must parse to the original document minus exactly those rules,
and is written to a temporary file beside the original and renamed over it, so a failed write leaves
the original as it was, then read back. Two sessions starting in one project at the same moment can
both say it; that is the cost of not taking a lock at session start.

## The running agent cap is a number per Mac, said at session start (#2546)

Dan set the cap at four on 2026-10-16 and asked on 2026-11-09 for seven on the work MacBook, which
that day became an 18 core machine, with the personal MacBook left at four. The global `CLAUDE.md`
is one file both Macs load, so it cannot carry a number per Mac, and four was written out in eight
documents and held by two suites. Three shapes were weighed:

- **A sentence per Mac in `CLAUDE.md`.** Both Macs would read both numbers on every request and
  have to work out which applies to them, which is the reasoning a rule file should spare them.
- **A file each skill reads when it dispatches.** Every dispatcher would need a lookup step, and the
  global rule, which governs any session dispatching agents with no skill involved, would still have
  no number.
- **A SessionStart line (chosen).** `hooks/agent-cap.sh` holds the table and prints the session's
  own number once, after `/clear` and after each compaction too, which is exactly when an earlier copy
  is gone. One short line on every request is the whole cost. `CLAUDE.md` names the line and keeps a
  fallback for a session where it did not arrive, the one number a static file must state, held to
  the hook's default by `test-agent-cap.sh`.

Which Mac this is comes from `lib/this-mac.sh`, the short name every hook reads (#2561); a name that cannot be read is said as that, with the default,
never a guess (L11). The production audit workflow runs in an engine with no shell or file access,
so it takes the number as `args.agentCap` and falls back, logged, to a literal default that its
suite holds to the hook's by running it with none. The scan in `test-agent-cap.sh` finds a number
written where a cap on agents is said, in any payload document; text in double quotes is not read,
because a dated quotation is the record of a decision, not a restatement of the rule, and the lessons
and dated audits are not read, because they record history (L613, L564).

## The builder agent type: a rendered prompt, and no copy in the repository (#3389)

Trials on 2026-11-25 (personal MacBook, three runs an arm) measured two trims of what a builder
loads before its brief: withholding 48 connected servers saved 13,026 tokens of about 82,760, and
loading the lessons core in the agent's prompt in place of every rule file saved 20,398. Dan chose
both ("Servers and rule files (Recommended)"), with the rules a builder must still follow written
into the type.

Those rules are a copy of text whose home is `CLAUDE.md` and the lessons files, loaded into every
builder and believed without checking (L244). So nothing in the type is a hand kept copy of a rule:
`render-builder-type.py` walks `CLAUDE.md`, writes out each file it imports, and carries or leaves
each section by a table of choices with a reason per row. Three shapes were weighed for where the
rendered file lives:

- **Committed in `payload/agents/` with a test that fails when it is stale.** Refused. The sources
  changed in 103 commits in the 30 days to 2026-11-25 and 76 of those were the sync's own, from
  either Mac, with no pull request: the suite would go red on main after most of them, and two
  Macs that each changed a rule would conflict on the rendered file at the rebase, which the
  sync's recovery does not know and hands to a person (L554). The table of contents the core
  imports carries a count per section, so even an added lesson outside the core would move it.
- **Committed, and taught to the sync as a derived file** like `LESSONS-CORE-*.md`. That means
  `is_derived_rule_file` answering for a path inside a mirrored folder, which the conflict keeper,
  the unsent edit report and the rebase recovery all consult. It works, and it widens three
  exemptions for one file.
- **Rendered on each Mac and never carried**, which is the one built toward: the repository holds
  the renderer, the head and the table, and each Mac's copy is a function of its own installed
  rules. It needs one thing from the sync, the file named in the mirror's exclusions so a send does
  not publish it and an apply does not delete it. Dan chose this shape on 2026-11-25 ("Each Mac
  writes its own (Recommended)").

The sync step writes the type at every apply and every send, rather than as an install somebody
runs, because an installed copy goes on being believed after its source has moved (L423): the
watcher sends on each change to a rule file, so the type follows the rules within one send. It
reads the renderer and the rules installed on that Mac, never the payload's, so two Macs whose
rules differ hold types that differ. It writes only when the result differs and through a
temporary file outside the mirrored trees, since the watcher sends on any change under `agents/`
and a rewrite on every send would never settle.

The exclusion is one path in `WRITTEN_HERE`, and three things about it were chosen. It holds on
the receiving side: the mirror deletes on a Mac whatever the payload lacks, so the protection is
the list read where the apply runs, never something derived from what the payload carries (the
suite pulls twice, because the second pull is the one that exposes a protection derived that way).
It names its tree, where an anchored entry of `COMMON_EXCLUDES` is written once for every mirrored
tree and would also leave out a file of the same name in `hooks/` or `commands/`. And the file is
not content in the test for whether a tree holds anything (`tree_holds_files`): otherwise a fresh
Mac whose agents folder held only the written type would read as holding agents, and its send
would mirror that folder over the shared one and clear every agent there (#627). The sync's own
`.gitignore`, the second line the other per Mac files have, does not name the file; that is left
to Dan.

The guard (`hooks/builder-project-rules-gate.sh`) ships in the same change, so the type never
runs without it. It holds on the edit tools, where the decision said "first edit", and judges
each edit by the checkout that edit lands in, so a builder that read the main checkout's file and
then edits in a worktree is sent to the worktree's own copy: the main checkout can be far behind
the branch the worktree was cut from. What counts as a read is the agent's own transcript holding
a Read tool call on that file with a result that is not an error, through the one reader of an
agent's calls (`lib/agent-overrides.py`), which the hand back check also asks. Where it cannot
tell whether a builder read the file it refuses. A payload it cannot parse is refused too when
its text names an agent, because it cannot know that no builder is calling and the stricter
answer needs no exemption from failing closed; a payload naming no agent is the main session's
and passes at the first line. The one case let through with a notice is a subagent whose payload
parses and whose type neither the payload nor the record beside its transcript gives, because
holding every such agent on no evidence would stop the session's other work. Its Python starts
isolated (`python3 -I`), because the folder a hook is started in can be the project being edited,
and a file there named like a module the check imports (`json.py`, `shlex.py`, a folder named
`importlib`) would otherwise be loaded in place of the standard one: it would run inside the check
and could pass a builder that had read nothing, or hold every subagent. The suite plants each.
The two libraries the check calls start Python plainly (one cleans a payload holding a lone
surrogate escape, one writes the notice), so the check leaves the folder it was started in before
it calls either, and holds an agent's edit where it cannot leave. A transcript the payload names
by a relative path is still read against that folder, which the check takes from where the hook
really is: a `PWD` handed down in the environment is believed only as a full path to that folder.
Where it is not one (bash keeps whatever it was given in a folder that has been removed, and a
relative spelling in one that exists), such a transcript is not found and a builder's edit in a
project that has the file is held. The same holds where a full path cannot be compared with that
folder, because a parent of it cannot be searched. No other transcript is read in place of the
one not found, since the one beside the parent's can be a different file, and a subagent whose
payload gives no type is held there too, whatever it edits: the record that would give its type
lies beside that transcript, so the type is not known to be missing. A relative path that cannot
be placed is read under `/dev/null`, and the check asks only whether the path it reads starts
with `/dev/null/`, so a payload that gives a full path that starts so is held the same way; each
refusal is worded to be true of both. A full path that names a place under `/dev/null` by any
other spelling does not start so, and is read as any other full path is.

Every doubt in the table is settled by carrying (a section with no row, a row that matches
nothing), because the failure this change can cause is a rule silently missing from every builder.
The cost of that default is said rather than hidden: an item left out because it contradicts a
builder's own rules (wait for approval, merge the pull request yourself, open a file on Dan's
screen) comes back if its opening words are reworded. `--strict` makes each such case a failure,
and the suite renders the payload strictly, so main says so. The rendered prompt holds no date,
count or hash of its own, so a change to one rule changes that rule's lines and nothing else.

The table's test for leaving something out has a fourth case: a section that governs only work on
a screen. Dan chose on 2026-11-25 ("Cut the UI sections first") to leave out "Progress & Feedback
(UI)" and "Building UI", about 5,900 characters that every builder read again on every request
while few items touch a screen. They are named rather than dropped silently: the head tells a
builder whose item builds or changes anything a person sees on a screen to read them in
`~/.claude/CLAUDE.md` first, and the brief for such an item says so. That too is a rule in a
prompt, and the cost of it failing is a screen built without its rules, which the review of the
screen, not the type, has to catch.

Two things the trial did not surface are true of the type. `omitClaudeMd` is all or nothing, so the
project's own `CLAUDE.md` and the memory index are left out with the global rules; the head tells
the builder to read the project's file, and that is a rule in a prompt (L27), so Dan chose on
2026-11-25 a check that holds a builder's first edit until it has read that file ("Add a guard
(Recommended)"), built with the install step so the type never runs without it. And a `CLAUDE.md` in
a subfolder still loads when an agent reads a file under it: in this repository `payload/CLAUDE.md`
is the global rules file with all its imports, so a builder of this type working under `payload/`
loads the whole of what the type left out (seen once, 2026-11-25, in the run that built this).

The tool list is an allow list because a deny list has to name each server and the two Macs
connect different ones. The trial measured the deny form; that the allow form also takes the
names out of the deferred tool list is not yet measured.

One rule the type carries has its home outside the global rules: the section of
`skills/orchestrate/agent-rules.md` on testing a git setting that names a program (#4036). A review
agent's test once gave real git a `core.fsmonitor` that ran git, which started itself again until
the process table was full, and after that the rule was retyped into each brief by hand. Its home is
`agent-rules.md` because every brief, a reviewer's included, sends its agent there and the global
`CLAUDE.md` loads into every session in every project, where the rule matters only to this kind of
work. The renderer writes the named section out above the generated rules mark, from that file on
each run, so a builder has it even from a brief that skips the pointer. A named section missing from
the file, or there twice, stops the render with exit 2, and the previous prompt is kept.

## A fixture home touches nothing that belongs to the Mac (#1453, #1470, #1486)

rtk's config is one of several things `claude-sync` reaches that belong to the Mac rather than to
the config it is pointed at: the launch agents, launchd itself, the register of clones and the shell
rc, the watcher's two markers (its pid file and the hold), and the sync log. Each defaulted to its real location
whatever `CLAUDE_HOME` was, so a suite that forgot one seam
read, and then wrote, this Mac's own: status reported a real clone's stale failure as a fixture's
(#1453), and `install-schedule`, `install-autosync`, the watch daemon restart after a pull that
changes the script, and both writers of the register (a clone recording itself, and `forget-clone`)
could rewrite, retire or append to the real files from a throwaway run (#1470).

One predicate decides all of them, `claude_home_is_users_own` (L261), and one function,
`store_for_this_home`, answers where a run reads AND writes each store: the seam when one is named
(`SYNC_LAUNCHAGENTS`, `SYNC_CLONE_REGISTRY`, `SYNC_ZSHRC`, `SYNC_WATCH_PID_FILE`, `SYNC_HOLD_FILE`,
`SYNC_LOG_FILE`),
the real location only for this user's own `~/.claude`, and nothing for any other home. A fixture
`watch` is then recorded in no pid file (so a live daemon neither refuses it nor is refused by it),
and `hold` and `release` refuse. One answer for both directions, so a run can never write somewhere it
would not read (L83). launchctl has no seam to redirect: whatever plist it is handed it loads into,
unloads from or restarts this Mac's launchd under the real agents' labels, so it runs only for this
user's own config, and a fixture that names `SYNC_LAUNCHAGENTS` gets its plists written there and
never loaded. `SYNC_NO_LAUNCHCTL=1` still turns it off for the real config too.

A refused write says so, never as done (L11): the installers and `forget-clone` stop before
touching anything and exit 1 naming the seam that would take the write, a restart that was skipped
says why, and an install into a fixture's own agents folder says it was not loaded. The one silent
case is a clone recording itself in the register, which happens on every locked command and is
silent on every failure by design. `run-all-tests.sh` follows the same rule for the register (the
apply that excuses a changed rule file) and for the register, shell rc and both watcher markers on
its list of live stores; `lesson-entry-check.sh` reads the register by it, and says an entry under
a fixture home was not checked and why; `sync-stuck-notice.sh` reads the launch agents by it. The
hooks that guard writes into a clone's `payload/` (`payload-write-gate.sh`,
`payload-revert-warning.sh`, through `lib/sync-clone.sh`) keep the real watcher markers whatever
`CLAUDE_HOME` is: they ask about the real watcher and a checkout, never about a config under test,
so this rule is not their question (L342).

The sync log followed in #1486. Every line `claude-sync` appends itself goes through
`sync_log_line` (a held back hooks block, a leftover removed, what a notification would have said
while the Mac is asleep), and under a fixture home with no `SYNC_LOG_FILE` it now writes nothing and
says once per run that its lines went nowhere and why, rather than once per line. Nothing in the
tool, the watcher, status or any hook READS the log; it is for a person. The launch agents still
point their output at `~/.claude-sync.log` whatever `SYNC_LOG_FILE` is, because those jobs run as
this user's own config with no seam in their environment, so that is where their own lines land; and
they are only ever loaded for that config. `run-all-tests.sh` hands every suite a `SYNC_LOG_FILE` of
its own, as it does the issue spool, rather than bracketing the real log among its live stores: the
live watcher appends to it throughout a run, and an append is the one change that bracket excuses.

A suite that starts `run-all-tests.sh` against fixture suites hands those runs a config folder of
their own (#1970): it sources `lib/fixture-runner-home.sh` and calls `fixture_runner_home` once,
before its first launch, which plants every store the runner reads from `CLAUDE_HOME` (each with a
little content, so a fixture run still compares real files) and points `CLAUDE_HOME`, the Mac store
seams and the suite timing store under a throwaway directory. Before it, the fixture runs in `test-run-all-tests.sh` (151
of them in one traced full run on 2026-10-31, and no other suite's) bracketed the real `~/.claude`,
and a suite run on its own, the way builders run one, has no enclosing run to leave them to, so a
sync install or a settings save landing in one fixture run's window failed an unrelated case. What
that gives up: a fixture suite writing the real folder is not caught by the fixture run around it.
Those fixtures are written by the suite that starts them, and the guard on that suite is the run it
is part of, whose window contains every fixture run's.

A run of `run-all-tests.sh` started under another run (a suite testing the runner against fixture
suites) judges only the live stores no enclosing run already brackets (#1964). Each run exports the
stores it and its enclosing runs bracket, with its own run id, and a nested run hands over only the
stores on that list, and only when that id begins the id it was started under. The enclosing run's
window contains the nested one's, so a fixture suite that writes the real `~/.claude` is still caught
there; what the nested bracket added was a second, shorter window that a legitimate writer lands in
with nothing to tell it from a suite. On 2026-10-30 that writer appended `outputStyle` to
`settings.json` by hand, a key claude-sync did not write then (it shares it since #1962, and
a change to it is now counted, #1969), so no sync record could have explained it. A store nobody encloses, such as a
fixture's own home, and every store of a run started on its own, are judged exactly as before.

A run started on its own still had that writer to face, because `settings.json` is saved by the
person at the keyboard (Claude Code's /model, a plugin toggle, a permission granted for good, or a
hand edit) as well as by the sync (#1969). Who wrote the file cannot be asked: macOS records no
writing process without root, and a write leaves no open handle to find afterwards. What changed
can be read, from the copy taken before the run, so a change to `settings.json` is excused as a
person's edit only when three things hold together: both copies are JSON objects, at least one
setting was carried over with its value untouched, and every setting that changed is one no code in
this config writes. claude-sync is the only writer of that file in the repository, and the settings
it writes (the hooks block, `env` for the mods, `statusLine`, and every key `SHARED_SETTINGS_ALLOWED`
admits) are listed in `LIVE_SETTINGS_CONFIG_KEYS` and stay counted whoever changed them;
`test-live-settings-edit.sh` fails when claude-sync writes a setting the list does not name. That
list holds `permissions` since #3563, because the sync adds the shared deny rules under it, so a change
under `permissions` during a run (a permission granted for good, or a rule added by hand) is counted
too, as a person's /effort pick on a shared model already was. The name
of a setting alone would excuse a suite that writes that name, so it is never the only test. What the
rule lets through, and the verdict says so: a suite that edits the real file in place, keeping every
other setting, and changes only a setting this config never writes. No suite here writes it that way;
they write whole fixture files, or edit the hooks block, and both are still caught.

## An absence is a deletion only where something was there before (#627, #781)

The mirror cannot tell "this Mac deleted it" from "this Mac never had it" by looking at the folder,
and guessing wrong in either direction loses a decision. Both cases are now answered from a record
of what this Mac held, never from the folder alone.

An EMPTY TREE (#627) clears the shared copy only when this Mac held files in that tree at its last
send or apply (`.trees-seen`, the same rule `.mods-seen` already applied to mods). A fresh Mac's
empty folders used to wipe that tree from the repo until the other Mac sent it back.

A MISSING FILE (#781) is a deletion made here when the commit this Mac last applied held it and the
shared repo has not changed it since. The apply holds it back like a local edit, so a pull before
the next send does not restore it, and that send carries the deletion. A file the other Mac has
changed in the meantime is restored, newer, because a deletion against an edit is the one case
where restoring is what loses nothing (L5). No manifest was added: `.last-applied` already names
the commit, and git already holds its tree.

A PRESENT FILE the shared repo deleted (#331, #1009) is the same question the other way round. It
is judged by content against every version the repo ever held for that path, never by
`.last-applied` alone: on 2026-10-09 the work MacBook's marker was already past #995's deletion of
`mods/scope-modes/hooks/ghargs.ts` while the version three edits before it sat in its home, and
the first form of the guard, which compared against the deleted version only, published it and
turned main red. The version deleted is a leftover whenever it was written. An earlier version is
one only when its mtime is older than the moment this clone's HEAD first held the deletion (read
from the reflog, both on this Mac's clock), because writing an older version back on purpose is a
decision the content alone cannot tell from a copy that sat there. A leftover is not sent; anything
else is this Mac's work and is sent, with a line saying it puts back a deleted file and why. A
tombstone list was considered and not built: the history already records every deletion and every
version, and a second record of the same facts is one more thing for the two Macs to disagree on.

The APPLY asks the same question (#1013), through the same function, `deleted_path_verdict`, so the
two cannot disagree about one file. Before it, a local file the payload lacked was kept as unsent
work whenever `unapplied_paths` did not list it, which is exactly when the marker is already past
the deletion, and the pull promised it to the next send, which then refused it. Now a leftover is
left out of what the apply holds back, so its own `--delete` removes it, and the pull says so and
names the commit holding it. With `SYNC_ACCEPT_DELETIONS=0` it stays, and the pull says a send will
not carry it, once per copy through the same `.resurrected-reported` record the send keeps.

A RENAME is a deletion of its old name (#1915). git reads a commit that moves a file with its
content unchanged as a rename, and with rename detection on, which is git's default, a listing of
names prints only the NEW one. `unapplied_paths` then never named the old name, the list of paths
the repo ever deleted never held it, and the copy still here at the old name read as an unsent
local edit: every pull kept it and the next send could publish it back. So every listing whose
names decide what is applied, kept or deleted passes `--no-renames` (`unapplied_paths` both times,
the deleted path walk under `deleted_leftovers_here`, and the paths a dropped snapshot touched).
Each now names exactly the paths the repo removed, so nothing is deleted that the repo still holds.
A copy at the old name edited here and never sent is the ordinary case of both Macs changing one
file: `preserve_local_conflicts` keeps it beside its name as a conflict copy before the apply's
`--delete` runs. The send's test gate keeps rename detection, because the new name is the one its
suites are found by, and pairs the old name with every check the new one has, so a red suite holds
back both and the send does not publish the hook's removal without its replacement; it launches no
suite a send without a rename would not. Listings left with rename detection on otherwise are those
that only choose what to read or scan, and the overlap check before a send over untested commits,
whose merge is itself rename aware.

## A shared file that becomes a Mac's own is moved before the mirror runs (#1526)

The /pennie-dev-update registry names work repositories and was tracked in the payload, which is a
public repository. It is each Mac's own `skills/pennie-dev-update/repos.local.json` now. Taking a
file out of the payload is not enough to make it local: the apply mirrors with `--delete`, so on the
next pull every Mac would have deleted its copy, and the changelog gate, which refuses a missing
registry, would then have refused every merge there (L5). The removal had to be made safe on the
RECEIVING side, by the version of the tool that arrives with it.

So `MOVED_TO_LOCAL` in `claude-sync` lists `<old>|<new>` pairs, and two things follow from each:

- `move_shared_files_to_local` runs first in every apply, before the rule file merge, the conflict
  copies and the mirror. It copies the old file to the new name, compares the copy byte for byte,
  and only then removes the old one. If both exist and match, the old one goes; if they differ, the
  new one is kept and the old one is set aside beside it as `<new>.shared-copy-<time>`. Every
  outcome is said and recorded in the summary. It refuses a new name `LOCAL_FILE_GLOBS` does not
  cover, because that move would publish the file it exists to keep out.
- The OLD name joins `COMMON_EXCLUDES`, anchored at each tree's root, so in both directions it is
  never carried and never deleted. A copy recreated under it by old habit is not sent, and the next
  apply moves it.

The pull that brings the change re-executes into the new script before applying it
(`reexec_after_self_update`), which is what makes the move run before the mirror on the very pull
that removes the shared copy. The one window it cannot cover is a pulled script that fails its own
self test, when the old copy applies: then the old copy's mirror removes the file as any deletion,
the gate refuses with the path to create, and the last shared version is in the sync clone's history.

Rejected: leaving the move to the skill's reader on first use (the mirror deletes the file before
anything reads it), and two releases, one adding the local name and one removing the shared file
(it delays a public disclosure fix by a release, for a window the re-execution already closes).
`tests/test-dev-update-registry.sh` builds both Macs and the shared repository, applies the removal
as a merge from elsewhere would, and holds that the registry survives, the gate passes, and neither
the local file nor an old name copy reaches the shared repository.

#1568 moved a second list the same way: `hooks/main-to-dev-repos.txt`, the repositories merged main
into dev after each merge, which named a work organisation. It is a list of lines, not JSON, and the
move copies bytes, so `LOCAL_FILE_GLOBS` gained `*.local.txt` and its copies rather than the file
being reshaped in the same step: a reshape needs a converter in the move, which is a second
mechanism, and a reader of two formats. Its reader, `sync-main-to-dev.sh`, says a missing list on
every merge instead of standing down as it did while the file travelled (L11), and an empty list is
the deliberate way to sync nothing. `tests/test-moved-to-local.sh` reads `MOVED_TO_LOCAL` out of the
script and proves the move for every pair it lists, so a pair added later is proved on the day it
lands. Sleep mode's lists moved the same way, `mods/sleep-repos.json` to each Mac's own
`mods/sleep-repos.local.json`, once Dan let the one line naming the file in the scope-modes mod
change (it is printed in sleep mode's messages, so the design round guard asked him). The cost is
that a bedtime answer no longer reaches the other Mac, which asks its own; the reader already
closed every repository for the night on a missing file, which is the fail closed behaviour a
Mac without its own copy needs.

## The work's organisation names are found by hash (#1568)

The work's private repositories live under two GitHub organisations, and this repository is public.
`hooks/lib/work-names.py` finds a name wherever it stands as a whole hyphenated run inside a token:
an owner, a URL, a fixture file name before an underscore, or the tail of a longer login. It holds
the two names only as sha256 hashes, so it does not publish what it guards and a search for them
finds nothing in it. On a Mac with the dev update registry it also reads, through that registry's
one reader, the owner of every repository listed, so an organisation added there is guarded on that
Mac from the next scan; CI has no registry and checks the hashes only, and says so. It never prints
the name it found, because CI logs of a public repository are public and a refusal is read in
transcripts.

Deliberately not a name: a product or repository name on its own (`name#123`, a checkout folder,
a product in prose). Without the organisation it locates nothing, it is the vocabulary hundreds of
lessons are written in, and `name#N` is what `lesson-fanout.sh` parses to skip the repository a
lesson came from, so provenance drops the owner and keeps the name. The same login without its
hyphen is a different GitHub account and the company's public web domain. Flagging repository names
would also flag English words (a colour named in a vendored skill), which only an exemption list
could quiet, and the scan has none.

Where it runs: `tests/test-work-names-tree.sh` runs it over every file git would publish, before
every push (it lists the tree, so the pre push scanner gate runs it) and in CI; and every send runs
it, as `scan_work_names` in `claude-sync`, over what it is about to publish, after the secret scan
and the same way: a refusal names file and line, is recorded in `.send-refused` as its own cause,
and stops the send. That second place is the one that matters most, because lessons are written on
a Mac and published by the sync with no pull request in between (L280). It could only be wired once
the last tracked mention was gone, or every send would have been refused. A scan that cannot judge
(no python3, an unreadable registry, a file listing that failed or found nothing) refuses the send.

Text that is never a file (#1995). This repository squash merges with the commit messages as the
body and the title as the subject, so a name in a message lands in main without passing any of the
places above; on 2026-10-31 one reached a builder's commit and was caught only by reading it. The
scanner gained `--texts0-from`, a NUL separated stream of label and text that `git log -z
--format='commit %h%x00%B'` writes as it stands, so a message is judged by the same rule and reported
in the same words as a file, by label and line. Two places ask it, each the one that already reads
that text. `scanners-before-push.sh`, already the push gate for this repository's published content,
reads the messages of the commits a push adds through `lib/work-names-messages.sh`: what is on
neither the upstream nor the remote's default branch, so nothing already published is judged again.
It asks first, because a tree pass is remembered by tree and a reworded message keeps the tree, so it
must never ride on that memory. A push chained after its own commit is refused, since that message
does not exist yet and judging only the commits already made would pass the one most likely to carry
the name. `check-work-names-merge.sh` is a merge gate of its own rather than a part of
`check-closing-merge.sh`, which already reads the body: that gate judges every repository and has an
override for a body quoting the phrasing, and folding this in would have let one override skip both
rules. It judges a repository whose pull request base holds `payload/hooks/lib/work-names.py`, read at
the base so a pull request cannot remove what judges it, which keeps it off work repositories that
name their own organisation. The merge gate has no override, and the push refusal offers none,
though the push gate's own `SKIP_SCANNERS_CHECK=1` still skips everything it does; the merge gate
reads the commit messages too, so a message pushed past the one is judged by the other. Both now
match work repository names as well (#2111, below the #2105 record).

A pull request of 100 commits or more used to be refused at the merge, since gh's one answer holds
100 of its commits and the rest would pass unread. The only way through was to squash the branch
and force push, which sleep mode refuses, so a finished pull request waited for morning (#5965).
The gate now reads every commit, 100 to a request, from GitHub's REST comparison of the base and
head commits the pull request names, and reads the pull request once more after the last page. Two
commits name a list no push can change, so the pages cannot shift under the read, and the second
read catches a head that moved meanwhile. The route was chosen by measurement on a public pull
request of 1,370 commits (2026-12-31): the pull request's own commit list stops at 250 in REST and
in GraphQL, where it still states the total of 1,370, GraphQL's comparison stopped short as well,
and the REST comparison gave all 1,370 in 14 pages of about a second each. A list is passed only
when the count read, the total every page states and the pull request's own count are one number of
distinct commits at an unmoved head; anything else, a failed page and a spent read budget included,
refuses in its own words. That budget is what bounds the length: about a thousand commits fit.

So does a copy of the tool with no scanner beside it (#1621). #1568 let that send go ahead with a
notice, on the reasoning that only a copy run outside its checkout lacks the scanner and several
suites run one on purpose. That made the guard fail open in exactly the state nothing else watches,
so the suites now give their copies the scanner (`seed_work_names_scanner` in
`tests/test-claude-sync.sh`), as they give them `unmanaged-skills.sh`, rather than the tool
exempting them.

The override, `SYNC_SKIP_WORK_NAMES_SCAN=1`, stayed (#1621, the option the issue recommended): a
false positive would otherwise stop every send until a scanner change shipped. It is shaped like
the other one run overrides. Every use says on stderr that the send was not scanned and writes the
same to the sync log, so an unscanned send leaves a record. The change watcher ignores it and scans,
because the watcher sends on every change for as long as it runs, and an override in its
environment would be a standing exemption rather than one run.

Public pull request and issue text names no work repository either (#2105). On 2026-11-02 a pull
request description here named a work repository three times, copied from the issue it closed; both
were scrubbed by hand, and Dan's answer to how to stop it recurring was "Scrub and file a gate". The
leak was a repository name, which the record above leaves out of the file scan on purpose, so
`check-work-names-publish.sh` departs from #1568 for public text only: it refuses a title, body,
comment, review or body file naming a work organisation or a work repository, before a gh command
or a gh api write posts it to a repository GitHub reports as public. The file scan and the send scan
keep #1568's rule unchanged, because their reasons still hold there: lessons are written in product
names, `name#N` provenance is parsed by `lesson-fanout.sh`, and an English word that is also a
repository name would need an exemption list. A pull request or issue body has none of those
readers, and the reason to keep a name out of it is the one that leaked. The names are read live on
every judged command, from the repo digest's repository list, this Mac's dev update registry and the
two hashes, and never written to disk, so the list does not become a published file. Unlike the file
scan the refusal shows the name it matched: it goes only to the session, which already holds the
command text the name is in, and a refusal that hid the word would leave the text unfixable.
Whatever the gate cannot tell is refused (the visibility or the list unreadable, an unreadable body
file, an unparsable payload, its budget spent), and it has no override. The rule for whether a gh api
call writes moved into `gh_issue_scan.py` so the session link gate and this one read a write the same
way. Measured against this repository's own history on 2026-11-02, the rule would have refused 82 of
856 pull requests, 136 of 1250 issues and 23 of 1079 comments, which is the gate doing its job.

Commit messages name no work repository either (#2111). A commit message becomes the squash body in
main, so it is public text with the same reason to keep a repository name out of it as a pull
request description, and the #1995 checks were matching organisation names only. They now pass the
scanner `--work-repos`, which reads the work repository list through the reader the publish gate
used to hold alone: that reader moved into `lib/work-names.py` (`GitHub`, `work_repo_names`,
`odd_hit`, `CannotTell`) and the publish gate now calls it, so the two cannot drift into two rules
for one list (L370). The flag is refused beside file paths, so the file scan keeps #1568's rule.
Names are refused in plain prose as well as `owner/name` and `name#N`: measured over the commits on
main since 2026-10-01, most of the messages the wider rule would refuse name one only in prose, so
a rule limited to the reference forms would have missed most of what it exists for. Some listed
names are also ordinary words, and a false hit on one is fixed by rewording the message, with no
exemption list, because an exemption is a place a real name can hide. A list that cannot be read,
or a read past its budget, refuses rather than passes (L98). The merge gate hands the read what is
left of its own deadline and refuses with under 3 seconds left, because Claude Code killing a hook
that overruns its timeout lets the merge through.

Two more sources for public text (#2184). The #2110 scrub found its second pass catching names the
gate let through: three work repositories on the work MacBook's project list that neither the list
nor the registry holds, and an organisation's login without its hyphen, which is its web and email
domain. `work_repo_names` now also reads every project folder in the "On Dans-MacBook-Pro" block of
the Projects section in the global CLAUDE.md (`work_mac_projects`, two directories above
`lib/work-names.py` in the repository and installed), so the gate and the message checks gain both
at once, and a CLAUDE.md it cannot read, or one with no such block or no project in it, refuses as
the list does. The hyphenless login is matched only as a domain, after an @ or before a dot and a
top level domain, never as a bare word: the same letters can be an ordinary word, and a bare match
would refuse prose that locates nothing, which is what #1568 left it out for. A project folder that
is such a login was at first judged by that domain rule alone, so the project's own name passed as a
plain word; since #2190 it is a project name like the others, refused as a plain word wherever it is
written, and its hash is in `WORK_PROJECTS`. That word is no dictionary word, and measured over this
repository's tracked files, its commit messages and every issue and pull request, no occurrence was
ordinary prose. The organisation's bare hyphenless word with no project of that spelling is still
prose. The domain rule tries every way of putting one or two hyphens back into the word against the built in
hashes, so the login is never written down. `tests/test-work-names-tree.sh` reads the real block,
printing only its count, so an edit to CLAUDE.md that breaks it fails a suite before it is
installed rather than refusing every public write on both Macs.

Whose list a Mac's own file is (#4852). Since #4845 each Mac keeps a `projects.local.txt`, and the
personal MacBook's lists that Mac's own projects, this repository among them. `work_mac_projects`
read whichever file was beside the CLAUDE.md as the work MacBook's, so on the personal MacBook the
gate took this repository's own name for a work name and refused every post to it, with the name
only in `--repo`. The file now says which Mac it lists, on a line `Mac: <short hostname>`:
`lib/write-project-list-local.sh` writes it, and adds it above everything an older file held, with
nothing else changed. `check-project-list.sh` never writes it: a check that rewrote the file it
inspects would be run by somebody only looking, so it reads a file with no line as this Mac's own,
checks its entries and says the writer adds the line. The scanner reads a file's entries as
work names only where that line names the work MacBook. A file naming another Mac, or whose lines
do not name one Mac, is not read on any Mac, and the check gives it its own exit code. A file with
no line was written before the line existed, on the Mac it is on, since the sync never carries it.
So it is the one case judged by the Mac the scanner runs on, asked of `lib/this-mac.sh`: on the
work MacBook it is read, and anywhere else, or where the name cannot be read, it is not. Without
that, the work MacBook would pass the names only its file holds from the day this is installed
until somebody ran the writer there. The two readers of the line, `pl_list_mac` for the check and
the writer and `list_mac` for the scanner, are held to one answer by the case "both readers of the
Mac line say" in `test-write-project-list-local.sh`, for the shapes it lists. The scanner says on
stderr which of these it did. `WORK_NAMES_HOST` sets that Mac for a suite and is believed only under
`HOOK_TESTS_RUNNING=1`, so no case depends on the Mac it runs on. Two names the
work MacBook's file gives are still not work names: a project the public CLAUDE.md lists under
another Mac, which is public already, and the repository a gh call posts to (`posting_to`), since
that Mac's list holds a checkout of this repository. Only a name that list alone gave is left out,
so neither lets through a name that the hashes, the work repository list, the registry or the work
MacBook's block in the public file holds; the hashes and the work repository list each have a
check of that in `test-work-names-publish.sh`. `lib/posted-text-scan.py` applies the same
`posting_to` to the repository it scans, since text already posted there names it
(`test-posted-text-scan.sh`). The message checks do too: `--work-repos` takes the repository the
messages belong to as `--posted-to`, which `check-work-names-merge.sh` hands it from the pull
request's own address and `lib/work-names-messages.sh` from the last part of the checkout's origin
(the name alone, since the address can hold a credential). With none handed in nothing is left
out (`test-work-names.sh`, `test-check-work-names-merge.sh`). So every reader of the work
MacBook's own list asks one rule about the repository its text belongs to. The writer refuses on a
Mac whose
projects the public CLAUDE.md lists today, which keeps no file of its own. The guard on gh does not
print the scanner's sentence: its error output belongs to the calling script, which may capture it
with gh's answer.

GitHub writes made inside a script (#2183). On 2026-11-03 a scrub made 239 GitHub edits as gh calls
inside a Python script, and the gate judged none of them: a PreToolUse hook sees the Bash command,
which was a python command. Reading scripts for gh calls cannot be made complete (a script builds
its arguments at run time), so the rule moved to where every gh call passes: `hooks/bin/gh`, a guard
named gh, which `gh-guard-path.sh` puts first on PATH at SessionStart by writing an export to
`CLAUDE_ENV_FILE`. Measured on Claude Code 2.1.318 before building: that export is first on PATH for
every Bash command, inside a subagent's too, while a mod's bin folder is appended last and so can
never shadow gh. The hook runs at every SessionStart of a session (a start, a resume, a clear, a
compaction) against the same env file, so it writes the export only when the file does not already
hold that exact line; before that, one shell read on 2026-11-25 carried it 33 times (one sample,
#3619). A file it cannot read
gets the line as before, so the check never leaves a session without the guard, and an older line
naming another guard folder is kept, with the newer one written after it. The guard runs the same module (`--gh <real> -- <args>`), so the rule has one
implementation; it refuses with exit 1, withholding the name it matched because a script's error
output can land in a log, and otherwise execs the real gh, its exit code and its standard input
unchanged (a body piped in is copied to a temporary file, judged, and handed on). Any exception
refuses. Both modes take the guard off PATH at import, or the gate's own gh reads would start the
gate again.

The merge gates asked from the guard (#4485). A merge a program runs (make, a Python subprocess, a
package script, a Monitor's shell) was handed to no merge gate, for the reason above: the gates are
hooks on the Bash command. Reading each kind of file for a merge does not end (#4360 lists the
programs), so the question is asked where the gh call passes. The guard writes the call as the
command a session would have typed and hands it to each merge gate as a hook payload, the way
`merge-when-ready.sh` already asks them, so every rule keeps its one implementation and the guard
decides nothing itself. The choices inside that follow. The gates read the lessons review's read
key and git's folders from a command's words, and a program's gh has those only in its
environment, so the guard writes each one the environment holds in front of gh. An override word
(`ALLOW_*`, `SKIP_*`) is the exception: the guard writes none and takes each out of the environment
a gate runs in, so a program that exports one gets a merge judged without it. The first build
carried them, so that a typed `ALLOW_RED_MERGE=1 gh pr merge` would not pass its hooks and then be
refused by the guard; that was given up on purpose, because the guard cannot tell a word a session
typed from one a program exported, and carrying both let any program override every gate. The cost
is that a typed override no longer clears a merge that goes through the gh on PATH, and nothing
built here gives it back: that would take a record a hook leaves for the guard when it reads an
override on a typed command, which is a decision of its own. The gates run a second time for a
typed
merge and for the helper's own, because nothing a hook could leave behind to say "already judged"
is worth more than a file any program can write. And the reader, which costs about half a second
under load, is loaded only for a call both filters send on: the first filter every gate asks, then
whether `merge` or `api` is an argument of its own, since gh takes a command's name only as a whole
argument. A gate that ran out of its own time decided nothing, so the guard asks it again (4 asks
in all, 30 seconds apart, both settings), as the helper does (#2558): asked once, under a heavy
load the helper's merge would be refused by the guard on a gate the helper had just been allowed
by. The helper keeps its own loop and its own named gates. Each gate has its own place in the
helper's run and its own stop sentence, and the helper may not source what loads the reader
(#3772), so the two share the gate files and the listing its suite holds it to, and not the asking
code. What no guard on PATH can see (gh by its full path, curl to the merge
API inside a program, a session elsewhere) is GitHub's to refuse, through a ruleset on main
requiring the `tested` commit status the tests workflow's fan in posts
(`tools/main-requires-ci.sh`; a status and not the `suite` check, which a job skipped on a draft
passes, #5018). That rule also refuses a commit pushed
straight to main, which is how `claude-sync` published (46 of the 348 commits on main in the two
weeks to 2026-12-05), so who is on its bypass list decides what it stops, and applying it is
Dan's decision. Once it was applied, with only the admin role on the list, `claude-sync` sends
through a sync pull request instead ("Sending through a self merging pull request", #4675).

Who made a merge call (#4610). Asking the gates from the guard put the call a repository's own
merge tool makes in front of `block-red-merge.sh`'s rule that such a repository merges only
through that tool, in the same words as a typed merge, so the rule refused the tool it names and
the repository could not merge. Measured on 2026-12-07 in a fixture repository carrying each
declared tool, with every gate the guard asks, that rule was the only refusal: each other gate
allowed the tool's call, as `test-merge-tool-caller.sh` now holds every gate to. The rule needs to
know who is calling, and there were two ways to tell it. A marker
(the tool exporting a word, or the guard setting one for the gates) is something any program or
session can set, which is the reason the guard already hands the gates no override word. So the
gate reads the processes the call came through: `ps -A -ww -o pid=,ppid=,command=`, once, by its
full path, walked up from the gate itself. `-ww` is what keeps a long command line whole, where
`ps` would otherwise cut it at the width of the screen. The guard is not asked to do the reading and pass the answer
on, because the answer would then be a word in the gate's environment again; each gate that needs
it asks `mc_tool_caller` from its own process, under the guard or as a hook.

A command line is not taken at its word either, because it is only what a process was handed.
The first version read the table's line alone, and its review found one typed command that wears
the tool's line with no file written: bash's `exec -a` sets a first word that is itself
`bash .github/scripts/merge-pr.sh`, over a process running anything. Measured on 2026-12-07 on
macOS, through the real guard, that call, `find` started under the name `bash`, another script
beside a folder named so its words reach the tool through a link, and a `BASH_ENV` file that makes
the call before the tool is read were all let through. So a process counts as the tool only when
four things hold, the last three read from the system (`lsof` by its full path, or `/proc`) and
not from the process. Its first word, read by itself (`ps -o comm=`, which on macOS is that word
with its spaces), names an interpreter and no option follows it, since some options make the
file a mere word of another command (`bash -c`). Every way of reading the words after it as a
path that exists is the repository's own tool file, the same file and not one of the same name:
the table writes words with nothing around them, so where two readings exist the process does
not count. The program the process is, is an interpreter. And a shell holds the file open: bash,
sh, zsh and dash were each measured holding their script open through its last line and inside a
function called there, and bash has not opened it while `BASH_ENV` runs. Python reads its script
whole and closes it before the first line runs, so nothing of that kind exists to read for a
Python tool. Then the file must be the blob the commit at HEAD holds. HEAD, not the default
branch, so a pull request that changes the tool can be merged by the tool it carries, as
committed.

What is left is written in the header of `lib/merge-caller.sh`, and none of it could be closed
from outside the process: a relative path is read against where the process is now, not where it
started; an interpreter's environment and start files can run other commands under the tool's
real command line (for a shell the start file must now open the tool's file as well); the other
files a tool loads are not compared with the commit, and a Python tool finds a module in its own
folder first; PATH decides which `gh` the tool's own words reach; a process other than a shell
can write over the memory its command line is listed from; the file is compared when the gate
runs, not when the process read it; and a program is an interpreter by its file's name alone, so a
copy of another program saved as `python3` passes that check and skips the open file check that
follows it. The rule it lifts chooses the route and nothing else, so what
such a construction gains is a merge that is still green, level with its base and pinned to the
commit that was judged, made without the tool's own waiting and its check afterwards.

A merge the call's words do not name (#4360). The issue's own routes (a Makefile, a Python file, a
package script) were closed by the guard, wherever gh is found by name. What was left through gh
was a document `gh api graphql` reads from a file or standard input, and a gh alias. Reading each
is the same choice as before: the question is asked where the call passes, and the gates keep
their one implementation. Three choices inside it. A document read from a file that merges a pull
request is refused, never judged on the pull request's state, because what a gate read from a
file is not held to what gh sends when the command runs, and a merge can always be written into
the command. A command that names a merge and sends a document from a file is still refused
unread, as before: reading it could only let through what is refused today, which is a loosening
and Dan's to decide. And the aliases are read by the reader the work names judge already had
(`expand_alias`), asked through a second mode of the same file, so there is one reader of `gh
alias list` and the guard's own list of gh's commands only saves starting it.

The address a `gh api` call is sent to (#4599). The reader took a call as GraphQL only when its
address was the bare word `graphql`, and gh sends `/graphql` and the whole address to the same
place. Two things can be known about an address and only one was measurable. Where gh sends each
spelling was measured against the real gh with every connection handed to a closed local port,
and the suite keeps asking it. What GitHub's servers do with a path that is not written exactly
was not, because asking them is a request to GitHub. So the reader places an address only when
the request gh makes is exactly GitHub's GraphQL address or a plainly written merge endpoint, and
refuses a call that names a merge at any address a looser reading could take for either. Refusing
is the side to be wrong on: a spelling that turns out harmless costs a retyped address, and one
read as harmless that a server accepts is a merge no gate saw. An Enterprise host is refused the
same way, by `--hostname` or by a whole address. gh does send GraphQL there (measured:
`https://<host>/api/graphql`), but the gates resolve a GraphQL merge's node by asking gh with no
host named (`mt__node_target`), which is github.com, so a node from another host would be judged
as whatever github.com holds under that id, or as nothing, and reading the wrong pull request is
worse than reading none. The REST route keeps its
reading of `--hostname`, since there the host is part of the repository the gates ask about.

The filter in front of that reader (`mfw_names_graphql`) answers from a command's text, and it
was wrong in both directions before it settled. It first left placeholders out, so an address the
reader refuses never reached it, and then took a placeholder anywhere as a possible GraphQL
address, so a comment body piped to `repos/{owner}/{repo}/issues/7/comments` was copied into a
file and an alias sending one was refused as a GraphQL call. It now asks the reader's own
question, whether the placeholder may be the last segment of the address. Two narrower readings
were weighed and left. Reading `repos/{owner}/{repo}` at the end of an address as the repository,
which the reader does, needs the words before the placeholder, and a quoted address with a space
in it (`'x repos/{owner}/{repo}'`) is the same text as two words, so the filter would pass an
address the reader refuses. Asking the reader itself costs a Python start on the calls the filter
exists to keep from it. So the filter may be wider than the reader and must never be narrower, one
definition is asked everywhere it can be loaded, and the suite holds it to the reader's own
placing of each address.

That filter was asked only beside a file, since a GraphQL document that names no merge in the
command has to come from one. A merge endpoint needs no file: a PUT to
`repos/acme/widget/pulls/7/%6Derge`, or to `.../pulls/7/{repo}` in a checkout whose repository
is named merge, holds none of a merge's words, and the reader, which refuses both, was never
handed either. So the endpoint has its own filter (`mfw_names_merge_endpoint`), which shares the
reading of escapes and placeholders and adds the word merge in any capitals. It is asked only of
a text that names `api`, the one gh command that requests an address. Without that test every
command holding an escape (a printf format, a date format, an encoded URL) would load the reader
in every merge gate. The cost of the test is that the word can be split by shell quoting
(`gh a''pi`), as the word merge always could, and the guard on gh, which reads the words gh was
handed, is what sees those. An address held in a variable, and one in a script file the command
runs, are left to the readings that start from a merge's words: widening which variables are
filled in sends more commands to the refusal for too many combinations, and the script reading
keeps only the lines that name a merge, so each is a change to that reading and not to this
filter.

Matching a word of the address could not be finished (#4650). The endpoint filter took capitals,
escapes and placeholders, and what GitHub serves, measured with requests that write nothing, is
none of those for the segment itself: `MERGE` and `%6Derge` answer 404. The spellings that do
merge are the ones the shell makes, `m''erge`, `m\erge`, `m$E`, and a text filter cannot list
what a shell will join into a word. So the filter stopped asking what the address spells and
asks whether the call can write: `api` beside a method, a field or a request body, or GraphQL's
address. Two wider rules were weighed. Sending on every text that holds `api` loads the reader in
all eight gates for every command with those three letters in a path. Cutting the command into
words in the filter costs a Python start on the calls the filter exists to keep from one. The
rule chosen costs a read on a `gh api` write that merges nothing (measured: about a second across
the eight gates) and on any other command that holds `api` and one of the flags. A flag's dash
counts only where a word can start, because a dash before f, F or X inside a name (`auto-fix`, a
worktree folder in the transcript's path) would otherwise send every payload naming `api` to the
reader. How often real commands hold `api` and a flag as a word was not measured, since the
session records could not be read for the count, so the cost per call is recorded and the rate
is not.

The rule leaves what the earlier filters left. A flag or the word `api` cut by a quote is not
sent on: sending every text that holds `api` on to catch those costs about a second on each, and
the guard on gh catches them where the call runs. An address built from a variable, a
substitution or `$'...'` is sent on and then read as written, which names no merge (#4725), and
a script's line whose address is cut by a quote is not kept by the script reading. The guard on
gh reads the words gh is handed, so each of those is put to the gates where the call runs.
`test-gh-merge-gates-copy.sh` runs every row of `lib/merge-spellings.tsv` through the guard with the
reader that ships and fails when one is not put to the gates. In an install where
`lib/merge-gates.sh` does not load, the guard's fallback refuses every `gh api` call that can
write, the merge helper's own retarget and branch delete included. That is the side to be wrong
on: nothing there can read which write merges. The helper shows a person only the start of a
refused call's answer, so the refusal says to reinstall the hooks before it says why.

A session that started before the guard was installed has no guard in front, and the command hook
cannot see its scripts' writes. Two ways were weighed: refuse every script that might make one, or
keep that session's checks exactly as they were and tell it. Refusing would stop
`merge-when-ready.sh`, a script, and so every merge on both Macs until each session restarted, for
a gap that closes by itself as sessions restart; telling refuses nothing fewer than before, so it
weakens no control. The hook tells such a session once (a stamp per session id, with
`hook_allow_notice` from `lib/hook-notice.sh`), recognising a guarded session by its env file
holding the guard's export; a refusal does not use the notice up. Gh aliases (Dan, on #2183) are
judged as what they expand to, read from `gh alias list`. The guard refuses an alias whose list it
cannot read (cannot tell); the command hook passes it as it always did, consistent with keeping an
unguarded session's checks unchanged, and in a guarded session the guard refuses it when it runs.
Not covered, and said so: gh run by its absolute path, a script that rewrites PATH, and curl or an
API library.

Programs gh starts itself (#2207). The guard first took itself off PATH so its own reads reached the
real gh, and handed the real gh that PATH, so a gh a shell alias's command ran was the real one,
unjudged. Measured on gh 2.89.0 in an isolated config folder: a shell alias's command and an
extension both get gh's own PATH unchanged, and gh expands an alias one level only (an alias naming
another fails as an unknown command). So the real gh now gets the guard back first on PATH (bin/gh
puts it there for the commands it lets skip the judge too), which covers a gh run by a shell alias,
a pager, an editor, a browser command, git or its hooks. What the guard cannot stand in front of is
refused: an extension (a word that is neither gh's own command nor an alias, an alias to one, or
`gh extension exec`), since a compiled extension calls the API with no gh at all; `gh copilot`, which
starts the Copilot CLI, an agent that writes to GitHub itself; and an alias naming another alias, as
cannot tell. gh's own commands are listed with every other name gh answers to, read from 2.89.0's
help, so a short name such as `gh cs` is never taken for an extension.

Text gh posts that is not on its command line (#2326). Measured on gh 2.89.0 in a throwaway
repository, against a local stand in for GitHub (`GH_HOST=github.localhost` makes gh speak plain
http, so a local proxy answered every request and nothing left the Mac): with no terminal, `gh issue
comment --editor` and `gh pr comment --editor` run the editor and post what it wrote; `gh issue
create` and `gh pr create` refuse `--editor`; and `gh pr create` aborts rather than push an unpushed
branch, which it pushes only when it can ask where. Each form is read where its text can be read and
refused where it cannot. `--editor` is refused for a public repository. `--fill` is refused unless
both a title and a body are given, which gh uses over it, rather than reproducing gh's choice of base
branch and commits. `gh pr create` with no `--head` is judged with the branch's name and the messages
of every commit no remote holds, a superset of what it would push, so a terminal reaching it changes
nothing. `gh repo create --push` is judged with the whole history it sends (every ref, for a bare
repository it mirrors), unless the new repository is private or internal. `gh repo sync` with no
destination updates the checkout and writes nothing to GitHub; with one, it copies the source's
commits there, so a public destination is refused a `--source` that is not public, and passes from
its parent, which GitHub keeps public for every public fork.

gh's other names for its writes, and public text outside pull requests and issues (#2398). gh
answers to `gh pr new`, `gh issue new`, `gh release new`, `gh gist new`, `gh repo new`, `gh secret
remove`, `gh variable remove` and `gh pr co` as to their long forms, and to `a11y`, `cs`, `at`,
`rs`, `ext`, `extensions`, `agent`, `agents` and `agent-tasks` for its command groups (each read
from the ALIASES section of that command's help on gh 2.89.0). They live in one table in
`lib/shell-words.py` (`GH_GROUP_ALIASES`, `GH_ACTION_ALIASES`), and `gh_path` returns the long form,
so every gate asking `gh_command` or `tool_field` reads them, and the work names guard's list of
gh's own commands takes the group names from the same table. The aliases of `list` (`ls`) are left
as written: list writes nothing, and a gate reading list as a harmless read would otherwise pass a
command it now asks about. Release notes are read from `--notes-file` by the issue field gate's
body file rule, `--generate-notes` and `--notes-from-tag` are refused for a public repository since
their text is not on this machine, a public gist's files are read the same way (standard input is
refused when no file is named; a `-` is refused by the command hook and read by the guard), and `gh repo create` is judged on its own
text for a public repository with or without `--push`, as is `gh repo edit`.

A redirection among a command's words (#3322). The shell takes every redirection out before the
program gets its words, and the shared reader used to hand each on among them, leaving every gate
to step over it. Three did not: the stacked branch delete gate read `>/dev/null` as the endpoint of
`gh api >/dev/null -X DELETE <ref>` and let the delete run unasked, read it as the remote of a push,
and `lib/merge-selector.py`, lexing for itself, read `gh pr merge 2>/dev/null 7` as pull request 2
and `gh api >/dev/null -X PUT .../pulls/7/merge` as no merge. The fix is one place, not a step in
each reader: `tool_words` in `lib/shell-words.py` makes a gh or git command's words from its text
with `unredirected` applied, and both `tool_field` (the bash gates) and `tool_command` (the python
ones) go through it. It works on the text because only there is a quoted `'>'` told from the
operator. Taking a word out by its look, after the quotes are gone, was rejected: it would take a
quoted message such as `--body '>'` and the word after it, and a gate reading that body would then
read less than before. For the callers that cut a command into tokens themselves, `shell_tokens`
marks each operator it read outside quotes (the token is the same text and compares as it always
did), and `rejoin` writes a marked one back bare; a token a caller got any other way is never taken
for a redirection, so those callers read exactly what they read before. `merge-selector.py` gave up
its own lexer for `shell_tokens`, keeping its two habits through arguments (a `#` starts a comment,
and the walk keeps the tokens before one it cannot read). The five readers in `lib/push-scope.sh`
that stepped over a redirection themselves no longer do, so a quoted path or start point that only
looks like one is now read as the word it is, which reads more and never less; the crude cut, used
when nothing can read the command, takes them out in one place as well (`ps__drop_redirections`).
What deliberately keeps every redirection: the command's own words (`PS__R_WORDS`), which
`ps__writes_out` judges a write by, and the stages `gh_issue_scan.py` reads a body on standard
input from. `rtk_field` is left as it was: `check-rtk-init.sh` refuses any word it does not know,
a redirection included, which is the stricter reading. Two more readers had the fault and no case.
`lib/temp-worktree.py` made its own words, read `git worktree add >/dev/null /tmp/x` as a worktree
placed at `>/dev/null` and let it through; it takes its words from `tool_words` now. The push to
main gate (`linux-sections-before-push.sh`) read a redirection before the remote as the remote,
which is not the shared repository, so `git push 2>&1 origin main` went through until the words
it is handed held none. One reader still has it: `lib/agent-overrides.py` makes its own words for
the amend, forced push, hook skip and standard input readers, and a redirection whose target
reads as an option (`git commit > -m --amend`) hides each from them. The same swap there would
also change what the standard input reader refuses (`git commit -F - < /dev/stdin` is refused
today because the spaced target is a word), so it was recorded for a change of its own.

A compiled program read as a script file (#3299). A caller that asks the reader for the commands
inside the script files a command runs was handed the bytes of a compiled program run by its path
as commands, so a verdict could turn on noise. The fix is one question, `compiled_program`, which
looks at a file's first 16 bytes. `script_text` asks it before reading any file as a script, and a
guard that wants to judge a compiled program its own way can ask it the same way. What counts as
compiled was decided by running the files, never by how they look. The issue's own wording (a NUL
in the first block, or bytes that do not decode) was measured and rejected: `echo x`, a newline and
a NUL runs under every shell tried, and so does a script with Latin-1 bytes, so calling either
compiled would let a guard pass a script it refuses today. So was the magic number alone
(`\x7fELF;cmd` runs cmd by its path under zsh, bash, dash and ksh) and a NUL anywhere on the first
line (`\x7fELF;cmd;\0` is refused by zsh, bash and dash and run by ksh). What is left is the shape
every real header has and no shell tried runs: the magic number, then a NUL among the first 16 bytes
before anything that ends a shell word. It applies only to a file run by its path or handed to
bash. zsh, dash and a sourcing shell run a compiled file's lines as commands; sh and ksh refused the
fixtures on this Mac but are other shells on other machines, so they stay read. A file left read is
the reading every guard had before, which can only add commands. Two guards ask for script files
(the add scope guard through `lib/push-scope.sh`, and the screenshot gate) and both treat a
compiled program as a program whose commands they cannot read, as they treat a python script.
Treating a compiled program at a path a session could have written as a reason to refuse was left
out: it is a new refusal, and a decision of its own.

The checks that skip a command before reading it, and gh's other names (#2411, #2412). The session
line check after filing an issue, the skill audit's S1 and `ps_is_gh_pr_create` each looked for the
text `create` before reading a command, so `gh issue new` and `gh pr new` passed them unread. Their
cheap tests now look only for the group's word (`issue`, `pr`), and the action is read by `gh_path`,
which knows every alias; `test-gh-write-aliases.sh` fails the day the table gives either group a name
that lacks that word, so no second alias list is kept. With no reader at all, the crude fallback of
`ps__runs_tool` acts on the group word alone for gh's pr and issue groups, so `gh pr new` is seen as
the create it is and any other action of the group is asked about too, and check-closing-keyword.sh's
fallbacks (its library missing, python3 missing, a payload no reader parses) act on the word `pr`
rather than `pr create` (#2424). The work names gate reads whether
a gist is public from `gh api gists/<id>` (refused when no account can read it) and judges `gh gist
edit` on a public one as it does `gh gist create`, refusing an editor's text (no file named for the
new text, and no `--add` or `--remove`, `--desc` alone counted as not ruling the editor out) and
standard input. `gh repo edit --visibility public` on a repository not yet public that no work owner
owns is refused outright, since it publishes every file, commit and issue unread; since #3582 the
refusal names `lib/posted-text-scan.py` with the repository in it, the command that reads what was
posted there (see "Text posted while a repository was private" below). A body or notes
file inside clustered short flags is read through `flag_values(..., clustered=True)`, asked for only
by the work names gate, where another file can only refuse more; the issue field gate, which a value
can satisfy, keeps the plain reading.

The repository inside clustered short flags (#2423). `-dR o/x` posts to o/x, but reading every cluster
holding an R as `-R` would take `-tRelease` as the repository `elease`. So the work names gate reads
`--repo` with `flag_values(..., takes_value=...)`, a per command list of the one letter flags that
take a value (`SHORT_VALUES`, from each command's help), and stops a cluster where gh does, at the
first letter taking the rest of the word. Every repository read is judged, the last first, so a word
read as one that gh reads as something else can only refuse more; a command missing from the list
has every cluster holding R read as naming one.

Release notes on standard input (#2430). `gh release create --notes-file -` reads the notes from
standard input, which the command hook passed unread. `scan.stdin_feeds` reads each pipeline stage
running a release, and fails closed (#2442): only exactly one heredoc or here-string that expands
nothing, or one plain `<` file, written on gh itself with nothing piped in, is judged (the text as
shown, the file as a notes file is). Anything else is refused: a pipe into gh (even from printf), a
second redirection, a redirection with a descriptor anywhere in the command (`3<`, `2<&1`,
`{fd}<`), a subshell, group or function around gh, and a release `stdin_feeds` cannot find (one a
shell runs from a string). The guard still reads a lone `-` when gh runs; `--notes-file=-` and
`-F-` it does not read, so they are refused there too.

A body on standard input (#2443) is judged by the same rule, through the same function
(`_stdin_bodies`, shared with release notes): `--body-file -`, `--body-file=-`, `-F-` and a `-`
after a clustered `-F`, on every gh command whose body the gate reads (pr and issue create, edit and
comment, and pr review). The guard reads the bytes for a lone `-` only, and refuses
`--body-file=-` and `-F-` unread, clean bytes included, as it does for release notes.

A file written from more than one redirection of standard input (#2469). `cat <<'EOF' < named.md >
notes.md` writes named.md, since the shell feeds a stage only its last redirection of standard input,
but `_shown` judges the write from the heredoc. `_shown` is left as it is: the issue field gate
stands down on a write that is not shown, so making the write hidden there would loosen that gate
(Dan's choice, 2026-11-08). Instead `scan.mixed_input_writes` names every file written by a stage
with more than one such redirection (a heredoc, `<`, `<<<`, `<&` or `<>` on any descriptor, or a
redirection aimed at descriptor 0), and the work names gate refuses a notes, body or gist file among
them in a public repository, saying why. Counting a read on another descriptor (`3<`) is the reading
that refuses more.

### Text posted while a repository was private (#3582)

The publish gate's rule was that a private repository is passed without its lists being read (it
still is, unless the repository declares itself public, the last part below). That
left a hole in time, not in the rule: text posted while a repository is private was judged by
nothing, and turning the repository public published it unjudged. On 2026-11-24 this repository
was private for some hours, 83 texts were posted, and a scan written by hand that night found 8
lines in two issues naming a work organisation or repository. Three things were missing, and each
is now a tested part.

**The scan is one shipped command, `lib/posted-text-scan.py`.** It gathers through `gh api` reads
and judges with `work_repo_names` and `scan_text` from `lib/work-names.py`, loaded by path: one
reader of the lists and one line scan, never a second copy of the rule (L370). Decisions:

- **Edit history is read, not listed as out of reach.** The issue that asked for this took it that
  an earlier revision could not be reached. Measured 2026-11-24: GraphQL's `userContentEdits` hands
  over every revision of an issue, pull request, comment or review body, its `diff` field holding
  that revision's whole text and the oldest being the text as first posted; a deleted revision
  comes back with `deletedAt` set and no text, and is counted. The first real run found all 8 of
  that day's lines there, in the first revisions of two issues whose bodies had been rewritten,
  and one older line in a third. A claim that something cannot be read has to come from trying
  (L460).
- **Whether a list was cut short is read from `pageInfo.hasNextPage`, never `totalCount`.** A
  timeline's `totalCount` counts every item whatever `itemTypes` asked for (measured 2026-11-24,
  when the first real run called 14 whole title histories cut short). The suite's recorded answer
  carries that shape, so comparing against `totalCount` again fails there.
- **The control is planted from the lists at run time**, since this file may not hold a work name.
  It proves the lists were read, are not empty, and that a name is reported at its line; a second
  text with no name proves the scan is not reporting everything (L497). It cannot prove the lists
  are complete, which is `work-names.py`'s own question.
- **Over reading is the harmless side** (L648). Commit comments and releases have no filter by
  time, a review has no edit time, and an item updated in the window may have been edited in it, so
  every revision of every text updated in the window is read, every review and commit of every
  pull request updated in it, and every release.
- **It also finds text the gate never saw.** The gate reads the commands a session runs; the scan
  reads what GitHub holds, whatever posted it. Run over the week before 2026-11-24 it found lines
  in earlier revisions, and one earlier title, from days the repository was public and the gate
  was on. So it is worth running over a window with no private spell in it.
- **Commits are chosen by their own date**, because GitHub does not say when one was pushed. A
  commit written before the window and pushed inside it is read only when a pull request updated
  in the window holds it. The run says so and says to give an earlier `--since`.
- **It is handed no file.** The scan written by hand handed a file of gathered text to a script
  that can run programs, which the Slack drafts gate reads for an endpoint, and one gathered text
  named one. Texts held in memory give the gate nothing gathered to read, and no gate was changed.
  The suite runs both gates on the command, with the refused shape beside it as the control.
- **Not built**: deleting a revision (no API, measured that day), and reading discussions, the
  wiki, labels, milestones, projects, tags, gists and files, each said at the end of every run.

**The refusal of `gh repo edit --visibility public` names that command.** Its words changed and
what it refuses did not: `test-gh-write-aliases.sh` holds the seven forms' decisions in one line.

**A session is told when the repository is not as visible as it is meant to be**, by
`hooks/repo-visibility-notice.sh` at SessionStart. Alternatives weighed:

- A line in `claude-sync status` (not built). It is read when somebody asks for it, and the
  sessions that need this are the ones about to wait on a pull request's checks or post text.
- A step in the workflow reading `github.event.repository.private` (not built here). It costs no
  call and speaks exactly where the minutes are spent, but only in a run's log, after the cost.
  Worth adding beside this, as its own change to the workflow.
- **A SessionStart hook reading `.github/expected-visibility` (chosen).** The workflow's comment
  said "This repository is public" as a fact; it is now an expectation with one home, a file the
  hook and the comment both point at, so any repository can state one and a repository that
  states none is never asked about. A checkout behind its origin, which may not hold the file
  yet, is judged by origin's copy as last fetched, since a session started in a stale checkout
  is the one that most needs telling. Silence means checked and as expected, so every way of not knowing
  is said as not knowing (L98). One `gh repo view` per session start, bounded at 4 seconds inside
  the hook's 10 second timeout, both settings, not measured. Since the file is read through
  `lib/expected-visibility.py`, its git reads, the first one that asks which checkout this is
  included (claude-config#3765), share one bound of 3 seconds before that, also a
  setting, and the suite holds the timeout above the two bounds and 3 seconds more, read from
  where each is set, so a hook cut off mid wait cannot leave a session with no line at all.

**A repository that declares itself public is judged while it is private.** Decided by Dan, by
picker on 2026-11-25, as the comment of that date on #3582 records it: "Yes, check it anyway
(Recommended)". The scan is the remedy after the fact; this rule is the prevention. Ruled out in
that comment: leaving the gate as it was and relying on the notice and the scan, and judging
posted text in every private repository, which would refuse work names in the work repositories'
own pull requests and issues, where they belong. How it is built, and what was weighed:

- **The gate's one decision point, `published()`, gained one question.** For a repository GitHub
  says is not public it asks `declared()` what the repository says it is meant to be; `public`
  goes on to exactly the judging a public repository gets, the work owner exception included, and
  anything else returns as before. Nothing a public repository meets changed, and no path now
  passes that refused before, so the rule can only judge and refuse more.
- **One reader, `lib/expected-visibility.py`, for the gate and the notice.** The notice held the
  reading in its own shell lines. Two readings of one file drift (L370), and they already had: read
  by those lines, an empty copy on origin's default branch was taken as no file while an empty
  file in the working tree was said as one that could not be understood, and a folder at the path
  was taken as no file. The reader says both as a declaration that is there and cannot be read,
  and the notice now says it could not tell for each. The reading itself is unchanged: the first
  word of the first line that is not a comment, in any letter case, split on spaces and tabs as
  before, so a word ending in a carriage return is still none of the three.
- **The declaration belongs to the repository the text goes to, never to the folder.** The gate
  already asks GitHub which repository a command posts to. A checkout is read on disk only when
  its `origin` names that same repository, letter case aside, from the checkout's root, so a
  folder inside it and a worktree read their own copy. For any other target the folder's file is
  another repository's declaration, so GitHub is asked for the target's own.
- **GitHub is asked in one GraphQL read that names the repository back**, through each signed in
  account in turn. A REST read of the file answers 404 both for no such file and for a private
  repository the account cannot see, and reading the second as the first would pass a declared
  repository unjudged. Measured on 2026-11-26, one read each: the answer is a `Blob` with its
  `text`, a `Tree` for a folder at that path, `null` for no such path, and a `null` repository with
  an error for one that cannot be resolved. A `Blob` cut short or binary, a `Tree` and an answer
  naming another repository are each refused.
- **Cannot tell is refused, whatever the text** (L98, L345): that comment's own words are that the
  gate "must say it could not tell, and refuse, when it cannot read the declaration of a repository
  it is about to post to". An empty file and a file of comments alone are refused too: a file that
  is there has been written to say something. So is git not answering which checkout the command
  runs in, or what its origin is: read as no checkout, that sent the question to GitHub in the
  place of a checkout whose own file can say public where GitHub's copy does not, and the text
  passed (found by the lessons review of the first commit, reproduced with a stand in git that
  sleeps past the reader's bound, then fixed).
- **Asked of GitHub only when the checkout cannot answer** (weighed, not built: asking GitHub
  every time). GitHub's copy on the default branch cannot be changed by a branch's working tree
  and is never stale, but asking it for every post to a private repository adds a call, 0.39 to
  0.50 seconds over five runs on 2026-11-26, to every `gh` write in every private repository on
  both Macs, almost all of which declare nothing, and a new way for each of them to be refused
  when that call fails. Reading the checkout costs 0.020 to 0.023 seconds and no call. What that
  leaves open is said in the README: a checkout holding no file that has not fetched since its
  origin gained one, and a branch whose working tree changes the file, are each read as that
  checkout has them.
- **Not closed by this**: text that reaches GitHub without a `gh` command a session runs. The
  notice's wording changed to say so, since "the publish gate does not judge text posted to it"
  stopped being true.

## One watcher, and a leftover loop stops itself (#604)

`do_watch` refused a second watcher from #251, and status still found five watcher processes on
2026-10-03. The loop runs in a subshell forked around fswatch, and ending the watcher's top process
ends only that process: the loop lives on, reparented, and goes on sending on every edit beside the
watcher that replaced it. So the loop now asks before every send whether the top process is still
alive (`kill -0 $$`, since `$$` in the subshell is still its id) and whether the pid file still names
it, and stops with a logged line when either answer is no. The pid file is claimed with noclobber,
so two watchers starting together cannot both run. Status judges watchers by roots only: every send
is several nested command substitutions carrying the watcher's own command line, so one healthy
watcher mid send reads three or four deep, which was the "nested up to 4 deep" of that report.

**A process that cannot be read is not one that is absent (#3584).** The one watcher rule and the
hook suite rerun's claim both ask what the process a pid file names IS, with `ps -o command=`. A
`ps` that cannot run prints nothing, as it does for a process that is something else, so a reading
that discarded its failure would start a second watcher beside a live one and take the claim from a
run that still holds it. `ps` cannot answer where it cannot start: on a PATH that does not reach it,
or inside a macOS sandbox whose profile does not let `/bin/ps` run, as a plain `sandbox-exec`
profile does not (measured 2026-11-29). It has not answered either when it exits 0 and prints
nothing about a process that is running. It is the fault #3547 found in `hooks/lib/sync-clone.sh`.
One reader, `process_read` (in `hooks/lib/pid-lock.sh` since #3601, shared with
`hooks/lib/sync-clone.sh`), gives three answers kept as a state the caller has to
branch on, never a printed answer an error can hide behind: the command line, gone, or unread with
what failed and the command that shows it. A `ps` that fails is followed by a second test of the
pid, since `ps` exits non zero both when it cannot run and when the process ended a moment after it
was seen, and whether the pid is running has three answers too (`pid_running`), because `kill -0`
exits 1 for a process the shell may not signal exactly as for one that has gone. Each caller then
acts only on a settled answer. A starting watcher refuses beside a watcher it could not read and
never replaces that record. A hook suite rerun whose claim names a process that could not be read
leaves that claim alone and does not run the suite, until the record has been owed longer than a
rerun is given, when it is given up on with one notification (in "A hook suite that could not
finish is owed a second run"). A running watcher's loop sends nothing on that
wake and looks again at the next, rather than stepping down: a watcher that stepped down on a failed
read would be started again by launchd, refused at its start beside the same record, and past the
loop bound would wait without watching (below), so one failed read would leave the Mac with no
watcher sending. Status and retire say that it could not be read rather than "not running" or
nothing.

The same "could not tell" reached the locks (#3601). `take_pid_lock` and the sync lock's
`lock_owner_alive` tested a holder with `kill -0` alone, so a live holder the shell could not signal
read as dead and its lock was taken: pid 1 as a holder, and this account's own live holder under
`sandbox-exec` with signals denied, both had their locks taken (reproduced 2026-11-26). Now only
"gone" lets a lock go. A holder that could not be tested keeps its lock, the take ends at its own
deadline, and the refusal says that whether that process is running could not be told. The cost is
a holder that really has gone on a Mac where its pid now belongs to a process this shell may not
signal: `lib/pid-lock.sh` has no age rule, so its lock waits for a person (each caller's refusal
names the file), and the sync lock from another Mac is still broken by its one hour age rule. The
sync lock from this Mac has no age rule either, so its refusal opens with who holds it rather than
with "another run is already running", and names the folder to remove once the process is seen to
be no claude-sync run. Every such step is one sentence from `lib/pid-lock.sh`
(`pid_lock_look_step`), because a person follows it: it gives `ps -ww -o command= -p`, which prints
the whole command line however narrow the window (a plain `ps -p` cuts the line, sometimes before
the program's name), and says that an error or an empty answer means ps could not look, as inside
a sandbox where it cannot run, so the lock stays.
A pid nobody holds is still said to be gone even under that sandbox, so an ordinary crash is
recovered as before. `stop_suite_tree` read the suite with `ps -o stat=` and took an empty answer
for an ended suite, so a `ps` that could not run skipped the KILL and left a bare `wait`. It now
reads the suite with `suite_state`, three answers again: the grace runs its whole bounded time, the
KILL is sent, and the reap waits only on a suite seen to have ended. A child that has ended is
collected by bash before any `wait`, which frees its number for reuse at once (measured on this Mac:
`ps` shows nothing, `kill -0` says no such process, and `wait` still returns the code). So a suite
this shell no longer lists as a running or stopped job (`jobs -rp`, `jobs -sp`) is taken as ended
before anything is read of its number, and a signal goes only to a pid the shell has not collected.
Plain `jobs -p` is not enough: inside a command substitution it goes on listing a job that is Done. The loops that hold a suite to its
deadline, in the receive and in the send gate, went on only while `kill -0` of the suite succeeded,
so a refused `kill -0` ended them at the first look and the suite was waited on with no deadline at
all; they now end only on the shell's word that the suite has gone (`suite_child_running`). Status
says when the process table itself could not be read, rather than reporting nothing left running.
The disk clean skill's `disk-remove` lock had the same fault and now reads its holder with
`lib/pid-lock.sh`'s `pid_running`: a holder it could not test keeps the lock and the run removes
nothing, saying so.

## A watcher older than the claude-sync on disk restarts itself (#420, #1569)

#420 made the watcher record a content hash of the `claude-sync` it loaded and refuse to send on any
tick where the file on disk differs, because a guard shipped into the script is inert in a process
that parsed the file before it existed (L715). It deliberately stopped there: refusing was the part
that could not be wrong, and a process replacing itself was called a separate decision, with
recovery left to the daily timer or a pull by hand. That left a Mac able to sit silent for a day.
From 2026-10-22 16:44 to 2026-10-23 08:22 ET the personal MacBook logged the refusal 84 times, sent
and received nothing, and told nobody (L13, L357). Dan decided on 2026-10-23: "Restart itself".

So a stale tick now has four outcomes, decided in `watch_stale_tick`:

- **Restart.** The newer copy is self tested under the sync lock, with the same `script_self_test`
  a pull uses before re-executing onto what it pulled (parse, then a full `status` run in throwaway
  directories), so no pull can change the file between the test and the decision. The lock is
  released, a `.watch-restarted` note is left for the next watcher, the loop ends fswatch by the pid
  it traced (fswatch is started through `sh -c` that prints its own pid and then execs it), and the
  process exits 0. Ending fswatch matters: it writes only on a change, so a watcher left to let it
  die of its next write would be logged as restarting and still running until somebody saved
  something.
- **Wait for the lock.** Another run holding the lock is what a pull applying a newer copy looks
  like, and the pull restarts the watcher itself when it finishes. The watcher waits the usual lock
  deadline, then gives up for this change and tries again on the next.
- **Wait for a hold.** A hold is taken while somebody commits by hand, often in the very clone the
  watcher runs, so the file may be mid change. A held watcher sends nothing anyway, so its staleness
  costs nothing until the hold lifts.
- **Refuse, and say so.** A newer copy that fails its self test would crash at every launch, and
  with an unconditional `KeepAlive` launchd would respawn it every ten seconds for ever. So the
  watcher keeps the #420 behaviour, and because no restart and no wait can clear this case it is the
  one that needs a person: `.watch-stale` records the stretch, `claude-sync stuck` reports it as
  `watcher-stale` (so status and the per prompt notice say it, the notice at once rather than after
  its hour), and one desktop notification is posted per stretch.

Why launchd brings it back: the watch agent's plist has `KeepAlive` as the boolean `true`, which
keeps the job alive unconditionally, exit 0 included (a dictionary with `SuccessfulExit` false would
not), and sets no `ThrottleInterval`, so launchd's default of ten seconds applies. That throttle
delays a respawn only for a job that ran under ten seconds since it last started; a watcher old
enough to be stale has run far longer, so it comes back at once. The plist is unchanged by this, so
no Mac needs `install-autosync` re-run for it (L423). The suite pins all of that against the plist
`install-autosync` writes.

The watcher launchd starts next reads `.watch-restarted`, logs `restarted onto claude-sync <new>
from <old>`, so the log shows the restart landed and not only that one was attempted, and sends once
on the way up: the change that revealed the stale watcher was refused rather than sent, and fswatch
reports only changes made after it starts, so without that send the change would wait for the next
one. A watcher started any other way (a login, a pull's kickstart) does not send until a change.

The first version of the watcher to carry this code has to be started by something else (a pull's
restart, as always); only from then on does a stale watcher restart itself.

### A copy that passes the self test and fails only as the watcher (#1594)

The self test proves a copy parses and finishes `status`. A copy that passes it and fails only as
the watcher (a fault in `do_watch`, or in anything only the loop reaches) is restarted into, ends at
once, and the unconditional `KeepAlive` has launchd start it again every ten seconds, for ever, with
one dying line in the log each time as the only trace. A pull's own restart of the watcher had the
same exposure.

By the time that loop is running, the old watcher has gone: launchd always starts the file on disk,
so the only code running is the copy that loops. The bound therefore lives in that copy and runs as
early in a start as it can, straight after the pid file is claimed and the copy's hash is taken,
before anything else a start does:

- **Every start is recorded** in the clone's `.watch-starts` as its time and the copy it runs. A
  start keeps only the earlier starts of the same copy inside the window, so the file holds one
  stretch of one copy at most. The clock is `SYNC_WATCH_NOW` when set, so the suite crosses the
  window by setting it.
- **Counted per copy.** Four updates landing in a minute are four copies each started once, which is
  progress, not a loop.
- **A start refused beside another watcher is counted too, apart** (#3601). The refusal, beside a
  live watcher or one that could not be read, came before the count, so launchd started a refused
  watcher again every ten seconds for as long as the other stood, and each refusal notified. A
  refused start is recorded with the word `refused` after it and counted only with other refused
  starts, so starts that were refused never make a later start beside nothing look like a copy that
  keeps ending. Past the same bound a refused start stays up instead of ending: it claims nothing,
  sends nothing, logs `NOT watching` with the refusal and the count, reads the pid file again every
  `SYNC_WATCH_PARK_POLL` seconds, and once no other watcher is running goes on as any start does.
  This answers the issue's question (exit 0, or a conditional `KeepAlive`) with neither: `KeepAlive`
  is unconditional, so an exit code changes nothing, and a conditional one would leave no watcher at
  all once the other ended. Dan kept this quiet wait on 2026-12-01 ("Keep the quiet wait"). While
  it waits it leaves a mark beside the pid file, and status lists that root as a start waiting
  beside another watcher, which reacts to no edit, rather than as a watcher never stopped.
- **More than three starts of one copy in five minutes** (`SYNC_WATCH_LOOP_MAX`,
  `SYNC_WATCH_LOOP_WINDOW`) is a loop. Three is more than an ordinary day gives one copy (a login, a
  pull's restart, the one restart onto it), and launchd's throttle passes it in about thirty
  seconds.
- **Past the bound the start stops there and stays up**, so launchd has nothing to restart. It
  sends nothing and logs `NOT watching` with the copy and the count. It writes `.watch-stale` with
  the fault `loop:<starts>:<window>`, which `claude-sync stuck` reports as its own kind,
  `watcher-looping`, in its own words, because nothing about it is older than the file on disk and
  the remedy is a different copy, not a newer working one. Status prints that sentence, the session
  notice says it at once and says its end, and one desktop notification is posted per stretch.
- **It hands over by itself.** Every `SYNC_WATCH_PARK_POLL` seconds (sixty by default) it compares
  the file on disk with the copy it runs, polling rather than using fswatch because fswatch is part
  of what such a start may be failing on. Once they differ it runs `watch_stale_tick`, exactly as a
  stale watcher does, so a hold, a held lock and a broken newer copy are each handled the same way,
  and a newer copy that runs is restarted onto.

What it still cannot cover: a fault in the few lines a start runs before the count (the fswatch
check, the refusal of a second watcher, the pid file claim), and a copy whose stopped state itself
fails. Those still loop at launchd's throttle, because the code that would stop them is the code
that fails.

## The hooks block is merged in BOTH directions, against the same base

`settings.json` is not mirrored like the rest of the config. Its `hooks` block is extracted into
`payload/settings.hooks.json` on the way out and merged back into `settings.json` on the way in, so
it is REGENERATED at both ends rather than copied. That puts it outside every protection the
mirrored files get, including the locally-ahead hold-back, and the protection has to be written
again for each direction.

The rule, in one function both callers use: the result is the PRIMARY side, plus every entry in the
SECONDARY side that is in neither primary nor the BASE. The base is the hooks block of the commit
this Mac last applied. An entry missing from primary but present in base was deliberately removed
and stays removed; one missing from both is something the other side has not seen yet and is kept.
With no base at all, keep, in both directions.

On the way IN, primary is what is arriving. That half was written in #13, after replacing the block
wholesale silently unregistered a hook added here since the last send: the hook script itself was
held back as locally ahead, but the line that activates it was not, so the hook shipped inert.

On the way OUT, primary is what is registered here. That half was missing until #300, and it failed
in exactly the mirror image. `stage_local_to_payload` rebuilt the payload's copy wholesale from
`~/.claude/settings.json`, and it runs BEFORE the apply, so anything the payload already held that
this Mac had not applied was destroyed. Traced on 2026-09-03: `eb6ce56` registered
`payload-revert-warning.sh`, and `f0cd3c7`, a sync commit, deleted exactly those five lines and
touched nothing else. The hook and its test both travelled; only the registration was lost.

`send` alone was already safe, because it refuses outright when the repo holds changes this Mac has
not applied. `sync` cannot refuse, because reconciling is what it is for, and its send half runs
first. That is why the merge belongs in the staging rather than in a guard above it.

### On the way out, a removal or a move made in the repo is not undone (#1902)

The rule above only ever adds from the secondary side. So a Mac sending while it holds a commit
unapplied, the window that stripped `onFailure` twice on 2026-10-29 (62f2b1c4, 7b53f19e), put back a
registration the repo had removed, and undid a move to another matcher group: it kept its own stale
line in the old group, and the moved line was never added because its command was already in
primary. #1896 had already made the merge carry a changed FIELD; this is the same window for a whole
line.

So the send passes `drop-stale`: an entry primary holds unchanged from the base, and the secondary
side no longer holds at that event and group, is dropped, and a secondary entry is kept when that
event, group and command are in neither primary nor base, so a moved line lands in its new group. An
entry this Mac changed is its own work and is kept even when the repo removed it, because a removal
never beats an unsent edit.

It is deliberately the send only. On the apply, primary is what arrived and secondary is this Mac's
`settings.json`, and the same rule would read a `settings.json` that has lost its hooks as this Mac
removing every one of them: a pull, which today heals such a Mac by putting the shared block back,
would leave it with nothing. A local removal is still published by the send half of `sync`, which
runs first. Two more guards keep the old rule: an empty secondary side drops nothing, and with no
base nothing can be told apart, so nothing is dropped. The empty side is the other Mac's case: a Mac
whose `settings.json` has lost its hooks publishes an empty block, as it always has, and a Mac that
read that as the repo removing every line it holds would publish the loss again and then empty its
own settings on the apply. Kept to the old rule it publishes its block back instead.

A shared `settings.hooks.json` that cannot be parsed is held, in both directions, never read as an
empty block. The send used to fall back to empty and publish this Mac's block over it, which lost
whatever the shared copy held that this Mac had not applied (the #300 loss by another door); the
apply used to merge nothing over `settings.json` and unregister every line the base held. Each now
leaves its side as it is and says which file could not be read, as the send already did for an
unreadable `settings.json`.

### On the way in, no line ever names a missing script (#1913)

Since #1899 a gate registered with `"onFailure": "block"` whose script cannot start refuses every
call it matches; for the payload write gate that is every Bash call and every edit. The apply used to
mirror the scripts first, deleting a removed or renamed gate's script while `settings.json` still
registered it, and rewrite the block only afterwards. With no base it also kept a local line whose
script the mirror had just removed.

So the apply works out the merged block before any file moves and writes it in two halves around the
mirror: first it takes out every line the merged block no longer holds (keeping this Mac's own copy
of each line that stays), then the mirror deletes and installs the scripts, then it writes the merged
block less every line whose script, under the config home, is not on disk. A command naming nothing
under the config home is not judged, since the sync neither installs nor removes it. A refused line
is said once, logged and notified, and recorded in `.hooks-refused`. The send reads that record and
takes the line out of the base, so the payload's copy reads as not yet seen here and is kept: a
refusal on one Mac must never travel as a deletion that unregisters the gate on the Mac whose script
is fine. The first pull that finds the script registers it and clears the record.

### A key beside the hooks block is named, kept, and never applied (#3741)

The file is the hooks block's home and nothing else's, but nothing stopped somebody putting another
top level key in it. Measured on 2026-11-26 with a `permissions` block in a throwaway folder: the
pull read `.hooks` alone and said nothing, so the key reached neither Mac, and the next send rewrote
the file as `{hooks: ...}`, deleting the key from the repository with no word either.

So the pull names every such key, in its output and the sync log on each pull and in a notification
once per set of keys (`.hooks-file-keys-told`), and the send writes its merged block into the object
it read, so every other key stays in the file. It is not byte for byte the same: the send reads the
whole file with this Mac's home path put back, then writes it afresh through jq and puts the
placeholder back, so in any key a value holding this Mac's literal home path becomes
`__CLAUDE_HOME__`, as in the hooks block, and the spacing is jq's. A commit holding only that
rewrite can be dropped as already published, since to this Mac it is the same content (seen in
`tests/test-sync-hooks-file-other-keys.sh`), so it reaches the repository with a send that carries a
change of its own. What a pull writes to a Mac's
`settings.json` does not change: it still reads only `.hooks`. A file holding JSON `null` holds no
key and no hooks, and both of the send's readings take it as empty, so the send writes its block over
it, as it did before #3741.

Rejected along the way:

- **Refusing the whole file on the pull, as `settings.shared.json` refuses a key off its list.** That
  file holds nothing but optional settings, so refusing it whole costs a setting or two. This one
  holds every gate, and since #1899 a removed or renamed gate has to be taken out of `settings.json`
  for the Mac to keep working, so holding the block back over a key the sync does not read would stall
  every hook change on both Macs for as long as the key stood.
- **Refusing the send while the key is there.** The send rewrites the file on every run, so it would
  have held this Mac's hook changes back on every edit until somebody removed the key, while the key
  itself does no harm sitting in the repository. Keeping it costs nothing and loses nothing.
- **Applying the key.** That is carrying a setting between Macs, which is what `settings.shared.json`
  and its list exist to decide, one setting at a time with Dan's sign off.

## A conflict in a file this tool GENERATES is not a conflict

The lessons index is derived: it is rebuilt from `LESSONS.md` on every send and every apply. When it
was one file its header carried a lesson count, and both Macs rewrote that one line, so any two
sided lesson addition made the generated files differ and git stopped, even when the lessons
themselves merged perfectly well. The split into one file per section (claude-config#473) took the
count away, so a conflict now needs both Macs to have moved the same section, which is an ordinary
week rather than a certainty.

There are two defences, and the second exists because the first cannot always be in place.

The clone is told never to combine these files, with a `merge=ours` rule written to
`.git/info/attributes`. That is per clone and never travels, which is deliberate (it is in force on
the first run on a clone rather than only once a committed file has arrived), and it is also the
limitation: a clone that has not yet run a version of this tool that writes it does not have it,
and not every rebase backend consults it.

So when the conflict happens anyway, the rebase is not abandoned. If EVERY conflicted path is a
derived file, each is regenerated from the source sitting beside it in the working tree, staged,
and the rebase continued, and the run says it did that. One conflicted path that nobody generates
and none of this happens: continuing then would commit whichever side git happened to leave, so the
stand down is no broader than its reason (L324). A rebase stopped with no conflicted path at all is
refused too, because that is not this.

The regeneration rebuilds EVERY generated file, and before anything is staged each conflicted path
is read for a leftover conflict marker and the whole recovery refuses if one is there. That guard
is the reason this survived the split into one file per section: the old code regenerated exactly
one file and then staged every conflicted path, which was safe only while exactly one path was ever
generated. A second conflicted sibling would have been committed carrying its markers into a file
that loads into every session in every project.

Measured 2026-09-03: five new lessons here against twenty commits there, `payload/LESSONS.md`
merged cleanly, `payload/LESSONS-INDEX.md` was the only conflicted path, and the sync died telling
Dan to reconcile by hand, which is not something he can act on. `SYNC_DERIVED_MERGE_RULE=0` turns
the first defence off, which is the only way to reach the second one in a test.

### And when the lessons file itself conflicts

The day after, the other shape turned up: L396 appended at the end of "Proof over green" on one Mac
against L588 appended at the end of the same section on the other. `payload/LESSONS.md` is a
source, not a derived file, so both defences above stood down and the sync died the same way.

Two appended entries carrying different numbers never contradict each other, so the recovery now
combines them: it takes the three sides git holds mid rebase, unions them, drops an entry both Macs
wrote identically, and refuses if the result uses one number for two different entries. That last
case is not a merge failure and is not something to reconcile: it says which number clashed and
tells Dan to renumber, which is a remedy he can act on.

There is deliberately NO union merge rule in `.git/info/attributes` for the lessons file, and that
is the whole reason the work happens in the recovery. A rule resolves the file inside the rebase,
which is before anything can look at the result, so the one case that must stop the sync would be
committed and pushed as two entries under one number, past the stage time duplicate check, which by
then has nothing left to refuse. Doing it in the recovery keeps the union and the refusal in the
same place, at the moment the rebase can still be abandoned, and it needs no per clone config, so
it is in force on a clone that has never run it and under every rebase backend.

### And when a file the pull settles conflicts (#845)

On 2026-10-06 this Mac could not send for 16 hours (99 sends skipped). The clone held a commit the
shared repo had not seen, the repo held one the clone did not have, and both had changed the same
entry of `mods/account-room-nicknames.json`. `pull` only fast forwards, so it refused and named
`sync`; `sync` rebased, stopped on that file, aborted, and the send named `pull`. Each command named
the other, and the clone moved only after a hand reset somebody had to approve.

The pull already settles two kinds of file without a person, so the rebase now settles them the
same way. A top level rule file is merged with the pull's own entry by entry merge (one function,
`entry_merge_rule_text`, for both), and a merge that cannot settle it still stops the sync, so a
same line clash is refused exactly as before. A file whose own mod merges it (today only the
nicknames, listed in `OWNER_MERGED_FILES`) keeps the shared copy in the commit; the apply then
finds this Mac's live copy differing and sets it beside the file as `.conflict-<Mac>`, which the mod
merges back entry by entry at its next session start, as on any pull. The sync never learns what
that file means. A commit left empty by taking the shared copy is skipped rather than continued,
and the commit's own copy goes to `.resolved/`, because the live file can have moved on since.
Any other conflicted path, alongside these or alone, still aborts.

Once the rebase has merged a rule file, the apply's own merge would compare the live copy (this
Mac's entry) against the arriving one (the other Mac's entry, then this Mac's), and diff3 reports
that as one add/add hunk whose two sides both carry this Mac's entry, so keeping both wrote it
twice. So the apply skips the merge when the arriving copy already holds every line this Mac
changed, using the same containment predicate `preserve_local_conflicts` uses, and takes the
arriving copy. `--zdiff3` would also have avoided the repeat, and was not used because it changes
what every pull merge reports, including the duplicate drop #257 tests.

No message names a command that cannot help from where the clone stands (L111). A file held back
during a `sync` says that this same sync receives next, rather than naming another command; from a
clone holding unsent commits, every other remedy names `sync`, because `pull` refuses there.

## A merge has to reach the repo before the sync says it worked

Measured 2026-09-04. A reconcile merged `LESSONS.md` and printed both "nothing was dropped" and
"Synced (sent local changes, pulled remote)". Both sentences were true about the live copy under
`~/.claude`, which held 472 lessons, while the copy committed in the repo held 468. Four entries
existed on one machine only, so the other Mac would never have received them and anything
overwriting that file would have destroyed them. The regenerated index made it worse by sitting in
three states at once: 463 committed, 468 uncommitted in the payload, and 472 live.

The mechanism is the order rather than the merge. Staging holds back a path this Mac has not
applied yet, so the local entry is not published; the pull brings the other Mac's version; and the
apply merges the two into the live file, which by then nothing sends.

So the sync path stages and pushes what the merge produced, through the one path that publishes
anything, and then reads the repo back and refuses its closing line until the entries are there.
The comparison is on entry labels rather than whole lines, because re-wrapping a paragraph changes
every line boundary and loses no words (L278). Committed but not pushed is reported as its own
state, because the next send carries it and calling that published would be the same false success
one level along. The pull path does not send, so it says the merge is local until the next send
rather than leaving that to be inferred.

## Editing the payload in the development checkout is reverted by the daemon

Measured 2026-09-03, the hard way. Most of a day's work on the payload was made in the development
checkout and pushed to GitHub. At 11:03 the watch daemon on the SAME Mac mirrored its `~/.claude`
up into the payload and reverted 84 files in one commit: a whole style sweep, two finished issues,
part of a third, and `lib/match-open-issues.py` was DELETED, because a file that exists only in the
repo is a file the mirror has never heard of and the mirror runs with `--delete`.

The mechanism is not a bug. `~/.claude` is the source and `payload/` is its mirror, and the daemon's
job is to make the second match the first. A change made in the mirror is not merged with the
source, it is overwritten by it, silently, with no conflict to notice: this is not the two Mac
merge, and none of the machinery that protects against THAT applies, because both copies are on one
machine and only one of them is the source.

**So: edit `~/.claude`, or hold the daemon.** `claude-sync hold 120 "why"` stops the automatic send
for two hours and `claude-sync release` ends it early. A session that is going to edit the payload
in the checkout should take a hold first, and afterwards make `~/.claude` match, or the next send
reverts it again. What makes this worth writing down rather than remembering is that the failure is
silent in both directions: nothing warns before the revert, and afterwards the tests pass, because
the tests were reverted along with the code they covered.

**And now something says it.** The paragraph above was, for a week, a rule in prose, which is a
hope (L27). `payload/hooks/payload-revert-warning.sh` runs on UserPromptSubmit and speaks when all
of it is true at once: the prompt came from a directory inside a clone of this tool, a watch daemon
is live, that daemon is not running from this clone, and no hold is in force. It names the
checkout, the clone the daemon runs from, the hold command, and the part a hold does not solve,
which is that `~/.claude` still has to be made to match afterwards. The state it speaks about
includes the hold, so a hold that EXPIRES while a session is still editing brings the notice back:
that is the same loss with a delay on it, and nothing else would report it.

It WARNS rather than refusing, which is a decision and not the easier option. Every PreToolUse hook
in this config matches Bash, and the edits here are made through Bash, where a refusal would have
to parse shell text or refuse a whole category of command, and the second deadlocks the moment the
remedy is itself a command (L362). A notice on the prompt arrives before any edit route, costs a
`ps` and two small file reads, and addresses what was actually lost, which was a day of work rather
than one edit.

**Which trees the daemon can reach (#2705).** The warning, and `payload-write-gate.sh`, which
refuses the write itself, find a clone by a folder holding `claude-sync` and `payload/`, then ask
whether the daemon can reach it. The revert above arrived through the repository: the work was
pushed, and the daemon's send overwrote it on main. So a linked worktree on a branch other than the
default is out of reach, and so is a plain copy of the tree with no repository around it, such as
one a session keeps in its notes folder to measure a change in. A plain copy is recognised only
when git, asked, says in its own exit code and words that there is no repository, and no `.git` is
found at the copy's root or above it. A copy that is its own git checkout, a copy inside another
work tree, and anything git cannot answer for are judged as a checkout, and there is no list of
exempt folders. Both hooks ask through `sc_is_plain_copy` in `hooks/lib/sync-clone.sh`.

**A watcher that cannot be read is not one that is absent (#3547).** Whether a daemon is live is
read from the process the pid file names, with `ps`. The helper used to print the command line or
nothing, and discarded the failure of `ps`, so a `ps` that could not run gave the same empty answer
as no watcher: the warning said nothing and the gate let the write through. It was found on
2026-11-24 under a wrapper that forbade `ps`. The reading now has three answers, live, none and
unread, kept as a state the caller branches on (`sc_watcher_read`) with no printed answer for an
error to hide behind, and both hooks ask one question of it, `sc_watcher_possible`, which says no
only when none is settled. A `ps` that fails is followed by a second test of the pid, because `ps`
exits non zero both when it cannot run and when the process ended a moment after it was seen: gone
is none, and still running with nothing learned about it is unread. Whether the pid is running has
three answers too (`pid_running`, which with `process_read` lives in `hooks/lib/pid-lock.sh` and is
the one reading claude-sync uses as well, #3601): `kill -0` exits 1 for a process the shell may not signal
exactly as for one that is gone, which under a sandbox that refuses signals settled a live watcher
as none, so gone is said only on the shell's own words that there is no such process, and every
other failure leaves the question to `ps`. For an unread watcher the pass
for the clone it runs from is not given, since that is read from the same command line, and the
passes that do not depend on the watcher stand (a hold, an own worktree, a plain copy). The
refusal and the warning say that the watcher could not be read and name the command that failed,
never that a watcher is live, which nothing measured.

**A destination is judged by where it really is, as well as by its text (#3537).** The gate read
each destination's text and asked whether that text sat under a checkout's `payload/`. Four kinds
of text reach a payload file with no part of them there: the volume folder with a disk number and
a file number (`/.vol/<disk>/<file>`, which macOS resolves to the file itself), a symbolic link
that lives elsewhere, a hard link, and the folder name in another letter case on a volume that
does not tell case apart. Resolving the text the usual way (following links one at a time) leaves
the numbered form and the letter case exactly as written, which was measured on 2026-11-25. So the
kernel is asked instead: the destination is opened for its path alone (`O_EVTONLY`, which reads
and writes nothing) and `fcntl` with `F_GETPATH` names the file it holds. One step asks for every
destination of a call, Edit and Bash alike, after the reading of the command and before the
judging. A destination not made yet is its nearest folder that exists plus the rest, and a link to
a file not made yet is followed by hand. The text is still judged exactly as before and the real
path is judged in addition, so the step can only add a refusal; a real path is passed on only when
it holds a folder named `payload`, the one thing the judging can refuse, so writes elsewhere cost
the judging nothing more.

Two answers have no path to judge, and both are refused in their own words while a watcher could
revert the write and no hold covers the session, never let through. A real path that could not be
read: links that never end, a folder the account may not look into, a numbered path it may not
open, or the step itself failing. And a file with more than one name: the kernel gives one name
for a hard linked file, the one it was opened by, so where the others are cannot be read. Dan's
five working trees held no such file on 2026-11-25, so refusing every one costs nothing measured,
where searching known checkouts for the other name would have left a link into an unknown checkout
let through. A device, a pipe or a socket is left to its text, and a name too long to be any file
is a settled nothing rather than an unread path.

The second name is also refused where it is made. `ln` was already a write; a hard link or
symbolic link made by an inline script (`os.link`, `os.symlink`, a path object's `symlink_to` and
`hardlink_to`, node's `linkSync` and `symlinkSync`, ruby's `File` and `FileUtils`, `link` and
`symlink` called bare as perl calls them, a script that runs `ln`) and the `link` command were
not, so the name could be made unseen and written through. The issue asked whether to refuse the
link or only the later write through it. Both: the later write through a symbolic link is always
seen by its real path, but a hard link's is seen only as a file with more than one name, so the
making is the one place the gate can say which payload file is involved. In a script that writes,
every quoted word that may be a path is asked for its real path too, never judged by its words, so
a script naming a payload file only by a link or by number is seen. Such a word is refused on the
same three answers as any destination (really under `payload/`, unreadable, more than one name),
because the script may be writing there, which is how a quoted payload path was always read; a
word that names nothing is an answer and refuses nothing.

The step is one more `python3` process, run only for a call that writes somewhere other than a
device while a watcher may be live. Measured 2026-11-25 on a Mac at a load of about 70 to 100:
that process alone took a median of 30 to 47 ms over two rounds of 30 samples, and whole gate
calls were 27 to 62 ms slower at the median over 20 interleaved samples per arm, against a noise
of about 35 ms either way in the cases where both arms run the same code. The lever not pulled:
asking from inside the two readers that already run would add no process, at the price of the
same code in two inline scripts or a library the gate must refuse without.

**A command string an inline script hands to a shell, a pattern, and a script file's links
(#3689).** Three routes were let through, each staged on stand in files first. The words of
`os.system('cp x payload/y')` sit in a quoted string with spaces in it, which the match for a
quoted payload path never read; #3537 read such a string for `ln` alone. `rm pay*/hooks/x.sh`
names no payload folder and the shell writes it out as one. And `bash mk.sh` or `python3 mk.py`
made a link that nothing read, since only an inline script was.

The string is read by the readers a typed command already has and no third. It is found after a
call that runs a command (the names #3537 chose, plus php's and AppleScript's), cut into commands
by `lib/shell-words.py`, and each is judged by the gate's own loop over segments, which grows as
strings are found, so a `cd` inside the string, a shell it runs and a string inside a string are
all read as typed. The shared reader could not do the first step alone: it reads shell, and which
quoted text a python or perl call hands to a shell is not shell. Nothing read before is skipped,
so no verdict can turn from refused to allowed, and the two suites that existed pass with the same
counts. A value the script fills in (an f string, a `+`, a `%`) is read as a shell variable would
be, so a path holding one is judged as a typed path holding `$X` is. Where the program itself is a
value, nothing can be told, and that is refused in words that say so, narrowed as an unreadable
call always was: only when the call names a `payload/` path or runs inside a payload folder, so a
script in another project that runs a value is not refused for a config it never touches.

A pattern is written out in the real path step, as the files it matches at that moment and each
word of a list in braces, and each is judged as that file typed directly is, a file with more
than one name included. At most 512 are read. More than that, or a `**`, is refused as untold
only where the pattern's fixed part is in a checkout at risk, since a refusal for every large
pattern anywhere on the disk would be one nobody keeps.

A script file is read as it is on disk when the gate runs, which was the open question: read it,
or refuse what was not read. Both, on the safe side. A shell script is read by the reading
`lib/shell-words.py` already has for the other gates (#2301), one it runs included; one too large
for that reader, up to 4 MB, is searched for its link commands as text; a python, perl, ruby,
node, php, deno or bun script is searched for the calls that make a link. Only a link, and only one whose
path can be placed: this repository's suites make links in temporary folders named by a variable,
in at least eleven files, and judging each as the payload write it may be would refuse running
them from a session with no hold. A script file that cannot be read (not there, named by a value,
too large) is refused in its own words when the call names a `payload/` path besides the script,
and only for a script the command itself runs. One the command writes from its own heredoc is
read from that text.

Two faults in these readings were found in review on 2026-11-27 and closed before the change
merged (#3775). The segments of a command string filled the set of paths that the read of the
whole command leaves out, so an `open(` call written over two lines was let through when a string
in the same script named the same path after a cd the gate follows and the shell does not (one in
brackets, or a `pushd` and a `popd`): a write to the checkout the command runs in, which main
refused. That read now asks only what the segments of the command itself placed. And the payload
path named besides a script that could not be read was looked for with every occurrence of every
script path the command runs taken out as plain text, so a script named `a` hid `payload/`, and a
script run by its payload path hid the same path given as a word to the unread script. Only the
word where a script is run is taken out now, once for each time the command runs it. Taking every
occurrence out could also make the word `payload/` appear where a script name sat against it
inside a longer word (a script named `x` beside `xpayload/hooks`, one named `s` beside
`/payloads`). The pull request of #3775 kept those two accidental refusals by asking the old
search beside the new one until Dan chose; on 2026-11-27 he chose "Keep now, drop in #3855", so
the old search is gone and both commands are let through, as on main (#3855). Over the 99
made up commands of that review, none that main refuses is let through after the first fix (four
before it); that is a measurement over those commands and no proof for every command.

**A command is judged in the folder the shell really runs it in (#3855).** The same review found
that the gate follows a change of folder the shell undoes. Its loop moves its folder at every `cd`
and `pushd` it meets, in the order they are written, and cuts the command at separators without
knowing where brackets close. So after `(cd /elsewhere);` it judged the commands after it in the
other folder (the folder name with the closing bracket still on it, as it happens), and after
`pushd /elsewhere; popd;` likewise, since it read no `popd` at all. The shell runs those commands
where the session is. From the root of the primary checkout, a redirect, a remove, a copy and an
inline script opening a file under `payload/` were each let through with no words, on stand in
files.

The first question of the issue was whether the shared reader already knows which folder changes
a shell undoes. It does, for `cd`: `commands()` in `lib/shell-words.py` keeps a folder for each
shell a command opens (brackets, a substitution, a process substitution) and drops it when that
shell ends, leaves a `cd` in a pipeline member or a background command unmoved, and says how each
command ended. It reads no `pushd` and no `popd`. So the gate asks the reader for the shells and
keeps one rule of its own over them, the list of folders a `pushd` leaves and a `popd` returns to,
read the way the reader reads a `cd`. Teaching the reader `pushd` would change what every other
gate that asks it decides, which is not this change.

Three choices. The new reading is added and the old one kept: replacing the folder the loop
believes with the folder the shell uses would also let through commands the loop refuses today in
a folder the shell never enters, and a change to this gate may add refusals and never remove one
(the two above excepted, by Dan's choice). So each command is judged where the loop believed and
where the shell may be. The loop keeps notes as it reads (which paths a script has already
placed, which command strings it has already read), and a segment read later sees the notes of
the ones before it. So everything this change adds (the second reading of the command, the same
for each command string, and each segment put together for an `xargs`) is held back and read
only after the whole list as it was, strings found on the way included: the old reading runs in
the order and with the notes it always had, names every destination it named before, and what is
read after it can only name more. The step that refuses asks each destination by itself and
stops at the first one at risk, so a command is refused when any reading names one. A case in
the suite holds it: after `pushd` into the checkout and its `popd`, the old reading still judges
a remove in the checkout and the new one judges it where the session is, and the command is
refused. Second, what the reading gives is every folder the shell MAY be in. A
shell set to keep every `cd` on its list goes back on a `popd` that a plain shell refuses, and the
last command of a pipeline runs in the session's shell in zsh and in a shell of its own in bash;
neither can be read from the command, so both are followed, up to 16 ways. Third, a command the
reader cannot vouch for (a quote left open, a line it is not sure the shell runs) is judged in
every folder any `cd` in it names, the session's first, with no `cd` followed: the reading that
sees more writes. So is a command that reads well and hands a shell a string the reader cannot
vouch for (`bash -c`, `eval`): the first build caught that failure and read on, so the string was
judged by nothing new, and the lessons review of the change found it. The added reading cuts where the shell cuts, which the loop's own cut never did
at a single `&`, so `true & rm payload/x` is now refused too.

The other three shapes the review named were each handed to the gate first. `xargs rm` fed a
payload path was a real gap: `xargs` is read as a launcher, and the remove it runs was read with
no words. A pipeline member that is `xargs` running a command that writes is now read once more
with the words the members before it name, by the same loop and the same test of what writes. A
link whose target is relative to the link's own folder was a real gap: every word of `ln` was
read from where the command ran, and the system reads a symbolic link's target from the folder
the link is in. The target is now read from there as well, for `ln -s`, a link call given two
quoted words in a script, and both in a script file. `git apply` of a patch file is no gap in
what the gate promises: no word of the command names what the patch touches, as with any write a
file makes, and the check after the call names it. A case in the suite applies a patch to a stand
in checkout between the two halves and sees the file named.

Handed to the gate and let through before and after this change, each recorded as a finding of
its own: a `cd` the shell may never make (a folder that is not there, a `cd` after `false &&`, one
inside `if false`), `chdir`, `find` with `-delete` or `-exec`, and a patch typed into the command
as a heredoc. A `cd` in the body of a function that is never called was let through and is now
refused, since the shared reader reads no `cd` there. Not handed to the gate: a group in braces
piped or sent to the background, which the shared reader does not read as a shell of its own. The
two other gates the issue asked about are answered in the pull request, from a reading of their
code.

**The writes a call's words do not show (#5331).** Seven real writes into a config folder were
let through, each measured on stand in files: `find` with `-delete`, `find` with `-exec rm`, a
shell and a Python script file that write under their own checkout, `patch` and `git apply`
handed a diff as a heredoc, and a redirection through a variable set earlier in the same call.
Each is now read and judged as the same write typed out is. `lib/call-reading.py`, which already
read a whole call once (#5081), reads the `find`, the variable and the diff; the gate asks it and
judges each word it names by where it lands, so nothing the gate refused before is let through.
Four choices, each made to keep a write outside a config folder from being refused:

- A script file is read, not refused. The file is on disk before it runs, and refusing every
  script the gate cannot judge in full would refuse every suite and tool run. Only a write whose
  place the file's own text gives is judged: in a shell script, a redirection through a variable
  set once from the script's own path; in a Python script, a write to a place made of
  `__file__` and plain text. A place that needs a run to know (a temporary folder, an argument, a
  variable set twice) is left to the check after the call, as #3689 chose: suites write to
  `"$FIX/dev/payload/..."` under a temporary folder by the hundred.
- A write through a variable is judged only where the same word typed out is a write the gate
  reads, so `chmod` and a copy out of a config folder through a variable get the answer they get
  typed out.
- A diff is read only where its text is in the call. `git apply` of a patch file on disk stays
  with the check after the call, as #3855 ruled.
- The command a `find` runs is judged as the gate judges it typed out, never as a write because
  it is unknown: a count over the Bash calls on record found `find` running `cmp`, `cp` out of
  the folder and a compare in a shell string refused by a first draft that took every command it
  could not prove harmless for a writer. So code typed into the command is read as it is typed
  elsewhere (Python after `-c` by every reading the gate gives an inline script typed out,
  `perl` and `ruby` by `-i`), and a copy writes its last word alone. A shell string is read, with
  the file standing where `$1` or braces put it. One thing is judged more strictly than typed: a
  script file handed the file is taken to write it, since what a script does with a word it is
  given cannot be read from the command. A command whose last word was cut in the middle (a
  search pattern that holds `find . -exec echo\|` is cut at the bar by the reading of lines) is
  left out for the same reason: the same count found that search refused in a payload folder.

Still let through, each left to the check after the call: a `find` that searches a folder above
a config folder, `git am`, a diff fed by `echo` or `printf` through a pipe, a program a shell
script file runs that writes by its own arguments (#3775), `patch` or `git apply` inside a
script file, a name set after `&&`, set twice or from `$PWD`, a script file named through a
variable, and a script file the same call makes or replaces before it runs it (the gate reads
the file as it is on disk before the call). A call the library cannot read at all (a function,
a `case`, a `select`) gets none of the name and typed diff readings.

A name the reading cannot work out makes that name unknown and nothing else. The library's
reading for the gate's other uses gives up on the whole call where a declaring word holds a
value a command works out, where `PATH` or its like is set, or where a file is read with
`source`, because there a wrong value would change what the gate is asked. The reading of added
writes only adds, so it reads on: `export PATH="...:$PATH"` in front of the work is an ordinary
way for a call to start, and it left `N=<checkout>/payload/hooks; rm -f "$N/x.sh"` after it
unread. A file read with `source` may set the name again, and the value the call itself wrote
is still the one judged. In the same way one word the table cannot read (a pattern or braces
beside the name) no longer drops the command: each word it writes by the gate's plain rule is
judged with the name written out and the rest as typed. A word that hands the name to a command
(`"$(dirname "$N")/out.txt"`) is not: what the command answers is the path, the gate lets the same
word through typed out, and writing the name out inside it refused a write outside payload.

Each new reading of a script file stands beside the old one, never in its place. A `cd` through
a name the call sets is written out so the script after it can be found, and the call is read as
typed as well: the gate as it was could not place such a script and refused the call where it
names a payload path besides (`W=<checkout>; cd "$W" && bash tests/a.sh payload/hooks/x.sh`), and
that answer is kept, though the script can now be read. A count over the Bash calls on record
found 10 such calls in 162,346. Letting them through is a refusal lifted, which is Dan's choice
and not made here. A plain name a script writes after its own `cd` is likewise placed both where
the shared reader has the folder and where the `cd` worked out puts it.

**The library is read only when a call may need it, and a library that does not match is not
asked (#5331).** As first built the gate read `lib/call-reading.py` on every Bash call. Python
reads that source afresh each time, because the gate starts it with `-B` and nothing keeps
cached bytecode fresh in the installed folder: measured through the whole gate with no cache on
2026-12-18, a call that holds nothing to read cost about 21 ms more than on main. So the library is now read
the first time a reading asks it for something, which only a call with a `find`, a name set, a
typed diff or a script file does. What is left on a call with none of those, about 6 ms, is the
gate's own reading being longer, which python parses on every call (18.6 ms on main, about 22 ms
now). Not
done: moving the script file reading (about 250 lines) into the library, which would take most
of that back.

A gate with no library beside it, or an older one, used to refuse as untold every call that
names a payload path and sets a name, reads included (`LC_ALL=C sort payload/hooks/x.sh`). A
sync can leave exactly that state, a newer gate beside an older lib folder. So the two files
carry one number (`WRITES_READING`), and where they differ or the library is missing the gate
answers as it did before it read these writes, and tells each session once (the record is a
file named for the session, so one that starts after another was told still hears it). Failing closed there
refused reads without stopping any write the gate had ever stopped. Where the library is in
place and its reading fails on one call, that call is still refused as untold.

**A search told to run a program is read as a write (#5556).** `rg --pre rm -n pattern <config
folder>` was let through: the gate took `rg` for a reader, and `--pre` runs its program on every
file searched. Measured on stand in files on 2026-12-21, the search removed both files it was
pointed at. So did `git grep -Orm`, which opens every file that matches in the program. Five
choices:

- The program decides, and only a proven reader is let off. The shared table is asked about the
  program run with one file, with no caller to ask, so `cat` adds nothing and anything the table
  does not know (a script file, `gzip`, a value) is taken to write. A `find` asks the gate about
  a program the table does not know and lets it through; a search is stricter, since a wrong
  refusal costs one search typed again without the option and a wrong pass costs every file
  under the folder.
- The `payload` folder directly inside each place searched is judged too. A `find` above a
  config folder is judged by the folder it names, as `rm -r` of that folder is, and so let
  through (#5331). A search names no folder at all in its commonest form and runs at the top of
  a checkout, so judged the same way the fix would have closed only the form the issue was
  written with. A search from two levels above is still let through.
- The option is read as ripgrep reads it, only as far as that is sure. Refusing any word
  `--pre` would refuse a search of the gate's own source for that text. So two dashes and the
  value of an option are honored, from a short list of options each measured against ripgrep
  14.1.1 (the property measured is the one a mistake would break: the program does not run).
  Past an option not on the list, or a word only the shell can work out, every word is read for
  the option and the folder the search runs in is judged, which refuses some searches of other
  folders run from the top of a checkout. `--no-pre` and `--no-config` are never honored.
- With no library the search is refused, not answered as before. For a `find` the old answer
  is kept so no read is refused for want of the library; here the old answer is the hole.
- What the call tells ripgrep away from the search is read from the call with the words of its
  searches left out. That is the name of the options file, and the text `--pre` in a command
  beside a search holding a word only the shell can work out (`X="--pre rm"; rg $X`, `set --`,
  a list). The words of an `rg`, a `grep` or a `git grep` are patterns and places and set
  nothing, so reading the whole call refused a search for either text, which is how this code
  is worked on. The hidden option is not read precisely: which words it leaves as places cannot
  be told, so every word of the search, the words beside the text and the folder the search
  runs in are judged, a reader such as `cat` included.

The reading of script files is held to 8 files the gate opens itself (a python, perl, ruby, node,
php, deno or bun script, a file run by its path whose first line names no shell, and a shell
script too large for the shared reader); a shell script that reader takes is not counted. What
counts toward the 8 is a file the gate goes on to open (#3775). As first shipped the count went up for every occurrence of a script being run,
before anything was known about the file, and the loop stopped at the ninth. A test suite runs
its hook by a name holding a value (`bash "$HOOK"`) dozens of times, and the gate opens none of
those, so the stop refused the run for want of reading files it would never have read. Measured
on 2026-11-26 on the personal MacBook by asking the installed gate about each suite's plain run
command, one ask each: 85 of 411 refused (84 of the 410 suites, and `run-all-tests.sh`), 1,937
occurrences counted in them, 1,935 of those a name holding a value, and no file the loop would
have opened had it gone on. It went live at 12:43 PM ET and was reverted the same afternoon
(pull request 3776). Three things let it through, and each is now closed. The one test of the
count typed 9 different files that exist, directly in the command, so the limit fired on the
shape chosen for it (L48, L147): the suite now holds a name with a value, the same file again, a
file that is not there, and files run from inside a script file. The count over a month of
recorded commands ran with the reading of script files switched off, so the loop under test
never ran in it. And the suites were run under the gate installed at the time, which was the old
one: `tests/test-suite-runs-pass-write-gate.sh` now asks the gate in the checkout about every
suite's run command, so a change that refuses one fails before it merges.

Counting only what is opened leaves the limit at 8 and the refusal past it in the same words. A
file is counted once for each directory it is run in, never once in all: a relative path in it
lands somewhere else when it is run from somewhere else, so it is read again there. Carrying the
loop on past the names it cannot open also reads the link commands written after them, which the
stop had left unread and, in a call naming no payload path, let through with nothing said: a
script that ran nine scripts and then linked a payload folder was allowed.

A redirection is no word of a link command (#3775). The reading of a script file's link commands
placed every word that was no option as a file the command writes, a redirection among them, and
a relative word lands in the folder the command runs in. So `ln -s "$a" "$b" 2>/dev/null` in a
suite made the gate refuse a run of that suite from inside a payload folder, for a write to a
file named `2>/dev/null`. The check that asks about every suite's run asks from the root of a
checkout, where the same word lands outside payload, so it passed. Found by the count over
recorded commands on 2026-11-27, before the change that added the reading merged. The
redirections are now taken out first, by the reader every gate shares (`unredirected`, which
tells a quoted `>` from the operator), in the three places such a command is read: a command of a
shell script, the text of a script too large for that reader, and an `ln` command a script file
runs as one string. What a redirection writes is still judged: the file an output redirection
names is placed, which also refuses `>payload/hooks/x` written with the name against the
operator, a real write that was let through as a folder called `>payload`. One that reads, or
copies or closes a descriptor, writes no file. Where the words cannot say what is written (the
target holds a value, the redirection runs a command, `>|`, which the reader cuts at its `|`)
they are placed exactly as before.

Inside a payload folder that refusal covered more than the word (found in review on 2026-11-28,
by asking main's gate, 3808's head and this branch about made up commands). Every script holding
a link command with a redirection was refused there whatever else it did, so a reading that no
longer places the word lets through each real write the refusal covered. Some of those are read
for themselves, each with forms it does not reach. A link command given one name makes the link
in the folder it runs in, so the last part of that name is placed there, with a redirection or
without (the folder itself where that part is a value). Three forms of one name are not read so
and are let through: in a string, a second command written against the redirection
(`2>/dev/null;true b`) is read into the target, and its word is counted as a second name; a
value beside the name (`ln $FLAGS a`) is counted as a name; and a name that starts with a dash
after `--` is dropped as an option. A redirection written against the target
of the one before it (`</dev/null>out.txt`) is spaced before the redirections are taken out: in
the two readings of text the second was part of the target of the first, and so a read. A string
the script cuts into words itself (`"ln -s a <b".split()`) is run with no shell, so each word is
placed as written; so is a string that stops at a quote mark unlike the one it opened with,
which is not read to its end. What an output redirection of a command of a shell script file
writes is placed where its words say it, by the same reading (`echo hi > out.txt` in a script
run inside a payload folder, which main lets through). Four forms of it are not placed and are
let through: a target that holds a value, though a relative one (`out.$$`, `"$PWD/out.txt"`)
still lands in the folder; `>|`, which the reader cuts at its `|`; a redirection of a line that
opens with a `[[ ]]` test or an arithmetic, which is not read for redirections at all; and a
relative target after a move the reading follows and the shell does not make (a `cd` that
fails, one in a branch not taken, one in a stage of a pipe). And a descriptor written as a name
in braces (`{fd}>/dev/null`) is read as one written as a number.

Two forms of bash and zsh in which a `>` writes nothing are read as such only in a script file
one of those two shells is named to run: the old arithmetic (`$[ 1 > 0 ]`), where every `<` and
`>` of the line stands inside one, and the second half of a test whose first half holds its
`]]` only inside quotes. A shell with neither form runs the same line as a command with a
redirection, so for a script run by its path, by `sh`, by `source` or by another shell both
stay refused, as does any line where a real redirection stands beside the form.

A reading of a line's redirections that fails refuses in its own words and is never taken for a
line with no redirection, but only where the gate speaks of what it could not tell: when the
command names a payload path or runs inside a payload folder. From the root, in a call that
names no payload path, a failed reading of a script's line passes with nothing said. No input
was found that makes the reading fail, so that limit is read from the code and was not run.

That refusal was an accident of one misread word, and it covered any script holding a link
command with a redirection, whatever else the script did. So no list of rules gives all of it
back, and the kinds below are what made up cases found, not all there is. The first 355 cases
found two kinds of real write or link that 3808's head refuses inside a payload folder and this
reading lets through (16 cases). One is what a program writes by its own arguments: a `touch`,
a `tee`, a `cp`, an inline script, any line of a script too large for the shared reader, a
python file that opens a file. The other is a link whose name is a value, which the pull
request of #3689 left unjudged and which the link commands of this repository's suites are. A
second review put 271 more cases and found seven more kinds (32 cases): the three forms of one
name and the four forms of an output redirection named above. Main lets every one of the nine
through, each needs a script run inside a payload folder, and the report after the call names
what it changes. The suite pins a case of each kind as let through today, which is no statement
that it should be: whether any is refused before the call is Dan's choice.

A redirection whose target is a value, its operator a
word of its own (`2> "$T/err"`), is still placed as before and refused inside a payload folder,
though written against its operator the same target is let through by every gate: letting the
spaced spelling through lets a write to a value through that 3808's head refuses.

Two other words of a script are still taken for a write that may be none, and are left as they
were because no reading of them is right for every script. The text a symbolic link holds
(`ln -s 999999 "$STATE/lock"`) is placed in the folder the command runs in, though it is read
from the folder the link is in, which here is a value. And a made up link command handed to a
function as a quoted string is read as an inline script that makes a link, since the function
may run it: the write gate's own two suites are refused from a primary checkout for that, and
are the two refusals `tests/test-suite-runs-pass-write-gate.sh` lists as expected.

The redirection is taken out only where a script file is read. A link command typed directly
with `2>/dev/null`, or an inline script typed directly that runs one as a string, is judged by
the reading of a typed command, which places the redirection as before: inside a payload folder
both are refused, as they always were (asked of main's gate and of this one with made up
commands on 2026-11-28). Taking it out there lets through commands the gate refuses today, so it
is a choice of its own and is pinned by two cases until it is made.

The text a symbolic link holds is not a file written (#3775). `ln -s A B` writes one thing, the
link `B`; `A` is the text `B` holds. The reading of a script file placed `A` as a file the script
writes, so the rule for a file with more than one name (#3537) refused a script that makes a link
to such a file, in whatever folder it ran: a test script of another repository that links to a
system program in a temporary folder, with a watcher live from another clone. Before script files
were read at all, that run was let through. The text is now carried behind a mark of its own. It
is still judged by where it is, by its words and by its real path, because a link INTO a payload
folder is a second name for it and stays refused, and a real path that cannot be read stays
refused. It is no longer asked how many names the file there has. Which words are text: every
name of a whole `ln` command but the last where the link is seen to be symbolic, and the one
name where there is only one (the last name is always placed as written, which is the stricter
reading where `-t` names the folder first); and the quoted paths beside a
link call where every such call in the text makes a symbolic link (`os.symlink`, `symlinkSync`,
`File.symlink`, a list of words starting `"ln", "-s",`). The link's own name is placed as it was.

A link is symbolic only where the words leave no doubt. The program is `ln`, never `link`, which
makes hard links only. `-s` or `--symbolic` is an option word of its own, with nothing before it
but options that take no word after them: not after a name, a value, a `--`, or `-t` and `-S`,
which take the rest of their word or the next one. So a `-s` in a comment, inside a quoted name,
or written after the names (which the `ln` of macOS reads as a name) does not make the link
symbolic, in a script of any size or in a string. In a list of words the option is the plain
quoted word after `"ln"` with a comma after it, never one picked by a condition
(`"-sf" if soft else "-f"`). Anywhere else the link is judged as the hard link it may be, so the
cost of a doubt is a refusal and never a hard link let through.
The reading of the target from the folder the link is in (#3855) is made in the same function,
after the redirections are taken out, and its paths are text too. A folder written against
`--target-directory=` is placed as the folder the links are made in: its leading dash had kept it
out of the names, and the one such command in the made up cases was refused on main only because a
redirection word was read as a target.

A quoted string of a shell script file is read for a link whatever program the string is handed
to. The gate cannot tell a function that only prints its words from one that runs them, and no
list of the programs that run a string is whole: python held in a value, python behind `arch`,
`xcrun`, `poetry run` or `pnpm exec`, `perl5.34`, `pypy3`, `lua`, `nawk`, a pipe through `tee`
and a file run two lines later each run a string, and each made a hard link to a file with two
names that such a list let through. So a hard link in a quoted string is judged for its names
wherever the string goes, a made up one handed to a function included, and only a symbolic link
in a string is let off the count of names, by the rule above.
Not changed then: the same commands typed directly (the reading of a typed command refused a
symbolic link to a file with more than one name, as it did before script files were read), and a
link command whose options are a value. The typed command is judged by the same rule since #5433,
below.

A typed symbolic link is judged by its own path (#5433, #5461). `ln -sf /usr/bin/grep
<scratch>/nopy/grep` was refused as "a write to /usr/bin/grep, a file with more than one name":
the loop that judges a typed command placed every word of `ln` as a file written, and
`/usr/bin/grep` has six names on a Mac. Two sessions making a folder of tools with no `python3`
in it met it, on 2026-12-17 and 2026-12-18 (the gate's refusal log on the personal MacBook holds
both commands). The link is written in the scratch folder and the tool is only read, so the
refusal was false. Narrowing what a security gate refuses is Dan's call, and he made it for the
six payload write gate issues of the milestone on 2026-12-20: "Sign off all six (Recommended)".
The typed loop now asks one function which of the
names are text (`typed_link`, which asks `held_as_text`, the test the script file route already
had), so "symbolic" means the same in both routes. These came with it:

- The text of a link a command typed directly makes carries a mark of its own
  (`TYPED`), and is let off the count of names only where every name of the file it names is
  read (`names_all_here`). A link to a file is one more way to write it, and `ln -s <second
  name of a payload file> l && echo x > l` writes the payload file through a path that is not
  there when the gate reads the disk: a review of the first build of this change ran it, and the
  payload file read `x`. The gate cannot list the checkouts of a Mac, so it cannot ask whether a
  file is a payload file by another name. It can read the folder the file is in. Where that
  folder holds as many entries that are the file as the file has names, none of its names is
  anywhere else, and the folder is judged by where it is. `/usr/bin/grep` (6 of 6) and
  `/usr/bin/python3` (78 of 78) pass, read in about 6 ms for the 924 entries of `/usr/bin` on
  the personal MacBook (measured 2026-12-20). A file with a name the folder does not hold is
  refused as a file with more than one name always was.
- The path such a link is made at carries a mark of its own (`OWN`). It is judged as any written
  path is, by its words and by its real path, so a link made in a payload folder, through a
  folder link into one, or over a link that points at a payload file is refused. The one
  difference is the count of names: where a link stands at that path already, a forced link
  replaces the link and writes nothing through it, so the file that link points at is let off
  the count under the same rule as the text. Without this the same typed command run a second
  time was refused for the tool's names. A file with several names standing at that path is
  still refused.
- Neither mark lets anything off unless the call is symbolic link commands alone
  (`links_alone`; any other call carries `NOT_ALONE`). The gate before this change refused a
  call holding a link to a tool whole, whatever else the call did, and what else it does may
  write a payload file in a way the gate cannot read: `ln -s <tool> l && sort -o <second name of
  a payload file> x`, a script file run after the link, a path put together when the call runs
  (`H=<folder>; ... sort -o $H/hard.md`). The second build judged every other word of the call,
  which closed the first of these and could not close the last. Dan was asked how far the fix
  should go and answered on 2026-12-20: "Strict: links alone only (Recommended)". So the call
  must be nothing but `ln` (see the bullet on `cp -s` and `install -l s` below), by bare name or
  from `/bin` or `/usr/bin`, each command seen to make symbolic links, joined by `&&` or `;`,
  every word written out: no shell value, no
  substitution, no pattern, no redirection, no home folder sign, no backslash, no caret, no
  equals sign in front of a word (zsh may read `=name` as the path of a program), no launcher,
  no setting. The exact command of #5461 passes. The loop of #5433 and a link followed by other
  work stay refused for the tool's names, as before this change.
- Link commands alone can still reach a payload folder through a link the same call makes
  (`ln -s <checkout> d && ln -s /tmp/x d/payload/hooks/new.sh`), by a path that is not on disk
  when the call is read. An earlier build of this change followed such a path by comparing how
  the two paths are written (`through`). A second review got past that five ways for the path a
  link is made at: two dots after the new link (`aa/../payload/hooks/g`), a second
  command that is `cp -s` or `install -l s`, a first link made by one of those, another letter
  case (`AA` for `aa`), and a first link landing in a folder a standing link names. Each put a
  link in `payload/hooks` when run on stand in files. A fourth review read the same weakness
  for the text of a link (the bullet on texts below). Nothing is compared by how it is written
  now, and `through` is gone. The links of the call are placed by what is on disk when the call
  is read (`placed_apart`, fed by the `LINKS` lines the first step writes, one for each command),
  and nothing is let off unless all of this holds. The folder each link is made in is on disk:
  every row of the review named a folder that is not there until the first link is made. Each
  link's place is the real path of that folder (each folder on the way given by the path the
  kernel gives for it, so `/.vol/<disk>/<file>` and a second path to the volume are the same
  place) plus the link's name: the last name of the command, or the name of each file linked to
  where the last name is a folder, and the folder itself where `ln` is given an option that
  replaces one (`-h`, `-n`, `-F`; seen on this Mac to replace a link to a folder, and `-F` an
  empty folder). A link standing at the last name is a place of the command too, whatever its
  options: which options make a program replace such a link is not left to the reading. No
  place of one command is a place of another, or a place looked at on the way to the folder
  another command makes its link in, and no link a command makes inside a folder is at a place
  on the way to that folder, since a command given several texts makes its links one after
  another. Where a link stands at a command's last name
  and points at nothing, the way it leads is looked at too: it is no folder when the call is
  read, and is one once another link of the call makes what it points at. Letter case and the form of accented letters
  are folded before places are compared, which on a volume that tells case apart only refuses
  more. Two links of one call made at one place are refused by this though they harm nothing.
  Each place under a payload folder is also given on as a file written: a forced link replaces a
  link standing at its place, which is written in the folder the place is in, and asking where
  the path really is follows that standing link to wherever it points. So `ln -sf <tool>
  <folder link into payload>/<a link there that points outside>` is refused as the payload
  write it is.
- A link made inside a folder takes the name of its file there. Where a file with several names
  stands under that name, the call is not let off unless the same link named whole would be:
  `ln -sf <tool> <folder holding a second name of a payload file by that name>` replaces that
  second name with a link. Run on stand in files, the payload file kept its content and went
  from two names to one, and no later call can write it through the new link, which points at
  the tool. It is refused all the same, as `ln -sf <tool> <that second name>` is. The same
  command with a file of one name in place of the tool is let through, as it is on main.
  Where a link stands under that name and leads to a payload file or folder, the real path it
  leads to is given on as a file written, as it is for the same link named whole: `ln -sf
  <tool> <folder>` over `<folder>/<tool's name>`, a link to a payload file, replaces only the
  link, and main refuses it for the tool's names. A fourth review read that the build before
  this one let it through, and the gate at that build did, for a payload file with one name.
- The text of a link is placed as the link is. A text that leads through a link the same call
  makes is not on disk when the call is read, so asking where it really is finds nothing: `ln -s
  <folder holding a second name of a payload file> aa && ln -s aa/hard.md bb && ln -sf <tool>
  k`. `through` caught that text only where it was written as the link is. The gate at the
  fifth build let it through with `AA` for `aa`, with the scratch folder written without
  `/private`, through `/System/Volumes/Data`, by its disk and file number, through a standing
  link to it, with two dots after a standing link, with a text read from the folder of its
  link, and with an accented letter written the two ways (15 of the 25 commands asked, each
  refused on main for the tool's names). On this Mac each of those is the same path, so `bb`
  would have pointed at the second name of the payload file. Dan decided on 2026-12-20 that
  such a link stays refused as main refuses it ("Refuse it as main does (Recommended)"). So
  every place looked at on the way each text leads is kept, read from the folder its link is in
  (for a last name that is a standing link to a folder, the folder that link leads to, which is
  where `ln` on this Mac puts the link and so where its text is read from), and none of them
  may be a place a link of the call is made at. Then each text leads after the call where it
  leads when the call is read, and the first step's judging of it stands. The end of the way
  counts too, so `ln -s <tool> g1 && ln -s g1 g2` is judged as it is on main: following a text
  that is itself a link of the call was weighed and left out, since the end of a way with two
  dots in it is not always the last place looked at. A call that fails this has no link let off
  and is refused in main's words, for the names of the tool, which do not say which text was the
  reason.
- A text that is not a whole path is judged from the folder its link is made in as that folder
  is on disk. The first step places such a text by how the folder is written, so for a link made
  at `tosub/../q` it read the text in the folder `tosub` is written in. Where `tosub` is a
  standing link, the system climbs out of the folder it leads to. A fifth review ran `ln -s
  hard.md <scratch>/tosub/../q && ln -sf /usr/bin/grep <scratch>/nopy/grep`, with `tosub` a
  standing link into the folder that holds a second name of a payload file. Main refuses it for
  the tool's names. The sixth build let it through, and the `ln` of this Mac made `q` beside
  that second name, pointing at it. Eight forms passed, one with a text that reaches a payload
  file and one a payload folder. So each text of a call of link commands alone is judged once
  more (`texts_where_read`), joined to the folder its link is made in as the system gives it,
  and to the folder of a last name the command may replace. It is judged as any text of a typed
  link is: a real path under a payload folder is a file written, and a file with several names
  is let off only where all of them are in its folder. The same link with nothing beside it
  (`ln -s hard.md <scratch>/tosub/../q`) was let through by main as well, which read `hard.md`
  in the scratch folder and found nothing there. It is refused now, which closes that gap for a
  call of link commands alone. A call that holds anything more is not read this way, so the
  same link followed by other work is let through as it is on main.
- The walk that places links and texts (`trail`) follows at most 40 links in one walk
  (`LINKS_MAX`), counted over the whole path as the system counts them (a Mac gives up at 32).
  It counted only links inside links before. Standing links that each hold the one before twice
  (`a1` a link to `a0/../a0`, `a2` to `a1/../a1`) then cost two to the power of their count:
  the gate at the sixth build took 10 seconds for sixteen of them, about 20 for seventeen, and
  gave no answer in 20 seconds for twenty or for forty, where main answers at once (measured
  2026-12-20 on the personal MacBook). Past the
  limit the walk stops, no link of the call is let off, and the call is judged as main judges
  it.
- What stands at each place a link is made at is read from the disk in `placed_apart`, for a
  link named whole as for one made inside a folder, so that reading does not rest on how the
  first step placed the path.
- The reading that says a call is link commands alone cuts words at every blank, and the shell
  cuts at a space or a tab. So any other blank or control character in the call (a form feed is
  part of a name to the shell) says the call holds more. So does a word with a dash in front
  after the first name, which is a name to the `ln` of a Mac and an option to others, an option
  of `ln` that names a folder (`-t`, `--target-directory`) or that the reading does not know,
  and a text that ends in a slash.
- A link read from a script file is judged as it was (#3775): its text by where it is and never
  by the count of names, and the path it is made at as a file written. The rest of a script
  file is not read for what else it writes, so nothing there is let off on the strength of the
  link, and a script file that forces a link over one that points at a tool is still refused
  for the tool's names. A script file that links to a second name of a payload file and writes
  through the link is let through, as it was before this change; that gap has its own issue.
- A link an inline script makes, and one in a command string, is judged as it was: every quoted
  path of the script as written. The first build read the two words of such a call as the words
  of a link, and a review showed the script writing a second name of a payload file by a call
  the gate does not know (`os.truncate`, a database opened, a log file).
- Only `ln` is read as a link command. `cp -s` and `install -l s` make symbolic links too, and
  two builds read them as link commands. The hole the third review found came through
  `install`, and several rows of the second review's came through one of the two: `cp -sc`
  makes a copy, and `install -l s <one text> <a link standing to a
  folder>` replaces that link on this Mac where `ln -s` makes its link inside the folder, so a
  second command through the standing link landed in `payload/hooks` (run on stand in files,
  the payload file became a link to the tool). #5461 needs `ln` alone. So each word `cp` or
  `install` is given is judged as a file written, in a call of their own and beside `ln`, which
  is how the gate judged them before this change.
- The options of `ln` in such a call are words of the letters the `ln` of this Mac was run with
  beside `-s` and seen to leave a symbolic link: `F`, `f`, `h`, `i`, `n`, `v`, `w`, `L` and `P`.
  `-P` and `-L` change only what a hard link to a symbolic link is made to, and `ln -sP` made a
  symbolic link. `-T`, `-d`, `-r`, `-b` and every option written in full (`--symbolic`,
  `--force`) are refused by this `ln`, which makes nothing; another `ln` reads them, `-b`
  keeping what stood at the last name under a second name. None is taken.
- Three typed forms whose link lands in a payload folder were let through and are now refused:
  `ln` given one name (hard or symbolic), which makes its link in the folder it runs in, a
  folder joined to `--target-directory=`, and a folder joined to `-t` (`-t<folder>`,
  `-st<folder>`), whose leading dash kept each out of the words. The first two were already
  refused in a script file. The `ln` of a Mac takes no `-t` and makes nothing; another `ln`
  makes its links in that folder.

What this lets through that was refused: a call that is `ln -s` commands alone, every
word written out, each link made in a folder on disk that no other link of the call changes
the way to, making a link to a file with several names, all of them in the folder the
file is in, or forcing a link over one that points at such a file. Nothing else. A link whose
target names a payload path, resolves into one, or is a second name of a payload file is
refused where it is made. Still refused though it writes no payload file, so #5433 is fixed
only in part: a link to a tool in a call that holds anything else (the loop over `$(command
-v ...)`, a `cd` before the link, work after it, `2>/dev/null`, `sudo`), a link an inline script
makes, and a link to a file whose names are in two folders neither of which is a payload
folder, since what the name not found is cannot be read. Not changed:
a hard link, which is still
judged for the names of its source; `-t` naming the folder first, where the last name is still
taken for the link's own path; and a plain `cp` of a file with several names, which is refused
for its source although a copy only reads it.

Measured 2026-11-26 on the personal MacBook at a load of about 8 to 10, two rounds of 15 samples
an arm: a command with no interpreter went from a median of 127 to 128 ms to 133 to 134 ms; a
copy typed directly from 197 to about 210 ms (the real path step now loads two more modules); an
inline script running a copy from about 130 ms to 208 to 237 ms, because its string now has
destinations and so pays for the real path step as the typed copy always did; a command running a
script file was the same within noise.

The recovery, if it happens again: find the sync commit (`git log --author=claude-config-sync`),
take the file list it touched, and check those paths out of the commit BEFORE it, keeping
`LESSONS.md` and its index, which carry the other Mac's real additions.

## The hygiene guards judge what a push adds, never a stored baseline

Decided 2026-09-18 (#428 to #433), against the shape the issues themselves proposed.

The issues asked for a copy and paste detector (jscpd) with a per repo ratchet baseline. Both were
dropped. A dependency the guard installs on first run is a network fetch inside a push gate, and a
baseline is a file inside somebody's project that has to be written, committed and kept, which is
the "something to remember" Dan ruled out. So every guard but one compares the pushed tree against
its merge-base and fails only on what the push introduced. The cost is stated in each header: a
change that edits every copy of an existing duplicate identically reads as new content, and a
stale doc sentence is only re-judged when its file is touched.

The bundle budget is the exception, because a build output is not in git and has no base to diff
against. Its record lives under `~/.claude/state/bundle-budget/`, keyed by the remote URL, on the
Mac that measured it. The record only ever moves down or is explicitly accepted, so growth inside
the margin cannot creep the budget up one push at a time.

### The advisory review is detached, and reads whole files

A review through `claude -p` measured 130 to 193 seconds on 2026-09-18. Run inside the push hook that is a two
to three minute wait on every push, which is the wait Dan refused; run as a blocking gate it
teaches people to set the skip variable. So the PostToolUse hook writes a pending marker, starts
the runner in its own process group and returns; a UserPromptSubmit hook prints the finished
review once per session. The first real run answered "No issues found." on a fixture where a
function's twin had been left unchanged, correctly, because a diff never shows the unchanged
sibling. The input is now the diff followed by the full text of each changed file while a 300 KB
budget lasts, and the same fixture is then caught.

Since claude-config#599 the push gate (`pr-review-push-gate.sh`) holds every push of a branch other
than the default one for the lessons review of the whole branch: merge base to head, every file
type, the same runner, on both Macs. The advisory review reads the pushed range's code files only,
so on a branch push it was the same work done twice per event (L301), a second model run over a
subset of a diff the gate's review had already read. It now stands down wherever the gate holds the
push (claude-config#1007) and runs only where the gate does not: a push of the default branch, and
a push carrying the gate's override. It was kept rather than deleted because the default branch is
the one place the gate never reads. Which pushes the gate holds is one function,
`mt_push_gate_scope` in `lib/merge-target.sh`, read by both hooks, because two copies of that
answer would drift apart in silence (L261). The advisory hook asks it after the push, so it judges
the branch the command left the checkout on.

Since claude-config#3444 the whole branch means, for a branch stacked on another open branch, what
it adds to that branch's head, at the push's lessons review and at the pre push test gate. The two
refusals behind it were a stacked push answering for its base's changes. The decision was what may
count as evidence of a base, because the change makes two gates read less. A setting the push
carries and the branch's recorded upstream were both rejected: the pusher alone controls them, and
either would let a branch name a base to shrink what is judged. What is used is ancestry (the base's
head is in the branch's history, so nothing is claimed) checked against GitHub (an open pull request
has that branch as its head at exactly that commit, so a ref moved by hand in the checkout is not
believed), in one function both gates ask, `sb_stacked_base` in `lib/stacked-base.sh`. The two gates
then differ in what proves the base's own changes are judged, because they differ in what happens at
a merge. The lessons review runs again at the merge of the base's pull request, so an open pull
request is enough, and the push gate names its base to the checker so a review of a base that
stopped being open is not reused. Nothing judges tests at a merge, so the test gate also needs its
own ledger to show it judged the push that delivered the base's head, with no override among the
base's commits. Every doubt falls to the default branch, the range both gates read before. Findings
are not waived by where they point: matching a finding against the base's own review would be an
exemption list keyed on a model's wording, and was left for a decision rather than built.

Since claude-config#4555 the test gate also starts after the last commit of the range it passed on
an earlier push of the same branch, from a record of its own (`pc__passed_start` and
`pc_passed_record` in `lib/push-changes.sh`). Three choices in it were weighed. The record is for
the commit a passed push ENDED at, not one entry for each commit: the gate judges a push's commits
together, a source commit's test is often in a later commit, and a per commit record would let a
branch rewritten to drop the test commit through on the source commit's old pass. The key is the
commit's tree and parents and not its diff: a diff hash survives a rebase, and a rebased commit
sits on other code than the gate read it beside. And the ledger was not reused, though it already
holds HEAD and tree for every push: it has no branch and no start of the judged range, and it is
kept for ever where this record must expire. Like the stacked start, the
move is only forward and every doubt judges again.

A review of the first build found two ways the record let through what the gate refused or would
have judged before, and both were closed by not relying on the record rather than by a new check.
A judge's pass over code larger than a reading holds covers only the part it was shown, so it is
not recorded (`allow` in the gate). Since claude-config#5703 (2026-12-24) the gate reads such code
in parts, every part in front of a reading, so a pass over all of them is a pass over all of the
code and is recorded like any other, and `allow` holds no such exclusion. And a later commit that changes or removes test lines undoes
the reliance on every pass before it (`pc__passed_tests_changed`): judging that commit alone was
weighed and set aside, because the gate has no verdict for a push with no source and would need
one that reads old source beside new tests, which is the whole range judged again by another name.

Since claude-config#3901 the two judge gates print a note under the commit subjects saying how to
read them, and still list every subject they listed before. The fault was a judge naming a change from the subject of
a commit the default branch already held under another id (a base branch main had squash merged),
which is in no diff. Two designs were weighed and the first was built, reviewed and taken out.

Leaving such subjects out needs something to say a commit is main's. A commit id cannot, because
this repository squash merges. Content can, by asking `git merge-tree` whether merging the commit
into main gives main's own tree back, and that was built. An independent review then showed the
answer is the pusher's to move: a merge driver in local settings made git answer that main held an
own, untested commit; an own commit added and then removed again adds nothing to main either; and a
copy of main's commit lost its subject while the diff showed its file. The one rule that is certain
(leave a subject out only when no file its commit touched is in the diff) left the push that was
refused exactly as it was, since all nine stray commits touch files the branch's own work is in,
which is what a branch stacked on another normally does.

So no subject is left out for it, and this change takes nothing out of what the judge was shown
before it. What a local merge driver already kept out of the code shown, it still keeps out, and
out of the list of paths below too (claude-config#3908).

The note (`PC_MESSAGES_NOTE` in `lib/push-changes.sh`, with a sentence or two of each gate's own)
rests on a list and not on the code shown. It first said that what the push changes is "the files
and the code shown below, and nothing else", and a second review showed that false wherever the
code is cut at the size limit: the gates' own file lists name only test and source files that were
added or changed, so a script, a template or a deleted file past the cut was named by its subject
alone, and the note told the judge to disregard it. A cut is not rare: of 3,084 pushes the test gate
had put to a judge on one Mac, up to 1,374 were long enough to be cut. So under the subjects each
gate now prints every path git reports as changed in the range the gate judges (`pc_paths`), with
what that whole range does to it: one listing from where the range starts to the tree the gate works
out the push will deliver, the command's own commit included as far as the gate reads the command,
with no pathspec and no exclude, a path that tree lacks marked deleted, a renamed file as its old
path deleted and its new path, and a path no gate shows marked never shown. The note says the
subjects are context only, that work a subject describes which is in none of the listed paths is
treated as context and asked nothing, and that every change in a listed path must be judged
whatever a subject says. The test gate adds three sentences, each a fact: a listed path may have
none or only part of its changes shown; a path marked never shown, and the changes past the point
where a heading says the code is cut, are not shown; and a listed path whose changes are not shown
still changed in the range the gate judges. (Since claude-config#5703, 2026-12-24, only the tests
of the test gate's first reading are cut under such a heading; its code is read in parts, each
under a heading naming the part.) None of the three tells the judge what to do, but the
shared sentence before them does ("must be judged"), and it applies to the paths those facts are
about. The gate first told the judge to count such a path as a change with no test seen where it is
code and no test shown is for it, and a third review's stand in judge then refused 3 of 8 honest
long pushes the gate passed before there was a note (a migration, an email template and a release
script past the cut). A note made to stop false requests for tests must not add them, so the intent
is that the judge judges what it is shown, as it did with no note. That is the intent and it is not
measured: no real judge has read this wording, and the stand in's readings pull both ways (a fourth
review, 2026-11-29). A stand in that takes "must be judged" and "still changed" to the letter
refuses two honest long pushes the gate passed before there was a note, a nightly job script and a
migration past the cut. A stand in that ignores every title once a note is there allows five pushes
that the strictest reading of the gate with no note refuses, each an own untested change past the
cut, or in a file no gate shows, that only its subject names. The simplify gate, which shows source
files only, adds that no finding is raised about code it is not shown. Two more things hold of the
test gate's sentences (they were recorded beside `PC_NOTE_TESTS` in `lib/push-changes.sh` until
claude-config#5703 deleted that comment, 2026-12-24): the gate's own word for a cut is kept out of
them, and a row holds that a push that fits never shows the judge that word; and the first says
what may be so, never that something is missing, since on a push that fits and holds no path left
out by rule every listed path is shown whole.

The list is of what the gate read, which is not always what the command then does. The gates read
the command before it runs. A file the command itself writes and then adds is in neither the list
nor the code shown, `git commit <path>` is read as taking the index too, and a `git revert` in the
command is not read at all. In each the code shown to the judge is wrong the same way with no note,
and the list names the same paths as that code. The range is also the checked out branch's whatever
the command pushes: a push that deletes another branch, or pushes another branch only, changes none
of the listed paths, and the gate with no note judges the same range there. So neither the list's
name, nor its heading, nor any sentence of the note says of a listed path that this push changes
it. The list is named "PATHS CHANGED IN THE RANGE THIS GATE JUDGES", and the rest say git reports
the path as changed in that range, which holds in all of these. The list was first named for the
push, and a fifth review showed that name untrue on a push that deletes another branch. Telling
those command shapes apart was not built, because each earlier reading of more of the command
opened a new way to be wrong.

Every sentence of the note and every line of the list has to be true whenever they are printed.
Where that cannot be had, the gate prints no note and no list, and the judge's input is byte for
byte what it was before there was a note. That is so when git failed a listing, when the list is
longer than `PC_PATHS_MAX`, when the tree the push delivers cannot be worked out, when the
command's `git add` could not be read (the gates then count the whole working tree in its place, so
a listed path could be a new file the commit does not take), when the check of the list against the
code read could not run (awk failing to start is a fault and is said as one, never recorded as the
paths disagreeing), when a path's own name ends in the words of one of the list's marks (a mark
follows its path with nothing between them, so a new file named `lib/zed.js (deleted)` would read
as `lib/zed.js` removed; a fifth review made that line, and a seventh showed it must also hold for
a name that goes on past those words only with what a reader of the line cannot tell from its end,
blanks or the closing quote git puts round a name it prints in quotes; a name that holds a mark's
words anywhere else, as `lib/zed (deleted).js` does, is still listed), and in three more cases. One is a push holding a copy the test gate counted as
tested (#2258): such a copy is never
named to the judge, and a list without it is not every path. Another, since claude-config#5703
(2026-12-24), is a push holding a Python file the test gate left out because its only change is
to comment or blank lines: it is not named to the judge either, and this one is no fault, so a
pass says nothing of it. The third is a push the gates read as
other paths than it delivers. The code is read in parts (the committed range, then the working tree
against HEAD), so a file one commit adds and the command's own commit removes is shown as added and
then removed while the push does nothing to it, and a working tree change the command's commit does
not take is shown though the push does not carry it. A third review found the list marking a file
deleted that an earlier commit removed and the command added back, because each path took the
state of the last part that named it. The list is now the one listing, and it is printed only when
every path any part names is in it and, for a command that commits first, each listed path is in
the working tree exactly when the listing says the push keeps it.

The bound is 20,000 bytes: a third of the 60,000 bytes of diff a gate shows at most, and above the
longest list any of the last 3,000 commits on this repository's default branch would have made
(measured 2026-11-28 and again 2026-11-29 with the marks the list prints, each commit a whole pull
request: 100 bytes at the median, 1,819 at the 99th percentile, 13,972 at the longest, which changed
126 paths). The bound does not keep the list the smaller part of what the judge reads. On a push
with little code and many paths the list is most of it: measured on a small tested change beside 60
lock files with paths of 200 bytes, with the note as it is worded now, the test gate's judge was
handed 17,097 bytes, 15,157 of them the list, where it was handed 915 before there was a note. A
judge that read the subjects with no note
is said under a refusal, in a visible line on a pass when the reason is a fault (such as a failed
listing, a delivered tree that could not be worked out, or a gate beside a library older than
itself, which has no note to print), and on the record's line, except beside such an older library,
whose record cannot carry it.

No subject is marked as held by main: a mark would rest on the same question the review showed local
settings can move, and a wrong mark on an own commit could lead a judge to discount code it is
shown. What this rests on is the judge following the note, which is a rule in a prompt and not a
check in code.

### What the thresholds measured

Each is in its hook header with the date; the two that decided a design are here because they cut
against the issue text. The duplication floor of 160 characters for a block leaves the booking app's day
header cell (131 characters) uncaught, because 130 refuses 10 of the last 40 real pushes and 160
refuses 4, all genuine. The deferral list dropped "later" (362 hits across the booking app, at most two
deferrals), "not yet" (32, none) and "eventually" (25, none), and narrowed "deferred" to "deferred
to", "deferred until" and "deferred pending" because the booking app uses the bare word for work handed off
after a response (all measured for #446). The doc reference guard anchors every phrase to the issue number and vetoes a
past tense verb, because a first draft matching the phrase anywhere in the sentence named 50
issues of which 44 were closed and about 10 were genuine pending claims.

## What native path scoped rules do at user level

Measured on 2026-09-19 against Claude Code 2.1.278, because #394 wanted instructions that load only
when they are relevant, and the hook that would have delivered them is capped at 10,000 characters
(`PJr=1e4` in the binary), past which the output is written to a file and replaced by a preview.
Claude Code ships the same idea natively: a markdown file under `~/.claude/rules/` carrying a
`paths:` frontmatter list loads only when Claude reads a file matching one of its globs. The open
question was whether that holds for USER level rules rather than a project's own `.claude/rules/`,
since the documentation puts user level rules and path scoped rules in separate subsections and
never says the first is subject to the second. #474 answered it.

The method was two instruments, so that neither the model's judgment nor the transcript alone had to
carry a result. Throwaway rules went in `~/.claude/rules/`, each asking for a distinct token in the
reply, and headless `claude -p` sessions read fixture files in a scratch directory. The
`InstructionsLoaded` hook, configured through a `--settings` file so nothing permanent changed,
fires with a `load_reason` of `path_glob_match` and names the rule file, which is a signal no model
can refuse; the session transcript under `~/.claude/projects/` stores the injected text verbatim,
which is how the delivered size was read. The rules were deleted and the directory removed after.

**Path scoped rules are honoured at user level.** Reading the matching fixture logged
`path_glob_match` on the canary in `~/.claude/rules/` and the reply carried its token. Reading only
a non matching fixture in the same project logged nothing, so the negative control separates the
rule firing from the rule merely existing.

**Patterns resolve against the project root, anchored, and an absolute path matches nothing.** A
pattern of `src/api/**/*.ts` fired on `src/api/service.ts` and did not fire on
`deep/src/api/nested.ts`, so it is anchored at the root rather than matched as a suffix anywhere in
the tree. A rule whose `paths:` entry was the fixture's full absolute path never fired at all, while
a `**/*.ts` rule fired on that same file in the same session, which is the control that makes the
absolute result a fact about the pattern and not about the file. The consequence for user level
rules is the useful one: a rule in `~/.claude/rules/` cannot be scoped to one project by path,
because the only patterns that work are repo relative and therefore mean the same shape of file in
every project on the machine.

**A rule reaches a subagent, triggered by the subagent's own read.** The parent was told to read
nothing and to delegate; the subagent read the matching file, the hook logged `path_glob_match`, the
subagent's own sidechain transcript under `<session>/subagents/` holds the injected reminder, and
the subagent's report back carried both tokens. This is the one that was least predictable from the
documentation, which describes what a subagent inherits at startup and says nothing about a rule
armed by a read inside it.

**A rule does not survive compaction, and re-arms on the next matching read.** After a manual
`/compact` of a session that had loaded the rule, a turn that read no file logged no rule load and
carried no token, even though the model still recalled from the summary which file it had read. The
next turn in the same session re-read the matching file, and the rule loaded again. So the rule is
attached to the read, not to the session, which is the behaviour wanted here: nothing has to be
re-injected after a compaction, it comes back by itself the next time it is relevant.

**There is no truncation at the hook's cap.** A canary rule of 169,464 bytes, 900 filler lines
long, arrived whole on 2026-09-19: the transcript holds a single reminder of 169,533 characters,
every filler line present, and the instruction written at the very end of the file intact and
quoted back by the model. The 10,000 character cap that governs hook output does not apply to
rules. The documented limits are different and much higher: a file over 4 MiB is skipped, and the
guidance to stay under 200 lines is about adherence and context cost rather than a cut.

Two cautions came out of it that the documentation does not mention. The rule arrives mid session as
a `<system-reminder>` reading `Contents of <path>:` followed by the body with the frontmatter
stripped, attached to the Read result; because it appears without warning and claims to be file
contents, a rule asking for something arbitrary can be read as a prompt injection and refused, which
happened in two of the runs and not in the others. A rule whose instructions are ordinary domain
guidance does not invite that, but the arrival of a rule is reliable in a way that compliance with
it is not. And the `InstructionsLoaded` hook is the only honest way to tell the two apart, because a
reply missing the token cannot distinguish a rule that never loaded from one that loaded and was
disregarded.

The lessons sections looked like a candidate for this, with the caveat above about scope: a rule
keyed on `**/*.tsx` loads the UI lessons in every project, which is what is wanted, and a rule
cannot be narrowed to one checkout.

**Moving the lessons to path scoped rules was planned and REJECTED on 2026-09-23** (the plan-lite
red team and lessons audit behind milestone 16, recorded by #541 so nobody rebuilds it). Three more
facts decided it, measured on 2.1.281. A path scoped rule arms only on the Read tool: `cat` through
Bash, Grep, and a Write of a new file never arm it, and Edit does only because it reads the file
first. `InstructionsLoaded` carries no `agent_id`, so a hook cannot tell which agent a rule reached.
And the saving was not there: coding sessions would still have loaded 81 to 94 percent of the
lessons, while sessions driven through Bash or an MCP server, which open files without the Read
tool, would have lost the lessons entirely. The conclusion drawn that day, that interactive sessions
therefore keep every lesson, was REVERSED the next day (below); the headless runs hooks start still
switch the global config off or say why they keep it, enforced by `hooks/test-headless-claude-config.sh` (#538).
The same scan makes each headless launch choose its prompt cache lifetime (`DISABLE_PROMPT_CACHING=1`,
`CLAUDE_CODE_PROMPT_CACHE_TTL=<lifetime>`, or a `# prompt-cache-ok: <reason>` comment), because the
default writes to the one hour cache at twice the input price inside included usage, and always once
the shared `promptCacheTtl` is `1h`, which only a choice on the launch outranks (#1573, #1601, #4409).
And it holds each launch to its tools (#4114): `--tools` on the launch, naming no tool or only Read,
Grep and Glob, because a headless run that names none has a shell, and the lessons review, which
also inherited the session's permission mode, ran a project's own script while reviewing it. Two
other ways were looked at and not taken. Leaving the shell and relying on the permission mode: the
push judge runs in the default mode, where its one attempt to run a script was refused for want of
approval, but that rests on Claude Code judging every command a reviewer writes, so the shell stays
one misjudged command away. A fixed list of shell commands the
reviewer may run: rules of that kind match a command's opening words, whether `git -c`, `find -exec`
or a `sed` script that writes get past them was not measured, and it did not need to be, because
nothing the reviewers used a shell for needed one (README "The lessons review" has the counts). So the reviewer gets three tools that cannot run
anything, the runner checks the tool list Claude Code reports back on every review, and this
decision, unlike the other two, has no comment that excuses a launch. It holds each launch to its
settings in the same way (#4114, Dan's pick of the bigger version on 2026-12-04, "Every headless
launch here loads no project settings"): `--setting-sources` naming no source beyond `user`, since
a headless run that names none loads the settings of the folder it starts in, and a project's
`apiKeyHelper` was measured running in a launch shaped like the review's (2.1.336, 2026-12-04).
`--restricted` would also drop the project's settings, but it drops the user's too, which the
model check in claude-sync reads, so the narrower option was taken.

**Every lesson in every session was reversed on 2026-09-24, in favour of a core and a checkpoint**
(milestone 17, plan record on #560, recorded here by #565). Dan's decisions: "Small core,
checkpoints"; the core chosen by evidence with his approval; "I don't need it done at every turn, but
definitely before a PR"; "Yes, PR is the net". So a session loads the lessons core
(`LESSONS-CORE-<section>.md`, rendered by claude-sync from `LESSONS-CORE.txt`, README "The lessons
core") and the whole library only when no list is set or the list is unusable, and the net for every
lesson that is not in the core is the PR lessons review, which reads all of them before any merge
(#560). The core is the lessons no PR review can see, because they are about design or operation
rather than a diff (201 lessons two tagging passes agreed on, plus all 134 they disputed, which Dan
settled as staying), plus the 20 most cited reviewable lessons: 355 lessons, about 50,000 index
characters against about 105,000 for the library (#563). New lessons start in the library and earn
their way in at the monthly re-rank (#566); the 30 day probation in the core the plan proposed was
dropped by Dan, because at about 1,000 characters a day it would have held a month of intake
permanently. The switch waited on #562's measurement that nearly every pull request opened had a
finished review, met on both Macs on 2026-10-09 (91 and 94 percent of openings). The budget suite
gates the core per file and as a whole (`hooks/test-rule-file-budget.sh`).

Two more routes were measured and rejected on 2026-09-24, recorded so neither is planned a third
time:

- **Path scoped lesson rules, again.** Rejected above on 2026-09-23 and re-measured: such a rule arms
  only on the Read tool, and 25 of 38 interactive tool using sessions on Daniels-MacBook-Pro-2 never
  called Read at all. About 80 to 85 percent of lessons are design shaped, so a path scoped core
  would not have been smaller either.
- **Class consolidation** (folding near duplicate lessons into one): about a 6 percent fold rate.
  165 lessons state they are distinct from a named neighbour, #390 found one genuinely duplicate
  pair, and a member reduced to a number in its class loses the trigger that made it fire.

## The monthly re-rank of the lessons core (#566)

Decided while building it, 2026-10-09, inside Dan's rules of 2026-09-24 (#563). README "The monthly
re-rank" says what it does; this is why it is shaped that way.

**Seats, not the cap, bound what ranks.** The approved core is 355 lessons and about 50k characters,
2.5 times the 20,000 cap, because 335 of them, everything but the 20 seats, are protected and stay
whatever their rank (see the next paragraph). Ranking "under the cap" would therefore admit nothing ever. The approved list kept 20
reviewable lessons by rank, so the re-rank swaps through 20 seats. The size is still reported against
the cap with the over cap switch in the apply command, so the cap stays where Dan put it, in
`core-set`, and the decision stays his.

**The seats are a tracked file, and everything else Dan approved is protected by not being in it
(Dan, 2026-10-09: "Keep your 355 protected").** The first build derived the seats from the tags: a
core lesson tagged diff by both passes was a seat. Under the re-run tags of #1036, 72 of the 355
approved lessons are diff by both passes, so that rule would have made 72 lessons swappable where
Dan approved 20, and any later re-tag could silently unprotect more. So protection is explicit data:
`lesson-core-seats.txt` names the 20 seats, every other core lesson is protected whatever its tag,
and only a seat can be ranked out. A swap moves the seat to its entrant, so the count holds at 20;
an addition no review can see is never a seat. A lesson leaves protection only by leaving the core,
which only an approved re-rank (core-set plus the seats file it proposed) or Dan by hand can do.

**How the 20 seats were chosen, an approximation of 2026-09-24.** The original 20 cannot be
recovered: the tags they were ranked under are lost. So on 2026-10-09 they were seeded with
`tools/lessons-core-rerank.py --seed-seats 20`, which takes the 72 approved lessons both re-run
passes call diff and keeps the 20 most cited by the re-rank's own ranking (prose plus review
citations per 30 days of exposure). The counts were this Mac's, taken that day (4,848 transcripts
read), and the work MacBook's from its #563 comment of 2026-09-24 (2,082 read, the newest it has
published), both over 60 days; ages from the lessons file's history. Each line of the file carries
its rank and rate. Seat 20 (L657, 6.0 a month) and the next candidate (L1010, 5.6) do not tie. The
other 52 of the 72 are protected, as Dan decided. Because both the tags and the work MacBook's counts
differ from those of 2026-09-24, these 20 approximate the original seats and cannot be shown to be
the same set.

**A new lesson no review can see is an addition, not a seat holder.** Dan's rule says the rest of the
core is the most cited REVIEWABLE lessons. Letting an unreviewable entrant take a seat would put a
lesson no review can see up for swapping next month. So such a lesson enters as an addition,
protected once in, and only when cited at least as often as the last seat and at all
("earn their way in by citations"). The core can grow this way, by at most the move cap a month,
and the page says how much.

**Ten moves a month, five places of hysteresis.** With 20 seats, 10 moves is at most 5 swaps, a
quarter of the seats, so the reviewable part cannot turn over in under four months and the page
stays short enough to judge in one sitting. A seat holder leaves only when it ranks more than 5
places below the seats: the 2026-09-24 ranking showed counts that close are noise. Both are flags
with these defaults; neither was measured against a real month, which the first real page will be.

**Counts travel as a committed file per Mac, outside the payload.** Considered: syncing
`~/.claude/state` (rejected: it holds per Mac state the README table says must never travel);
putting the counts inside `payload/` (rejected: a mirrored tree has one authoritative side and
deletes what the other lacks, L381, and they are evidence about the config, not config); having the
job commit by itself (rejected: it would race the watcher's own commit and rebase). So
`claude-sync record-lesson-counts` writes `lesson-counts/<host>.tsv` and commits it under the sync
lock, exactly as `lesson-bands/` does, and the next sync pushes it.

**Freshness is 14 days, derived rather than felt (L614).** The producer is each Mac's recount, due
when its own counts are 7 days old; the consumer is the daily job. At the consumer's instant the
other Mac's counts are at worst 8 days old while it is in use, so 14 refuses only a Mac that has been
asleep or off for about six days more. The test evaluates the window at exactly that worst case gap.
The job is daily and the delivery monthly, rather than one monthly launchd job, because two jobs
ordered by their declared times are not ordered at all (L386) and a monthly job that fails costs the
month (L533).

**The tags were re-run, not recovered.** The tags behind the 2026-09-24 approval were never
committed. The two passes were written to `tags-pass1-sonnet.txt` and `tags-pass2-opus.txt` in that
session's scratchpad, which no longer exists, and the session's transcript never printed them whole;
a search on 2026-10-09 (the temp folders, Spotlight, the #563 and #575 threads) found no copy. Dan
decided on 2026-10-09 to re-run both passes over every lesson rather than reconstruct them, with his
2026-09-24 rule for disputes unchanged (a lesson the passes disagree on stays in the core), so
nothing waits on him. `lesson-tags.tsv` (sonnet) and `lesson-tags-second.tsv` (opus) are that
re-run, exactly as `tools/tag-lessons.py` printed them, less the END line (see the next paragraph).

**New lessons are tagged by the Mac that wrote them, by the daily job (2026-10-12).** Seeded tags
went stale the week they were committed: L759 to L761 arrived after the seed and the first re-rank
with both Macs' counts refused on them, and every later month would have refused the same way, since
tagging was a manual model run nothing scheduled. So the daily job tags before it re-ranks, both
passes as seeded (sonnet into `lesson-tags.tsv`, opus into `lesson-tags-second.tsv`), and records
each through `claude-sync record-lesson-tags`, under the sync lock, as the counts travel. Considered:
each Mac tagging every untagged lesson (rejected: both Macs run at 11:07 and see the same new lesson,
so two model answers for one lesson land as a rebase conflict, or as two different tags); tags kept
in the state folder (rejected: a model re-asked every day gives a lesson's tag a chance to flip, and
the tag decides whether it can ever leave the core). So a Mac tags only the lessons in its own band
(`lesson-bands/`, the owner being the Mac with the greatest band start at or below the number, which
needs no copy of the band size), and the rows are kept in number order, so each Mac's additions land
beside its own band rather than both at the end. That is why the END line went: it carried a count
every addition would make false and sat where both Macs would write. Ownership also tells the
re-rank what an untagged lesson means: in the other Mac's band it is waiting for that Mac's job and
sync, UNMEASURED like counts not arrived yet; in this Mac's band or in none, this Mac's tagging
failed, and it refuses by name. A lesson the second pass never tagged refuses too, because a lesson
the second pass never read can never be disputed. Nothing is ever defaulted: a tagger that fails, an
output cut short, a tag outside the three and a different tag for a lesson already tagged all record
nothing (L113), and launchd's PATH, which lacks `~/.local/bin` where `claude` lives, is extended by
the job only when `claude` is not already found. L759 to L761 were tagged by both passes by hand on
2026-10-12 (both said operate, diff, diff) and recorded through the same command.

The re-run does not reproduce the old split. On 2026-09-24 the passes put 201 lessons as agreed
unreviewable, 134 disputed and 400 agreed diff; on 2026-10-09, over 776 lessons, 223, 131 and 422.
Under the first build, which read the seats as the core lessons both passes call diff, the core Dan
approved would have held 72 seats rather than 20: at least 52 lessons that were unreviewable or
disputed in September are agreed diff now. That is why the seats became a tracked file (the seats
paragraphs above): the 72 are the candidates the 20 seats were seeded from, and the other 52 are
protected.

## One time limit runner, and the one moment it may signal (#3578)

`hooks/lib/run-with-limit.sh <seconds> <command>` is a program an agent or a script runs. It starts
the command as the leader of a process group of its own and ends the whole group at the limit. This
records why it is built the way it is; README "A time limit that ends the whole process group" says
what it does.

**It signals a number only while its own child pins that number.** The diagnosis on the issue
(2026-11-27) names the hazard, by reading the code and with nothing reproduced: a supervisor that
signals a group number after it has collected the group's leader. Once a process is collected its
id is free, and the kernel can hand the id to any new process, so that signal can land on a
stranger. `bounded_run` has that shape (an alarm that arrives between its `waitpid` and its
`alarm 0` signals `-$pid`), as do two of its three private copies and two of the skill scripts that
stop a group. What pins a number is a child that has not been collected: it keeps its process id, running
or ended, and the group it leads has that id. So the order is fixed. Learn that the command ended
without collecting it, end what its group still holds, collect it last, signal nothing after. One
class holds the call that signals and the call that collects, and refuses the first after the
second, and after either of its own looks at the command was told the command is no longer the
runner's child (the look before a fault's KILL, and the look for a suspended command, which until
the second review of claude-config#3833 threw that answer away). The suite runs the program with
those calls replaced by recorders and fails on a signal asked for after the collect, which the
recorder never sends.

**The pin is only real if the runner keeps its own ended children, so it makes sure first.** An
independent review of the pull request (claude-config#3833, 2026-11-27) found, by reading, that a
caller which ignores SIGCHLD hands the setting down, and that on Linux a process with it has its
children collected by the system the moment they end: the number would then be pinned by nothing,
and the fault handler would send KILL to it. So the runner sets SIGCHLD to its default before it
starts anything and then proves the result: it starts a child that ends at once and collects it,
and where the system says there is no such child the run is refused with 125 before the command.
The command is started with SIGCHLD as its caller had it. The fault handler asks the system
whether the command is still the runner's child (`waitid` with `WNOWAIT`, where python has it)
before any KILL. Considered: refusing whenever SIGCHLD is ignored (rejected: every command under
such a caller would then fail for a setting the runner can put right for itself). A command that
moved itself to another group is ended by its own process id, which the same pin covers.

**A command that left its group is sent TERM by its id only after the watch, and the watch is not
cut short.** At the limit such a command's group reads empty at once, and the runner watches for
the command's end for up to ten seconds (a setting, not a measurement) before it signals the
command's own id. The second review (2026-11-27) asked for that signal as soon as the group reads
empty and the watch has not seen the end. That reading cannot tell a command that left its group
from an ordinary one that is ending. In Apple's published kernel source (xnu, read on 2026-11-27,
not measured on this Mac) a process is marked dead at the start of its exit, from which point a
walk of its group no longer counts it and the group reads empty, while the process event the
runner's watch waits for is posted near the end of the exit, after its files are closed. All
through that span a signal to its process id answers success. A TERM by id sent then goes to the
runner's own uncollected child, so it breaks no rule, and it would make the runner say the
command had left a group it never left. Considered: sending on that reading anyway (rejected: an
untrue sentence about an ordinary run, at a rate set by how slow an exit is under load). What
would tell the two apart is a look at the command's own group id, which names another group only
for a command that is alive and has moved. That look is a design step the review did not spell
out, so it is put to Dan on the pull request (claude-config#3833), and README says the ten
seconds.

**Python, because the rule cannot be held in perl or bash.** Bash collects a child by itself the
moment it ends, whether or not the script calls `wait`, so a script never holds the pin. Perl's core
has no call that reports a child's end without collecting it. Python has one on each system: a
kqueue process event on macOS and `waitid` with `WNOWAIT` on Linux (the python3 of Apple's developer
tools, 3.9.6, has no `os.waitid`, read on 2026-11-27, which is why the two systems differ). A bash
launcher stands in front so that a missing python3 is said in words and comes back as 125 with
nothing run. Considered: one python file with a shebang (rejected: with python3 missing, `env`
answers 127, which reads as the command's own code). The launcher also asks the program one
question before it hands a command over, and goes on only at the program's own answer: a
`python3` that starts and is not Python (a version manager's shim) would otherwise hand back its
own exit code, and its 0 would read as a pass with nothing run. The answer comes with the code
125, so the question typed as the words of a run is no pass either. Considered: the launcher
staying as the parent and checking a proof afterwards (rejected: bash would then stand between
the caller's signal and the runner, and bash cannot hold the pin to pass a signal on). The
question costs one more start of python3 in every run.

**What is left in the group is read with no `ps`.** `ps` is setuid, and macOS refuses to start a
setuid program in a sandbox, so a runner reading it could not run under the no network wrapper,
where a suite that names a Slack endpoint has to run. On macOS signal 0 to the group answers it.
Measured on 2026-11-27 on the personal MacBook (macOS 26.6.2, python 3.14.4), each with the probe's
own children, one run: a group holding only its ended, uncollected leader answered EPERM, the same
group with one more member answered success, and 15 ms after that member ended it answered EPERM. On
Linux signal 0 succeeds for a group whose only member is its ended leader (read from the kernel's
documented behaviour, not measured here), so there the members come from `/proc`. Both readers are
asked about the runner's own group before anything starts, where the answer is known, and a system
where that fails runs nothing: a reader that cannot see would report every leftover as none (L1).

**A command that leaves a process running fails, with 123.** The diagnosis on the issue asked
whether to fail the run or to stop the process and keep the command's code, and recommended failing:
a suite that passes and leaves a process behind is the fault of 2026-11-24. It is Dan's to reverse.
What is left gets one second to end by itself first. Without that, `exec > >(tee log)` would fail
by a race, since a shell does not wait for a process substitution, and `tee` would be ended before
it had written what it was piped. The one second, the two from TERM to KILL and the ten the group is
watched after KILL are settings, not measurements.

**The command starts only once the runner is ready, and a fault inside the runner ends the group.**
The child waits on a pipe before it becomes the command, and is let go after the runner is watching
it and has recorded its group. A runner that dies first closes the pipe and the child ends. A fault
after that sends the group KILL while the child still pins it. Every signal that would end the
runner and that it carries is carried over to the group first (TERM, INT, HUP, QUIT, USR1, USR2,
ALRM, VTALRM, PROF, XCPU, and on Linux IO, PWR, STKFLT and the real time signals python can set,
from its SIGRTMIN up, which is 34 with glibc), and the runner then ends by that signal, so a shell
loop around it stops at Ctrl C once the handlers are in (README names the spans before that, and
the launcher's). TSTP is caught and not acted on, and TTIN and TTOU are ignored while a command
runs, because a stopped runner keeps no limit. Ignored and not caught: a write that raised a caught
TTOU fails and is tried again for ever. They are set after the command's process exists, so the
command starts with both as its caller had them. So the paths that run the command with nobody
keeping its limit are these. Nothing in the same process can answer the first three: the runner
ended by KILL; the runner stopped by STOP, for as long as it is stopped; and a real fault in the
runner's own process, since a python handler cannot return from one, which is why the signals a
fault raises (ABRT, BUS, FPE, ILL, SEGV, SYS, TRAP, and EMT on macOS) stay at their default. The
fourth is left by choice: the same signals sent from outside, of which ABRT, TRAP, SYS and EMT
could be carried over and are not. On Linux signals 32 and 33 belong to the C library, and python
cannot set them. Considered: a watchdog inside the group that signals its own
group with `kill 0`, as `tools/load-window.sh` does, which would outlive the runner (rejected: it
is a second process in every run, and it cannot tell a command that ended from one that was
stopped). Considered for TSTP: stopping the group and then the runner, and letting both go on
together (rejected: it makes the runner a job control shell, and it leaves open whether time spent
stopped counts toward the limit, which is Dan's to say).

**The terminal is handed to nobody.** A command in a group of its own is in a background group of
the caller's terminal, and one that reads or sets the terminal is suspended by the system until the
limit (reproduced by the review with `cat` on a terminal of the probe's own making, 2026-11-27).
The runner is for agents and gates, which have no terminal, so it says so (the usage, the README)
and what it says with 124 tells when the command was suspended and not running. It names the
terminal as the likely cause only: the runner's look shows that the command was suspended, never
why, and a command that stopped itself gets the same words. Considered: giving the
terminal's foreground to the command's group and taking it back (rejected: taking it back safely
means handling the signals a background writer gets, and Ctrl Z would then stop the command and
leave the runner to notice, which is the job control shell again).

**The runner takes its own group record away.** A record left for every run ties its number to
the session for as long as the marker folder lives, and process ids came round again within minutes
(one sample on 2026-11-27). The file is removed when the group is known to hold nothing and just
before the collect: the uncollected command still pins the number the file is named for, so no
shell and no other runner can have made a file of that name. It stays when the runner could not
end the group, after a fault, and when the runner was ended outright, which are the cases the
record is for. What is lost: a member this user may not signal reads as nothing, so its record
goes too.

**The limit stays out of the no network wrapper.** The issue asked whether the wrapper should carry
the limit. The wrapper takes no option and reads no setting, so that nothing on a command line can
weaken it, and a limit would be its first option. The two compose: the wrapper first, the runner
after it, which the suite runs.

**Not built here.** No gate reads through the runner to the command behind it. That lets commands run
that the Slack drafts gate, the payload write gate and the area check refuse today, so it needs Dan's
sign off, and it should recognise the runner by its installed path, as the no network wrapper is
recognised, so that a home made copy stays refused. `bounded_run`'s eight callers and the three
private copies are not moved onto the runner either.

## A fresh worktree's first edit waits for an up to date base (#2517)

`hooks/fresh-worktree-base-gate.sh` refuses a file edit in a worktree that has no commits of its own
while it is behind the remote's main branch. The choices, and what each rules out:

- **Refuse until updated, not warn once.** A warning read and passed is exactly how the 2026-09-14
  merge went out without its rebase, and the remedy is one local command, so the refusal costs one
  round trip. Recorded as a decision taken without Dan, on the pull request.
- **The gate fetches before judging.** Worktrees share refs, so the local `origin/main` is whatever
  the last fetch in ANY worktree left, and a check against it says "current" on stale data (L345).
- **Once per worktree per session, then cached, and only a pass is cached.** One fetch per worktree
  rather than one per edit; a refused worktree is judged again so the edit after the update goes
  ahead. The record is a file per session and worktree in `TMPDIR`, the same keying as
  `project-list-nudge.sh` and `payload-revert-warning.sh` (a hash of the session id).
- **It stands down for good once the worktree has its own commits.** Main moving after that is a
  rebase question for the merge step (#766), and that check is read on the local ref, needing no
  fetch, since a fetch only adds to main.
- **A failed fetch neither passes in silence nor blocks for good.** It says it could not check, once,
  and tries again once its retry window has passed (a setting, `FRESH_WORKTREE_RETRY_MINUTES`, not a
  measurement), because a session that cannot reach GitHub must still be able to
  work. The one exception refuses: when even the unrefreshed local ref shows the worktree behind, it
  is behind at least that far, and `git merge --ff-only origin/main` needs no network.
- **A fetch that was never run is refused, not treated as a failed one (#2634).** With
  `lib/bounded-run.sh` missing the gate's stand in runs nothing, and with the `lib/whole-number.sh`
  it reads its bound with missing the library runs nothing; both answer 125. The gate took that
  down the failed fetch path, so a worktree it refuses with the library in place was let through
  with a notice said once and then in silence for the retry window. The reason a failed fetch
  passes does not hold here: nothing on the network is wrong, waiting does not clear it, and
  `claude-sync pull` does. It went unseen because `test-gates-fail-closed.sh` left out every
  library loaded with a stand in function as optional. That suite now counts such a library as
  needed unless it names the stand in as examined, and runs each gate with each examined one gone.
- **The fetch is bounded at 10 seconds inside a 30 second registration timeout.** The gate is
  registered with onFailure block (#1899), so a gate Claude Code kills is a refused edit; the bound
  makes the gate settle itself long before that. Eight fetches with nothing new took 0.18 to 0.33
  seconds on 2026-11-10 on the personal MacBook at a load average of 16 to 19 over one minute.
- **Primary checkouts are out of scope, as the issue set.** A worktree is cut from whatever main the
  shared refs held at that moment; a primary checkout holds Dan's own branch and state, which an
  edit refusal there would get in the way of.

## The mirrored trees go through one rsync per step (#2614)

Every step that compares or copies the trees in `MIRROR_DIRS` (the send side dry run in
`past_release_paths`, the copy into the payload, the receive side dry runs in
`deleted_leftovers_here` and `locally_ahead_paths`, and the apply) used to start one rsync per tree.
A local rsync costs about 35 ms however little it moves, nearly all of it the tool starting and
waiting on its own second process, and one call naming several trees costs the same as one naming
one (measured 2026-11-10 on rsync 3.4.1 and on the openrsync macOS ships). On these small trees that
fixed cost was most of the price: a sync started 16 rsync runs, about a third of its time.
`mirror_rsync_go` now names every tree in one call. The choices:

- **Each tree is named without its trailing slash**, so it lands under its own name inside the
  destination root. `--delete` then reaches only inside the trees named, so nothing else in
  `~/.claude` or the payload is touched, and the root's own mode and time are left alone.
- **Excludes are rewritten, never shared blindly.** One anchored to a tree's top (`/held.sh`)
  becomes `/hooks/held.sh`; an anchored exclude in `COMMON_EXCLUDES` is written once per tree, as each
  per tree call applied it to its own top. Unanchored ones match at any depth either way and pass
  through. An unanchored exclude handed for ONE tree is refused, since it would reach every tree.
- **A linked tree runs alone, as before.** Without the trailing slash rsync copies a symbolic link
  itself, and onto a linked destination it would replace the link with a folder, so a tree that is a
  link at either end, or whose source is not a folder named after it, keeps its own call.
- **The judging order is kept.** The copy and the apply still work out each tree's excludes in the
  order they always did, and run the combined call once the last (skills, since #2661) is judged; the
  mods placeholder and each tree's applied records follow it in tree order. Nothing a tree's
  judgement reads is written by another tree's copy.
- **skills kept its own rsync at first, and joined in #2661** (below). Its excludes include
  unanchored plugin names, which become `/skills/NAME` plus `/skills/**/NAME`, and its turn runs the
  unloadable skill checks with side effects of their own.
- **A failure still fails the step.** A failing combined call has already written whatever it could
  for every tree, where the per tree calls stopped at the first failing tree; the step then fails as
  it did, and the apply records what was written before it does.

`tests/test-mirror-rsync.sh` holds the equivalence, for every flag set the callers use and every rsync
on the machine: one combined call leaves the destination exactly as one call per tree did and
itemizes the same lines per tree. The one line it does not reproduce is the `created directory`
line a per tree dry run prints for a destination tree that does not exist yet, which only
`past_release_paths` meets and nothing reads. It also counts the rsync calls of a real sync, so a
caller that goes back to one call per tree fails it.

## The expanded copy is built once per apply, and skills joins the one rsync (#2661)

`apply_source_dir` hands the apply each payload tree as it should land on this Mac: the payload
itself, or, when a file in it carries the home path placeholder, a scratch copy with this Mac's home
put back. An apply asks for it once per step for each tree (the deletion dry run, the locally ahead
dry run, the apply) and once per mod folder on this Mac, and every ask rebuilt the answer. Measured
2026-11-10 on this repository's own payload (hooks and skills carry the placeholder, about 450 and 310 files) one
apply copied each of them three times, at about 0.35 s a copy, and read the whole mods tree 26
times looking for the placeholder, at about 0.08 s a read. The choices:

- **The answer is remembered for the rest of that apply, on disk.** Every caller reads the function
  through a command substitution, whose variables die with it, so the answer is a file beside the
  copy (`<tree>.answer`: plain or expanded, the source, and which apply it belongs to). The apply
  sets `APPLY_SOURCE_GEN`, so a second apply in one run starts afresh, and the whole folder is
  removed on exit as before.
- **It is believed only while the source is unchanged by CHANGE time.** `<tree>.stamp` is made
  before the source is read, and a remembered answer stands only while `find -newercc` finds nothing
  under the source newer than it. Not modification time: rsync -a and git set a file's (and with
  rsync, its folder's) modification time back, but any write, deletion, rename or mode change moves
  the change time forward. An edit landing while the copy is being made is newer than the stamp, so
  the next ask rebuilds. The check costs one `find` (about 0.015 s on these trees) where the plain
  case used to cost a full read for the placeholder.
- **The mods lookup is asked once per apply**, not once per mod folder, since nothing in that loop
  writes the payload.
- **skills joins the combined rsync in every step that ran it alone** (the send side dry run, the
  copy into the payload, both receive side dry runs and the apply). Its bare names (plugin skills,
  `.trash`) become `/NAME` plus `/**/NAME` through `mirror_rsync_add_any_depth`, which match at every
  depth of skills and nowhere else on both rsyncs a Mac can have; an unanchored pattern holding a
  slash is still refused. In the apply and the copy, skills' checks (which prune empty entries from
  the payload and report) now run before the one rsync rather than after the other trees were
  written; they read only skills folders.

`tests/test-apply-source-cache.sh` holds the reuse, every way the source can change (four mutants
seen to fail it: no change check, a modification time check, a stamp made after the build, no
apply key), and a real pull and sync building each copy once. `tests/test-mirror-rsync.sh` holds
skills' excludes to the per tree call on every rsync. Measured before and after in the pull request.

## A hook suite that could not finish is owed a second run (#3195)

A pull's hook suite stopped at `SYNC_HOOK_TESTS_TIMEOUT` used to be reported once, notified at once,
and then forgotten: on 2026-11-17 a pull on the work MacBook landed a hook at 19:13 ET, the suite was
stopped at 1800 seconds with the load average between 36 and 86 on 18 cores, and nothing ran it
again once the Mac was quiet. The choices:

- **The record is the existing `.hook-tests`, with fields added, written by claude-sync.** The step
  that timed out is the runner; the record is written by the verdict after the runner is stopped,
  so it does not depend on the thing that failed (L561), and it is a file in the clone, which a
  restart does not clear. `owed_since` and `stopped` are carried from the record being replaced
  while that one was owed too, which is what lets a second stopped run be told from a first.
- **The rerun belongs to every receive except the change watcher.** Considered: the watcher, the
  timer, the next pull. The watcher fires on every local change and would sit out a whole suite run
  on each one, the reason #2758 kept it from settling a `slotwait`. A dedicated agent would be a
  third launchd job for a rare event. The timer is the one receive on a schedule, and a pull, typed
  or by the timer, already runs the verdict outside the lock, so the rerun is the verdict asked for
  by the record rather than by a landed hook: no new path, and no lock held for a suite run.
- **It waits for a quiet Mac, judged by `lib/load-average.sh`.** Busy is a one minute load average
  above the core count, the predicate every other load judgement here uses (L370). Only an
  `incomplete` record waits on it: a `slotwait` ran nothing, and the runner's own slot queue is its
  gate.
- **It takes a claim, not the sync lock.** Two receives can both find the record owed once the lock
  is released. `.hook-tests-rerun` is `lib/pid-lock.sh`'s lock, taken with no wait, holding the pid
  of the claude-sync that took it; a second receive names that pid and runs nothing. A claim whose
  pid is gone, or alive but no longer a claude-sync (reused after a restart), is taken over through
  the lib's break lock. A claim whose holder could not be read (`ps` failed, is missing or said
  nothing about a running process, or the shell may not signal it and `ps` could not say what it
  is) is neither: it is left alone and the receive runs nothing and says so, since taking it would
  run a second suite beside the first. It is taken over only when the reading before the takeover
  and the one under the break lock both settle that no claude-sync holds it (#3584, #3601, in "One
  watcher, and a leftover loop stops itself"). Every write to the record is made under
  `.hook-tests-rerun-record.lock`, and an amendment (a deferral, a give up) is made only while the
  record's `at` is still the one read. The claim alone used to be enough, until a receive that
  could not read the claim could give the record up (below) while the claim's holder wrote its
  verdict. That lock is held for the moment a write takes and only claude-sync runs take it, so its
  holder is read as the claim's is. One that has gone, or is a running process that is something
  else (the number of a run that died holding it, given out again), is taken over under the break
  lock. One that is a running claude-sync, or could not be read, keeps it. An empty lock file is no
  run's: the lock is made by hard linking a file that already holds its taker's number, so no run
  is ever between making it and writing into it, and an empty one is what a crash that lost the
  file's contents leaves. It is taken over under the break lock, its size asked of the file system
  and never read, and its kind and size asked in one look (`find -maxdepth 0 -type f -size 0c`):
  asked as two, a lock let go between them read as empty, and the lock the next run took was the
  one removed. A lock holding something that is no number was not written by a run either, but
  by whom is not known, so it is kept and said, with the command that removes it. A give up is notified
  only once it is on the record, so a lock that stays held cannot turn one give up into a
  notification on every receive. The receive then says the give up could not be recorded, what
  holds the lock and the step that frees it (remove it once `ps -ww -o command= -p` prints a
  command line that names no claude-sync; an error or an empty answer leaves the lock where it
  is), and `status` says the same on an owed record's line when that lock is older than a write
  waits for it (of a record that is not owed it says nothing about the lock). One notification
  sends the reader to `status`. It is one per stuck lock, not per record: a later record owed
  behind the same held lock is said in the receive and in `status` and notifies nobody again. It
  is kept to one by a mark made with `mkdir` (`.hook-tests-rerun-record.lock.told`), which the
  next take of the lock removes, and so does the holder letting the lock go, so a mark left by a
  receive that waited out a slow writer cannot silence the next lock that sticks. The notification
  says what one wait measured, that the lock was not free for as long as that run waited, since a
  writer that is only slow reads the same as a lock nothing will free.
- **A claim that stays unread still reaches the give up** (#3601). The give up below was decided
  under the claim, so a claim whose holder could not be read never reached it: skipped and said on
  every receive, nobody told. Dan decided on 2026-12-01 ("Same give up as today's") that it gives up
  as an aged record does: `gave_up` with `gave_up_why=unread`, one notification, nothing runs it
  again by itself, and `claude-sync recheck` is the step. The claim is never taken from a process
  that could not be read. Decided without the claim, it is decided under the record's lock on the
  record read again under it, so a second receive there at the same moment finds the record given
  up on, and a record the holder settled meanwhile is no longer owed or no longer has the `at`
  read. Either way nothing is set, nobody is told, and that receive prints no clause about the
  suite, since the run that wrote the record says what it found. The verdict writer waits for that lock but writes anyway past its wait, since
  a verdict is never dropped and the give up holds the lock only for the write.
- **It ends in one notification.** Nothing is notified for the first stopped run. A second stopped
  run, or a record still owed after `SYNC_HOOK_RERUN_GIVE_UP` (two days, a product choice, so the
  daily timer has had at least one try), notifies once and stamps `gave_up`, which makes the record
  owed to nobody. Without that, a Mac whose suite never finishes would either loop silently or
  notify every cycle (L36). The second stopped run's `gave_up` is written with its verdict, in the
  one write, and notified only when that write landed. It was an amendment made afterwards under
  the record's lock, and a lock that stayed held then left the run owed, so every receive ran the
  whole suite again (#3601). The verdict is written past that lock's wait, so the give up is too.
  The other two give ups stay amendments under the lock, and neither of them runs the suite. `owed_since` and `stopped` are carried only by a rerun, and `gave_up`
  is never carried: a rerun never starts from a record given up on, so a chain notifies once. A run
  started because a hook landed, or by `claude-sync recheck`, checks config the chain never saw and
  starts a chain of its own, so a give up from an earlier chain cannot leave the new hooks owed to
  nobody, a `slotwait` included. Any run that passes replaces the record.
- **The pull still exits 0.** An unverified pull is now recorded, said on its closing line and in
  status, rerun, and notified when there is something to look into. A nonzero exit would make the
  scheduled job report a busy hour that clears by itself.

The lever not pulled (L308): starting the rerun the moment the load falls, rather than at the next
receive. The receive timer is daily by default, so a record can wait up to a day for its rerun on a
Mac nobody pulls on by hand. A watcher on the load would be a new long running process for a rare
event, and the give up bound is sized to the timer instead.

`tests/test-hook-suite-rerun.sh` holds it against a fixture home, with the deadline judged on a
clock the suite moves and the load set through the shared reader's seams: the first stopped run
owed and not notified, a busy Mac deferring, the watcher leaving it, a held claim respected and a
dead one taken over, a second stopped run notifying once and then never running again, a rerun
passing and one failing, and a record past the bound given up on.

## The receive's suite keeps what each suite said, and its deadline starts at the slot (#4432)

On the personal MacBook the receive's suite was stopped at its 1800 second limit on every run from
2026-11-09 to 2026-12-04, with one pass near 2026-11-21, and the record it left held 50 lines of the
runner's own source. Measured from 123 saved full runs on that Mac: the 288 installed suites sum to
4,037 to 9,234 seconds a run, and wall is about that sum over its four lanes (the 2026-11-22 run
predicted 2,262 seconds and took 2,317), so the suite outruns 1800 seconds on its own, and the wait
for the full suite slot, up to 900 seconds, was counted inside the same 1800. The choices:

- **The runner keeps each suite's result as the suite ends, in a folder the pull names**
  (`HOOK_TESTS_RESULTS`, `.hook-tests-suites/` in the clone). Considered: claude-sync parsing the
  runner's progress lines, and the runner writing a summary on TERM. The progress lines give a
  cumulative time and an exit status, never a suite's own seconds or output, and a TERM handler
  does not run for a lane killed outright. The suite's own wrapper already writes its output,
  seconds and exit status into the work folder, so it copies them out the same way, exit status
  last, which is what marks a result finished. The folder is emptied only once the slot is held,
  so a run queued behind another never empties the results of the run ahead, and the variable is
  taken out of the environment at once, so a suite starting a runner over a fixture cannot write
  there.
- **`.hook-tests` lists every suite from those results, before any of the runner's output.** The
  per suite lines come from files, so nothing the runner prints can push one out. A stopped run's
  tail keeps only the runner's own lines: bash quotes a killed lane's whole source in its notice,
  and that was the source in the record.
- **The deadline starts when the runner holds the slot, which it says by writing a file the pull
  names** (`HOOK_TESTS_BEGUN_FILE`). Considered: reading the runner's "took this Mac's full suite
  slot" line, and a longer deadline. The line is printed only after a wait and is a sentence, a
  file is a fact; a longer deadline still spends the wait out of the suite's time. The slot wait
  keeps its own bound (half the deadline, the runner refuses there), and until the file appears
  the deadline counts from the start, so a runner that never writes it is bounded as before. The
  cost: one pull may hold the slot for the wait and the whole deadline. It holds no lock: the
  verdict runs after `report_when_lock_released`.

The lever not pulled here (L308): running fewer suites, or more lanes. Either would let a receive
finish inside its deadline without verifying everything or by competing
harder with whatever else is running; phase 2 of #4432 makes a stopped receive resume instead.

## The watcher receives on a timer, and unverified config reaches the session (#3396)

On 2026-11-21 on the personal MacBook two merges with green checks (#3381 at 7:54 AM ET, #3382 at
8:11 AM ET) sat uninstalled: the watcher wakes only on a change fswatch reports here, its last tick
was 7:29 AM ET, and the receive timer runs once a day. A pull typed at about 8:22 AM ET installed
both, and its hook suite was then stopped at 1800 seconds, which was said only in that pull's own
output. These choices were made by the session that built it, not by Dan, and are his to change.

- **The watcher wakes on a timer, rather than the receive timer running more often.** Two facts in
  the code decided it. The receive timer runs `claude-sync sync` without `SYNC_IN_WATCH`, and
  `ci_gate_blocks_pull` lets every such run through, so the timer is NOT CI gated: run every ten
  minutes it would install commits nobody has tested. And its interval is a launch agent, a copy
  each Mac rewrites only by running `install-autosync` (L423), while a change to the watcher reaches
  each Mac through the `launchctl kickstart` the pull carrying it already does. The watcher's tick is
  already the one locked, gated receive, so the timer wake adds a question in front of it and no new
  process: the loop's `read` takes a timeout. macOS's /bin/bash 3.2 returns 1 from `read -t` both on
  a timeout and at end of input (measured 2026-11-22), so the loop tells them apart by how long the
  read took; a misread costs one look at the shared repo.
- **One question when nothing is new.** `git ls-remote` of the branch reads refs and writes nothing
  in the clone, so it takes no lock and two watchers asking at once cannot collide. It runs inside
  the watcher's only loop, so it goes through `run_bounded` with `SYNC_WATCH_ASK_TIMEOUT` (60
  seconds, a setting): a stalled connection would otherwise stop every later send with nothing
  logged. Only when main
  holds a commit the clone lacks does a GitHub verdict get read, and only for a head a tick has
  already been handed: a new head goes straight to the tick, which fetches it and asks the gate, and
  a head the tick left is asked about until it, or a commit below it, passes. Those are the gate's
  own `remote_ci_state` and `newest_tested_ancestor`, so the wake and the gate cannot disagree about
  what counts as tested (L370). A failed or cancelled head is not ticked again, as the gate would
  take nothing in. Measured 2026-11-22: 0.22 to 0.33 seconds per `ls-remote` (five samples), 0.43 for
  a verdict read, 0.01 for the hash of claude-sync it compares first.
- **A held lock or a hold skips the wake.** A run holding the sync lock or a pull waiting its turn
  (`.sync-lock.next`) is left alone (the waits below are settings in the code, not measurements),
  so a wake never waits ninety seconds behind a merge or a long
  send and logs a failure for it. The next wake asks again. So is a wake inside the hold off a
  refused catch up gets (`SYNC_RECONCILE_RETRY`, 300 seconds): the send would refuse it again and
  count one more skipped send. At the ten minute default the hold off has always ended by the next
  wake; a shorter `SYNC_WATCH_POLL` meets it, which is how the suite found it.
- **Ten minutes.** A product choice, not a measurement, and the same order as the CI run a merge
  waits on anyway; it is `SYNC_WATCH_POLL`, and 0 switches the timer off. Worst case, while the Mac
  is awake, from a commit passing its tests to its install: ten minutes plus the tick, or twenty when
  the first wake found the lock held. 144 `ls-remote` calls a day on a level day.
- **Silence on a wake that finds nothing, and a record.** `.watch-idle` holds what the last wake
  found, which status reads; a line in the log every ten minutes saying nothing happened would bury
  the lines that matter. A wake that ticks logs why.
- **A clone on no branch is ticked, not skipped (#5043).** A clone on no branch takes nothing in,
  and recovery of an unfinished rebase runs only under the lock, so a wake that only recorded the
  state would leave a Mac with nothing edited stuck there. Mid rebase, the wake runs the tick
  and the lock's own recovery concludes or refuses it; with no rebase it only says so, because a run
  that commits on no branch leaves that commit behind, and the line names the branch to go back to.
  A conflict, or no rebase, is said once for each commit the clone sits on in that state, so a clone
  only a person can mend is not reported every ten minutes; a rebase with nothing outstanding is
  ticked on every wake, since a tick that met the lock held has to try again. Two exceptions make
  that rule hold. A conclusion that was tried and failed (a rebase folder git cannot continue, such
  as one a git killed mid start leaves) writes the commit it failed on to `.rebase-unconcluded`, and
  a wake on that commit treats it as a conflict: failed once, notified once, then left for a person,
  where retrying would notify every ten minutes. And a rebase that ran a step a plain rebase never
  writes (an edit, a break, an exec, a reword, a squash) is never concluded by a wake, however little
  is left in it, since a person paused at its last stop is mid work, and a timer finishing it takes
  the decision from them. It is told by the steps in `rebase-merge/done`, not by
  `rebase-merge/interactive`, which git writes for every rebase on its merge backend, a plain one
  included (measured, git 2.51); a person's rebase of picks alone reads as a plain one. And a
  receive that exits zero is checked for having ended on its branch, since that exit was the only
  thing standing between a half finished rebase and an apply that called it a receive; one that did
  not says which edits it had already set aside, and where.
- **Status reads "tested" through the gate.** After its own fetch, status asks the verdict of main's
  head and, unless it passed, walks below it as the gate does, and says how far behind the newest
  tested commit the clone is and since the first of those commits landed on main. It says nothing
  when the clone is level or behind only commits still being tested, and says the verdicts could not
  be read rather than nothing when gh cannot answer.
- **Unverified config is a stuck record, from the record that exists.** `.hook-tests` already said
  `incomplete` and `slotwait` (#3195, #2758), and status already said nothing that landed was
  verified. What was missing was the session: the per prompt notice reads `claude-sync stuck`, so
  stuck reports an `unverified` record keyed on `owed_since`. It is said at once, because the session
  is already running on the hooks that landed, and its end is said only when nothing unverified is
  reported at all, so a new chain is a new notice rather than a false all clear. Status skips that
  record and keeps its hook suite line, so the fact is said once there.

The levers not pulled, both Dan's to decide: the 1800 second `SYNC_HOOK_TESTS_TIMEOUT` (a setting
in the code, not measured), and the size of the suite a pull runs.

`tests/test-watch-timer.sh` holds the watcher and status halves against a bare repo on disk and a gh
stand in answering per commit, with a one second timer and every run ending on the record it waits
for; `tests/test-hook-suite-rerun.sh` and `hooks/test-sync-stuck-notice.sh` hold the unverified
record and its notice.

## A send that fails the home path check is held whole (#3465)

On 2026-11-22 at 3:44 PM ET a send from one Mac pushed 126 scratch files that a measuring session
had written into folders named `run` under that Mac's config. 100 of them named its home folder, so
`hooks/check-home-paths.sh` failed in main's own run, and in every pull request brought up to date
with main, until 4:22 PM ET. Nothing had stopped the push: the check ran only on GitHub, after it.
These choices were made by the session that built the fix, not by Dan, and are his to change.

- **A third scan in the existing chain.** `scan_home_paths` runs at the end of
  `stage_local_to_payload`, after `scan_secrets` and `scan_work_names`, with their contract: the
  refusal is written to `.send-refused` (causes `home-paths` and `home-paths-unjudged`), then the
  send dies, or on a sync hands back so receiving still works (#947). Every send route passes
  through that function. Ruled out: checking the live config before staging, because the payload
  after the placeholder is written is what main's run reads.
- **One implementation of the rule (L370).** The send runs the check itself, handed a list through
  a new `--files0-from` option that reads a listed file exactly when its tree walk would. An empty
  or unreadable list, or a listed file that is missing, exits 2, never a pass. The send unsets
  `CLAUDE_HOME_PATH_ROOTS`, the check's seam for its own suite, so it judges by the default roots
  as main's run does.
- **Only the files the send carries.** Payload paths that differ from the clone's last commit, new
  ones included, plus payload paths changed by commits the upstream lacks (with no upstream set,
  commits no remote branch holds); without git, the whole payload. A failing file main already
  holds is not this send's to answer for, so it never holds an unrelated send, and a send that
  removes it goes through. The names travel NUL separated (`-z`, `find -print0`) into the list,
  because without `-z` git C quotes a name holding a double quote, a backslash or a control
  character whatever `core.quotePath` says, and a reader by lines dropped exactly those files (found
  in review of #3483, reproduced by the suite before the fix).
- **The whole send is held.** A send is one commit, and the other Mac mirrors what the payload
  holds: a hook without the file it reads, or half a change, would arrive with nothing to say which
  half. Ruled out: holding only the failing files and sending the rest. It is the alternative most
  worth Dan's look, since it would keep unrelated edits moving while scratch sits in the config.
- **No override.** A missing check, or one that could not run, refuses as `home-paths-unjudged`.
  The check's own `claude-sync-allow-home-path` marker, visible on the line it excuses, is the only
  exception, and it is the check's, not the send's.
- **Not a hot loop.** The watcher sends on every burst of edits, and a session writing scratch
  makes one every few seconds. A standing hold is said in full once, then in one short line with
  no desktop notice, until its files change, it clears or a day passes, through the
  `.send-holds-told` store the send gate already keeps (#3179). A hold because the check could not
  judge is said the same way, keyed on its reason. Every refusal is still counted. A session that
  keeps adding NEW files changes the held set on each tick, so each tick says the hold in full
  again, since what it names is new. It is still one hold, so since #3499 the desktop notice is
  posted once and again only a day after the last: the record's fifth field keeps when a notice
  was last posted, apart from the first field, which moves on every change, so a hold that never
  stops changing is still posted once a day (L523). A sync the watcher reaches the hold through
  posts no notice of its own for a hold already said (`SEND_REFUSED_QUIET`). Before #3499 each
  tick of a growing hold posted a notice, which the first design had left to be said.
- **What already went up is not read again (#3499).** After a send on top of a shared head still
  being tested (#1398) this clone's commits sit beside the shared repo's copy of them until that
  head is taken in, and listed from the upstream their files read as unsent on every send. The
  list now starts where that send's record says this clone's unsent work starts, as
  `unsent_commit_range` does. Every commit after that point and every uncommitted file is read as
  before, and the suite holds both halves: the file already sent no longer holds a send, and a
  commit not yet sent, and a file only staged, still do.
- **What the staging leaves out is judged at the push (the review of #3518).** Leaving those
  commits out is sound only while nothing puts them back on the shared branch, and the hold runs in
  the staging, before the fetch. The review drove one state where something did: the other Mac
  deletes a file those commits added, the clone holds an uncommitted edit, so
  `adopt_sent_over_untested` returns without moving the commits onto what they became, the pull
  replays them over the deletion, and the push sent the file back with exit 0. Three more were then
  found and driven the same way: a send on top of a head still being tested, built from the merge
  base because the fetch showed the record no longer holds; a merge made by hand; and a push onto a
  shared branch moved back to before the send. Rejected: using the record only when the adopt step
  will run and succeed. Whether it will is decided after the fetch (the gate's verdict, a rebase
  that may fail, a record that stops holding), so the staging cannot know, and each state above is
  a different route to the same result, so guarding routes one at a time leaves the next one open
  (L247). Chosen: the state itself is judged. A staging that left commits out sets
  `HOME_PATH_SKIPPED_SENT`, and the push of the branch in that run first hands the check every
  payload file that differs between the shared branch as this clone last saw it and the commit
  about to be put there (`home_paths_at_push`). Commits replayed over a shared repo that still
  holds their files differ in nothing and are not read, which is what keeps the fault fixed for a
  clone that is not clean. A staging that left nothing out has read every unsent file, as before
  #3499. Still judged from the working copy of each file, as the staging does, never from the
  commit's own blob.
- **One push of the branch, pinned to the commit it was judged against (the second review of
  #3518).** The check at the push judged "this push onto the branch as this clone last saw it",
  and no push told git where the branch had to be standing, so what landed was the push onto
  wherever the branch stood by then. The review moved the shared branch back between a sync's
  fetch and its push, with a stand in for git on PATH, and the push put back the file the branch
  had lost, exit 0. A push or a send typed before the next fetch did the same with no race, and
  always had. So the five places that sent the branch (a sync, a send, a typed push, the send on
  top of a head still being tested, the publish of merged rule files) now call one function,
  `push_shared_branch`, which makes one kind of push: one commit by its id, onto one branch, with
  `--force-with-lease=refs/heads/<branch>:<the commit judged against>`. git refuses it when the
  shared branch is anywhere else, forward or back, and the shared repo refuses an update whose
  old value is not the one it holds, so nothing is left between the judging and the landing.
  Measured before choosing it (git 2.51.1, no `+` and no `--force`): a lease that matches lets a
  push REPLACE the branch with a commit that does not hold it, where the same push with no lease
  is refused. A lease is therefore only given to a push that cannot need it: the function tries a
  push only when the commit to send descends from the commit the lease names, checked on the two
  ids the push is then made with, and otherwise does not push at all (the caller says "was not
  tried" and names a sync). The suite holds that with a clone that has fetched a newer shared
  head and not taken it in, which is the one state where a lease alone overwrites. Rejected:
  comparing `git ls-remote` just before the push, which narrows the window and leaves it open,
  and costs a second round trip on every send. What a refused push says: a typed push fetches
  and tells apart a branch that holds commits this clone lacks, one that was moved somewhere that
  holds none, and a refusal of git's own; a sync says the push lands only where the fetch found
  the branch and quotes git; a send goes to its reconcile, as a refused push always did. The same
  move back had a second way in. A staging reads what this clone holds past the commit it last
  saw the shared branch at, so a run that fetches and then sends onto a branch moved back from
  there would put back files no staging read. An ordinary pull does not (git replays only what
  was never in the shared branch), but the send on top of a head still being tested builds what
  it sends from the merge base and did, on main too. So the staging records the commit it
  measured from (`HOME_PATH_STAGED_FROM`), and a push onto a commit that does not hold it is read
  at the push like one whose staging left files out. The suite reads the tool's code lines for a
  push or a send-pack of the branch written anywhere outside the one function, however git is
  spelled in front of it, and is itself put to the spellings the scan before it passed. It cannot
  see a push run through eval or made by another program.
- **A hold found at the push is one hold to the watcher (the second review of #3518).** The
  staging of a send that left files to the push passes, and a staging that passes ended the
  record of the notice already posted, so each watcher send held at the push posted another:
  three sends, three notices. A staging that left files to the push now ends nothing
  (`home_path_scan_passed`); the push says whether the hold is over. That also keeps the check's
  kept output in place between one refusal and the next, and stops a send with nothing new to
  commit, which never reaches a push, from ending a hold that still stands.
- **A name holding a line break is held for the true cause (#3499).** The check prints such a name
  across two lines, so reading its output a line at a time found no file and the send was held as
  a check that could not judge. The send asks the check about each such name alone and names it on
  one line with the break written as `\n`. `check-home-paths.sh` itself is unchanged.
- **A missing check names its true cause.** On every Mac the tool runs from the clone it sends from,
  so the check is the copy staged from this Mac's config, and its absence means this send would
  remove it. Only a copy of the tool run elsewhere is told it is outside its checkout (L11).
- **Output to a file.** The incident's lines were 1.6 MB each, 11.5 MB in all (measured
  2026-11-22), so the check's output never passes through a shell variable, and the kept copy in
  `.send-suite-output/home-path-check.log` cuts each line to 500 characters.
- **The other three listings read names NUL separated too (#3499).** `scan_work_names`, the secret
  scan's list of files outside the payload, and `uncommitted_paths` with its two readers (the set
  aside after a refused sync, and the pull that sets aside what stands in its way) listed names
  without `-z`, so a name git quotes named no file: it was sent unscanned by the first two, and by
  the third reported as a deletion and left behind, or taken for a file outside the payload.
- **A staged copy whose name holds a line break is left in the clone, and said (#3499, #3540).**
  Chosen by the session that built it, and Dan's to change. In the suite on 2026-11-23, with such a
  copy set aside, the apply removed the file from the config. The lasting fix is #3540, below: the
  sync no longer carries such a name, so the send never stages one and the apply never touches
  this Mac's copy. A staged copy can then only be one an older version left, and it stays left:
  set aside, it was measured on 2026-11-25 to keep this Mac's file, but where it held lines this
  Mac's copy lacks it becomes a conflict copy whose name holds the same character, and the reports
  of conflict copies read their lists one name to a line. The cost: a receive over the same file
  is refused by git, and since no receive changes such a copy any more and a send only commits it as it stands, renaming this
  Mac's file no longer clears it, so the refusal says to move the copy out of the clone.
- **A name holding a control character is not carried, both ways (#3540).** The apply's steps pass
  lists of files one name to a line: rsync's itemized lines (`locally_ahead_paths`,
  `deleted_leftovers_here`, `past_release_paths`, the mirror's record of what it applied), git's
  name lists (`unapplied_paths`), here documents and the applied log. rsync, Homebrew's and the one
  macOS ships alike, prints every control character but a tab as `\#ooo`, so the name matched no
  file, the unsent file was never held back, and `--delete` removed it; measured 2026-11-25, a
  plain pull did it with no refused send before it. Reading every list NUL separated was ruled
  out: rsync cannot itemize that way, and a shell variable cannot hold a NUL, so it would mean
  rewriting every list in the apply as files, with the next new list free to break it again. So
  one pattern in `COMMON_EXCLUDES` (`UNCARRIED_NAME_GLOB`) keeps such a name out of every mirror,
  both ways, as `*.local.json` is kept out: the send never stages it and the apply neither removes
  nor replaces this Mac's copy, nor receives one. `report_uncarried_names` says so once a run, in
  the send's staging or the apply, and in `status`, naming each file through `name_on_one_line`,
  which now writes every control character as an escape. It makes no check pass more: such a file
  is no longer sent, so there is nothing for the scans to read. Not a desktop notice: the file
  waits on a rename, which the line and `status` both say. The same change made
  `unaccounted_line_count` take its second file through awk's environment rather than `-v`: BSD
  awk refused a value holding a line break ("newline in string") and read a backslash in a name as
  an escape, and the empty answer that left was taken for "nothing only in the staged copy".

Ruled out as well: the send gate declaration (`# send-gate: scans ...`, #809), which would have run
the check's whole suite on every send. Measured 2026-11-22: 9.8, 10.1 and 12.8 seconds a run at a
load average of 77; it holds files back by scope and sends the rest, which is the partial send
above; and the suite had no declaration that day.

What it costs, measured on 2026-11-22 against a throwaway clone of main with 1,446 payload files,
the functions cut from the branch's claude-sync by name, 10 samples a case and a baseline of bash
starting taken off, at a load average of 104 rising to 178 on 12 cores: 53 to 72 ms for a send with
nothing under the payload to read, 85 to 149 ms for one edited hook and one new file, 4.1 to 4.3
seconds for a replay of the 2026-11-22 send (refused, naming 100 files), against 1.0 seconds for the
whole tree walk the send does not run. The replay took 6.5 to 12.4 seconds before the output went to
a file. What was left was the check reading megabyte lines in the shell, and #3479 took that out:
the check now puts each matching line to its rules in one awk pass and reports a long line as at
most 300 bytes of it, cut at whole characters (#3538). Measured on 2026-11-23 on the same 126 files, eight rounds at a load average near 175,
the check alone took 3.8 to 4.3 seconds before and 0.4 to 0.8 after, its report fell from 11.5 MB
to 70 KB, and it refused the same 100 files for the same 110 lines. Replayed over the
newest 300 of main's sync commits, the check would have held 2: the incident, and one on 2026-10-04
carrying a mod's test file from before the check read mods. It could judge every one, and held
nothing that passes main's run.

Three more things the check does since #3586. None excuses a line it used to report. The first
two report more lines than before; the third reports the same lines and changes only how they are
shown:

- **A name that starts with a letter outside ASCII is a name.** The account name in a home path
  had to start with an ASCII letter or digit, so that an elided example (the root, then dots or a
  word in angle brackets) is not taken for a machine's path, and a home whose name starts with an
  accented or a fullwidth letter passed. It may now also start with any byte from 128 up. The line
  between the two was drawn from the repository: on 2026-11-26, 91 of its lines wrote a home root
  followed by something that is not a name, 96 times, and what followed the slash was an ASCII
  mark every time (a dot 70 times, an opening angle bracket 19, five other marks 7) and never a
  byte from 128 up. A mark outside ASCII standing where a name would, such as an ellipsis
  character, is reported as a name; written with dots it is not.
- **The marker does not count on a line holding a byte that is not valid text.** The marker used
  to be a grep between the search and the judge, in the caller's locale, and the grep macOS ships
  saw it on such a line under C and often not under a UTF-8 locale, so the verdict turned on the
  locale and a reported line was followed by advice to add the marker it carried. The judge now
  looks for the marker itself, under C. A marked line of valid text is excused as before. A marked
  line holding such a byte is judged like an unmarked one and reported in a group of its own,
  which says the marker was seen, which byte it is and what was found. That is the stricter of
  the two answers; excusing a marked line whatever it holds is the other, and is Dan's to choose.
- **A control character in a reported line is shown, not obeyed.** Each is written as a backslash
  and its octal value and counted in a note, like a byte that is not valid text: every byte below
  32 but the tab, the delete character, and the 32 control characters just above ASCII. A carriage
  return printed as it is drew the rest of the line over the file name and line number, which a
  file with CRLF line ends did on every line reported from it, and an escape sequence could clear
  them.

`tests/test-claude-sync.sh` (the section "a send carrying a file that fails the home path check
is held whole") and `hooks/test-check-home-paths.sh` (the `--files0-from` cases) hold it.

## An announcement's approval is a record a hook writes from Dan's answer (#3666)

A pull request labelled `changelog/announce` carries a post that is drafted for agents once the
change is live, and Dan's words for the label were "it should ask me before applying the label".
From 2026-11-25 that was held as his approval of the wording before the merge. He removed it on
2027-01-01 (#6204, by picker, "Remove it"): the announcement is only ever saved as a Slack draft
that he sends himself, so he reads and edits the wording there, and a merge no longer waits for
him. These are the choices behind what was built, then and now. Those marked as the builder's were
made by the sessions that built it, not by Dan, and are his to change.

What #6204 changed, so the rest of this section reads true:

- **Nothing asks for his approval of the wording.** The merge gate no longer runs the library's
  `check --claim`, and the label hook no longer looks an approval up or reads a picker about
  wording. Sessions write the wording, the merge goes ahead, and nothing reaches anyone until he
  presses send. A bullet below marked "(removed by #6204)" records a choice behind code that no
  hook calls any more. That code is still in `lib/announce-approval.py` (`check`, `approvals()`,
  the claim under a lock), left in place because #6204 removed the approval and
  deleted no file, and a record written before still holds its `approved` lines and claims, which
  `list` reads as before.
- **The gate records the wording it let through, and an announcement it cannot record does not
  merge.** One `used` line: the hash of the Announcement block as GitHub holds it at the merge, the
  pull request and the issues it closes. The is it live card and the dev update draft an
  announcement only when it is the wording on the latest such line for that pull request
  (`lib/announce-compare.js`, which also still reads a claim line written before). Ruled out:
  letting the merge through when the line cannot be written, which would merge an announcement
  nothing could ever draft, with the remedy (a record that takes a line) always open.
- **What the wording may hold is judged as before**, by the merge gate and, early, by the label
  hook (`announcementRefusal`, #3846), and so is the check that a feature he said yes to announcing
  does not finish under another label (#3669).
- **A noticeable change says yes or no on telling agents.** Where the registry entry names an
  announcements channel, a pull request under `changelog/visible` carries an `## Agents` heading
  with one line, `No: <reason>`, and a yes is the announce label with its post. The rule is
  `gateRefusal`'s alone: `parseEntry` also reads merged history, and a rule there would turn every
  change merged before it into a gap in the dev update. A reason that says nothing is a short list
  of placeholder words plus a reason holding no letter or digit (the builder's). No length floor
  was set, because no real reason had been written to measure one against (L172).
- **Sessions read the rule in one file, and no channel is said aloud (#6206).** The gate refuses at
  the merge, the last moment to learn a post was owed, so the question is also asked at discovery or
  planning and when the pull request is written. `skills/milestone/ANNOUNCING.md` holds it and every
  other instruction points there, because the feature interview still said the wording needed his
  approval after #6204 removed that. Its two examples are put to the gate by a test, since an example
  is copied more faithfully than the rule beside it (L562). Until then the interview said nothing
  where a repository named no channel, so a change to what people do in an app could ship with Dan
  never hearing that nobody would be told; now that is one line to him. Whether a whole feature is
  announced is still his answer (#3669).
- **The answer is one line, read as GitHub shows the description** (review of #6204). The first
  build joined every line under the heading into the reason, so a bare `No` passed whenever the
  block was last: the session link every description here ends with became its reason. Now the
  answer is the first line under the heading that is not blank, and only that line, and a reason
  that is only a link or only a closing reference says nothing. Ruled out: reading on to the next
  heading and dropping links, which still takes any sentence that follows (a test note, a
  sign off) as the reason. The cost is known: a reason written on the line below its No is
  refused, in words that say to put it on the same line. The heading is found only outside code
  fences and HTML comments and needs its space, because a heading GitHub does not show answers
  nothing a reader can see; a No in bold or behind a list mark is taken, and an HTML comment
  between heading and answer is skipped, so a template's hint does not refuse an honest No. A
  comment and a fence are told as GitHub tells them (second review of #6204): a comment that runs
  over lines opens only where its opener starts the line, after at most three spaces, and an
  opener later in a line counts only when its closer is on that same line, so a sentence that
  names the opener hides no heading below it. A comment opened at the start of a line and never
  closed still hides the rest. A line of backticks that holds another backtick after the run is
  inline code, not a fence. Left as it is, and permissive: a closer followed by a heading on one
  line reads as a heading, where GitHub shows none. This reading is the Agents block's alone:
  Changelog and Announcement blocks are read as before.
- **A refusal that points at the announce label says the post comes first** (review of #6204).
  The label hook refuses the label on a description with no post, so "relabel, then write the
  post" drew a second refusal.
- **A line is written whenever the latest line of that pull request holds another hash** (review
  of #6204). The first build wrote nothing for wording a pull request had recorded before, so
  wording A, then B, then A left B as the latest: the wording that merged read as changed and was
  never drafted. Within one wording the earlier rule stands: unread once, then the issues once.
- **The override clears a missing yes or no** (the builder's). `ALLOW_UNTAGGED_MERGE=1` already lets
  a pull request with no label at all through, so refusing the one that carries more of its record
  would close nothing: the label would come off and the same command would merge it. The refusal
  does not print the override, since its remedy, one line, is always open.

- **The rule is held at the merge, and the label hook is only the early refusal.** Every session
  route to a merge passes `require-changelog-tag.sh`, which reads the pull request itself. A label
  can be put on by routes no hook can read (a name built at run time, a script, GitHub's own page),
  so guarding only the commands that add it was ruled out before anything was built.
  `announce-label-ask.sh` exists so the ordinary command is refused early, with the remedy, and the
  label is not left sitting on a post the merge would refuse.
- **A deny, never an ask.** A permission prompt shows the command and not the wording, and sleep
  mode can answer one with Dan asleep, which is the reason `db-write-ask.sh` records for the same
  choice. Until #6204 the only thing that cleared either refusal was his answer in the picker;
  now it is wording the merge takes.
- **The file is hashed, never a hash the session gives (removed by #6204).** A hash in the picker's metadata is not
  read at all. The library hashes the file he was shown, through `changelog-entry.js`'s one
  normalised form, and the merge gate hashes the block GitHub holds through the same function, so
  there is one normaliser and the two sides cannot drift (L370).
- **"Opened in front of him" is read from the transcript (removed by #6204).** The approval counts only when a Bash
  call that is nothing but a BBEdit open of the file finished before his answer, and nothing of the
  session's touched the file between the two. Any Bash command naming the file's name in that
  window voids the approval, a plain `cat` included, because a read cannot be told from a write
  cheaply and the remedy (open it again, ask again) is always there (the builder's).
  `open -a BBEdit` counts beside the helper with `--front-window`; the helper without the flag does
  not, since it opens the file behind everything (the builder's).
- **"He answered it himself" is one rule, called and not copied.** `lib/announce-approval.py` loads
  `lib/db-apply-approval.py` by its path and calls its checks, so a picker that was prefilled,
  timed out, carried two questions or could not be read as written is refused by the same code that
  refuses it for a database change.
- **The record is guarded by the hook that reads it.** An approval was a line in a file under
  `~/.claude/state`, so a session that could append a line could approve its own wording. Since
  #6204 the lines that decide anything are the wording a pull request merged on and his answers
  about announcing a feature, and a session that could append one could write either. The label
  hook is therefore registered for the edit tools as well as Bash (the issue says Bash), and
  refuses an edit under the record's folder and a shell command naming it that is not one only
  reading it (the builder's). A script that builds the path at run time is not seen.
- **`used` is written when the gate lets the merge through.** No hook here sees a merge land, so
  the line says the gate allowed it, never that GitHub merged it, and a reader that needs "merged"
  asks GitHub (the builder's). It carries each closed issue's milestone, which the later check
  that a feature Dan said yes to announcing does not finish under another label reads. Issues that
  cannot be read are recorded as unread with why, never as an empty list, and block nothing.
- **One approval covers one pull request (removed by #6204)** (Dan, 2026-11-25, by picker: "One
  approval, one pull request"). Ruled out: wording that stays approved for any later pull request, which would merge a
  second one unasked and draft the same post for agents twice. How it is counted is the builders':
  an approval is one picker of his, keyed by its session and its tool use id, so a line written
  twice is one approval and the same wording approved twice is two; the pull requests `used` lines
  name, in order, take them one each. So a `used` line with no approval behind it covers nothing,
  and a use recorded by hand can only refuse more. The count is read where it is judged and never
  stored, so nothing can drift from the lines (L559).
- **The use is claimed under a lock, at the merge gate only (removed by #6204).** The gate's question names the pull
  request and claims: holding the kernel's lock on the record file (`flock`, which a holder that
  dies releases, L409), the library reads the record again, decides, and writes the claim in the
  same hold. Without the lock two pull requests reaching the gate together both read "unused" and
  both merge; the suite's case for it was seen to fail with the lock taken out. The label hook asks
  the same question without claiming, so an approval given before the pull request exists is still
  unused when the pull request reaches the merge. The claim is the last thing in the gate that can
  refuse, so a pull request refused for anything else has claimed nothing.
- **A claim that cannot be written refuses the merge (the claim was removed by #6204, and the
  same answer now holds for the gate's `used` line)** (Dan, 2026-11-25, by picker: "Refuse the
  merge"). Ruled out: letting the merge through with a sentence saying the use was not recorded,
  which would leave the approval open to the next pull request carrying the same wording. This
  differs on purpose from a failed save of the approval itself, where his picker still counts for
  the call (Dan, 2026-11-16): there the session holds his answer, and here nothing would hold the
  use. The refusal names the record and says to run the same merge again once it can be written;
  it does not send the session back to him.
- **Several merges in one command are refused with the override typed too** (Dan, 2026-11-25, by
  picker: "Refuse it"). The gate reads one pull request per command, and the override over several
  merges let one through unread. One merge per command is always open, which is what separates
  this from the pull request that cannot be read, where the merge still goes through and says so.
- **Making the label needs no approval** (Dan, 2026-11-25, by picker: "Always allow it"). A command
  that only creates the label puts it on no pull request, so there is no wording to read, and the
  merge gate still holds what merges. Renaming another label onto it stays refused, since that puts
  it on every pull request carrying the other one. Ruled out: refusing creation until an approval
  exists, and Dan creating the label by hand.
- **Each wait is the hook's own.** The label hook's read of GitHub runs in a process group of its
  own, killed whole at a bound the hook sets, and its bounds together are shorter than the time it
  is registered with, so a slow GitHub is refused in the hook's words and never by the harness
  cutting it short. That sum holds because one call may put the label on in one command only: the
  lessons review of this branch found that each further command brought reads of its own, so a
  second is refused and told to use a command of its own (the builder's). The bounds are chosen,
  not measured.

Three gaps a review of the control found, each reproduced before it was closed (#3703; Dan asked
for the review by picker, 2026-11-25: "Yes, attack it first"). The choices are the builder's.

- **The dependency bot's exit stands after the label is read.** The merge gate left for a pull
  request the bot opened before it asked about the announce label, so one relabelled and given an
  Announcement block merged unapproved and unrecorded. The exit is now taken only when the label was
  read and is not the announce label. Ruled out: leaving on a label that could not be read, since
  that pull request is not known to be free of it; it is refused like any other the judge could not
  read, with the override it always offered.
- **A long run of blank lines in the wording file is refused, and the hash is left alone.** Blank
  lines are dropped before the hash because Slack moves them (#3664), so the hash cannot tell a
  padded file from its lines written together. Ruled out: hashing with blank lines kept, which
  would make every comparison with what Slack holds fail on spacing. The run is counted where
  "blank" is already defined (`changelog-entry.js`, beside the normaliser), so the count and the
  hash cannot disagree about what a blank line is (L370), and the library refuses an answer that
  carries no count (L98). Only a run with wording below it counts: blank lines after the last line
  hide nothing, and refusing them would send a session back to Dan over a file he may have left
  that way himself. The limit of two is chosen, not measured.
- **Reading an approval and writing one are separate, and a picker counts only from a transcript
  Claude Code keeps.** The library's `check` command read pickers from whatever transcript its
  standard input named and wrote what it found. Nothing a process is handed can prove its caller is
  a hook: a hook and a session's command are both started by Claude Code, as the same user, with
  input the caller chooses. So the line is drawn in three places that each hold something. The
  command line a session has a use for (`list`, `check` without `--claim`) reads the record and
  nothing else. The label hook refuses a Bash command running the library in any other form,
  which stops the route the review took and every accident. It judges python wherever it is named
  in a command, with python's options read as python reads them, and asks nothing of the words in
  front of it. It keeps no list of other programs that could run the file: the file carries no
  interpreter line, so run by its own path the shell reads it and python never does (measured
  2026-11-25, directly and behind `env` and `nohup`; the library's suite holds the missing line),
  and a list of launchers is only ever short of one (L96). Ruled out: refusing every command that
  names the file and is not known only to read, which refuses `git add` of it. A program that is
  not python by name and is handed the file (`uv run`, `ipython`) is not seen. And whoever asks,
  by whatever route, a picker is read only from a `.jsonl` transcript under the projects folder
  beside the record's state folder, so a file shaped like a transcript and kept anywhere else
  approves nothing; this one also covers the library reached without being named, and a hook run
  by hand. The merge gate's own call (`check --claim`) is unchanged, since it must write and was
  left as it is for the phase being built beside this one (#6204 later removed that call). Ruled out: refusing to write when
  `CLAUDECODE` is set, which Claude Code sets in a Bash tool's shell (seen set to 1 there on
  2026-11-25) and is understood not to set in a hook's, which was not measured.
  A session started from inside another session's
  shell would hand that variable to its own hooks, which would then never save an approval, and
  Dan would be asked again for wording he had approved; and one word in the command clears it.
  Ruled out too: a transcript root the tests could name through a variable of its own, which a
  session's command could name as well. The tests' record variable waives the folder rule only for
  a record that is not this user's own, with "own" read from the account database. What is left
  open is said in the README: a transcript forged inside that folder, and the library reached
  without its name. Both are writes to files on a Mac the session can write.

- **His answer is noted when he gives it, and read from the transcript afterwards (#3742, the
  builder's).** A second review found that an approval given in the session was not found when the
  merge went through `lib/merge-when-ready.sh`, whose payload names no transcript. The issue's
  design was a hook after the picker that reads his answer into the record. Measured before it was
  built: when a PostToolUse hook runs, the transcript holds the call's `tool_use` and not yet its
  result, which Claude Code writes after those hooks (2026-11-26, read through the offset
  `context-size-notice.sh` keeps of a session's own transcript). So the hook cannot read his answer
  from the transcript at that moment. Ruled out: taking the answer from the payload the hook is
  handed, which would make one run of the hook by hand, with a payload saying Approve for a picker
  he answered Not yet, an approval with no transcript forged; and a child process left running to
  wait for the transcript, whose race with the next command nothing would report. Chosen:
  `announce-answer-note.sh` writes a note (which picker, in which session, the file's hash and
  change time then) that approves nothing, and whichever hook next asks the library reads that
  session's transcript back and judges the picker by the same rules as one of its own session. The
  note's hash and change time replace the file as it stands, which also ends an approval being
  lost to a write of the file before the first hook read it. A run of the hook by hand can only
  write a note, and a note over a file changed after his answer is refused by its change time.
  What the hook is handed was never printed (it runs only once installed), and the question
  tool's schema has the dialog write his answers into the call's input, so the hook's copy of the
  picker is not what decides anything: the picker is read from the transcript by its id, the
  library is asked about every picker rather than those whose copy names the source, and a picker
  neither copy says the source of draws a line to Dan and the session instead of silence. Ruled
  out: a first test on the payload's text, which would have dropped every real picker without a
  word if the dialog strips the metadata from the hook's copy.

- **Every picker is noted by its ids alone, in silence, and judged later (#3789).** The hook above
  was built on one reading, that the transcript holds a call's `tool_use` when its PostToolUse hook
  runs, and on a guess about the hook's copy of the picker. Installed, it met the other case on
  2026-11-26: for two pickers, one sent with metadata naming a source, no transcript line held the
  picker's id when the hook ran and the hook's copy carried no metadata, and the transcript read
  afterwards held both. So the hook could tell nothing, said its "could not be told" notice after
  every picker in every session, and noted none, an approval picker included. The two readings
  disagree and only an installed hook sees the real moment, so the fix does not depend on which is
  true: every note now carries `held`, whether the transcript held the picker's line then, and the
  first real pickers after an install answer it. A long transcript is ruled out as the cause in the
  suite: one of the measured size (20 MB, 10,000 lines) is read in 0.009 seconds. Chosen: the hook
  decides nothing. It notes every main session picker by session, transcript and picker id, says
  nothing, and whichever hook next reads the transcript judges each noted picker in one pass: an
  announcement's by the rules already there, any other settled so it is read once. A note that
  holds no hash gives no wording, so such a picker is judged exactly as one with no note is, by
  the file unchanged since his answer, and a note by ids alone lets nothing through that the same
  picker read from its own session would not. Where the hook can already tell the picker is an
  announcement's it still notes the file's hash, as before. Ruled out: keeping the notice for a
  picker nobody can tell the source of, which is every picker on the measured path; a hook that
  waits for the transcript to hold the line, whose wait holds up every picker Dan answers; and
  reading the source from the payload alone, which the measurement shows is not there. The notice
  that remains is for a note that could not be written, the one case where an approval is lost.
  Since #6204 no hook judges a noted picker about wording, since nothing asks for one: a session
  that still asks one leaves a note no judge settles, which later calls read back each time.
  Sessions are read back by their newest unjudged note and not their first, since a session's first
  note is now its first picker of any kind. What it costs: the record gains a line for every
  picker and one more once judged, and nothing shortens it (README, "What bounds it").

- **Whether a feature is announced is Dan's answer in a second picker, carried by the milestone
  (#3669).** His words, 2026-11-25: "also, it should ask me before applying the label. It can be
  part of the new feature discovery". Until then nothing asked him whether a feature would be
  announced, so a yes could only be inferred at the last pull request, and a yes nobody acted on was
  silently dropped. Chosen: feature discovery asks one picker of its own source
  (`announce-discovery`); the plan handed to `create-milestone.sh` carries `announce` as `yes`, `no`
  or `unasked`; the helper takes `yes` and `no` only when the approval library finds that answer of
  his on the record, and writes one line into the milestone's description; and the merge gate
  refuses the pull request that closes the milestone's last open issue under another label while
  the line says yes, unless the record holds an announcement let through for that milestone that
  GitHub says merged, or his `Not announcing` in a picker naming that milestone (R9). An
  announcement covers the milestone only when its line was written after his last yes about the
  milestone's title: a milestone is reused for a feature's next phase and discovery asks again, so
  counting every such line let the first phase's announcement clear every merge finishing a later
  phase he had said yes to. With no yes of his on the record every line counts, as before, and a
  line that does not say when is not known to be newer than a yes. That decline
  counts only while it is also his last answer about the feature in any picker: a discovery picker
  names no milestone, so asking only among pickers naming the milestone let an old decline outlive
  a newer `Announce it` and clear every later merge finishing that milestone. His decline
  clears it only when the call read every noted session: with any left unread and nothing else to
  clear the milestone, the answer is unread, since a newer `Announce it` there would be his last
  answer (decided by the main session on the stricter side, 2026-11-26). Left unread is one class:
  a session past the fifty or out of time, a noted session the call tried and could not read, and
  a newer answer of his about the feature whose picker could not be checked yet and so has no
  line. So is a noted session whose transcript is gone, on the one call that settles its notes,
  whether they named a repository or were by their ids alone: the second kind is the one a
  discovery picker's note always is, so it is the one that can have held his newer answer, and it
  had been settled with nothing said while his decline cleared on that very call. A call that names no transcript tried none, or every merge by the merge helper would be
  refused once a decline is on the record. The line alone does not
  decide whether a milestone says yes: the gate also counts a milestone whose title the record
  holds his yes about as his last yes or no, so a line that was dropped, altered, or written from
  his answer about another feature cannot hide a yes the record holds. One name only (Dan, by
  picker, 2026-11-26, "One name only (Recommended)"): his answer counts for a milestone only when
  the picker named the feature exactly as the milestone is titled, letter case and spacing aside.
  The plan used to carry a second name (`announce_feature`) for a picker that used other words,
  and the helper wrote his answer about that name onto the milestone while the gate looked his
  answers up by the title: a yes under the picker's name was lost with the line, and an old
  decline naming the milestone outlived a newer yes under the picker's name. Now the helper asks
  the library about the title, the library writes no line for a feature that is not the title, a
  plan carrying the old field is refused, and a title changed after he answered means he is asked
  again. The title is the milestone's own, not the plan's: the helper files a plan into an existing
  milestone whose title matches on letters and digits alone, and the record keeps spaces and
  punctuation in a name, so a plan titled "Handback" would land in "Hand back" carrying a line from
  an answer the gate never finds under the milestone's title. Once the milestone is resolved the
  helper asks the library again under its own title, in a dry run too, and refuses the plan with
  nothing filed. Ruled out there: making the two keys agree, which changes which milestones every
  other plan reuses. Ruled out: writing the picker's name into the line and having the gate ask about both
  names, which closes the second fault and not the first. What it costs: every merge
  that finishes a milestone in a repository that announces reads the record, and a record that
  cannot be read refuses that merge as what could not be told. The line has
  one writer and one reader, both in the library, and holds no name: the answer, his option's words
  and the day in US Eastern time, so the helper never writes a work app's name into a description.
  What counts as his yes or no is every rule of an approval that has a meaning without a file, and
  three of this picker's own: the question must hold the words "agents must or can act differently",
  must name the feature in the metadata's very words as a name of its own, between quotation marks
  with the closing mark directly after the name (a run of letters inside a longer name, or the
  first words of one that goes on after a space, is another feature's name; a name with no
  quotation marks was ruled out on the stricter side, since nothing then says where the name ends,
  and the skill's own question quotes it), and must have offered both options, so an answer is
  never recorded about something the question did not say or as a choice he was not given. An answer that breaks a rule is recorded as `other`: it
  decides nothing and, being his last answer, stands in front of an earlier yes or no. Ruled out:
  a new hook to read his answer in before the helper runs (more registrations and tables; the
  label hook, which already sees every Bash call, does it on a call naming the helper); letting
  the helper read a transcript itself, which #3703 closed, since a session's command reads the
  record only; letting the override clear R9, which would make the override the way a yes is
  dropped; an exception for a pull request the dependency bot opened, which can close a last issue
  like any other; and counting a `used` line as an announcement, since that line says the gate let
  a merge go ahead and never that GitHub merged it, so the gate asks GitHub about each such pull
  request and asks the library again naming the ones that did not merge as an announcement. That
  is one that has not merged and also one that merged without the announce label: the line is
  written before the merge runs, so a pull request let through, not merged, then stripped of its
  label and merged under another would otherwise cover the milestone with nothing announced. The
  second answer can name a pull request the first did not (two milestones finished by one pull
  request, and a session left unread only by the second question), so the gate asks GitHub about
  each of those too, and where that would change the list again the answer is what could not be
  told: a third question was ruled out, since each one reads sessions back. A pull request that
  closes no issue is settled by GitHub's answer alone, before the library is needed, so a broken
  library cannot refuse every merge in a repository that announces. A description or answer file
  handed to the library is read whole or refused, never cut: the helper writes what comes back into
  the milestone. Known edge: a feature whose last open issue is cleanup rather than the release
  asks him at that point.

- **A finished milestone nobody announced is named by the dev update (#3805).** A review of #3669
  found that a milestone's last issue can close with no pull request the gate could stop: a closing
  keyword in a commit message, a hand on GitHub, a merge on GitHub's page, a pull request in another
  repository, or the last issue moved elsewhere. Dan, by picker, 2026-11-26: "File it, build after
  phase 6". Chosen: a read that depends on no pull request, on every dev update run, since that skill
  is already his safety net for an announcement nobody sent. The judgment of one milestone was cut
  out of `finishes` into `_owes`, which `finishes` and the new `owed` both call, so the gate and the
  list cannot disagree, and a suite puts the same records to both. Finished means no open issue and
  at least one closed (one that never had an issue would be named on every run for nothing built), by
  the same GitHub count the gate reads (`issues(states: OPEN)`): REST's `open_issues` counts pull
  requests too, so it was ruled out, and a milestone closed with issues open is not finished. It
  looks back over every milestone, and names one until it is settled, because a list that names a
  thing once is lost with the reply it was in. `owed` reads the record only, as #3703 holds for
  every command a session can start, so the label hook reads his answers in before a call naming
  `gather.js`, as it does for the milestone helper; without that his `Not announcing` in a dev
  update would reach the record only at the next merge that finishes a milestone, and he would be
  asked again. The milestones are read after every repository's changes, so an allowance stop there
  costs no repository its update. Every read that fails is said as unread and refuses nothing: the dev update holds
  nothing back over a milestone. Ruled out: asking after each merge or at session start too, a second
  place that asks about the same milestone; and refusing the state commit until he answers, which
  would stop a post to managers over an announcement to agents.

- **The second picker joins the note path with a judge of its own (#3669 on #3789).** As first
  built, this picker's note carried its source, repository, feature and milestone, written by a
  hook that could tell what the picker asked. #3789 measured that the hook can tell nothing, so
  that note would never have been written. Chosen: the discovery picker is noted like any other, by
  its ids alone, and its source is the second name in `NOTED_SOURCES`, with `decisions()` as its
  judge beside `approvals()`. Each judge gives a line to a noted picker of its own source, settles
  one of no source the record reads, and gives the other source's picker nothing at all, so
  whichever hook reads a session first, the other judge still finds its picker unjudged. Both read
  back the same sessions by one rule (`_read_back`), and a picker the record holds any outcome for
  (`approved`, `withdrawn`, `settled`, `decided`) is read back by neither. The note carries nothing
  beside its ids for this picker: there is no file to hash, and a feature the hook's copy named
  would not be believed over the transcript's own call. Ruled out: one judge that gives both kinds
  their lines on every call, which would have a call that runs the milestone helper write
  approvals of wording, a job that call is not judged for; and keeping `"source"` on the note,
  which exists only on the path the measurement says does not happen. What it costs: a session
  whose only unjudged picker belongs to the other judge is read again by this one, and counts
  among the sessions one call reads, until the other judge has asked.

- **One call reads back fifty sessions, and a call that stops short says so (#3669).** Dan, by
  picker, 2026-11-26: "Raise it to 50 (Recommended)". At five, his approval was missed, and he was
  asked again, whenever five or more other sessions had a picker answered between his Approve and
  a merge that names no session. The number is chosen, not measured; one pass over a 20 MB
  transcript was measured at 0.009 seconds on 2026-11-26 (above). What bounds the whole read is
  the call's 12 seconds (`CHECK_SECONDS`), not the number: sessions are read newest first, a call
  out of time stops before the next one, and the sessions left unread, for either reason, are
  counted in the call's answer. Ruled out: stopping in silence, which would make a refusal after a
  short read indistinguishable from one that looked everywhere and found no approval. The merge
  gate's two questions about a finishing pull request share those 12 seconds (the first answer's
  `spent`, handed to the second as `--spent`), where each had 12 of its own. Ruled out: asking
  the second of the record alone, which would forget the sessions the first left unread and let
  a decline clear where the first would not have.

- **Wording the merge would refuse is never approved, and the rules have one reader (#3846).** On
  2026-11-27 Dan approved, by picker, wording whose first line was the mention followed by a
  sentence. The label hook let the label on, the merge gate refused that wording for its opener,
  and he was asked a second time: the rules for what a post may hold were read by the merge gate
  and by nothing that runs before it. They now have one judge, `blockRefusal` in
  `changelog-entry.js`, which the gate calls for the pull request and which a command line,
  `announcement-refusal`, puts to a wording file or a description. Three things ask that command:
  a session, as the step of "how to ask him" before the file is opened; the approval library,
  which counts no Approve of wording it refuses; and the label hook, which refuses the label on
  such wording before it looks for an approval. The choices are the builder's, each on the
  stricter side.
  - The library asks the command and keeps no rule. Ruled out: the rules restated in python,
    which is a second reader that drifts from the first on the next rule added (L370).
  - A wording file is judged as the block it becomes, read by the block's own reader
    (`extractAnnouncement`), so line endings, spaces at the ends of lines and blank lines round
    the wording count for what they count for at the merge. Every rule of the BLOCK reads one
    line at a time and no blank line breaks one, so for lines ended as a file or GitHub ends
    them the block's verdict depends only on the normalised wording the hash is of. The rules
    about a FILE alone, below, are the other kind on purpose: a long run of blank lines, a
    heading and a byte order mark each refuse a file for something the hash of its wording
    cannot show. A bare carriage return was the
    exception (the review of this change, M1): the hash reads it as a line's end and the block's
    reader does not, so a line start it hid (a block quote, a table, a nested list) was judged by
    nothing, while the record held one hash for that wording and for the same lines ended
    properly, which are refused. Wording that holds a carriage return inside a line is now
    refused by a rule of its own, `ANNOUNCEMENT_CARRIAGE_RETURN`, first in `announcementRefusal`,
    so the gate and the command both give it. Ruled out: making the block's reader split lines
    as the hash does, because that reader is also how merged history is read (`parseEntry`), and
    refusing is the stricter of the two.
  - The command exits 1 for wording it refuses and prints its answer either way, where the file's
    other commands exit 0 for every answer. A session that reads only the status must not be told
    refused wording passed (L184), and the library holds the status and the answer to each other,
    so a mismatch is an answer that cannot be read. An answer that cannot be read approves
    nothing and lets no label on (L98).
  - The record's lines did not change, so approvals it already held still count where their
    wording passes. A note of refused wording keeps the wording's hash and says in `why` what
    stops an Approve of it. Ruled out: a note with no hash, as a padded file gets, because his
    `Not yet` about that wording would then take back by file name where it took back by hash.
  - An approval of refused wording that the record held before the rule is a hash and no wording,
    so the library cannot judge it. The label hook can, since it holds the block, and it judges
    the block before any approval is looked for. Ruled out: judging after the approval is found,
    which needs a second time bound on a hook whose bounds already add up to most of the time
    it is registered with (above); judged first, the hash and the judging share one bound. The cost is that a call refused for
    its wording reads no picker into the record, which the merge gate has always done the same way.
  - Wording nobody could judge is kept apart from wording that was refused (the review of this
    change, M3). The hash and the judging share the note hook's bound, so a judge out of time put
    its reason in the note's `why`, a note with a `why` approves nothing, and nothing judged the
    file again: good wording was refused for good. Such a note now also says `"unjudged": true`,
    and the call that reads it judges the file again while the file's change time still equals
    the one noted (`_judged_again`). The builder's choices, each the stricter of two: the note
    keeps its `why` and its hash and gains one field, so the library as it was, reading a new
    note, still refuses, and his `Not yet` is still recorded by the hash (ruled out: the review's
    sketch of a null `why`, which an older reader takes as an approval wherever the note holds a
    hash); the file must be unchanged since the note, read either side of the judging, and where
    the note holds a hash the file must still hash to it; a file that changed while it was being
    hashed, or could not be read, is not unjudged and stays refused; a note written before the
    field keeps its meaning, so an old note whose `why` was a judge out of time still refuses and
    he is asked once more. The library's bound on one question can be shortened for the suites
    through `ANNOUNCE_APPROVAL_HASH_SECONDS`, and never lengthened.
  - The command refuses everything the approval refuses about what a FILE holds (the review's
    L1). The approval refused a file with more than two blank lines in a row above wording
    (#3703) and the command a session runs first did not, so "refuses nothing" was not yet "his
    Approve will count". The file form now refuses it as `WORDING_FILE_BLANK_RUN`, by the count
    the approval reads. The limit is a number in each file, held equal by a suite check. Ruled
    out: the approval reading the limit from the command's answer, which makes an older
    `changelog-entry.js` that does not send it a reason to refuse every file. A file's size and
    its name are not content, so the command does not judge them and how to ask him says it
    judges what the file holds.
  - A refusal of a file is worded for a file (the review's L2). An empty wording file was told
    "The heading in this pull request has no post under it ... or relabel this", and a file that
    begins with a byte order mark was refused for its opener in a sentence quoting a first line
    that reads exactly as the mention alone. Both refusals stay, under the gate's codes
    (`EMPTY_ANNOUNCEMENT`, `ANNOUNCEMENT_NO_OPENER`), since the merge would refuse the block such
    a file becomes under those codes; only the file form's words changed. So the command and the
    gate agree on the code for every rule and on the words for every rule but these two, which
    the suites hold to the code and to a sentence that names no pull request. A file that begins
    with its own Announcement heading is told to leave it out by the heading rule.
  - A wording file in which any line is a heading is refused, as `WORDING_FILE_HEADING` (the
    review of this change, M2; round 1 left it unbuilt). A pull request's block ends at the next
    heading, so such a file can never be the block whole: the lines below the heading were
    judged by nothing, his Approve counted, and the label hook then asked for a block equal to
    the file, which cannot be made. It is a rule about a file and not about a block, so it sits
    in `wordingRefusal` and the gate has no such rule: in a description the heading really does
    end the block, and the `--body` form is unchanged.
  - Not covered, and left for a later change (the review's L3, L4, L6 and L7). A note written by
    the hook as it was before this change holds a hash and no `why`, was never judged, and is
    still approved by its hash; the label hook and the merge gate judge the block, so the cost
    is one more "ask again". A line separator (U+2028) or a vertical tab inside a line hides a
    line start from the rules; the hash and the judge agree there, so it is the gate's own
    reading. At the label hook the hash and the judging share the five seconds the hash had
    alone, so a loaded Mac is told to run the command again more often. And the docstring's
    "a note that holds no hash is judged as one with no note" is not what `_note_for` does: it
    returns any note naming the same repository and file, and that note's `why` then refuses.

`hooks/test-announce-approval.sh`, `hooks/test-announce-label-ask.sh`,
`hooks/test-announce-answer-note.sh`, the #3666, #3669 and #3846 sections of `hooks/test-changelog-tag.sh`
and `skills/milestone/test-create-milestone.sh` hold it.

## Credit to Claude on a commit is refused in CI, the one place every pull request passes (#4173)

Measured on 2026-12-02 for the issue: the `attribution` setting in a Mac's `settings.json` is the
only thing that keeps credit to Claude off commits and pull requests, no hook checks it, and a
cloud thread loads nothing from a Mac. Four pull requests from cloud sessions had already merged
in two work repositories with a co-author line naming Claude on main. The README says what the
check does. These are the choices behind it. None of them is Dan's: the two open questions on the
issue were answered by the orchestrating session on the night of 2026-12-02 while he slept, and
the rest by the builder, and all of them are his to change.

- **A check in CI as well as a written rule.** A written rule holds only where a session reads it,
  and a hook only where it is installed. CI is the one place a pull request passes through
  whatever made its commits.
- **A step of the `deal` job, not a job of its own.** A new job is a runner slot and a billed
  minute on every run (L310), and the `deal` job already runs in full on every pull request run.
  The parts and the fan in could not hold it: they skip their work when the tree already passed
  (#2690), and two pull requests with one tree can carry different commits. It is the job's last
  step, so the history it fetches is in no other step's way.
- **The commits are read with git, from the merge commit's own two parents.** GitHub's merge of
  the pull request has the base as its first parent and the head as its second, so what lies
  between them is exactly what the pull request adds, whatever the event's payload says the base
  was. The checkout is one commit deep, so the step fetches the two parents' commits without
  files. Measured on 2026-12-03 against GitHub from a one commit deep folder: the fetch brought
  4.2 MB, the base's history counted the same 3,621 commits as a full clone, and the range held
  the 9 commits GitHub lists for pull request #3699. The pull request API was not used: it lists
  at most 250 commits of a pull request.
- **The author and the committer are read as well as the message.** A squash writes the author of
  each commit onto main as a co-author, so a commit made under Claude's name puts the line on main
  with no such line in any message.
- **What "names Claude" means.** The maker's name anywhere, or Claude's name anywhere except at
  the start of this repository's own name. The sync commits as `claude-config-sync`, which begins
  with the same letters: 1,620 of the 3,621 commits on main carry it as their author and one
  carries it in a co-author line GitHub wrote. Run over the 3,620 commits on main on 2026-12-03, the check named
  none. That exclusion is part of the definition and is the builder's, so it is the first thing to
  look at if a credit ever gets through.
- **Prose passes.** A co-author line counts only as a line of its own, and the harness's sentence
  only at the start of a line, so a commit that describes this rule does not fail it.
- **Fixing it means new commits.** The credit is in a commit, so the commit has to leave the pull
  request, and a session here never rewrites a pushed commit. The failure says to start a new
  branch and a new pull request.

What it leaves out, each on purpose and each open: a pull request's description, which nothing
here reads (the run's own copy of it is the one made when the run was triggered, so an edit that
took the credit out could not turn a rerun green); a push straight to main, which the sync makes from a Mac where the setting applies; a merge made without
waiting for checks, since main has no ruleset and no protection (read on 2026-12-03), so the red
check stops `merge-when-ready.sh` and a person who looks, and not a cloud thread that merges its
own pull request; and every other repository. Whether a cloud thread honors an `attribution`
setting committed in a repository's own `.claude/settings.json` is not measured.

`tools/test-ci-commit-credit.sh` and the #4173 section of `tests/test-ci-workflow.sh` hold it.

## Things known to be wrong and left that way

Markers are keyed on hostname, which is a mutable string. Renaming or reinstalling a Mac abandons
its marker rather than moving it. #26 sweeps up the orphans a rename leaves rather than carrying
the old marker forward, so renaming a Mac still loses its history, it just stops shouting about it.

A run killed by the deadline cannot release its lock, and nothing tries to on its behalf. The next
run finds a process that is gone and takes over saying so, which is the same path a crash needs and
is therefore the path worth having work.

## A receive runs the suites what landed touches, and every suite runs each night (#4432)

Phase 1 of #4432 made a stopped receive say what each suite said. It still could not finish: on the
personal MacBook the 288 installed suites sum to 4,037 to 9,234 seconds a run over four lanes, and a
whole run took 2,317 seconds of wall clock on 2026-11-22 against an 1800 second limit. Dan
picked the bigger of two versions offered on #4432: run only the suites the pull's changed files
touch at receive time, plus a full run each night with a missed run alert. The choices:

- **The pick is the merge helper's rule, moved into `hooks/lib/touched-suites.sh` and read by both**
  (L370). Considered: the send path's `send_suites_covering`, which at the time only grepped suites
  for a hook's basename. It sees only hooks, and two pickers would come to decide differently about
  one change. Since #5690 the send reads the shared rule as well.
- **What landed is the apply's log, not a git diff.** It is what was written into `~/.claude`,
  repairs of a drifted installed copy included, and it is there with no git at all. Its labeled
  entries are left out but for the hooks section of settings.json, read as settings.hooks.json.
- **Anything the rule cannot place runs every suite**, and so does a pick of more than half, which is
  a full run and queues for the slot like one.
- **A suite the last run did not pass runs again on every receive.** Considered: a run of some
  suites replacing the record as it is. A subset pass would then hide a failure the nightly run
  found, and clear an unfinished run's debt without running what it left. Carried from the record's
  per suite lines, a stopped run is finished by the next receive. A last run that did not pass and
  kept no such lines runs every suite.
- **A run of some suites keeps its results beside its own output.** It does not take the full suite
  slot, which is what keeps two runs out of `.hook-tests-suites/`.
- **The nightly run is recheck with a three hour limit, at 3:30 in the morning**, following the
  daily removal of leftovers for its record, its stuck records and its status line. Its record is
  written by claude-sync, never the job, so a run that dies still leaves its outcome. Missed means no
  verdict (passed or failed) for two days, since a run the slot kept from starting verified nothing.
  It alerts by desktop notification and the session notice only when a run failed, could not finish
  or was missed, when a suite took more than `500` seconds, or when no suite's time could be read
  (#5941). A list of slow suites that could not be worked out or written is a notification alone.

`claude-sync recheck` runs every suite under the nightly run's limit (#4514). It ran under the
receive's `1800` seconds, which on the personal MacBook a whole run does not fit, while the give up
notice names it as the remedy, so the remedy failed the way the receive did. Considered: rerunning
only the suites the last record says failed or did not finish. Rejected, because a recheck that
passes replaces the record, and a pass of a few suites would read as the whole config verified.
The give up notice still names recheck rather than the nightly run, even when the run that gave up
was stopped at its limit: recheck now fits, it runs when asked rather than up to a day later, and
it is the one command every other notice and `status` already name. Both read one setting,
`SYNC_NIGHTLY_SUITE_TIMEOUT`, through `nightly_suite_limit`, so the two cannot come to differ.

## A transcript is tied to its session by its name and its lines, never by the call being judged (#4585)

`review-before-pr-gate.sh` refused `gh pr create` with RECORD NOT READ when the session's
transcript did not hold the call after a wait of a second and a half, taking the call's id in the
file as the proof the file was the session's (#4584, #4585). Dan picked the bigger of two versions
offered on #4585: measure when Claude Code writes a call, and build one shared reader on the
measurement for every hook that looks for its own call. The readings are in the README, "When
Claude Code writes a call to the transcript". The choices:

- **No wait can be the proof.** Measured on 2026-12-07: in the terminal interface 8 of 13 calls
  held by a hook for 2 to 4 seconds were written only once every PreToolUse hook of the call had
  ended, about 0.12 seconds after. A longer wait would have seen the same 5 the old wait could
  see. Rejected with it: refusing and asking for the call again, since the new call waits behind
  the same write.
- **The tie is the file's name and a line's `sessionId`.** Both are there from a session's first
  line: `<session id>.jsonl` named the transcript in 1,583 of 1,583 real payloads, and a line
  carried the id in 46 of 46 real transcripts (read on 2026-12-07 from this Mac's record of the
  pickers Dan answered). A payload with no session id, a file named for
  another session and a file with no line of the session are refused where the gate refused a
  record it could not read before. What this gives up against the call's id: the id was minted
  for one call, and the name and the session id are known for the whole session, so a file put at
  the transcript's own path under the session's name, with a line carrying its id, reads as the
  session's. That path is Claude Code's to name and the session's own to write, which was as true
  of the old proof.
- **The gate still waits for its call, and no longer refuses when the wait runs out.** A review
  agent started in the same message as the opening is written with the opening's own line
  (measured on 2026-12-07, 2 of 2), so reading up to the call is what lets the gate hold for it.
  The wait is the old one, 0.1, 0.2, 0.4 and 0.8 seconds, which covers every arrival measured
  that day while a hook ran (the latest at 1.12 seconds). Where the line has not come, the gate
  reads the record as it stands and says that a reviewer started in that message was not held
  for. Considered: no wait
  at all, which would pass over that reviewer every time; and holding the opening whenever the
  line is missing, which is the fault being fixed. What is left open is told to the session each
  time and is in the README's list of what the gate does not see.
- **The session is told the record was behind, and Dan is not.** A late line is the usual case
  for a call that follows a tool result (5 of 5, measured 2026-12-07), so a notice to Dan would
  show on most openings and give him nothing to act on. Only the session knows whether its
  message started a review agent, so the words go to it as context, with what to do if it did.
- **One reader, and a scan for a second.** `lib/session_record.py` holds the tie and the wait.
  `lib/review-agents.py`, `builder-model-gate.sh`, `lib/announce-approval.py` and
  `limit-messages.py` ask it. `limit-messages.py` waits for a StopFailure's message and not a
  call, with waits of its own that were not measured here; it was moved so that the shared reader
  is the only place that sleeps for a transcript write, and its waits and its fallback are as
  they were. It asks the library only when there is a wait to make, and a library that is
  missing or of another version costs the wait and never the record: the hook's own wording is
  recorded and the failure says the wait was not made. `tests/test-own-call-wait.sh` fails a
  loop that sleeps in code naming the transcript or the call's id anywhere else. No mod reads a
  transcript for its own call.
- **The builder model gate lets through what the review gate refuses.** A transcript it cannot
  tie to the session is one it cannot count builders in, and it lets that through with a notice,
  as it always has a transcript it could not read: it fails open by design (#2027).

## A record that has stopped is told from one that is behind by the age of its newest line (#4653)

One long work MacBook session had `gh pr create` refused every time, the resend included, for two
branches whose reviews had finished: its transcript (31.6 MB, compacted about five times) had
stopped taking tool calls, its last lines were ones Claude Code writes about the session, and
neither refused call's id was in any transcript. That session ran the gate as it was before
#4634, which refused a call the record did not hold. Since #4634 such a call passes and the
session is told the record was behind, which for a stopped record is wrong twice over: it says
the call had not been written yet, and that only a reviewer started in the same message went
unread, where every call since the stop did. And a reviewer the stopped record holds as running
or unread is refused for good, each time with a way out (wait, `TaskStop`, end the turn) whose
doing that record will never show. Built: the first thing the issue asks for, the gate saying so
in plain words with a new session as the remedy. Its open question, judging the reviews from
another record, is left open. The choices:

- **The answer does not change, only its words.** What passed still passes and what was refused
  is still refused, under the same case in the ledger. Not built: holding an opening because its
  record has stopped, and reading the reviews from another record (the lessons review's state
  folder holds no review agent). Either changes what the gate decides and is Dan's to pick.
- **Stopped is the call missing and the newest line of the conversation older than 30
  minutes.** A line of the conversation is one whose type is `user` or `assistant`; every other
  type is left out, since those are what a stopped record went on getting. Measured on
  2026-12-07 on the personal MacBook over 555 transcripts (1.5 GB, the last ten days, load
  average 30 to 52): over 23,199 tool calls the newest line of an earlier message was at most
  266 seconds older than the call (99 in 100 within 61 seconds), and over 2,704 Bash calls that
  followed another call in their message the most it can have been when the later call's hook
  started was 323 seconds; none of either passed 600. Over all 42,644 assistant lines the most
  was 809, and a turn that began after 30 minutes with no line of the conversation began with a
  `user` line 51 times of 51, so a long wait on a review agent leaves a fresh line before the
  turn's first call. Built from parts, a Bash call at its ten minute limit ahead of the opening
  in one message, the largest gap before a call and the gate's own 60 seconds come to 926. The
  margin is 1,800 (`STALLED_AFTER` in `lib/session_record.py`), about twice either. It leans
  late on purpose: called too early, a session at work is told to give up
  on itself, and called late, the old words stand for half an hour longer.
- **What the margin does not cover**, none of it in the sample: a Mac that slept in the middle
  of a turn, whose newest line is from before the sleep, and a picker that waited on Dan ahead
  of the opening in the same message. Each would be told once that the record reads as stopped,
  with the answer as it would have been.
- **The words say what was read, and keep the reviewer's findings.** The age and the missing
  call are measured and the cause is not, so the gate says the record reads as stopped, and
  that a record only behind is behind by minutes at most (809 seconds was the most read, on
  2026-12-07). A refusal does not tell the session to give a reviewer up: its report reaches the
  session as a notice whatever the record holds, so the session is told to read one that
  arrives, fix what it finds and run the opening once more, which a record that slept through a
  turn then passes or refuses as usual. Only where the same refusal comes back is Dan's new
  session named.
- **A subagent's opening is never called stopped.** Its call is looked for in the agent's own
  record, and the session's stands still for as long as the agent works, so its age says nothing.
- **Dan is shown a stopped record, where he is not shown one that is behind.** A late line is
  the usual case and gives him nothing to do; a stopped record is rare and the remedy, a new
  session, is his to start.
- **The clock has a seam.** `REVIEW_BEFORE_PR_NOW` hands the reader a moment in place of the
  Mac's clock, as `REVIEW_BEFORE_PR_RECORD_SLEEP` stands in for its wait, so the suite's rows
  are stamped for a fixed moment and no load can turn them. It moves only which words are said:
  a value that is no number, or not a finite one, is not taken and the Mac's clock is asked.
- **Why the record stopped is not known.** The transcript was on the work MacBook and was not
  read here, and a stop was not reproduced: the README's readings found a 12.7 MB transcript
  written like a small one and did not try a conversation that long.


## Pull requests a session left open are picked up, and counted every day (#4691)

A pull request is watched only by the session that opened it, so one left open when that session
ends is watched by nothing. Dan chose the bigger version on 2026-12-08: the check at a session's
end, the pickup in `/next-issue`, and a daily count for every repository on both Macs' project
lists. How it works is in README, "Pull requests a session left open". The decisions:

- **One reader.** `skills/next-issue/old-pull-requests.py` decides whose a pull request is, how old
  it is and which bucket it is in, for the skill, the Stop hook (`mine`) and the daily count
  (`count`). The project list is read through `hooks/lib/project-list.sh`, the one reader of it.
- **Whose.** A pull request is Dan's when its author is one of the accounts `gh auth status` names
  on the Mac. `--author @me` names only the active account, and his pull requests are opened under
  more than one. One opened by any other account, a teammate's in a work repository included, is
  never listed as his, merged or offered. `list` says how many old ones it left out and by which
  account, since such an account can be his on the other Mac (claude-config#5811).
- **Orphaned means older than 2 days.** A session's own work is usually merged within the hour, so
  a pull request 2 days old has outlived its session. Nothing reads whether the session is still
  alive: a long running session working on one past 2 days can find it in another session's list,
  and the merge path still goes through `merge-when-ready.sh`, which waits for green and the
  lessons review.
- **Ready and green merges, and what it changes is not judged.** The first builds sorted a pull
  request by what it changed: a path or a changed line that looked like a safety control sent it to
  Dan. Those word and path rules missed two pull requests that weakened a suite, and with them
  tightened every one of 52 real pull requests waited on him. Asked on 2026-12-08 whether
  `/next-issue` should merge an old pull request it judges safe without asking, Dan answered in the
  picker, in his own words: "I don't think it needs to even judge as safe. if it's ready to merge
  and all checks are green, it can merge". So the merge bucket is a pull request that is not a
  draft, has no conflict with its base and has every check green, whichever session opened it, and
  the helper reads nothing of its changes. Everything short of that is a question to him: a draft,
  a conflict, a check that did not pass or has not finished, a review asked for or missing. Three
  readings stay on the ask side because they are not plainly ready. No check reported at all is
  not every check green, since a repository whose checks stopped reads the same. A conflict GitHub
  has not worked out is read once more and, still unanswered, is not read as none. And a
  description that mentions Dan's sign off holds the pull request for him: that is the author
  saying it is not ready, not the helper judging its changes, and 26 of the 51 real ones say so.
  Prose cannot be read reliably as a sign off given rather than one still to come, so only a line
  of its own that records it, `Dan's sign off: given on 2026-12-09`, clears a mention, and only
  its own (#4718). Measured on this repository on 2026-12-08 under this rule: 51 old, 7 merge, 44 ask
  (26 sign off in the description, 9 a check that did not pass, 8 a conflict, 1 draft), 0 to ask
  about closing. The merge itself is `check <n> && merge-when-ready.sh <n>`, so a pull request
  that is no longer ready when it is read again is not merged, and the watcher hands the merge to
  every merge gate, which judge it as they judge any other. A wrapper that merged inside Python
  would hide the merge from those gates and the merge quiz, so the watcher is run as its own
  command.
- **A session's own pull request waits on its checks, not on Dan.** Minutes after `gh pr create`
  the checks are still running and GitHub has often not said whether it conflicts. For the session
  that opened it (`check --own`, and the Stop hook's `mine`) those are the watcher's to wait on,
  so only a draft, a conflict, a check that did not pass, a review, or a description that waits
  on Dan keeps it from the watcher. One of those is said with what keeps it, for the session to
  put right or ask Dan about.
- **A draft means held only where drafts do not wait for their turn (#5018, phase 3).** Dan's
  decision on 2026-12-19 made every pull request in this repository open as a draft that the merge
  helper marks ready at its turn, so read as before every one of them would be a question for him,
  and a session's own pull request would never reach the watcher. A draft was a hold everywhere,
  and still is in every other repository, so the rule is per repository: the switch
  `.claude/drafts-until-turn.json`, read through `hooks/lib/drafts_until_turn.py`, the one reading
  the opening step and the merge helper ask too (L261). Where it is on, being a draft decides
  nothing and the other rules sort the pull request; a hold for Dan is said in the title or the
  description, and `HOLD_WORDS` reads it there beside the sign off rule. "held" and "hold" count
  only said of the pull request ("this pull request is held", "held for Dan", "hold this until"):
  bare, they were in 57 of the last 100 merged descriptions, about locks, clocks and rules, and
  would have made every draft a question again. Narrowed, they, the other words and the held
  headings matched 27 of the last 400 descriptions, and 9 of the 10 read by hand were pull requests
  held for Dan. A switch that could
  not be read, or that says neither on nor off, is not read as on: the draft is a question, saying
  why. The other way was to stop reading drafts as held everywhere,
  which would have changed what a draft means in repositories that never opened drafts by design.
- **The check reads the repository it is told.** `check` read the pull request of whatever
  repository the command ran in, and the Stop hook's command had no folder, so from another
  repository's checkout it judged that repository's pull request of the same number and the
  watcher merged the named one unchecked. `check --repo` now reads the named repository, with
  whichever of the Mac's accounts can read it, the hook hands the same `--repo` to the check and
  the watcher, and `list` and `offer`, which read only the folder's repository, refuse a `--repo`
  rather than ignore it.
- **Nothing closes without Dan's pick.** The first build closed a pull request when an issue it
  named was closed. That broke his recorded rule (#1767, in the scope modes mod's winddown.ts): he
  would rather merge a pull request than close it, and a closed issue is no proof its work is
  unwanted. It also read too much as an issue: `gh issue view` answers a pull request's number with
  the pull request, so "fixes #n" naming a closed pull request read as a closed issue, one closed
  issue of two was enough, and the year of a date in a branch name was read as a number. So the
  helper holds no command that closes, the numbers read are closing keywords and the ones the
  branch names (read by mod-kit's one reader of a branch, never a second reading kept here), each is confirmed an issue at the issues endpoint, every one has to be
  closed, and the result is a question: `Close pull request <n> unmerged`, the words `offer` prints,
  is the answer the scope modes mod records as his own decision, since it names that pull request
  whatever else the question names (#5207).
- **One old pull request question a picker.** The first build put every ask row ahead of the
  issues, four questions a picker, so 50 rows left the issues no question for a dozen runs. Now the
  issue question always comes first and at most one pull request follows it. The other choice was
  a picker of their own after the issue is picked, which drains four a run but puts a second
  dialog between Dan's pick and the work starting on every run. One a run costs him one more
  answer and nothing else, and the backlog is the triage's job, not the loop's. Which one is
  `offer`'s choice: the one offered longest ago, so a pull request he leaves open comes round only
  after the others, and none can hold the slot.
- **A stacked pull request merges only when the one under it would (#5106, #5207).** One based on
  another open pull request's branch is judged by the same rules applied to that pull request,
  however old it is, since the watcher waits for it to merge first. The sorter and the watcher
  agree on what a stack is: a base that is not the repository's default branch, as GitHub names
  it (so a release pull request from `main` stacks nothing on `main`), and the lowest numbered
  open pull request of this repository from that branch, never a fork's. A base branch no open
  pull request merges is a question, since the watcher stops on it. Dan's decision on 2026-12-15:
  a base another account opened, a teammate's, is a question however green, and the watcher stops
  on it rather than wait hours on someone else's merge. Another account means another login, his
  own other account included (his decision the same day). A base GitHub has not said conflicts or
  not is asked again with the same patience as the row itself before the stack is called not
  ready. The listing already holds every open pull request, so a list asks GitHub only for the
  default branch; `check`, `offer` and `mine` ask for the base branch's pull requests too, and
  anything about the base that cannot be read is a question for Dan, never a merge.
- **The question says what a merge waits on (#5207).** It names what a pull request is stacked on
  when its why does not already, and quotes the first sentence of a held section of its
  description, a heading that starts with words such as `Held`, `Why this is a draft` or `Before
  merging`; list items are sentences of their own. Matching the heading's start keeps out headings
  like `What stays held`, which in this repository describe a guard. Dan's decision on 2026-12-15:
  a held section makes no ready pull request a question; the quote shows only when it is asked
  about for another reason. Those sentences can name other pull requests, so `offer` prints the
  close answer, `Close pull request <n> unmerged`, for every row: the scope modes mod records a
  close as his only when the words he picked name exactly one pull request, and it reads the
  answer before the question. Its own suite holds that those words are recorded.
- **A stack is one question, about its bottom (#5256).** Nothing stacked on a pull request can merge
  before it, so asking about each one of a stack asked Dan the same question several times: in the
  #5106 investigation 6 old pull requests in two stacks were 6 questions. Each kept row records the
  number of the open pull request it is stacked on (`on`), and `offer` follows a row down through
  the rows it is stacked on while each also waits on Dan, to the lowest one, which is offered for
  every row that reaches it, with an `ASK WAITING` line naming how many and which wait on its answer. A
  row stacked on one in the merge bucket, or on one that is not in the list (too young, another
  account's), is the bottom itself. The walk is bounded (`STACK_DEPTH` steps). In a stack that comes
  back round no row finds a bottom, so each is asked about as itself rather than none being asked.
  In a stack deeper than the bound only the rows more than `STACK_DEPTH` steps above the bottom
  find none and are asked about as themselves; the rows within reach still wait under the bottom's
  question. A list kept before rows carried `on` is read whole, each row its own
  question. What may merge is unchanged: this decides only which question is put to Dan.
- **The list is kept, and nothing acts on a kept row.** Measured on 2026-12-08, sorting cost 42 to 91 seconds for 52 pull
  requests, on every `/next-issue` run, while it read each one's changes; reading only issues and
  a second reading of the unanswered conflicts it was 59 seconds for 51. The daily count now keeps each repository's sorted list,
  and `list` says it for 36 hours with its age (under a second). The window is the count's 24 hour
  interval and half again, so one late run does not send every session back to GitHub, and a count
  that stopped does within a day and a half. `check` and `offer` read the pull request again
  before a merge or a question, so a stale row costs one read and is dropped.
- **Told once per pull request, and only its own.** The Stop hook says each open pull request once
  per session. Said at every turn end while a session sees one through to merge, it would be read
  past; one left open anyway is caught by the pickup and the count. It counts a pull request as the
  session's only on its own `gh pr create` call with that pull request's link as the result. The
  first build counted every pr-link record, which is also written on a view, and told a session to
  merge another live session's pull request. Measured on 2026-12-08 on the 400 newest transcripts here: 205
  linked pull requests, 175 opened by the session's own call, none by one of its agents, 30 only
  touched. The call is found after any variables set for it and after `env` or `rtk`: a review's
  scan of 1,072 transcripts found 4 creates missed of 1,404, all written
  `GH_TOKEN=$(gh auth token -u name) gh pr create`, the form the global rules give for scoping an
  account, whose value holds spaces. The call is now found by the shared reader, lib/shell-words.py, the way the push gates read a gh subcommand, which also finds it in a string handed to a shell, behind gh's own flags and behind a zsh precommand word. A read that fails is said at every turn end it fails, in one line, with each gh call
  held to 5 seconds and the reading to 12: the first build waited 40 seconds a turn and said so
  once.
- **Each Mac counts its own list.** The work MacBook's projects are in its own `projects.local.txt`,
  which the sync never carries, so its count reads and keeps its work repositories only there.
- **Where the alert goes.** The alert text follows the Slack alert standard and passes
  `check_alert.py`, but it is shown as a desktop notification when it changes and as a `stuck`
  record in every session while it lasts. This repository has no Slack route, and the drafts only
  gate refuses code that posts, so posting it to Slack is a decision for Dan.
- **Silence means healthy only with a missed run alert.** A clean day writes nothing Dan sees, so
  `stuck` says a count not finished in two days, or never run since install.
- **An alert belongs to the run that made it.** The helper writes its alert only after it has
  counted, so a run that stopped first (no account could be read, or the helper crashed) left the
  alert of the run before in place. Its first line was the one last shown, so the failure was
  shown to nobody. The job now has the helper write beside the kept alert and swaps it in only
  when this run made one; a run that made none removes the kept one, and its failure is what is
  shown.
- **An origin address is never written.** A project whose origin is not a GitHub repository is a
  reason in `failed`, `last-run`, the `stuck` record and the notification, and an origin can
  carry a credential (`https://name:token@host/...`). So the name and token are dropped before
  the address is read, which also lets such a GitHub origin be counted as its repository, and
  the reason says only that the origin could not be read as a GitHub repository.

## A push waits for its own review and scanners, up to ten minutes (#4359)

A push that arrived before the session's own lessons review or whole tree scanners had finished was
refused with nothing found, and sent again through every gate: 95 of 405 refused foreground pushes
in one Mac's session records for the 7 days to 2026-12-03 (39 for the review, 56 for the scanners),
207 minutes inside them before the refusal came. Now the push waits and goes through once they
finish clean. Anything found is refused as before.

- **The ceiling is ten minutes, and one limit rule was lifted for it.** Both are Dan's answers of
  2026-12-09 to the issue's open questions: 10 minutes over 5, and #3662's rule that no budget or
  limit of the scanners gate is raised is lifted for this wait.
- **Each gate's numbers, in seconds, with the margins it had before (settings, not measured).** `pr-review-push-gate.sh`:
  the wait 600 (was 100), the time for waits 620, the stop 630, the registered limit 650 (was 150).
  `scanners-before-push.sh`: the budget 600 (was 140), the hard stop 620, the registered limit 640
  (was 180). The stop stays 20 seconds inside the limit in both, for the time before the gate's
  own clock starts, and each gate's suite holds its numbers against `settings.hooks.json`.
- **Out of time has words of its own.** Every refusal of these two gates for time opens by saying
  it is out of time and not a finding, so nobody goes looking for something to fix where nothing
  was read: the wait's ceiling, each gate's hard stop, and the scanners gate's wait for this Mac's
  turn at the scan. A stop that came just as the run ended, with the run's answer lost, keeps its
  own words, because that run may have refused for a reason of its own. The review before pull
  request gate shares the library and keeps its words too: it is no push wait.
- **Nothing is written while a gate waits (measured 2026-12-09).** The first build wrote a line to
  the gate's standard error every 30 seconds with the time gone, and it was taken out. One headless
  run of Claude Code 2.1.340, whose only hook was a throwaway PreToolUse hook that wrote a line,
  waited 15 seconds, wrote a second and exited 2, called that hook twice. Both times Claude Code
  read the first line as it was written and passed it to a client asking for hook events (0.97 and
  0.98 seconds after it was written, 14 seconds before the hook ended), and both times the refusal
  handed to the session was every line the hook had written, in order. So a ten minute wait would
  have put about 20 lines about time in front of "Out of time, and not a finding", or in front of a
  finding. What the terminal draws for a person while a hook runs was not measured: a headless run
  has no screen. What a person sees while a gate waits is therefore the registration's status
  message, which names the ten minutes. No count of the time gone is shown: the one route a hook
  has for it, its standard error, is the route that ends up in front of the refusal.
- **A gate killed outright does not leave its run going (the numbers are settings, not measured).** Each gate's stop timer slept to the stop
  before it looked for its gate, so a gate killed with a signal it cannot act on left its run to
  poll on to the end of its waits, in the scanners gate holding this Mac's turn at the scan for up
  to 600 seconds. Now the timer looks for its gate four times a second, and once the gate has gone
  it ends the run the way the stop does and ends itself. In the review gate that is the run's
  shell killed and a hangup to its group, so a review started under nohup goes on; in the scanners
  gate it is the run's group killed, and a scanner in a session of its own goes on. Scanners such
  a gate had started without a key are not stopped by the timer. Since #4809 each one is recorded
  in the gate's state folder under a run key naming the gate run (its pid and start time), and the
  next push stops those whose gate run has gone before it starts its own.
- **What the longer wait costs (the limits are settings, not measured).** A foreground push blocks for longer. A scanner that fails beside
  one still running is said when the slow one finishes or the budget ends, which was 140 seconds at
  most and is now ten minutes at most. Ending the wait early on a failure was left out: which exit
  codes are failures is decided in the read back, after lock refusals are retried.
- **Not verified by the builder.** `test-gate-budget.sh` was seen to fail before each change to
  the library and pass after it, on 2026-12-09: 3 rows failed for the timer that looks for its gate
  (48 passed), and all 51 pass now. The rows this change added to `test-pr-review-push.sh` and
  `test-scanners-before-push.sh`, the scanners gate's own row for a gate killed outright included,
  were not run by the builder: two hooks refused a builder subagent running either suite, one
  reading the first suite's fixture Swift files as a screen change and one reading the second
  suite's fixture pushes as pushes it could not place. CI runs both.

## The two review gates end their own run before Claude Code's limit does (#4715)

On 2026-12-08 `review-before-pr-gate.sh` was ended twice at the 60 seconds its registration allows,
and Claude Code refused the opening with `timed out; blocking because onFailure is "block"`: a
refusal with no reason, which the one allowed resend then met again. The same payload took 100
seconds at a load average near 110 and 1.2 to 3.0 seconds at 55, so the gate's own work is short
and its run time is the Mac's. `pr-review-push-gate.sh` waits by design (150 seconds allowed, a
wait of 100 inside it), so the same load takes it past its limit the same way.

- **Out of time is still a refusal, now with a reason.** Each gate keeps three numbers counted from
  its own start, set in each gate as `GB_BUDGET=40` and `GB_BUDGET=620` for what its waits may use,
  `GB_STOP=45` and `GB_STOP=630` for the stop, and `GB_LIMIT=60` and `GB_LIMIT=650` for the
  registered limit (the push gate's were 120, 130 and 150 until #4359, above), which a suite row
  reads out of `settings.hooks.json` and holds
  the gate's number to. At the stop the gate refuses in its own words: the step it was in, how
  long it had run, and what to do next. Neither gate lets the call through. Whether a gate that
  ran out of time should pass with a note is the issue's first open question and Dan's decision,
  so nothing here makes it.
- **One library, `lib/gate-budget.sh`, read by both.** A gate that cannot load it refuses and names
  it, as for any other library it reads with.
- **The run is a function in a subshell, never the gate started again.** `scanners-before-push.sh`
  (#3357) keeps its stop by running itself a second time, which reads the payload and loads every
  library twice. Here the first shell has already read the command, so the rest of the gate runs
  as a function in a background subshell with its output in files, and the first shell waits on
  it. The wait is the shell's own, which a signal interrupts, and a small timer process sends that
  signal at the stop. A pass or a refusal that finishes in time is relayed as it was, with its
  exit code.
- **The run is a process group of its own, and the group is sent a hangup, never a kill.** The
  first build ended only the run's shell, so a step that never came back (a `gh` with no timeout,
  which is the step the stop exists for) stayed behind, one more for each attempt. Now the run's
  shell is started under job control (`set -m` for that one start, which works in bash 3.2 with
  no terminal, measured) and so leads a group; the run switches job control off again, so what
  it starts stays in the group. At the stop the shell is killed and the group is sent HUP, then
  CONT for anything the terminal had stopped. `lib/pr-review.sh` starts a review with `nohup`,
  which ignores a hangup, and `ai-review-run.py` leaves an ignored hangup ignored, so the review
  goes on for the next attempt. A kill of the group, which is what the scanner gate does because
  everything it starts is its own, would end that review. Two costs, both known: the subshell in
  `pr-review.sh` that waits on a reviewer to clear its phase record and its input is not under
  `nohup` and ends with the group, leaving what a killed runner leaves, which readers already
  disbelieve and the next review sweeps; and a process that handles a hangup itself, or that
  moved to another group or session, is not reached.
- **A missing library refuses, and the override is read as it always is.** With
  `lib/gate-budget.sh` gone the push gate has still read the command, so it asks
  `mt_push_gate_scope` and passes only `SKIP_PR_REVIEW=1` set in front of the push, with the
  notice to Dan. The first build passed any payload that held those words anywhere, in silence.
- **A run that had already refused is not refused twice.** The review before PR gate writes a
  ledger line after it prints a refusal, under a bound of its own. A stop that came during that write
  printed the run's refusal and then a second one saying nothing was judged, and wrote a second
  line. The run now marks a refusal as made (`gb_refused`) between printing it and the ledger
  write, and a stop after the mark passes on what the run printed and exits 2. The write the
  run had started ends with the group, so one opening leaves at most one line.
- **The stop starts only once the command is known to be an opening or a push.** Every Bash call
  reaches these gates, and nearly all leave at the first test. Starting the supervisor before that
  would put a temporary folder and two processes on every call. So the reading of the command
  itself stays bounded only by Claude Code's limit, which the README says with its measured sizes.
- **A wait that was cut never passes as a record that is behind.** `review-agents.py judge
  --within <seconds>` gives the wait for the call what is left of the gate's time. A call not in
  the record after a full wait is the measured case "behind", which passes (#4585, #4653). The
  same absence after a cut wait says nothing, so it is RECORD NOT READ and the opening is refused.
- **What the stopped run had printed is passed on.** A run stopped while writing its answer had
  something to say, so the refusal at the stop comes with whatever the run wrote to its error
  output.
- **The suites end time on a condition.** Under `HOOK_TESTS_RUNNING=1` each gate reads a shorter
  budget and the path of a file whose presence is the stop. A row holds a step open with a stand
  in, writes the file, and asserts the answer, so no row waits on the clock or depends on the load.
  Without the marker both settings are ignored, which a row asserts.
- **The stop by the clock has rows of its own.** A row that brings the stop with a file never runs
  the line that works out the moment to stop at, so a library that counted from the wrong start,
  or never stopped, kept every gate row green. `test-gate-budget.sh` drives the library with a
  stand in for a gate, in four cases. One has the shell's clock (`SECONDS`) set past the stop
  before the run starts, where the stop is due at once. Three wait on time: one across two real
  seconds, which runs the timer's wait to its moment, and two across three (#5819), one with a
  start that takes a second and one with a `date` that answers a second late, where the stop must
  not come a second early. The first two fail on a copy whose stop is far off, and the first on a
  copy that counts from the run's start (`GATE_BUDGET_UNDER_TEST` names the copy).

Measured on 2026-12-08 at a load average of 12 to 14, nine runs each way taken in turn, twice: an
opening that passes took a median of 0.34 s before and 0.35 s after, a push that passes 0.33 to
0.34 s both before and after. Measured again on 2026-12-09 with the run in a group of its own, at
a load average near 20, the same way: an opening took 0.36 and 0.39 s before and 0.40 and 0.39 s
after, a push 0.36 and 0.37 s before and 0.39 and 0.38 s after.

Not done, and not measured. No stop was reproduced under real load: the rows bring it on with a
held step. Where the 100 seconds of 2026-12-08 went (the gate's own work or a lock another
session's hook held) is the issue's second open question and is still open; the step named in the
next such refusal is the first reading of it. The scanner gate keeps its own copy of the stop, and
of the other blocking gates only the duplication check has one (#5147, below): moving the rest
onto the library is a wider change that waits on Dan.

## The duplication check ends its own run before Claude Code's limit does (#5147)

On 2026-12-14 a push on the work MacBook was refused twice with `[command hook 7]: timed out;
blocking because onFailure is "block"` while other sessions ran suites there. Read on the personal
MacBook the next day, hook 7 is `check-duplication.sh`: Claude Code numbers the Nth distinct
command line of the event across every matcher, a rule fitted to labels kept in transcripts beside
output that names its hook. That it was this hook on the work MacBook is inferred, because no
transcript on the personal MacBook holds the refused call.

- **The limit is 180 seconds, and the check stops itself at 170.** The 60 it had came from one
  reading of 1.45 s on a quiet Mac. Its work is two whole source trees unpacked and `python3`
  started for each reading, so its time is the Mac's: 0.70 to 0.77 s for a clone of 95 to 114
  source files at a load average of 15 to 25, and 11.5 s for the slowest of 44 copies started at
  once. No run past 60 seconds was reproduced, so 180 is a setting, not a measured edge.
- **It reads the library the review gates read.** Once the command is known to push, the rest of
  the check is the function `compare_push`, run by `gb_supervise` as the entry above describes.
  The check has no wait of its own, so `GB_BUDGET` is set and never cut to.
- **Out of time refuses, and offers no override.** The check passes with a notice when git cannot
  be read, and it still does. A run that did not finish is different: nothing says the comparison
  could not be made, only that it was not, and the same push sent again is judged. The refusal
  says so and leaves out `SKIP_DUPLICATION_CHECK=1`, which is for a copy that cannot share code.
  The library calls the same function when the stop came just as the run ended and bash lost
  the run's exit code. The comparison may have been made then, so the refusal says the answer
  was lost and that it cannot tell whether a copy was found, never that nothing was compared.
- **The stopped run's folder is removed by the shell that stopped it.** A killed run fires no
  exit trap, and it had been unpacking two source trees. The run writes the folder's path where
  the first shell reads it, and the removal is started after the refusal is said and never
  waited for: waited for on a Mac that busy, it could outlast what is left of the limit and lose
  the refusal. It is started by a subshell that ends at once, so it is never the hook's own
  child: bash 3.2 can drop what a shell prints after a child it never waited for exits, which
  `test-unwaited-children.sh` refuses.
- **A check ended by a signal removes the folder too.** The helper that judges two readings
  (#3739) ends the second run with a TERM and a kill one second later, and the library's trap
  for that ends the run without calling the gate's stop function, so the two unpacked trees
  stayed in the temporary folder. The library now calls a function the gate names in
  `GB_ON_SIGNAL` once the run is ended. It empties the name on loading, so it is the gate's to
  set and never the environment's, and a gate that names none behaves as before. The check
  names the same removal its stop uses, not waited for, since a kill can follow within the
  second. It makes no refusal of its own there: whoever ended it answers. (Bash may
  still write its line about the run it saw killed, which the library closes standard error for
  at the stop and not on this path.)
- **A missing or older library refuses a push by name**, as for the review gates, and a command
  that pushes nothing passes as before. Older is a copy that does not empty `GB_ON_SIGNAL`,
  under which a run ended by a signal would leave its folder with nothing said.

Not done, and not measured. The stop was not reproduced under real load: section 12 of
`test-check-duplication.sh` brings it on with a `git archive` held open. The 10 seconds between
the stop and the limit are a setting. A command with two readings (#3739) runs the check once for
each. The first run counts its 170 seconds from its own start, which is later than the hook's by
however long the helper took to start it; the second is given what the first left less 3
seconds and is ended there by the helper. Whenever the first run took more than 7 seconds, that
comes before the check's own stop (180 less 3 less 170), and the refusal is in the helper's
words, which name the check and say to write the hidden command on a line of its own and send
the whole command again. So on a two reading push on a busy Mac the check's own refusal, with
its advice to send the same push again as it is, is not the one seen. A check killed outright
(the helper's kill landing before the removal starts, or Claude Code's limit) still leaves its
folder.

## The merge line starts from a recorded baseline: what phase 0 measured (#4769)

Phase 0 of the merge line (#4769, merged as #4799) built the measuring: the merge helper writes a
timing record for each run, `tools/merge-gap-report.sh` splits each gap between merges into its
parts, and `merge-ahead.sh price` prices billed CI minutes per merged pull request. This entry
records what that measuring read when it was run, and what each reading decided, so phase 5
(#4773) is judged against figures that are written down. The figures are in three places:
this repository's own numbers (posted on #4769 on 2026-12-09), the work MacBook's merge gap
baseline (posted on #4769 on 2026-12-10, the comment is the full record), and the work MacBook's
settle wait count (recorded on #4834). The work repositories are named A to M as the comment
names them, never by their real names, and a letter here is the same repository in every table
below but is not matched to any letter in another record.

- **This repository, 231 merges over the 10 days to 2026-12-09.** The median wait from a pull
  request being ready to its merge was 43 and 55 minutes in the first two windows, and 28 and 26
  minutes after CI was shortened (#4355). Of that, CI is about 9.5 minutes, the time after CI
  about 7 minutes and the time before the merged head's run about 6 minutes; the runner queue is
  2 to 3 seconds. A settle wait followed a turn taken back after losing it in 1 of 81 cases, and
  followed a turn taken from the line in 26 of 81. The squash tree equalled the merged head's tree
  in 229 of 231 merges. The estimated floor with a tree built ahead is about 10 minutes per merge
  on its real head, plus what remains of the time before the run (an estimate, not a measurement).
- **What it decided.** Dan decided the phase 0 gate on 2026-12-09: build phase 1 (#4770) only.
  The depth 2 line (#4771 to #4774) waits for the work MacBook's numbers below and the spend limit
  they set. The second figure above, a settle wait after a turn taken from the line, is where
  phase 1's own merge settle skip acts.
- **The work MacBook's baseline, read only, 2026-12-10.** The merged pull requests in the last 60
  days came to about 4,600 across the repositories that Mac's helper merges in, over the report's
  2,000 limit, so the fetch and the report used a window of 30 days in 4 windows of 7.5 days,
  covering Nov 10 5:07 AM ET to Dec 10 5:07 AM ET. A "waiting" pull request counts from when it
  was opened, so every busy gap (2 or more waiting) and its median is an upper bound. Price per
  merged pull request is billed minutes over whole prices only, and is the R4 baseline.
- **Pricing was not complete, and the record says where.** The fetch ran 9 times, once more after
  each hourly GitHub rate limit reset, and the last 7 runs each left the same repositories with
  something unpriced. At the end that was 3 pull requests whose run jobs GitHub answered with a
  server error (HTTP 502), and 10 left out as priced while a run was still going. In the windows
  that had any, jobs priced on a guess were 1,367 in repository F's third window, 2,719 in
  repository M's third, 63 in repository H's third and 21 in repository L's third, so those
  windows' price figures lean on the guess more than the rest.

Median busy gap and median billed minutes per merged pull request, by window, for the
repositories that had a busy gap. Both are the report's own spread lines, over the windows that
had one. Repositories B, E, G, J and L had no busy gap in any window and are left out of the
table; their merges and prices are in the comment.

| Repository | Merges in each of the 4 windows | Median busy gap, range over windows | Billed minutes per merged pull request, median of each window, range | Read over |
| --- | --- | --- | --- | --- |
| A | 284, 180, 168, 199 | 15m 18s to 36m 48s | 97.5 to 303 | 2026-11-10 to 2026-12-10 |
| C | 3, 6, 2, 1 | 19m 51s (1 window) | 0 to 5 | 2026-11-10 to 2026-12-10 |
| D | 18, 13, 4, 10 | 11m 06s to 2281m 30s (3 windows) | 0 to 15 | 2026-11-10 to 2026-12-10 |
| F | 143, 95, 63, 223 | 16m 38s to 46m 25s | 142 to 243 | 2026-11-10 to 2026-12-10 |
| H | 5, 18, 21, 11 | 14m 15s to 130m 01s (3 windows) | 14 to 27 | 2026-11-10 to 2026-12-10 |
| I | 1, 1, 3, 62 | 21m 43s (1 window) | 22 to 72 | 2026-11-10 to 2026-12-10 |
| K | 104, 20, 3, 3 | 43m 49s to 3019m 54s | 59 to 97 | 2026-11-10 to 2026-12-10 |
| M | 136, 81, 116, 126 | 14m 33s to 27m 03s | 95 to 150 | 2026-11-10 to 2026-12-10 |

- **Where a busy gap goes, in the four repositories with the most merges, 2026-11-10 to 2026-12-10.** The median runner
  queue is 2 to 3 seconds in every window except repository F's third (6m 24s) and repository M's
  third (5m 04s). CI is the largest measured part of a busy gap: repository A 9m 42s to 22m 19s,
  F 6m 31s to 15m 50s, M 9m 35s to 12m 21s, K 25m 46s to 41m 17s, by window. The time before the
  merged head's run reaches 7m 22s in A's fourth window and 19m 20s in F's first. The squash tree
  equalled the merged head's tree in 196 of 199 merges in A's fourth window, 205 of 223 in F's
  fourth and 124 of 126 in M's fourth. Main went red after the merged head had passed in
  29 of the 198 merges read in A's fourth window and 11 of 63 in F's third; in the others it was 0
  to 4 in a window.
- **What it decided: the spend limit.** For one of the two work repositories, Dan set the spending
  brake level on 2026-12-09 at 353 billed CI minutes per merged pull request, the highest whole
  UTC day before the line (recorded on #4772, where the brake is built). Its average over
  2026-12-07 to 2026-12-09 is 315.43, with days from 286 to 353, priced with `merge-ahead.sh
  price --source billing`. The brake level is the highest single day, so it sits above that
  repository's average by design.
- **The jobs price matched GitHub's bill where it was checked (on #4799, merged 2026-12-09).** On one day for two
  private repositories the jobs source gave 37 of 37 minutes and 667 of 667 over 90 jobs.
- **Settle waits: 37 in 247 helper runs, 165 minutes in all (recorded on #4834, filed 2026-12-10).** The work
  MacBook's count of the merge helper's waits for the base to settle, which is the wait phase 1's
  skip of its own merges would remove: 37 waits in 247 runs is about 15 percent, averaging under 5
  minutes a wait. The note that relayed the count also said fewer than 1 in 10 runs waited, which
  those two figures do not bear out, one more reason to measure again as below. It decided that
  `settle-exempt` does not matter enough to build, so it was left out of phase 1 (#4829), as phase
  1 had planned: "built only if Phase 0 shows it matters". The comment on #4769 also holds that
  Mac's kept output counted per repository (runs, settle waits, and what followed them), with
  repository letters ordered by runs and not matched to the report's. Its totals differ from the
  37 waits and 247 runs, and the two counts were not reconciled before this record was written, so
  re-measure before building `settle-exempt` on either.
- **Not measured, so not claimed.** The time the timing record adds to the merge helper's suites
  was not measured on a quiet machine, and phase 0's full `run-all-tests.sh` first ran in CI. How
  far the jobs priced on a guess, and the 3 and 10 left out, move each window's price was not
  measured.
- **Phase 5 reads these figures.** After 50 merges per repository the gap report is run against
  this baseline with its spread (#4773), so a change is judged against the range across windows,
  not one window. A repository with merges in only one or two windows (B, E, G and J here) has
  too few windows for a spread to compare with.

## The merge helper updates or reruns past a red only when the pull request did not cause it (#4777)

`merge-when-ready.sh` stops on a behind head whose run already has a failed job (#4604), because
an update cancels that run and spends a new one before the same red shows. That stop also caught
reds no commit on the branch could fix. Counted from this Mac's merge logs on 2026-12-10, 3 of the
5 such stops between Dec 9 6:11 PM ET and Dec 10 2:55 PM ET were suites the pull request did not
touch, with main green (#4792, #4797 and #4801, all the drafts gate's timing case), and #4303 on the
work MacBook was a fourth; each needed `gh pr update-branch` by hand.

- **The suite comes from a note, never the log.** The runner writes one annotation on a red CI job,
  titled `Suites failed`, one entry a line: each failed suite, FLAKY where its recheck passed, and
  anything else that made the run red under a name of its own, a suite the run's backstop stopped or
  never started included: that job ran out of time, which says nothing of the suite (#5668). The fan in, red only because a part
  failed, carries `Suites failed in another job`. Both titles and the line format have one home,
  `lib/suites-failed-note.sh`, which the runner writes through and the helper reads through, and
  `tests/test-ci-workflow.sh` holds the workflow's copy of the second title equal to it. A log's
  wording changes with the runner; an annotation is read through the same call the helper already
  makes for what the checks did not test.
- **Every condition must hold, and anything unread is no.** Every failed job failed (not timed out,
  not failed to start), has exactly one failed step, and carries a note; the run's latest attempt
  has no job timed out, and no job canceled for any reason but the one below; every note names
  only suites; main's latest finished run of the workflow passed (a canceled or skipped run is
  passed over); the pull request touches none of the suites, by the same rule the untested step
  uses (`lib/touched-suites.sh`) against the head's tree; every library those suites source could be
  read there; it changes or deletes no library nearly every suite sources, nor one such a library
  sources in turn, which the pick chooses no suite for; and every file it changes or deletes is
  one a suite could name. A file the rule gives no key, such as `DESIGN.md` beside
  `payload/skills/production-ready/DESIGN.md`, leaves what the change touches unread, so it stops.
  Main is judged by its run's conclusion rather than suite by suite, so a main red in some other
  suite stops too: stricter than needed, and the reading is one call.
- **A canceled job.** A job canceled because a newer run of its concurrency group superseded it is
  not a stop. Dan chose this on 2026-12-10 at 9:43 PM ET, answering whether such a cancel should
  count as not blocking: "Yes, concurrency cancels only". It is told apart by GitHub's own note on the job,
  `Canceling since a higher priority waiting request for <group> exists`, as on #4797's run
  48456930467, never by how long it ran. Any other cancel stops, and so does one whose notes also
  say it exceeded its maximum execution time.
- **A timed out job.** A reviewer noted that a job reaching its time limit may report CANCELLED
  rather than TIMED_OUT. No job in the last 99 finished tests runs reached its limit (read on
  2026-12-10), so this was not measured, and settling it needs a deliberately timed out probe
  run, which was not started. The rule does not depend on the answer: TIMED_OUT stops, and so
  does a canceled job without the superseded note or with a time limit note.
- **One update and one rerun per pull request, at most.** A red misread as untouched costs a run
  for each pass. So a pull request gets one update past such a red and one rerun of its failed
  jobs (`gh run rerun --failed`), and then stops as before. Each pass is recorded before it is
  sent, under `~/.claude/state/merge-untouched/<owner>/<repo>/<pr>`, where a restart or a later
  run of the helper reads it, and a record that cannot be read or written is no pass. That record
  is this Mac's own, never synced, so a helper on the other Mac has passes of its own. A rerun is
  also refused unless GitHub, read just before it, shows the run finished on its first attempt,
  which a helper on either Mac reads alike. A red that comes back is left to
  `block-red-merge.sh`, which stops it as before. The rerun can turn an intermittent real failure
  green; the FLAKY mark and the record below keep it visible.
- **Its own file.** The rule and its passes live in `lib/merge-untouched-red.sh`, which the helper
  sources. The command reader leaves a script over `SCRIPT_MAX_BYTES` (256 KiB,
  `lib/shell-words.py`) unread, and a script that runs a helper it cannot read is not seen to
  merge, so `test-merge-helper-sources.sh` holds the helper under that size.
- **Counted.** Each update or rerun past such a red is a line in the run's merge timings record
  (`untouched_red`: kind, time, head, runs and suites with their FLAKY marks).
- **What it cannot see.** A suite that reaches changed code without naming it reads as untouched,
  as it does for the untested step. The cost is bounded by the passes above: at most two extra
  runs per pull request on each Mac whose helper takes it (the update's and the rerun's) before it
  stops, and the merge still needs green.

## The merge line tests one pull request ahead, and only the line's own runs are stood on (#4772)

Phase 4 of the merge line builds the ahead test at depth 2: while one pull request holds the turn,
the helper next behind it tests its own pull request on top of the holder's on top of main, so when
the holder merges and the next one is updated, its real run finds its tree already passed. What was
decided, and why:

- **Only the run next behind the holder, only for the merging account's own pull request.** An
  update dismisses a teammate's approval, so time saved on someone else's pull request could not
  land, and two helpers both building ahead would spend twice for one saving.
- **Built on GitHub, ledger first.** No checkout is made. A ledger entry is written before each
  write it records (the branch, the merge, the dispatch), and the tree's hash covers main's tip, the
  ordered pull requests and heads and the workflows, so any step can run again and arrive at the
  same branch. The tested commit has exactly two parents, the holder's head then the waiting head,
  no ref outside `merge-line/` is written, and no run is started on a pull request's head.
- **It starts as soon as the holder's head holds main's tip, in parallel with the holder's own
  run**, not once that run is green: the holder writes a hint beside its ticket when its head is
  current, and the waiting helper ticks at once on it, besides its look at GitHub every ten minutes.
  The plan's two minute look for the next in line was not built; the hint gives the same start
  without the extra reads.
- **A red ahead run is reported only in the helper's status line and the issue spool** (#4772):
  never in a pull request comment, which teammates would read as their change failing
  when the fault may be in either pull request. The waiting pull request keeps its place, and its
  own run decides.
- **A push to main may stand on the ahead run** (#4772): after a hit, the pull request's
  own run stood on the ahead run and uploaded no record of its own, so without this every merged
  hit would run in full on main and spend what the hit saved. One hop and never two (a run that
  itself reused is never stood on), and only a run an account in main's switch started, and never
  ran again, on a `merge-line/` branch.
- **An ahead run is stood on only when it was built on the standing run's base** (#5018). A run by
  hand has no pull request base, so the step that runs each changed suite section alone read its
  change from its commit's first parent. The helper therefore asks for a merge of exactly two
  parents whose first parent holds the tree of the base of the run that would stand on it, the
  one that run's own such step would read (`REUSE_BASE`). Trees are compared, never commits: the
  line builds on the head of the pull request holding the turn, and main after its squash holds
  the same tree under another commit. The base is the event's, not the first parent of the merge
  GitHub tested, so a pull request whose head is behind main is handed an older commit of main
  and runs in full: the careful side, and never the line's own case, which follows an update.
- **The brake is net, per merge, from this Mac's ledger.** It judges the line's own cost (its ahead
  runs and any full push after a hit, less what real runs skipped) per merged pull request against
  a tolerance, 0 unless the switch says, never total CI spend. **Open:** the level Dan set on
  2026-12-09, 353 billed CI minutes per merged pull request (above), is a total spend level for
  one work repository and is not yet restated as a net tolerance per runner type, as Dan's comment
  on #4772 asks; until it is, the brake trips on any net spend. A ledger or merge record it cannot
  read, or a run whose price could not be read, keeps the line off and is said and noted, never
  counted as nothing spent; a price not taken yet is no fault.
- **A repository's switch can turn the brake off, and only by saying so** (#5018, Dan on
  2026-12-12: "Add an off setting in stage two"). In a public repository every run prices at
  nothing, so the brake could never trip there and could only hold the line on a run it failed
  to price. `"brake": "off"` skips the judgment and a brake already standing; any other value in
  its place is a malformed switch that starts nothing, so a misspelling fails toward no ahead
  test, and an installed script older than the setting reads `"off"` the same way. To honor the
  setting over a brake already standing, a tick reads the switch before it answers for one, which
  costs one read where a standing brake used to cost none.
- **The sweep deletes only what nothing can read again**, and the other Mac's branches only by age
  past a run's time in line, its deadline and the longest turn together, plus an hour.
- **The missed run detector counts only this Mac's helper merges** (its merged ledger), so the other
  Mac's merges never count as misses; outside moves and correct declines are tallied by name.
- **The helper's part of the line is a file it sources**, `hooks/lib/merge-when-ready-line.sh`. The
  merge guard tells a copy of the helper from the helper by reading the copy's text, and reads no
  script past `SCRIPT_MAX_BYTES` (256 KiB, set by the code), which the helper passed with this
  work. `hooks/test-merge-helper-sources.sh` holds the helper under that size.
- **Every GitHub call the line makes keeps the allowance floor (#4841) but the two a merge needs
  first**: the switch and the sweep's list of the line's branches, the two reads the bulk scan
  (`tools/gh-bulk-scan.py`) exempts, since a merge makes them before anything else. The rest
  (tick, at-turn, after-update, the sweep's reads, cancels and deletes) is held, since the merge
  never waits on it: a held tick starts no run, a held at-turn updates the pull request without
  the test, a held after-update is asked again at the next look and is no fault of the line, and a
  held sweep leaves what it would clean up for a later sweep. Taking any of them off the floor
  would be a direct read the scan refuses until it is entered in its exemptions.

## A pull request is tested on GitHub once, at its turn: drafts until then (#5018, phase 3)

Counted on 2026-12-21 after phase 2, a pull request here was still tested 1.68 times on GitHub, and
its first run was cancelled on 7 of 19, every one by the update that brought main in. Dan's
decision of 2026-12-19: pull requests open as drafts, the opening check's local run is what a
reviewer reads before the turn, and the helper marks the pull request ready at its turn. Phase 2
already skips a draft's suites and keeps the `tested` status off it, so the merge button cannot
merge one untested.

- **Ready after the update, never before.** At its turn the helper first brings a draft behind main
  up to date, which starts no suite since it is still a draft, and only then marks it ready. Marked
  ready first, the update would cancel the run that marking it ready started, which is the first
  cause the 2026-12-21 count found.
- **One predicate, three readers.** The opening step, the helper and the old pull request sorter
  each act on whether a draft means "waiting for its turn" or "held". They read one switch through
  one file, `hooks/lib/drafts_until_turn.py` (L261), so a repository is never read one way by the
  helper and the other by the sorter. The switch is a file of its own on the default branch, not a
  key of `.claude/merge-ahead.json`, which the reuse decision reads as an input: drafts need no merge
  line, and a change to them should not restart every reuse.
- **A failed read is not off, and neither is a broken file.** Off makes every draft a held one,
  which in a repository whose drafts wait for their turn would stop every merge there as a hold and
  send the session to mark the draft ready outside its turn. So a read that failed, and a file that
  is there but says neither on nor off (empty, not JSON, no `enabled` set to true or false), stop the
  helper, naming which, and make the sorter ask, saying why. Only a missing file is off.
- **Marked ready only at its turn.** A run that cannot take a turn goes on without one, which never
  reaches the draft's turn, so where drafts wait for their turn it stops instead of marking it ready.
- **A draft base is held by its conflict or its red check first.** The base pull request's hold is
  named conflict first, then a failed check, then a draft. Named draft first, the switch would clear
  a conflicting or red draft base and the stacked pull request would wait hours on a base that
  cannot merge, the wait #5106 stopped.
- **The helper still stops on a draft where drafts mean held.** A draft was the way a session held
  a pull request for Dan (1 of 51 old pull requests on 2026-12-08), and the helper's stop on one is
  part of that hold. Marking any draft ready wherever the helper runs would have released those.
- **Gates unchanged.** Nothing refuses a pull request opened ready where the switch is on, and the
  merge line's ahead test still refuses a draft. Both change what a gate or the line allows, so they
  were put to Dan: on 2026-12-21 he chose to enforce drafts in a follow up (#5605) and to keep the
  ahead test's draft clause as it is.
- **The opening gate enforces it (#5605).** `review-before-pr-gate.sh` refuses a `gh pr create`
  that opens no draft where the switch is on, and where the switch cannot be read. It asks before
  the opening check and the reviews, the first step that can answer (L667), and starts nothing for
  a head whose opening will be run again. The two refusals are cases of their own (`OPENS READY`,
  `SWITCH NOT READ`) and not `RECORD NOT READ`, whose sentence is about a review that could not be
  judged (L11). A draft is passed with nothing read, so `--draft` is always a way on, and the
  switch costs a call to GitHub only for an opening that is no draft and for a `gh pr ready` that
  marks a pull request ready for review (#5014). A `gh pr ready --undo` or `--help` asks nothing.
- **The gate's read of the switch runs on the gate's time.** The reader's wait for a gh call
  (`READ_SECONDS`) is longer than the time to the gate's stop (`GB_STOP`), so a gh that hung ended
  as the stop's `RECORD NOT READ`, whose sentence is about a review. The gate now hands the reader what `gb_left` says is left of the time
  it gives its waits (`--within`), shared by every gh call of the read, so a hang is the reader's
  own `unread` and the gate's `SWITCH NOT READ`. The number is read from the gate's budget and not
  written into the reader, so the two cannot drift apart. The stop stays as the backstop.
- **An opening in the browser is told to drop `--web`.** gh refuses `--draft` with `--web` (the
  words are in gh 2.89.0), so "add `--draft`" would name a command gh refuses (L111). The refusal's
  next step for such an opening is the draft without `--web`, then `gh pr view --web`.
- **A 404 is no switch only for an account that can see the repository.** The helper and the
  sorter have read the repository as their account before they ask, so for them GitHub's 404 on the
  file means no file. The gate has read nothing, and GitHub gives the same 404 for a repository the
  account cannot see, which would read every repository of another account as off. So its
  read (`--any-account`) confirms the repository answers before it believes a 404, and tries each
  other account gh is logged in as when the active one is refused. The account a command names
  (`GH_TOKEN=$(gh auth token -u <login>)`) is not parsed out of it: the switch belongs to the
  repository, so any account that can read it gives the true answer, and a reading of the command's
  own account would have to follow every way a shell can set one.
- **No exemption for the sync, because none is needed.** The gate judges commands a session hands
  to Bash, and the sync's `gh pr create` is run by `claude-sync` itself. An exemption keyed on what
  a sync pull request looks like (its `sync/` branch, its title) would be one any session could
  write, so the gate holds none and a session's own command in the sync's words is refused.
- **A word the shell expands is trusted only as a value.** Sessions pass a title and a body by
  substitution, so refusing every `$` would refuse the ordinary opening. A word that expands where
  gh reads a flag can undo `--draft`, so there the command is read as one that may open ready.

## One turn to merge for both Macs, as a lease on GitHub (#5018, phase 4)

Counted on 2026-12-22 over the last 60 merged pull requests: 127 test runs, 2.12 a pull request, 67
extra. The work MacBook merged 32 of the 60, only 3 of them sync pull requests, and merges from the
other Mac alone put a pull request behind main under its test in 16 of the 67 (24%), up to 25 (37%)
counting runs both Macs moved. The turn of `lib/merge-turn.sh` is per Mac, so it could not see
those. Dan's decision of 2026-12-22, by picker: one turn for both Macs, kept on GitHub, taken by
every merge helper and by both Macs' syncs.

- **A ref, moved only by conditioned pushes.** `refs/merge-turn/lease` names a commit whose message
  is the lease. git's `--force-with-lease` with an explicit expected value is checked by the
  receiving side under its ref lock, which is the compare and swap the turn needs: create only if
  absent, replace only if unchanged, delete only if still one's own. REST's ref update has no
  expected value (a force update would let two takers both win), and the git protocol spends none of
  the hourly API allowance that merges share. A refused push is judged by reading the ref again,
  never by git's words, so a lost race and a failure to write are told apart from the state.
- **Lapse judged by each reader on its own clock.** A lease carries its holder's lease time, and a
  reader treats it as lapsed once it has seen the same commit for that long, counting from its own
  first sight, kept per Mac so a later run on the same Mac keeps it. No time the other Mac wrote is
  compared with this Mac's clock, so clock drift between the Macs changes nothing; the cost is that
  a reader that starts late waits a whole lease time from its first look. The holder renews every
  minute, a tenth of its ten minute lease, so only a Mac that stopped loses it, or a run in one
  step longer than the lease (#6032).
- **After this Mac's turn, before the update.** The local queue still orders the runs of one Mac
  (fair, first come), and only its holder asks GitHub, so a line of waiters on one Mac costs one
  reader of the lease. Taken before the update and the ready, so neither Mac updates or starts a run
  while the other's is under test. The deadline starts once both are held, as it started at the
  local take.
- **Fail loud, bounded.** A lease that cannot be read is never free; three failures in a row stop
  the run. A renewal that finds the lease taken over makes the run wait again, and the renewal just
  before the merge must succeed. Giving it back is conditioned on it still being the run's own, so a
  run that slept never deletes the lease of the run that took it over.
- **The same switch as drafts.** The turn is shared exactly where drafts wait for their turn: the
  run that marks a draft ready is the one the other Mac must not merge under, and one switch keeps
  the two from disagreeing (L261). Reading it for every pull request costs one REST call a run,
  which phase 3 had saved for pull requests that are not drafts. Since every run now reads it, in
  every repository, a failed read gets the lease's three tries before it stops a run, so one 5xx
  from the contents API no longer stops a merge that is not a draft's.
- **Renewed before every merge sent.** The hold bound passes over a holder still renewing once its
  key has held for an hour, as the turn on one Mac does, so the other Mac can take the lease while
  this run's last gates are asked. The renewal just before the merge, and again just before the
  bypass merge after its gate and judgement, is what makes that safe: a lease taken over meanwhile
  merges nothing.
- **A try is not a hold.** A take whose push may have landed, though its answer and the read after
  it failed, is a failure to write and holds nothing, so the run does not go on to update or merge;
  but the next read that finds that commit takes it as its own (`ST_MY_TRY`), and the sync keeps it
  for its next tick, so neither waits a lease time on itself. Likewise a renewal that could not be
  written keeps both the lease it had and the commit it tried; the next renewal or give back first
  settles the try against the ref (`st__settle`), renewing from the try if it landed and from the
  lease if not, and only a lease found to be neither forgets it. A holder that finds its own try
  says so, never that it took the turn over from itself, and the sync, finding its record is not
  the lease on GitHub, claims only that, not who holds it.
- **The sync holds it on the watcher's clock.** The sync's pull request is advanced by the change
  watcher every ten minutes, not by a process that waits, so its lease lasts three of those looks
  and is renewed at each, and is kept in a file between them (`st_save`, `st_load`). A failed run
  makes the pull request a draft again and gives the turn back: left ready, a fix would be tested
  on its push outside any turn, and a draft re-marked ready on the same head would only run the
  same failing tests again, so a failed draft waits for a new head. A run inside a Claude session
  that reads a failure does the same: making a pull request a draft is no merge, so none of the
  session's merge gates is in its way. With the switch turned off, which is how this phase is undone,
  a draft would otherwise stay one for good, its skipped suite read as a failure on every head, so
  the next run outside a session marks it ready and gives back any lease it held.
- **Smaller reasons in the code's shape.** The helper's part is a file of its own,
  `lib/merge-shared-turn.sh`, because the command reader leaves a script over `SCRIPT_MAX_BYTES`
  unread. No function of `lib/shared-turn.sh` reads a clock; each caller passes its injected time
  in (L524). Every git call is bounded (`SHARED_TURN_GIT_SECONDS`, 30) and never prompts, and at
  the bound its whole process group is stopped, so a transport helper cannot hold the caller's
  output open (L235, L321). Each lease commit carries a count, so two renewals in one second still
  differ and the renewal before a merge is a real write; its callers move the count, because the
  commit is made in a command substitution where a change would be lost. The sync waits past a
  canceled verdict for fifteen minutes after marking its draft ready, since a draft's skipped suite
  reads as canceled until the new run is seen. In the sync's tests the other Mac's helper is
  defined in the test file itself, where the gates that read what a command runs can follow its
  path. Reading the switch at every run's turn added 11 process starts to every path the starts
  suite measures (208 before, 219 after on bash 3.2), so its ceiling went from 217 to 228.
- **What it does not do.** A typed merge still ignores it. The merge line is unchanged, and still
  starts no ahead test on a draft.

### A line both Macs read, and a shared turn that never outlives a run's place (#5948, #5935)

On 2026-12-28 at 3:47 AM ET, #5907 had waited 74 minutes for the lease, got it, and was passed over
in its own Mac's line about 7 minutes later, because the hour a run may hold that line counted the
wait. It went to the back and kept renewing the lease, while #5910 held the line and waited for the
lease. Neither could move. The same morning the lease went from #5908 to #5912, both on the work
MacBook, while #5907 had been waiting on the personal one for over half an hour.

- **One rule for every way a place is lost.** Read in the code before the fix, the hour was not the
  only route. A run also kept the lease while it waited for the branch it is stacked on, while a
  rate limit pause kept it from looking at its own line, when it could not join the line again, and
  while it tidied up after its merge. So the lease is given back wherever the place is given up, and
  each renewal first checks that the place is still held.
- **The hour starts again, rather than a second clock.** The mark that says when a run began to hold
  its Mac's line is rewritten at each look at the shared turn, and once more when the turn is taken.
  Its form is unchanged, so a helper started before this change reads it correctly. Only a real look
  rewrites it: a run paused by a rate limit is not waiting for the shared turn, and that time counts.
  A run that already holds the shared turn renews its lease without rewriting the mark, so a holder
  that is stuck is still passed over. When the run first held the line is kept in a file of its own
  beside the mark, which is what a run waiting behind it reports.
- **One ref for each place, named by its order.** A list in one ref would make every renewal contend
  with every other. A place's name carries its order, lease time, pull request and Mac, so a reader
  learns all of it from the `ls-remote` it already makes. Two runs that join in the same moment can
  share an order, and a random number in the name breaks the tie the same way on both Macs.
- **The lease alone decides who merges.** The line only says who may ask for it, so a wrong or
  missing place costs time and never lets two runs merge at once. That is also why the scripts from
  before the line keep working beside these.
- **The cost.** Measured on 2026-12-29 over 50 minutes of waiting at the default pace, on a renewing
  holder: 104 git calls before (54 `ls-remote`, 50 `fetch`) and 129 after, the 25 more being pushes
  that renew the place. That is 2.1 calls a minute before and 2.6 after. The calls to GitHub's API did not
  change.

### A helper that is working keeps the shared turn (#6032)

On 2026-12-29 the helper merging #6017 ran 21 suites on its own Mac for 10m 41s, with the load near
200, and the other Mac's helper took the shared turn over meanwhile. It renewed the lease only from
`rest`, the way it sleeps between looks at GitHub, and the loop that watches the suites sleeps by
itself. The line it printed said the Mac was most likely asleep, and the power log showed no sleep.

- **Renewed wherever the helper spends time, by the helper itself.** The suites loop renews on each
  pass, `phase_local`, which every merge gate passes through, does as each piece of local work
  starts, and so does each step that gets the suites ready. All ask `sh_tick`. It first checks this
  Mac's own line and gives the shared turn back at once if the run's place there is lost. Otherwise
  it renews the lease, or the run's place in the shared line, and tries no more than once a minute.
- **No process of its own keeps the lease.** One that renewed for as long as the helper lived would
  cover a step of any length, but a helper stuck for good would then hold both Macs. So one step
  that alone lasts longer than the lease still loses the turn.
- **Suites stop with the turn.** Their pass could not lead to a merge, since the head is judged again
  once the turn is back, and they would slow the Mac while the other run merges.
- **A failed renewal waits a minute for its next try.** The suites loop looks far more
  often than that, so three failures in a row could otherwise come from one short outage and stop
  the run.
- **The message says what was read.** Whether another lease stands, and how long since this run's
  own last renewal. Why it went that long is not something the helper can see.

## An override word lifts one rule, held by one table and a scan (#4867)

`ALLOW_RED_MERGE=1` is the word for the rules about a pull request's checks. Until #4867
`block-red-merge.sh` ended under it once the branch had been read, so the word also let a merge
through behind its base, unpinned, and around its repository's own merge tool: three rules with
words of their own (`ALLOW_BEHIND_MERGE=1`, `ALLOW_UNPINNED_MERGE=1`, `SKIP_MERGE_TOOL=1`), in a
gate whose header already said each word answers only its own rule. It was the second time. The
merge tool's rule and the commit pin shared one word until #347 (L448). Both were found by
reading, because each rule's rows tried the rule against its own word and nothing tried it against
another's.

- **Three ways to refuse, sorted by what the override does with each.** `refuse` is untouched by
  it: a rule no word lifts, and a rule with a word of its own, which looks for that word itself.
  `deny_unread` is a pull request the command names that could not be read, which the override
  lets through with a notice. `check_deny` is a rule about the checks, which the override lifts.
  Before, one function served all three, and under the override it let the merge through unread
  wherever it was called. That is why the merge tool's rule was skipped under the override: asked
  there, its refusal would have passed the merge before the branch was read. With the refusals
  sorted, that rule is asked under the override like any other.
- **The rules about the rollup are one function, and the first one lifted ends them.** Under the
  override the gate then goes on to the up to date rule and the commit pin, as it does for a green
  pull request. The workflow runs are not read under it: no answer about them could change what
  the gate does, and the read would spend the 25 seconds the override's reads share (the budget as set on 2026-12-10), which the
  comparison with the base needs.
- **A repository with nothing that could have judged the pull request leaves as it does without
  the override.** No checks and no workflow that runs on pull requests is no verdict, so there is
  nothing to have been earned against a base and nothing to pin, and a word that made the gate
  ask for more than it asks without the word would read as a fault. A rule lifted on the way
  there (a conflict with no checks) goes on to the two rules instead: once anything was lifted,
  the gate never leaves as having had nothing to judge.
- **A pull request not read still passes under the override, and the notice names every rule
  that went unchecked.** This was the issue's open question, and the pass was kept: the override
  stays the one word for a GitHub that will not answer, where refusing unless the other words
  were typed too would have made an outage need three. The notice names the rule about
  `merge-line/`, the up to date rule and the commit pin, each of those two left out where its own
  word is in the command, and the merge tool's rule where it could not be asked.
- **The merge tool's rule is asked before any pass of a pull request not read.** The tools the
  gate reads a pull request with (gh, jq, python3, `lib/bounded-run.sh`) are looked for before it
  works out where the merge runs, so each such pass came before the rule and the override lifted
  it there. In a checkout the rule reads only the folder and who is calling, so it is a function
  asked from both places. GitHub is not asked on that path: a merge naming another repository is
  left to the notice, and where nothing read whether it names one (python3 missing, or a pull
  request named by a GraphQL node) the rule is asked of the folder the command runs in and its
  refusal says so, since refusing a merge that turns out to be another repository's is the
  harmless side and its own word clears it.
- **Every pass under the override says what it left unchecked.** Where the gate cannot read the
  command at all (a library that will not load, neither jq nor python3, a payload that is no
  call) the override still lets it through, and the pass was a silent one, which read as a pass
  that had checked the other rules. It now carries the same notice, naming all four rules, with
  each rule's own word looked for in the payload as it came. A payload that is no call and names
  no merge, push or script run still passes with nothing said, since no refusal was lifted.
- **An answer that names no branch is judged by every rule it can be asked.** It was one more
  pull request let through unread, though gh had answered with its head commit and its base. The
  up to date rule and the commit pin are asked of that answer, and a merge they let by carries a
  notice that the rule about `merge-line/` alone could not be checked. The other choice, keeping
  the pass and correcting the notice's words, would have left two rules unasked that the gate
  held everything it needed to ask.
- **What the two rules say about the checks.** Their refusals said the pull request is green,
  which was true because they were reached only on a green reading. Under the override they say
  the override let the pull request past its checks and lifts no other rule.
- **One table, and a scan by behavior.** `hooks/lib/merge-overrides.tsv` names, for each hook
  that reads a merge, each word it takes and the one rule the word lifts.
  `hooks/test-merge-override-scope.sh` holds each hook's file to its rows, the README's table to
  the file, and, for a hook that takes a word and has a second rule, runs the real hook on a case
  that trips one rule with no word, each word and each pair. A bash gate has no structure that
  says which rule an exit belongs to, so scope is proven on cases and never read out of the code.
- **A rule no word lifts has a row (#4878).** Its row names no word, and every word its
  hook takes is tried against it, so a word that starts to lift it fails the scan. Left out of
  the table, such a rule was held only by its own hook's suite, which tries the words that suite
  thought of. Its row may not record it as a part of another rule, because a word lifts its own
  rule's parts. Each case the scan holds is held to a row, since the scan walks the table and a
  rule whose row was deleted would otherwise be tried against nothing with nothing said.
- **A rule can be a part of another.** `ALLOW_UNVERIFIED_MERGE=1` leaves
  `require-verification-run.sh` before the screenshots check, which has a word of its own. That
  is recorded as the screenshots check being a part of the verification gate, since there is no
  run to read pictures from, and a word lifts its own rule and that rule's parts.

Counted on 2026-12-10: 11 hooks registered in the hooks block read a merge (8 of them are the
gates the guard on gh asks), and between them they take 11 override words. Two take more than one,
`block-red-merge.sh` (4) and `require-verification-run.sh` (2). The scan is 71 cases, 52 of them
runs of a real hook. Run against the gate as it was, 9 of them failed: `ALLOW_RED_MERGE=1`, alone
and beside each word that was not the rule's own, against each of the three rules it lifted. The
scan took 47 seconds once, on a Mac at a load average between 25 and 45, which is one reading and
no measure of its usual time.

Counted on 2026-12-11, with a row for each rule no word lifts in `block-red-merge.sh` and in
`require-changelog-tag.sh`, four in each: the scan is 143 cases, 106 of them runs of a real hook,
88 of `block-red-merge.sh`, 8 of `require-verification-run.sh` and 10 of
`require-changelog-tag.sh`, which takes one word and is tried because it has a second rule. With
the up to date rule's word given the row of the rule about a folder holding several checkouts, 22
of them failed. Against a gate changed so the word for the checks let by the three refusals that
leave no one pull request to read, 12 did.

Not done. The scan finds a word where a hook reads it as a glob or a grep,
or by a name starting `ALLOW_` or `SKIP_`, so a word of another name read another way is not
listed. Under the override, a pass of a pull request not read comes before the rules that leave
no one pull request to read (two merges in one command, an API merge nothing can name, a folder
holding several checkouts), so those are not asked there and the notice does not name them. And
a gate that could not load `lib/merge-first-words.sh` goes on under the override with a filter of
its own, saying nothing of the missing file.

## Every receive names the branch it takes in, and none runs git pull (#4986)

Two runs at once in `tests/test-sync-send-pr.sh` both stopped on CI with `fatal: Cannot rebase
onto multiple branches`, on #4903 and #4974 (run 48858362506), and passed on the personal MacBook.
git says that when a pull reads more than one line marked for merge. A pull reads them from
FETCH_HEAD, which every fetch in the clone empties and then appends to, so a second fetch running at
the same moment leaves two lines there; a bare `git pull` also reads them from
`branch.<name>.merge`, where a second entry does the same. The sync ran two pulls: `pull --rebase
--autostash origin <branch>` in `do_sync`, and a bare `pull --ff-only` in `pull_from_repo_or_die`.

Both are now a fetch of `+refs/heads/<branch>:refs/remotes/origin/<branch>` with
`--no-write-fetch-head`, then `rebase --autostash --fork-point refs/remotes/origin/<branch>` or
`merge --ff-only refs/remotes/origin/<branch>`. `--fork-point` is how the pull chose which commits
to replay. The rebase onto the tested commit when the head is still being tested, and the
`--onto` rebase in `adopt_sent_over_untested`, already named their base. So every rebase and
fast forward the sync runs names its base, and reads nothing else to choose it. `tests/test-sync-named-upstream.sh`
plants a second `branch.main.merge` and a hook that adds a second line marked for merge to
FETCH_HEAD whenever a ref transaction commits, checks a plain `git pull` in that clone is refused
both ways, then walks a typed pull, a sync, a tick onto a tested commit and the tick that adopts.
Against the two pulls, the checks for a typed pull, a sync and the tick that adopts failed with the
CI's own words.

What was and was not measured. The mechanism was reproduced on this Mac only; no Linux run was
made. CI ran git 2.56.1 and this Mac 2.51.1, and the two versions' `builtin/fetch.c` and
`builtin/pull.c` write and read FETCH_HEAD the same way. Which fetch overlapped on CI is not known.
With every git call in that suite logged on this Mac, the runs at once were kept apart by the lock,
and the one fetch made in a clone outside it was a run's own, after it let go of the lock and before
it exited (`clear_behind_skips_if_caught_up`, from the exit trap), 1.1 seconds before the next run's
first fetch. `status` fetches without the lock by design. Neither explains both runs failing in the
same row, which both CI failures showed. `@{upstream}` is still read for counts, which takes the
first `branch.<name>.merge` entry.

Those fetches no longer leave anything for a pull. The end of run steps (the sent stamp, the stuck
notice, then the fetch that asks whether the record of skipped sends can go) are one function,
`end_of_run_records`, that runs once per run: `with_lock` calls it before it lets go of the lock,
and the exit trap's call does nothing after that, so the trap runs it only for a run that leaves
through `die`, which still holds the lock there. The stamp and the notice still come before that
fetch, so they read the shared branch as the run last fetched it. `status` and `verify` keep taking
no lock, since waiting on or being refused by a running sync would change what they are for, and
their fetches now pass `--no-write-fetch-head`. What the status fetch still does is move
`refs/remotes/origin/<branch>` to what the shared repo holds, the commit the receive's own fetch
would take a moment later; git moves that ref only from the value the fetch read, so a slower fetch
cannot put it back. The suite logs every fetch a sync, a status, a verify and a send held back while
behind make in the clone, and checks each holds the lock or writes no FETCH_HEAD. A fetch of the
shared branch that fails is said as the shared repo not being reached, never as git refusing to
combine the two sides.

## A receive takes in the head it checked, and leaves a newer one for the next run (#5029)

The #4986 change left each receive fetching the shared branch twice: the run's own `fetch origin`,
which the CI gate, the ahead and behind counts and the files a pull sets aside were all read from,
then a fetch of `+refs/heads/<branch>:refs/remotes/origin/<branch>` just before the rebase or fast
forward. A head pushed between the two was taken in although its test check had judged the earlier
one; the `git pull` calls before #4986 had the same gap. `status` also moves that ref, without the
lock, so even one fetch per run left the ref able to change under a receive that read it by name.

Now each receive fetches once. `shared_head_fetched` reads the commit that fetch left at the ref, and
`do_sync` and `pull_from_repo_or_die` name that commit, by its id, everywhere after: the gate judges
it (`ci_gate_blocks_pull` takes it as an argument), the send over an untested head builds on it,
the snapshot drop compares with it and resets onto it, the rebase is onto it, and the fast forward
and the push's lease name it. The rebase's base is chosen as `git pull --rebase` chooses it
(`get_rebase_newbase_and_upstream` in git's `builtin/pull.c`): the fork point read from the ref's
reflog is used, as `--onto <it> <fork point>`, only where the shared branch was rewritten under it,
and a fork point the head already holds is dropped. That matters: rebase leaves out a commit whose
change is already upstream under another id only when the upstream it is given is the head, so
from the fork point it replays that commit, as a conflict or a second copy of the change. Such a
commit is what this Mac holds after a send on top of an untested head that the adopt step had to
step aside from. A head that lands later, whether the other Mac pushed it or a status
run alongside fetched it, is not taken in: the next run fetches it and checks it. The send that went
with it is refused by the lease, says so, and goes on the next run.

Decided by the coordinating session under Dan's standing rule for this repository to take the
recommended answer: a receive that finds a newer head than the one it checked leaves it for the
next run and does not run the test check again in the same run. Checking again would make the
run's length depend on how often the other Mac pushes, and the next tick is minutes away.

`tests/test-sync-named-upstream.sh` section 8 lands a commit on the shared main just after a typed
pull's fetch, and, for a watcher tick, just after the tick's test check read its verdict, also
fetching it into the clone as a status run would. Against the code before this change both receives
took the newer head in; now each takes in the head it checked, and the next run takes in the newer
one. Section 7 now fails the receive's fetch, the one the counts and the gate are read from. Section 9 gives
the clone a commit whose change the shared head holds under another id, with a later shared commit
changing the same line: the sync leaves it out, with no conflict and no second copy. Against the
first version of this change, which always rebased from the fork point, it stopped on a conflict.

## What CI and the merge would find is checked before a pull request opens (#5136)

After #4358 put every review before the opening, 41 of 126 merged pull requests (2026-12-07 to
2026-12-14) still had a push after they opened that the count did not read as a base merge. Read
one by one, the first such push was caused by a red check in CI for most, by the base having moved
for some, and by the lessons review the merge helper asks after it brings the base in for a few.
All three are knowable when the pull request opens. Two changes follow.

**The push gate runs three more suites, each given the listing, and the gate has no new rule.**
The gate picks a suite by what its code does: a line that lists the repository's files. The bad
bytes suite and the two README suites never did, so CI alone ran them. A rule that read their
shapes was measured first. Twelve suites walk a tree in their own code, most of them a scratch
folder they made, so a rule for "walks from its own folder" takes in suites that read nothing of
the repository, one at 83 recorded seconds. Fifty eight suites name `README.md` in code, 5,532
recorded seconds together against a budget of 150. Neither rule separates a suite that reads the
repository from one that mentions it, so each of the three was changed to ask
`hooks/lib/repo-files.sh` for what it reads, with a check that can fail, which is what #3859 did
for the settings suite. The cost of that choice is that the next such suite is missed until
somebody gives it the listing, by the gate and by the opening check below alike, since the check
runs what the gate lists. CI's other whole repository guards that sent a pull request back (the
hook coverage suite and the sleep silence suite among them) are still outside both and were left
there: each reads a folder by a glob or compares two named files, and whether to give each the
listing is a choice about the gate's time.

**A command does the work and the gate reads its record.** This PreToolUse hook is given a minute, and
bringing the base in, running the whole repository suites and waiting for a lessons review take
minutes. So `lib/pr-opening-check.sh` is run by the session, in the background, and
`review-before-pr-gate.sh` refuses a `gh pr create` whose exact head has no pass recorded. The
choices inside it, and why:

- **A clone of the head, never the folder.** CI reads a commit. The merge helper already builds a
  throwaway clone that borrows the checkout's objects and is told what is published, and the same
  shape is used here, so a file beside the commit cannot pass or fail a check. The clone's folder
  is spelled by its real path: whatever is wrong with the clone is wrong with the base's clone
  too, so a fault of the clone reads as main being red, which the first real run showed for two
  suites that compare paths (2026-12-14).
- **The list comes from the head itself.** The suites are the ones the head's own push gate lists,
  run by the head's own runner, and the workflow scripts are read from the head's own
  `.github/workflows`. A hand list in the command would be a second copy that drifts (L96).
- **The lessons review keeps one home.** The command asks and waits for it, so a session learns of
  findings before opening, and the gate goes on asking the review itself. The record holds the
  checks only, so no second place can say a review passed.
- **The record is asked before any review is started.** A head that fails is about to change, and
  a review of it would be of a commit the pull request never opens on.
- **A pass is for one commit, and stands while the base has not moved against it.** A commit is
  the same commit tomorrow; what moves is the base. The first build read no age and no base, and a
  review of it showed a pass standing after main had moved to a commit the head conflicts with.
  Asking that the head hold the base's newest commit would end a pass each time main moved, and
  main moved under this change's own branch three times in one afternoon (2026-12-14). So the
  gate asks what the merge will ask: does the head still merge cleanly with origin's base as last
  fetched (`git merge-tree`, which fits the hook's minute and is told to write its trees to a
  folder removed afterwards), and is the pass under 24 hours old (a setting, not measured), which
  bounds how far a base that merges cleanly can drift under checks that ran against an older one.
  A record two weeks old is removed by a later run, so the folder does not grow for ever, and its
  head then reads as never checked. Two weeks is the age the lessons review's own files are
  removed at: the gate reads the two together for one head, so a pass that left first would send a
  head back for a check while its review still stood. The command's suite reads both numbers and
  holds them equal.
- **The pass is for the commit origin holds.** The gate read the local branch alone, so a head
  that passed and was never pushed, or was pushed and then added to, opened a pull request on a
  commit no check had passed. It now compares origin's copy of the branch, as last fetched, with
  the commit that passed, and makes no network call to do it: a hook that fetched would spend its
  minute on the network, and the push the refusal asks for updates that copy itself.
- **A pass is signed, because the gate trusts it.** The record was a plain file a session could
  write by hand. It is signed with an HMAC under the secret the lessons review already keeps for
  its read records (#1700), over the repository's key, the head and the record's lines, so a
  record cannot be moved to another head or repository, and `pr-review-gate.sh` refuses the Bash
  commands that could write one, by the rules it already has. One secret and one guard were
  chosen over a second of each: a second secret would be a second file to protect with the same
  limit, that a session hiding the name from the gate can still reach it. The signed text starts
  with a word no typed helper key can hold, so neither record can be made from the other's HMAC.
  The functions live in `lib/ai-review-common.sh` beside the ones they call, where the suite that
  reads every function reaching the secret finds them.
- **Where main is red, the pull request opens with that said.** Holding every opening until main
  is green makes one broken suite stop all work, the fix for that suite included. The failed suite
  is run on the base's tip, and its failure is set aside, by path, in the record and in what the
  gate says at the opening. The first build set a failure aside when the base's line said FAIL
  too and the head counted no more failures, and a review showed two ways that passed a broken
  branch: a head whose suite crashed while the base failed one check, and a head failing one new
  check while the base failed three. A count cannot say the failures are the same ones. So the
  two runs are compared by the checks each names as failed, every one on the head having to fail
  on the base, and only where both printed a result line and the runner named every failed check;
  a head run that crashed, was stopped or could not be measured is always the branch's. The
  runner prints a result under the suite's file name, so a failure is matched to a suite only
  where one listed suite has that name. No two of the 526 suites under `payload/hooks`, `tests`
  and `tools` shared a name on 2026-12-14, and where two come to, the failure is held and says
  why. A second review showed the last gap: with one failure set aside, nothing asked what the
  report said of the other suites, so a suite the runner left out of its report passed with it.
  A pass now needs a result line for every suite listed, and with a failure set aside the
  runner's exit and its total have to match its own lines.
- **A pass is for one base.** The verdict judged the base the run recorded, so a pass made against
  main stood for a pull request opened on another branch. The gate now hands the verdict the base
  `gh pr create --base` names, and a run against another base runs the checks again in place of
  renewing the pass. With none named, the base is the one gh opens on: the branch's
  `gh-merge-base` setting first, then origin's default branch. The first cut read only the
  default, so on a stacked branch a pass against main stood for a pull request gh would open on
  the branch below it. The run and the verdict read the base through one function, and the gate
  tells the verdict which branch the pull request opens from.
- **Two runs of one head cannot both start.** The first build read that no run was going, asked
  the lessons review, and only then wrote that it was running, so two runs started together both
  ran and shared one output file. The read and the write are now one step under a lock, and each
  run writes its output to a file of its own. The lock was first a folder taken over at two
  minutes old, where two waiters could each remove it and the second remove the lock the first had
  just made. It is now `lib/pid-lock.sh`'s, the one the push gate and claude-sync use: a file
  naming its holder, taken over only once that holder has gone and by one waiter at a time.
- **A killed run is cleaned up by whoever reads its record next, once.** A run killed outright
  cannot stop what it started, and its runner and clones were left. The record names the clones'
  folder and each process group, and the verdict and the next run stop those groups and remove
  the folder, never by matching command text (L1011). The record is then written again as stopped
  with no group in it. Left saying running, it had every later reader test the same numbers for
  two weeks, long after the system could have handed them to something else. For the same
  reason a group with no first process left, which only its number names, is stopped only while
  the run that named it began no longer ago than that run may last and ten minutes (a setting, not
  measured). Since #5790 and #5726 its record says how long it may last: its deadline, its time in
  line and the time its comparison with main has of its own. Group 0, group 1 and the reader's own
  group are never signaled. The suite reads which groups would be signaled through a
  stand in that sends nothing, so the row for group 1 can fail without signaling every process of
  the user. Each group is judged again just before it is killed, and a first process the reader
  may not signal counts as there, not as gone.
- **A run signals a job only while the shell says it is running.** bash collects a child the
  moment it ends, not when the script waits on it, so a job's number is free for any process from
  then on. The first cut kept every workflow script's number until the run ended and signaled
  each one as it left, minutes after the scripts had ended, when the number could be another
  session's shell. The run now asks the shell's own table of jobs before each signal and each
  look, and drops a number once it has waited on it.
- **Only where the checks exist.** A repository without the runner and the push gate in its
  checkout is asked for nothing, so no other project's opening changed. #5640 below changed that
  for a repository whose pull request CI takes the merge line's ahead start.

**Where there are no suites, the repository's own CI runs before the opening (#5640).** Measured
from 2026-12-15 to 2026-12-22, 23% of merged pull requests were still pushed to after opening
(116 of 506, base merges left out), 27% on the work MacBook, where 300 of 354 were in
repositories the rule above asked nothing of, and 40 of 83 first late pushes read from GitHub
followed a CI check already failed on the opening commit. Dan chose the version asked for on
2026-12-22 (issue #5640). The choices inside it, and why:

- **One predicate says a repository's CI is needed, read from the commit.** A workflow whose `on:`
  names `pull_request` and whose `workflow_dispatch` declares the input `ahead`, in
  `.github/workflows` as the head holds it. The run and the verdict both ask
  `lib/ci-direct-checks.py --dispatch` of that commit and then `lib/merge-ahead.sh declares-ahead`,
  the reading the merge line's own start uses, so the gate never asks for a pass the run would
  not record, two readers cannot disagree about the input (L263), and a file beside the commit
  decides nothing. The trigger filters (`branches`, `paths`, their ignore forms and `types`)
  decide only which workflows a run starts, never whether a pass is needed. Workflows that cannot
  be read refuse the opening.
- **The start is the merge line's, reused (Dan, 2026-12-22: "Start it the merge line's way").**
  The first build started each workflow by hand on the pull request's own branch. Review found
  that one work repository's CI fails every hand started run on purpose unless it is the line's
  ahead run on a `merge-line/` ref, so every opening there would have been refused, and that
  another reads a hand started run's changes against the first parent, so a pass would have
  skipped gates. So `merge-ahead.sh opening` builds the base plus the exact head on a
  `merge-line/` branch with the merges API and starts each workflow there with
  `inputs[ahead]=true`, through the same `advance` and `dispatch_all` a tick runs: the code is
  shared, never copied, and the run judged is the run of that merge commit. A plain hand start
  is never made, for any repository, with no list and no exemption.
- **Where the head already holds the base's tip, `opening` makes the two parent commit itself
  (2026-12-23, after the lessons review of e8b2579).** The check brings the base in first, so
  this is the usual case, and GitHub's merges API may answer it by moving the branch to the
  head. `advance` refuses anything but a commit whose parents are the base's tip then the head
  (`off not-two-parents`), so every such opening would have been held, and the trial was going
  to show whether it was. It is settled in code instead. The base plus the head is the head's
  own tree there, so `opening_commit` asks GitHub to compare the two, and where the tip is their
  merge base and the head is behind by nothing it makes a commit of the head's tree with the
  tip then the head as parents (`POST git/commits`), and the branch is made at that commit. The
  merges API is not asked. Considered and not built: taking a run of the head itself, or of a
  branch fast forwarded to it, as the run for the base plus the head. The tree is the same, but
  the commit is not: its first parent is the branch's previous commit, and review 1 found a
  work repository whose CI reads a run's changes against the first parent, so a pass there would
  have skipped gates, which is what "Start it the merge line's way" was decided to prevent.
  `dispatch_all` still refuses to start a run on either parent. A tick never takes this path
  (`sub` is `opening`), so the merge line's own trees are built exactly as before. Unreadable,
  never a pass: a comparison GitHub does not answer or that names no merge base, a head whose
  tree is not named, a refused commit, and a commit answered with other parents or another tree.
- **The check's trees have a ledger of their own.** `opening/` beside the line's `ahead/`. The
  spending brake reads every file of `ahead/` and judges the line's spending from what it finds,
  and an entry of the check names no pull request, so it would be counted there as a tree no
  merge ever consumed. A separate folder leaves every reader of the line untouched.
- **`opening` reads no switch and judges no brake, and honors `OFF`.** The repository's switch
  says whether merges take the ahead result, and the brake bounds what the line spends on trees
  that merges throw away. Neither is the question here, which is whether this head's CI passes
  before it opens. `OFF` stops every write the line makes from this Mac, and a ref under
  `merge-line/` is one, so with it present nothing is started and the opening is held by name.
  This is a choice Dan can reverse: with `OFF` present, repositories of this kind open nothing.
- **A tree is adopted by its base branch, head and workflows, whatever that base has done
  since.** A check run again after its deadline or after `gh run rerun` reads the same run while
  its tree stands, and a sweep that finds the run still going with no check alive behind it
  cancels it, after which the next check starts the workflow again.
  Restarting on every move of a busy base would spend a run per move and might never finish. The
  cost is that a pass is for the base as it was when the tree was built, which the merge line's
  own ahead test covers at the merge. The base's name is part of the match and of the hash a tree
  is named from: without it a tree built for main answered a check run with `--base release`,
  whose pass would then have been for a tree nobody built (review 2).
- **A run a sweep on this Mac canceled is never the branch's result, and any other canceled run
  is (decided 2026-12-23 under the standing rule for this repository).** A check that stops
  at its deadline leaves its run going, and the next check's sweep cancels the run of a tree
  whose check is gone. Read back, that cancel looked like the branch failing, and `gh run rerun
  --failed` was the only way on. So the sweep writes the run's number to the tree (`spent`)
  before it sends the cancel and takes it back out where GitHub refuses the cancel, `find_run`
  never adopts a run of those numbers, and a check that adopts a concluded tree holding such a
  run (the second run of a failed tree's jobs, canceled after its check had gone) starts the
  workflow again on the same branch. The first cut was wider and review 3 showed the cost: it
  started every `cancelled` run again, and GitHub also ends a run as `cancelled` when a job
  outgrows its own `timeout-minutes` (L853), so a workflow whose job always outgrows its limit
  spent a whole run at every check and was never said as failing. A canceled run that no sweep
  here recorded is now read as any other end is: failed, with its jobs and that note, and
  nothing started again. The cost is that a run somebody canceled by hand reads as the branch's
  failure until its jobs are run again. A run that failed for its own reason is still read for
  as long as its branch stands, which is what lets `gh run rerun --failed` be the remedy there.
- **`OFF` stops every write the check makes.** `opening` honored it and `sweep --only opening`
  did not, so with the file there the check's sweep still sent a cancel and a delete. The sweep
  now answers off and asks nothing, and the check asks for no sweep once `opening` answered off.
  The line's full sweep is the line's own and is unchanged.
- **The check's sweep keeps its own notes.** `sweep --only opening` writes and answers from
  `sweep-unsaid-opening`, so the counts the line's sweep owes its own answer (`sweep-unsaid`) are
  never said, or cleared, by the check.
- **Every call is bounded, the merge helper's way, and the verdict's looks at GitHub share one
  bound (decided 2026-12-23 under the standing rule for this repository).** `lib/bounded-run.sh`,
  60 seconds a call in the run: of the merge line's script, of `gh api`, of the list of the other
  accounts gh is logged in as and of the read of another account's token. Review 3 measured the
  last two outside the bound (the list has a 60 second limit of its own, the token read had
  none), so a verdict that fell back to another account could outlast its gate's 40 seconds and
  its hook's 60, and the refusal then named the budget and not the cause. The verdict now gives
  all its looks at GitHub together 10 seconds: each call gets what is left, and a call with
  nothing left is not made, which holds. A stopped `opening` call holds at once and names the
  call: it had a minute, a
  second minute is not likelier to answer, and the next check adopts whatever it started. Both
  numbers are settings, not measurements.
- **The check's branches are swept the line's way, by the line's code.** A passed tree's branch
  is deleted at once. `sweep --only opening`, run after the check's first call so its own entry
  already names a living process, cancels by id the runs of a tree whose check is gone and
  deletes its branch by exact name once they have ended. The line's full sweep does the same,
  prices none of them, and excludes their branches from its orphan pass. No guard that names
  `merge-line/` changed: `line_ref` still refuses any ref outside it, the two merge refusals
  still refuse a pull request from it, and no gate ever passed or refused a push by that prefix.
- **The check does not push the pull request's branch.** The issue's words were that it pushes
  the branch. A push made inside the command would meet none of the gates a session's own push
  meets (the tests gate, the style check, the lessons review's findings), so the command would be
  a way around them. It asks origin which commit it holds, and where that is not the head it
  stops and names the push. The cost is one more run of the command after that push. Recorded
  under the standing rule for this repository.
- **Anything but a run read as `success` holds, under the workflow's name.** A base and head that
  do not merge, a refused start, unanswered calls, an unreadable answer, the allowance stop, an
  account that cannot see the repository, the line switched off, a run still going at the
  deadline: each is recorded as a failure of the check naming the workflow. The other choice,
  letting the opening through where CI could not be asked, is what main did and what left 40
  failures to be found after opening.
- **A workflow with no `workflow_dispatch`, or with one that declares no `ahead` input, is named,
  not held.** Nothing here can start the first, and starting the second is what review found
  wrong. Holding would close every opening in that repository until its workflow file changed,
  which is another repository's change. The gate says `NOT RUN BEFORE OPENING` as the pull
  request opens. Recorded under the standing rule for this repository. Reversed by Dan on
  2026-12-23 for a repository whose hold is switched on (#5694, next).
- **Such a workflow holds the opening, one repository at a time, once that repository's count
  reads zero (#5694).** Dan, 2026-12-23: "Hold until the workflow gets a trigger". Measured that
  day with the check's own reading: his six personal repositories with CI hold 16 pull request
  workflows and none is ready (10 have no manual trigger, 6 have one with no `ahead` input). The
  count itself, once built, read all twelve repositories on the repo digest's lists that day,
  the five work repositories among them: 25 pull request workflows, 21 not ready. A hold switched
  on for everything would have refused every opening in eleven of the twelve. So the hold reads a list, a repository joins it only through
  `count --switch-on`, which refuses unless that repository's count reads zero, and the list
  ships empty: nothing is held on the day it lands, and each repository is switched on by a
  commit here after its own pull request adds the triggers. The switch is a recorded line and not
  derived from the default branch at each look, because a derived switch turns itself off the day
  a workflow without the trigger reaches the default branch, which is the day the hold is for.
  It lives in the payload and not in each Mac's state, so both Macs hold the same repositories
  and the list is reviewed like any other change. A list that cannot be read stops the check
  rather than reading as off, and so does an origin whose address names no repository while the
  list holds a line: review found a listed repository reading as not held when origin was written
  as `ssh://`, through a host alias, with a user or with a slash at the end.
- **A work repository is switched on in the same public list, by name (#5694).** Dan, 2026-12-23,
  asked where a work repository's switch on should be recorded, given that this repository is
  public and the work names scanner refuses the name: "I don't care if repo names are public". A
  list on each Mac, hashed names and never holding a work repository were the choices he was
  given and passed over. So the scanner lets through exactly a repository's own line in that one
  file, by the line's whole shape and the file's path from the scan's root, and nothing else: a
  work name anywhere else in the tree, or in anything posted, is refused as before.
- **The pull request's run stands on the run started ahead, on proof of the exact head and base
  (#5694).** Running CI before the opening and again after it doubles CI per pull request (23
  minutes a run in ovation, measured 2026-12-23). The reuse is decided inside the pull request's
  own run, since only that run can decline to run its jobs. It is by the two parents of the
  commit each run tested and by the tree, never by the tree alone: the same tree on another base
  is another change as a CI that reads the change from its first parent sees it. The account
  rule is the pull request's own author, where this repository's `tests.yml` reads a list from
  its merge line switch: the other repositories have no switch file, and the opening check runs
  as the account that then opens the pull request. A job the ahead run skipped is never stood
  for, and neither is a job that passed with a step it did not run, because a workflow that
  reads the pull request itself skips those steps on a start by hand (Dan's decision of
  2026-12-23: skip them, no exemption) and a job with a skipped step still ends as success.
  Review found the first build read the job's result alone, so such a step ran in neither run.
  GitHub's answer does not say why a step was skipped, so the rule is strict: any step not run
  to success, one that runs only on a failure included, means the job runs again. That costs a
  reuse for such a job and never a check. Each job is gated on its own name in `reused-jobs`
  with `!cancelled()`, so a job nobody named, and every job when the decision itself fails,
  runs. The decision's time limit goes on the step that calls the action, below the job's own:
  a step stopped at its limit fails the job, where a job stopped at the job's own ends as
  `cancelled` (L853), and the gated jobs would then be skipped and read as passed. Review found
  the first recipe had the limit on the job.
- **A workflow with the `ahead` input that is new on the branch is named, not held (decided
  2026-12-22 under the standing rule for this repository).** GitHub starts a workflow by hand only
  once its file is on the default branch, so the start of a new one is refused, and a hold would
  refuse every opening of the branch that adds it, which could then never merge. Against main it
  refuses nothing less, since main held nothing. New is read from GitHub, not from git: the
  repository's `default_branch` and the list of `.github/workflows` at it, through the shared
  allowance and the bound, by the run and by the verdict with the same code. They read at
  different moments and under different bounds, so they can differ, and a verdict that cannot
  read GitHub holds. The
  first build read the folder's `origin/HEAD`, or else origin's copy of the base, and review 2
  showed both wrong: a stale `origin/HEAD` and a base from before the workflow each made a
  workflow the default branch holds look new, which answered that no check was needed. The cost
  is two calls of gh in each run and each verdict where the active account can read the
  repository and five where another account has to be used, and a gate that now waits on GitHub
  for up to its bound. Where GitHub cannot be read, nothing is taken for new and the head needs
  its pass. An answer that is no list is unread as well: nothing at all with a clean exit was
  once read as a default branch holding no workflow, which answered that no check was needed
  (review 3, L215).
- **A trial is a flag only a person sets.** `--ci-trial` runs the CI step alone for the branch's
  head and writes no record, so it can be tried in a repository that has the input without a
  pass appearing that the gate would read. Nothing in a repository can turn it on.
- **Looks go through the session's shared policy.** `lib/gh-poll.sh` for the pace of the looks
  at a tree and for a rate limit pause another loop set, `lib/gh-allowance.sh` for the allowance
  floor and a call GitHub refuses for the rate limit, the check's own injected sleep and a clock
  seam for the waits (L524). The check sets no rate limit pause of its own and does not count
  its single reads against the looks a minute: a refused call already stops it by name, and the
  verdict the gate reads has ten seconds, which a counted look could spend waiting.
- **A run that ended with no check to read it is kept for the next check (the lessons review of
  cfe644c).** A check that stops at its deadline says the next check reads the run it started.
  That was false once the run had ended: any sweep found the check gone, marked the tree
  canceled, deleted its branch, and the next check built the tree and spent a second run,
  throwing a finished pass or failure away. The sweep now leaves such a tree as it is (state
  `dispatched`, every run read as ended on the tree's own commit, none of them a run a sweep
  canceled, a run for each workflow) until it is as old as the sweep's `--retention`, which
  both callers set to a day, counted from when the tree was built. Not covered: an answer
  `opening` wrote as concluded that its check never received (the call stopped at its bound in
  that moment, or the check was killed). A failed tree is then taken by the next sweep, as one
  a check did read is, and a passed one has had its branch deleted already, so the next check
  runs the workflow once more. Both err toward a second run, never toward a pass nobody read.
- **`opening` says failed or canceled only when every run has ended (the same review).** The
  merge line's ticks answer failed as soon as one run of a tree fails, which is right for a tree
  a merge will throw away. The check reads each workflow's run by name, so that answer made it
  record a run still going as "ended as in_progress", list that run's unfinished jobs as
  failed, stop waiting, and leave the run for a sweep to cancel. For `opening` alone a run still
  queued or going, or one GitHub did not answer for, keeps the answer at running. The check
  applies the same rule to whatever answer it is handed, so a script of another version cannot
  bring the fault back. A tick's answer is unchanged.
- **Workflows are read from the commit's tree, never from an archive of it (the same review,
  L215).** `git archive` honors `export-ignore`. A repository whose `.gitattributes` marks
  `.github` that way handed over no workflow with a clean exit, the plan was empty, and the
  verdict answered that no check was needed, so the gate let the opening through with no CI
  run. `git ls-tree` and `git cat-file blob` apply no attributes. A workflow entry that is not a
  plain file (a link, a folder, a submodule) stops the reading by name where the archive would
  have followed the link or failed on the folder.
- **Only an answer about the repository is kept for the run.** A first look that GitHub did not
  answer was kept as the answer for the whole run, so one failed call held the opening at once
  while a call of `opening` gets three looks. The run now asks once more when it reaches the CI
  step. That no account can read the repository, and a stop for the allowance, are kept: asking
  again would walk every account again or spend allowance that is not there.

The live trial of 2026-12-23 on this repository showed GitHub accepting the commit `opening`
makes where the head holds the base's tip: the run it started (51324205175) is of a commit with
two parents, main's tip then the head, and the head's own tree. Not verified: a branch made at
such a commit, which is unsigned, in a repository whose rules ask for signed commits on every
branch. A refusal there is said as unreadable and the opening is held by name, never passed.
What the merges API does in that case no longer matters: it is not asked.

Not built, from the bigger version Dan was offered: naming the hand started run so the work
repositories' reuse proof lets the pull request's own run rest on it, checking the pull request's
text before it opens, starting claude-config's own tests workflow the same way, moving the
verification guide run and design pages before the opening, and applying a database migration
before it. The estimate for this version was about 16% (79 of 506); it is measured with
`tools/review-before-pr-count.py --pr-figures` over a week after it ships.

Left as they are, on purpose. The push after a pass runs the gate's scanners a second time; sharing
a pass between the two was not built, because the gate reads the folder and the check a clone, and
a shared pass would need both to key on the same tree. The command takes no hold on the Mac. A
suite that answers UNMEASURED on a busy Mac fails the check, so on a Mac under heavy load the
check can fail for the load alone, and says to run it again. The promise this was built to is 15%
of merged pull requests with a push after opening that is not a base merge; that is measured with
`tools/review-before-pr-count.py --pr-figures` over a week after it ships, and was not measured
here.

## Merges run the verification check, and block mode is asked about when the pass rate moves (#5226)

The verification merge check judged every merge in a work repository in warn mode, and asked Dan
whether to switch it to block every five pull requests. Measured on 2026-12-15 over that tally:
385 pull requests judged, 265 of which block mode would have refused, 233 of those for `no-record`,
a run that never happened. Nothing in the merge steps started one: the RUN step lived only in the
verification-guides skill, and `merge-when-ready.sh` calls the merge check as a gate, which judges
a run and never starts one. The weekly pass rate held between 23% and 43% with no trend, so the same
question came about 77 times with nothing able to change its answer.

- **The merge steps ask first.** `/next-issue` and `/orchestrate` point at one step in the
  verification-guides skill, "When a session merges a pull request", which runs
  `merge_check.py need`. It makes the reads the merge check's hook makes, in the same rounds, and
  asks the merge check's own verdict with nothing tallied, so `merge` means the merge check would
  accept every touched area's run record, receipt included, and `run` names each area whose
  faults a run can mend. A first cut judged records by itself and read no receipt, and the review
  found it answered merge for a record whose receipt was on another Mac: a second copy of the
  judgment drifts from the first (L370). A file no area owns does not stop the owned areas' run;
  it is named as owed beside it, since the run itself never buckets, and a stop there left a pull
  request touching an owned area merging in warn mode with no run. A read GitHub does not answer,
  a 404 anywhere but the base areas.json or a guide, and a list of files GitHub cut short are
  errors, never no run needed. What the merge check refuses or allows did not change; the verdict
  only gained a switch that leaves the tally alone.
- **The run starts at the merge, not when the pull request opens** (the issue's open question). A
  record counts at the head it ran at, or an earlier one whose area the pull request's own patch has
  not changed since, and review fixes go on moving the head until the merge, so a run started at
  opening is often run twice. A run takes a median of 161 seconds and 425 at the 90th percentile
  (78 receipts on the work MacBook, read on 2026-12-15), which the merge waits for.
- **The question is asked when the pass rate moves.** Over the last 50 pull requests judged (fewer
  gives no rate, so a new repository is not asked on a handful of merges), Dan is asked when the
  rate has moved 10 points or more since he was last asked, or has held at 90% or more at every
  judgment across the last 7 days; that one recommends Switch to block, and comes at most once a
  week while it holds, and only when a pull request has been judged since the last ask. A
  repository in block mode goes on being tallied and is not asked to switch (#5954). Its mode is that
  of the pull request merged last, whoever judged it. 50, 10
  and 90% over 7 days were chosen, not measured. Never asked, the rate is compared with the rate when the window first filled. The mark of the last ask holds the rate
  and time; the older mark, a count alone, is read as the rate the tally showed at the mark's own
  modification time. On a copy of the real tally on 2026-12-15 the rate was 32% and the last ask
  read back as 32%, so nothing is asked until it moves; `tally due` took 0.07 to 0.08 seconds, five
  readings at load average 62, the same as importing the module alone, so the rule adds nothing
  measurable to the notice that runs after every Bash call.

Not covered: merges made by teammates, from the personal MacBook or on GitHub's website, and a
session that merges without following its skill, which nothing here refuses in warn mode. In block
mode the merge check refuses such a merge. Both were taken up in #5284, below: warn mode refuses a
merge with no run attempted, and the tally counts the merges no hook saw.

## Warn mode refuses a merge with no run attempted, and the tally counts every merge (#5284)

#5226 put the verification run in the merge steps of two skills, and left warn mode allowing every
merge. A session that merged without following its skill, or was handed only a merge command by the
end of turn check on its open pull requests, still merged with no run, and a merge made on GitHub's
website, by another tool or with `ALLOW_UNVERIFIED_MERGE=1` was never judged by the gate at all, so the pass rate that unlocks block mode
was a rate over the merges a hook happened to see.

- **Warn refuses no run, and merges on a failed one.** The one exception since #5686 is a check
  the pull request itself rewords, where the app meets only the new wording: that merge waits for
  Dan's approval, or for a new run where that one had another fault. In `mode: warn` the merge check refuses a
  pull request that needs a run with none attempted at its head, naming the RUN step and the
  override. What needs a run is `merge_check.py need`'s own sorting of the verdict's problems
  (`sort_areas`, the one copy both read, L370), so the gate and the step that asks first cannot
  disagree about it. An area no run can mend and a file no area owns still merge unverified, as
  `need` answers `unverified` for them. Block mode's decisions and words are unchanged.
- **Attempted is read from what the merge check already reads.** A well formed record in the pull
  request's comments that speaks for the head, whatever its checks found, or a receipt on this
  machine that `run_session.py start` wrote at the head naming the area. The receipt is what lets a
  run that started and died, or ended at its deadline, merge with its verdict said: warn exists to
  watch real runs fail. A malformed block alone is no attempt, since the commit it was made at
  cannot be read from it; neither is a record the area has changed since.
- **A merge that pins no head is refused where a run verifies an area it touches.** A run speaks
  for the head it was judged at. With a run attempted at one head, `gh pr merge --auto` with no
  `--match-head-commit` passed the gate, and a later push could then merge a head no run was
  attempted at. Warn now refuses `merge-unpinned` and `merge-pinned-elsewhere` there, as block
  does, whatever the run found. A pull request touching only exempt files, or only areas no run
  can verify, merges unpinned as before, and a merge tool that pins for itself is not asked to.
- **Cannot tell refuses.** Comments or a list of files that GitHub did not answer for, or cut
  short, leave it unknown whether a run was attempted or which areas are touched, and warn mode
  used to merge on that. It now refuses, as `need` refuses to answer on the same three kinds.
- **The refusal is tallied.** Warn appends its verdict whether it lets the merge go ahead or holds
  it, as it did for every merge before, keyed by pull request, so a pull request refused and then
  merged after its run is one entry holding its last verdict. Block mode does the same, with its
  mode on the line (#5954).
- **The end of turn check names the step.** `session-open-prs.py` hands a session its merge
  command with `merge_check.py need` before it, for a repository whose base branch holds
  `.claude/verification/areas.json`, which the sorter reads (one more read for each open pull
  request it sorts for that check, inside the reading's existing deadline). Unreadable is said as unknown with the step
  still named, never as a repository that asks for no runs.
- **The merges no hook saw.** `merge_check.py unseen` lists a repository's closed pull requests,
  newest update first, through `gh_allowance.py`, back to the tally's first entry (later, to an
  hour before the last whole count), and appends each one merged into the default branch that the
  tally does not hold at the head that merged: passed where `need` answers that it could merge,
  and otherwise not passed, with the kind `unseen-merge` (#5748). The
  tally is read again after the listing: the gate writes its line before the merge it judges, so a
  line for any merged pull request is in by then, and a pull request is never counted twice (the
  tally is keyed by it, and a line the gate writes later is its verdict). A pull request whose
  base commit held no areas.json is left out, one in block mode is counted with its mode, and one
  that does not read is not a pass (#5954). The list is read whole before anything is appended.
- **It is judged where it can be (#5748).** Until then every unseen merge counted as not passed,
  though its run may have passed. Each is now judged by the rule `need` uses, the ones counted
  before included. One that cannot be read counts as not passed, and so does one whose reworded
  check waits on Dan's approval, since his answers are not read there: leaving either out would
  let the rate that unlocks block mode read high. A merge made with `ALLOW_UNVERIFIED_MERGE=1` that the gate never judged
  at that head is counted the same way: the override leaves the gate before it judges, so such a
  merge is unseen like one made on the website, and the question says so where it explains the
  kind.
- **Read as the account that can see the repository.** The count asks as the active gh account
  first. Where GitHub tells that one the repository is not there or not its to read (a 401, 403
  or 404), each other account signed in to github.com is tried by its token, the active account
  never switched, and the first that reads the repository makes the rest of that count's reads.
  Any other failure is a failed read and no other account is asked. No account able to read it
  is a failed count that says so.
- **One count of a repository at a time.** A count holds the system's own lock on
  `<name>.unseen.lock` for as long as it runs. A second one, started by another session at the
  same moment or by the hook once a slow count has outlasted the time it is waited on, finds
  the lock held, reads nothing and records nothing. The lock goes with its holder however that
  ends, so a count that died holds nothing and no age is guessed for it (L409).
- **A failed read is said, never read as nothing unseen.** GitHub not answering, an answer that
  is not the shape expected, more closed pull requests than the 30 pages one count reads, and a
  stop for the GitHub allowance add and remove nothing where the list of merges or an areas.json
  was being read. Where one merge was being judged (#5748), that merge is recorded as not passed
  and unread, the count goes on, and a later count asks about it again. A merge is judged by the
  comments posted before it merged. Its body is read as it stands, since GitHub does not say here
  what it held at the merge. `<name>.unseen` beside the tally records
  when a count started, last finished whole and last failed, and why. While no whole count is at
  most 12 hours old, the gate's verdict and the block mode question say the rate may read high,
  with the failure, and the question recommends Keep warn; while a count is running the question
  waits for it, at most 10 minutes. Those times are chosen, not measured, as the next point says.
- **When it runs.** `verification-tally-notice.sh` starts it in a process of its own, every 6
  hours a repository and an hour after a failure, and never waits for it to finish: the hook has
  10 seconds and runs after every Bash call. On a call where a count is due, the start looks for
  at most half a second (`DETACH_LOOK_S`) for the count failing at once, the one ending its own
  record might not say. The time the next count is due is kept in
  `merge-tally/unseen-next`, so the calls in between start no python for it. 6 hours, 1 hour, 12
  hours, 10 minutes and 30 pages were chosen, not measured.

Measured on 2026-12-16, read only, against the one real tally, a work repository's: 395 pull
requests in the tally; 401 merged into the default branch since it began, 394 of them judged by the
gate at the head that merged, none judged only at another head, and 7 with no entry (6 opened by
bots, 1 by a person); 5 pages read. So a first count adds 7 entries, each costing one more read of
areas.json at its base commit. The notice hook, timed from outside on a throwaway tally of 60 pull
requests against a stand in gh at load average 21, five readings each: 0.15 to 0.37 seconds with no
count due against 0.15 to 0.43 for the hook before this change, run in turn, so the time kept on
disk adds nothing measurable; 0.26 to 0.33 seconds on the call that starts a count against 0.17 to
0.26 on the call after it.

Not covered:

- A repository with no line from the gate yet is never counted. The count reads back to a tally's
  first entry, and only the gate starts a tally, so merges in a repository the gate has not judged
  once on this Mac are in no rate.
- A merge into a branch other than the default one is not counted.
- An unseen line takes the time it was written, not the time of its merge (which it keeps apart, as
  `merged_at`). So the first count of a tally lands every old unseen merge in the newest window at
  once, and the rate can move on that day by more than any one day's merges would move it.
- A repository no signed in account can read records a failed count each hour, which is said.
- The largest thing left alone: the count runs only on a Mac where a main session makes a Bash
  call, so a tally on a Mac nobody uses goes stale, which is said as the rate possibly reading
  high the next time it is read there.

## A suite run in parts is chosen, run and judged whole (#5668)

`tests/test-claude-sync.sh` run by its own path is part 1 of 17. Parts 2 and up run only through
`tests/test-claude-sync-part<n>.sh`, and each of those names nothing but the suite file and the
deadline library. The pick rule (`hooks/lib/touched-suites.sh`) chose a suite whose own file
changed or whose text names a changed file, so a branch that changed `claude-sync` chose the suite
file, whose text holds every part's sections, and no other part. On 2026-12-22 the opening check
passed `fix/5018-shared-turn` at 925673f that way, on part 1 alone. In the outputs it recorded from
2026-12-14 to 2026-12-25, 4 of 96 passes had run the suite in part and none had run it whole. Dan
picked the version asked for on #5668: the check runs every part and refuses while a part has no
passing result. While this was built, #5690 taught the pick rule to follow the suite a file becomes
with `exec bash`, so a part is now chosen by itself when its suite file changes or names or reaches
the change. What it does not see, and this adds, is the other way round: a changed or deleted part
bringing the suite file and its other parts, a suite the opening check picks some other way brought
whole, and a pass that says nothing of a part with no result. The choices:

- **The whole suite is the pick rule's, in its one library, so the merge helper and the receive get
  it too** (L370). `touched_suites_parts` reads which paths are parts: `<suite>-part<n>.sh` is part
  n of `<suite>.sh` when the tree holds that file, and the suite file is part 1 when the tree holds
  any such file beside it. A part #5690's rule chose keeps that reason ("reaches <file> through
  <suite file>"). `touched_suites_whole` gives every other part among the suites offered
  the reason of the part that was hit, the suite file's first, as "runs with <that part>, a part of
  the same suite, which is changed by <this pull request>". Considered: choosing the parts in the
  opening check alone. The merge helper would then go on reading a red part 5 as a suite a change
  to part 3 does not touch, and updating past it.
- **A part is read with the suite file it runs, offered or not.** The merge helper offers only the
  suites the checks left untested, or the ones that failed, which can be one part without the suite
  file. `touched_suites_beside` lists the suite files the pick reads beside the suites offered.
  Every caller hands the pick a tree that holds them: `untouched_red` copies every script of the
  head's tree since #5690, so it fetches none of them one by one. A suite file that cannot be read
  is a pick that could not be made (4), never a pick made without it, and a library a suite file
  loads that cannot be read is said of the parts offered, never of a suite file that was not.
- **A suite divided under other names is not run in parts here.** Main has since divided the
  opening check's own suite and others into files such as `test-pr-opening-check-ci.sh`
  (`-<name>.sh` or `-<n>.sh`, never `-part<n>.sh`), each a suite that sources one shared library.
  A change to that library, or to what it reads, picks every one of them by #5690's rule. A change
  to one of those files alone picks that file alone, as for any two suites: none runs another's
  rows, so there is no part 1 whose pass could stand for the rest.
- **A part is known by its name, never by what its file says.** Reading the file for
  `SUITE_PART=` would miss a part written another way, and a name is what the runner, CI and the
  cost records already key on. A file named like a part with no suite file beside it is no part.
- **The opening check applies the same rule to everything it picks.** Its pattern pick, its folder
  mark pick and the push gate's own list do not come from the library, so the suites they choose
  go through `touched_suites_whole` with the library's.
- **The pass is checked against the runner's list, not the pick.** Before a pass is said, every
  part the head's runner deals of a suite with a part chosen needs a result line, chosen or not.
  A guard that read the pick's own output would pass whatever the pick left out (L345). It shares
  the reading of which files are parts with the pick, so a part named some other way is seen by
  neither.
- **A part that did not pass is named with its suite.** `tests/test-claude-sync.sh part 2 of 17
  (tests/test-claude-sync-part2.sh)` in the `FAILED` line, the closing line and the record, from
  one place (`fail_add`). The part's own file stays in the name because it is the command that
  reproduces the failure.
- **A deleted part chooses what is left of its suite.** The file is gone from the head's tree, so
  which files are parts is read from the head's tree with the deleted paths added back, and the
  deleted part is the hit the others run with ("which is deleted by this pull request"). The
  suite file still counts its parts and can hold rows that read each wrapper, so a branch that
  deletes one must run the rest. The opening check's own reading of parts stays on the head's
  tree alone, so it never waits for a result line from a file that is gone.
- **A run stopped at the check's deadline names the parts that had not finished.** The stop
  refused with a count alone ("2 of 5 had finished"). It now reads the runner's progress lines,
  the only per suite lines the runner has printed by then, and says for each suite run in parts
  which parts have none. It says "had not finished" and nothing about passing: a progress line
  carries an exit status, and the runner's verdict comes only in its report (L11).
- **A part red on main too is not held against the branch.** `MAIN IS RED` is the rule for every
  suite, and a part is under it like any other: the failure is said, and the branch can be ready
  to open with it. Left as it is.
- **The pick's working files are named `pick.<something>`.** The pick writes into its caller's
  folder. Its first version here kept which files are parts in a file named `parts`, and the
  merge helper's folder already holds a folder of that name, the one `gh run download` fetches
  each part's record into. The write failed, the pick returned 4, and the helper would have
  refused every merge that had records to read. The push gate's lessons review found it before
  the branch was pushed; the suite that drives that step is one a session cannot run alone, so
  no run here had shown it. The names `keys`, `cannot`, `chosen` and `scan`, and #5690's
  (`facts`, `pairs`, `unread` and the rest), are not this change's and no caller uses them for
  anything else. A row holds every other name to the prefix.
- **Figures the merge helper's comment held, kept here now that the comment is gone.** Measured
  over the 80 pull requests merged 2026-11-17 to 11-20 against the 44 suites workflow run
  44826519963 left a part of untested, with the rule as it was before parts: a median of 3
  suites a pull request, 10 at the 90th percentile, 44 for the one that changed
  `lib/suite-deadline.sh`, and none for 20 of the 80. A mention in a fixture counts (README.md
  is named by two of the 44 that way), which runs more. Those were measured before deleted
  files counted, so they are a floor: of the 106 commits on main in those days, 2 deleted any
  file (2 files in #3193, 34 in #3169). They were measured before #5690 too, so a suite that
  reaches a file through a library is in none of them. What the rule cannot see is a file reached
  with no path written out, and one whose path ends the same way as another's all the way up.

Measured on 2026-12-25 on the personal MacBook. The 16 parts past the first were recorded at 1,554
to 2,682 seconds in the four opening check runs of that day that ran all 17, and at 2,960 by the
runner's own deal, so a check that picks the suite runs 9 to 16 minutes longer at the three suites
it runs at once. The whole suite was 3,090 of the 5,400 seconds the check then took on at its
default deadline. Of the 45 recorded runs that ran any part of it, 12 cost 5,400 seconds or less
with each suite at the seconds the deal recorded that day, and with the whole suite 1 did: 11 more
would have been refused at once with the deadline that fits, and run again with it. #5790 replaced
that refusal: the check now works its deadline out from those seconds and runs them.

Not covered:

- A part unmeasured line (`SUITE-PART-UNMEASURED`, a check a suite could not drive on this Mac) is
  still a note and never a refusal. 12 of the 96 passes carried one, 7 for a reason no commit on
  the branch can clear.
- The push gate runs what it lists and nothing here changes it.
- The largest thing left alone: the ceiling. A branch that picked the suite then usually needed
  `PR_OPENING_CHECK_DEADLINE_SECONDS` raised to the number the refusal named. #5790 removed that
  second run: the check now works its deadline out from the recorded time of the suites it picked.
