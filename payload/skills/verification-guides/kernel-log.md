# Verification guides: the kernel's own connection log

Part of [SKILL.md](SKILL.md), its section "The files". The verdict and the test connections this text
builds on are in [egress.md](egress.md) and [egress-reports.md](egress-reports.md).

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
