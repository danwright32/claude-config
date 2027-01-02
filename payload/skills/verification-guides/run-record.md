# Verification guides: the run record, the receipt, and how a run ends

Part of [SKILL.md](SKILL.md), its section "The files". What this text calls below about egress is in
[egress.md](egress.md), about setup in [setup.md](setup.md), and about the run's own folder in
[run-folders.md](run-folders.md); Screenshots is in SKILL.md.

The run record is one fenced block per area in the run's PR comment, under a table a person reads.
It is rendered by `verification.py record render`, never typed. Render also keeps a fingerprint of
each record it wrote in `rendered.jsonl` in the run's own folder, and the merge check refuses a posted
record that matches none of them, so post the rendered comment unchanged: an edit after render, to a
result, a note or a check's text, is refused as `record-edited` (claude-config#1572).

````
```verification-run
{
  "schema": "verification-run/1",
  "area": "invoices",
  "head_sha": "<the PR head, 40 hex>",
  "receipt_id": "20261022T230000Z-0123456-a1b2c3",
  "machine": "<short host name>",
  "runner_agent_id": "<the runner's agent id>",
  "checks": [{"id": "C1", "text": "<from the guide>", "result": "pass", "note": "<one line>"},
             {"id": "C2", "text": "...", "result": "fail", "note": "...", "blame": "code"}],
  "done_when": [{"id": "D1", "text": "<from the PR body>", "result": "pass", "note": "..."}],
  "screenshots": ["invoices-C1-list.png"],
  "pictures": {"due": 8, "owed": {"why": "<one line>", "not_listed": ["<a head picture>"], "published": false}},
  "guide_edits": [{"check_id": "C3", "old": "<from the guide>", "new": "...", "why": "..."}],
  "guide_from": "<the base commit whose guide judged it, 40 hex, or null>",
  "proposed": [{"id": "C2", "old": "<the base's text>", "new": "<this branch's>", "result": "pass", "note": "..."}]
}
```
````

`verification.py record parse [--sha <head>]` reads a comment body on stdin and returns every
valid record, with `passed` derived (every check and every done when item passed), each malformed
block with its problems, and with `--sha` the records made at that head. Exit 3 means no record,
4 a malformed one, 6 none at that SHA. Keys it does not know are ignored, so a later additive
field never breaks it; a different major schema is refused by name.

`pictures` is render's own count, never the draft's (claude-config#5632): `due` is how many head
pictures the run's record says the area owes, and `owed` is null, or says why the area's pictures
are owed, which of them the record's `screenshots` leaves out and whether the `## Screenshots`
section was written from the run (Screenshots, below). A record without the key is of a run from
before pictures were counted: it says nothing of them and reads as it always did. A `pictures`
that does not read makes the record malformed (`record-bad-pictures`), never one that owes none.

The receipt is written only by `run_session.py`, at
`~/.claude-verification/receipts/<receipt id>/receipt.json` (`VERIFICATION_HOME` moves it). It is
outside `~/.claude` on purpose: the sync mirrors `~/.claude` into a public repository, and a
receipt folder holds screenshots of private apps. Beside it are the screenshots, `serve.log`,
`drives.jsonl` (every drive call, its area, arguments and exit) and the copies of the guides the run
used. Those are for a person to read: what a finished run is judged by is read from the run's own
folder (below). It records the machine, the head and the commit checked out, when serve
started, became ready and stopped and why (`stop`, `ready_failed`, `serve_exited`, `deadline`,
`recovered`, `start_failed`, `start_error`, `start_interrupted`, `supervisor_error`,
`egress_unavailable` (the egress monitor could not start, so nothing was served),
`setup_failed` (`commands.setup` did not run to its end, so nothing was served: Setup, below), and
`caller_gone`, which only a run started with a lifeline, as the tests start theirs, can record), the build
stamp, and `egress` (below). The three `start_` reasons mean the harness could not get the run ready before serve started, and
`worktree_removed` says whether the worktree went: `start_failed` a named refusal, `start_error` any other error (a full disk, a
failed copy), `start_interrupted` an interrupt. `stop_detail` carries the error itself and any
cleanup step that also failed, which `start` reports too, as `start-cleanup-failed`. A stop that
could not finish is cut off (a killed serve that could not be collected, or a run whose caller was
gone and whose stop was still going after the longest a working stop can take): `stop_detail` then
says the run was cut off and why, and `egress` reads `unmeasured`, never a verdict. `recovered`
means `stop` found the supervisor gone with no ending recorded. `stop` then ends the run's process
groups by the numbers in the run's own record only if the supervisor was killed outright before it began to
end them itself, which the file `recover-by-receipt` in the run's own folder says for as long as it is
there. Even then each group is signaled only while its leader is the process that started when the
record says (`setup_started`, `serve_started`, `egress_monitor_started`), and a running supervisor is
asked to stop only while its number is the one `supervisor_started` names. A number another program
has now, or one the record holds no start time for (a run started by an older harness), is signaled
by nothing and named in `stop_detail`. Where serve's group is one of them `stop` exits 8 with
`serve-unconfirmed`; where setup's group or the report stream's is one, and `ps` still lists a
member under that number or cannot list the group, the receipt names it in `groups_unconfirmed` and
`stop` exits 8 with `group-unconfirmed`; a supervisor with no start time recorded makes `stop` exit
8 with `supervisor-unconfirmed`. Once the supervisor has removed that file, `stop` signals no group number from the record, because those numbers may
by then be another program's (it still ends each process on the supervisor's last list, `started.json`, and in the record of which process started which, `lineage.json`, below): `stop_detail` names the groups it did not signal, and anything left
of the run under them may still be running. Where one of those groups was serve's, `stop` exits 8
with `serve-unconfirmed`, as it does for a run that was cut off with serve's group not signaled
or not read, and for an ordinary stop whose `ps` failed or could not be started, which kills
serve's group without listing it and records `egress` as `unmeasured` where the monitor would have
said clean: nothing has checked that the app is gone or its port free, so look before the next run.

A program that serve, setup, a drive call or the project's `ready`, `stamp` or `stop` command
starts in a session of its own (a build daemon, a watcher) is in none of those process groups. The
monitor ties each process to the run by the parent it had when it first appeared, and when the run
ends the supervisor ends each one still running: asked to end, then killed `timeouts.stop_s` later
(a cut off kills at once). It lists again after each kill and kills what is new, since a process
can start another while it is being ended. A process first seen after its parent had gone (a
helper whose starter exits within a few hundredths of a second, or a double fork) is tied by the
run's mark instead: a random word the run keeps in its record and puts in the environment of
everything it starts, as `VERIFICATION_RUN_MARK`. The mark ties only a process nothing else does,
so a program started from outside the run is never ended, whatever its environment holds. Beside
both, the supervisor keeps a record of which process started which, read with `ps` once a second,
in `lineage.json` in the run's own folder: serve, setup, each project command and each drive
helper go in it before they do anything, so does each process the monitor ties, and from then on so
does everything whose parent is in it, each pinned by its number and start time. A process stays tied by that record once it has
cleared its environment or lost its parent, and nothing is ever tied through launchd or through a
process above the run's own. A process whose start time cannot be read is never in it and never
signaled; it is named, as below, until it is seen gone or its number is seen to be another
process's. When a listing fails, the last good record is kept and the failure is written beside
it, where it stands until a listing begun after it succeeds, whichever process made either. The
supervisor, the `start` that runs `ready` and `stamp`, and each drive call all write the record, so
each write takes a lock, reads the record again and adds what the others wrote. Everything of the
project's is held at its start until this record names it, so a supervisor or a drive call killed
in between leaves its command never run, and one the record could not name is not run and says so:
setup and serve then end the run, `ready` never succeeds, and a drive call fails with
`drive-failed`. The `stop` command alone runs all the same, since it ends what nothing else does. A
project command (`ready`, `stamp`, or the `stop` a later process
runs once the supervisor is gone) is walked at once, every `COMMAND_WALK_S` (0.2 s) while it runs,
and once more after it ends, so what it starts is in the record and that stop or a later one ends
it. A helper whose starter had already exited before a walk is in the record only if the monitor
tied it. The
receipt names each one ended that way in `also_ended` (`pid`, `process`, and `whose`: `run`,
`setup` or `command`) and each one still running after the kill in `left_running`, with `why`.
`stop` exits 8 with `left-running` when that list is not empty: look at each process by its number
before ending anything by hand. `left_running_unread` is `null` when the list was a whole one, and
otherwise says why it was not: no list could be made (on a run whose supervisor wrote none, or on a
machine where the monitor could not start), the list was the last one the supervisor wrote before
it was gone (a `recovered` run: `stop` ends what that list names, from `started.json` in the run's
own folder, and what the record of which process started which names, from `lineage.json` beside
it, each only while it is still the process that started then, and anything in neither is in no
list; where both say why they are not whole, this says both; where the supervisor could not make a list after its last good
one, that list is kept and this says from when later ones failed), a later list could not be made
or what was new in it could not be read, or the run was still starting processes at the last list it makes (`LIST_TURNS` in
run_session.py sets how many). `left_running` then still names every process known to be running,
and is `null` only where none is known. A run with a process left running, or with a list that was
not whole, never records `egress` as `clean`. What launchd starts on the run's behalf is not ended
and not named: it carries none of the run's environment, so nothing tells it from any other program
launchd starts meanwhile. Neither is a process the run started that lost its parent before the
process table was next read and cleared its own environment before anything read its mark. Nor is
one the kernel shows no
environment for, as it shows none for any Apple signed program (`/bin/sh`, `sleep`): a double
forked shell or sleep the run left, first seen once its parent had gone, cannot be tied by the
mark. The receipt names each such process still there at the stop in `mark_unread` (`pid`,
`process`, `why`), and leaves it running: only those the same app is responsible for as the
run's supervisor (macOS's responsible process), since an app's other sessions start such programs
too. In 100 seconds on the work MacBook on 2026-12-22, 23 new programs with no environment
appeared under launchd, 4 of them from the same app, so they are named rather than made to keep
`egress` from reading `clean`. A process whose environment could not be read at all is named the
same way, never taken for one with no mark. A process the run is known to have started but could
not pin, because its start time could not be read, is never signaled: a stop with the supervisor's
monitor names it in `left_running` with `why`. The list the supervisor keeps carries it too, and so
does `lineage.json`, so a `recovered` stop names it in `mark_unread` from the first and in
`left_running` from the second. It names only those still the process first seen under that number:
one whose number has since gone to a process that started later is dropped, and never given that
process's start time. `mark_unread` is
`null` where no list was made, or where the stop's own listing failed (`left_running_unread` then
says why), and an empty list where none was found.
