# Verification guides: what a run keeps, and what decides from it

Part of [SKILL.md](SKILL.md), its section "The files". The ledger this text calls there is in
[egress-reports.md](egress-reports.md), and the warn mode rule it calls below in
[merge-check.md](merge-check.md).

What the harness runs and believes is kept there too (#5267). The receipt folder is the served
app's and the drive helper's to write in, since the worktree is under it and a helper keeps its
screenshots beside the receipt. So each run has a folder of its own inside the ledger's
(`<receipt id>.run`), and it holds every sandbox profile, the beat program, whose printed pid the
harness writes to the ledger, and `drive.json`, the monitor's word of what a drive call runs
under. `drive` takes the sandbox and the ledger from that file and never from the receipt, so a
receipt the served app rewrote changes nothing a drive call runs under. The harness also writes
by name in the receipt folder, where the served app can leave a symlink, so each file in the
run's own folder is closed to writes once written and the receipt is never written through a
symlink: the app cannot have the harness rewrite `drive.json` for it. `drive` reads whether a
sandbox is named from the run's own record in `kept`, never from the receipt beside the run, and a
run from a harness older than that record is refused earlier, as `run-not-kept`. A record that
names a sandbox when the run's folder has no `drive.json` is refused with `drive-failed` and the
helper is not run; the answer is to stop the run and start a new one. A monitor that could not
start leaves no `drive.json`. On a Mac that has the reporting sandbox, that run serves nothing:
`start` exits 8 with `egress-unavailable` and the monitor's reason, the receipt's `stopped_by` is
`egress_unavailable`, and neither serve nor the project's stop command is run, because an app
under no profile could write the ledger every other run reads (#5352). Only on a machine with no
reporting sandbox at all, where no run measures or reads a ledger, is the app served under no
profile, and the run is `unmeasured` already. The folder is kept after the run without the beat
program, and a later run's monitor removes it once the run's ledger file is gone and the folder
is a day old.

Nothing in the receipt folder decides what the harness removes, signals or runs (#5352). The
record it goes by is in a second folder of the run's own, `~/.claude-verification/kept/<receipt
id>/` (found from the receipt folder alone, so no variable moves it apart from `VERIFICATION_HOME`):
`receipt.json`, the run's copy of areas.json, its log of drive calls, its locks, the supervisor's
`stop-reason` and `recover-by-receipt`. The lock one run at a time holds for a project is beside
those folders, in `kept/locks`. It is one lock for every worktree of the repository, since they
share the app's port and database, and `start` waits its turn for it (claude-config#5696): it says
once a minute on stderr which run is ahead, and when one run ahead has held the app for the longest a
run may take (its start, `setup_s`, `max_run_s` and its whole stop) it exits 5 with `run-busy`, naming
that run. Each run that goes ahead of it is given that long anew. Every profile refuses both writes and reads under `kept`, since a
lock can be taken through a file opened only to read. The `receipt.json` and `drives.jsonl` beside
the run are copies for a reader, written again from the record after every change. Before the
receipt is written again it is compared with the record, and one that differs was rewritten by
something else: the record keeps that in `receipt_refused`, `stop` still ends the run from the
record and then exits 4 with `receipt-disagrees`, and `drive` exits 4 with it before the helper
is run. A run started by a harness from before the `kept` folder has no record: `stop`, `drive`
and `screenshots` exit 8 with `run-not-kept`, signal and remove nothing, and quote what its
receipt names, so look with `ps` for an app it left running and end that by hand. While such a
run still holds the lock an older harness took for the project (`locks/` under the home), `start`
exits 5 with `run-busy` and names that lock, so a new run is never judged against the old app.
`stop` also removes no worktree whose path has since been made to lead somewhere else, and says
where it leads in `stop_detail`. A `stop` that leaves the worktree behind, for that or any other
reason, exits 8 with `worktree-left`. What the harness adds to in the receipt folder (`serve.log`,
`setup.log`, `supervisor.log`, `egress.jsonl`, `egress-beat.err` and the copy of `drives.jsonl`) is opened as
a file and as nothing else: a symlink or a pipe the served app left under one of those names is
refused as any failed write is, and never waited on. The same holds for what is quoted from
there, which is the last few kilobytes of a log and nothing more.

What a refusal quotes of a file the served app can write is held to a size (#5383), so no such
file fills the refusal or the record that keeps it. A value of the receipt beside a run is quoted
at no more than 256 characters, about twice the longest path a runner writes, and says how many
characters it left out. The end of a log is read and quoted at no more than its last 4096
characters, cut to its last lines, with no count of what came before. Each writes a character a
terminal would act on as its escape, and a file nested deeper than JSON can be read is refused
as not JSON, never a crash. `receipt-disagrees` names only the record's own keys, as
many as fit in 256 characters, and counts the rest along with every key the record does not have,
which the served app chooses. A `start` that cannot make the run's folder under `kept` exits 8
with `start-error` and names that folder; it is never reported as `run-not-kept`.

How much of a file in the receipt folder is read at all is held to a limit too (#5382, #5578), by
one read every reader shares, `verification.read_capped`. The end of a log reads only its last
4096 bytes. Anything read whole has a limit, and a file past it is refused by its name and size,
unread: a picture past 16 MiB (`screenshots-picture-too-large`), a receipt beside the run past
1 MiB (refused as `receipt-disagrees`), and, in `shoot_native.py`, a row count past 1 KiB (it
reads no `areas.json` there at all, claude-config#5598). A test in `test_receipt_folder.py` reads the harness and `shoot_native.py`
and fails, naming the file and line, on any read of a receipt folder file outside that one read,
or on a limit handed to it that is not one of the limits the test lists, each with its basis:
measured from kept runs, fixed by the file's format, or chosen where there was nothing to measure.

The receipt folder itself cannot be swapped for another (#5352). Every profile refuses the
renaming, removing, replacing and making of each receipt folder's name, of the folder they are
all in, and of each run's `worktree`, so no app can leave a symlink where the harness then writes
by name, or have a `stop` remove what a symlink names. What is inside a receipt folder and inside
a worktree is written as under no sandbox. The harness also opens the receipt folder as a folder
and never through a symlink, so one swapped by a program under no profile is refused by name in
`receipt_refused` and nothing is written through it.

The project's own ready, stamp and stop commands run under a profile too (#5369). They come from
the commit under test and run files the served app can edit, so each is run under the run's
sandbox with the rules about files every profile carries: no write to the ledger's folder, no
read or write under `kept`, no swap of a receipt folder. Their connections are neither refused
nor reported. On a machine that has the reporting sandbox, a command that has no profile to run
under is not run: the ready command then never succeeds and `start` says why, and a `stop` whose
stop command was not run exits 8 with `stop-command-not-run` and the reason, since whatever that
command ends may still be running. `screenshots` compares both runs' receipts with their
records before anything goes to GitHub, exits 4 with `receipt-disagrees` when either differs, and
writes the section from the records. The fingerprint of each block it writes is kept in the run's
own folder, `kept/<id>/rendered-screenshots.jsonl`, and the merge check reads it there and nowhere
else: a block whose fingerprint is only beside its receipt is refused as `screenshots-edited`, and
is written again from a new run. A picture is read from the receipt folder as a file alone, so a
symlink or a pipe left under a picture's name is a missing picture.

A finished run is read the same way (#5370). `record render`, the merge check, `receipt show`
and `screenshots.py`'s `shoot`, `publish` and `render` take the run's verdict, commit, areas and
build stamp from `kept/<id>/receipt.json`, its drive calls from `kept/<id>/drives.jsonl`, the
checks of its guides from the copies `start` keeps as `kept/<id>/guide.<area>.md`, and the
fingerprints of rendered records from `kept/<id>/rendered.jsonl`. Nothing of those names beside
the receipt is opened to decide anything. The receipt beside the run is compared with the record,
under the lock the runner writes both under, and a run whose receipt differs, now or when its
runner looked, is refused as `receipt-disagrees` by each of them. A run with no record of its own,
or with no kept copy of a guide, is refused as `run-not-kept` (exit 8): start a new run. A record
still held to be written after ten seconds is refused as `record-held` (exit 5), naming the lock:
run the command again. So a
record rendered before fingerprints moved is refused by the merge check as `record-not-rendered`
when its run keeps a record and as `run-not-kept` when it keeps none, and in `mode: warn` a
receipt alone no longer counts as a run attempted: the run must keep its record, and the receipt
beside it must still be that record (the warn mode rule below).

A run is run by the scripts it started with (#5419). `start` copies this skill, its tests left out,
into `kept/<id>/skill/` and starts the run's supervisor from that copy. `run_session.py` drive,
stop, status, screenshots and compare, `screenshots.py shoot`, and `verification.py` record render and
receipt show hand themselves to that copy before anything else of theirs loads, and the commands
above are typed as they are. The copy is made whole or not at all, and a copy missing the script
asked for is refused as `run-copy-incomplete` (exit 8). A run with no copy, started before this, is
run by whatever is installed. The base run of a comparison is started with `--scripts-of <head
receipt id>` (#5468), as `run_session.py compare` starts it (#5277): that start is run by the head run's copy, and the base keeps no copy of its
own, only a link to the head's, so the two runs run one version and keep one copy between them. A
head run that keeps no copy is refused as `run-copy-missing` (exit 3): start the head run again, then
the base run. A base start not run through the installed `run_session.py`, so not by the head run's
copy, is refused as `run-copy-not-used` (exit 3), and `run_session.py
screenshots` refuses a base run not run by the head run's copy as `runs-not-one-version` (exit 6).
A config pull while a run is going can still reach these, and nothing else of it:

- `shoot_web.mjs` and `shoot_native.py`, which a project's drive helper calls by their installed
  path. The helper runs under the run's sandbox, which refuses every read under `kept/`, so it
  cannot be pointed at the copy.
- `screenshots.py publish`, which is not handed off. No step of a run calls it.
- `start` of a head run itself: it loads its code from the installed folder and copies the skill
  from disk a moment later, so a pull landing in between gives the run a copy of the newer version.
- The merge check, which is not a step of a run and always runs as installed.

See [scripts/pinned.py](scripts/pinned.py).
