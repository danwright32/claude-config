# Verification guides: what a profile refuses, withheld reports, and the ledger

Part of [SKILL.md](SKILL.md), its section "The files". What this text calls below about the run's own
folder is in [run-folders.md](run-folders.md).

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
