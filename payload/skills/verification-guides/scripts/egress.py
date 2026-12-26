#!/usr/bin/env python3
"""The egress monitor of a verification run (claude-config#1571), owned by run_session.py's supervisor.

What it measures: every connection that serve's process tree and the drive helper open to any
address other than this machine's loopback, for the whole run, judged against the hosts the
project's areas.json allows (egress.allow, always including 127.0.0.1, localhost and ::1). It
never sees, and so never records, a request body or a header: only the process, the port and the
remote address.

A project's setup command (commands.setup, claude-config#5343) is measured the same way and
judged apart. It runs to its end before serve is started, under serve's profile with a tag of
its own (SETUP), so the kernel's report says of each connection that setup made it, and those are
judged against setup's own hosts (egress.setup_allow, with this machine) and never against the
app's. Neither list adds to the other: a package registry on setup's list is a host the served
app still may not reach. Four things keep setup's hosts for setup alone:
  * the tag is the profile's, and the supervisor starts serve and every drive call under
    profiles of their own, so what they and their children do is reported under serve's tag;
  * a report under setup's tag that the kernel wrote after setup was over, by a process setup
    left running, is judged as the app's, by the stamp of its own line against the moment the
    supervisor found setup's command gone, and one with no stamp to read is judged as the app's
    too and keeps the run from reading clean (Monitor._placed, setup_gap);
  * the reader of the kernel's connection log ties a line to setup by setup's own process and
    judges it by the same moment (Kernel.setup);
  * setup's hosts excuse no host that a process is seen holding a connection to once setup is
    over. A connection held then could carry the served app's data, so right after that moment,
    and before serve is started, the monitor lists every open internet socket lsof can read,
    whoever holds it (open_sockets), and a host on setup's list alone with a socket in that
    listing is judged as the app's, with the process holding it named. With no listing,
    nothing shows which hosts should judge what setup reached, so only a host on both lists
    excuses it (Monitor._open_connections, _judge_reports). The listing holds a socket only
    while a process of this user has it open, so it catches a connection left open by accident
    and not one hidden on purpose (a socket in transit between processes is in no listing).
A project that sets up reads `clean` only where setup was started, ended and exited 0. The
supervisor starts no serve after any other setup, and that run is `unmeasured`, or `not-clean`
where setup was seen to reach a host outside its own.

How, and why this way (measured on macOS 26 without a password, 2026-10-23; see the PR for #1571):

  * serve and the drive helper run under `sandbox-exec` with a profile that ALLOWS every outbound
    connection but asks the kernel to REPORT each one whose remote is not localhost, tagged with
    this run's id. A sandbox is inherited by every descendant whatever its process group or
    session, so a child that daemonizes is still seen. Serve's profile refuses no connection, and
    no write but one into the monitor's own ledger (below): the app behaves as it would anywhere
    else.
  * ONE kind of connection is refused, in the profile of drive calls only (claude-config#3319,
    Dan's decision of 2026-11-24): a UDP connect to port 443 on any address but this machine's
    loopback, by a process whose executable file is named chrome-headless-shell, the helper
    browser the drive helpers start. Before its first address lookup that browser asks whether a
    fixed public IPv6 address could be reached, with a UDP connect that sends no packet and is
    closed before lsof can read it, so every run with a browser was not clean. Refused, the
    attempt never leaves, so `clean` still means nothing left this machine for a host outside
    the allowed ones. Each refusal is
    reported by the kernel with a message of its own, written into the record as an event of its
    own (`refused`, never `report`) and counted in the receipt's `refused`, apart from every
    connection that left. Nothing else is refused: the same browser on TCP, or on UDP to any other
    port, is reported like any other connection, and so is every other program and all of serve,
    an executable of the same name included. A page that would use HTTP/3 (which is UDP on port 443) falls back to
    HTTP over TCP, which is reported. A refusal carrying this run's tag that the rule could not
    have produced (another process name, another port) makes the run not clean. The kernel's own
    word decides what a line is, never its message: `allow` under the refusal's message is a
    connection that left and is recorded as a `report`, `deny` under the reporting message is a
    `refused`, each is marked `mismatch`, and either makes the run not clean.
  * The reports are read live with `log stream`, which needs no root. They name the process and
    the port but spell the address as `*`, so each report is NAMED by reading that process's open
    sockets with `lsof` the moment it arrives. A connection that closed before then, or whose
    sockets lsof could not read (it failed, timed out or could not run), stays in the receipt as
    unnamed, each saying which of the two it was, and an unnamed connection is never clean (fail
    closed).
  * A report whose process held, on that port, ONLY a connection to this machine is unnamed too,
    and never clean, and the record keeps it apart (`this_machine`) from one that had closed. It
    arises two ways, and nothing a report carries tells them apart. Where a Mac reports a
    connection to this machine after all (macOS 27.2 does under a profile whose last rules are
    the refusal's two lines, for TCP and UDP, with the line of profile_text that should keep it
    unreported in place before them), it may be that very connection. Everywhere, it may be a
    connection off this machine that had already closed while the process held another, to this machine, on the same port,
    and on macOS 26.6.2, which reports no connection to this machine under either profile, that
    is the only thing it can be. The kernel writes a connection to this machine as
    `remote:*:<port>` like any other (measured on macOS 26.6.2 under a profile that reports
    everything), so the line cannot say. Two ways to excuse it were measured and rejected. What
    lsof shows is what the process holds, not which connection the report was for. A message of
    its own on the line for this machine does arrive on every such connection, but the kernel
    folds repeats by process and port whatever their message: 12 connections to this machine and
    then one off it, on one port, arrived as one line and "12 duplicate reports" all under the
    local message. The sound fix is a profile under which that Mac reports no connection to this
    machine again, as serve's does: the profile of drive calls says the line for this machine
    again as its last rule (drive_profile_text, claude-config#3700). The monitor still excuses no
    such report, should a Mac write one under that text.
  * The stream is proved live by a CANARY, a process under a profile of its own (tagged apart, so a
    reused pid can never pass a real connection off as the canary's) that connects a UDP
    socket to 198.51.100.1 (TEST-NET-2: reserved, and a UDP connect sends no packet at all). The
    monitor counts as started only once every report of the start round arrives, and the run's
    verdict counts only once every report of an end round, fired after serve's whole process group
    is gone, has arrived.
    Anything less is `unmeasured` with the reason, never `clean` (L1, L98, L557).
  * Each canary is a round of three processes (CANARY_PARTS), because what a compiled profile
    reports cannot be read off its text (see refusal_rule). One runs under serve's profile. One
    runs under the exact profile of drive calls and tries the refused kind of connection as a
    program that is not the helper browser: it must be let through AND reported, or that profile
    hides or refuses more than the one connection chosen. One runs under the profile of drive
    calls with the refusal aimed at itself, every other rule the same and in the same order: it
    must be refused, and the refusal must reach the report stream. A round counts only when all
    three arrived. Anything less is `unmeasured` and says which part was missing. A report or a
    refusal that cannot be written into the record stops the reader, and a run whose reader
    stopped on an error, whenever it stopped, never reads `clean`: it is `unmeasured` with that
    error, or stays `not-clean` with the error said beside it (see judge).
  * A Mac may not WRITE every report it is asked for (claude-config#3576, measured on macOS 26.6.2
    on 2026-11-24: in each window of about 60 seconds the kernel did not write 8 of the reports for
    programs not signed by Apple, counted across every profile and process. In 17 windows before
    a restart of the Mac they were the first 8; in the windows measured after it, the first 5 and
    then 3 more about 8 seconds on. Programs signed by Apple were never withheld; refusals still
    held). So a serve that connects out a few times a minute can go wholly unreported. The monitor cannot
    see a report that was never written, so it asks for reports of its own and counts them:
      a. the BEAT PROGRAM, an ad hoc signed copy of /bin/bash made in the run's own folder (cp, then
        codesign, no compiler) and checked to be ad hoc signed, since only a program not signed by
        Apple is withheld. It makes one test connection (the canary's kind: a UDP connect that
        sends no packet, to 198.51.100.1, under a tag of its own, on a port that names it) before
        the first canary, one about every second for the whole run, and one after serve is gone.
        Every one is recorded when made and marked when its report arrives.
      b. every canary connection fired counts too, all three of every round (its report under
        serve's profile, its report under the profile of drive calls and the record of the one the
        sandbox refused). They are counted by connection and never by round: a round whose first
        report came says nothing of its other two.
    Any test connection or canary connection never seen makes the run `unmeasured`, never `clean`:
    this Mac did not report every connection it was asked to, so finding nothing proves nothing. A
    connection that WAS seen outside the allowed hosts still reads `not-clean`. A beat program
    that cannot be made or run is `unmeasured` too, with the reason, and so is one that ended
    badly: its exit status is read when it stops, and a program that had ended by itself before
    the run was over, that exited non zero or that had to be killed is the reason. The rule rests
    on no count, no order and no window length: one missing report is enough.
  * So that a report missed because the stream had not attached yet is never read as a withheld
    one (1 of 27 starts lost its first canary that way), the stream is first shown attached by an
    ATTACH canary: /bin/bash itself, signed by Apple, fired until one is reported. Unseen attach
    canaries are counted in the receipt and prove nothing either way.
  * Two stretches the heartbeat alone leaves open are closed from both ends (claude-config#3576).
    The supervisor asks for one more test connection right before it starts serve and one right
    after (beat_now), and `drive` makes one right before the drive helper starts and one right
    after it ends (drive_beat): the helper runs in a process the monitor never meets, so those two
    are written to a LEDGER, a file a run in one folder a Mac, when made, and the monitor marks
    each there when its report arrives. A drive call's test connection never reported, one that
    could not be made, or a call with none after it (the helper was still running when the run
    ended, its harness was killed, or the harness's log of the calls that ended, drives.jsonl,
    holds more calls than the ledger closes) makes the run `unmeasured`.
  * The kernel's limit on reports is one for the whole Mac, so another run's test connections can
    take the withheld reports and leave this run's serve the rest, with every one of this run's
    own reported. So each monitor writes every test connection and canary it makes to the same
    ledger, and its report, and before a run may read clean it reads every other run's lines: one
    made while this run measured and never reported makes this run `unmeasured`, and so does a
    line of the ledger that cannot be written or read. A report still outstanding there is waited
    for no longer than SETTLE_S after it was asked for.
  * A line in the ledger excuses a connection, so nothing that runs under a run's profiles may
    write one (claude-config#5267). Every profile refuses file writes under the ledger's folder,
    named by its real path, and to each name on the way to it, so the folder above cannot be
    renamed away and a symlink put where it was (ledger_rule). The monitor and the drive
    harness, which write the ledger, run under no profile. Measured on macOS 27.2: every way a
    file there can be changed is refused, what is beside the folder is written as under no
    sandbox, and no route's report changed under any profile. A program that serve has launchd
    start runs under no profile either, and nothing here keeps it out of the folder.
  * What the harness runs and believes is kept out of serve's reach the same way
    (claude-config#5267). The receipt folder is serve's and the drive helper's to write in: the
    worktree is under it and a helper keeps its files there. So every profile, the beat program
    (whose printed pid the harness writes to the ledger) and the monitor's word of what a drive
    call runs under are kept in a folder of the run's own inside the ledger's (run_folder), and
    `drive` takes its sandbox and its ledger from that word and never from the receipt
    (drive_wrap). A receipt that names a sandbox the run's own folder does not is refused, not
    believed. The harness itself writes by name in the receipt folder, where serve can leave a
    symlink under any of those names and chooses much of what a rewritten receipt holds. So
    every file kept in the run's own folder is closed to writes once written (write_kept, and
    the beat program once signed), and the receipt is never written through a symlink
    (run_session.update_receipt). Measured on macOS 27.2 under each profile: every way to change
    a file there, to put another in its place or to move a folder above it is refused, and a
    whole run in which serve replaces the program and profile beside the receipt, leaves such a
    symlink where the receipt is written and has its drive helper rewrite the receipt still
    makes its test connections by its own program and runs its drive calls under the profile
    of drive calls. A monitor that could not start leaves no word. On a machine that has the
    reporting sandbox that run serves nothing (run_session.supervise, claude-config#5352): under
    no profile the app could write the ledger. Only where there is no such sandbox, and so no
    run that measures, does serve run under no profile, and the run is `unmeasured` already.
  * What a `stop` removes, signals and runs is kept out of serve's reach too
    (claude-config#5352): the run's record, its copy of areas.json, its log of drive calls and
    its locks are in a second folder of the run's own (kept_folder), found from the receipt
    folder alone and never through a variable of whoever asks. Every profile refuses writes and
    reads there (kept_rule): a lock is taken through a file opened only to read. What the
    harness leaves in the receipt folder is for a reader, and is opened through the folder
    opened as a folder (receipt_folder). No profile lets a receipt folder's name, or a
    worktree's, be taken away and a symlink left in its place (receipts_rule): the harness
    writes there by name, under no profile. The project's own ready, stamp and stop commands
    run under those same rules about files (command_profile_text, claude-config#5369).
  * The kernel's own connection log is read too, by the same stream (claude-config#5236; the notes
    above KERNEL_SAYS hold what was measured). It logs the socket connects a process makes off
    this machine, whoever signed the program, but not a request NSURLSession makes, which left no
    line when measured (#5274); the monitor ties a line to the run by its pid (class Kernel). A connection in it by serve or the drive helper
    is judged like a report, in every run: an address outside the allowed hosts, or one never
    read, is `not-clean`. Only a line whose address a report for its process and port also
    named is left to that report, and no number of reports covers a line. And a run whose ONLY
    gap is reports this Mac never wrote reads `clean` where that log was whole for the run:
    every test connection in it, no line skipped by the kernel, every line read and tied to the
    run or ruled out. Where it was not whole the run is `unmeasured` as before, saying why the
    log could not stand in.
    A line is ruled out as some other program's by a process alive under no sandbox, or by what
    such a process started, where its line of parents leads to a process that was there before
    the run. One that started during the run with launchd as its parent is the exception
    (claude-config#5267): serve can have launchd start a program, which is then under no
    sandbox, so its line is neither tied to the run nor ruled out and the log stands in for
    nothing. The same holds for whatever such a program started in its turn, at any depth and
    whether or not the program is still there, and for a process under no sandbox whose line of
    parents cannot be followed back to one from before the run.
    A UDP connect to the test connections' port by a child of a drive call's harness, while a
    test connection of a drive call has not said its pid, may be that test connection or the
    drive helper's own. Read going to any address but the test connections' it is judged as the
    run's. Otherwise nobody judges it, and the run is `unmeasured` whatever was reported
    (Kernel.unjudged).
    The log stands in only where this Mac has no route for IPv6 beyond its own network that the
    log was not measured through on this macOS version (ipv6_route_measured: one kind of gateway
    route, on one macOS version). The routing table is read when the reader
    begins, after each test connection of the heartbeat and at the end (ipv6_routes_beyond), and
    such a route found at any one look, a table that could not be read or one in a shape never
    measured stops the log standing in. What the log shows of the run is judged all the same.
    No change may make a recorded run read cleaner: test_egress_replay.py replays the runs in
    egress_replay_runs.json, each recorded with the verdict it read.
    Whole for the run is not enough by itself (claude-config#5274). The test connections come
    one a second, so a stream that lost lines only when many came at once would show every one
    of them and no skipped line. Whether it does is measured by hand, with
    kernel_log_measure.py: it fires bursts of connections of the reader's own kind while the Mac
    is loaded, in the Mac's one load window, and counts the ones whose line reached the stream.
    Each result is a record in kernel-log-readings.json beside the skill, read here through
    kernel_readings.py, and matched by macOS version alone: one reading covers every Mac on
    that macOS version, whichever Mac took it, and a new macOS version needs a fresh reading
    before the log stands in there. The log stands in only on a macOS version with a reading
    that lost no line and none that lost one or whose stream said it lost messages. A reading
    that says it lost none is believed only when its own counts say so: every connection
    planned fired and logged in time, nothing skipped, and the load running before and after.
    No reading of this exact version, a reading that measured nothing, readings that cannot be
    read and a reading that came back as nothing all stand in for nothing: the run is
    `unmeasured` and its reason names the command to run.
    A beat program that failed, a drive call left open, a ledger or a reader that failed are
    never made up for by it. What that log cannot show: anything that is not a TCP connect or a
    UDP connect by a socket. That is a UDP datagram sent with no connect (sendto) above all, and
    a request made through NSURLSession to a host off this machine, which the same command
    measures: on macOS 27.2 an nscurl request to 192.0.2.1 left no line, and no socket for lsof
    to read while it was being tried, where a plain connect to the same address left a line and
    the same request to this Mac's own address left one. One of those whose sandbox report was
    withheld is seen by nobody, and the run can read `clean` beside it. Where the log stood in,
    the reason says what the reading found of NSURLSession, and nothing in a run tells the
    monitor whether serve made such a request.
  What the sandbox's reports alone do not catch, stated (the kernel's log shows a TCP connection
  or a connected UDP socket among these wherever its line was read and tied to the run, and
  nothing else among them): a window whose withheld reports all fall on connections by
  serve or the drive helper and none on any test connection, which needs them to arrive between
  two test connections (a second apart, or closer beside serve's start and a drive call). A report
  withheld from a program that is no verification run's, or from a run whose monitor predates the
  ledger or keeps its ledger elsewhere, is seen by nobody. And on a Mac that withholds, a run can
  still read clean when it starts and ends in the part of a window after its withheld reports are
  spent (a second run within the minute did, 6 of 6); every test connection was reported in that
  case, one a second for the whole run.

Options measured and rejected: `nettop` and `lsof -i` sampling miss a connection that opens and
closes between samples (nettop, one second apart, missed a whole TCP connection to 1.0.0.1:80 by
a child process), and a pid list misses a child in another process group; a proxy given through
HTTP(S)_PROXY is ignored by Node's fetch (node 22 reached 1.1.1.1 directly with both set to a dead
port) and by any raw socket; a sandbox profile cannot name a host other than `*` or `localhost`,
so it cannot enforce an allow list itself; and packet capture needs root (/dev/bpf* is root only).

A second method is in this file (claude-config#3576 phase 2, #5393): RefusingMonitor, which
measures nothing and has the sandbox refuse every connection off this machine, proved by a canary
at each end of the run. Everything above is the method that measures, and none of it is changed by
the second. Which method a run uses is the project's choice, egress.method in its areas.json
(`measure` unless it says `refuse`), and is chosen in one place, run_session.egress_monitor. Every
egress field names the method it was written under (`method`).

Env, for tests: VERIFICATION_EGRESS_SANDBOX (default /usr/bin/sandbox-exec) and
VERIFICATION_EGRESS_LOG (default /usr/bin/log), the two tools a monitor cannot start without, and
VERIFICATION_EGRESS_CODESIGN (default /usr/bin/codesign), which signs the beat program. And
VERIFICATION_EGRESS_LEDGER (default ~/.claude-verification/egress-ledger), the ledger's folder: a
test whose monitor makes no real connection sets it, so that no real run reads its lines. It is
also the folder every profile refuses writes to, so serve and a drive call can write nothing in
a receipt folder or a project put inside it.
"""

import collections
import ctypes
import ctypes.util
import datetime
import errno
import fcntl
import ipaddress
import json
import os
import re
import select
import shutil
import signal
import socket
import stat
import struct
import subprocess
import sys
import threading
import time

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
import kernel_readings  # noqa: E402
import os_clock  # noqa: E402
import verification as v  # noqa: E402

SANDBOX_EXEC = "/usr/bin/sandbox-exec"
LOG = "/usr/bin/log"
LSOF = "/usr/sbin/lsof"
OPEN_SOCKETS_MAX_S = 10  # the one listing of every open connection, taken when setup has ended
MONITOR = "sandbox-exec reports read with log stream, named with lsof"
MEASURE = v.EGRESS_MEASURE  # this method's name in a receipt's egress field
CANARY_RETRY_S = 1.0  # how long one canary is waited for before another is fired: never a fixed wait
STREAM_STOP_S = 10
CANARY_RUN_MAX_S = 30  # one canary process, which a loaded Mac can take seconds to start
BASH = "/bin/bash"  # signed by Apple: the attach canary runs it as it is, the beat program is a copy signed ad hoc
CODESIGN = "/usr/bin/codesign"
CODESIGN_MAX_S = 30
ATTACH_RETRY_S = 0.25  # how long one attach canary is waited for before another is fired
ATTACH_PORT = 9  # the port of a drive call's test connection, the attach canary's connect
ATTACH_ADDRESS = "198.51.100.1"  # and where it goes: TEST-NET-2, reserved
ATTACH = "{ :; } 3<>/dev/udp/%s/%d" % (ATTACH_ADDRESS, ATTACH_PORT)  # bash connects a UDP socket, which sends nothing, and closes it
BEAT_EVERY_S = 1.0  # the heartbeat: one test connection about this often for the whole run
BEAT_RUN_MAX_S = 10  # how long the beat program may take to answer for one test connection
BEAT_STOP_S = 5  # how long the beat program may take to end once its input is closed
BEAT_EXIT_S = 1.0  # how long a beat program whose pipe has closed is waited for, to say how it ended
SETTLE_S = 5.0  # how long a report still outstanding at the end of a run is waited for
BEAT_PORT = 20000  # test connection n goes to port BEAT_PORT + n, so every report names its connection
BEAT_PORTS = 40000  # and the ports go round again after this many
UNREPORTED_KEPT = 20  # how many unreported test connections a receipt lists; its counts are always whole
# The beat program's whole job: told a port on its input, connect a UDP socket to it (no packet is
# sent), close it, and answer with the port and whether the connect worked. It ends when its
# input closes, so a supervisor that is killed leaves no beat program behind.
BEAT_LOOP = 'while read -r n; do { :; } 3<>"/dev/udp/198.51.100.1/$n"; echo "$n $?"; done'
NETSTAT_MAX_S = 5  # how long one reading of this Mac's IPv6 routing table may take
# How long a stopped heartbeat is waited for: one turn of it is a test connection and then a
# reading of the IPv6 routes, and the stop can come at the start of one.
BEAT_JOIN_S = BEAT_RUN_MAX_S + NETSTAT_MAX_S + 1
BEAT_FINISH_S = BEAT_JOIN_S + BEAT_RUN_MAX_S + 2 * SETTLE_S + BEAT_STOP_S  # SETTLE_S twice: its own reports, then the ledger's
# The attach canary by a program that says its pid first. bash runs both words itself, so the pid is the
# one that connects. The kernel's connection log knows a connection by its pid alone, and a
# program this short has often ended before anything could look it up.
ATTACH_SAYING_PID = "echo $$; " + ATTACH
PID_SAID = "-pid"  # what the key of the ledger line carrying such a pid adds to the connection's own key
# The report stream runs under this watcher (claude-config#5237). `log stream` never ends by
# itself, and nothing tells it that its supervisor is gone: at most a write into a pipe nobody
# reads ends it, whenever it next has a line to write, and that is not relied on. Left alone it
# could run until something signals it. The watcher leads the stream's group and
# holds the stream as its child, uncollected until it has ended, so the stream's pid is the
# watcher's to signal. Its input is a pipe whose write end the supervisor alone holds: when the
# supervisor is gone, however it went, the pipe ends and the watcher ends the stream, SIGTERM and
# then SIGKILL after argv[1] seconds. A signal to the group reaches both: the watcher only waits for
# the stream and then ends the way the stream did, so the exit the monitor reads is the stream's.
# One thread and one kqueue, so nothing collects the stream between a check and a signal.
STREAM_WATCHER = r'''
import os, select, signal, subprocess, sys, time
stop_s = float(sys.argv[1])
signal.signal(signal.SIGTERM, lambda *a: None)  # a handler, not SIG_IGN: the stream is born with the default
try:
    # Kept for the watcher's life: a Popen that is dropped can be cleaned up by collecting the
    # stream, and the wait below would then find nothing to collect.
    stream = subprocess.Popen(sys.argv[2:], stdin=subprocess.DEVNULL)
    pid = stream.pid
except OSError as e:
    print("the report stream %s could not start: %s" % (sys.argv[2], e), flush=True)
    os._exit(127)
quiet = os.open(os.devnull, os.O_WRONLY)
os.dup2(quiet, 1)  # the stream alone holds the monitor's pipe now, so it ends when the stream does
os.dup2(quiet, 2)
kq = select.kqueue()
# The kernel's word that the stream exited wakes the loop at once, and the loop also looks for
# itself this often: a watch registered while the stream is exiting can be accepted and never
# fire, which streams that exit at once were measured to hit, and one can be refused outright.
poll = 0.5
try:
    kq.control([select.kevent(pid, select.KQ_FILTER_PROC, select.KQ_EV_ADD, select.KQ_NOTE_EXIT)], 0)
except OSError:
    pass  # refused, or "no such process" for a stream already exiting: the poll finds its exit
kq.control([select.kevent(0, select.KQ_FILTER_READ, select.KQ_EV_ADD)], 0)
kill_at = None  # when the stream gets SIGKILL: none until the supervisor is gone
while True:
    got, status = os.waitpid(pid, os.WNOHANG)
    if got:
        break
    if kill_at is not None and time.monotonic() >= kill_at:
        os.kill(pid, signal.SIGKILL)  # still uncollected, so the pid is the stream's
        kill_at = None
    waits = [w for w in (poll, None if kill_at is None else max(0, kill_at - time.monotonic())) if w is not None]
    for ev in kq.control(None, 4, min(waits) if waits else None):
        if ev.filter == select.KQ_FILTER_READ and not os.read(0, 512):  # the pipe ended: the supervisor is gone
            kq.control([select.kevent(0, select.KQ_FILTER_READ, select.KQ_EV_DELETE)], 0)
            os.kill(pid, signal.SIGTERM)
            kill_at = time.monotonic() + stop_s
code = os.waitstatus_to_exitcode(status)
if code < 0:
    try:
        signal.signal(-code, signal.SIG_DFL)
    except (OSError, ValueError):
        pass
    os.kill(os.getpid(), -code)
os._exit(code if code >= 0 else 128 - code)
'''


def finish_budget_s(egress_s):
    """The longest Monitor.finish can take: the heartbeat's last test connection and one more, canaries
    until egress_s, the last round started just before it and each of its processes running its whole
    limit, the wait for reports still outstanding (its own, then the ledger's), the wait for the last
    test connection's line in the kernel's connection log and the kernel's settings read again, then
    stopping the beat program and the stream and joining its reader (which may be in the middle of
    one lsof). Whoever waits for a supervisor's stop adds this (the #1571 review)."""
    return egress_s + len(CANARY_PARTS) * CANARY_RUN_MAX_S + 3 * STREAM_STOP_S + BEAT_FINISH_S + KERNEL_FINISH_S
# The one refusal (claude-config#3319). The helper browser is known by the file name of its
# executable, which is all a sandbox profile can know a process by here, and the port is the one its
# reachability probe uses.
HELPER_BROWSER = "chrome-headless-shell"
REFUSED_PORT = 443
HELPER_BROWSER_PATH = "/%s$" % HELPER_BROWSER  # a regular expression over the executable's resolved path
ANY_PATH = "^/"  # the refusal canary's own rule: whatever program the canary runs as
REFUSED = "-refused"  # what a refusal's message carries after the tag of the profile that refused it
SETUP = "-setup"  # what the tag of setup's profile adds to the run's
# How long setup's end waits for the report of a test connection made after setup had gone. The
# kernel folds a burst of reports into one line that it stamps later than the connections, and a
# line stamped after the moment taken for setup's end is judged as the app's. Without the wait
# the last line of a burst was stamped 0.5 to 11 ms before that moment (macOS 27.2, five runs).
SETUP_SETTLE_S = 2.0
# One canary process: a UDP connect to the port it is given, which sends no packet, saying whether
# the kernel let it happen.
CANARY = ("import os, socket, sys\n"
          "s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)\n"
          "try:\n"
          "    s.connect(('198.51.100.1', int(sys.argv[1])))\n"
          "    print('passed')\n"
          "except PermissionError:\n"
          "    print('refused')\n"
          "s.close()\n"
          "print(os.getpid())\n")
# "Sandbox: node(123) allow network-outbound remote:*:443\n<tag>" for a connection that was let
# through and reported, "Sandbox: node(123) deny(1) network-outbound remote:*:443\n<tag>-refused" for
# one that was refused (both measured on macOS 26.6), or either line prefixed with
# "N duplicate reports for " when the kernel collapsed repeats of it.
REPORT = re.compile(r"^(?:(\d+) duplicate reports? for )?Sandbox: (.*)\((\d+)\) (allow|deny\(\d+\)) network-outbound"
                    r" remote:\S*?:(\d+)\n(\S+)\s*\Z", re.S)


class Unavailable(Exception):
    """The monitor cannot measure this run; the message is the receipt's reason."""


# A connection to this machine is let through with no report. A later rule wins in a profile, so
# this goes after the rule that reports.
THIS_MACHINE = '(allow network-outbound (remote ip "localhost:*"))\n'


def ledger_folder():
    """The folder of this Mac's ledger of test connections (see ledger_path)."""
    return os.environ.get("VERIFICATION_EGRESS_LEDGER") or LEDGER_DIR


LINKS_MAX = 40  # symlinks followed on the way to one folder before the way is called a loop


def walked_to(path):
    """Every name the kernel passes on its way to `path`, each as the kernel resolves it and the
    root left out: the folders above it, each symlink on the way, and the names each symlink's
    target is reached by. Raises OSError for symlinks that never end."""
    names = []

    def walk(parts, at, links):
        for part in parts:
            if part in ("", "."):
                continue
            if part == "..":
                at = os.path.dirname(at)
                continue
            at = os.path.join(at, part)
            if at not in names:
                names.append(at)
            if os.path.islink(at):
                if links >= LINKS_MAX:
                    raise OSError(errno.ELOOP, "too many symlinks on the way to the ledger's folder", path)
                target = os.readlink(at)
                at = walk(target.split("/"), "/" if target.startswith("/") else os.path.dirname(at), links + 1)
        return at
    walk(os.path.abspath(path).split("/"), "/", 0)
    return names


def ledger_rule(folder=None):
    """Refuse every write under the ledger's folder, and to each name on the way to it, by whatever
    runs under the profile. A line in the ledger excuses a connection (claude-config#5267), and
    the monitor and the drive harness, which write it, run under no profile.

    A sandbox matches a path as the kernel resolved it, so the folder is named by its real path.
    That rule alone leaves the folder above it free to be renamed away and a symlink put in its
    place, through which a run's file is written all the same (measured, macOS 27.2). So each
    name on the way is refused too, as a name and no more: it cannot be renamed, removed or
    replaced, and a file or a folder made under it is made as under no sandbox (measured)."""
    return closed_rule(folder or ledger_folder())


def quoted(text):
    """`text` as it is written between the quotes of a string in a profile."""
    return text.replace("\\", "\\\\").replace('"', '\\"')


def closed_rule(folder, reads=False):
    """The lines that refuse every write under `folder` and to each name on the way to it (see
    ledger_rule), and with `reads` every read under it too."""
    folder = os.path.abspath(folder)
    real = os.path.realpath(folder)
    return ('(deny file-write* (subpath "%s"))\n' % quoted(real)
            + ('(deny file-read* (subpath "%s"))\n' % quoted(real) if reads else "")
            + "".join('(deny file-write* (literal "%s"))\n' % quoted(name) for name in walked_to(folder) if name != real))


def kept_rule(folder=None):
    """Refuse every write and every READ under the folder of what runs keep for themselves
    (kept_root), and every write to each name on the way to it (claude-config#5352). What a `stop`
    removes, signals and runs is read from there, so nothing under a profile may write it. The
    locks a supervisor holds are there too, and a lock is taken through a file opened to read:
    measured on macOS 27.2, a program under a profile that refuses only writes to a folder still
    takes an exclusive lock on a file in it and holds a `stop` at that lock, and one refused the
    read cannot open the file at all."""
    return closed_rule(folder or kept_root(), reads=True)


WORKTREE = "worktree"  # what a run's worktree is called, in its receipt folder
MATCHED = "\\.^$*+?()[]{}|"  # what a profile's regular expression gives a meaning of its own


def receipts_rule(home=None):
    """Refuse every write to the NAME of a receipt folder, of the folder they are all in and each
    name on the way to it, and of a run's worktree: none can be renamed, removed, replaced or made.
    What is inside a receipt folder and inside a worktree is written as under no sandbox, as the
    names on the way to the ledger's folder are (ledger_rule; measured, macOS 27.2).

    The harness writes in a receipt folder by name, under no profile. A served app that could take
    its receipt folder away and leave a symlink to what another run keeps would have those writes
    made there for it (claude-config#5352), and one that could do the same to a worktree would
    have a `stop` remove what the symlink names. The names are refused for every run's folder and
    not this run's alone: a write through one run's folder lands in another's."""
    folder = os.path.abspath(v.receipts_root(home))
    inside = "^" + "".join("\\" + c if c in MATCHED else c for c in os.path.realpath(folder)) + "/[^/]+"
    return ("".join('(deny file-write* (literal "%s"))\n' % quoted(name) for name in walked_to(folder))
            + "".join('(deny file-write* (regex "%s"))\n' % quoted(inside + end) for end in ("$", "/" + WORKTREE + "$")))


def closed_text(ledger=None, home=None):
    """The rules every profile carries about files: no write to the ledger's folder (`ledger`, or
    the one the environment names), no write or read where runs keep what is their own
    (kept_rule), and no write to the name of a receipt folder (receipts_rule), under `home` or the
    VERIFICATION_HOME the environment names. A name on the way to more than one of them is
    refused once."""
    closed = []
    for line in (ledger_rule(ledger) + kept_rule(kept_root(home)) + receipts_rule(home)).splitlines(True):
        if line not in closed:
            closed.append(line)
    return "".join(closed)


def profile_text(tag, ledger=None):
    """Serve's profile: every connection allowed, each one off this machine reported, and the rules
    about files every profile carries (closed_text). Those go before every rule about connections,
    whose order decides what a compiled profile reports (refusal_rule)."""
    return (command_profile_text(ledger)
            + "(allow network-outbound (remote ip \"*:*\") (with report) (with message \"%s\"))\n" % tag
            + THIS_MACHINE)


def command_profile_text(ledger=None, home=None):
    """The profile of a project's own ready, stamp and stop commands: the rules about files every
    profile carries and nothing about connections, which are neither refused nor reported. The
    commands come from the commit under test and run what serve can edit, so they are as shut out
    of the ledger's folder and of what runs keep as serve is (claude-config#5369)."""
    return "(version 1)\n(allow default)\n" + closed_text(ledger, home)


def refusal_rule(path_regex, tag):
    """Refuse a UDP connect to REFUSED_PORT off this machine by a process whose executable path
    matches, reported under `tag` + REFUSED, and leave the same port on loopback alone. A later rule
    wins in a profile, so these two lines go after profile_text's.

    The second line does more than its words say, measured on macOS 26.6.2 (2026-11-24): with the
    deny as the profile's LAST rule, a program the deny does not name has its UDP connect to this
    port let through with NO report, where every other route is still reported. With the second
    line after it, every route by every other program is reported as under profile_text alone. So
    what a compiled profile reports cannot be read off its text. The whole table of routes is
    pinned by DriveTests in test_run_session_egress_drive.py, and every run proves the one that broke with a
    canary under this exact shape (CANARY_PARTS)."""
    who = '(process-path-regex "%s")' % path_regex
    return ('(deny network-outbound (require-all %s (remote udp "*:%d")) (with message "%s%s"))\n'
            '(allow network-outbound (require-all %s (remote udp "localhost:%d")))\n'
            % (who, REFUSED_PORT, tag, REFUSED, who, REFUSED_PORT))


def drive_profile_text(tag, ledger=None):
    """The profile of drive calls: serve's, the one refusal, for the helper browser alone, and then
    serve's own line for this machine said again as the LAST rule.

    A later rule wins, and the last line is there for what the kernel does without it. With the
    refusal's two lines last, macOS 27.2 reports every connection a drive call makes to this
    machine, TCP and UDP, by the helper browser and by any other program, so a helper that opens a
    page served here never reads clean (claude-config#3700); macOS 26.6.2 reports none of them.
    With the line last this machine is left alone as under serve's profile, the refusal still
    refuses, and every other route off this machine is still reported. EgressTests in
    test_run_session_egress_drive.py pins both halves against a real sandbox."""
    return refusing_profile_text(HELPER_BROWSER_PATH, tag, ledger)


def canary_profile_text(tag, ledger=None):
    """The refusal canary's profile: the profile of drive calls rule for rule, its last line included,
    with the refusal aimed at the canary itself. What a compiled profile does cannot be read off its
    text, so the canary that proves a refusal reaches the record is refused under the same rules in
    the same order as a drive call."""
    return refusing_profile_text(ANY_PATH, tag, ledger)


def refusing_profile_text(path_regex, tag, ledger=None):
    """Serve's profile, the refusal for the processes `path_regex` names, then this machine again."""
    return profile_text(tag, ledger) + refusal_rule(path_regex, tag) + THIS_MACHINE


def refuse_all_profile_text(tag, ledger=None):
    """The one profile of the method that refuses (RefusingMonitor): every connection to an address
    that is not this machine's is refused, whatever the program, the protocol and the port, and
    the refusal is logged under `tag` + REFUSED. A later rule wins, so the line for this machine
    goes last. Nothing asks for a report, and a socket that is no internet socket, a local one
    included, is left alone. With the rules about files every profile carries (closed_text).

    Measured on macOS 27.2 for a Homebrew python, Apple's python and an ad hoc signed
    copy of bash: UDP connects, TCP connects and unconnected sends over IPv4 and IPv6 each failed
    at once with a permission error, and loopback over both, a local socket and a lookup of
    `localhost` worked. What a compiled profile does cannot be read off its text (refusal_rule),
    so every run proves this one with a canary under the very file serve runs under."""
    return (command_profile_text(ledger)
            + '(deny network-outbound (remote ip "*:*") (with message "%s%s"))\n' % (tag, REFUSED)
            + THIS_MACHINE)


# One round of canaries is three processes, each under a profile of its own shape and tag:
# (name, the profile, what its tag adds to the round's, the port, what the kernel must do, what the
# report stream must then show, in the words of a reason).
#   serve    serve's profile reports a connection off this machine.
#   drive    the profile of drive calls, the exact text a drive call runs under but for the tag,
#            neither refuses nor hides a UDP connect to the refused port by a program that is not
#            the helper browser (the canary is Python): it is let through AND reported.
#   refusal  the profile of drive calls with its refusal aimed at the canary itself, every other
#            rule and the order of the rules the same, refuses, and the refusal reaches the report
#            stream, so what a drive call's profile refuses can reach the record.
CANARY_PARTS = (
    ("serve", profile_text, "", 9, "passed", "its report under serve's profile"),
    ("drive", drive_profile_text, "-drive", REFUSED_PORT, "passed", "its report under the profile of drive calls"),
    ("refusal", canary_profile_text, "-self", REFUSED_PORT, "refused",
     "the record of the connection the sandbox refused it"),
)
# Each part's canary connections that were never seen, in the words of a reason (withheld).
CANARY_UNSEEN = {"serve": "under serve's profile", "drive": "under the profile of drive calls",
                 "refusal": "that the sandbox refused"}


def beat_program_path(folder):
    """The run's beat program, in the run's own folder (run_folder)."""
    return os.path.join(folder, "egress-beat")


def exit_words(status):
    """A process's exit status in words: `exit 3`, or `killed by signal 9`."""
    return "exit %d" % status if status >= 0 else "killed by signal %d" % -status


def remove_beat_program(folder):
    """Remove a run's beat program from the run's own folder (run_folder). Returns why it could not,
    or None when it is gone (or was never made). Also called for a run whose supervisor was killed
    (run_session.py)."""
    try:
        os.unlink(beat_program_path(folder))
    except FileNotFoundError:
        return None
    except OSError as e:
        return "the beat program %s could not be removed: %s" % (beat_program_path(folder), e)
    return None


# -- this Mac's ledger of test connections (claude-config#3576) ------------------------------------
#
# The kernel's limit on reports is one for the whole Mac, and a drive call is made by a process the
# monitor never meets. So every test connection is written here when it is made and again when its
# report arrives, one file a run and one line an event, and a monitor reads the lines of its own
# drive calls and of every other run before it may read clean.
LEDGER_DIR = os.path.join(os.path.expanduser("~"), ".claude-verification", "egress-ledger")
LEDGER_KEPT_S = 24 * 3600  # how long a run's file is kept after its last line
LEDGER_POLL_S = 0.05  # how often the ledger is read again while a report in it is still awaited
LEDGER_SLACK_S = 2.0  # how far a file's modification time is trusted against the clock
DRIVES = "drives.jsonl"  # run_session's log beside the receipt: one line for every drive call that ended


def ledger_path(receipt_id):
    """Where a run's test connections are recorded for every run on this Mac to read. One folder a
    Mac whatever VERIFICATION_HOME says, because the limit they draw on is the kernel's.
    VERIFICATION_EGRESS_LEDGER moves it, for a test whose monitor makes no real connection."""
    return os.path.join(ledger_folder(), receipt_id + ".jsonl")


def ledger_files(folder):
    """Every run's file in the ledger's folder, as (receipt id, path). Nothing else there is ever read
    or removed. Raises OSError when the folder cannot be listed."""
    ids = sorted(n[:-len(".jsonl")] for n in os.listdir(folder) if n.endswith(".jsonl"))
    return [(rid, os.path.join(folder, rid + ".jsonl")) for rid in ids if v.RECEIPT_ID_RE.match(rid)]


# -- a run's own folder (claude-config#5267) -------------------------------------------------------
#
# The receipt folder is serve's and the drive helper's to write in: the worktree is under it, and a
# helper keeps its own files beside the receipt. So nothing the harness runs, hands the sandbox or
# believes about a drive call is kept there. It is kept in a folder of the run's own inside the
# ledger's, where every profile refuses every write (ledger_rule).
RUN_FOLDER = ".run"  # what a run's own folder is called, after its receipt id
DRIVE_WRAP = "drive.json"  # in it: what the run's drive calls run under, once its monitor is live


def run_folder(receipt_id, ledger=None):
    """A run's own folder: every profile the harness hands the sandbox, the beat program, and the
    monitor's word of what a drive call runs under (drive_wrap). `ledger` is the run's file in the
    ledger's folder, for a caller that holds it. Raises ValueError for anything but a receipt id:
    files are run and removed by this name, so it must never lead out of the ledger's folder."""
    if not isinstance(receipt_id, str) or not v.RECEIPT_ID_RE.match(receipt_id):
        raise ValueError("%r is not a receipt id, so it names no run's own folder" % (receipt_id,))
    return os.path.join(os.path.dirname(ledger) if ledger else ledger_folder(), receipt_id + RUN_FOLDER)


def write_kept(path, text):
    """Write a file of a run's own folder: whole, in place of any file of that name, and closed to
    every later write. Serve cannot write there, but the harness can, and the harness writes by
    name in the receipt folder, where serve can leave a symlink to this file and chooses much of
    what is written. A write through such a symlink must fail, whichever write it is."""
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o400)
    with os.fdopen(fd, "w", errors="replace") as f:
        f.write(text)


def run_folders(folder):
    """Every run's own folder in the ledger's folder, as (receipt id, path). Raises OSError when the
    folder cannot be listed."""
    ids = sorted(n[:-len(RUN_FOLDER)] for n in os.listdir(folder) if n.endswith(RUN_FOLDER))
    return [(rid, os.path.join(folder, rid + RUN_FOLDER)) for rid in ids if v.RECEIPT_ID_RE.match(rid)]


# -- what a run keeps for itself, and what it leaves for a reader (claude-config#5352) -------------
#
# Everything the harness reads back to decide something is kept in a folder of the run's own under
# VERIFICATION_HOME, beside the folder of receipts and never in it: the run's record, its copy of
# areas.json, its log of drive calls, its locks, and what a supervisor says of its stop. Every
# profile refuses every write and every read there (kept_rule). It is found from the receipt
# folder's own place, the root `stop` finds the run by, and never through the ledger's folder,
# which a variable in the caller's environment moves.
#
# What the harness leaves in the receipt folder is for a reader: serve and the drive helper write
# there as under no sandbox, so none of it is read back to decide anything. Each such file is
# named here and opened by the functions below, through the folder opened as a folder and never by
# a path. A test holds every use of it to a write, to a tail quoted in a message, or to the one
# comparison that refuses a rewritten receipt by name.
KEPT = "kept"
SHOWN_GUIDES = "guides"
SHOWN = ("receipt.json", "drives.jsonl", SHOWN_GUIDES, "serve.log", "setup.log", "supervisor.log", "egress.jsonl",
         "egress-beat.err")
# The run's record, the record as it stood one write before, and the lock the record is written
# under, by their names in what the run keeps. The first is also the name of the copy left beside
# the run.
RECEIPT, RECEIPT_WAS, RECEIPT_LOCK = "receipt.json", "receipt.was.json", "receipt.lock"
BESIDE_MAX = 1 << 20  # more than this beside the run is not a receipt the harness wrote


def kept_root(home=None):
    """The folder of what every run under this VERIFICATION_HOME keeps for itself."""
    return os.path.join(home or v.verification_home(), KEPT)


def home_of(rdir):
    """The VERIFICATION_HOME the receipt folder `rdir` is under, from the folder's own place."""
    return os.path.dirname(os.path.dirname(os.path.normpath(rdir)))


def kept_folder(rdir):
    """What the run in receipt folder `rdir` keeps for itself: a folder named as the receipt folder
    is, under the same VERIFICATION_HOME."""
    return os.path.join(kept_root(home_of(rdir)), os.path.basename(os.path.normpath(rdir)))


def shown(rdir, name):
    """The path of something the harness leaves in the receipt folder for a reader, for a message:
    nothing is opened by it (in_shown). Raises ValueError for a name that is not one of them."""
    if name not in SHOWN:
        raise ValueError("%r is not something the harness leaves in a receipt folder" % (name,))
    return os.path.join(rdir, name)


def receipt_folder(rdir):
    """The receipt folder itself, open, as a descriptor every file in it is then reached from.
    Raises OSError when what stands at `rdir` is anything but a folder, a symlink to one included:
    whatever the harness writes by name in a folder taken away and replaced by a symlink is
    written where the symlink leads (claude-config#5352). The profiles refuse that swap to all
    they are handed to (receipts_rule); this refuses to go by one that was made all the same."""
    try:
        return os.open(rdir, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError as e:
        raise OSError(e.errno, "the receipt folder is not a folder (%s)" % e.strerror, rdir)


def a_file(fd, name):
    """The descriptor `fd`, when what it opened is a file. Closes it and raises OSError when not."""
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise OSError(errno.EINVAL, "what is under this name is not a file", name)
    except BaseException:
        os.close(fd)
        raise
    return fd


def alone(rdir, name, flags, mode=0o600):
    """Open the file of that name in the receipt folder and return the descriptor. Serve can leave
    a symlink or a pipe under the name, so it is opened as neither and never waited on: raises
    OSError for anything there but a file."""
    folder = receipt_folder(rdir)
    try:
        fd = os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK, mode, dir_fd=folder)
    finally:
        os.close(folder)
    return a_file(fd, name)


def in_shown(rdir, name, flags, mode=0o600):
    """Open something the harness leaves in the receipt folder, as a file alone (alone), and return
    the descriptor."""
    shown(rdir, name)
    return alone(rdir, name, flags, mode)


# The most of a picture read_left reads. The served app writes the receipt folder, so it decides
# how large a picture there is. The largest screenshot this Mac's kept runs held, measured on
# 2026-12-20, was 972665 bytes (a 1440 by 900 sign-in page), and the densest held 0.76 bytes a
# pixel. The headroom, about seventeen times that, is chosen, not measured: at that density it
# holds a full page shot 1440 wide and about three times as tall as the tallest kept (5051 px).
PICTURE_MAX = 16 << 20


def read_left(rdir, name):
    if os.path.basename(name) != name or name in ("", ".", ".."):
        raise ValueError("%r is a path, not the name of a file in a receipt folder" % (name,))
    with os.fdopen(alone(rdir, name, os.O_RDONLY), "rb") as f:
        return v.read_capped(f, name, PICTURE_MAX)


def in_kept(rdir, name, flags, mode=0o600):
    """Open the file of that name in what the run keeps for itself and return the descriptor: as a
    file alone, never through a symlink and never waited on. Raises OSError for anything else
    under the name, FileNotFoundError when the run keeps no folder or no such file, and ValueError
    for a name that is a path, which could reach another run's folder."""
    if os.path.basename(name) != name or name in ("", ".", ".."):
        raise ValueError("%r is a path, not the name of a file a run keeps" % (name,))
    return a_file(os.open(os.path.join(kept_folder(rdir), name), flags | os.O_NOFOLLOW | os.O_NONBLOCK, mode), name)


def open_shown(rdir, name):
    """Open something the harness adds to in the receipt folder, to append, and return the
    descriptor (in_shown). What comes back blocks as any file does, since it is also what a child
    is handed as its output."""
    fd = in_shown(rdir, name, os.O_WRONLY | os.O_CREAT | os.O_APPEND)
    try:
        fcntl.fcntl(fd, fcntl.F_SETFL, fcntl.fcntl(fd, fcntl.F_GETFL) & ~os.O_NONBLOCK)
    except BaseException:
        os.close(fd)
        raise
    return fd


def read_shown(rdir, name, most, part=None):
    with os.fdopen(in_shown(rdir, name, os.O_RDONLY), "rb") as f:
        return v.read_capped(f, name, most, part)


def beside(rdir):
    try:
        raw = read_shown(rdir, RECEIPT, BESIDE_MAX)
    except FileNotFoundError:
        return None
    except OSError as e:
        raise ValueError("it is not a file" if e.errno == errno.EINVAL else
                         "it is larger than any receipt the harness writes (%s)" % e.strerror if e.errno == errno.EFBIG else
                         "it could not be opened as a file (%s)" % e.strerror)
    return raw.decode("utf-8", "replace")


def differs(rdir, texts):
    """How the receipt beside the run differs from the run's own record, in words, or None when it
    is that record. `texts` is the record as it stands and as it stood one write before: a
    supervisor killed between writing the record and copying it leaves the older copy beside the
    run, which nothing rewrote."""
    try:
        there = beside(rdir)
    except ValueError as e:
        return str(e)
    if there is None:
        return "it is gone"
    if there in texts:
        return None
    try:
        said, own = v.app_json(there), json.loads(texts[0])
    except ValueError:
        return "it is not JSON"
    if not isinstance(said, dict):
        return "it is not a receipt"
    fields = sorted(k for k in own if k not in said or said[k] != own[k])
    theirs = sum(1 for k in said if k not in own)
    named = []
    for key in fields:
        if named and len(", ".join(named + [key])) > v.QUOTED_VALUE_MOST:
            break
        named.append(key)
    parts = []
    if fields:
        more = len(fields) - len(named)
        parts.append("it disagrees on %s%s" % (", ".join(named), " and %d more of the record's keys" % more if more else ""))
    if theirs:
        parts.append("%s %d key%s the record does not have" % ("holds" if fields else "it holds", theirs,
                                                               "" if theirs == 1 else "s"))
    return ", and ".join(parts) or "it is written another way"


def write_shown(rdir, name, text, mode):
    """Write something the harness leaves in the receipt folder whole, and rename it into place:
    never through a symlink left under its name, nor through one left as the folder."""
    shown(rdir, name)
    folder = receipt_folder(rdir)
    try:
        tmp = name + ".tmp"
        try:
            os.unlink(tmp, dir_fd=folder)
        except FileNotFoundError:
            pass
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode, dir_fd=folder),
                       "w", errors="replace") as f:
            f.write(text)
        os.replace(tmp, name, src_dir_fd=folder, dst_dir_fd=folder)
    finally:
        os.close(folder)


def remove_shown(rdir, name):
    """Remove something the harness left in the receipt folder: the name, never what a symlink
    under it leads to. Raises OSError when it cannot, FileNotFoundError when nothing is there."""
    shown(rdir, name)
    folder = receipt_folder(rdir)
    try:
        os.unlink(name, dir_fd=folder)
    finally:
        os.close(folder)


def leave_guides(rdir, guides):
    """Make the folder of guides in the receipt folder and write each guide of `guides`, {the name it
    is left under: its text}, into it, for a reader. Raises OSError when the folder is already there
    or is not one."""
    folder = receipt_folder(rdir)
    try:
        os.mkdir(SHOWN_GUIDES, dir_fd=folder)
        inside = os.open(SHOWN_GUIDES, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=folder)
    finally:
        os.close(folder)
    try:
        for name, text in guides.items():
            with os.fdopen(os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644, dir_fd=inside),
                           "wb") as out:
                out.write(text.encode("utf-8", "strict"))
    finally:
        os.close(inside)


def kept_guide(name):
    """The name a run keeps its copy of a guide under, for the name the guide is left under in the
    receipt folder's folder of guides."""
    return "guide." + name


def kept_proposal(area):
    return "proposed." + area + ".md"


def keep_guides(rdir, guides):
    """Write each guide of `guides`, {the name the run keeps it under: its text}, into what the run
    keeps for itself.
    The checks a record is rendered with are read from these copies: the ones left in the receipt
    folder are the served app's to rewrite. Raises OSError when a copy is already there."""
    for name, text in guides.items():
        with os.fdopen(in_kept(rdir, name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o400), "wb") as out:
            out.write(text.encode("utf-8", "strict"))


QUOTED_MOST = v.QUOTED_LOG_MOST


def shown_end(rdir, name, most=QUOTED_MOST):
    return v.quoted(read_shown(rdir, name, most, "end").decode("utf-8", "replace"), most, end=True)


def shown_tail(rdir, name, limit=300):
    """The end of something left in the receipt folder as one line of words. Empty when it cannot
    be read."""
    try:
        return " ".join(shown_end(rdir, name).split())[-limit:]
    except OSError:
        return ""


def no_sandbox_here():
    """Why nothing on this machine can run under a reporting sandbox, or None when something can.
    Asked of the machine and never of a monitor: on a machine that has the sandbox, other runs
    measure and read this Mac's ledger, and a run whose own monitor failed must not serve an app
    that could then write it (run_session.supervise)."""
    if sys.platform != "darwin":
        return "this machine runs %s, and the reporting sandbox is macOS's sandbox-exec" % sys.platform
    if not os.access(SANDBOX_EXEC, os.X_OK):
        return "%s is not on this machine" % SANDBOX_EXEC
    return None


def drive_wrap(receipt_id, folder=None):
    """What a run's monitor said its drive calls run under: {"sandbox": the command and profile a
    drive call is run under, "ledger": the run's file in the ledger, "beats": whether a test
    connection is made beside each drive call (drive_beat), which a word that does not say is
    taken to ask for}. `folder` is the run's own
    folder, for a caller that holds it. None when the monitor never
    said, as one that never went live does not. Raises ValueError when what is there cannot be
    read as that: no word means no sandbox to a caller, so nothing unreadable may pass for none."""
    path = os.path.join(folder or run_folder(receipt_id), DRIVE_WRAP)
    try:
        with open(path, errors="replace") as f:
            said = v.app_json(f.read())
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as e:
        raise ValueError("%s could not be read: %s: %s" % (path, type(e).__name__, e))
    sandbox, ledger = (said.get("sandbox"), said.get("ledger")) if isinstance(said, dict) else (None, None)
    beats = said.get("beats", True) if isinstance(said, dict) else None
    if not (isinstance(sandbox, list) and len(sandbox) == 3 and all(isinstance(a, str) and a for a in sandbox)
            and isinstance(ledger, str) and ledger and isinstance(beats, bool)):
        raise ValueError("%s does not say what a drive call runs under: %s" % (path, v.quoted(said, written=True)))
    return {"sandbox": sandbox, "ledger": ledger, "beats": beats}


def ledger_write(path, key, event, why=None, now=time.time, pid=None):
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        line = {"k": key, "e": event, "t": now(), "why": why}
        if pid is not None:
            line["pid"] = pid
        os.write(fd, (json.dumps(line) + "\n").encode("ascii", "strict"))
    finally:
        os.close(fd)


def ledger_read(path):
    """A run's test connections by key: when each was fired, how it ended (`seen`, `unmade`, `failed`,
    or None while its report is outstanding) and why. A report that arrived stands whatever else
    is said of the connection. Raises OSError when the file cannot be read and ValueError when a
    line of it is not a ledger line."""
    out = {}
    with open(path, errors="replace") as f:
        for line in f:
            try:
                ev = json.loads(line)
                key, event, at = ev["k"], ev["e"], float(ev["t"])
                if not 0 < at < float("inf"):  # a time no clock gave would be waited on for ever
                    raise ValueError("the time %r in the line %r" % (ev["t"], line[:200]))
                if event == "fired":
                    out[key] = {"fired": at, "end": None, "why": None}
                elif key in out and out[key]["end"] != "seen":
                    out[key].update(end=event, why=ev.get("why"))
            except (KeyError, TypeError) as e:
                raise ValueError("%s: %s in the line %r" % (type(e).__name__, e, line[:200]))
    return out


def drive_beat(receipt_id, ledger, sandbox, call, side, run=subprocess.run):
    """One test connection beside drive call `call`, `side` being `before` or `after` it, made by the
    run's beat program under a profile tagged for this connection alone. Both are in the run's own
    folder, since the pid this program prints is written to the ledger. The drive helper runs in a
    process the monitor's heartbeat knows nothing of, so its connections could all fall between two
    beats; these two close that stretch from both ends. It is written to the ledger BEFORE it is
    made, and again as unmade or failed, with the reason, when it could not be: the monitor reads both there,
    and marks the report when it arrives. Returns why it could not be made or recorded, or None."""
    key = "drive-%s-%s" % (call, side)
    folder = run_folder(receipt_id, ledger)
    profile = os.path.join(folder, "egress-%s.sb" % key)
    try:
        ledger_write(ledger, key, "fired")
    except OSError as e:
        return "%s could not be written: %s" % (ledger, e)
    # Only a program that never ran is `unmade`. One that ran and exited badly, or was cut off, may
    # have connected, and every other run on the Mac must count it unless its report arrives.
    why, ended, program, said = None, "failed", beat_program_path(folder), []
    try:
        if not os.access(program, os.X_OK):
            raise FileNotFoundError("the run's beat program %s is not there to run" % program)
        write_kept(profile, profile_text("vg-egress-%s-%s" % (receipt_id, key), os.path.dirname(ledger)))
        r = run([sandbox, "-f", profile, program, "-c", ATTACH_SAYING_PID], capture_output=True, text=True,
                timeout=BEAT_RUN_MAX_S, errors="replace")
        if r.returncode != 0:
            why = "exit %d: %s" % (r.returncode, (r.stderr or r.stdout).strip()[-300:])
        said = (r.stdout or "").split()
    except OSError as e:
        why, ended = "%s: %s" % (type(e).__name__, e), "unmade"
    except subprocess.TimeoutExpired as e:
        why = "%s: %s" % (type(e).__name__, e)
    if said and said[0].isdigit():
        # Which process made it, for the reader of the kernel's connection log, under a key of its
        # own that counts as no test connection. Without this line that reader cannot tell this
        # connection from one the drive helper made, and it then stands in for nothing: it says so
        # itself, so a line that could not be written here changes no verdict for the worse.
        try:
            ledger_write(ledger, key + PID_SAID, "pid", pid=int(said[0]))
        except OSError:
            pass
    try:
        os.unlink(profile)
    except OSError:
        pass  # never written, or one small file left in the run's own folder: neither changes a verdict
    if why:
        try:
            ledger_write(ledger, key, ended, why)
        except OSError as e:
            why += "; and %s could not be written: %s" % (ledger, e)
    return why


def drive_harness(ledger, call, now=time.time):
    """Say which process drive call `call` runs in, before its helper starts, for a run whose
    monitor asks for no test connection beside a drive call (drive_wrap). The line has the key
    drive_beat's first one would have, which names the calling process, and is no test connection
    to any reader of the ledger (ledger_read): what the call starts is tied to the run by it
    (Kernel._roots) and nothing waits for a report. Returns why it could not be written, or None."""
    try:
        ledger_write(ledger, "drive-%s-before" % call, "harness", now=now)
    except OSError as e:
        return "%s could not be written: %s" % (ledger, e)
    return None


def command_started(ledger, pid, now=time.time):
    try:
        ledger_write(ledger, "command-%d-%d" % (pid, time.time_ns()), COMMAND_SAID, now=now, pid=pid)
    except OSError as e:
        return "%s could not be written: %s" % (ledger, e)
    return None


def _ends(name):
    """The two ends of a socket lsof names with `->`: its local port, or None when lsof wrote none;
    the remote host as lsof wrote it, without an interface; and the remote port as lsof wrote it."""
    near, remote = name.split("->", 1)
    remote = remote.strip()
    if remote.startswith("["):
        host, _, rport = remote[1:].partition("]:")
    else:
        host, _, rport = remote.rpartition(":")
    local = near.rpartition(":")[2]
    return (int(local) if local.isdigit() else None), host.split("%", 1)[0], rport


def _sockets(lsof_output, port):
    """Every connection to `port` in `lsof -F n` output, as (its local port, or None when lsof wrote
    none; the remote host as lsof wrote it; its address, or None when the host is not written as
    an address)."""
    for line in lsof_output.splitlines():
        if not line.startswith("n") or "->" not in line:
            continue
        local, host, rport = _ends(line[1:])
        if rport != str(port):
            continue
        try:
            yield local, host, ipaddress.ip_address(host)
        except ValueError:
            yield local, host, None


def open_internet_sockets(lsof_output):
    """Every internet socket with a remote end in `lsof -F pcPnT` output: a TCP socket in any state
    but LISTEN, one still connecting or half closed included, and a UDP socket that was connected.
    Each as its process and pid, `tcp` or `udp`, and the remote address and port. An IPv4 address
    written inside an IPv6 one is given as the IPv4 address it is. Raises Unavailable for a remote
    end that is not an address and a port number, or a socket listed before any process: a
    listing that cannot be read whole is no listing."""
    found, pid, process, one = [], None, "", None
    for line in lsof_output.splitlines() + ["f"]:  # a last file line, so the last socket is closed off
        kind, rest = line[:1], line[1:]
        if kind in ("p", "f"):
            if (one is not None and one.get("protocol") in ("TCP", "UDP") and "->" in one.get("name", "")
                    and one.get("state") != "LISTEN"):
                _local, host, rport = _ends(one["name"])
                try:
                    ip = ipaddress.ip_address(host)
                except ValueError:
                    raise Unavailable("a socket in lsof's listing has a remote end that is not an address: %s"
                                      % one["name"])
                if not rport.isdigit():
                    raise Unavailable("a socket in lsof's listing has a remote port that is not a number: %s"
                                      % one["name"])
                if pid is None:
                    raise Unavailable("a socket was in lsof's listing before any process: %s" % one["name"])
                found.append({"pid": pid, "process": process, "protocol": one["protocol"].lower(),
                              "address": str(getattr(ip, "ipv4_mapped", None) or ip), "port": int(rport)})
            one = {} if kind == "f" else None
            if kind == "p":
                if not rest.isdigit():
                    raise Unavailable("lsof's listing names a process by something that is not a number: %s" % line)
                pid, process = int(rest), ""
        elif kind == "c":
            process = rest
        elif one is not None:
            if kind == "P":
                one["protocol"] = rest
            elif kind == "n":
                one["name"] = rest
            elif line.startswith("TST="):
                one["state"] = line[4:]
    return found


def open_sockets(run=subprocess.run):
    """Every open internet socket with a remote end that `lsof` can read now, whoever holds it:
    without root that is every process of this user (open_internet_sockets). Raises Unavailable
    where lsof could not be run, did not answer in time, failed, or wrote what cannot be read."""
    try:
        r = run([LSOF, "-n", "-P", "-i", "-F", "pcPnT"], capture_output=True, text=True, timeout=OPEN_SOCKETS_MAX_S,
                errors="replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Unavailable("lsof could not list the open connections: %s" % e)
    # lsof exits 1 where no process holds an internet socket, which is an answer; anything else,
    # or 1 with an error said, is a failure to read.
    if r.returncode not in (0, 1) or (r.returncode == 1 and r.stderr.strip()):
        raise Unavailable("lsof exited %d listing the open connections: %s" % (r.returncode, r.stderr.strip()[-200:]))
    return open_internet_sockets(r.stdout)


def _remotes(lsof_output, port):
    """The remote end of every connection on `port` in `lsof -F n` output, as (the host as lsof wrote
    it, its address or None when the host is not written as an address)."""
    for _local, host, ip in _sockets(lsof_output, port):
        yield host, ip


def remote_addresses(lsof_output, port):
    """The non-loopback remote addresses on `port` in `lsof -F n` output."""
    return {host if ip is None else str(ip) for host, ip in _remotes(lsof_output, port)
            if ip is None or not ip.is_loopback}


def this_machine_addresses(lsof_output, port):
    """The loopback remote addresses on `port` in `lsof -F n` output: the connections to this machine
    itself. Every remote end on the port is in this set or in remote_addresses, by the one test, and
    never in both. Only an address that IS loopback (127.0.0.0/8, ::1) is here: a LAN address, the
    unspecified address and a host that is not written as an address are all off this machine."""
    return {str(ip) for host, ip in _remotes(lsof_output, port) if ip is not None and ip.is_loopback}


def resolve(hosts):
    """Map each address an allowed host resolves to back to that host; and the hosts that did not."""
    by_ip, unresolved = {}, []
    for host in hosts:
        if host in v.EGRESS_LOCAL_HOSTS:
            continue
        try:
            by_ip[str(ipaddress.ip_address(host))] = host
            continue
        except ValueError:
            pass
        try:
            for info in socket.getaddrinfo(host, None):
                by_ip[str(ipaddress.ip_address(info[4][0].split("%", 1)[0]))] = host
        except OSError as e:
            unresolved.append("%s (%s)" % (host, e))
    return by_ip, unresolved


# -- the kernel's own connection log (claude-config#5236) ------------------------------------------
#
# The second reader. macOS's kernel writes a line of its own for every TCP connect and every UDP
# connect a process makes off this machine, whoever signed the program, and counts the lines it
# skips. The monitor's one `log stream` carries those lines beside the sandbox reports, and what
# they show stands in for sandbox reports this Mac never wrote. Everything below is what macOS
# 27.2 does; the line shapes are pinned by KernelLines in test_egress.py.
#
#   * A line names the process, its pid, both ports, the interface and a running count of the
#     lines the kernel has skipped, and no address (net.inet.ip.log.privacy). A second line when
#     the connection closes carries the bytes and packets it sent.
#   * What is NOT in the log: a connection to a loopback address; a UDP datagram sent with no
#     connect (sendto), which only a sandbox report records; a connect the sandbox refused; a TCP
#     connect the kernel turned down for want of a route. A UDP connect it turned down is there,
#     with an error and no port, and is counted as no connection.
#   * A TCP connection to one of this Mac's own addresses is there on the interface lo0, and a
#     UDP connect to one is there like any other, where the sandbox reports neither. So lo0 is
#     left out, and a line is named by the one socket that has its local port, whose remote end
#     this Mac's own address (own_address) excuses.
#   * The kernel writes at most 1,000 lines a minute for each protocol, for the whole Mac, and
#     counts the rest in every line and in net.inet.<protocol>.log.rate_exceeded_total.
#   * IPv6 was measured to addresses on the local network and, on macOS 27.2, through one kind
#     of gateway route: a TCP connect and a UDP connect to an unused address in a /64 of private
#     addresses routed through a link local gateway on en0 (flags UGc) each left a line naming
#     IPv6 and en0, in six readings of six, where a TCP connect with no route left none
#     (claude-config#5445). A Mac with any
#     other route for IPv6 beyond its own network, or that route on another macOS version, is a
#     case never measured, and the log stands in for nothing there (ipv6_route_measured).
#     The routes are read from the routing table (ipv6_routes_beyond) when the reader begins,
#     after every test connection of the heartbeat and at the end, and a route seen at any of
#     those looks counts for the whole run. One for a single prefix is found like a default
#     route: a connect to one address kept for documentation finds only a route that covers it.
#   * `log stream` shows these lines to a predicate on the message and none to one on the
#     subsystem, so the stream asks by how a message begins.
#   * Whether the stream loses lines when many come at once, and whether a request made through
#     NSURLSession leaves a line, are measured by hand for each macOS version, by
#     kernel_log_measure.py (claude-config#5274). Kernel.gap reads the result through
#     kernel_readings.py, which matches a reading by macOS version alone: it covers every Mac on
#     that version, and a new version needs a fresh one. A request through NSURLSession to a
#     host off this machine opens no socket (lsof shows a channel in its place) and left no line.
KERNEL_SAYS = ("udp connect:", "tcp connect outgoing:", "udp_connection_summary ", "tcp_connection_summary (")
_KERNEL_ENDS = (r"\[<IPv([46])-redacted>:(\d+)<-><IPv[46]-redacted>:(\d+)\] interface: (\S*) \(skipped: (\d+)\)\n"
                r"so_gencnt: (\d+) ")
KERNEL_CONNECT = re.compile(r"^(udp|tcp) connect(?: outgoing)?: " + _KERNEL_ENDS +
                            r"(?:so_state|t_state): \S+ process: ([^\n]*):(\d+) (?:SYN in/out: \d+/\d+ )?"
                            r"bytes in/out: \d+/\d+ pkts in/out: \d+/\d+ (?:[^\n]*? )?error: (-?\d+) so_error: -?\d+ ")
KERNEL_SUMMARY = re.compile(r"^(udp|tcp)_connection_summary (?:\([^)\n]*\))?" + _KERNEL_ENDS +
                            r"[^\n]*? process: ([^\n]*):(\d+) Duration: [^\n]*? bytes in/out: \d+/(\d+)"
                            r" pkts in/out: \d+/(\d+) ")
KERNEL_KEPT = 2000  # how many lines that may be the run's a reader keeps to judge; past it, it stands in for nothing
KERNEL_PROBE_PORT = 19000  # the reader's own connections go to the ports after this one
KERNEL_PROBE_PORTS = 900
PROCESS_POLL_S = 0.02  # how often the process table is looked at for processes that have started or gone
PROCESSES_KEPT = 400000
PROCESS_FORGET_S = 180.0
PROCESS_FORGET_EVERY_S = 5.0
TIE_LATE_S = 5.0  # how long after its connect a process may first have been seen in the process table
TIE_EARLY_S = 0.05  # how far the clock that timed a line is trusted against the one that timed a look
LAUNCHD = 1
RUN_MARK_ENV = "VERIFICATION_RUN_MARK"
KERN_PROCARGS2 = (1, 49)
MARK_PARTS = ("run", "setup", "command")
MARK_HIDDEN = object()
MARK_HIDDEN_WHY = ("the kernel shows no environment for it, as for any Apple signed program such as /bin/sh or sleep,"
                   " so the run's mark could not be read: whether the run left it cannot be told")
MARK_UNREAD_WHY = "its environment could not be read, so the run's mark could not be: %s"
COMMAND_SAID = "command"
PARENTS_FOLLOWED = 64  # how far up a process's line of parents is followed before it is called unfollowable
SYSCTL = "/usr/sbin/sysctl"
SYSCTL_MAX_S = 10
KERNEL_FILTERS = ("local_port_included", "remote_port_included", "local_port_excluded", "remote_port_excluded")
KERNEL_SETTINGS = tuple("net.inet.%s.log.%s" % (p, k) for p in ("tcp", "udp")
                        for k in ("enable",) + KERNEL_FILTERS + ("rate_exceeded_total",))
# net.inet.<protocol>.log.enable: connects (0x1) to the local network (0x20) and through a gateway
# (0x40) are logged, and loopback (0x10) is not. The other bits add lines this reader does not ask for.
KERNEL_ENABLE_MASK, KERNEL_ENABLE = 0x71, 0x61
NETSTAT = "/usr/sbin/netstat"
# The wait for the last test connection's line, then the settings and the IPv6 routes read again.
KERNEL_FINISH_S = SETTLE_S + SYSCTL_MAX_S + NETSTAT_MAX_S
DRIVE_KEY = re.compile(r"^(drive-(\d+)-\d+-(?:before|after))(%s)?\Z" % re.escape(PID_SAID))
IPV6_UNMEASURED = ("this Mac has a route for IPv6 beyond its own network, and the kernel's connection log was never"
                   " measured for IPv6 through a route like it on this macOS version")
# The macOS versions on which a TCP connect and a UDP connect that left by a gateway route for one
# prefix were each in the kernel's connection log, every time one was made (claude-config#5445).
IPV6_GATEWAY_MEASURED = ("27.2",)
IPV6_PRIVATE = ipaddress.IPv6Network("fc00::/7")  # unique local addresses, the kind the measured prefix was
KERNEL_STOOD_IN = (". Sandbox reports were lost in this run (%s), so that reading alone proves nothing. The kernel's own"
                   " connection log stood in for them: it was read for the whole run with no line skipped, and it shows"
                   " no TCP connection and no connected UDP socket off this machine by serve or the drive helper beyond"
                   " those above. That log shows TCP connections and connected UDP sockets only: anything else that leaves"
                   " this machine, such as a UDP datagram sent without connecting, is recorded only by a sandbox report,"
                   " so one whose report was lost was seen by nobody")


def stamp_time(stamp, clock):
    try:
        return os_clock.on_wall_by(datetime.datetime.strptime(stamp, "%Y-%m-%d %H:%M:%S.%f%z").timestamp(), clock)
    except (TypeError, ValueError, os_clock.Unread):
        return None


def kernel_predicate():
    """What a stream asks `log` for to be shown the kernel's connection lines."""
    return 'process == "kernel" AND (%s)' % " OR ".join('eventMessage BEGINSWITH "%s"' % said for said in KERNEL_SAYS)


def sandbox_predicate(tag):
    """What a stream asks `log` for to be shown this run's sandbox lines, reports and refusals."""
    return 'sender == "Sandbox" AND eventMessage CONTAINS "%s"' % tag


def stream_predicate(tag):
    """What the monitor's one stream asks `log` for: this run's sandbox reports, and the kernel's
    connection lines of every process, since a line cannot be asked for by the run it belongs to."""
    return '(%s) OR (%s)' % (sandbox_predicate(tag), kernel_predicate())


def kernel_line(message):
    """One line of the kernel's connection log, read: a connect or the summary of a connection that
    closed. None for any other message. Raises ValueError for a connection line in a shape never
    measured, which a reader must count and never pass over: what it said is then not known."""
    if not message.startswith(KERNEL_SAYS):
        return None
    m = KERNEL_CONNECT.match(message)
    if m:
        return {"line": "connect", "protocol": m.group(1), "family": int(m.group(2)), "local_port": int(m.group(3)),
                "port": int(m.group(4)), "interface": m.group(5), "skipped": int(m.group(6)), "socket": int(m.group(7)),
                "process": m.group(8), "pid": int(m.group(9)), "error": int(m.group(10))}
    m = KERNEL_SUMMARY.match(message)
    if m:
        return {"line": "summary", "protocol": m.group(1), "socket": int(m.group(7)), "pid": int(m.group(9)),
                "interface": m.group(5), "skipped": int(m.group(6)), "bytes_out": int(m.group(10)),
                "packets_out": int(m.group(11))}
    raise ValueError("a line of the kernel's connection log in a shape this reader was never measured on: %r"
                     % message[:300])


def kernel_settings(run=subprocess.run):
    """The kernel's settings for its connection log and its counts of skipped lines, by name. Raises
    Unavailable when any of them cannot be read."""
    try:
        r = run([SYSCTL] + list(KERNEL_SETTINGS), capture_output=True, text=True, timeout=SYSCTL_MAX_S, errors="replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Unavailable("%s could not read the kernel's settings for its connection log: %s" % (SYSCTL, e))
    out = {}
    for line in r.stdout.splitlines():
        name, _, value = line.partition(": ")
        if name in KERNEL_SETTINGS and value.strip().isdigit():
            out[name] = int(value)
    missing = [name for name in KERNEL_SETTINGS if name not in out]
    if missing:
        raise Unavailable("%s did not say %s (exit %s: %s)" % (SYSCTL, ", ".join(missing), r.returncode,
                                                                (r.stderr or "").strip()[-200:] or "nothing"))
    return out


def settings_gap(settings):
    """Why the kernel's connection log, as this Mac is set, is not the log this reader was measured
    on, or None."""
    for protocol in ("tcp", "udp"):
        name = "net.inet.%s.log.enable" % protocol
        if settings[name] & KERNEL_ENABLE_MASK != KERNEL_ENABLE:
            return ("%s is %d on this Mac, and the kernel's connection log was measured only where every %s connect"
                    " off this machine is logged and none to a loopback address" % (name, settings[name], protocol.upper()))
        for key in KERNEL_FILTERS:
            name = "net.inet.%s.log.%s" % (protocol, key)
            if settings[name] != 0:
                return "%s is %d on this Mac, so the kernel leaves some ports out of its connection log" % (name, settings[name])
    return None


def probe_connect(port):
    """One connection of the reader's own: a UDP connect, which sends no packet, by this process."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("198.51.100.1", port))


def ipv6_route_table(run=subprocess.run):
    """This Mac's IPv6 routing table, as netstat prints it. Raises Unavailable when it cannot be read."""
    try:
        r = run([NETSTAT, "-rn", "-f", "inet6"], capture_output=True, text=True, timeout=NETSTAT_MAX_S, errors="replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Unavailable("%s could not read this Mac's IPv6 routes: %s" % (NETSTAT, e))
    if r.returncode != 0:
        raise Unavailable("%s could not read this Mac's IPv6 routes (exit %s: %s)"
                          % (NETSTAT, r.returncode, (r.stderr or "").strip()[-200:] or "nothing"))
    return r.stdout


def ipv6_routes_beyond(table):
    """The routes in an IPv6 routing table, as `netstat -rn -f inet6` prints it, that lead beyond
    this Mac's own network: each as its destination, gateway, flags and interface. A route counts
    unless it is placed on this Mac or its network by one of these: it is tied to one interface
    (the flag I), which only a socket bound to that interface takes, as each tunnel's default
    route is on a Mac with no IPv6 beyond its network; it goes onto the loopback interface; its
    destination is a loopback, link local or multicast address; it is a host with a link layer
    address (H and L: a neighbor, or one of this Mac's own addresses); or it is the prefix of a
    network this Mac is on (C, and neither G nor S). So a route through a gateway counts, whether
    for every address or for one prefix, and so does any route this reader cannot place: what it
    costs is the log standing in, never a finding. Raises ValueError for a table in another shape,
    which must never read as a table with no such route."""
    lines = table.splitlines()
    if not lines or lines[0].strip() != "Routing tables":
        raise ValueError("this Mac's IPv6 routing table does not begin as netstat writes one: %r" % table[:200])
    at = next((i for i, line in enumerate(lines) if line.strip() == "Internet6:"), None)
    if at is None:
        return []
    rows = lines[at + 1:]
    if not rows or rows[0].split()[:4] != ["Destination", "Gateway", "Flags", "Netif"]:
        raise ValueError("this Mac's IPv6 routing table has no line of column names where netstat writes one: %r"
                         % (rows[0] if rows else ""))
    found = []
    for row in rows[1:]:
        if not row.strip():
            break
        fields = row.split()
        if len(fields) < 4:
            raise ValueError("a line of this Mac's IPv6 routing table is not a route as netstat writes one: %r" % row)
        destination, gateway, flags, interface = fields[:4]
        if "I" in flags or interface == "lo0":
            continue
        try:
            address = ipaddress.IPv6Address(destination.split("/", 1)[0].split("%", 1)[0])
        except ValueError:
            address = None  # `default`, or a spelling never measured: placed nowhere
        if address is not None and (address.is_loopback or address.is_link_local or address.is_multicast):
            continue
        if "G" not in flags and (("H" in flags and "L" in flags) or ("C" in flags and "S" not in flags)):
            continue
        found.append({"destination": destination, "gateway": gateway, "flags": flags, "interface": interface})
    return found


def ipv6_route_measured(route, macos):
    """Whether the kernel's connection log was measured, on the macOS version `macos`, to record a
    connect that leaves by a route like `route`, one of ipv6_routes_beyond's. Only the kind of
    route that was measured is: a /64 of private addresses (inside fc00::/7) through a gateway
    with a link local address, on en0, with the flags UGc. A default route, whole or in halves,
    a prefix of any other length or of public addresses, any other gateway, interface or flags,
    any other macOS version (the match is exact, so 27.2.1 is another) and a version that could
    not be read are all unmeasured: the cost of saying so wrongly is a run without the log
    standing in, where the cost of the other mistake is a run that reads clean on a log that
    could not see."""
    if not isinstance(macos, str) or macos not in IPV6_GATEWAY_MEASURED:
        return False
    if route["flags"] != "UGc" or route["interface"] != "en0" or "/" not in route["destination"]:
        return False
    try:
        prefix = ipaddress.IPv6Network(route["destination"])
        gateway = ipaddress.IPv6Address(route["gateway"].split("%", 1)[0])
    except ValueError:
        return False
    return prefix.prefixlen == 64 and prefix.subnet_of(IPV6_PRIVATE) and gateway.is_link_local


def own_address(ip):
    """Whether `ip` is one of this Mac's own addresses: one a socket here can be bound to. The
    unspecified address and a multicast one can be bound to as well and are nobody's own."""
    if ip.is_unspecified or ip.is_multicast:
        return False
    try:
        with socket.socket(socket.AF_INET6 if ip.version == 6 else socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.bind((str(ip), 0))
        return True
    except OSError:
        return False


def linux_process_started(pid, proc="/proc"):
    """process_started on Linux: the boot time /proc/stat gives, plus the start in clock ticks after
    boot that /proc/<pid>/stat gives as its 22nd field, or None when no process has that pid. A
    /proc that is not mounted raises OSError, since every pid would otherwise read as no process."""
    try:
        with open(os.path.join(proc, "%d" % pid, "stat"), "rb") as f:
            stat = f.read()
    except (FileNotFoundError, ProcessLookupError):
        if not os.path.isdir(os.path.join(proc, "self")):
            raise OSError(errno.ENOENT, "%s is not mounted, so no process's start time can be read" % proc)
        return None
    # The 2nd field is the program's name in parentheses, which may itself hold spaces and ")".
    # Whatever cannot be parsed is said as a ValueError, which a reader takes as an unpinned number.
    try:
        ticks = int(stat[stat.rindex(b")") + 2:].split()[19])
        with open(os.path.join(proc, "stat"), "rb") as f:
            boot = next(int(line.split()[1]) for line in f if line.startswith(b"btime "))
    except (IndexError, StopIteration) as e:
        raise ValueError("/proc for process %d could not be parsed: %r" % (pid, e))
    hz = os.sysconf("SC_CLK_TCK")
    return "%d.%06d" % (boot + ticks // hz, (ticks % hz) * 1000000 // hz)


def process_started(pid, libc=None):
    if sys.platform.startswith("linux"):
        return linux_process_started(pid)
    if sys.platform != "darwin":
        raise OSError(errno.ENOSYS, "a process's start time is read here only on macOS and Linux")
    if libc is None:
        libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
    mib = (ctypes.c_int * 4)(1, 14, 1, pid)  # CTL_KERN, KERN_PROC, KERN_PROC_PID
    info = ctypes.create_string_buffer(1024)  # a struct kinfo_proc, 648 bytes on macOS
    size = ctypes.c_size_t(len(info))
    if libc.sysctl(mib, 4, info, ctypes.byref(size), None, 0) != 0:
        e = ctypes.get_errno()
        raise OSError(e, os.strerror(e))
    if size.value == 0:
        return None
    sec, usec = struct.unpack_from("qi", info.raw, 0)  # kp_proc.p_starttime, a struct timeval, is first
    return "%d.%06d" % (sec, usec)


class ProcessTable:
    """This Mac's process table, read through libproc, which answers for every user's processes
    without root, and whether a process is under a sandbox."""

    class Short(ctypes.Structure):  # struct proc_bsdshortinfo, <sys/proc_info.h>
        _fields_ = [("pid", ctypes.c_uint32), ("parent", ctypes.c_uint32), ("group", ctypes.c_uint32),
                    ("status", ctypes.c_uint32), ("name", ctypes.c_char * 16), ("flags", ctypes.c_uint32),
                    ("uid", ctypes.c_uint32), ("gid", ctypes.c_uint32), ("ruid", ctypes.c_uint32),
                    ("rgid", ctypes.c_uint32), ("svuid", ctypes.c_uint32), ("svgid", ctypes.c_uint32),
                    ("rfu", ctypes.c_uint32)]

    SHORT_INFO = 13  # PROC_PIDT_SHORTBSDINFO
    ROOM = 65536  # pids: far more than macOS runs

    def __init__(self):
        if sys.platform != "darwin":
            raise OSError("the process table is read here only on macOS")
        self.proc = ctypes.CDLL(ctypes.util.find_library("proc") or "/usr/lib/libproc.dylib", use_errno=True)
        self.proc.proc_listallpids.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.proc.proc_pidinfo.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_int]
        self.system = ctypes.CDLL(ctypes.util.find_library("System") or "/usr/lib/libSystem.B.dylib", use_errno=True)
        self.system.sandbox_check.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
        self.system.sandbox_check.restype = ctypes.c_int
        self.libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
        self.answerable = getattr(self.system, "responsibility_get_pid_responsible_for_pid", None)
        if self.answerable is not None:
            self.answerable.argtypes = [ctypes.c_int]
            self.answerable.restype = ctypes.c_int
        self.room = (ctypes.c_int * self.ROOM)()

    def pids(self):
        n = self.proc.proc_listallpids(self.room, ctypes.sizeof(self.room))
        if n <= 0 or n >= self.ROOM:
            raise OSError("libproc listed %d processes (errno %d)" % (n, ctypes.get_errno()))
        return set(self.room[:n])

    def info(self, pid):
        """(parent, process group, name) of the process `pid`, or None when no process has it."""
        short = self.Short()
        if self.proc.proc_pidinfo(pid, self.SHORT_INFO, 0, ctypes.byref(short), ctypes.sizeof(short)) != ctypes.sizeof(short):
            return None
        return short.parent, short.group, short.name.decode(errors="replace")

    def started(self, pid):
        return process_started(pid, self.libc)

    def mark(self, pid):
        mib = (ctypes.c_int * 3)(*KERN_PROCARGS2, pid)
        size = ctypes.c_size_t(0)
        if self.libc.sysctl(mib, 3, None, ctypes.byref(size), None, 0) != 0 or not size.value:
            return self._unread_mark(pid, ctypes.get_errno())
        args = ctypes.create_string_buffer(size.value)
        if self.libc.sysctl(mib, 3, args, ctypes.byref(size), None, 0) != 0:
            return self._unread_mark(pid, ctypes.get_errno())
        raw = args.raw[:size.value]
        argc = int.from_bytes(raw[:4], sys.byteorder)
        words = raw[4:].partition(b"\0")[2].lstrip(b"\0").split(b"\0")
        key = (RUN_MARK_ENV + "=").encode("ascii", errors="strict")
        environment = [word for word in words[argc:] if word]
        for word in environment:
            if word.startswith(key):
                return word[len(key):].decode(errors="replace")
        return None if environment else MARK_HIDDEN

    def _unread_mark(self, pid, err):
        if self.started(pid) is None:
            return None
        raise OSError(err, "sysctl could not read its environment: %s" % (os.strerror(err) if err else "it said nothing"))

    def responsible(self, pid):
        said = self.answerable(pid) if self.answerable is not None else -1
        return said if said > 0 else None

    def unboxed(self, pid):
        """True only for a process that is alive and under no sandbox. Measured: 0 for a process under
        none, 1 for one under any of the monitor's profiles, a child left behind in a session of
        its own included, and 1 for a pid nobody holds. sandbox-exec itself is under none until it
        has applied its profile, which is before the program it runs makes any connection."""
        return self.system.sandbox_check(pid, None, 0) == 0


class Processes:
    """Who held which pid, and when: the process table looked at every PROCESS_POLL_S, so a process
    that has exited by the time its line is read can still be tied to its parent. A record is the
    pid, its parent and group as first seen, when it was first seen, when it was found gone,
    whether it was there at the first look, and `started`, the kernel's own start time for the
    process, read as the record is made. `started` is absent when it could not be read or when the
    readings before and after the record's other fields differed, which is a number that changed
    hands meanwhile; a stopped run pins a number only by it. Never raises: a table that cannot be
    read is `failure`."""

    def __init__(self, table, clock=time.time):
        self.table, self.clock = table, clock
        self.lock = threading.Lock()
        # Held for one whole look at the table, from listing it to recording what the list showed.
        # A stop looks from its own thread (Kernel.look), and of two looks that crossed the older
        # list would be recorded last and mark what started in between as gone.
        self.looking = threading.Lock()
        self.recs = {}  # pid -> the records of the processes seen under it, newest last
        # The pids whose records each say when their process started (look, with `pin`). One
        # process can be recorded twice, and a number comes round to another process: the start
        # time says which record is of which.
        self.pinned = set()
        self.live = set()
        self.ended = collections.deque()
        self.still_needed, self.wanted = [], []
        self.seen = self.kept = self.most = 0
        self.forgot_at = None
        self.failure = None
        self.stop = threading.Event()
        self.thread = None

    def _failed(self, e):
        if self.failure is None:
            self.failure = "the process table could not be read: %s: %s" % (type(e).__name__, e)

    def poll(self, first=False):
        try:
            with self.looking:
                now = self.table.pids()
                with self.lock:
                    at = self.clock()
                    for pid in self.live - now:
                        self._gone(pid, at)
                    self._forget(at)
                    for pid in now - self.live:
                        self._note(pid, at, first)
        except Exception as e:
            self._failed(e)

    def living(self):
        """The record of every process that was there at the last look."""
        with self.lock:
            return [self.recs[pid][-1] for pid in sorted(self.live) if self.recs.get(pid)]

    def _gone(self, pid, at):
        self.live.discard(pid)
        recs = self.recs.get(pid)
        if recs and recs[-1]["gone"] is None:
            recs[-1]["gone"] = at
            self.ended.append(recs[-1])

    def want(self, rec):
        if rec is not None:
            with self.lock:
                self.wanted.append(rec)

    def _forget(self, at):
        if self.forgot_at is not None and 0 <= at - self.forgot_at < PROCESS_FORGET_EVERY_S:
            return
        self.forgot_at = at
        roots = self.wanted + [self.recs[pid][-1] for pid in self.live]
        for pid in self.pinned:
            roots += self.recs.get(pid, ())
        reached = set()
        for rec in roots:
            while rec is not None and id(rec) not in reached:
                reached.add(id(rec))
                if rec["gone"] is not None:
                    rec["needed"] = at
                rec = None if rec["pre"] else self._at(rec["parent"], rec["seen"])

        def recent(rec):
            return 0 <= at - max(rec["gone"], rec.get("needed", rec["gone"])) < PROCESS_FORGET_S
        due, self.still_needed = self.still_needed, []
        while self.ended and not 0 <= at - self.ended[0]["gone"] < PROCESS_FORGET_S:
            due.append(self.ended.popleft())
        for rec in due:
            if id(rec) in reached or recent(rec):
                self.still_needed.append(rec)
                continue
            left = [other for other in self.recs[rec["pid"]] if other is not rec]
            if left:
                self.recs[rec["pid"]] = left
            else:
                del self.recs[rec["pid"]]
            self.kept -= 1

    def _start_if_read(self, pid):
        try:
            return self.table.started(pid)
        except (OSError, ValueError):
            return None

    def _note(self, pid, at, pre=False):
        before = None if pid in self.pinned else self._start_if_read(pid)
        info = self.table.info(pid)
        if info is None:
            return None
        if self.kept >= PROCESSES_KEPT:
            raise OSError("more than %d processes had to be kept on record at once" % PROCESSES_KEPT)
        rec = {"pid": pid, "parent": info[0], "group": info[1], "name": info[2], "seen": at, "gone": None, "pre": pre}
        if pid in self.pinned:
            rec["started"] = self.table.started(pid)
        elif before is not None and before == self._start_if_read(pid):
            rec["started"] = before
        self.recs.setdefault(pid, []).append(rec)
        self.live.add(pid)
        self.seen += 1
        self.kept += 1
        self.most = max(self.most, self.kept)
        return rec

    def look(self, pid, pin=False):
        """Look at one pid now, between two looks at the whole table: a process not seen yet is
        recorded, and one that has gone is marked gone. With `pin`, the record of the process
        there now and every later record under this pid says when its process started, and that
        time for the process there now is returned: None when no process is there."""
        try:
            with self.lock:
                if pin:
                    self.pinned.add(pid)
                alive = self.table.info(pid) is not None
                if alive and pid not in self.live:
                    self._note(pid, self.clock())
                elif not alive and pid in self.live:
                    self._gone(pid, self.clock())
                if pin and pid in self.live:
                    rec = self.recs[pid][-1]
                    if "started" not in rec:
                        rec["started"] = self.table.started(pid)
                    return rec["started"]
        except Exception as e:
            self._failed(e)
        return None

    def of(self, pid, started):
        """Every record under `pid` of the process that started at `started`."""
        with self.lock:
            return [rec for rec in self.recs.get(pid, ()) if rec.get("started") == started]

    def at(self, pid, when):
        """The record of the process that held `pid` at `when`, or None when no process seen under
        it did. A pid comes round again only after every other one has been handed out, which
        takes far longer than TIE_LATE_S, so two records of one pid are never both in reach."""
        with self.lock:
            return self._at(pid, when)

    def _at(self, pid, when):
        for rec in reversed(self.recs.get(pid, ())):
            if rec["seen"] <= when + TIE_LATE_S and (rec["gone"] is None or rec["gone"] >= when - TIE_EARLY_S):
                return rec
        return None

    def said(self):
        with self.lock:
            return {"seen": self.seen, "most_kept": self.most}

    def start(self):
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def _run(self):
        while not self.stop.wait(PROCESS_POLL_S):
            self.poll()

    def end(self):
        self.stop.set()
        t = self.thread
        if t is not None and t is not threading.current_thread():
            t.join(timeout=STREAM_STOP_S)


class Kernel:
    """The reader of the kernel's connection log for one monitor (see the notes above KERNEL_SAYS).

    What it decides: which lines are connections by this run (serve's process group and its
    descendants, and whatever a drive call started), and whether the log was whole for the whole
    run. A line is tied to the run by its pid. The run's own processes are all under the
    monitor's sandbox, so a line by a process that is alive under none is some other program's,
    unless launchd started it or one of its line of parents during the run: launchd starts a
    program for whoever asks it to, serve included, and what it starts, and whatever that starts
    in its turn, is under no sandbox of the run's.
    Any other is tied by the process table: there before the run, a child of such a process, or
    anything started by a program that is still there under no sandbox and whose own line of
    parents leads to a process from before the run (another run's supervisor is one) is another
    program's; serve, anything in its group and their descendants are the run's, and so is
    whatever a drive call's harness started. The project's setup command, anything in its group
    and their descendants are setup's (claude-config#5343): a connection of theirs made after
    setup was over is judged as the run's, and one made no later than that as the monitor judges
    a report of one, against setup's own hosts unless the listing of open connections taken at
    setup's end withdraws them for its address (judged, Monitor._judge_reports). Whether a
    connection was still open when setup ended is read from that listing alone: the line the log
    writes when a connection closes only adds the bytes and packets it sent to the connection's
    entry (line), and decides neither whose a connection is nor how it is judged. A monitor's
    own short programs (a canary, the test connection beside a drive call) say their pid, in
    the ledger for every run on the Mac to
    read, and are known by it. A line whose process was gone before it was ever seen and that
    said no pid, or that started during the run with launchd as its parent or below a process
    that did, under a sandbox or under none, or whose line of parents under no sandbox cannot be
    followed to a process from before the run, cannot be tied to the run or ruled out: with one
    such line the log stands in for nothing.

    The log is shown to be read from first to last by the monitor's own test connections, about
    one a second: every one must be in it. That it loses no line between them is nothing a run
    can show, so it rests on a reading of this macOS version taken by hand (kernel_readings.py),
    and without one the log stands in for nothing. The verdict's rule is Monitor.judge's."""

    def __init__(self, monitor, table=None, settings=kernel_settings, routes6=ipv6_route_table, clock=time.time, me=None,
                 connect=probe_connect, reading=kernel_readings.kernel_reading):
        self.monitor, self.table, self.settings, self.routes6, self.clock = monitor, table, settings, routes6, clock
        self.routed = None  # why IPv6 keeps the log from standing in, from the first look that found it
        self.me = os.getpid() if me is None else me
        self.connect = connect
        # What was measured by hand of this macOS version's log (claude-config#5274): whether it
        # loses lines in bursts under load, which no run can show of itself. Asked once, in begin.
        self.reading, self.measured = reading, None
        self.procs = None
        self.began = False  # the settings were as measured and the process table was read
        self.attached = False  # the stream showed one of this reader's own connections
        self.closed = False
        self.failure = None  # the first thing that went wrong, in words
        self.before, self.after, self.after_failure = None, None, None
        self.high = {"udp": 0, "tcp": 0}  # the highest count of skipped lines any line read carried
        self.probes, self.probes_seen = 0, set()
        self.beat_pid = None
        self.beat_lines = collections.Counter()  # the lines of the beat program's connections, by port
        self.serve_pid = None
        # Setup's own process, which leads its group, when it started (read when the reader was
        # told of it, as serve's is), and when setup was over, on this reader's clock
        # (claude-config#5343). None for a run with no setup, and until each is told.
        self.setup_pid, self.setup_began, self.setup_over = None, None, None
        self.lock = threading.Lock()  # the ledger is read, and `said` written, by the reader and by the monitor
        self.harness = set()  # the pids of drive calls' harnesses, read from the ledger (see _roots)
        # What says which process a number named, for a tie something is ended by (_kind, `sure`):
        # when each harness wrote its pid, and when serve started, read when the reader was told of it.
        self.harness_at, self.serve_began = {}, None
        self.commands_at, self.mark_unread = {}, None
        # The pids of the monitor's own short programs, each with when it said so: a canary, and a
        # drive call's test connection. Such a program is often gone before the process table is
        # looked at, so its line is known by the pid it wrote down and by when.
        self.said = {}
        self.elsewhere = {}  # the same of the other runs on this Mac, read from their ledgers (_others_said)
        self.started = self.clock()
        self.drive_fired, self.drive_said = set(), set()  # keys of drive calls' test connections: made, and with a pid
        self.ledger_at = 0
        self.lines = self.others = self.here = self.here_named = self.failed = self.unparsed = self.over = 0
        self.odd = None
        self.kept, self.by_socket = [], {}
        self.found, self.stood_in = [], False

    # -- starting --------------------------------------------------------------------------------

    def begin(self):
        """Check that the kernel's log here is the one that was measured and take the first look at
        the process table. Raises Unavailable."""
        try:
            self.measured = self.reading()
        except Exception as e:
            self.measured = {"macos": None, "nsurlsession": kernel_readings.UNMEASURED, "readings": [],
                             "gap": "the readings of the kernel's connection log could not be consulted: %s: %s"
                                    % (type(e).__name__, e)}
        # Before the log's settings are judged: what the run starts is watched for in the process
        # table on a Mac whose log cannot stand in too (still_running, claude-config#5444).
        self._first_look()
        self.before = self.settings()
        why = settings_gap(self.before)
        if why:
            raise Unavailable(why)
        # A route for IPv6 off this network stops the log standing in and nothing else: the
        # reader still reads, since what the log shows of the run is judged on every Mac.
        self.round()
        if self.procs.failure:
            raise Unavailable(self.procs.failure)
        if not self.table.unboxed(LAUNCHD):
            raise Unavailable("the check of whether a process is under a sandbox said that launchd is, so it cannot"
                              " be relied on to rule a process out")
        self.began = True

    def _first_look(self):
        """Take the first look at the process table: what is there now was there before the run.
        Raises Unavailable where there is no table to read."""
        if self.table is None:
            try:
                self.table = ProcessTable()
            except OSError as e:
                raise Unavailable("the process table could not be read: %s" % e)
        self.procs = Processes(self.table, self.clock)
        self.procs.poll(first=True)

    def watch(self):
        """Look at the process table from now on and read nothing of the kernel's connection log:
        for a method whose verdict rests on no line of that log, and whose stop asks what the run
        started all the same (still_running). Never raises and never fails the monitor: what went
        wrong is why that list cannot be made, and still_running says it."""
        try:
            self._first_look()
            if self.procs.failure:
                raise Unavailable(self.procs.failure)
            self.procs.start()
        except Unavailable as e:
            self._fail(str(e))
        except Exception as e:
            self._fail("the process table could not be read: %s: %s" % (type(e).__name__, e))

    def start(self):
        """Begin, then make connections of this reader's own until the stream shows one. Never
        raises and never fails the monitor: what went wrong is why the log stands in for nothing.
        The process table is looked at from here on wherever it could be read at all, whatever
        else went wrong."""
        try:
            try:
                self.begin()
            finally:
                if self.procs is not None and not self.procs.failure:
                    self.procs.start()
            self._attach()
        except Unavailable as e:
            self._fail(str(e))
        except Exception as e:
            self._fail("the reader of the kernel's connection log could not start: %s: %s" % (type(e).__name__, e))

    def _attach(self):
        m = self.monitor
        deadline = time.monotonic() + m.egress_s
        while time.monotonic() < deadline:
            self.probes += 1
            port = KERNEL_PROBE_PORT + 1 + (self.probes - 1) % KERNEL_PROBE_PORTS
            self.connect(port)
            with m.cond:
                m.cond.wait_for(lambda: port in self.probes_seen or m.stream_ended,
                                timeout=max(0.0, min(ATTACH_RETRY_S, deadline - time.monotonic())))
                if port in self.probes_seen:
                    self.attached = True
                    return
                if m.stream_ended:
                    break
        raise Unavailable("the report stream showed none of the monitor's own %d connections in the kernel's connection"
                          " log within %ss, so it was never shown to carry the kernel's connection lines"
                          % (self.probes, m.egress_s))

    def _fail(self, why):
        if self.failure is None:
            self.failure = why

    def round(self):
        """Look at this Mac's IPv6 routes now: when the reader begins, after each test connection
        of the heartbeat and at the end, so a route that comes mid run is seen within a round. The
        first look that finds one leading off this network that the log was not measured through
        on this macOS version, or that cannot read the table, is kept, and nothing is read after
        it: a route that was there for part of a run is one the run had. Never raises."""
        if self.routed is not None:
            return
        # The version the readings were asked about, in begin. A reading that came back as nothing
        # names none, and every route then counts.
        macos = self.measured.get("macos") if isinstance(self.measured, dict) else None
        try:
            beyond = [r for r in ipv6_routes_beyond(self.routes6()) if not ipv6_route_measured(r, macos)]
        except Unavailable as e:
            self.routed = "%s, so nothing shows this Mac had no route for IPv6 beyond its own network" % e
        except Exception as e:
            self.routed = ("this Mac's IPv6 routing table could not be read for routes beyond its own network: %s: %s"
                           % (type(e).__name__, e))
        else:
            if beyond:
                more = len(beyond) - 3
                self.routed = "%s (%s%s)" % (IPV6_UNMEASURED, "; ".join(
                    "%s through %s on %s" % (r["destination"], r["gateway"], r["interface"]) for r in beyond[:3]),
                    "; and %d more" % more if more > 0 else "")

    def beats_by(self, pid):
        """The beat program's pid: its connections are the monitor's own, and every one of them must
        be in the log."""
        self.beat_pid = pid

    def calibrate(self):
        """Once the beat program has made a connection, so it is under its sandbox: the check that
        rules a process out must not call it free of one."""
        if self.began and self.beat_pid is not None and self.table.unboxed(self.beat_pid):
            self._fail("the check of whether a process is under a sandbox said that the beat program, which runs"
                       " under this run's, is under none, so it cannot be relied on to rule a process out")

    def serve(self, pid):
        self.serve_pid = pid
        if self.procs is not None:
            self.serve_began = self.procs.look(pid, pin=True)

    def setup(self, pid):
        """Setup's own process. The supervisor starts it as it starts a canary, so until it is told
        apart here a line by it, or by anything it started, would read as the monitor's own."""
        self.setup_pid = pid
        if self.procs is not None:
            self.setup_began = self.procs.look(pid, pin=True)

    def setup_end(self):
        """Setup is over, now: a line one of its processes writes after this is judged as the app's."""
        self.setup_over = self.clock()

    def look(self):
        """Look at the whole process table now, between two of the looks taken every
        PROCESS_POLL_S. A process is tied to the run by the parent it had when it was first seen,
        so this is asked for right before something of the run is ended: what that started since
        the last look is recorded while its parent is still there. Never raises."""
        if self.procs is not None:
            self.procs.poll()

    def still_running(self):
        self.mark_unread = None
        if self.procs is None:
            raise Unavailable(self.failure or "the process table was not being read in this run")
        self.procs.poll()
        if self.procs.failure:
            raise Unavailable(self.procs.failure)
        self._roots()
        found, unread = [], []
        for rec in self.procs.living():
            if not rec["pre"]:
                whose = self._kind(rec, 0, sure=True)[0]
                if whose not in ("run", "setup"):
                    whose = ("command" if self._under_command(rec) else self._marked(rec, unread) if whose is None
                             else None)
                if whose:
                    found.append((rec, whose))
        self.mark_unread = unread
        return found

    def _under_command(self, rec):
        for _ in range(PARENTS_FOLLOWED):
            if rec is None or rec["pre"]:
                return False
            with self.lock:
                wrote = list(self.commands_at.get(rec["pid"], ()))
            if any(rec["seen"] - TIE_LATE_S <= t and (rec["gone"] is None or t <= rec["gone"] + TIE_LATE_S)
                   for t in wrote):
                return True
            self.procs.look(rec["parent"])
            rec = self.procs.at(rec["parent"], rec["seen"])
        return False

    def _marked(self, rec, unread):
        mark = getattr(self.monitor, "mark", None)
        if not mark:
            return None
        try:
            said = self.table.mark(rec["pid"])
            why = MARK_HIDDEN_WHY if said is MARK_HIDDEN else None
        except (OSError, ValueError, ctypes.ArgumentError) as e:
            said, why = None, MARK_UNREAD_WHY % ("%s: %s" % (type(e).__name__, e))
        if why:
            if self._same_app(rec["pid"]):
                unread.append({"pid": rec["pid"], "process": rec.get("name") or "a process with no name", "why": why})
            return None
        token, _, part = (said or "").rpartition(":")
        return part if token == mark and part in MARK_PARTS else None

    def _same_app(self, pid):
        mine, theirs = self.table.responsible(self.me), self.table.responsible(pid)
        return mine is None or theirs is None or mine == theirs

    def own(self, pid, at=None):
        """A program of the monitor's own said its pid at `at` (now, unless given)."""
        with self.lock:
            self.said.setdefault(pid, []).append(self.clock() if at is None else at)

    def _said(self, pid, first, last):
        """Whether one of the monitor's own programs said `pid` while the process that held it from
        `first` to `last` (None: still there) was alive, or within TIE_LATE_S of that. A pid comes
        round again only long after."""
        with self.lock:
            return any(first - TIE_LATE_S <= t and (last is None or t <= last + TIE_LATE_S)
                       for t in self.said.get(pid, []) + self.elsewhere.get(pid, []))

    def _others_said(self):
        """Read the pids the other runs on this Mac said for their own short programs, from the
        ledger of each: a canary of another run, or the test connection of its drive call, is in
        this run's log too, and has often ended before the process table here was looked at.
        Never raises: a ledger that cannot be read rules nothing out, and a line left untied is
        the reader's own reason to stand in for nothing."""
        found = {}
        try:
            files = ledger_files(os.path.dirname(self.monitor.ledger))
        except OSError:
            files = []
        for _, path in files:
            try:
                if path == self.monitor.ledger or os.path.getmtime(path) < self.started - LEDGER_SLACK_S:
                    continue
                with open(path, "rb") as f:
                    lines = f.read().splitlines()
            except OSError:
                continue
            for raw in lines:
                try:
                    ev = json.loads(raw)
                    if ev["e"] == "pid" and isinstance(ev["pid"], int):
                        found.setdefault(ev["pid"], []).append(float(ev["t"]))
                except (ValueError, KeyError, TypeError):
                    continue
        with self.lock:
            self.elsewhere = found

    # -- reading ---------------------------------------------------------------------------------

    def line(self, message, stamp=None):
        """One message of the stream that begins like a line of the kernel's connection log. Never
        raises: a line that cannot be read or handled is counted, and the log then stands in for
        nothing, while the sandbox's reports go on being read."""
        try:
            got = kernel_line(message)
        except ValueError as e:
            self.unparsed += 1
            self.odd = str(e)
            return
        try:
            if got is None:
                return
            self.high[got["protocol"]] = max(self.high[got["protocol"]], got["skipped"])
            if got["line"] == "summary":
                entry = self.by_socket.get(got["socket"])
                if entry is not None and entry["pid"] == got["pid"]:
                    entry["bytes_out"], entry["packets_out"] = got["bytes_out"], got["packets_out"]
            else:
                self._connect(got, stamp)
        except Exception as e:
            self._fail("a line of the kernel's connection log could not be handled: %s: %s" % (type(e).__name__, e))

    def _when(self, stamp):
        at = stamp_time(stamp, self.clock)
        return self.clock() if at is None else at

    def _connect(self, got, stamp):
        m, pid, port = self.monitor, got["pid"], got["port"]
        if pid == self.me:
            with m.cond:
                self.probes_seen.add(port)
                m.cond.notify_all()
            return
        if not self.attached or self.closed:
            return  # not yet shown to be reading, or after the run was judged: not part of the run
        self.lines += 1
        if pid == self.beat_pid:
            with m.cond:
                self.beat_lines[port] += 1
                m.cond.notify_all()
            return
        if got["error"]:
            self.failed += 1  # the kernel turned the connect down and told the program so: no connection
            return
        if got["protocol"] == "tcp" and got["interface"] == "lo0":
            self.here += 1  # to one of this Mac's own addresses
            return
        when = self._when(stamp)
        self.procs.look(pid)
        rec = self.procs.at(pid, when)
        # Alive under no sandbox, so not started by anything of the run, unless launchd started it
        # or a process above it for serve: ruled out only where its line of parents shows not.
        if (rec is not None and rec["gone"] is None and self.table.unboxed(pid)
                and self._launchd_above(rec) is False):
            self.others += 1
            return
        self._roots()
        kind = self._whose(pid, rec, when)[0]
        if kind == "other":
            self.others += 1
            return
        if len(self.kept) >= KERNEL_KEPT:
            self.over += 1
            return
        entry = {key: got[key] for key in ("process", "pid", "port", "local_port", "protocol", "family", "interface")}
        entry.update(rec=rec, when=when, addresses=[], name_error=None, here=[], bytes_out=None,
                     packets_out=None)
        self.procs.want(rec)
        self.kept.append(entry)
        self.by_socket[got["socket"]] = entry
        if kind != "own":
            # Named now, while the connection may be open, by the one socket with this local port.
            # `whose` is what was known when the line was read: null for a process not tied to the
            # run or ruled out yet, which one of the monitor's own short programs is until it has
            # said its pid. The test connection beside a drive call is one of them, though its
            # parent ties it to the run. The verdict sorts every kept line again at the end.
            entry["addresses"], entry["name_error"], entry["here"] = m._name_exact(pid, got["local_port"], port)
            if self._like_a_drive_beat(entry):
                kind = None
            m._event({"event": "kernel", "at": v.utc_now(), "whose": kind, "process": entry["process"], "pid": pid, "port": port,
                      "protocol": entry["protocol"], "family": entry["family"], "interface": entry["interface"],
                      "addresses": entry["addresses"], "name_error": entry["name_error"], "this_machine": entry["here"]})

    # -- whose a line is -------------------------------------------------------------------------

    def _roots(self):
        """Read what the ledger has gained since the last look: a drive call's harness writes its own
        pid into the key of each test connection before it starts anything, and each of those says
        which process made it (drive_beat). Never raises."""
        with self.lock:
            try:
                with open(self.monitor.ledger, "rb") as f:
                    f.seek(self.ledger_at)
                    data = f.read()
            except OSError:
                return
            end = data.rfind(b"\n") + 1
            self.ledger_at += end
            for raw in data[:end].splitlines():
                try:
                    ev = json.loads(raw)
                    m = DRIVE_KEY.match(ev["k"])
                    at = float(ev["t"])
                except (ValueError, KeyError, TypeError):
                    continue
                if ev.get("e") == COMMAND_SAID and isinstance(ev.get("pid"), int):
                    self.commands_at.setdefault(ev["pid"], []).append(at)
                    continue
                if not m:
                    continue
                self.harness.add(int(m.group(2)))
                self.harness_at.setdefault(int(m.group(2)), []).append(at)
                if m.group(3):
                    if isinstance(ev.get("pid"), int):
                        self.said.setdefault(ev["pid"], []).append(at)
                        self.drive_said.add(m.group(1))
                elif ev.get("e") == "fired":
                    self.drive_fired.add(m.group(1))
                elif ev.get("e") == "unmade":
                    self.drive_said.add(m.group(1))  # its program never ran, so there is no process to name

    def kind(self, rec):
        """Whose the process of a record is: `run`, `setup` (the project's setup command and what
        it started), `own` (the monitor's), `other`, or None with why it cannot be told."""
        self._roots()
        return self._kind(rec, 0)

    def _whose(self, pid, rec, when):
        """The same for the line `pid` wrote at `when`. A process that was gone before it was ever
        seen is the monitor's own where it said its pid then, and nobody's otherwise."""
        if rec is None and self._said(pid, when, when):
            return "own", None
        return self._kind(rec, 0)

    def _in_setups_time(self, rec):
        """Whether a process that carries setup's number was there before setup was over. Setup's
        command is collected and its group ended by then, and the system hands a freed number to
        a new process, so one first seen later is another process with the same number."""
        return self.setup_over is None or rec["seen"] <= self.setup_over

    def _is_setup(self, rec, sure):
        """Whether a record is setup's own, as _is_serve says of serve: by its number while setup
        ran, and with `sure` only for the process that started when setup did. Setup's command is
        collected before the monitor is told setup is over, and its number can be another
        process's in between."""
        if rec["pre"] or rec["pid"] != self.setup_pid or not self._in_setups_time(rec):
            return False
        return not sure or (self.setup_began is not None and rec.get("started") == self.setup_began)

    def _in_setups_group(self, rec, sure):
        """Whether a record's process group is setup's, as _in_serves_group says of serve's."""
        if self.setup_pid is None or rec["group"] != self.setup_pid or not self._in_setups_time(rec):
            return False
        if not sure:
            return True
        setups = self.procs.of(self.setup_pid, self.setup_began) if self.setup_began is not None else []
        return bool(setups) and (any(leader["gone"] is None for leader in setups)
                                 or rec["seen"] <= max(leader["gone"] for leader in setups) + TIE_EARLY_S)

    def _is_serve(self, rec, sure):
        """Whether a record is serve's own. By its number, which is serve's for as long as the
        supervisor has not collected serve; `sure` takes only a record of the process that
        started when serve did, since once serve is collected the number can be another
        process's. Serve is not known by the one record it had when the reader was told of it:
        a look at the whole table that crossed that moment marks serve gone, and the next look
        records it again."""
        if rec["pre"] or rec["pid"] != self.serve_pid:
            return False
        return not sure or (self.serve_began is not None and rec.get("started") == self.serve_began)

    def _in_serves_group(self, rec, sure):
        """Whether a record's process group is serve's. `sure` takes it only for a process first
        seen while a record of serve itself was still there: a group seen later under the same
        number can be one another process leads."""
        if self.serve_pid is None or rec["group"] != self.serve_pid:
            return False
        if not sure:
            return True
        serves = self.procs.of(self.serve_pid, self.serve_began) if self.serve_began is not None else []
        return bool(serves) and (any(leader["gone"] is None for leader in serves)
                                 or rec["seen"] <= max(leader["gone"] for leader in serves) + TIE_EARLY_S)

    def _is_harness(self, rec, sure):
        """Whether a record is a drive call's harness. By its number, which the harness wrote into
        the ledger; `sure` takes it only where one of those writes was made while this record's
        process was there, since a harness ends with its call and its number comes round again."""
        if rec["pre"] or rec["pid"] not in self.harness:
            return False
        if not sure:
            return True
        with self.lock:
            wrote = list(self.harness_at.get(rec["pid"], ()))
        return any(rec["seen"] - TIE_LATE_S <= t and (rec["gone"] is None or t <= rec["gone"] + TIE_LATE_S)
                   for t in wrote)

    def _kind(self, rec, hops, sure=False):
        """Whose the process of a record is, and why not where it cannot be told. A line of the
        log is judged by this as it stands. With `sure`, a number that named serve, setup or a harness
        is taken only for the process it named then (still_running): a line wrongly tied to the
        run makes the run read worse, and a process wrongly tied to it would be ended."""
        if rec is None:
            return None, "its process was gone before it was ever seen"
        pid = rec["pid"]
        if self._is_serve(rec, sure):
            return "run", None
        if self._is_setup(rec, sure):
            return "setup", None
        if pid == self.me or (not rec["pre"] and self._said(pid, rec["seen"], rec["gone"])):
            return "own", None
        if rec["pre"]:
            return "other", None
        if self._in_serves_group(rec, sure):
            return "run", None
        if self._in_setups_group(rec, sure):
            return "setup", None
        if self._by_launchd(rec):
            return None, ("it started during the run with launchd as its parent, as a process serve left behind or"
                          " had launchd start would have")
        if hops > PARENTS_FOLLOWED:
            return None, "its line of parents could not be followed"
        self.procs.look(rec["parent"])
        parent = self.procs.at(rec["parent"], rec["seen"])
        if parent is None:
            return None, "its parent was gone before it was ever seen"
        if self._is_harness(parent, sure):
            return "run", None
        if parent["pid"] == self.me:
            return "own", None  # the monitor's canaries and its other children: serve was known above
        if parent["gone"] is None and self.table.unboxed(parent["pid"]):
            # Started by a program that is still there under no sandbox, and that is neither this
            # run's supervisor nor a drive call's harness. Nothing of the run starts that way but
            # a program launchd started for serve, and whatever that program started in its turn.
            # So it is ruled out where the program's line of parents leads to a process from
            # before the run, as another run's supervisor's does, and its beat program and its
            # serve with it.
            above = self._launchd_above(parent)
            if above is False:
                return "other", None
            if above:
                return None, ("a process in its line of parents started during the run with launchd as its parent,"
                              " as one serve had launchd start would have")
            return None, "its line of parents could not be followed to a process that was there before the run"
        return self._kind(parent, hops + 1, sure)

    @staticmethod
    def _by_launchd(rec):
        """Whether a process started during the run with launchd as its parent. launchd starts a
        program for whoever asks it to, serve included, and what it starts is under no sandbox of
        the run's, so being alive under none rules such a process out of nothing."""
        return not rec["pre"] and rec["parent"] == LAUNCHD

    def _launchd_above(self, rec):
        """Whether the process of a record, or one in its line of parents, started during the run
        with launchd as its parent: True, False once the line reaches a process that was there
        before the run, and None where it cannot be followed that far. What launchd starts is
        under no sandbox, and neither is anything that program starts, so being alive under none
        rules a process out only where this is False."""
        for _ in range(PARENTS_FOLLOWED):
            if rec is None:
                return None
            if rec["pre"]:
                return False
            if rec["parent"] == LAUNCHD:
                return True
            self.procs.look(rec["parent"])
            rec = self.procs.at(rec["parent"], rec["seen"])
        return None

    def _like_a_drive_beat(self, e):
        """Whether a kept line reads like the test connection beside a drive call: a UDP connect to
        its port by a child of a drive harness. The drive helper is a child of that harness too,
        so only the pid the test connection says tells the two apart."""
        rec = e["rec"]
        return (e["protocol"] == "udp" and e["port"] == ATTACH_PORT and rec is not None
                and rec["parent"] in self.harness)

    def _sorted(self):
        """The kept lines sorted: the run's connections off this machine by (pid, port), those that
        could not be tied to the run or ruled out, and those nobody can judge. The last are lines
        that read like a drive call's test connection while one of those never said its pid: such
        a line may be that test connection or the drive helper's own connect to the same port. One
        read going to any address but the test connection's is the helper's and is judged.

        A line by setup or by what it started is among the run's connections, marked `setup`
        (_setup_placed)."""
        self._roots()
        self._others_said()
        runs, untied, unjudged, here = {}, [], [], 0
        unsaid = self.drive_fired - self.drive_said
        for e in self.kept:
            kind, why = self._whose(e["pid"], e["rec"], e["when"])
            if kind is None:
                untied.append({"process": e["process"], "pid": e["pid"], "port": e["port"], "protocol": e["protocol"],
                               "why": why})
            elif kind in ("run", "setup"):
                e["setup"] = None if kind == "run" else self._setup_placed(e)
                if e["here"] and not e["addresses"] and not e["name_error"]:
                    here += 1  # the one socket with its local port went to this Mac's own address
                elif (kind == "run" and unsaid and self._like_a_drive_beat(e)
                      and (not e["addresses"] or ATTACH_ADDRESS in e["addresses"])):
                    unjudged.append({"process": e["process"], "pid": e["pid"], "port": e["port"],
                                     "protocol": e["protocol"], "addresses": list(e["addresses"]),
                                     "name_error": e["name_error"]})
                else:
                    runs.setdefault((e["pid"], e["port"]), []).append(e)
        self.here_named = here
        return runs, untied, unjudged

    def _setup_placed(self, e):
        """When setup made a connection: `during`, no later than setup was over, or in a run whose
        setup never was over (that run reads unmeasured); `after`, once setup was over, which is
        judged as the app's. Which hosts excuse one made `during` is the monitor's to say, by
        what was still open when setup had ended (Monitor._judge_reports)."""
        return "after" if self.setup_over is not None and e["when"] > self.setup_over else "during"

    def unjudged(self):
        """Why a connection in the log that may be the drive helper's was judged by nobody, or None.
        Unlike gap(), this holds whatever the sandbox reported: the line is there and was left out
        of the verdict, so the run is never clean beside it. Never raises."""
        try:
            left = self._sorted()[2] if self.procs is not None else []
            if not left:
                return None
            one, unsaid = len(left) == 1, len(self.drive_fired - self.drive_said)
            return ("%d connection%s in the kernel's connection log to the port of a drive call's test connection (UDP"
                    " port %d), by a process a drive call started, cannot be told from the %d test connection%s that"
                    " never said which process made %s, so %s may be the drive helper's own and nothing judged %s: %s"
                    % (len(left), "" if one else "s", ATTACH_PORT, unsaid, "" if unsaid == 1 else "s",
                       "it" if unsaid == 1 else "them", "it" if one else "they", "it" if one else "them",
                       "; ".join("%s (pid %d): %s" % (
                           u["process"], u["pid"],
                           "to " + ", ".join(u["addresses"]) if u["addresses"]
                           else "lsof could not read it: " + u["name_error"] if u["name_error"]
                           else "closed before it could be read") for u in left[:UNREPORTED_KEPT])))
        except Exception as e:
            return ("whether a connection in the kernel's connection log went unjudged could not be worked out: %s: %s"
                    % (type(e).__name__, e))

    # -- ending ----------------------------------------------------------------------------------

    def _unlogged(self):
        """When each test connection that is not in the log yet was made, on the monotonic clock."""
        left = collections.Counter(self.beat_lines)
        out = []
        for b in self.monitor.beats:
            if left[b["port"]] > 0:
                left[b["port"]] -= 1
            else:
                out.append(b["t"])
        return out

    def settle(self):
        """Wait for the line of every test connection made, on the condition, and for none of them
        longer than SETTLE_S after it was made: the last of them is the end of what was read."""
        if not self.attached:
            return
        m = self.monitor
        with m.cond:
            while not m.stream_ended:
                waiting = self._unlogged()
                if not waiting:
                    return
                left = max(waiting) + SETTLE_S - time.monotonic()
                if left <= 0:
                    return
                m.cond.wait(timeout=left)

    def close(self):
        """Stop looking at the process table and read the kernel's settings and counts again. Never
        raises, and the first reading is kept."""
        if self.closed:
            return
        self.closed = True
        if self.procs is not None:
            self.procs.end()
        if not self.began:
            return
        self.round()
        try:
            self.after = self.settings()
            self.after_failure = settings_gap(self.after)
        except Unavailable as e:
            self.after_failure = "how many lines the kernel skipped could not be read at the end of the run: %s" % e
        except Exception as e:
            self.after_failure = ("the kernel's connection log could not be checked at the end of the run: %s: %s"
                                  % (type(e).__name__, e))

    def skipped(self):
        """How many lines the kernel skipped during the run, by protocol: by its own totals, read
        before and after, and by the count in every line read."""
        out = {}
        for protocol in ("udp", "tcp"):
            name = "net.inet.%s.log.rate_exceeded_total" % protocol
            if self.before is None:
                out[protocol] = 0
                continue
            last = max(self.high[protocol], (self.after or {}).get(name, 0))
            out[protocol] = max(0, last - self.before[name])
        return out

    def gap(self):
        """Why the kernel's log cannot stand in for sandbox reports that were lost, or None."""
        if not self.began and self.failure is None:
            return "the kernel's connection log was not read in this run"
        said = []
        if self.failure:
            said.append(self.failure)
        elif not self.attached:
            said.append("the report stream was never shown to carry the kernel's connection lines")
        if self.procs is not None and self.procs.failure and self.procs.failure not in said:
            said.append(self.procs.failure)
        if self.reading_gap():
            # Whatever this run's log showed: a log that loses lines in bursts shows every test
            # connection, one a second, and no skipped line, and is still not whole.
            said.append(self.reading_gap())
        if self.unparsed:
            one = self.unparsed == 1
            said.append("%d line%s of the kernel's connection log %s in a shape this reader was never measured on, so"
                        " what %s said is not known (%s)" % (self.unparsed, "" if one else "s", "was" if one else "were",
                                                             "it" if one else "they", self.odd))
        skipped = sum(self.skipped().values())
        if skipped:
            said.append("the kernel skipped %d line%s of its connection log during the run (it writes at most 1,000 a"
                        " minute for the whole Mac), and a skipped line is a connection nobody saw"
                        % (skipped, "" if skipped == 1 else "s"))
        if self.began and not self.closed:
            said.append("the kernel's count of skipped lines was not read at the end of the run")
        if self.after_failure:
            said.append(self.after_failure)
        if self.routed:
            said.append(self.routed)
        made = len(self.monitor.beats)
        unlogged = len(self._unlogged())
        if unlogged:
            said.append("%d of the %d test connections the monitor made %s not in the kernel's connection log, so the"
                        " log cannot be shown to have been read for the whole run"
                        % (unlogged, made, "is" if unlogged == 1 else "are"))
        elif not made:
            said.append("the monitor made no test connection, so nothing shows the kernel's connection log was read for"
                        " the whole run")
        untied = self._sorted()[1] if self.procs is not None else []
        if untied:
            one = len(untied) == 1
            said.append("%d connection%s in the kernel's connection log %s by a process that could not be tied to this"
                        " run or ruled out: %s" % (len(untied), "" if one else "s", "is" if one else "are", "; ".join(
                            "%s (pid %d) port %d: %s" % (u["process"], u["pid"], u["port"], u["why"])
                            for u in untied[:UNREPORTED_KEPT])))
        if self.over:
            said.append("more than %d lines that may be the run's were in the kernel's connection log, and the reader"
                        " keeps no more" % KERNEL_KEPT)
        unsaid = self.drive_fired - self.drive_said
        if unsaid:
            one = len(unsaid) == 1
            said.append("%d test connection%s around drive calls did not say which process made %s, so the kernel's"
                        " connection log cannot tell %s from a connection by the drive helper"
                        % (len(unsaid), "" if one else "s", "it" if one else "them", "it" if one else "them"))
        return "; and ".join(said) or None

    def judged(self, reports, allowed_ips, setup_ips=None, when=lambda report: None, by_setup=None):
        """The run's connections off this machine that are in the kernel's log and that no sandbox
        report has already judged, each with the addresses outside the allowed hosts. A line is
        left out only where lsof named where it went and a report for its process and port named
        every one of those addresses too: each is then among the reported destinations, and is
        judged there. How many reports there were covers nothing. A report says no protocol, and
        one is also written for what the kernel never logs (a datagram sent with no connect, a
        connect the kernel turned down), so the report beside a line may be for something else.

        A connection setup made no later than its end is judged as the monitor judges a report
        of one: `by_setup` gives, for an address, what the record says of it (`when`) and the
        hosts that excuse it, and with none given setup's own hosts do. One made after setup's
        end is judged against the app's. `when` says of a report what the monitor made of it:
        None for the app's, `during` for setup's, and anything else for one judged as the app's.
        A report covers a line only where both were placed alike, so a report of a connection
        made while setup ran covers no line the same process wrote after setup was over."""
        if self.procs is None:
            return []
        if by_setup is None:
            def by_setup(address):
                return "during", setup_ips or {}
        named = {}
        for r in reports:
            judged_as = when(r) if when(r) in (None, "during") else "after"
            named.setdefault((r["pid"], r["port"], judged_as), set()).update(r.get("addresses") or ())
        found = []
        for key, lines in sorted(self._sorted()[0].items()):
            for e in lines:
                if e["addresses"] and named.get(key + (e["setup"],), set()).issuperset(e["addresses"]):
                    continue
                placed = e["setup"]
                if placed == "during":
                    # The least excused of its addresses says what the record calls the line.
                    each = {a: by_setup(a) for a in e["addresses"]} or {None: by_setup(None)}
                    placed = next(w for w in ("unchecked", "open", "during") if w in {v[0] for v in each.values()})
                    outside = [a for a in e["addresses"] if a not in each[a][1]]
                else:
                    outside = [a for a in e["addresses"] if a not in allowed_ips]
                one = {"process": e["process"], "pid": e["pid"], "port": e["port"], "protocol": e["protocol"],
                       "family": e["family"], "interface": e["interface"], "addresses": list(e["addresses"]),
                       "outside": outside, "name_error": e["name_error"], "bytes_out": e["bytes_out"],
                       "packets_out": e["packets_out"]}
                if placed:
                    one.update(by="setup", when=placed)
                found.append(one)
        self.found = found
        return found

    def field(self):
        """What the kernel's log showed, for the receipt. Never raises: the monitor writes this into
        every verdict, the ones it reaches by failing included."""
        try:
            gap = self.gap()
            made = len(self.monitor.beats)
            _, untied, unjudged = self._sorted() if self.procs is not None else ({}, [], [])
            return {"state": "unmeasured" if gap else "measured", "why": gap, "stood_in": self.stood_in,
                    "reading": self.measured, "lines": self.lines, "others": self.others, "this_machine": self.here + self.here_named,
                    "failed": self.failed, "unparsed": self.unparsed, "skipped": self.skipped(),
                    "test_connections": {"made": made, "logged": made - len(self._unlogged())},
                    "unreported": self.found[:UNREPORTED_KEPT],
                    "untied": untied[:UNREPORTED_KEPT], "unjudged": unjudged[:UNREPORTED_KEPT]}
        except Exception as e:
            return {"state": "unmeasured", "stood_in": False, "reading": self.measured,
                    "why": "what the kernel's connection log showed could not be put together: %s: %s"
                           % (type(e).__name__, e)}

    def processes(self):
        return None if self.procs is None else self.procs.said()

    def reading_gap(self):
        """Why the reading taken by hand does not let the log stand in, or None. None only where
        the reading says so itself: one that never came back, or came back with no word on it, is
        a gap, so a reader handed nothing never passes for one handed a clean reading."""
        measured = self.measured
        if isinstance(measured, dict) and "gap" in measured:
            if measured["gap"] is None:
                return None
            if isinstance(measured["gap"], str) and measured["gap"]:
                return measured["gap"]
        return ("no reading of the kernel's connection log was consulted (what was asked of the readings came back as"
                " %s, with no word on whether that log can stand in), so nothing shows it loses no line on this macOS"
                " version" % ("nothing" if measured is None else "a %s" % type(measured).__name__))

    def left_out(self):
        """What to say, where the log stood in, of a request made through NSURLSession, which the
        log of this macOS version does not show or was never measured to show."""
        measured = self.measured if isinstance(self.measured, dict) else {}
        request = measured.get("nsurlsession")
        if request == kernel_readings.NS_LINE:
            return ""
        if request == kernel_readings.NS_NO_LINE:
            return (". Nor does that log show a request made through NSURLSession to a host off this machine: by the"
                    " reading of macOS %s (%s) such a request leaves no line in it, so one whose sandbox report was"
                    " lost was seen by nobody" % (measured.get("macos"), ", ".join(measured.get("readings") or ())))
        return (". Whether that log shows a request made through NSURLSession was never measured on this macOS"
                " version, so one whose sandbox report was lost may have been seen by nobody")


class Monitor:
    # Whether a drive call makes a test connection right before and right after its helper
    # (drive_beat), which this monitor's verdict rests on. A monitor that asks for none says so
    # in its word to the drive call (_say_drive_wrap).
    drive_beats = True

    def __init__(self, rdir, receipt_id, allow, egress_s, setup_allow=None, mark=None):
        self.rdir = rdir
        self.mark, self.mark_unread = mark, None
        self.tag = "vg-egress-" + receipt_id
        # Every canary runs under a profile of its own whose tag carries its own sequence number, so a
        # canary is known by that TAG and never by its pid: a canary exits at once, and macOS may hand
        # its pid to serve, to the drive helper or to the next canary. Neither a real connection nor an
        # earlier canary's report can ever be taken for the canary being waited on.
        self.canary_tag = self.tag + "-canary"
        # Every profile and the beat program are kept in the run's own folder, where nothing run
        # under them can write: the receipt folder is serve's and the drive helper's to write in.
        self.run_dir = run_folder(receipt_id)
        self.drive_wrap_path = os.path.join(self.run_dir, DRIVE_WRAP)
        self.canary_profile = os.path.join(self.run_dir, "egress-canary.sb")
        self.canaries_fired = 0  # rounds of canaries, each of them len(CANARY_PARTS) connections
        # Every canary connection fired, by the message the report stream must show for it: when it
        # was fired, on the monotonic clock, and which part of its round it is. Each one is a report
        # this monitor asked for, so each one never seen makes the run unmeasured (withheld).
        self.canary_at = {}
        self.canary_part = {}
        # The attach canary and the beat program (claude-config#3576), each under a tag of its own.
        self.attach_tag = self.tag + "-attach"
        self.attach_profile = os.path.join(self.run_dir, "egress-attach.sb")
        self.attach_fired = 0
        self.attach_seen = set()
        self.beat_tag = self.tag + "-beat"
        self.beat_profile = os.path.join(self.run_dir, "egress-beat.sb")
        self.beat_program = beat_program_path(self.run_dir)
        self.codesign = os.environ.get("VERIFICATION_EGRESS_CODESIGN") or CODESIGN
        self.beat_proc = None
        self.beat_err = None
        self.beat_thread = None
        self.beat_stop = threading.Event()
        self.beat_lock = threading.Lock()  # one test connection at a time
        self.beats = []  # every test connection made: {beat, port, at, t, seen}
        self.beat_failure = None  # why the beat program could not be made or run, or how it ended badly
        # This Mac's ledger (claude-config#3576): where this run writes its own test connections and
        # reads its drive calls' and every other run's. The clock and the nap are injectable (L524).
        self.drive_tag = self.tag + "-drive"
        self.ledger = ledger_path(receipt_id)
        self.ledger_dir = os.path.dirname(self.ledger)
        self.ledger_failure = None  # why a line of it could not be written
        self.ledger_found = {"drive": {"fired": 0, "reported": 0, "unmade": 0, "unclosed": 0, "failure": None},
                             "others": {"runs": 0, "unreported": 0, "from": [], "failure": None}, "failure": None}
        self.measured_since = None  # on the wall clock, just before this run's first test connection
        self.clock, self.nap = time.time, time.sleep
        self.allow = list(allow)
        self.egress_s = egress_s
        self.profile = os.path.join(self.run_dir, "egress.sb")
        # Drive calls run under a profile of their own, the only one that carries the refusal, so
        # nothing serve starts is ever refused anything, whatever its executable is called.
        self.drive_profile = os.path.join(self.run_dir, "egress-drive.sb")
        self.refused_tag = self.tag + REFUSED
        self.refusals = []
        # The project's setup command (claude-config#5343), which runs to its end before serve
        # under a profile of its own, tagged apart: a connection is setup's by the tag the kernel
        # writes on its report, and is judged against setup's own hosts, never the app's. The
        # list is None where the project has no setup command.
        self.setup_allow = None if setup_allow is None else list(setup_allow)
        self.setup_tag = self.tag + SETUP
        self.setup_profile = os.path.join(self.run_dir, "egress-setup.sb")
        self.setup = None  # once setup was started: its pid, when it started and ended, and why it failed
        self.setup_allowed_ips, self.setup_unresolved = {}, []
        # What lists the open connections when setup has ended (open_sockets), and what the last
        # reading of that listing came to, for the receipt (_open_connections).
        self.open_sockets = open_sockets
        self.setup_open = None
        self.canary_want = []  # the last round of canaries: (what the stream must show, in words; its message)
        self.reader_error = None
        # The run's own log of drive calls, which the harness keeps where no drive call can write.
        self.drives = os.path.join(kept_folder(rdir), DRIVES)
        self.sandbox = os.environ.get("VERIFICATION_EGRESS_SANDBOX") or SANDBOX_EXEC
        self.log = os.environ.get("VERIFICATION_EGRESS_LOG") or LOG
        self.proc = None
        self.stream_exit = None  # how the report stream ended, kept by stop_stream
        self.thread = None
        self.cond = threading.Condition()
        self.reports = []
        self.canaries_seen = set()
        self.chatter = []
        self.stream_ended = False
        self.failure = None
        self.started_at = None
        self.allowed_ips, self.unresolved = {}, []
        self.kernel = Kernel(self)  # the second reader, of the kernel's connection log, fed by the one stream

    # -- starting --------------------------------------------------------------------------------

    def start(self):
        """Start measuring. Returns None when the monitor is live, else why it cannot measure."""
        try:
            self._start()
        except Unavailable as e:
            self.failure = str(e)
        except Exception as e:  # any other fault is a reason too, never a crashed supervisor
            self.failure = "the egress monitor failed to start: %s: %s" % (type(e).__name__, e)
        if self.failure:
            self._stop_beats()
            self.stop_stream()
            self.kernel.close()
            self._unsay_drive_wrap()
        return self.failure

    def _write_profile(self, path, text):
        """Write one profile into the run's own folder, making the folder first: whichever part of
        the monitor writes the first one finds it there."""
        os.makedirs(self.run_dir, mode=0o700, exist_ok=True)
        write_kept(path, text)

    def _say_drive_wrap(self):
        """Say, in the run's own folder, what this run's drive calls run under (drive_wrap). A drive
        call reads it there and never from the receipt, which serve can rewrite. Said only by a
        monitor that is live: a run with no word is one whose drive calls have no sandbox to run
        under. Raises Unavailable when it cannot be said."""
        said = {"sandbox": [self.sandbox, "-f", self.drive_profile], "ledger": self.ledger}
        if not self.drive_beats:
            # Said only where none is made, so the word of the method that measures is as it was.
            said["beats"] = False
        try:
            write_kept(self.drive_wrap_path, json.dumps(said))
        except OSError as e:
            raise Unavailable("the monitor could not say what a drive call runs under, in %s, and a drive call"
                              " takes no other word for it: %s" % (self.drive_wrap_path, e))

    def _unsay_drive_wrap(self):
        """Take that word back for a monitor that did not start, whose serve runs under no sandbox.
        Never raises: one left half written is refused by every drive call that reads it."""
        try:
            os.unlink(self.drive_wrap_path)
        except OSError:
            pass

    def _open_stream(self, predicate):
        """Start the report stream on `predicate`, and the reader of it, and return the stream's
        process. Raises Unavailable when it could not be started."""
        if not os.access(self.log, os.X_OK):  # the watcher would say so too, but only once it had started
            raise Unavailable("the report stream %s could not start: it is not a program on this machine" % self.log)
        try:
            # Under STREAM_WATCHER, whose input is a pipe this process alone holds the write end of.
            self.proc = subprocess.Popen([sys.executable, "-I", "-S", "-c", STREAM_WATCHER, str(STREAM_STOP_S),
                                          self.log, "stream", "--style", "ndjson", "--predicate", predicate],
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.STDOUT, start_new_session=True)
        except OSError as e:
            raise Unavailable("the report stream %s could not start: %s" % (self.log, e))
        self.thread = threading.Thread(target=self._read, daemon=True)
        self.thread.start()
        return self.proc

    def _start(self):
        if sys.platform != "darwin":
            raise Unavailable("this machine runs %s, and the egress monitor is macOS's sandbox-exec, so nothing"
                              " here can see what the served app connects to" % sys.platform)
        if not os.access(self.sandbox, os.X_OK):
            raise Unavailable("%s is not on this machine, so the served app cannot run under the reporting"
                              " sandbox" % self.sandbox)
        # Every profile names the ledger's folder by its real path, so the folder is there first.
        try:
            os.makedirs(self.ledger_dir, mode=0o700, exist_ok=True)
        except OSError as e:
            raise Unavailable("the folder of this Mac's ledger of test connections, %s, could not be made, so no"
                              " profile can keep what the served app runs from writing there: %s" % (self.ledger_dir, e))
        self._write_profile(self.profile, profile_text(self.tag, self.ledger_dir))
        # Both profiles exist before anything is measured: a drive profile that cannot be written is
        # a monitor that cannot start, never a drive call run under serve's profile instead.
        self._write_profile(self.drive_profile, drive_profile_text(self.tag, self.ledger_dir))
        self.allowed_ips, self.unresolved = resolve(self.allow)
        if self.setup_allow is not None:
            # Serve's profile under setup's own tag: the shape every round of canaries proves, so
            # what it reports is what serve's does, and only the tag says whose a report is.
            self._write_profile(self.setup_profile, profile_text(self.setup_tag, self.ledger_dir))
            self.setup_allowed_ips, self.setup_unresolved = resolve(self.setup_allow)
        proc = self._open_stream(stream_predicate(self.tag))
        if not self._attached():
            raise Unavailable("the report stream showed no report at all within %ss, not even of the attach canary"
                              " the monitor fires first, so it cannot be shown to see this run's connections%s"
                              % (self.egress_s, self._stream_state()))
        # Before the first test connection, so every one of them is looked for in the kernel's log.
        self.kernel.start()
        # The first test connection goes BEFORE the first canary: on a Mac that withholds reports the
        # canary (whatever python runs this) could take every withheld one itself and leave none to see.
        self._start_beats()
        if not self._canary_seen():
            raise Unavailable("the report stream showed %s within %ss, so it cannot be shown to see this run's"
                              " connections%s" % (self._canary_gap("start"), self.egress_s, self._stream_state()))
        exited = proc.poll()
        if exited is not None:  # it reported the canary and then died: nothing would see serve
            raise Unavailable("the report stream exited with %s right after the start canary%s"
                              % (exited, self._stream_state()))
        self._say_drive_wrap()
        self.started_at = v.utc_now()
        self._event({"event": "started", "at": self.started_at})
        self._start_heartbeat()

    # -- reading ---------------------------------------------------------------------------------

    def _read(self):
        try:
            for raw in self.proc.stdout:
                line = raw.decode(errors="replace").strip()
                try:
                    ev = json.loads(line)
                except ValueError:
                    self.chatter = (self.chatter + [line[:200]])[-5:]
                    continue
                message = (ev.get("eventMessage") or "") if isinstance(ev, dict) else ""
                if not isinstance(message, str):
                    continue
                if message.startswith(KERNEL_SAYS):
                    # A line of the kernel's connection log. Its reader never raises: a line it
                    # cannot handle is its own reason to stand in for nothing, and the sandbox's
                    # reports go on being read.
                    self.kernel.line(message, ev.get("timestamp"))
                    continue
                m = REPORT.match(message)
                if not m:
                    continue
                # The kernel's own word says whether the connection was let through or refused, and
                # that word alone decides what the line is. The message is the one the rule of that
                # kind carries, and a line where the two disagree is nothing either profile is
                # written to produce. It is never dropped for that: what a compiled profile does
                # cannot be read off its text (see refusal_rule), so an `allow` under the refusal's
                # message is a connection that left, and it is counted as one.
                refused, tag = m.group(4) != "allow", m.group(6)
                mismatch = refused != tag.endswith(REFUSED)
                if tag == self.beat_tag:
                    # A test connection is reported only by the line the reporting rule is written
                    # to produce. A refusal under the beat's tag marks nothing, so that connection
                    # stays unreported and the run is unmeasured.
                    if not refused:
                        self._beat_reported(int(m.group(5)), int(m.group(1) or 1))
                    continue
                if tag.startswith(self.attach_tag + "-"):
                    # The same for the attach canary: only a report shows the stream attached.
                    if not refused:
                        with self.cond:
                            self.attach_seen.add(tag)
                            self.cond.notify_all()
                        self._event({"event": "attach", "at": v.utc_now(), "attach": tag})
                    continue
                if tag.startswith(self.canary_tag + "-"):
                    # A canary proves a profile only by the line that profile is written to produce,
                    # so the other line under its tag proves nothing: the round stays unfinished and
                    # the run is unmeasured. The ledger is told the same, under the key the
                    # connection was written there by when it was fired.
                    if not mismatch:
                        with self.cond:
                            self.canaries_seen.add(tag)
                            self.cond.notify_all()
                        self._event({"event": "canary", "at": v.utc_now(), "canary": tag})
                        self._ledger(tag[len(self.tag) + 1:], "seen")
                    continue
                if tag.startswith(self.drive_tag + "-"):
                    # A drive call's test connection, like the heartbeat's: only a report marks it.
                    if not refused:
                        self._ledger(tag[len(self.tag) + 1:], "seen")
                        self._event({"event": "drive-beat", "at": v.utc_now(), "beat": tag[len(self.tag) + 1:]})
                    continue
                if tag not in (self.tag, self.refused_tag, self.setup_tag):
                    continue
                pid, port = int(m.group(3)), int(m.group(5))
                rec = {"event": "refused" if refused else "report", "at": v.utc_now(), "pid": pid,
                       "process": m.group(2), "port": port, "count": int(m.group(1) or 1)}
                if tag == self.setup_tag:
                    # Under setup's profile. When the kernel wrote the line, by the line's own
                    # stamp, is what tells a connection made while setup ran from one a process
                    # setup left running made later (see _placed): null where no stamp can be read.
                    rec["by"], rec["t"] = "setup", stamp_time(ev.get("timestamp"), self.clock)
                if mismatch:
                    # Recorded by the kernel's word and marked, and judge() never calls it clean.
                    rec["mismatch"] = True
                if refused:
                    # Nothing to name: the connect never happened, so the process holds no socket for
                    # lsof to read. It is kept apart from the reports from here on.
                    with self.cond:
                        self.refusals.append(rec)
                    self._event(rec)
                    continue
                rec["addresses"], why, here = self._name(pid, port)
                if why:
                    rec["name_error"] = why
                if here:
                    # What the process held on that port to this machine itself. It is written into
                    # the record and excuses nothing (see _judge_reports).
                    rec["this_machine"] = here
                with self.cond:
                    self.reports.append(rec)
                self._event(rec)
        except Exception as e:
            # A line that could not be written into the record (a full disk) or read at all. The
            # reader stops, and a run whose reader stopped on an error never reads clean: before the
            # end round is whole that round is never seen, and after it judge() reads this.
            self.reader_error = "%s: %s" % (type(e).__name__, e)
        finally:
            with self.cond:
                self.stream_ended = True
                self.cond.notify_all()

    def _name(self, pid, port):
        """What `pid` holds open on `port`, read now, while the connection may be open: the remote
        addresses off this machine, why they could not be read (or None), and the loopback addresses,
        which are connections to this machine itself. A failure to read gives neither list."""
        said, why = self._lsof(pid)
        if why:
            return [], why, []
        return sorted(remote_addresses(said, port)), None, sorted(this_machine_addresses(said, port))

    def _lsof(self, pid):
        """The internet sockets `pid` holds now, as `lsof -F n` writes them, and why they could not be
        read (or None)."""
        try:
            r = subprocess.run([LSOF, "-a", "-n", "-P", "-p", str(pid), "-i", "-F", "n"],
                               capture_output=True, text=True, timeout=10, errors="replace")
        except (OSError, subprocess.TimeoutExpired) as e:
            return "", "lsof could not read the sockets of pid %d: %s" % (pid, e)
        # lsof exits 1 when the process holds no matching socket any more, which is an answer (the
        # connection closed first); anything else, or 1 with an error said, is a failure to read.
        if r.returncode not in (0, 1) or (r.returncode == 1 and r.stderr.strip()):
            return "", "lsof exited %d reading pid %d: %s" % (r.returncode, pid, r.stderr.strip()[-200:])
        return r.stdout, None

    def _name_exact(self, pid, local_port, port):
        """What the ONE socket of `pid` with `local_port` holds open to `port`, for a line of the
        kernel's connection log, which names both ports: the remote addresses off this machine, why
        they could not be read (or None), and the remote addresses that are this machine's own. A
        loopback address is one, and so is any address a socket here can be bound to (own_address):
        the kernel logs a connection to this Mac's own network address like any other, and the
        socket's two ends are what tell it apart."""
        said, why = self._lsof(pid)
        if why:
            return [], why, []
        away, here = set(), set()
        for local, host, ip in _sockets(said, port):
            if local != local_port:
                continue
            if ip is not None and (ip.is_loopback or own_address(ip)):
                here.add(str(ip))
            else:
                away.add(host if ip is None else str(ip))
        return sorted(away), None, sorted(here)

    def _event(self, obj):
        fd = open_shown(self.rdir, "egress.jsonl")
        try:
            os.write(fd, (json.dumps(obj) + "\n").encode("ascii", "strict"))
        finally:
            os.close(fd)

    # -- the canary ------------------------------------------------------------------------------

    def _fire_canary(self):
        """Run one round of canaries (CANARY_PARTS), each under a profile tagged for it alone, and
        return the messages the report stream must show for the round to count."""
        self.canaries_fired += 1
        base = "%s-%d" % (self.canary_tag, self.canaries_fired)
        self.canary_want = []
        for name, text, suffix, port, must, shown in CANARY_PARTS:
            tag = base + suffix
            message = tag + (REFUSED if must == "refused" else "")
            # Recorded as fired BEFORE it runs, under the message the report stream must show for it,
            # so its line can never arrive ahead of the record. Every connection of every round is
            # counted, not the round: a round whose first report came says nothing of its other two.
            with self.cond:
                self.canary_at[message] = time.monotonic()
                self.canary_part[message] = name
            self._event({"event": "canary-fired", "at": v.utc_now(), "canary": message, "part": name})
            self._write_profile(self.canary_profile, text(tag, self.ledger_dir))
            key = message[len(self.tag) + 1:]
            self._ledger(key, "fired")
            try:
                r = subprocess.run([self.sandbox, "-f", self.canary_profile, sys.executable, "-c", CANARY, str(port)],
                                   capture_output=True, text=True, timeout=CANARY_RUN_MAX_S, errors="replace")
            except (OSError, subprocess.TimeoutExpired) as e:
                # One that never ran is taken back, or every other run would read it as a report withheld.
                # One that ran and was cut off, or exited badly, may have connected, and stays as fired.
                if isinstance(e, OSError):
                    self._ledger(key, "unmade")
                raise Unavailable("the canary could not run under %s: %s" % (self.sandbox, e))
            out = r.stdout.split()
            if r.returncode != 0 or len(out) != 2 or out[0] not in ("passed", "refused") or not out[1].isdigit():
                raise Unavailable("the canary could not run under %s (exit %s): %s"
                                  % (self.sandbox, r.returncode, (r.stderr or r.stdout).strip()[-300:]))
            self._said_pid(key, out[1:])
            if out[0] != must:
                # The kernel did the opposite of what this profile is written to do, so nothing the
                # profiles of this run say about what is refused can be relied on here.
                if must == "refused":
                    raise Unavailable("%s did not refuse the canary's UDP connect to port %d under the refusal"
                                      " rule, so the one kind of connection a drive call's profile refuses cannot"
                                      " be shown to be refused here" % (self.sandbox, port))
                raise Unavailable("%s refused the canary's UDP connect to port %d under %s, which must refuse it"
                                  " nothing, so more would be refused here than the one connection chosen"
                                  % (self.sandbox, port, "serve's profile" if name == "serve"
                                     else "the profile of drive calls"))
            self.canary_want.append((shown, message))
        return [message for _, message in self.canary_want]

    def _canary_seen(self):
        """Fire rounds of canaries until every message of one round has arrived (its report under each
        profile and the record of its refused connection), the stream ends, or egress_s passes. Any
        round fired by THIS call counts once it is whole, so three lines that take longer than one
        retry to arrive on a loaded Mac are not thrown away; a round from an earlier call never does."""
        deadline = time.monotonic() + self.egress_s
        rounds = []
        while time.monotonic() < deadline:
            rounds.append(self._fire_canary())

            def whole():
                return any(all(message in self.canaries_seen for message in want) for want in rounds)
            with self.cond:
                self.cond.wait_for(lambda: whole() or self.stream_ended,
                                   timeout=max(0.0, min(CANARY_RETRY_S, deadline - time.monotonic())))
                if whole():
                    return True
                if self.stream_ended:
                    return False
        return False

    def _canary_gap(self, which):
        """What the last round of canaries was still waiting for, in the words of a reason."""
        with self.cond:
            missing = [shown for shown, message in self.canary_want if message not in self.canaries_seen]
        if len(missing) == len(self.canary_want):
            return "no report of the %s canary" % which
        return "the %s canary only in part, without %s," % (which, " or ".join(missing))

    def _stream_state(self):
        said = ""
        if self.reader_error:
            said = " (%s)" % self.unread()
        if self.proc is not None and self.proc.poll() is not None:
            said += " (the stream exited with %s and said: %s)" % (self.proc.returncode,
                                                                    "; ".join(self.chatter) or "nothing")
        return said

    # -- the attach canary (claude-config#3576) ---------------------------------------------------

    def _fire_attach(self):
        """Run one attach canary, /bin/bash as Apple signed it, under a profile tagged for it alone."""
        self.attach_fired += 1
        tag = "%s-%d" % (self.attach_tag, self.attach_fired)
        self._write_profile(self.attach_profile, profile_text(tag, self.ledger_dir))
        try:
            r = subprocess.run([self.sandbox, "-f", self.attach_profile, BASH, "-c", ATTACH_SAYING_PID],
                               capture_output=True, text=True, timeout=CANARY_RUN_MAX_S, errors="replace")
        except (OSError, subprocess.TimeoutExpired) as e:
            raise Unavailable("the attach canary could not run under %s: %s" % (self.sandbox, e))
        if r.returncode != 0:
            raise Unavailable("the attach canary could not run under %s (exit %s): %s"
                              % (self.sandbox, r.returncode, (r.stderr or r.stdout).strip()[-300:]))
        self._said_pid("attach-%d" % self.attach_fired, (r.stdout or "").split()[:1])
        return tag

    def _said_pid(self, key, said):
        """One of the monitor's own short programs said its pid: for this run's reader of the
        kernel's connection log, and in the ledger for every other run's, whose log shows the
        connection too. One that said none is a line that reader cannot rule out, which is its own
        reason to stand in for nothing."""
        if said and said[0].isdigit():
            self.kernel.own(int(said[0]))
            self._ledger(key + PID_SAID, "pid", pid=int(said[0]))

    def _attached(self):
        """Fire attach canaries until a report of one arrives, the stream ends, or egress_s passes."""
        deadline = time.monotonic() + self.egress_s
        while time.monotonic() < deadline:
            self._fire_attach()
            with self.cond:
                self.cond.wait_for(lambda: self.attach_seen or self.stream_ended,
                                   timeout=max(0.0, min(ATTACH_RETRY_S, deadline - time.monotonic())))
                if self.attach_seen:
                    return True
                if self.stream_ended:
                    return False
        return False

    # -- the beat program and its test connections (claude-config#3576) ---------------------------

    def _codesign(self, *args):
        try:
            return subprocess.run([self.codesign] + list(args), capture_output=True, text=True,
                                  timeout=CODESIGN_MAX_S, errors="replace")
        except (OSError, subprocess.TimeoutExpired) as e:
            raise Unavailable("%s could not run, so no program not signed by Apple could be made to test this"
                              " Mac's reports: %s" % (self.codesign, e))

    def _make_beat_program(self):
        """Copy /bin/bash into the run's own folder, sign the copy ad hoc and check that it is: only a
        program NOT signed by Apple is withheld, so a beat from any other would prove nothing."""
        try:
            os.makedirs(self.run_dir, mode=0o700, exist_ok=True)
            remove_beat_program(self.run_dir)  # one left by a start of this run that failed is closed to writes
            shutil.copyfile(BASH, self.beat_program)
            os.chmod(self.beat_program, 0o700)
        except OSError as e:
            raise Unavailable("%s could not be copied to make the beat program: %s" % (BASH, e))
        signed = self._codesign("--force", "--sign", "-", self.beat_program)
        if signed.returncode != 0:
            raise Unavailable("the copy of %s could not be signed ad hoc (%s exit %s: %s)"
                              % (BASH, self.codesign, signed.returncode,
                                 (signed.stderr or signed.stdout).strip()[-300:]))
        shown = self._codesign("--display", "--verbose=2", self.beat_program)
        said = (shown.stderr or "") + (shown.stdout or "")
        if shown.returncode != 0 or "Signature=adhoc" not in said:
            raise Unavailable("the copy of %s is not ad hoc signed, so its reports would not show whether this Mac"
                              " withholds any (%s exit %s said: %s)"
                              % (BASH, self.codesign, shown.returncode, " ".join(said.split())[-300:]))
        try:
            # Closed to every later write, as the profiles are (write_kept): the pid this program
            # prints is written to the ledger.
            os.chmod(self.beat_program, 0o500)
        except OSError as e:
            raise Unavailable("the beat program %s could not be closed to writes: %s" % (self.beat_program, e))

    def _beat_argv(self):
        return [self.sandbox, "-f", self.beat_profile, self.beat_program, "-c", BEAT_LOOP]

    def _start_beats(self):
        """Make the beat program, start it and have it make the first test connection. Never raises:
        a failure is the run's reason for reading unmeasured, and serve still runs under the
        reporting sandbox, so a connection that IS seen still reads not-clean."""
        try:
            self.measured_since = self.clock()
            self._prune_ledgers()
            self._make_beat_program()
            self._write_profile(self.beat_profile, profile_text(self.beat_tag, self.ledger_dir))
            self.beat_err = os.fdopen(open_shown(self.rdir, "egress-beat.err"), "ab")
            proc = subprocess.Popen(self._beat_argv(), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=self.beat_err, start_new_session=True, bufsize=0)
            self.beat_proc = proc
            self.kernel.beats_by(proc.pid)
            self._beat()
            self.kernel.calibrate()
            exited = proc.poll()
            if exited is not None:  # it answered once and left: nothing would make the run's other test connections
                raise Unavailable("the beat program ended by itself (%s) right after its first test connection%s"
                                  % (exit_words(exited), self._beat_stderr()))
        except Unavailable as e:
            self._beats_failed(str(e))
        except Exception as e:  # any other fault is a reason too, never a crashed supervisor
            self._beats_failed("the beat program could not be started: %s: %s" % (type(e).__name__, e))

    def _beats_failed(self, why):
        if self.beat_failure is None:
            self.beat_failure = why
            try:
                self._event({"event": "beat-failed", "at": v.utc_now(), "why": why})
            except OSError:
                pass
        self._end_beat_program()

    def _beat(self):
        """Have the beat program make one test connection. It is recorded as made BEFORE the program
        is told, so its report can never arrive ahead of the record. Raises Unavailable when the
        connection was not made: its record is then taken out of this monitor's own count, and the
        ledger says it failed, since the other runs must still count an attempt that may have connected."""
        with self.beat_lock:
            proc = self.beat_proc
            if proc is None:
                raise Unavailable("the beat program is not running")
            with self.cond:
                n = len(self.beats) + 1
                rec = {"beat": n, "port": BEAT_PORT + 1 + (n - 1) % BEAT_PORTS, "at": v.utc_now(),
                       "t": time.monotonic(), "seen": False}
                self.beats.append(rec)
                self.cond.notify_all()
            self._ledger("beat-%d" % n, "fired")
            try:
                os.write(proc.stdin.fileno(), b"%d\n" % rec["port"])
                answer = self._beat_answer(proc)
                if answer != "%d 0" % rec["port"]:
                    raise Unavailable("the beat program could not make its test connection (it answered %r%s)"
                                      % (answer, self._beat_stderr()))
            except (OSError, ValueError) as e:
                self._unbeat(rec)
                ended = self._beat_exit(proc, BEAT_EXIT_S)
                raise Unavailable("the beat program could not be told to make a test connection: %s%s%s"
                                  % (e, " (it had ended, %s)" % ended if ended else "", self._beat_stderr()))
            except Unavailable:
                self._unbeat(rec)
                raise
            self._event({"event": "beat-fired", "at": rec["at"], "beat": n, "port": rec["port"]})

    def _unbeat(self, rec):
        with self.cond:
            self.beats.remove(rec)
        # The program may have been told and may have tried, so the other runs still count it.
        self._ledger("beat-%d" % rec["beat"], "failed")

    def _beat_answer(self, proc):
        """The beat program's one line of answer, waited for on its pipe and never past BEAT_RUN_MAX_S."""
        fd, buf, deadline = proc.stdout.fileno(), b"", time.monotonic() + BEAT_RUN_MAX_S
        while b"\n" not in buf:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([fd], [], [], left)[0]:
                raise Unavailable("the beat program gave no answer within %ss%s" % (BEAT_RUN_MAX_S, self._beat_stderr()))
            chunk = os.read(fd, 64)
            if not chunk:
                # Its output closed. The status is waited for, briefly and never past this answer's
                # limit, so the reason says how it ended and not that it had not quite ended yet.
                ended = self._beat_exit(proc, min(BEAT_EXIT_S, max(0.0, deadline - time.monotonic())))
                raise Unavailable("the beat program %s%s" % ("ended (%s)" % ended if ended else
                                                             "closed its output without ending", self._beat_stderr()))
            buf += chunk
        return buf.split(b"\n", 1)[0].decode(errors="replace").strip()

    def _beat_exit(self, proc, within):
        """How the beat program ended, in words, or None when it is still running after `within` s."""
        try:
            return exit_words(proc.wait(timeout=within))
        except subprocess.TimeoutExpired:
            return None

    def _beat_stderr(self):
        said = shown_tail(self.rdir, "egress-beat.err")
        return ", and said: " + said if said else ""

    def _beat_reported(self, port, count):
        """Mark the oldest unreported test connection on `port` as reported, `count` of them when the
        kernel collapsed repeats. A report for a connection this monitor never made marks nothing."""
        hit = []
        with self.cond:
            for b in self.beats:
                if len(hit) == count:
                    break
                if b["port"] == port and not b["seen"]:
                    b["seen"] = True
                    hit.append(b["beat"])
            self.cond.notify_all()
        for n in hit:
            self._event({"event": "beat", "at": v.utc_now(), "beat": n, "port": port})
            self._ledger("beat-%d" % n, "seen")
        if not hit:
            self._event({"event": "beat-unknown", "at": v.utc_now(), "port": port})

    def _start_heartbeat(self):
        if self.beat_failure or self.beat_proc is None:
            return
        self.beat_stop.clear()
        self.beat_thread = threading.Thread(target=self._heartbeat, daemon=True)
        self.beat_thread.start()

    def _heartbeat(self):
        """One test connection about every BEAT_EVERY_S until stopped. The first that cannot be made
        ends it with the reason: a heartbeat that died is never a heartbeat that saw nothing wrong.
        After each, the reader of the kernel's connection log looks at this Mac's IPv6 routes."""
        while not self.beat_stop.wait(BEAT_EVERY_S):
            try:
                self._beat()
            except Unavailable as e:
                self._beats_failed(str(e))
                return
            except Exception as e:
                self._beats_failed("the heartbeat failed: %s: %s" % (type(e).__name__, e))
                return
            if self.kernel.began:
                self.kernel.round()

    def _stop_heartbeat(self):
        self.beat_stop.set()
        t = self.beat_thread
        if t is not None and t is not threading.current_thread():
            t.join(timeout=BEAT_JOIN_S)

    def _last_beat(self):
        """Stop the heartbeat and make one more test connection, after serve is gone."""
        self._stop_heartbeat()
        self.beat_now()

    def serve_started(self, pid):
        """Serve's own process, which leads its process group: the reader of the kernel's connection
        log ties a line to the run by it."""
        self.kernel.serve(pid)

    def look(self):
        """Look at the whole process table now, right before something of the run is ended
        (Kernel.look). Never raises."""
        self.kernel.look()

    def still_running(self):
        """The processes the run started that are there now, for the stop to end (Kernel.still_running).
        Raises Unavailable where the process table was not read for the whole run."""
        try:
            return self.kernel.still_running()
        finally:
            self.mark_unread = self.kernel.mark_unread

    def setup_started(self, pid):
        """Setup's own process, which leads its process group, and the moment it was started: the
        reader of the kernel's connection log ties a line to setup by it."""
        self.setup = {"pid": pid, "started_at": v.utc_now(), "ended": None, "ended_at": None, "failure": None,
                      "open": None, "open_failure": None}
        self.kernel.setup(pid)

    def setup_ended(self, failure=None):
        """Setup is over: its command was collected and what was left of its process group ended.
        `failure` is why it did not run to its end, in words, or None when its command exited 0.
        From this moment a connection under setup's profile is judged as the app's (see _placed).
        The moment is read after setup's command is known to have gone and never before, so a
        connection it made cannot fall after it, and only once the stream has shown a test
        connection made after setup had gone, or SETUP_SETTLE_S has passed (_settle_setup). The caller
        starts serve after this returns, so nothing of the served app runs before the moment.
        Never raises."""
        if self.setup is None:
            return
        try:
            settled = self._settle_setup()
        except Exception as e:
            settled = "the wait for a test connection made after setup failed: %s: %s" % (type(e).__name__, e)
        self.setup.update(ended=self.clock(), ended_at=v.utc_now(), failure=failure)
        self.kernel.setup_end()
        try:
            # The moment itself, beside the reports it is compared with, so the log alone shows
            # which side of setup's end each report fell on.
            self._event({"event": "setup-ended", "at": self.setup["ended_at"], "t": self.setup["ended"],
                         "pid": self.setup["pid"], "started_at": self.setup["started_at"], "failure": failure,
                         "settled": settled})
        except Exception as e:
            said = "its end could not be written to egress.jsonl: %s: %s" % (type(e).__name__, e)
            self.setup["failure"] = said if failure is None else "%s; %s" % (failure, said)
        try:
            # Again, as the app's hosts are resolved again at the end: a registry answers from more
            # addresses than one lookup names.
            more, unresolved = resolve(self.setup_allow or ())
            self.setup_allowed_ips = dict(self.setup_allowed_ips, **more)
            self.setup_unresolved = sorted(set(self.setup_unresolved) | set(unresolved))
        except Exception as e:
            self.setup_unresolved = sorted(set(self.setup_unresolved) | {"(%s: %s)" % (type(e).__name__, e)})
        # Listed after the moment above and never before it. Every report placed before the moment
        # is of a connection opened by then, so any of them a process still holds is in a listing taken now,
        # while a connection opened between an earlier listing and the moment would be placed
        # before the moment and be in no listing. One opened after the moment is judged as the
        # app's whatever this holds. The caller starts serve after this returns.
        began = time.monotonic()
        try:
            self.setup["open"] = list(self.open_sockets())
        except Unavailable as e:
            self.setup["open_failure"] = str(e)
        except Exception as e:
            self.setup["open_failure"] = "the open connections could not be listed: %s: %s" % (type(e).__name__, e)
        try:
            self._event(dict(self._open_connections(self.setup_allowed_ips, self.allowed_ips),
                             event="setup-open-connections", at=v.utc_now(),
                             took_s=round(time.monotonic() - began, 3)))
        except Exception as e:
            # A listing with no record of it is not one a verdict may rest on.
            self.setup.update(open=None, open_failure="the listing of open connections could not be written to"
                                                      " egress.jsonl: %s: %s" % (type(e).__name__, e))
            self._open_connections(self.setup_allowed_ips, self.allowed_ips)

    def _open_connections(self, setup_ips, allowed_ips):
        """What the listing taken when setup had ended came to, for the receipt and for judging:
        `state` (`taken`, `failed`, or `not-taken` where setup never was over), `why` it is not
        taken, how many `sockets` it held, and `held`: each socket in it whose remote address is
        on setup's list and not on the app's, with the process holding it. Setup's hosts excuse
        no address that is held, and with no listing they excuse nothing alone (_judge_reports).
        Only those sockets are named: the rest are other programs' own business."""
        s = self.setup
        if s is None or (s["open"] is None and not s["open_failure"]):
            out = {"state": "not-taken", "sockets": None, "held": [],
                   "why": "no listing of open connections was taken, since setup %s"
                          % ("was never run" if s is None else "was never told to have ended")}
        elif s["open_failure"]:
            out = {"state": "failed", "why": s["open_failure"], "sockets": None, "held": []}
        else:
            held = [{key: o[key] for key in ("process", "pid", "port", "protocol", "address")} for o in s["open"]
                    if o["address"] in setup_ips and o["address"] not in allowed_ips]
            out = {"state": "taken", "why": None, "sockets": len(s["open"]),
                   "held": sorted(held, key=lambda h: (h["address"], h["pid"], h["port"], h["protocol"]))}
        self.setup_open = out
        return out

    def _settle_setup(self):
        """Have one test connection made and wait until its report has been read, no longer than
        SETUP_SETTLE_S. Returns what came of it, in words, or None where no beat program runs and
        there is nothing to wait for. A test connection that is never reported is the run's own
        reason for reading unmeasured, as any other is; nothing is decided here."""
        if self.beat_proc is None:
            return None
        with self.cond:
            before = len(self.beats)
        self.beat_now()
        deadline = time.monotonic() + SETUP_SETTLE_S
        with self.cond:
            while True:
                mine = self.beats[before:before + 1]
                if not mine:
                    return "no test connection could be made after setup"
                if mine[0]["seen"]:
                    return "a test connection made after setup was reported"
                left = deadline - time.monotonic()
                if left <= 0:
                    return "a test connection made after setup was not reported within %ss" % SETUP_SETTLE_S
                self.cond.wait(left)

    def _placed(self, report):
        """When a report was made. None: under serve's profile or the profile of drive calls, and
        judged against the app's hosts. `during`: under setup's profile and written by the kernel
        no later than setup was over, or in a run whose setup never was over; which hosts excuse
        it is said by what was still open when setup had ended (_judge_reports). `after`: written
        once setup was over, by a process setup left running, and judged against the app's.
        `unknown`: the line carried no time, or the run started no setup, and the run is never
        clean beside it (setup_gap)."""
        if report.get("by") != "setup":
            return None
        if self.setup is None or report.get("t") is None:
            return "unknown"
        return "after" if self.setup["ended"] is not None and report["t"] > self.setup["ended"] else "during"

    def setup_gap(self):
        """Why what setup did keeps the run from reading clean, or None. A project that sets up
        reads clean only where setup was started, was told to have ended, and ended well: serve is
        started after nothing else, so any other run measured nothing of the served app. And a
        report under setup's profile that cannot be placed before setup's end is told from one
        made after it by nothing, in any run."""
        with self.cond:
            unplaced = sum(r["count"] for r in self.reports if self._placed(r) == "unknown")
        said = []
        s = self.setup
        if self.setup_allow is not None:
            if s is None:
                said.append("setup (commands.setup) was never run, and serve is started only once setup has run to"
                            " its end, so the run measured nothing of the served app")
            elif s["ended"] is None:
                said.append("setup (commands.setup, process %d) was started and the monitor was never told that it had"
                            " ended, so nothing shows serve was started after setup was over" % s["pid"])
            elif s["failure"]:
                said.append("setup (commands.setup) did not run to its end: %s. Serve is not started after a setup"
                            " that did not, so the run measured nothing of the served app" % s["failure"])
        if unplaced:
            said.append("%d connection%s reported under setup's profile %s, so %s cannot be told from a connection made"
                        " after setup had ended and setup's own hosts excuse nothing of %s"
                        % (unplaced, "" if unplaced == 1 else "s",
                           "in a run that started no setup" if s is None else "carried no time this monitor could read",
                           "it" if unplaced == 1 else "they", "it" if unplaced == 1 else "them"))
        return "; and ".join(said) or None

    def setup_field(self):
        """What the receipt records of setup: whether it ran to its end, the hosts it was judged
        against, and what the listing of open connections taken at its end came to
        (_open_connections)."""
        s = self.setup
        state = ("not-run" if s is None else "running" if s["ended"] is None else
                 "failed" if s["failure"] else "ended")
        return {"state": state, "why": s and s["failure"], "allowed_hosts": self.setup_allow,
                "allowed_unresolved": self.setup_unresolved,
                "open_connections": self.setup_open or self._open_connections(self.setup_allowed_ips, self.allowed_ips),
                "pid": s and s["pid"],
                "started_at": s and s["started_at"], "ended_at": s and s["ended_at"]}

    def beat_now(self):
        """One more test connection, at a moment of the supervisor's choosing: right before it starts
        serve and right after, since serve's first connections could otherwise all fall between two
        beats of the heartbeat (claude-config#3576). Never raises: one that cannot be made is the
        run's reason for reading unmeasured."""
        if self.failure or self.beat_failure:
            return
        try:
            self._beat()
        except Unavailable as e:
            self._beats_failed(str(e))
        except Exception as e:
            self._beats_failed("a test connection could not be made: %s: %s" % (type(e).__name__, e))

    # -- this Mac's ledger (claude-config#3576) ---------------------------------------------------

    def _ledger(self, key, event, why=None, pid=None):
        """Write one line of this run's ledger. Never raises: a line that could not be written is a
        reason the run reads unmeasured, since its drive calls and the other runs read nothing else."""
        try:
            ledger_write(self.ledger, key, event, why, self.clock, pid)
        except OSError as e:
            if self.ledger_failure is None:
                self.ledger_failure = "%s could not be written: %s" % (self.ledger, e)

    def _prune_ledgers(self):
        """Remove the file of every run whose last line is older than LEDGER_KEPT_S, which no run still
        measuring can need: a run's file is written for as long as it measures. Then remove every
        other run's own folder (run_folder) that is as old and has no such file left: a run that is
        starting has made its folder and not yet written a line. Never raises."""
        try:
            files = ledger_files(self.ledger_dir)
            folders = run_folders(self.ledger_dir)
        except FileNotFoundError:
            return  # no run has written here yet
        except OSError as e:
            files, folders, failed = [], [], e
        else:
            failed = None
        for _, path in files:
            try:
                if os.path.getmtime(path) < self.clock() - LEDGER_KEPT_S:
                    os.unlink(path)
            except FileNotFoundError:
                continue  # another monitor removed the same file first
            except OSError as e:
                failed = e
        for rid, path in folders:
            try:
                if (path != self.run_dir and not os.path.lexists(os.path.join(self.ledger_dir, rid + ".jsonl"))
                        and os.lstat(path).st_mtime < self.clock() - LEDGER_KEPT_S):
                    shutil.rmtree(path)
            except FileNotFoundError:
                continue  # another monitor removed the same folder first
            except OSError as e:
                failed = e
        if failed is not None:
            try:
                self._event({"event": "ledger-prune-failed", "at": v.utc_now(), "why": str(failed)})
            except OSError:
                pass

    def _read_ledgers(self):
        """Read what this run cannot see for itself, waiting for a report still outstanding there no
        longer than SETTLE_S after it was asked for, as _settle does for this monitor's own: the
        test connections made around this run's drive calls, and those every other run made while
        this one measured, since one limit on reports serves them all."""
        until = self.clock()
        while True:
            found, wait = self._ledger_state(until)
            if wait <= 0:
                break
            self.nap(min(LEDGER_POLL_S, wait))
        self.ledger_found = found

    def _ledger_state(self, until):
        """One reading of the ledger: what it shows, and how many seconds the latest report still
        outstanding in it may yet take (0 or less when nothing is awaited). Another run's test
        connection counts when it was made between this run's first and `until`."""
        drive = {"fired": 0, "reported": 0, "unmade": 0, "unclosed": 0, "failure": None}
        others = {"runs": 0, "unreported": 0, "from": [], "failure": None}
        found = {"drive": drive, "others": others, "failure": None}
        now, due, closed = self.clock(), [], 0
        since = until if self.measured_since is None else self.measured_since
        folder = os.path.dirname(self.ledger)
        try:
            files = ledger_files(folder)
        except FileNotFoundError:
            files = []
        except OSError as e:
            files, others["failure"] = [], "%s could not be listed: %s" % (folder, e)
        for rid, path in files:
            mine = path == self.ledger
            try:
                if not mine and os.path.getmtime(path) < since - LEDGER_SLACK_S:
                    continue  # its last line was written before this run began to measure
                recs = ledger_read(path)
            except FileNotFoundError:
                continue
            except (OSError, ValueError) as e:
                # A line caught half written reads like a broken file, so it is read again until
                # SETTLE_S has passed before it is called unreadable.
                why = "%s could not be read: %s" % (path, e)
                if mine:
                    found["failure"] = why
                else:
                    others["failure"] = why
                due.append(until + SETTLE_S)
                continue
            if mine:
                for key, r in recs.items():
                    if not key.startswith("drive-"):
                        continue  # its own beats and canaries are counted as they arrive, in withheld
                    drive["fired"] += 1
                    closed += key.endswith("-after")
                    if r["end"] == "seen":
                        drive["reported"] += 1
                    elif r["end"] in ("unmade", "failed"):
                        drive["unmade"] += 1
                        drive["failure"] = r["why"] or "no reason was recorded"
                    else:
                        due.append(r["fired"] + SETTLE_S)
                    if key.endswith("-before") and key[:-len("before")] + "after" not in recs:
                        drive["unclosed"] += 1
                        due.append(r["fired"] + SETTLE_S)
                continue
            during = [r for r in recs.values() if since <= r["fired"] <= until]
            unreported = [r for r in during if r["end"] in (None, "failed")]
            others["runs"] += bool(during)
            if unreported:
                others["unreported"] += len(unreported)
                others["from"] = (others["from"] + [rid])[:UNREPORTED_KEPT]
                due += [r["fired"] + SETTLE_S for r in unreported if r["end"] is None]
        # Every drive call the harness logged as ended must have a test connection after it here:
        # one whose harness could not write to the ledger would otherwise leave no trace of that.
        # A call can be short both ways, in the log with only its first test connection here, so
        # the larger count is taken and never the sum.
        try:
            with open(self.drives, errors="replace") as f:
                drive["unclosed"] = max(drive["unclosed"], sum(1 for line in f if line.strip()) - closed)
        except FileNotFoundError:
            pass  # no drive call has ended in this run
        except OSError as e:
            found["failure"] = "%s could not be read: %s" % (self.drives, e)
        # Nothing is awaited past SETTLE_S after `until`, which is what finish_budget_s allows for.
        return found, min(max(due, default=now), until + SETTLE_S) - now

    def _settle(self):
        """Wait for every report still outstanding, on the condition, and for none of them longer than
        SETTLE_S after it was asked for: a report that is merely late must not read as withheld."""
        with self.cond:
            while not self.stream_ended:
                waiting = [b["t"] for b in self.beats if not b["seen"]]
                waiting += [t for message, t in self.canary_at.items() if message not in self.canaries_seen]
                if not waiting:
                    return
                left = max(waiting) + SETTLE_S - time.monotonic()
                if left <= 0:
                    return
                self.cond.wait(timeout=left)

    def _end_beat_program(self):
        """End the beat program by closing its input, read how it ended, and remove its copy. Never
        raises. A program that had ended before it was told to, that exited non zero, or that had to
        be killed, is a reason the run reads unmeasured (see _beat_ended)."""
        proc, self.beat_proc = self.beat_proc, None
        if proc is not None:
            early = proc.poll()  # not None: it ended by itself, before its input was closed
            try:
                proc.stdin.close()
            except OSError:
                pass
            killed = False
            try:
                status = proc.wait(timeout=BEAT_STOP_S)
            except subprocess.TimeoutExpired:
                killed = True
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass
                status = proc.wait()
            try:
                proc.stdout.close()
            except OSError:
                pass
            self._beat_ended(early, status, killed)
        err, self.beat_err = self.beat_err, None
        if err is not None:
            try:
                said_nothing = os.fstat(err.fileno()).st_size == 0
                err.close()
                if said_nothing:  # leave no empty file in every receipt
                    remove_shown(self.rdir, "egress-beat.err")
            except OSError:
                pass
        left = remove_beat_program(self.run_dir)
        if left:
            try:
                self._event({"event": "beat-program-left", "at": v.utc_now(), "why": left})
            except OSError:
                pass

    def _beat_ended(self, early, status, killed):
        """Record how the beat program ended, and make a bad ending the run's reason for reading
        unmeasured when nothing has failed already. Never raises.

        The exit status comes from the system, not from the program's own answers, so it is the one
        word about the program that the program cannot get wrong (L345). The program is written to
        run until its input closes and then exit 0. One that ended by itself made no test connection
        for the rest of the run, and after the last one nothing else would ever say so; one that
        exited non zero or had to be killed did not do what it was written to do, so its answers are
        not vouched for. The verdict rests on beat_failure, never on the log line being written."""
        why = None
        if early is not None:
            why = "the beat program ended by itself (%s) before the run was over" % exit_words(early)
        elif killed:
            why = "the beat program did not end within %ss of its input closing and was killed" % BEAT_STOP_S
        elif status != 0:
            why = "the beat program ended badly (%s) when its input closed" % exit_words(status)
        if why:
            why += self._beat_stderr()
        failed_now = why is not None and self.beat_failure is None
        if failed_now:
            self.beat_failure = why
        try:
            self._event({"event": "beat-ended", "at": v.utc_now(), "exit": status, "early": early is not None,
                         "killed": killed})
            if failed_now:
                self._event({"event": "beat-failed", "at": v.utc_now(), "why": why})
        except OSError:
            pass

    def _stop_beats(self):
        """Stop the heartbeat and the beat program, and remove the program's copy. Never raises."""
        self._stop_heartbeat()
        self._end_beat_program()

    # -- stopping --------------------------------------------------------------------------------

    def stop_stream(self):
        """Stop the report stream, and read and keep how it ended (claude-config#3663): its status,
        whether it had ended by itself before it was stopped, and whether it had to be killed. The
        first stop's reading is kept; finish() stops it again in its finally."""
        if self.proc is None:
            return
        early = self.proc.poll()  # not None: it had ended by itself, or an earlier stop ended it
        status, killed = early, False
        if early is None:
            try:
                os.killpg(self.proc.pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError):
                pass
            try:
                status = self.proc.wait(timeout=STREAM_STOP_S)
            except subprocess.TimeoutExpired:
                killed = True
                try:
                    os.killpg(self.proc.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass
                status = self.proc.wait()
        tie = getattr(self.proc, "stdin", None)  # STREAM_WATCHER's input, kept open until the stream has ended
        if tie is not None:
            try:
                tie.close()
            except OSError:
                pass
        if self.stream_exit is None:
            self.stream_exit = {"exit": status, "early": early is not None, "killed": killed}
            try:
                self._event(dict({"event": "stream-ended", "at": v.utc_now()}, **self.stream_exit))
            except OSError:
                pass
        if self.thread is not None:
            self.thread.join(timeout=STREAM_STOP_S)

    def finish(self):
        """Fire the end canary, stop the stream and return the receipt's egress field. Never raises,
        and always stops the stream."""
        try:
            if self.failure:
                return self.field("unmeasured", self.failure)
            if self.started_at is None:
                return self.field("unmeasured", "the run stopped before the egress monitor had proved it could see")
            self._last_beat()
            try:
                ended = self._canary_seen()
            except Unavailable as e:
                return self.field("unmeasured", "the end of the run could not be proved: %s" % e)
            if not ended:
                return self.field("unmeasured", "the report stream showed %s within %ss, so connections made or"
                                  " refused late in the run may be missing%s"
                                  % (self._canary_gap("end"), self.egress_s, self._stream_state()))
            self._settle()
            self.kernel.settle()
            self._read_ledgers()
            self._stop_beats()
            self.stop_stream()
            # After the stream has ended, so the kernel's count of skipped lines is read once every
            # line of the run has been.
            self.kernel.close()
            return self.judge()
        except Exception as e:
            return self.field("unmeasured", "the egress monitor failed while finishing: %s: %s" % (type(e).__name__, e))
        finally:
            self._stop_beats()
            self.stop_stream()
            self.kernel.close()

    # -- the verdict -----------------------------------------------------------------------------

    def field(self, verdict, why, destinations=(), unnamed=(), refused=()):
        with self.cond:
            beats = [dict(b) for b in self.beats]
            attach_seen = len(self.attach_seen)
        unreported = [b for b in beats if not b["seen"]]
        # Only a project that sets up has the key, so a run of any other reads as it always did.
        setup = {} if self.setup_allow is None else {"setup": self.setup_field()}
        return {**setup,
                "verdict": verdict, "why": why, "method": MEASURE, "monitor": MONITOR, "allowed_hosts": self.allow,
                "allowed_unresolved": self.unresolved, "measured_from": self.started_at,
                "measured_to": v.utc_now() if verdict != "unmeasured" else None,
                "destinations": list(destinations), "unnamed": list(unnamed), "refused": list(refused),
                # What the monitor asked this Mac to report and what came back (claude-config#3576),
                # so a run can be judged again later from its receipt alone.
                "attach": {"fired": self.attach_fired, "seen": attach_seen},
                "canaries": self.canaries(),
                "beats": {"fired": len(beats), "reported": len(beats) - len(unreported),
                          "unreported": [{"beat": b["beat"], "at": b["at"]} for b in unreported[:UNREPORTED_KEPT]],
                          "failure": self.beat_failure},
                # What this Mac's ledger showed: the test connections made around this run's drive
                # calls, and those of the other runs that measured while this one did.
                "ledger": {"drive_beats": dict(self.ledger_found["drive"]),
                           "other_runs": dict(self.ledger_found["others"]),
                           "failure": self.ledger_failure or self.ledger_found["failure"]},
                "processes": self.kernel.processes(),
                # What the kernel's own connection log showed (claude-config#5236), and whether it
                # stood in for sandbox reports that were lost.
                "kernel": self.kernel.field()}

    def refused(self):
        """What the sandbox refused, one entry per process name, port and `mismatch`. `mismatch` says
        the kernel's line carried the message of the reporting rule, which refuses nothing, and not
        the refusal's. `by_the_rule` says whether the entry is what the one refusal rule produces
        (the helper browser, REFUSED_PORT, under the refusal's message); the log line holds nothing
        more to check it against, and an entry that is not is never clean."""
        with self.cond:
            refusals = list(self.refusals)
        return refused_entries(refusals, lambda r: r["process"] == HELPER_BROWSER and r["port"] == REFUSED_PORT)

    def canaries(self):
        """What the canaries asked this Mac to report and what came back, counted by connection: the
        rounds fired, the connections fired in them (len(CANARY_PARTS) to a whole round), how many of
        those the report stream showed, and the ones it never showed by part. A line under a
        canary's tag for a connection this monitor never fired counts for nothing."""
        with self.cond:
            unseen = [self.canary_part[message] for message in self.canary_at if message not in self.canaries_seen]
            fired = len(self.canary_at)
        return {"rounds": self.canaries_fired, "fired": fired, "seen": fired - len(unseen),
                "unseen": {part[0]: unseen.count(part[0]) for part in CANARY_PARTS}}

    def withheld(self):
        """Why finding nothing would prove nothing, in words, or None when every report this monitor
        asked for arrived. One missing report is enough: the rule rests on no count and no timing."""
        reports, rest = self._gaps()
        return "; and ".join(reports + rest) or None

    def _gaps(self):
        """The reasons of withheld(), in two lists. First those that say only that a report this Mac
        was asked for never arrived, which is the one gap the kernel's connection log can stand in
        for (see judge). Then every other: the monitor could not make its test connections, or
        could not keep or read its record of them, and no other log makes up for that."""
        with self.cond:
            fired = len(self.beats)
            unreported = sum(1 for b in self.beats if not b["seen"])
        canaries = self.canaries()
        unseen = canaries["fired"] - canaries["seen"]
        reports, said = [], []
        missing = []
        if unreported:
            missing.append("%d of the %d test connections the monitor made from a program not signed by Apple"
                           % (unreported, fired))
        if unseen:
            missing.append("%d of the %d canary connections, %s," % (unseen, canaries["fired"], " and ".join(
                "%d %s" % (n, CANARY_UNSEEN[name]) for name, n in canaries["unseen"].items() if n)))
        drive, others = self.ledger_found["drive"], self.ledger_found["others"]
        lost = drive["fired"] - drive["reported"] - drive["unmade"]
        if lost:
            missing.append("%d of the %d test connections made around drive calls" % (lost, drive["fired"]))
        if others["unreported"]:
            missing.append("%d that other verification runs on this Mac made meanwhile" % others["unreported"])
        if missing:
            reports.append("this Mac did not report every connection it was asked to report during the run (%s"
                           " never reported)" % " and ".join(missing))
        if others["unreported"]:
            reports.append("the limit on reports is one for the whole Mac, so a report withheld from another run could"
                           " as well have been this run's")
        if drive["unmade"]:
            said.append("a test connection around a drive call could not be made: " + drive["failure"])
        if drive["unclosed"]:
            said.append("%d drive call%s had no test connection after %s: the drive helper was still running when the"
                        " run ended, its harness was killed, or the harness wrote nothing to the ledger"
                        % (drive["unclosed"], "" if drive["unclosed"] == 1 else "s",
                           "it" if drive["unclosed"] == 1 else "them"))
        if others["failure"]:
            said.append("the record another verification run on this Mac kept of its test connections could not be"
                        " read, so nothing shows whether a report was withheld from it during this run: "
                        + others["failure"])
        ledger_failure = self.ledger_failure or self.ledger_found["failure"]
        if ledger_failure:
            said.append("the monitor could not record its test connections for its drive calls and the other runs on"
                        " this Mac to read, or could not read them back: " + ledger_failure)
        if self.beat_failure:
            said.append("the monitor could not check that this Mac reports every connection: " + self.beat_failure)
        elif not fired:
            said.append("the monitor made no test connection, so nothing shows that this Mac reports every"
                        " connection")
        return reports, said

    def unread(self):
        """Why the record may be short of lines the report stream carried, in words, or None. The
        reader stops at the first line it cannot read or cannot write into the record, whenever in
        the run that is, and every line after it is lost."""
        if self.reader_error:
            return ("the reader of the report stream stopped on an error, so the record is incomplete: %s"
                    % self.reader_error)
        return None

    def judge(self):
        """The verdict over the reports that arrived, and never clean when one the monitor asked for
        did not, unless the kernel's connection log was read whole for the run and stands in for
        it, or when the reader stopped on an error, or when a line of the kernel's log that may be
        the drive helper's was judged by nobody (Kernel.unjudged). The end round being
        whole does not excuse a reader that stopped after it: the lines it never read are missing
        all the same. A connection that was seen outside the allowed hosts is still not-clean: what
        was seen is never downgraded by what was not."""
        # Asked before the reports are read: a reader that ends between the two has written all of
        # its lines by the time they are read, and one asked about afterwards may not have.
        lost = self.unread()
        self.kernel.stood_in = False
        out = self._judge_reports()
        reports, rest = self._gaps()
        gap = "; and ".join(reports + rest) or None
        # A line of the kernel's log that may be the drive helper's and that nothing judged, which
        # holds whatever was reported: the run is never clean beside it.
        unjudged = self.kernel.unjudged()
        # A setup that did not run to its end, or a report under its profile that nothing places
        # before its end (claude-config#5343): no other log makes up for either.
        unset = self.setup_gap()
        if lost is None and gap is None and unjudged is None and unset is None:
            return out
        said = "; and ".join(why for why in (lost, gap, unjudged, unset) if why)
        if out["verdict"] == "not-clean":
            out["why"] += ". And there may have been more: " + said
            return out
        # The one thing the kernel's connection log stands in for (claude-config#5236): reports this
        # Mac was asked for and never wrote, when nothing else is short. The log must have been read
        # for the whole run with no line skipped and every line in it tied to the run or ruled out,
        # on a macOS version whose reading lost no line in bursts under load (Kernel.gap), and what
        # it shows of the run is already judged above, so a connection in it that no report covers
        # has made the run not-clean before this line.
        stand_in = self.kernel.gap() if reports else None
        if reports and not rest and lost is None and unjudged is None and unset is None and stand_in is None:
            self.kernel.stood_in = True
            clean = self.field("clean", out["why"] + KERNEL_STOOD_IN % "; and ".join(reports) + self.kernel.left_out(),
                               out["destinations"], out["unnamed"], out["refused"])
            if clean["kernel"].get("state") == "measured":
                return clean
            self.kernel.stood_in, stand_in = False, clean["kernel"].get("why")
        could = []
        if lost:
            could.append("could be among the lines the reader never read")
        if gap:
            could.append("could have gone unreported the same way")
        if unjudged:
            could.append("may be one of the connections nothing judged")
        if could:  # what setup did is its own whole reason, and says so itself
            said += (". So a reading that found nothing outside the allowed hosts cannot be trusted: a connection by"
                     " serve or the drive helper " + ", or ".join(could))
        if stand_in:
            said += ". The kernel's connection log could not stand in for the reports that were lost: " + stand_in
        return self.field("unmeasured", said, out["destinations"], out["unnamed"], out["refused"])

    def _judge_reports(self):
        more, unresolved = resolve(self.allow)
        allowed_ips = dict(self.allowed_ips, **more)
        self.unresolved = sorted(set(self.unresolved) | set(unresolved))
        # Setup's own hosts, which judge what setup reached while it ran and nothing else: the
        # app's hosts are never added to them, nor they to the app's.
        setup_ips = self.setup_allowed_ips
        if self.setup_allow is not None:
            more, unresolved = resolve(self.setup_allow)
            setup_ips = self.setup_allowed_ips = dict(setup_ips, **more)
            self.setup_unresolved = sorted(set(self.setup_unresolved) | set(unresolved))
        dests, unnamed = {}, {}
        refused = self.refused()
        ruled = [e for e in refused if e["by_the_rule"]]
        strays = [e for e in refused if not e["by_the_rule"] and not e["mismatch"]]
        unruled = [e for e in refused if e["mismatch"]]  # refused under the reporting rule's message
        let_through = {}  # let through under the refusal's message, by process name and port
        # Said on every verdict that has one, so a refusal is always visible beside what left.
        refused_said = ""
        if ruled:
            refused_said = (". The sandbox refused these before they left this machine, and they are counted"
                            " apart from any connection that left: " + "; ".join(
                                "%s UDP port %d (%s)" % (e["process"], e["port"], plural(e["reports"]))
                                for e in ruled))
        with self.cond:
            reports = list(self.reports)
        # What was still open when setup had ended, read against the hosts as resolved now.
        listing = self._open_connections(setup_ips, allowed_ips)
        held = {}
        for h in listing["held"]:
            held.setdefault(h["address"], []).append({key: h[key] for key in ("process", "pid", "port", "protocol")})
        both_ips = {addr: name for addr, name in allowed_ips.items() if addr in setup_ips}

        def by_setup(address):
            """What the record says of an address setup reached by its end, and the hosts that
            excuse it. Setup's own, but for two cases. A host on setup's list alone that some
            process still held a connection to when setup had ended: the served app could send
            through that connection, so the app's hosts judge it, and it is on none of them.
            And with no listing to show nothing was held: nothing says whether setup's hosts or
            the app's should judge it, so only a host on both lists is excused."""
            if listing["state"] != "taken":
                return "unchecked", both_ips
            if address in held:
                return "open", allowed_ips
            return "during", setup_ips
        for r in reports:
            if r.get("mismatch"):
                # Counted here AND below as the connection it is, so its address is in the receipt.
                lt = let_through.setdefault((r["process"], r["port"]), {"process": r["process"],
                                                                        "port": r["port"], "reports": 0})
                lt["reports"] += r["count"]
            # A report under setup's profile says so in the record, with when it was made: no
            # later than setup's end it is judged as by_setup says of each address, and at any
            # other time, or at none that could be read, against the app's (_placed).
            placed = self._placed(r)
            if r.get("addresses"):
                for addr in r["addresses"]:
                    when, ips = by_setup(addr) if placed == "during" else (placed, allowed_ips)
                    d = dests.setdefault((addr, r["port"], when), dict(
                        {"address": addr, "port": r["port"], "reports": 0, "processes": [],
                         "allowed": addr in ips, "allowed_as": ips.get(addr)},
                        **({"by": "setup", "when": when} if when else {})))
                    if when == "open":
                        d["held_by"] = held[addr]
                    d["reports"] += r["count"]
                    if r["process"] not in d["processes"]:
                        d["processes"].append(r["process"])
            else:
                when = by_setup(None)[0] if placed == "during" else placed
                mark = {"by": "setup", "when": when} if when else {}
                # Kept apart by why it went unnamed: null when lsof read the process and the connection
                # had already closed, else why lsof could not read it, so a failure to read is never
                # reported as a connection that closed (L11, #1633).
                err = r.get("name_error")
                # And apart by what lsof DID see on that port: nothing (the connection had closed),
                # or only a connection to this machine itself. The second is never excused. A report
                # names a process and a port and no address, for a connection to this machine too
                # (measured on macOS 26.6.2, 2026-11-25), so it cannot be told from a report for a
                # connection off this machine that had already closed while the process held
                # another, to this machine, on the same port. Where a connection to this machine is
                # never reported (macOS 26.6.2, both profiles), that is the only thing it can be.
                here = tuple(r.get("this_machine") or ())
                u = unnamed.setdefault((r["process"], r["port"], err, here, when), dict({
                    "process": r["process"], "port": r["port"], "reports": 0, "pids": [], "name_error": err,
                    "this_machine": list(here)}, **mark))
                u["reports"] += r["count"]
                if r["pid"] not in u["pids"]:
                    u["pids"].append(r["pid"])
        dests = sorted(dests.values(), key=lambda d: (d["address"], d["port"], d.get("when") or ""))
        unnamed = sorted(unnamed.values(), key=lambda u: (u["process"], u["port"], u["name_error"] or "",
                                                          u["this_machine"], u.get("when") or ""))
        # Whose each entry is: the app's (serve or a drive call), setup's while it ran, setup's to
        # a host still held when it had ended, setup's in a run with no listing to say, or one a
        # process setup left running made later.
        apps, setups, helds, unlisted, lefts = (
            lambda e: "by" not in e, lambda e: e.get("when") == "during", lambda e: e.get("when") == "open",
            lambda e: e.get("when") == "unchecked", lambda e: e.get("when") in ("after", "unknown"))

        def holders(address):
            # One process named once, however many sockets it holds there.
            return ", held by " + " and ".join(dict.fromkeys("%s (pid %d)" % (h["process"], h["pid"])
                                                             for h in held[address]))
        outside = [d for d in dests if not d["allowed"]]
        let_through = [let_through[k] for k in sorted(let_through)]
        # What the kernel's own connection log shows of the run beyond the addresses the sandbox's
        # reports named. It is judged like a report, whatever else the log could or could not
        # show: an address outside the allowed hosts, or one never read, is not clean.
        logged = self.kernel.judged(reports, allowed_ips, setup_ips, self._placed, by_setup)
        for k in logged:
            if helds(k):
                k["held_by"] = [h for addr in k["addresses"] for h in held.get(addr, [])]
        logged_outside = {part: sorted({"%s port %d (%s)%s" % (addr, k["port"], k["process"],
                                                               holders(addr) if addr in held and helds(k) else "")
                                        for k in logged if whose(k) for addr in k["outside"]})
                          for part, whose in (("app", apps), ("setup", setups), ("held", helds),
                                              ("unlisted", unlisted), ("left", lefts))}
        logged_unread = sorted({"%s port %d (%s%s): %s" % (
            k["process"], k["port"], k["protocol"].upper(), ", by setup" if "by" in k else "",
            "lsof could not read it: " + k["name_error"] if k["name_error"] else "closed before it could be read")
            for k in logged if not k["addresses"]})
        logged_allowed = sorted({"%s port %d (%s%s)" % (addr, k["port"], ips[addr], said)
                                 for k in logged
                                 for ips, said in [(setup_ips, ", by setup") if setups(k) else
                                                   (both_ips, UNLISTED_BY_SETUP) if unlisted(k) else
                                                   (allowed_ips, LEFT_BY_SETUP if lefts(k) else "")]
                                 for addr in k["addresses"] if addr in ips})
        # Said beside anything of setup's that no listing could excuse, with why there was none.
        setup_said = ""
        if any(unlisted(e) for e in dests + unnamed + logged):
            setup_said = NO_LISTING % listing["why"]
        if outside or unnamed or strays or unruled or let_through or any(logged_outside.values()) or logged_unread:
            parts = []
            if let_through:
                # Fail closed, whatever host it reached: the kernel let through what the one refusal
                # is written to refuse, so nothing this run's profiles say about refusing holds here.
                parts.append("the kernel let through connections that carry the message of the refusal rule, which"
                             " is written to refuse them, so what this sandbox refuses is not what its profile"
                             " says: " + "; ".join("%s port %d (%s)" % (e["process"], e["port"], plural(e["reports"]))
                                                   for e in let_through))
            if unruled:
                # Fail closed: no rule of either profile refuses under that message.
                parts.append("the sandbox refused connections under the message of its reporting rule, which is"
                             " written to refuse nothing, so what refused them is not known: "
                             + "; ".join("%s port %d (%s)" % (e["process"], e["port"], plural(e["reports"]))
                                         for e in unruled))
            if strays:
                # Fail closed: the profile holds one refusal, so anything else refused under this
                # run's tag is the sandbox doing something nobody chose, and nothing here can say what.
                parts.append("the sandbox refused connections that its one refusal rule (%s, UDP port %d) could"
                             " not have produced, so what else it refused is not known: " % (HELPER_BROWSER,
                                                                                             REFUSED_PORT)
                             + "; ".join("%s port %d (%s)" % (e["process"], e["port"], plural(e["reports"]))
                                         for e in strays))
            for whose, said in ((apps, "serve or the drive helper reached hosts outside egress.allow: "),
                                (setups, "setup reached hosts outside egress.setup_allow: "),
                                (helds, HELD_OUTSIDE), (unlisted, UNLISTED_OUTSIDE),
                                (lefts, "a process that setup started reached hosts outside egress.allow after setup had"
                                        " ended, or at a time that could not be read, and it is judged as the served"
                                        " app is, since setup's own hosts are for setup alone: ")):
                if [d for d in outside if whose(d)]:
                    parts.append(said + "; ".join(
                        "%s port %d (%s, %s)%s" % (d["address"], d["port"], ", ".join(d["processes"]),
                                                   plural(d["reports"]), holders(d["address"]) if helds(d) else "")
                        for d in outside if whose(d)))
            unread = [u for u in unnamed if not u["this_machine"]]
            beside = [u for u in unnamed if u["this_machine"]]
            if unread:
                parts.append("connections outside this machine whose address was never read: " + "; ".join(
                    "%s port %d (%s%s): %s" % (u["process"], u["port"], plural(u["reports"]),
                                               ", under setup's profile" if "by" in u else "",
                                               "lsof could not read it: " + u["name_error"] if u["name_error"]
                                               else "closed before it could be read")
                    for u in unread))
            if beside:
                # Said for what it is, and never as a connection that had closed: lsof read one, open.
                parts.append("reported connections that cannot be shown to have stayed on this machine: " + "; ".join(
                    "%s port %d (%s%s): the only connection the process held on that port was to this machine (%s),"
                    " and a report does not say which connection it was for, so one off this machine that had"
                    " already closed is not ruled out"
                    % (u["process"], u["port"], plural(u["reports"]), ", under setup's profile" if "by" in u else "",
                       ", ".join(u["this_machine"]))
                    for u in beside))
            for part, said in (("app", "by serve or the drive helper to hosts outside egress.allow"),
                               ("setup", "by setup to hosts outside egress.setup_allow"),
                               ("held", "by setup to hosts on egress.setup_allow alone to which a connection was"
                                        " still open when setup had ended"),
                               ("unlisted", "by setup to hosts " + NOT_ON_BOTH),
                               ("left", "by a process that setup started, after setup had ended, to hosts outside"
                                        " egress.allow")):
                if logged_outside[part]:
                    parts.append("the kernel's connection log shows connections %s that no sandbox report named: %s"
                                 % (said, "; ".join(logged_outside[part])))
            if logged_unread:
                # Whatever the sandbox reported for that process and port: a report cannot be shown
                # to be for this connection, so one that named an address excuses nothing here.
                parts.append("the kernel's connection log shows connections by serve or the drive helper%s whose"
                             " address was never read: %s" % (", or by setup," if any("by" in k for k in logged) else "",
                                                              "; ".join(logged_unread)))
            return self.field("not-clean", ". ".join(parts) + setup_said + refused_said, dests, unnamed, refused)
        if dests:
            why = "every connection outside this machine went to an allowed host: " + "; ".join(
                "%s port %d (%s%s)" % (d["address"], d["port"], d["allowed_as"],
                                       ", by setup" if setups(d) else UNLISTED_BY_SETUP if unlisted(d) else
                                       LEFT_BY_SETUP if lefts(d) else "")
                for d in dests)
        else:
            why = ("the sandbox reported no connection from serve or the drive helper to any host other than %s"
                   " or %s for the whole run" % (", ".join(v.EGRESS_LOCAL_HOSTS[:-1]), v.EGRESS_LOCAL_HOSTS[-1]))
            if self.setup_allow is not None:
                why += ", and none from setup (commands.setup) under its own profile"
        if logged_allowed:
            why += (". The kernel's connection log shows connections that no sandbox report named, each to an"
                    " allowed host: " + "; ".join(logged_allowed))
        return self.field("clean", why + setup_said + refused_said, dests, unnamed, refused)


# Said of a host on setup's list alone that some process still held a connection to at setup's end.
HELD_OUTSIDE = ("setup reached hosts on egress.setup_allow alone to which a connection was still open when setup had"
                " ended, and setup's list excuses no such host, since the served app could send through a connection"
                " left open: ")
# And of what setup reached in a run with no listing of open connections, where a host must be on both lists.
NOT_ON_BOTH = "that are not on both egress.setup_allow and egress.allow"
UNLISTED_OUTSIDE = ("setup reached hosts " + NOT_ON_BOTH + ", and with no listing of the connections still open when"
                    " setup had ended, setup's list alone excuses nothing: ")
NO_LISTING = (". No listing of the connections still open when setup had ended could be read, so only a host on both"
              " egress.setup_allow and egress.allow excused what setup reached: %s")
UNLISTED_BY_SETUP = ", by setup, with no listing of what was still open when setup had ended"
# Said of a connection to an allowed host by a process setup left running, in a reason.
LEFT_BY_SETUP = ", by a process setup left running"


def plural(n):
    return "%d report%s" % (n, "" if n == 1 else "s")


def refused_entries(refusals, by_the_rule):
    """The `refused` record of a receipt from the refusals a reader kept: one entry per process
    name, port and `mismatch`, with its lines counted and its pids. `by_the_rule(refusal)` says
    whether a refusal under the refusal's own message is one the method's rule produces."""
    out = {}
    for r in refusals:
        mismatch = bool(r.get("mismatch"))
        e = out.setdefault((r["process"], r["port"], mismatch), {
            "process": r["process"], "port": r["port"], "reports": 0, "pids": [],
            "by_the_rule": not mismatch and by_the_rule(r), "mismatch": mismatch})
        e["reports"] += r["count"]
        if r["pid"] not in e["pids"]:
            e["pids"].append(r["pid"])
    return sorted(out.values(), key=lambda e: (e["process"], e["port"], e["mismatch"]))


# -- the second method: refuse, and measure nothing (claude-config#3576 phase 2, #5393) ------------
#
# A project selects this method with egress.method in its areas.json, and run_session.egress_monitor
# is the one place that acts on it. Under it a connection off this machine is refused rather than
# measured, so it never reaches the outside to be named not-clean.
#
# Why a second method. macOS does not write the first 8 sandbox reports a minute from programs
# Apple did not sign (claude-config#5393), a refusal's line included, so on such a Mac a run that
# measures reads `unmeasured` nearly every time. Enforcement held in every measurement where the
# log did not. So this method rests on the sandbox's refusal and on nothing the log shows.
REFUSE = v.EGRESS_REFUSE  # the method's name in a receipt's egress field
REFUSING_MONITOR = "sandbox-exec refusing every connection off this machine, proved by a canary at each end of the run"
MONITOR_OF = {MEASURE: MONITOR, REFUSE: REFUSING_MONITOR}


def unmeasured(why, method=MEASURE):
    """The egress field of a run that no monitor gave a verdict for: unmeasured, with why, under
    the method the run was started under. Its monitor is the one of that method, and none where
    `method` is no method: the name is kept as it was found, and nothing is claimed for it."""
    return {"verdict": "unmeasured", "why": why, "method": method,
            "monitor": MONITOR_OF.get(v.egress_method({"method": method}))}
# What the canary tries, as bash names a connection: UDP and TCP, to one IPv4 and one IPv6 address
# kept for documentation, which no host answers, and then a UDP connect to this machine, which
# sends no packet. UDP goes first: where the profile refuses nothing a UDP connect succeeds at
# once and ends the canary, and a TCP connect to an address nobody answers would wait.
REFUSE_CANARY_PORT = 9
REFUSE_CANARY_OUTSIDE = tuple("%s/%s/%d" % (protocol, address, REFUSE_CANARY_PORT)
                              for protocol in ("udp", "tcp") for address in ("192.0.2.1", "2001:db8::1"))
REFUSE_CANARY_HERE = "udp/127.0.0.1/%d" % REFUSE_CANARY_PORT
# It says which process it is, then of each connect whether it succeeded, after whatever bash said
# of the failure, and stops at the first that succeeded.
REFUSE_CANARY = ('echo $$; for t in "$@"; do { :; } 3<>"/dev/$t" && { echo "== $t 0" >&2; exit 0; }; '
                 'echo "== $t 1" >&2; done')
# Bash exits 1 for every connect that failed, so only these words tell the sandbox's refusal from
# no route or a closed port (measured on macOS 26.6.2 and 27.2).
REFUSAL_WORDS = "connect: Operation not permitted"
REFUSE_CANARY_ENV = {"LC_ALL": "C", "PATH": "/usr/bin:/bin"}  # the words above are read, so they are never translated
REFUSE_CANARY_SAID = re.compile(r"^== (\S+) ([01])\Z")


def refuse_canary_reading(returncode, stdout, stderr):
    """What one run of the canary came to: {"pid": the process it said it was, "connects": what
    each connect it tried came to, up to the first that proves nothing, "why": why the run does
    not prove the block, in words, or None when it does}. It proves the block only when every
    connect off this machine failed with the sandbox's own words and the one to this machine
    succeeded."""
    out = (stdout or "").split()
    pid = int(out[0]) if out and out[0].isdigit() else None
    if returncode != 0:
        return {"pid": pid, "connects": [],
                "why": "it ended badly (%s) and said: %s" % (exit_words(returncode),
                                                           " ".join((stderr or stdout or "").split())[-300:] or "nothing")}
    told, lines = {}, []
    for line in (stderr or "").splitlines():
        m = REFUSE_CANARY_SAID.match(line)
        if m:
            told.setdefault(m.group(1), (m.group(2) == "0", " ".join(" ".join(lines).split())[-200:]))
            lines = []
        else:
            lines.append(line)
    connects, why = [], None
    for target in REFUSE_CANARY_OUTSIDE + (REFUSE_CANARY_HERE,):
        here = target == REFUSE_CANARY_HERE
        if target not in told:
            connects.append({"to": target, "outcome": "unsaid", "said": None})
            why = "it said nothing of its connect to %s" % target
            break
        succeeded, words = told[target]
        if here:
            outcome = "reached" if succeeded else "failed"
            if not succeeded:
                why = ("its connect to this machine (%s) failed, saying: %s. So the profile refuses more than what"
                       " leaves this Mac" % (target, words or "nothing"))
        elif succeeded:
            outcome = "let-through"
            why = ("its connect off this machine to %s was let through, so the profile does not refuse every"
                   " connection that leaves this Mac" % target)
        elif REFUSAL_WORDS in words:
            outcome = "refused"
        else:
            outcome = "failed"
            why = ("its connect off this machine to %s failed for another reason than the sandbox's refusal, saying:"
                   " %s. So nothing shows the sandbox is what stopped it" % (target, words or "nothing"))
        connects.append({"to": target, "outcome": outcome, "said": words or None})
        if why:
            break
    if why is None and pid is None:
        why = "it did not say which process it was, so it did not run as it is written to"
    return {"pid": pid, "connects": connects, "why": why}


class RefusingMonitor(Monitor):
    """The method that refuses: serve, setup and every drive call run under ONE profile
    (refuse_all_profile_text), which refuses every connection to an address that is not this
    machine's. Loopback and local sockets work as under no sandbox. A drop in for Monitor: the
    supervisor would start, tell and finish it the same way, and `profile`, `drive_profile` and
    `setup_profile` are the one file.

    The verdict is `clean` or `unmeasured`, never `not-clean`:
      * `clean` means the block was proved on before anything of the project was run and again at
        the end of the run, so nothing run under it could connect to any host but this Mac. The
        proof is a canary, the run's ad hoc signed copy of bash (the beat program of the method
        that measures), under the very profile file: each connect of REFUSE_CANARY_OUTSIDE must
        fail with the sandbox's own words, which the canary sees itself, and the connect to this
        machine must succeed. A sandbox is inherited and cannot be taken off, so what was started
        under the file between the two proofs ran under what they proved.
      * `unmeasured`, with the reason: the profile could not be written or applied, the canary
        could not be made or run, a connect off this machine was let through or failed for
        another reason, the connect to this machine failed, a setup did not run to its end, or
        the log showed a connection let through under this run's profile.
    A host cannot be let through: a profile can name this machine or every host and no single one.
    So a list that names any host but this machine keeps the monitor from starting.

    What the log carries decides nothing. The stream is read by Monitor's reader, and each line of
    a refused connection is kept as it is under the method that measures (`refused`, apart from
    the canary's own). It is a list of what was tried, for the project to find the host an app
    needs, and it is never whole: the log withholds a refusal's line like any report. So a missing
    line is the list not measured, never nothing having been refused. The canary's own refused
    connects must each leave a line; where one did not arrive the list says so (`refusals`).

    Not started here: the heartbeat, the attach canary, the rounds of measuring canaries, the
    test connections beside a drive call, the reader of the kernel's connection log, and the one
    refusal for the helper browser, which the general refusal covers. The process table is read
    as under the method that measures (Kernel.watch), since a stop asks either monitor what the
    run started outside its process groups (still_running), and a drive call says which process
    it runs in (drive_harness). Not covered: a name lookup, which goes through a system service
    over a local socket, and work handed to a program that was not started under the profile."""

    # Made as a Monitor is, by Monitor's own __init__, so what is handed the receipt folder is the
    # one function the scan of test_receipt_folder.py already follows.
    proofs = ()  # each run of the canary, as it is written into the record
    settle_s = SETTLE_S  # how long a line of the canary's still outstanding at the end is waited for
    # No verdict here rests on a report, and a test connection is made under a profile that lets
    # it off this machine, where every measuring run on this Mac would count it as its own to see.
    drive_beats = False

    def _start(self):
        # One profile for all three, said before anything can fail: nothing reads them of a
        # monitor that did not start.
        self.drive_profile = self.setup_profile = self.profile
        if sys.platform != "darwin":
            raise Unavailable("this machine runs %s, and the block is macOS's sandbox-exec, so nothing here can refuse"
                              " what the served app connects to" % sys.platform)
        if not os.access(self.sandbox, os.X_OK):
            raise Unavailable("%s is not on this machine, so the served app cannot run under the refusing sandbox"
                              % self.sandbox)
        listed = []
        for host in self.allow + (self.setup_allow or []):
            if not v.names_this_machine(host) and host not in listed:
                listed.append(host)
        if listed:
            raise Unavailable("the method that refuses lets no listed host through, since a sandbox profile can name"
                              " this machine or every host and no single one, and egress.allow or egress.setup_allow"
                              " lists %s" % ", ".join(listed))
        try:
            os.makedirs(self.ledger_dir, mode=0o700, exist_ok=True)
        except OSError as e:
            raise Unavailable("the folder of this Mac's ledger of test connections, %s, could not be made, so no"
                              " profile can keep what the served app runs from writing there: %s" % (self.ledger_dir, e))
        self._prune_ledgers()
        self._write_profile(self.profile, refuse_all_profile_text(self.tag, self.ledger_dir))
        self._make_beat_program()
        # The record's first line is written before the stream's reader is started. The reader
        # writes a line for each refusal, and of two opens that each make the record at the same
        # moment macOS fails one, saying the file is not there (measured on macOS 27.2).
        self._event({"event": "starting", "at": v.utc_now(), "method": REFUSE})
        # Before the first canary, so the lines of its refused connects can be read. Nothing waits
        # for the stream to attach: a line it misses is the list not measured, as any other is.
        self._open_stream(sandbox_predicate(self.tag))
        # Before anything runs under the block: whatever is in the process table at this look
        # was there before the run, and nothing of the run's may be among it.
        self.kernel.watch()
        self._prove("start")
        self._say_drive_wrap()
        self.started_at = v.utc_now()
        self._event({"event": "started", "at": self.started_at, "method": REFUSE})

    def _prove(self, when):
        """Run the canary under the run's own profile file and write what it came to into the
        record. Raises Unavailable, with the reason, when it did not prove the block."""
        rec = {"event": "refuse-canary", "when": when, "at": v.utc_now(), "pid": None, "connects": [], "why": None}
        try:
            r = subprocess.run([self.sandbox, "-f", self.profile, self.beat_program, "-c", REFUSE_CANARY, "canary"]
                               + list(REFUSE_CANARY_OUTSIDE) + [REFUSE_CANARY_HERE], capture_output=True, text=True,
                               timeout=CANARY_RUN_MAX_S, errors="replace", env=dict(REFUSE_CANARY_ENV))
        except OSError as e:
            rec["why"] = "the canary could not run under %s: %s" % (self.sandbox, e)
        except subprocess.TimeoutExpired:
            rec["why"] = ("the canary could not run under %s to its end: it was stopped after %ss"
                          % (self.sandbox, CANARY_RUN_MAX_S))
        else:
            got = refuse_canary_reading(r.returncode, r.stdout, r.stderr)
            rec.update(pid=got["pid"], connects=got["connects"],
                       why=got["why"] and "the canary did not prove the block: " + got["why"])
        rec["proved"] = rec["why"] is None
        with self.cond:
            self.proofs = self.proofs + (rec,)
        self._event(rec)
        if rec["why"]:
            raise Unavailable(rec["why"])

    # -- what the supervisor tells a monitor -------------------------------------------------------

    def beat_now(self):
        """Nothing: this method makes no test connection, since no verdict of it rests on a report."""

    def serve_started(self, pid):
        """Serve's own process, which leads its process group: a stop is told what it started by
        it (still_running). No line of any log is tied to it."""
        self.kernel.serve(pid)

    def setup_started(self, pid):
        """Setup's own process and the moment it was started, for the record and for what a stop
        is told setup started."""
        self.setup = {"pid": pid, "started_at": v.utc_now(), "ended": None, "ended_at": None, "failure": None,
                      "open": None, "open_failure": None}
        self.kernel.setup(pid)

    def setup_ended(self, failure=None):
        """Setup is over. `failure` is why it did not run to its end, in words, or None. It ran
        under the one profile, so no moment is compared with any report. Never raises."""
        if self.setup is None:
            return
        self.kernel.setup_end()
        self.setup.update(ended=self.clock(), ended_at=v.utc_now(), failure=failure)
        try:
            self._event({"event": "setup-ended", "at": self.setup["ended_at"], "pid": self.setup["pid"],
                         "started_at": self.setup["started_at"], "failure": failure})
        except Exception as e:
            said = "its end could not be written to egress.jsonl: %s: %s" % (type(e).__name__, e)
            self.setup["failure"] = said if failure is None else "%s; %s" % (failure, said)

    def setup_field(self):
        """What the receipt records of setup: whether it ran to its end. No host judges it and no
        listing of open connections is taken, since it could reach nothing but this Mac."""
        whole = super().setup_field()
        return {key: whole[key] for key in ("state", "why", "pid", "started_at", "ended_at")}

    # -- finishing ---------------------------------------------------------------------------------

    def finish(self):
        """Prove the block again, stop the stream and return the receipt's egress field. Never
        raises, and always stops the stream and removes the canary's program."""
        try:
            if self.failure:
                return self.field("unmeasured", self.failure)
            if self.started_at is None:
                return self.field("unmeasured", "the run stopped before the block had been proved to be on")
            try:
                self._prove("end")
            except Unavailable as e:
                return self.field("unmeasured", "the block was proved on before anything of the project was run, and"
                                  " could not be proved to be on still at the end of the run: %s" % e)
            self._settle_refusals()
            self.stop_stream()
            return self.judge()
        except Exception as e:
            return self.field("unmeasured", "the egress monitor failed while finishing: %s: %s" % (type(e).__name__, e))
        finally:
            self.stop_stream()
            self.kernel.close()
            self._end_beat_program()

    def _settle_refusals(self):
        """Wait for the lines the canary's own refused connects must leave in the log, and no longer
        than settle_s: a line that is merely late must not read as withheld. The reader wakes
        nobody for a refusal, so the count is looked at again every LEDGER_POLL_S."""
        deadline = time.monotonic() + self.settle_s
        with self.cond:
            while not self.stream_ended:
                fired, seen, _ = self._canary_split()
                left = deadline - time.monotonic()
                if seen >= fired or left <= 0:
                    return
                self.cond.wait(timeout=min(left, LEDGER_POLL_S))

    # -- the list of what was refused ----------------------------------------------------------------

    def _canary_split(self):
        """The refusals read, with the canary's own taken out: how many lines its refused connects
        must have left, how many of those arrived, and every other refusal. A line is the
        canary's by its program's name, its port and a pid a canary said, and for no more lines
        than that canary had connects refused: a pid is used again, so anything past that is
        some other program's attempt and stays in the list."""
        with self.cond:
            refusals = [dict(r) for r in self.refusals]
            due = {}
            for p in self.proofs:
                if p["pid"] is not None:
                    due[p["pid"]] = due.get(p["pid"], 0) + sum(1 for c in p["connects"] if c["outcome"] == "refused")
        fired, name, others = sum(due.values()), os.path.basename(self.beat_program), []
        for r in refusals:
            mine = 0
            if not r.get("mismatch") and r["process"] == name and r["port"] == REFUSE_CANARY_PORT:
                mine = min(r["count"], due.get(r["pid"], 0))
                if mine:
                    due[r["pid"]] -= mine
            if r["count"] > mine:
                others.append(dict(r, count=r["count"] - mine))
        return fired, fired - sum(due.values()), others

    def refused(self):
        """What this Mac's log carried of the connections the sandbox refused what ran under the
        profile, the canary's own left out: Monitor's record, in which every refusal under the
        refusal's message is by the rule. Never a whole list (refusal_log)."""
        return refused_entries(self._canary_split()[2], lambda r: True)

    def refusal_log(self):
        """How far the list of refusals can be relied on: {"state", "why", "canary_lines"}. It is
        `unmeasured` where a line the canary's own refused connects must have left never arrived,
        the stream ended before the run did, or the reader stopped on an error: lines were lost,
        so an attempt may be missing. Otherwise it is `as-logged`: what the log carried and no
        more, since a line withheld between the two canaries would not show. Neither state says
        that nothing was tried."""
        fired, seen, _ = self._canary_split()
        short = []
        lost = self.unread()
        if lost:
            short.append(lost)
        if self.stream_exit and self.stream_exit["early"]:
            short.append("the stream of this Mac's log ended by itself (%s) before the run did"
                         % exit_words(self.stream_exit["exit"]))
        if not fired:
            short.append("no canary was refused a connect, so nothing shows that this Mac's log carries a refusal")
        elif seen < fired:
            short.append("%d of the %d lines that the canary's own refused connects must have left in this Mac's log"
                         " never arrived" % (fired - seen, fired))
        why = "; and ".join(short) or ("every one of the %d lines that the canary's own refused connects must have left"
                                       " in this Mac's log arrived" % fired)
        return {"state": "unmeasured" if short else "as-logged", "why": why, "canary_lines": {"fired": fired, "seen": seen}}

    def _refusals_said(self):
        """The list of refusals and how far it can be relied on, in the words of a reason."""
        entries, log = self.refused(), self.refusal_log()
        if entries:
            said = ". This Mac's log carried these refused attempts: " + "; ".join(
                "%s port %d (%s)" % (e["process"], e["port"], plural(e["reports"])) for e in entries)
        else:
            said = ". This Mac's log carried no refused attempt of theirs"
        if log["state"] == "unmeasured":
            return said + (". That list is not measured: %s. So an attempt may be missing from it, and it is never a"
                           " reading that nothing was tried" % log["why"])
        return said + (". That list is what the log carried and no more (%s): a line withheld between the two canaries"
                       " would not show, so it is not a measurement that nothing %swas tried"
                       % (log["why"], "more " if entries else ""))

    # -- the verdict -------------------------------------------------------------------------------

    def field(self, verdict, why, let_through=()):
        with self.cond:
            proofs = [{key: val for key, val in p.items() if key != "event"} for p in self.proofs]
        # Only a project that sets up has the key, as under the method that measures.
        setup = {} if self.setup_allow is None else {"setup": self.setup_field()}
        return {**setup,
                "verdict": verdict, "why": why, "method": REFUSE, "monitor": REFUSING_MONITOR,
                "allowed_hosts": self.allow, "measured_from": self.started_at,
                "measured_to": v.utc_now() if verdict != "unmeasured" else None,
                # Each run of the canary, so a run can be judged again later from its receipt alone.
                "proof": proofs,
                "refused": self.refused(), "refusals": self.refusal_log(),
                "processes": self.kernel.processes(),
                "let_through": list(let_through), "stream": self.stream_exit}

    def judge(self):
        """The verdict of a run whose block was proved at both ends: `clean`, unless a setup did
        not run to its end or the log showed a connection LET THROUGH under this run's profile.
        No rule of the profile lets one off this machine through, so such a line is the block
        seen not to hold, and the run is `unmeasured` beside it. A refusal decides nothing,
        however many there were and whether or not any line of one arrived."""
        with self.cond:
            reports = [dict(r) for r in self.reports]
        let = {}
        for r in reports:
            e = let.setdefault((r["process"], r["port"]), {"process": r["process"], "port": r["port"], "reports": 0,
                                                           "pids": [], "addresses": []})
            e["reports"] += r["count"]
            if r["pid"] not in e["pids"]:
                e["pids"].append(r["pid"])
            e["addresses"] = sorted(set(e["addresses"]) | set(r.get("addresses") or ()))
        let = sorted(let.values(), key=lambda e: (e["process"], e["port"]))
        if let:
            return self.field("unmeasured", "this Mac's log shows a connection let through under this run's profile,"
                              " which is written to refuse every connection off this machine, so the block cannot be"
                              " shown to have held: " + "; ".join(
                                  "%s port %d (%s%s)" % (e["process"], e["port"], plural(e["reports"]),
                                                         ", to " + ", ".join(e["addresses"]) if e["addresses"] else "")
                                  for e in let) + self._refusals_said(), let)
        unset = self.setup_gap()
        if unset:
            return self.field("unmeasured", unset + self._refusals_said())
        who = "serve, setup and the drive helper" if self.setup_allow is not None else "serve and the drive helper"
        return self.field("clean", "the sandbox refused every connection to an address that is not this machine's for"
                          " the whole run, so %s could reach no host but this Mac. The run's canary, a program not signed"
                          " by Apple under the very profile they ran under, proved it before anything of the project was"
                          " run and again at the end of the run: each time it was refused a connect off this machine over"
                          " UDP and over TCP, to an IPv4 and to an IPv6 address, and was let through to this machine. A"
                          " name lookup goes through a system service over a local socket, which the profile leaves"
                          " alone, so lookups are not covered%s" % (who, self._refusals_said()))
