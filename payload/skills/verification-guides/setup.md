# Verification guides: setup

Part of [SKILL.md](SKILL.md), its section "The files". What this text calls above about ending what a
run started is in [run-record.md](run-record.md).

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
