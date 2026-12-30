---
name: verification-guides
description: Use in a project that has, or should have, a `.claude/verification/areas.json`. CREATE writes the project's areas, ownership rules and one verification guide per area; MAINTAIN settles a failing check as a guide fault or a code fault; RUN, before a pull request merges, has one fresh agent serve the PR head locally, drive the touched areas through the project's drive helper, stop serve and post a machine readable run record on the PR.
---

# verification-guides

A verification guide says how a person would check one area of a product by hand: who to be, how
to get there, what state to set up, three to six judgment checks, and what has fooled a checker
before. A run executes the guides an area's changes touch, against the pull request's own head,
and leaves a record on the PR that the merge check (claude-config#1529) reads.

A project opts in only through its own `.claude/verification/areas.json`. This repository keeps no
list of projects, and a project without that file is never touched.

Everything that reads these files goes through one module, [scripts/verification.py](scripts/verification.py):
the skill and the merge check share it, so neither parses a format by hand. The harness that
starts and stops serve is [scripts/run_session.py](scripts/run_session.py). Both print
`verification: <kind>: <message>` for every refusal, and each cause has its own kind.

## The files

`.claude/verification/areas.json` (schema `verification-areas/1`):

| Key | What it holds |
|---|---|
| `schema` | `"verification-areas/1"` |
| `mode` | `"warn"` or `"block"`: how the merge check treats a missing or failing record. Start at `warn`. |
| `url` | Where serve listens. Only `http://127.0.0.1`, `http://localhost` or `http://[::1]`, any port: a run never drives a deployment. Optional with serve and ready when every area is native (below). |
| `commands.setup` | Optional. What must be fetched before the app can be built: a dependency install. Run once from the checkout root, to its end, before serve is started, and judged against `egress.setup_allow` and never `egress.allow` (Setup, below). A project with nothing to serve may not give one (`areas-setup-no-serve`). |
| `commands.serve` | Builds and serves the app in the foreground, from the checkout root. A production build, never a dev server, with no URL or key pointing at production (L719). |
| `commands.ready` | Exits 0 once serve answers. Retried every `ready_interval_s` until `ready_s`. |
| `commands.stop` | The project's own cleanup (containers, a seeded database). Run before serve's process group is stopped. |
| `commands.drive` | The project's drive helper. Called with the arguments the runner passes, and with `VERIFICATION_URL` (when the run serves), `VERIFICATION_AREA`, `VERIFICATION_WORKTREE` and `VERIFICATION_RECEIPT_DIR` set; it saves screenshots into `VERIFICATION_RECEIPT_DIR`. |
| `commands.stamp` | Optional. Prints the commit the SERVED build reports (a `/__build` route, a footer). Recorded as the receipt's `build_stamp`; the merge check wants it to equal the head SHA. |
| `commands.native_shot` | Required when any screen is native, else absent. Runs the offscreen test that photographs one native screen, from the checkout root, with the shot named in `VERIFICATION_SHOT_*` (below). The drive helper is handed it in `VERIFICATION_NATIVE_SHOT`, from the run's own copy of areas.json. |
| `timeouts` | Optional seconds: `ready_s` 300, `ready_interval_s` 2, `max_run_s` 3600 (the run's deadline, longer than `ready_s`), `stop_s` 60, `egress_s` 30 (how long each of the egress monitor's canaries may take to show up, at the start and at the end), `setup_s` 600 (how long `commands.setup` may run before it is ended and the run with it). |
| `egress` | Optional `{"allow": [<host>, ...], "setup_allow": [<host>, ...], "method": "measure"}`. `allow` is the hosts serve and the drive helper may reach during a run, as bare host names or IP addresses (no scheme, port, path or wildcard). `127.0.0.1`, `localhost` and `::1` are always allowed, and by default nothing else is. A run's egress verdict is `clean` only when nothing outside this list was reached. `setup_allow`, written the same way, is the hosts `commands.setup` may reach and nothing else may; it is refused (`areas-setup-allow-no-setup`) where there is no setup command. A package registry belongs on `setup_allow`, never on `allow`. `method` is how the run's egress is judged: `measure`, which is what a project that names none gets, or `refuse` (The egress method, below). Any other value is refused (`areas-bad-egress-method`), and so is `refuse` with a host on either list that is not this machine (`areas-refuse-outside-host`, naming the host). |
| `areas` | A list of `{"name", "guide", "owns", "screens"}`: a lower case hyphenated name, the guide's repository path, the glob patterns of the files the area owns, and optionally the screens its pull requests are pictured at (below). |
| `exempt` | A list of `{"glob", "why"}`: files no area verifies, each with its reason. |
| `seeds` | Optional `{<name>: {"synthetic": true or false, "why": <one line>}}`: the data each screen is shot with. `synthetic` true declares it made up, the only data a PUBLIC repository may show pictures of. |
| `screenshots` | Optional `{"mode": "warn" or "block"}`, default `warn`: how the merge check treats a UI pull request whose body lacks its pictures, or whose run record says they are owed, apart from `mode` above. |

A screen is `{"name", "path", "seed", "rows", "min_rows"}`: a name, the route on the served app
(starting with `/`), a seed from `seeds`, and optionally a CSS selector and the count of matches the
screen must show before it is shot, so it is pictured at the production count (L606). A pull request
is UI when it touches an area with screens; each such screen is shot on the base build and the head
build, at 1440 and 1280 wide, in light and dark: eight pictures (claude-config#2516). No area
declaring screens is reported as unmeasured, never as passed.

A native screen (claude-config#2696) is `{"name", "test", "frame", "seed", "min_rows"}`: in place of
a route, the offscreen test that photographs it (`Target`, `Target/Suite` or
`Target/Suite/function()`) and the name of the frame that test draws, with optionally the count of
rows the frame must report drawing. A screen gives a `path` or a `test`, never both, and a native
one has no CSS selector. Its pictures are the same eight under the same names, so publish, render
and the merge check treat the two alike. What the native app's test must do is under Screenshots.

`url`, `commands.serve` and `commands.ready` are what a run needs to serve the app
(claude-config#2951). A project whose areas are all native (at least one native screen and no web
screen; an area with no screens is neither) has nothing to serve, so it may leave all three out, or
give all three when it does serve something; a partial set is refused as `areas-serve-incomplete`,
naming what is missing. Any other project needs all three: one with a native screen and a web one
is refused as `areas-web-needs-serve`, naming the web area and each missing setting, and one with no
native screen (web screens only, or none) as `areas-missing-key`, as before. A run with nothing to serve starts no serve and
waits for no ready command; its supervisor still runs the egress monitor around every drive call
and ends the run on `stop` or the deadline, its receipt records `url`, `serve_pid` and `serve_pgid`
as null, and the drive helper gets no `VERIFICATION_URL`.

Ownership: every file in the repository lands in EXACTLY one bucket, an area or `exempt`. A file
in none is unowned and a file in two is ambiguous, and both are refusals, never guesses. Patterns
are repository relative: `*` and `?` stay inside one path segment, `**` as a whole segment spans
any number of them, and brackets and braces are refused (list each pattern instead).
`verification.py bucket <areas.json>` is the areas command: changed paths on stdin, the bucket of
each and the touched areas out, exit 7 on any unowned or ambiguous file.

A guide, `.claude/verification/guides/<area>.md`, follows [guide-template.md](guide-template.md):
the sections Roles, Reach, State setup, Checks and Known traps, with three to six checks written
`- [C1] <one sentence>`. That is a by hand guide. A model check guide, for a rule about the order
things happen in, follows [model-check-template.md](model-check-template.md) instead (Model check
guides, below). A guide is one kind or the other by its sections, the way a screen is web or native
by its keys: a guide with sections of both is refused as `guide-mixed-kinds`.
`verification.py guide check <guide>` refuses any other shape and prints the guide's `kind`.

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

The receipt's `egress` is the verdict of the egress monitor, [scripts/egress.py](scripts/egress.py),
which the run's supervisor starts before serve and settles after serve's whole process group is
gone. Serve and every drive call run under macOS's `sandbox-exec` with a profile that reports each
connection to an address other than loopback; `log stream` reads the reports (no password), and
`lsof` names each one's remote address the moment it arrives. A canary connection, a UDP connect to
the reserved address 198.51.100.1 that sends no packet, proves the stream live at the start and
again at the end. The field holds `verdict`, `why`, `allowed_hosts`, `destinations` (each
`{address, port, reports, processes, allowed}`), `unnamed` (connections whose address was never
read, each with `name_error`, why lsof could not read the process or null when it could, and
`this_machine`, the loopback addresses the process held on that port: empty when it held nothing
there, so the connection had closed before lsof could read it) and `refused` (below). An entry
whose `this_machine` is not empty is a report for which the only connection lsof saw on that port
was one to this machine itself. It is not counted as local and the run is `not-clean`: a report
names a process and a port and never an address, so it cannot be told from a report for a
connection to another host that had already closed while the process held one to this machine on
the same port. macOS 26.6.2 reports no connection to this machine, so there it is always that.
macOS 27.2 reports one, TCP and UDP, under a profile whose last rules are the refusal's two lines,
which is why the profile of drive calls ends with the line for this machine (claude-config#3700).
Under that text a drive helper that opens a page served on this machine reads clean; should a Mac
still report such a connection, the monitor excuses none of it.

`clean` means the monitor was proved live for the whole run,
every report it asked for itself arrived, or the kernel's own connection log stood in for the ones
that did not (#5236, below), and every destination was allowed; `not-clean` names what
was reached, and an unnamed connection is never clean; `unmeasured` gives the reason the monitor
could not see (not a Mac, `sandbox-exec` missing or refused, the canary never reported, a report
the monitor asked for never arrived, the reader of the report stream stopped on an error, the
supervisor killed). A request body or header is never
recorded: the monitor never sees one. Two limits, stated: a serve or drive helper that applies its
own macOS sandbox fails under this one, which shows as serve stopping, and the kernel collapses
repeated reports, so `reports` is a lower bound. `egress.jsonl` beside the receipt is the monitor's
own log of every report and every refusal as it arrived, and of every canary and test connection
as it was made.

**The egress method.** `egress.method` in `areas.json` says how a run's egress is judged, and
every receipt names the method it ran under, in `egress.method`. `measure` is everything above,
and it is what a project that names no method gets. `refuse` is for a Mac whose log withholds
sandbox reports, where a run that measures reads `unmeasured` nearly every time (#5393). Under
`refuse` serve, setup and every drive call run under one profile that refuses every connection to
an address that is not this machine's, and nothing is measured:

- `clean` means the block was proved on before anything of the project was run and again at the
  end of the run. The proof is a canary under the run's own profile file: each of its connects off
  this machine (UDP and TCP, to an IPv4 and an IPv6 address reserved for documentation) was
  refused by the sandbox, and its connect to this machine went through. `egress.proof` holds each
  run of the canary.
- `clean` does not mean the app tried nothing. A refused connection reads `clean`, because it was
  stopped before it left this Mac. The receipt says `method: refuse`, so a reader of a `clean`
  knows which of the two meanings it has.
- The verdict is `clean` or `unmeasured`, never `not-clean`. `unmeasured` gives the reason: the
  profile could not be written or applied, the canary could not run, one of its connects off this
  machine was let through or failed for another reason, its connect to this machine failed, setup
  did not run to its end, or the log showed a connection let through under the run's profile.
- `egress.refused` lists the refused attempts this Mac's log carried, which is how a project finds
  the host its app needs. The list decides nothing and is never whole: `egress.refusals.state`
  says `as-logged` or `unmeasured`, and neither says that nothing was tried.
- `refuse` cannot list outside hosts. A sandbox profile can name this machine or every host, and
  no single host, so no host can be let through. A file that says `refuse` with a host on
  `egress.allow` or `egress.setup_allow` that is not this machine is refused when it is read
  (`areas-refuse-outside-host`, naming the host). A project whose app or setup must reach an
  outside host uses `measure`.
- Not covered: a name lookup, which goes through a system service over a local socket, and work
  handed to a program that was not started under the profile.
- A stop ends what the run started outside its process groups under `refuse` as it does under
  `measure`, by the same rule: the monitor reads the process table for the whole run, and a list
  the stop could not read, or a process it could not end, turns a `clean` into `unmeasured` with
  that reason.
- A drive call makes no test connection under `refuse`. Before its helper starts it writes which
  process it runs in to this Mac's ledger of test connections, in a line no run counts as a
  connection, so what the drive helper starts is tied to the run and no other run on this Mac
  waits for a report of it. A call that cannot write that line fails (`drive-failed`) and runs no
  helper.

The merge check reads a receipt by its method. A receipt that names none is from before runs
recorded one and is read as `measure`, as it always was. A receipt that names a method the check
does not know is `egress-unmeasured`, whatever its verdict says.

**Setup.** A project whose app needs something fetched before it can be built (a dependency
install) gives that as `commands.setup`, with the hosts it fetches from on `egress.setup_allow`.
A package registry belongs on `setup_allow`, never on `egress.allow`: on `allow` the served app
could reach it for the whole run and still read `clean`. What a run does with setup:

- The supervisor runs setup once the monitor is live and before serve, from the worktree, and
  waits for it to end. `start` returns only after that, so it can take `setup_s` longer than
  `ready_s`. The run's deadline (`max_run_s`) is counted from serve's start. Setup's output is
  in `setup.log` beside the receipt.
- Setup runs under a profile of its own, so each connection it makes is reported as setup's. It
  is judged against `127.0.0.1`, `localhost`, `::1` and `setup_allow`, and against nothing on
  `egress.allow`. Serve and every drive call are judged against `egress.allow` as before, and
  nothing on `setup_allow` is allowed to them. A host both need goes on both lists.
- Setup's hosts excuse no host that a process is SEEN holding a connection to when setup has
  ended. Such a connection could carry the served app's data later. So once setup's process
  group is gone and the moment of its end is taken, and before serve is started, the monitor
  takes one listing of every open internet socket `lsof` can read (every program this user
  runs, whoever started it: a helper that left setup's process group and session is among
  them). A TCP socket counts in any state but LISTEN, and a UDP socket where it has a remote
  address.
- This catches an install that leaves a connection open by accident. It does not catch a setup
  command built to get around it, and setup is trusted not to hide a connection from the
  monitor on purpose. The listing shows a socket only while a process has it open, so a socket
  in transit between two processes (sent over a local socket and closed by its sender), or
  parked by any other means, is in no listing: its host keeps setup's excuse, and the socket
  can be taken back and used once serve is running. Read what a project's setup command runs
  before giving it a list of hosts. Two smaller limits. A process that got out of setup's group
  and connects during the wait of up to two seconds at setup's end, before the moment is taken,
  is judged against setup's list, since serve does not exist yet. And the listing holds no
  socket held by another user's process (root's).
- A host on `setup_allow` that is not on `egress.allow`, with a socket to it in that listing: every
  report of setup's to that host is judged against `egress.allow`, where it is on no list, and
  the run is `not-clean`. The entry carries `when: "open"` and `held_by` (the process, its pid, the
  port and protocol), and `why` names the holder. Every other report of setup's keeps its excuse
  (`when: "during"`). A socket to a host on both lists, or on neither, withdraws nothing.
- The holder need be nothing setup started. Another program that happens to hold a connection to
  the same host when setup ends (a second run's setup still installing, an editor's own install)
  makes the run `not-clean` too, and the record names it: run it again once that program is done.
  Never add the host to `egress.allow` to get past it.
- A listing that failed, timed out or could not be read excuses nothing alone: nothing shows
  whether a host was still held, so only a host on BOTH lists excuses what setup reached
  (`when: "unchecked"`), and `why` says why there was no listing.
- `egress.setup.open_connections` holds the listing's `state` (`taken`, `failed`, `not-taken`),
  `why`, how many `sockets` it held and `held`, the sockets to hosts on setup's list alone. No
  other program's address is recorded. `egress.jsonl` has the same as `setup-open-connections`.
- A setup that reaches a host outside its list makes the run `not-clean`, and `why` says it was
  setup. In the receipt each of setup's entries under `destinations` and `unnamed` carries
  `by: "setup"` and `when`, and `egress.setup` holds `state`, `why`, setup's `allowed_hosts`,
  `open_connections`, and when it started and ended. A project with no setup command has none
  of these, and its record reads as it always did.
- When setup's command ends, whatever is still running in its process group is killed before
  serve is started; `setup_left` in the receipt says whether anything was, and a group that
  outlives the kill makes setup one that did not run to its end. A process that got out
  of that group runs on beside serve and is ended when the run ends (`also_ended`, above). It
  keeps setup's profile, so its connections are still known as setup's. One it
  makes after setup ended (`when: "after"`) is judged against `egress.allow`, as the served app
  is. One whose time could not be read (`when: "unknown"`) is judged the same way, and the run
  then never reads `clean`. The moment taken for setup's end is the `setup-ended` event in
  `egress.jsonl`, beside the reports it is compared with. It is taken after setup's group has
  gone, once a test connection the monitor then made has been reported or two seconds later
  (the event's `settled` says which), and serve is started only after it: the kernel stamps the
  one line it folds a burst of reports into a few milliseconds after the connections.
- A setup that exits with anything but 0 or runs past `timeouts.setup_s` is ended, and serve is
  not started: `start` exits 8 with `setup-failed` and the last of `setup.log`, the receipt's
  `stopped_by` is `setup_failed`, and the project's stop command still runs.
- A `stop` asked for while setup runs ends setup and the run the same way, with nothing served,
  and the receipt's `stopped_by` is the stop's own reason (`stop`, or `caller_gone` where the
  run's lifeline ended), never `setup_failed`. `start` then exits 8 as `supervisor-failed`.
- Either way `egress` reads `unmeasured`, since nothing of the served app was measured, except
  where setup was seen to reach a host outside its own list: that run reads `not-clean`, as
  above, whatever else is missing.
- The limits are serve's: a connection setup closed before `lsof` could read where it went is
  never clean, whichever of the monitor's two readers missed it. On a machine with no reporting
  sandbox setup runs under no profile, as serve does there, and the run is `unmeasured` already.

Serve's profile refuses no connection. The profile of drive calls refuses one kind of connection and
no other (#3319, Dan's decision of 2026-11-24): a UDP connect to port 443 on any address but
loopback, by a process whose executable file is named `chrome-headless-shell`, the helper browser a
drive helper starts. That browser asks, before its first address lookup, whether a fixed public
IPv6 address could be reached. The attempt sends nothing and closes before `lsof` can read it, so
let through it would make every run with a browser `not-clean`. Refused, it never leaves, so `clean` still
means nothing left this machine for a host outside the allowed ones. What follows from the rule:

- Each refused attempt is recorded: a `refused` event in `egress.jsonl` (a connection that left is
  a `report` event, never the same kind), and an entry in the receipt's `refused`, each
  `{process, port, reports, pids, by_the_rule, mismatch}`. `why` says how many were refused, on a
  clean verdict and on a not clean one, apart from what left.
- The kernel's own word, `allow` or `deny`, decides which event a line is, never the message it
  carries. A line where the two disagree is nothing either profile is written to produce, so it is
  recorded with `mismatch` true and the run is `not-clean`: `allow` under the refusal's message is
  a connection that left, a `report` event judged like any other and never clean whatever host it
  reached, and `deny` under the reporting message is a `refused` event whose entry has
  `by_the_rule` false. `why` names each.
- Nothing else newly passes. The same browser over TCP, or over UDP to any other port, is reported
  and judged like any other connection, and so is the same connection by any other program in a
  drive call and by anything serve starts, an executable of the same name included.
- A page or app that would use HTTP/3, which is UDP on port 443, falls back in that browser to
  HTTP over TCP, which is reported. UDP to port 443 on loopback is not refused.
- The profile of drive calls is serve's profile, then the refusal's two lines, then serve's own
  line for loopback said again as the last rule, `(allow network-outbound (remote ip
  "localhost:*"))` (#3700, Dan's decision of 2026-12-15). A later rule wins, and with the
  refusal's lines last macOS 27.2 reported every connection a drive call made to this machine, by
  the browser and by any other program, so a helper that opened a page served here never read
  `clean`; macOS 26.6.2 reported none of them. With that line last, a drive call's connections
  to this machine are let through and not reported, as under serve's profile, and everything off
  this machine is reported or refused exactly as the bullets above say.
- The rule knows the browser only by the file name of its executable. Any program a drive helper
  starts from a file with that name gets the same refusal, and a helper browser under another name
  (a full Chrome, WebKit) gets none, so its probe is still reported.
- It fails closed. What a compiled profile reports cannot be read off its text (measured: with one
  line fewer, another program's UDP connect to port 443 was let through with no report), so each
  canary is three processes. One runs under serve's profile. One runs under the exact
  profile of drive calls as a program that is not the browser and tries the refused kind of
  connection: it must be let through and reported. One runs under the profile of drive calls with
  the refusal aimed at itself, every other rule and the order of the rules the same, the last line
  for loopback included (Dan's decision of 2026-12-15): it must be refused, and the refusal must
  reach the report stream. If any of the three is missing, or either profile cannot be written, the
  verdict is `unmeasured` with that reason. A report or a refusal that cannot be written to
  `egress.jsonl` stops the reader, and a run whose reader stopped on an error never reads `clean`,
  whenever it stopped: the verdict is `unmeasured` with the reader's error as the reason, and a
  `not-clean` one stays `not-clean` with the error said beside it. A refusal under
  this run's tag that the rule could not have produced (another process name or port, where
  `by_the_rule` is false) is `not-clean`.

A Mac may not write every report it is asked for (#3576). Measured on macOS 26.6.2 on 2026-11-24:
in each window of about a minute the kernel did not write 8 of the reports for programs not
signed by Apple (node, a Homebrew python, the helper browser: the ordinary serve and drive
helper), usually the first 8, so a serve that connected out a few times a minute went wholly
unreported and the run read `clean`. The monitor cannot see a report that was never written, so it asks for reports of
its own and counts them. It copies `/bin/bash` into the run's own folder (below), signs the copy
ad hoc with `codesign` (so it is a program not signed by Apple, with no compiler needed), and has that beat
program make a test connection of the canary's kind before the first canary, about once a second
for the whole run, and once more after serve is gone; the copy is removed when the run stops.
The receipt's `egress` records what was asked for and what came back: `beats` (`fired`,
`reported`, the first 20 `unreported`, and `failure` when the beat program could not be made or
run, or ended badly), `canaries` and `attach` (the canaries that show the stream is attached before
anything is counted). `canaries` counts by connection, since each canary is a round of three (see
above): `rounds`, then `fired`, `seen` and `unseen` (how many under each of `serve`, `drive` and
`refusal`). One test connection or canary connection that was never seen, whichever of a round's
three it was and whether or not a later round arrived whole,
makes the run `unmeasured`, saying that this Mac did not report every connection it was asked to,
and so does a beat program that could not be made or started, or that ended badly: the monitor
reads its exit status when it stops, and one that had ended by itself before the run was over,
that exited non zero, or that had to be killed makes the run `unmeasured` with that reason
(`egress.jsonl` records every ending as `beat-ended`). A connection that was seen outside the
allowed hosts still reads `not-clean`, with the gap said beside it.

Test connections are also made where the heartbeat alone leaves a stretch open: one right before
serve is started and one right after, and one right before each drive call's helper starts and one
right after it ends. The kernel's limit on reports is one for the whole Mac, so every monitor also
writes each test connection and canary it makes, and each report of one, to a ledger every run on
the Mac shares (`~/.claude-verification/egress-ledger`, one file a run, removed a day after its
last line; `VERIFICATION_HOME` does not move it). A run reads `unmeasured` when a test connection
around one of its drive calls was never reported or could not be made, when a drive call has none
after it (its helper was still running when the run ended, `drive` was killed, or `drives.jsonl`
logs more calls than the ledger closes), when another
run's test connection made while this run measured was never reported, or when the ledger could
not be written or read. The receipt records it as `egress.ledger`: `drive_beats` (`fired`,
`reported`, `unmade`, `unclosed`, `failure`), `other_runs` (`runs`, `unreported`, the receipt ids
they came `from`, `failure`) and `failure`.

A line in that ledger excuses a connection, so nothing a run serves or drives may write one
(#5267). Every sandbox profile a run uses refuses file writes under the ledger's folder, named by
its real path, and to each folder and symlink on the way to it, so the folder above cannot be
renamed away and another put in its place. Serve, a drive call and everything they start can
change nothing there, and write everywhere else as they would under no sandbox. The monitor and
the drive harness, which write the ledger, run under no profile. What this does not cover,
stated: a program the served app has launchd start runs under no profile, and nothing keeps it
out of the folder.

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

The kernel's own connection log is read too, by the same stream (#5236). macOS's kernel writes a
line for the TCP connects and UDP connects a process makes off this machine through a socket,
whoever signed the program, but not for a request made through NSURLSession, which left no line
when measured (#5274): a line names the process, its pid, both ports and the interface, and no address, and a
second line when the connection closes carries the bytes sent. The kernel writes at most 1,000
lines a minute for each protocol, for the whole Mac, and counts the ones it skips. The monitor
ties a line to the run by its pid: serve, anything in serve's process group and their descendants,
and whatever a drive call started, from a record it keeps of the process table as the run goes,
so a child that has exited can still be tied to its parent. A line by a process that is alive
under no sandbox is some other program's, since everything a run starts is under the monitor's,
and so is one by anything such a program started. The exception is a program that started during
the run with launchd as its parent, and everything that program started in its turn (#5267): the
served app can have launchd start one, and it then runs under no sandbox, so being under none
rules it out of nothing. A process under no sandbox is ruled out only when its line of parents
leads to a process that was there before the run. Each monitor's own short programs (a canary,
the test connection beside a drive call) say their pid in the ledger, for this run and for every
other run on the Mac, whose log shows them too.

The record of processes does not grow with the length of the run (#5685). A process that ended is
forgotten once 180 seconds have passed in which nothing led to it: no process still there and no
connection line kept to be judged has it in its line of parents. Serve, setup and the processes
from before the run that are still there are never forgotten. A line about a forgotten process can
be neither tied to the run nor ruled out, so it never reads as clean. The receipt's
`egress.processes` holds `seen`, how many processes were on record during the run, those there
at its start included, and `most_kept`, the most on record at once; it is null where the process
table was never read. More than 400,000 on record at once makes the run `unmeasured`.

Two rules follow.

- A connection in that log by one of the run's processes is judged like a report, on every Mac
  and whatever else the log could show: the monitor names it with `lsof` by the one socket that
  has its local port, and an address outside `egress.allow`, or one never read, makes the run
  `not-clean`. Only a line whose address a sandbox report for the same process and port also
  named is left to that report. No number of reports covers a line: a report says no protocol
  and is also written for what the kernel never logs, so the report beside a line may be for
  something else. So a connection that closed before its line could be named is `not-clean`
  even where a report for that process and port named an allowed host.
- A run whose only gap is reports this Mac never wrote (of test connections, of canary
  connections, of those beside drive calls, or another run's) reads `clean` where the log was
  whole for the run, and its reason says which reports were lost and that the kernel's log stood
  in for them. The log is whole only when every test connection the monitor made is in it, the
  kernel skipped no line during the run, every connection line could be read, every line was
  tied to the run or ruled out, and the kernel's settings for the log were the ones measured at
  the start and at the end. Where it was not, the run is `unmeasured` as before and the reason
  says why the log could not stand in. A line whose process was gone before the monitor ever saw
  it, or that started during the run with launchd as its parent, under a sandbox or under none,
  can be neither tied to the run nor ruled out, and one such line is enough. The same goes for
  whatever a program launchd started has started in its turn, at any depth and whether or not
  that program is still there, and for a process under no sandbox whose line of parents cannot
  be followed back to one from before the run. So a Mac on which launchd started some other
  program during the run, and that program or a child of it connected out, reads `unmeasured`
  where reports were also lost: in one 5 minute reading of a Mac in use, 31 of 1,177 connection
  lines were such lines, in 2 of the 5 minutes. One skipped line is enough too: a skipped line
  is never read as nothing having happened.

One kind of line is judged by nobody (#5267). The test connection beside a drive call is a UDP
connect to port 9 by a child of the drive harness, and the drive helper is a child of that harness
too. So while a test connection of a drive call has not said its pid, such a connect may be the
test connection or the helper's own. One that was read going to any address but the test
connections' own (198.51.100.1) is judged as the run's, like any other line. One to that address,
or whose address was never read, cannot be told apart, and the run is `unmeasured` whatever the
sandbox reported, with the lines in `egress.kernel.unjudged`.

That second rule also needs a reading taken by hand (#5274). The test connections come one a
second, so a stream that lost lines only when many came at once would show every one of them, and
no run can show of itself that it does not. The measuring command,
[scripts/kernel_log_measure.py](scripts/kernel_log_measure.py), fires 10 bursts of 25 connections
of the reader's own kind while the Mac is loaded (it starts itself in the Mac's one load window,
`tools/load-window.sh`, which only a checkout has: that of the checkout the command is run from
or of the one `--record` names, and the installed copy given neither measures nothing) and
counts the ones whose line reached the stream. Each result is a record in [kernel-log-readings.json](kernel-log-readings.json), under a
name somebody chose for the Mac that took it, with the macOS version, the date, the cores, the
load it ran under and the counts. A reading is matched by its macOS version alone: one reading
covers every Mac on that macOS version, whichever Mac took it, and a new macOS version needs a
fresh reading before the log can stand in there. The log stands in only on a macOS version that
has a reading which lost no line and none which lost one or whose stream said it lost messages.
A record that says it lost none is believed only when its own counts say so too: all 250
connections fired and logged within the 5 seconds the monitor waits at the end of a run, no line
skipped by the kernel, no loss said by the stream, and every busy loop and process launching loop
of the load window (its loops alone, never its helpers) running before the bursts and after. The
load is at least what the command asks for by itself, a busy loop for every core of the Mac that
took the reading and a launching loop for every two: a record taken under less was not taken under
load and is not believed, and the command refuses to start with less. A
reading that fired only some, that saw the kernel skip lines, or whose lines came late has a
verdict of its own, shows nothing either way and is not recorded. With no reading of that exact
version, with one that measured nothing, with a readings file that cannot be read, or with a
reading that came back as nothing, a run that lost sandbox reports is `unmeasured` and its reason
names the command. So take one after every macOS update, from any Mac on the new version:

    python3 ~/.claude/skills/verification-guides/scripts/kernel_log_measure.py --label <a name for this Mac> --record <a checkout of the claude-config repository>

`--record` writes the reading into that checkout's copy of the readings file, for a pull request:
nothing reads it until that is merged. It refuses the installed copy under `~/.claude`, which the
sync would send up with nobody having read it. A checkout the sync's change watcher could write
over is never written either (asked of `hooks/lib/sync-clone.sh`, the library the payload write
gate asks, where a watcher that cannot be read counts as live): `~/claude-config-sync` on a Mac
whose watcher runs, the primary checkout, or a worktree on the default branch. There the command
makes a fresh `git clone --depth 1` of that checkout's origin in `~/.claude-kernel-readings`
(never the temporary folder, which macOS cleans), commits the reading in it on a branch named for
the label and the date, and prints the clone's folder and the one command that pushes the branch.
It never pushes: run that command, then open the pull request. A linked worktree on a branch of
its own, or a Mac with no watcher, is written in place for you to commit, and is asked about again
just before it is written, so a watcher started while the reading was taken sends it to a fresh
clone instead. Where the library cannot be loaded or answered, the command refuses before it
measures anything, and a clone, branch or commit that fails names the step and records nothing.
The command prints a verdict for each of its two questions and exits 0 only when no line was lost
and a request through NSURLSession leaves a line (its header lists every verdict and exit). A reading that found lines missing or a stream that
lost messages is never written over by a later one that found none: whoever decides it no longer
holds removes it from the file by hand. The readings file holds what each reading found.

Nothing else is made up for by that log: a beat program that could not be made or ended badly, a
test connection beside a drive call that could not be made, a drive call with none after it, a
ledger that could not be written or read, an end canary that never arrived whole, or a reader
that stopped on an error is `unmeasured` whatever the log shows. What the log cannot show,
stated: it has TCP connects and UDP connects by a socket only, so a UDP datagram sent with no
connect (`sendto`), or a packet of any other kind, is recorded only by a sandbox report, and one
whose report was withheld is seen by nobody; a run can read `clean` beside it. The same holds for
a request made through NSURLSession, Apple's own HTTP client, to a host off this machine: the
measuring command's second question found that an `nscurl` request to 192.0.2.1 left no line on
macOS 27.2, and no socket for `lsof` to read, where a plain connect to the same address left a
line and the same request to this Mac's own address left one. Nothing in a run tells the monitor
whether serve made such a request, so where the log stood in, the reason says what the reading
found of NSURLSession, and a served app that uses it can read `clean` beside a request nobody
saw. The log was measured on
macOS 27.2 on 2026-12-16, for IPv4 and for IPv6 to addresses on the local network, and on
2026-12-19 for IPv6 through one kind of gateway route: a TCP connect and a UDP connect to an
unused address in a private /64 routed through a link local gateway on `en0` each left a line in
six readings of six (#5445). No other route for IPv6 beyond a Mac's own network was measured, and that one on
no other macOS version, so on a Mac that has a route the log was not measured through the log
stands in for nothing. The monitor reads the Mac's IPv6 routing table
(`netstat -rn -f inet6`) when the reader begins, after each test connection of the heartbeat and
at the end (#5267). A route counts unless it is one found on a Mac with no IPv6 beyond its
network: one tied to a single interface, as a tunnel's default route is, the loopback's, a link
local or multicast one, this Mac's own address, a neighbor on its network, or the prefix of the
network it is on. So a route through a gateway counts, for every address or for one prefix,
with one exception, which is only the kind that was measured: on macOS 27.2 exactly, a route for
a private /64 (a prefix inside `fc00::/7`) through a gateway with a link local address
(`fe80::/10`), on `en0`, with the flags `UGc`. A prefix of any other length or of public
addresses, a default route written whole or as two halves, and any other gateway, interface or
flags still count. So does that same route on every other macOS version, 27.2.1 and later
included, and where the version cannot be read. A
route seen at any one look counts for the whole run, and so does a table that could not be read
or was in a shape never measured. What the log shows of the run's own connections is judged on
such a Mac all the same. The receipt records it as `egress.kernel`: `state`
(`measured` or `unmeasured`) and `why`, `stood_in`, `reading` (the `macos` version, the `readings`
of it, `gap` saying why they let the log stand in for nothing, or null, and what they found of
`nsurlsession`), `lines`, `others`, `this_machine`, `failed`,
`unparsed`, `skipped` for each protocol, `test_connections` (`made`, `logged`), the first 20
`unreported` (process, pid, port, protocol, `family`, interface, addresses, those `outside` the
allowed hosts, `name_error` saying why an address could not be read, and the bytes and packets
sent where the connection had closed), the first 20 `untied` and the first 20 `unjudged`.
`egress.jsonl` has a `kernel` event for each line that may have been the run's when it was read.
Its `whose` is what was known then: `run`, or null for a line not yet tied to the run or ruled
out, which the test connection beside a drive call is until it has said its pid. The verdict
sorts every line again at the end.

So on a Mac that withholds reports this check can be relied on for a clean reading only where
the kernel's connection log was whole for the run, on a macOS version whose reading lost no line.
Where it was not, the run is `unmeasured`,
and in `block` mode a pull request that needs an area's run cannot merge on that receipt. A
monitor that refuses every host the project has not allowed, instead of watching for them, is
not built (#3576). A Mac that reports everything reads as before, but for what the kernel's log
adds under the first rule above. Three things are not covered by
the sandbox's reports alone, stated; the kernel's log shows a TCP connection or a connected UDP
socket among them wherever its line was read and tied to the run, and nothing else among them:
a run on a withholding Mac that starts and ends after a window's withheld reports are
spent (a second run within the minute) can still read `clean`, with every one of its test
connections reported; a window whose withheld reports all fall on connections by serve or the
drive helper, between two test connections, leaves no test connection unreported; and a report
withheld from a program that is no verification run's, or from a run whose monitor predates the
ledger, is seen by nobody.
Whether the work MacBook or another macOS version withholds reports is not established.

## CREATE

For a project that has no `.claude/verification/areas.json` yet.

1. Derive the areas from the code, not from memory. List every route the app serves (the router's
   own files: `app/` or `pages/` in Next.js, `src/routes` in SvelteKit, the router config in a
   React app, the screens of a native app) and every backend entry point (API handlers, workers,
   scheduled jobs, webhook receivers, queue consumers), each with its files. Group them into areas
   by what a person would check together; an area is one guide.
2. Propose ownership rules for each area and the exemptions with their reasons, then prove them
   against every tracked file: `git ls-files | python3 ~/.claude/skills/verification-guides/scripts/verification.py bucket .claude/verification/areas.json`
   must exit 0. Fix the rules until it does.
3. Settle the commands. Serve must be a local production build reading no production credential;
   read its env before writing it down. Where the build first has to fetch something (a
   dependency install), that goes in `setup` and never in serve, with the registry it fetches from
   on `egress.setup_allow` and never on `egress.allow` (Setup, above the profiles). A project whose areas are all native leaves out serve,
   ready and url unless it has something to serve. If the project has no drive helper, building one (a
   headless browser script or request sender the project owns) is its own issue in that project:
   the runner may never drive through the Playwright tools. Add `stamp` if the build can report
   its commit, and say so if it cannot.
4. Show Dan the areas, their ownership rules and the exemptions as a picker before writing
   anything: these rules decide which runs his merges need.
5. Write each guide from [guide-template.md](guide-template.md). Checks are judgments a person
   makes from what is on screen or in a response, three to six of them, never a restatement of a
   unit test. Run `verification.py guide check` on each.
6. Write areas.json with `"mode": "warn"`, run `verification.py areas validate .claude/verification/areas.json`,
   and land it all in one pull request in that project.

## MAINTAIN

A failing check is settled by the runner, not the builder. The runner saw the screen, so it
decides whether the code is wrong or the guide is, and records that as the check's `blame`:

- `blame: code`: the guide stands. The builder fixes the code and runs again. The guide is not
  touched to make the check pass.
- `blame: guide`: the check itself is wrong (a cache it did not allow for, a renamed control, a
  route that moved). The runner writes the replacement check and why in the record's
  `guide_edits`; the rendered comment shows the old check, the new check and why, side by side.
  The builder applies exactly that text to the guide in the same pull request, puts the same old
  check, new check and why in the PR body, and runs again at the new head. That run is judged by the
  base branch's guide still, so it records the check as not passed there and judges the new wording
  under `proposed`. Where the app meets it, the merge waits for Dan to approve the wording, and the
  failing record passes nothing by itself.

A check the run never got to see is neither. Its result is `unreached`, with no blame, and its note
says what stopped the run (a control the drive helper cannot press, a state nothing could set up).
It says nothing about the app and is never a pass. The builder gives the run a way to reach it, or
rewords the check, and runs again. What the run did see and found wrong is a `fail`, however little
of the check was left to see.

In `mode: block` the merge check refuses all three; in `mode: warn` it names them and merges, except
where a check this pull request rewrites waits on Dan (`check-edit-unapproved`; `held_areas`, below)
or on a new run (`check-edit-untried`). The tally counts them
apart either way (claude-config#5697): a check or a
done when item the app fails is `failing-record`, a check blamed on the guide is `guide-fault`, and
one the run could not reach is `check-unreached`. Each names its own checks and the step that mends
it.

A check keeps its number when it is edited, a new check takes the next free number, and retiring a
check is a pull request of its own saying why. When code moves, its area's `owns` patterns move
with it in the same pull request, proved again with `bucket`. When a runner is fooled, the trap
goes under Known traps.

A pull request that adds files adds their owner in the same pull request (claude-config#5263): a
pattern in the `owns` of an area the base branch already has. `merge_check.py need` names it under
`owner_hints`, each with the `files`, the `area` and the exact `pattern` to add, worked out from
which area owns the most files in the nearest folder above. The pattern is the new folder and
everything under it. It falls back to the file's own path in two cases: where its folder is not
new, and where the new folder also holds a changed file that already has an owner or an
exemption, which a pattern for the whole folder would give a second bucket. Add that pattern to
that area in
`.claude/verification/areas.json`, commit it to the pull request, and ask `need` again: the area is
then one the pull request touches, so it is run like any other. A hint whose `majority` is false
names the area with the most files beside the new ones, but no more than half of them: a folder
several areas share, where the lead says little. Check that area against what the files do before
adding the pattern to it, and add it to another area the base has where that fits better. Where a
hint names no area (no area owns a file in a folder above, or two are tied; `reason` says which),
choose the area by what the files do, and never settle it by exempting them.

The merge check accepts an owner this way only for a file the pull request itself adds. A new
area, an exemption, and an owner for a file the base branch already holds (`same_pull_request`
false) judge nothing until they merge, so each of those is still a pull request of its own first.
So is a new file whose name holds `*` or `?`, which no pattern names alone.

Before adding a pattern, read whether the pull request already holds one that did not count. A
hint's `not_counted`, and `say`, give the reason: the pull request's own areas.json was not used
(`head_areas_not_used`: GitHub did not answer for it, or it does not validate), or it gives the
file to an exemption or to an area it adds (`refused_owners`). For the first, ask `need` again once
that copy reads and validates, and add a pattern only if the file still has no owner then. For the
second, take the file out of that exemption or new area and give it to an area the base has.
Adding the hinted pattern on top of either changes nothing, and `need` would name it again.

## RUN

Before a pull request in an opted in project merges. One run covers every area the PR touches and
dispatches ONE agent, which is paid: say so when proposing it.

The main session:

1. Read the BASE copy of areas.json, so the PR cannot change what judges it:
   `git -C <checkout> show origin/<base>:.claude/verification/areas.json > <scratch>/areas.json`.
2. Find the touched areas: `gh pr diff <n> --name-only | python3 ~/.claude/skills/verification-guides/scripts/verification.py bucket <scratch>/areas.json`.
   An unowned or ambiguous file is covered by no run: run the areas that are owned, and fix the
   ownership rules (MAINTAIN), which block mode needs before the pull request merges. A file the
   pull request adds and gives an owner itself (MAINTAIN) is in no bucket of the base copy:
   `merge_check.py need` lists it under `added_owners` and counts its area in `run_areas`, so run
   that area too.
3. Read the head and base SHAs (`gh pr view <n> --json headRefOid,baseRefOid`) and make a nonce
   (`verification.py nonce`). Dispatch the runner from the MAIN session, never from a subagent: the
   runner proves its agent id from its own transcript, by the nonce in its brief.
4. Brief it with the text below, filled in. Read its hand back; for each failing check, act on its
   blame, and for each unreached one on what stopped the run, as MAINTAIN says. Where it hands back a refusal of the pictures (step 7 of its brief), the
   pull request's description is not known to hold this run's pictures: act on the refusal's own
   words, as Screenshots below says. Where a record says its pictures are owed, that section's
   paragraph beginning "A record cannot leave the pictures out" says how a record that owes none
   replaces it.

The runner's brief:

> You are the verification runner for PR #<n> in <owner/repo>, checkout <path>, head <sha>,
> base <base sha>, areas <a,b>, base areas.json at <scratch>/areas.json. Nonce <nonce>. Follow the
> subagent rules in payload/CLAUDE.md (installed as ~/.claude/CLAUDE.md):
> never call a Playwright tool (the Playwright gate refuses a subagent's call, and the browser
> belongs to the main session), keep your files in `<scratchpad>/verify-<n>/`, run plain commands
> with literal paths, and hand back a report rather than ending your turn to wait on anything. Do
> not edit, commit or push anything in the checkout, and never edit the PR's description yourself.
>
> 1. Start: `python3 ~/.claude/skills/verification-guides/scripts/run_session.py start --repo <path> --sha <sha> --base <base sha> --areas <a,b>`.
>    Run it, and `compare` in step 7, as a background command: while another run has the app, each
>    waits its turn and says so once a minute. Never stop the run it waits for, and never skip a step
>    because the app is in use.
>    It serves the head in a detached worktree and prints the receipt id and receipt folder. If it
>    refuses, report its line word for word and stop: nothing is running.
> 2. Read each area's guide from `<receipt folder>/guides/<area>.md`, which is the base branch's
>    copy and the one you judge by. Where `<receipt folder>/guides/<area>.proposed.md` is there too,
>    the pull request edits that guide's checks: it lists each one it words anew, adds or takes out. Read the PR's `## Done when`
>    (`gh pr view <n> --json body --jq .body > <scratchpad>/verify-<n>/body.md`).
> 3. Drive only through `python3 ~/.claude/skills/verification-guides/scripts/run_session.py drive <receipt id> --area <area> -- <helper arguments>`.
>    Set up the guide's state, reach the area, and judge each check yourself from what you see.
>    Name screenshots `<area>-C<n>-<word>.png`. Then judge the app by the wording of each check the
>    pull request adds or edits as well, from the same app, and put each under `proposed` in the
>    draft of step 8. Those results decide nothing and never change how you judged the base's check.
> 4. Each result is `pass`, `fail` or `unreached`. `unreached` is for a check or a done when item you
>    could not get to see at all; it carries no blame, and its note says what stopped you. Never call
>    that a `fail`, and never call something you saw go wrong `unreached`.
>    A failing check gets a blame: `code` when the product is wrong, `guide` when the check is.
>    For `guide`, write the new check and why. Where the pull request already edits that check and
>    the app passes its wording, that edit is filled in for you, so leave it out of `guide_edits`;
>    where its wording did not pass, write your own. Judge every done when item too.
> 5. Pictures, when `python3 ~/.claude/skills/verification-guides/scripts/screenshots.py shots <scratch>/areas.json --areas <a,b>`
>    lists any: shoot the head's before you stop it,
>    `python3 ~/.claude/skills/verification-guides/scripts/screenshots.py shoot <receipt id> --side head --areas-file <scratch>/areas.json`.
> 6. Stop, always, also when something above failed:
>    `python3 ~/.claude/skills/verification-guides/scripts/run_session.py stop <receipt id>`.
>    When `stop` exits non zero, report its refusal word for word in your hand back and start no
>    further run: the app may still be running and holding its port.
> 7. When step 5 listed pictures and step 6's stop exited 0, take the base's and write the section
>    with one command:
>    `python3 ~/.claude/skills/verification-guides/scripts/run_session.py compare <head receipt id> --base <base sha> --areas-file <scratch>/areas.json --repo <owner/repo> --pr <n>`.
>    It runs the base, shoots it, always stops it, then publishes the pictures and writes the
>    `## Screenshots` section into the PR's description itself. Keep what it printed or its refusal
>    word for word. Where only the write was refused, its last line, `base-run-kept`, names the
>    same command with `--base-receipt <base receipt id>`, which writes again from the base run it
>    kept without running it: run that once the refusal before it is dealt with, never a new base
>    run. After a refusal the description is not known to hold this run's pictures: do not write
>    them in any other way.
> 8. Write the draft `{"receipt_id", "nonce", "areas": [{"area", "checks": [{"id", "result", "note", "blame"}], "done_when": [{"id", "result", "note"}], "proposed": [{"id", "result", "note"}], "screenshots", "guide_edits": [{"check_id", "new", "why"}]}]}`
>    to `<scratchpad>/verify-<n>/draft.json`, render it with
>    `python3 ~/.claude/skills/verification-guides/scripts/verification.py record render --pr-body <scratchpad>/verify-<n>/body.md < <scratchpad>/verify-<n>/draft.json > <scratchpad>/verify-<n>/comment.md`,
>    and post it: `gh pr comment <n> --repo <owner/repo> --body-file <scratchpad>/verify-<n>/comment.md`.
>    Render refuses a running receipt, a check list that is not the guide's, done when items that
>    are not the PR's, a proposed check with no result, a missing screenshot and a guide blame with
>    no edit; fix the draft, never the guide.
>    An area's `screenshots` names every picture its record rests on: your own, and every head
>    picture step 5 shot for it (the `name` of each `head` entry step 5 listed). Render reads from
>    the run's own record which head pictures each area owes and whether step 7 wrote the section,
>    and refuses a draft that leaves one of them out (`render-pictures-left-out`) or whose run
>    wrote no section (`render-pictures-unpublished`). Where the pictures cannot all be shot and
>    written, because step 7 was refused or because `stop` exited non zero and it never ran, add
>    `"pictures_owed": "<one line saying what stopped them>"` to that area: the record then says
>    its pictures are owed, and the merge check reports it. Never add it where nothing is owed.
> 9. Hand back: the receipt id, the comment's URL, each failing check with its blame and note, each
>    unreached one with what stopped you, each area whose record says its pictures are owed, and
>    for the pictures of step 7 what it printed or its refusal word for word.

### Screenshots, when a touched area declares screens

[scripts/screenshots.py](scripts/screenshots.py) takes and publishes them, and the runner's own
`run_session.py compare` runs the base and writes them into the pull request's description
(claude-config#5227, #5277),
so a run that passes leaves the merge check's pictures check nothing to refuse. Steps 5 and 7 of
the runner's brief are these, in the same run:

1. Shoot the head, before step 6 stops the head run: `python3 ~/.claude/skills/verification-guides/scripts/screenshots.py shoot <receipt id> --side head --areas-file <scratch>/areas.json`,
   with the BASE areas.json the main session read. It calls the drive helper once a picture as
   `screenshot <path> <width> <light|dark> <file.png> <rows selector or -> <min rows>`, through
   `run_session.py drive`, and the helper saves the file into `VERIFICATION_RECEIPT_DIR`.
   [scripts/shoot_web.mjs](scripts/shoot_web.mjs) is a helper that does exactly that with the
   Playwright library, so a web project's helper can hand `screenshot` to it. A native screen is
   called as `screenshot-native <test> <frame> <width> <light|dark> <file.png> <min rows>`, and
   [scripts/shoot_native.py](scripts/shoot_native.py) does exactly that: it runs
   `commands.native_shot`, which `run_session.py drive` hands it in `VERIFICATION_NATIVE_SHOT`
   from the run's own copy of areas.json and never from a file in the receipt folder, where the
   served app can write (claude-config#5598). It runs it in the worktree with `VERIFICATION_SHOT_TEST`, `_FRAME`, `_WIDTH`,
   `_HEIGHT` (900), `_THEME`, `_FILE`, `_ROWS_FILE` and `_MIN_ROWS` set, each also with the
   `TEST_RUNNER_` prefix xcodebuild passes into a test. The app's test draws that frame offscreen
   (a window ordered back outside every display, never front), writes the PNG to `_FILE` and the
   rows it drew to `_ROWS_FILE`, and FAILS on a frame it does not know.
   [native/VerificationShot.swift](native/VerificationShot.swift) is that camera: copy it unchanged
   into the app's test target and hand `VerificationShot.shoot` the app's frame list, each frame
   with the rows it drew (its head comment shows the test). An ordinary test run names no frame, so
   the test skips. `scripts/test-shoot-native-swift.sh` builds it and shoots it through
   shoot_native.py on every macOS run of the suites. The picture is kept only when the test exited 0, wrote a PNG the asked width at a
   scale of 1, 2 or 3, and reported at least the minimum rows; a run of zero tests passes, so the
   picture is the proof. A SwiftPM command needs `--disable-sandbox`, since the run's own sandbox
   already wraps it.
2. Shoot the base and write the section, in one command (claude-config#5277):
   `run_session.py compare <head receipt id> --base <the PR's baseRefOid> --areas-file <scratch>/areas.json --repo <owner/repo> --pr <n>`.
   One run at a time per project, so it refuses a head run that has not stopped (`head-running`,
   exit 5) and one whose stop did not end clean, with the refusals `stop` gave it
   (`head-stop-unclean`, exit 8: its app may still hold the port the base run would be checked
   against), and a base run is never taken at the head, so it refuses a `--base` at the head run's
   commit (`base-is-head`, exit 6); neither runs anything, and neither does an areas file that
   names none of the head run's areas (`base-areas-none`) or whose run areas declare no screens
   (`screenshots-no-screens`). It fetches the base commit from origin where the checkout lacks it
   (`base-fetch-failed`, exit 3, when it cannot), starts the base run with `--scripts-of <head
   receipt id>` and only the head run's areas the areas file names (an area the pull request adds
   has no base picture), shoots it with `--side base`, and stops it whatever the shoot did: a stop
   that refuses is said first, with what the shoot refused or did not save after it, and nothing is
   written. A stop signal (SIGTERM, SIGINT or SIGHUP) while the base run is shot ends the shoot;
   one while it starts or stops waits for that to finish; either way the base run is stopped,
   `compare-signalled` is said, beside any refusal of the start or the stop, and nothing is
   written. It prints what the start, the stop and the write each print, in that order.
   Where only the write is refused, a last line, `base-run-kept`, names the rerun:
   `run_session.py compare <head receipt id> --base-receipt <base receipt id> ...` with the rest
   as before, which writes from that kept base run without running it again. It refuses a base
   run that has not stopped (`base-running`), whose stop did not end clean (`base-stop-unclean`,
   where only `--base` and a new base run go on), or that is at the head's commit. `run_session.py
   screenshots`, which `compare` runs for the write, takes the same words with `--base-receipt`.
3. The write publishes the pictures, then writes the `## Screenshots` block into the description on
   GitHub. It refuses a missing picture by area, screen, side, width and theme before uploading anything.
   In a private repository, and in a public one whose screens all use a seed declared synthetic, it
   adds the pictures to the orphan `pr-screenshots` branch through GitHub's git data API (no push),
   under `pr-<n>/<head sha>/`, linked by the commit that added them, keeping everything already
   there: nothing is ever pruned (Dan, 2026-11-10). In a private repository they show inline for
   anyone signed in with access and nowhere else (measured 2026-11-19, claude-config#2699,
   `PRIVATE_REPO_IMAGES`). A public repository with a seed not declared synthetic is refused
   `screenshots-need-private-link`: publish the pictures to a private Artifact page and run it again
   with `--link <that page>`, which uploads nothing.

What the write holds to:

- **Only the section changes.** A description with no block gets one at its end, and one with a
  block has that block replaced where it stands: never any other part of the description, which is
  kept character for character. The description is read from GitHub right before the edit, so a
  change somebody made while the pictures uploaded is kept. Nobody edits the description by hand
  for the pictures, and a block edited by hand is refused: its fingerprint is kept in
  `rendered-screenshots.jsonl` in the head run's own folder, where the served app cannot write.
- **The section shows the head the run checked.** Its manifest names the head receipt's commit. A
  section already in the description for the pull request's present head is never replaced by
  pictures of another commit (`screenshots-older-than-body`). A run whose head the pull request
  has since left still writes, prints `at_pr_head: false`, and the merge check refuses the section
  as stale where a pictured area changed since.
- **A write that failed is said, never passed over.** The command exits non zero with its refusal,
  and the head receipt keeps it as `screenshots_section` (`written`, `kind`, `detail`, the pull
  request and when), which `run_session.py status <head receipt id>` prints. `status` prints the
  run's own record (`kept/<id>/receipt.json`), never the receipt beside the run, and where that
  receipt is not the record it exits 4 with `receipt-disagrees` after printing. The refusals of the
  edit itself: `screenshots-body-unreadable` (GitHub would not give the description, or its answer
  named no head commit; the description was left as it was, and the pictures were uploaded only
  where the refusal came at the second read, just before the edit), `screenshots-body-markers` (the description holds
  block start or end lines that do not mark one block with a manifest that reads: stray ones, the
  two quoted in a person's own words, or a block damaged by hand. A person deletes them by hand,
  since nothing else in a description is ever removed),
  `screenshots-body-not-written` (the edit did not come back as made, its reason quoted; after a
  time out it may still have landed, so read the description before running it again) and
  `screenshots-body-unconfirmed` (GitHub answered the edit and the description it answered with
  does not hold the section). After the last two the pictures are published and only the edit is
  owed: run the command again.
- `screenshots.py publish` and `screenshots.py render` remain, for reading a manifest or a
  description before anything is written: neither one edits the pull request's description.

A record cannot leave the pictures out (claude-config#5632). `run_session.py start` keeps, in the
run's own record as `pictures_due`, the head pictures each of its areas owes: the ones
`screenshots.py shots` lists for it from the base's areas.json. `record render` holds a draft to
them. An area's pictures are all there when its `screenshots` names every one of them and the
run's record shows the section written (`screenshots_section`). Otherwise the draft either says
why in that area's `pictures_owed`, one line, or is refused: `render-pictures-left-out` names the
head pictures the list lacks, and `render-pictures-unpublished` says what the record shows of the
write. A `pictures_owed` where nothing is owed is refused too (`render-pictures-not-owed`), and
so is a run record that does not say what is owed in a way that reads (`render-pictures-unknown`).
A record rendered with `pictures_owed` says "pictures owed" in its area's heading, with the reason
under it, and the merge check reports it under the pictures check as `screenshots-owed` for as
long as it is the record judged, whatever the description holds by then. Where the head run took
every head picture and its stop ended clean, the main session writes the section, takes
`pictures_owed` out of the runner's draft, names every head picture in `screenshots`, renders it
again and posts the new record. Anything else takes a new head run and a new record: a head
picture it never took cannot be taken once it has stopped, since `drive` refuses a stopped run,
and a run whose stop did not end clean can never have its section written (`head-stop-unclean`).

If the runner ends without stopping, `run_session.py stop <receipt id>` from the main session
stops serve, runs the project's stop command and removes the worktree; the run's deadline does the
same unattended.

### When a session merges a pull request

This is the one home of the step the merge steps of `/next-issue` and `/orchestrate` point at
(claude-config#5226). The merge check only judges a run that exists and never starts one: 233 of
the 265 merges one work repository's tally would have refused had no run at all. So in either mode
it refuses a merge that needs a run and has none attempted at its head (claude-config#5284), and
this step is what makes the run. Before the main session merges a pull request, ask:

    python3 ~/.claude/skills/verification-guides/scripts/merge_check.py need --repo <owner/repo> --pr <n>

It makes the reads the merge check's hook makes, at the pull request's BASE commit, and asks the
merge check's own judgment with nothing tallied, receipts on this Mac included. It prints its
`decision` and a `say` sentence:

- `merge`: the base holds no areas.json, the pull request touches no checked area, or the merge
  check would accept the run record of every area it touches. Merge as usual.
- `run`: an area in `run_areas` has no run record the merge check would accept (`faults` says
  why, by area). Run the steps above for those areas, from the main session, and merge only once
  the runner's record is posted and its failing checks have been acted on as step 4 says. Until a
  run is attempted there the merge check refuses the merge, in `mode: warn` too.
- `unverified`: no run is needed or can help, but something no run mends is owed, which `say`
  names: an owner for a changed file no area owns, a model check area's Model check guides steps,
  or a guide missing on the base. In `mode: warn` the merge goes ahead unverified there and the
  merge check records it; in `mode: block` the merge check refuses it until that is done. An area in
  `held_areas` is the exception: its merge is refused in either mode until Dan approves the new
  wording of a check. The refusal gives no picker while something else holds the merge: in `mode:
  block` anything else `say` names, in `mode: warn` a run still owed, a rewritten check that waits on
  a new run (`check-edit-untried`) or a merge that does not pin its head, and in both, where
  `screenshots.mode` is block, pictures that are missing or that a run record says are owed. Settle that first, then send the merge with
  `--match-head-commit` and ask him with the picker its refusal gives.

A changed file no area owns does not stop the run of the areas that are owned: `run` comes with
the file named in `say` as owed. For each such file `owner_hints` and `say` name the area and the
exact pattern to add, and whether this pull request can carry it. Before merging, add the owner of
every file the pull request itself adds to this pull request, as MAINTAIN says, and ask `need`
again, which then counts the file's area: one pull request, where waiting for an owner to merge
first would take two. A hint with `same_pull_request` false is a file the base branch already
holds, whose owner is a pull request of its own.

Any exit but 0 is no answer, never "no run needed": 4 is a read GitHub did not answer, a list of
files GitHub cut short, or an areas.json that does not read, 2 is
a command written wrongly, and any other is the tool failing. Do not merge on any of them: ask
again, and say the line to Dan if it fails again. One run at a time per project, so a second run
waits for the first, and pull requests waiting on runs merge one after another.
A run that refuses to start, or ends at its deadline (`timeouts.max_run_s`), says so word for word:
tell Dan. In `mode: warn` a run that started and ended at its deadline was attempted, so the merge
goes ahead and the merge check records what is missing; one that refused to start left nothing, so
the merge check refuses the merge until a run starts, and merging without one is Dan's call, with
the override below. In `mode: block` the merge waits for a passing run. The run starts here, at the merge, rather than when
the pull request opens, because its record counts only at the head it ran at (or at an earlier one
whose area the pull request's own patch has not changed since), and review fixes go on moving the
head until the merge.

## Model check guides

A by hand guide checks what a person sees. Some rules are about the order things happen in: a
retry after a slow reply, a timeout that fires while the reply is on its way, two requests for one
record at once. No screen shows those, and a test covers only the orders somebody thought to write.
A model check writes the code's steps down as a small TLA+ model and has the TLC checker try every
order they can happen in, against rules Dan approved. A rule about every input to a calculation is
not this kind: that is a property test (claude-config#3450).

What one cost, measured once on 2026-11-22 in a work repository (#3471): one agent, about 376,000
tokens and 35 minutes, 61 checker runs, on one defect where an update to an outside system could be
delivered twice after a slow reply. It reproduced that defect, ruled out two of three proposed
fixes and found a gap a code read had missed. One sample: say the cost when proposing one, since
the agent is paid.

The guide is the guide of an area like any other: areas.json lists it, the area's `owns` patterns
are the files the model was written from, and `bucket` finds it touched as it finds any area. Its
`## Last checked` section records the commit it was last checked against and the result.
`verification.py guide stale <areas.json> <area> [--repo <checkout>]` lists the owned files changed
since that commit, committed or not (a new file git ignores is left out), and exits 9
(`guide-stale`) when there are any or the guide says `never`, so a change to those files means
running it again; 3 (`commit-missing`) when the checkout lacks the commit. A model check area is
never served or driven: leave it out of the runner's `--areas`, and run it by the steps below
instead.

When a plan's `Must always be true` list ([../milestone/MUST-ALWAYS-BE-TRUE.md](../milestone/MUST-ALWAYS-BE-TRUE.md),
claude-config#3457) holds a rule about order that nothing keeps true yet, the session offers a model
check for it by AskUserQuestion picker. Offered, never required: whether a plan must name one is
Dan's open question on #3471. The guide keeps the plan's rule numbers, and once it exists the plan's
rule names it as a `model check`, by the guide's path.

### The tools

A model check needs a Java runtime and the TLA+ tools jar (`tla2tools.jar`). Before anything else:

    python3 ~/.claude/skills/verification-guides/scripts/model_tools.py check

Exit 0 with `"ready": true` means java starts and the jar's SHA-256 equals the 64 hex characters
recorded beside it (`<jar>.sha256`), and nothing more: the script compares the jar with that file
and cannot tell where either came from. Any other exit means the model check could not run, with
one `verification: model-tools-<kind>:` line per reason: never report that as a pass, and never
fall back to reasoning about orders by hand and calling it checked.

On first use the tools are absent. Installing them is an asked step, for two reasons: it downloads
and installs software on Dan's Mac, and it decides what the jar is trusted against. Ask him by
AskUserQuestion picker first, naming what goes where (a Java runtime, and the jar from the TLA+
project's own release page into `~/.claude-verification/tools/`, outside `~/.claude`, so the sync
never carries it) and what would be written into `tla2tools.jar.sha256`. The TLA+ project's release
notes give a SHA-1 for the files of some releases and a SHA-256 for none: of its five newest
releases, v1.8.0, v1.7.4 and v1.7.2 had a SHA-1 and v1.7.3 and rolling had none. For the two newest
(v1.8.0 and rolling) GitHub shows a SHA-256 digest of its own beside each file, worked out by
GitHub when the file was uploaded and not by the project. All of that was read from GitHub on
2026-11-29, and it differs from one release to the next, so read the release being installed. A
SHA-1 in the record is refused as `model-tools-unverified`, and so is GitHub's digest with its
`sha256:` prefix left on. A SHA-256 the session computes from the file it has just downloaded
proves nothing, because it matches whatever arrived: never write that into the record and call the
jar verified. Which of these, if any, the jar is trusted against is Dan's decision. Dan decides what
to trust (#3471); until he has, the record stays unwritten and the model check could not run.

### The steps, in order

The agent doing a model check is held to each step, and says in its report which it did.

1. **Rules first.** Write each rule as one sentence in the words a user of the feature would use,
   with its good outcome (what must still be able to happen beside it), and one line on what the
   rules leave out. Take them from the plan's list when there is one. Each rule is approved by Dan,
   one sentence at a time, before anything is modeled: ask with AskUserQuestion, show him what the
   rules leave out in the same question, and wait for his answer. If Dan is asleep or away (sleep
   mode is on), the session holds the question for his return, writes nothing modeled, and goes
   on with other work: it never picks for him, and silence is never approval. His approval date
   goes on each rule's `Approved by Dan:` line.
2. **The model is written from the code**, read at the commit being checked, never from an issue,
   a plan or a memory of how it works. Each step in the model names the file and function it stands
   for in `## Model`, and every bound the model sets is written beside what the code allows.
3. **Each rule is shown not to pass emptily.** For every rule, check that its good outcome can
   happen in the model (state its opposite as a rule and see the checker break it). A rule that
   holds in a model where nothing happens proves nothing; fix the model.
4. **A known defect must fail first.** Where a defect is known, the model of today's code must
   fail the rule it breaks before any fix is modeled. A model of broken code that passes is a
   wrong model: fix the model, never the rule.
5. **Each proposed fix is checked**, one model per fix. Each fix that passes is then broken on
   purpose (take out the part that is meant to matter) and the check must fail; a fix that passes
   both ways is not proved.
6. **No rule is loosened to get a pass**: not its sentence, not a bound made smaller than the code
   allows, not a step left out. A rule that needs changing goes back to Dan as step 1.
7. **The shortest failing path is reported in plain words**: numbered steps of what happens (the
   update is sent, the reply is slow, the retry fires), never a dump of the checker's states.
8. **Record it.** Write the commit and the result under `## Last checked` in the same pull request,
   and run `verification.py guide check` on the guide.

### Where it came from

The steps above are adapted, in our own words, from the `create-formal-verification-skill` skill in
the pstack plugin (MIT license), first tried on 2026-11-22 (#3471). No text of it is copied here.

## The merge check

`hooks/require-verification-run.sh` (claude-config#1529) judges every merge in a repository whose
pull request's BASE commit holds `.claude/verification/areas.json`, through
[scripts/merge_check.py](scripts/merge_check.py), which reads everything through
`verification.py`. It reads areas.json and the guides from the base commit, so a pull request
cannot change what judges it: a file no bucket owns needs an owner merged first, and a guide the
pull request edits counts only once it has merged. A run judges by the same copy (#5686): `start`
takes the base commit and keeps its guides, so a pull request that edits a guide passes when the app
meets the base's checks. The record holds the commit those checks came from (`guide_from`, null for
an area the base has no guide for) and, under `proposed`, each check the pull request edits, adds or
takes out, with both wordings and how the app did by the new one, which passes nothing by itself.

Where a check did not pass in the base's words (the app failed it, or the run could not reach it) and
the app meets the pull request's, and nothing else is wrong, the merge waits for Dan in either mode (`check-edit-unapproved`). The refusal gives the exact
picker to ask him, with both wordings. His yes covers that wording in that pull request alone, is
read from the session he gave it in (`hooks/lib/check-edit-merge.py`), and is asked for at the merge,
never before. Wording changed after the run, or a run with another
fault of its own, is `check-edit-untried` and holds the merge in either mode: run the area again. He is not
asked while anything else holds the merge, about wording the app fails too, or about a check taken
out, which merges in a pull request of its own first. When the
base's guide changes after the run, the refusal is `base-guide-changed`: it names the checks that
changed, and only that area is run again. One narrow case reads the pull request's own
areas.json, and only when the pull request changes that file (claude-config#5263): a file the
pull request itself adds (status `added` in its list of files), which the base gives no bucket,
is owned by an area the base already has when the head's areas.json puts the file in that area and
in no other bucket. A new area and an exemption own nothing until they merge, a file the base
already holds is judged by the base alone whatever pattern the head adds, and a head areas.json
that cannot be read or does not validate leaves the base to judge alone.

A merge passes when every changed file lands in exactly one bucket and each touched area's newest
record at the head (or at an earlier commit since which the
pull request's own patch leaves the area alone; a file the base branch alone changed, merged into
the branch since, does not count, claude-config#3574, and a file the pull request changed at the
run and no longer changes makes the record stale whichever area owns it, claude-config#3838)
passes every check and done when
item (or each check that did not pass is one whose new wording the app meets and Dan has approved),
with its receipt on the merging machine showing serve stopped, a clean egress verdict, a
build stamp equal to the record's commit, and a successful drive call for the area, and the record
exactly as `record render` wrote it from that receipt (its fingerprint in `rendered.jsonl`), all of
it read from the run's own folder and none from the receipt folder the served app can write. The
merge must pin that head with `--match-head-commit`.

In `mode: warn` a merge goes ahead on a run that was attempted, whatever the run found (but for a
check this pull request rewrites that waits on Dan's approval or on a new run, above), and the full verdict reaches the
session. A merge that needs a run (an area `merge_check.py need` would
name in `run_areas`) with none attempted at its head is refused, with the RUN step named, and so is
one of which that cannot be told: GitHub did not answer for the pull request's files or comments,
or cut its list of files short (claude-config#5284). A merge that does not pin the head judged
(no `--match-head-commit`, or one naming another commit) is refused as well wherever a run
verifies an area it touches, whatever its run found: an auto merge that pins nothing can land a
later push no run was attempted at. A run counts as attempted for an area when
either holds, and nothing else does:

- the pull request's comments hold a well formed `verification-run` record for the area made at the
  head, or at an older commit since which the pull request's own patch leaves the area alone (the
  rule a record is accepted by), whatever its checks found;
- this machine keeps the record of a run `run_session.py start` made at the head naming the area
  (`kept/<id>/receipt.json`), with the receipt beside that run still that record, so a run that
  started and never posted a record, or ended at its deadline, still counts.

A malformed record block alone, a record made before a later change to the area, and a record whose
"still describes the head" read GitHub did not answer are no attempt. Neither is a run at the head
that is refused: one whose receipt was rewritten or taken away (`receipt-disagrees`), one that
keeps no record of its own (`run-not-kept`), one whose record does not read. The refusal then says
a run was started at the head and is refused, with its receipt id and why, in place of saying no
run was attempted. An area a run cannot mend (a model check area, a guide missing on the base) and a changed
file no area owns never ask for a run, so they merge unverified in warn as before. Refused or not,
the verdict is added to a
tally under `~/.claude-verification/merge-tally/`, as a block mode verdict is with its mode, and a
pull request counts once, by its latest verdict. The tally also holds the merges
no hook saw, made on the GitHub website, by another tool, or with `ALLOW_UNVERIFIED_MERGE=1` at a
head the gate had not judged (the override leaves the gate before it judges):
`merge_check.py unseen` reads the pull requests merged into the default branch since the tally began
and adds each one the gate did not judge at the head that merged, once per pull request. `need`
judges it (claude-config#5748): a pass only where its answer is `merge`, and otherwise not passed, with the
kind `unseen-merge` beside the faults `need` named. A need that could not be read is not a pass
either, and the next count asks again, as it does for a merge counted before any was judged. Each
line keeps `need`'s answer and its reason. A pull request whose base commit holds no areas.json is left out, one in
block mode is counted with its mode, and one that does not read is not a pass. The notice hook starts that count for each repository every 6 hours, in a
process of its own, and an hour after a read that failed. One count of a repository runs at a
time, held by a lock the system drops with its holder, and it reads as the active gh account or,
where that one cannot see the repository, as another signed in one, the active account never
switched. A failed read of the list of merges or of an areas.json (GitHub not answering, more
closed pull requests than the 30 pages one count reads, the GitHub allowance kept for merges)
adds and removes nothing; it is recorded in `<name>.unseen` beside the tally, and the verdict and
the question then say the rate may read high, with why. `hooks/verification-tally-notice.sh`
asks Dan in the main session whether to switch a repository not in block mode to `block` only when the pass rate
over the last 50 pull requests judged has moved 10 points or more since he was last asked (or since
the rate was first measured), or has held at 90% or more across the last 7 days, which recommends
Switch to block; never on a count of merges alone (claude-config#5226). The numbers and the rule
are `tally_due` in `verification.py`; the question names the refusals by reason, and the mark of
the last ask, beside the tally, holds the rate and time it was asked at. It waits while a count of
the merges no hook saw is running, and where they could not be counted it says so and recommends
Keep warn. Before the rule changed,
one work repository was asked about 77 times in 385 merges while its weekly pass rate stayed
between 23% and 43%. The merge steps run the verification first, as "When a session merges a pull
request" says. The override is `ALLOW_UNVERIFIED_MERGE=1 <the same command>`.

The same check judges the pictures (claude-config#2516), under `screenshots.mode` rather than
`mode`. For a UI pull request it names, by area, screen, side, width and theme, every picture the
body's `## Screenshots` block lacks, and refuses a block that is missing, malformed, edited after
render, stale (taken before a later change of the pull request's own to a pictured area, taking
back a change the pictures show included; whose change a file of a pictured area was is told by
the rules a run record is held to, so a merge of the base branch alone does not make them stale,
claude-config#3838), linking a file the branch does not
hold, or showing pictures of a seed not declared synthetic in a public repository. A run record
that says its area's pictures are owed is reported here too, as `screenshots-owed` with the
record's reason, until a record that owes none is posted (claude-config#5632). In `warn` the
merge is allowed and the verdict reaches the session even when the run records pass in `block`;
the screenshot kinds are added to the tally in both modes. The block switch is present and off: a project
moves to `"screenshots": {"mode": "block"}` once warn has been seen working for a week
(claude-config#2697; the first project is claude-config#2698). Its own
override is `ALLOW_NO_SCREENSHOTS=1 <the same command>`, which lifts the pictures check alone.

## Not built yet

These are what the merge check expects that nothing here can supply yet, said rather than faked:

- **Build stamp.** Recorded only when the project's `stamp` command prints one; otherwise
  `build_stamp_source` is `none`.
- **Drive helpers.** Each project supplies its own; only the screenshot verbs ship here
  (shoot_web.mjs for a route, shoot_native.py for a native screen).
- **The native app's frame list.** The camera ships here (native/VerificationShot.swift); each
  native app's test supplies its frames.
- **A model check's record.** The merge check reads no model check guide's `## Last checked`, and
  no run record verifies a model check area, because a served run checks no model. So the merge
  check refuses the area as `model-check-area` whatever record the pull request carries: the guide
  on the base branch decides the kind, and a pull request that rewrites that guide as a by hand
  guide is judged by the guide it found, not the one it wrote. A pull request touching one is
  reported as unverified in `warn`, and in `block` it merges only on the deliberate override
  (#3471).
