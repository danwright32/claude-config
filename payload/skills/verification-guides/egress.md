# Verification guides: the egress verdict and the egress method

Part of [SKILL.md](SKILL.md), its section "The files". What this text calls below about what a
profile refuses, a Mac that withholds reports and the ledger is in
[egress-reports.md](egress-reports.md), and about the kernel's own log in
[kernel-log.md](kernel-log.md).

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
