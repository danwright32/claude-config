#!/usr/bin/env python3
"""Measure what the kernel's connection log can be relied on for, on this macOS version (claude-config#5274).

Run by hand. The egress monitor (egress.py) lets the kernel's connection log stand in for sandbox
reports a Mac never wrote, and only where a reading taken with this command says the log loses no
line (kernel_readings.py holds that rule). A reading is matched by macOS version alone: it covers
every Mac on that macOS version, and a new macOS version needs a fresh reading.

It answers two questions and prints a verdict for each.

  1. Does the stream lose lines of the log without anybody counting them? It fires connections of
     the kind the monitor's reader makes for itself (a UDP connect to 198.51.100.1, which sends no
     packet, each to a port of its own so every line names its connection) in BURSTS bursts of
     PER_BURST with no wait inside a burst, where the monitor's heartbeat is one a second. It does
     so while the Mac is loaded: the command starts itself in this Mac's one load window
     (tools/load-window.sh, which waits for a turn and stops its busy processes itself; only a
     checkout has it, so it is that of the checkout this copy is in or of the one --record
     names, found through hooks/lib/checkout-root.sh, and an installed copy given neither
     measures nothing and exits 69), and counts that window's busy loops and process launching loops, never
     its helpers, before and after the bursts. Then it counts the connections whose line reached
     `log stream`, waiting as long as the monitor waits and then LATE_S longer, and reads the
     kernel's own counts of skipped lines before and after.
       none         every connection planned was fired and was in the log within the time the
                    monitor waits at the end of a run, the kernel skipped no line, the stream said
                    it lost no message, and the load asked for ran before and after
       counted      some were not in the log, and the kernel's count of skipped lines covers them:
                    its limit of 1,000 lines a minute was reached, which the monitor sees in any
                    run. Nothing was shown either way, so run it again
       silent       some were not and the kernel's count does not cover them
       stream-loss  every one was, while the stream said it lost messages, which the monitor does
                    not read
       partial      every one fired was, and fewer were fired than planned. Nothing was shown
       skipped      every one was, while the kernel counted lines it skipped. Nothing was shown
       late         every one was, and some came later than the monitor waits. Nothing was shown
       unmeasured   nothing could be counted, or the Mac was not under load. Never a pass
  2. Does a request made through NSURLSession leave a line? It makes one with nscurl, which every
     Mac has, to 192.0.2.1 (an address kept for documentation that nothing answers) and one to a
     listener on this Mac's own network address, each after a plain connect by this process to the
     same address. A request with no line counts as no-line only where that plain connect did
     leave one; where it left none either, the answer is unmeasured.
       line, no-line, or unmeasured (the plain connect left no line, or the request was not shown
       to have been made)

Exit: one for each pair of verdicts, the first question's plus the second's, and 0 only when no
line was lost and NSURLSession leaves a line.
   0 none   10 counted   20 silent   30 unmeasured   40 partial   50 skipped   60 stream-loss
  80 late                                               plus 0 line   3 no-line   6 unmeasured
  64 a usage fault. 69 no load window to run in. 73 the reading could not be recorded. 70 a verdict
  this file does not know. The load window's own exits pass through: 75 when it was refused or
  gave way to a merge or a full suite, 124 when the command was cut off at its ceiling.

  kernel_log_measure.py [--label <a name for the Mac>] [--record <checkout>] [--workers N] [--spawners M]

--workers and --spawners may raise the load and never lower it: the least is a busy loop for every
core and a launching loop for every two (kernel_readings.load_asked), which is also the least load
a reading that found no drop is believed under.

--record takes the folder of a checkout of the repository this skill is kept in, and writes the
reading into that checkout's payload/skills/verification-guides/kernel-log-readings.json, under
the label, for a pull request. It refuses the installed copy under ~/.claude, which the sync would
send up with nobody having read it. A checkout the sync's change watcher could write over (asked of
hooks/lib/sync-clone.sh, the library the payload write gate asks) is never written either: the
reading goes into a fresh `git clone --depth 1` of that checkout's origin, made in
~/.claude-kernel-readings, and is committed there on a branch of its own, named for the label and
the date. A checkout found unwatched is asked about again just before it is written. The
command prints that clone's folder and the one command that pushes the branch; it never pushes. A
library that cannot be loaded or answered is a refusal before anything is measured, never a
checkout nothing watches. The label is a name somebody chose and never the Mac's host name. Only a
reading that showed something is recorded: none, silent or stream-loss.
"""

import argparse
import collections
import datetime
import functools
import json
import os
import re
import shlex
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
HERE = os.path.dirname(os.path.abspath(__file__))
PAYLOAD = os.path.normpath(os.path.join(HERE, "..", "..", ".."))  # ~/.claude when installed
CHECKOUT_ROOT = os.path.join(PAYLOAD, "hooks", "lib", "checkout-root.sh")
SYNC_CLONE = os.path.join(PAYLOAD, "hooks", "lib", "sync-clone.sh")
import egress  # noqa: E402
import kernel_readings as kr  # noqa: E402

BURSTS, PER_BURST = kr.BURSTS, kr.PER_BURST  # the plan the readings hold a "none" to
BURST_GAP_S = 3.0
BURST_PORT = 17000  # connection n of the bursts goes to BURST_PORT + n, so every line names its connection
ATTACH_PORT = 16900  # the connections that show the stream attached go to the ports after this one
ATTACH_PORTS = 90
ATTACH_S = 20.0  # how long the stream is given to show one of them
LATE_S = 15.0  # how much longer than the monitor's own wait a line is waited for before it is called missing
WINDOW_S = 170  # the load window asked for, under its ceiling of 180
WINDOW_LABEL = "kernel connection log measure (claude-config#5274)"
WINDOW_ENV = "LOAD_WINDOW_WORKERS_PGID"  # what tools/load-window.sh hands its command: the group of its busy processes
PS = "/bin/ps"
NSCURL = "/usr/bin/nscurl"
SW_VERS = "/usr/bin/sw_vers"
OFF_MACHINE = "192.0.2.1"  # TEST-NET-1: reserved, routed like any other address and answered by nothing
CONTROL_PORT = 16801  # the plain connect to OFF_MACHINE
REQUEST_PORT = 16802  # the request through NSURLSession to OFF_MACHINE
REQUEST_S = 3  # the timeout nscurl is given
REQUEST_SLACK_S = 10  # how much longer nscurl itself may take to start and end on a loaded Mac
TIMED_OUT = "Code=-1001"  # NSURLErrorTimedOut: the request was tried for its whole timeout
EXIT_USAGE = 64
EXIT_NO_WINDOW = 69
EXIT_UNKNOWN = 70
EXIT_NOT_RECORDED = 73
DROP_EXIT = {kr.DROP_NONE: 0, kr.DROP_COUNTED: 10, kr.DROP_SILENT: 20, kr.UNMEASURED: 30, kr.DROP_PARTIAL: 40,
             kr.DROP_SKIPPED: 50, kr.DROP_STREAM_LOSS: 60, kr.DROP_LATE: 80}
# The loops of tools/load-window.sh, as ps prints their commands. Its leader, its watchdog and what
# a launching loop starts are in the same group and are no load of their own.
BUSY_LOOP = re.compile(r"^bash -c while \[ \$SECONDS -lt \d+ \]; do :; done\Z")
LAUNCHING_LOOP = re.compile(r"^bash -c while \[ \$SECONDS -lt \d+ \]; do /usr/bin/true; done\Z")
REQUEST_EXIT = {kr.NS_LINE: 0, kr.NS_NO_LINE: 3, kr.UNMEASURED: 6}


def predicate():
    """What the stream is asked for: the lines the monitor's reader reads, and the stream's own word
    that it lost messages."""
    return "(%s) OR eventType == lossEvent" % egress.kernel_predicate()


class Lines:
    """What the stream showed, fed one line of `log stream --style ndjson` at a time."""

    def __init__(self, pid, clock=time.monotonic):
        self.pid, self.clock = pid, clock
        self.cond = threading.Condition()
        self.mine = {}  # remote port -> when the first UDP connect of the measuring process to it was read
        self.connects = {}  # (protocol, remote port) -> every connect to it, whoever made it
        self.high = {"udp": 0, "tcp": 0}  # the highest count of skipped lines any line carried
        self.losses = self.unparsed = 0
        self.odd = None
        self.ended = False

    def feed(self, raw):
        try:
            ev = json.loads(raw.decode("utf-8", errors="replace"))
        except ValueError:
            return
        if not isinstance(ev, dict):
            return
        with self.cond:
            if ev.get("eventType") == "lossEvent":
                self.losses += 1
            elif isinstance(ev.get("eventMessage"), str):
                self._line(ev["eventMessage"])
            self.cond.notify_all()

    def _line(self, message):
        try:
            got = egress.kernel_line(message)
        except ValueError as e:
            self.unparsed += 1
            self.odd = str(e)
            return
        if got is None:
            return
        self.high[got["protocol"]] = max(self.high[got["protocol"]], got["skipped"])
        if got["line"] != "connect":
            return
        entry = {"pid": got["pid"], "process": got["process"], "interface": got["interface"], "error": got["error"],
                 "at": self.clock()}
        self.connects.setdefault((got["protocol"], got["port"]), []).append(entry)
        if got["protocol"] == "udp" and got["pid"] == self.pid and not got["error"]:
            self.mine.setdefault(got["port"], entry["at"])

    def to(self, protocol, port, but=None):
        """Every connect read to `port`, leaving out those by the process `but`."""
        with self.cond:
            return [c for c in self.connects.get((protocol, port), []) if c["pid"] != but]

    def by_me(self, protocol, port):
        return [c for c in self.to(protocol, port) if c["pid"] == self.pid]

    def end(self):
        with self.cond:
            self.ended = True
            self.cond.notify_all()

    def wait(self, done, timeout):
        with self.cond:
            return self.cond.wait_for(done, timeout)


class Stream:
    """`log stream`, under the monitor's own watcher so that it ends when this process does."""

    def __init__(self, lines, popen=subprocess.Popen):
        self.lines, self.popen = lines, popen
        self.proc = self.thread = None

    def start(self):
        try:
            self.proc = self.popen([sys.executable, "-I", "-S", "-c", egress.STREAM_WATCHER, str(egress.STREAM_STOP_S),
                                    egress.LOG, "stream", "--style", "ndjson", "--predicate", predicate()],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   start_new_session=True)
        except OSError as e:
            raise egress.Unavailable("the stream %s could not start: %s" % (egress.LOG, e))
        self.thread = threading.Thread(target=self._read, daemon=True)
        self.thread.start()

    def _read(self):
        try:
            for raw in self.proc.stdout:
                self.lines.feed(raw)
        finally:
            self.lines.end()

    def stop(self):
        proc, self.proc = self.proc, None
        if proc is None:
            return
        try:
            proc.stdin.close()  # the watcher ends the stream when its input does
        except OSError:
            pass
        try:
            proc.wait(timeout=2 * egress.STREAM_STOP_S)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            proc.wait()
        if self.thread is not None:
            self.thread.join(timeout=egress.STREAM_STOP_S)


def attach(lines, connect=egress.probe_connect, clock=time.monotonic, timeout=ATTACH_S, retry=egress.ATTACH_RETRY_S):
    """Make connections until the stream shows one, so nothing fired later is missed because the
    stream had not attached. Raises egress.Unavailable."""
    deadline, made = clock() + timeout, 0
    while clock() < deadline and not lines.ended:
        port = ATTACH_PORT + 1 + made % ATTACH_PORTS
        made += 1
        connect(port)
        if lines.wait(lambda: port in lines.mine or lines.ended, retry) and port in lines.mine:
            return made
    raise egress.Unavailable("the stream showed none of this command's first %d connections within %ss%s, so it was never"
                             " shown to carry the kernel's connection lines"
                             % (made, timeout, " and then ended" if lines.ended else ""))


def fire_bursts(connect, sleep, clock, bursts=BURSTS, per_burst=PER_BURST, gap_s=BURST_GAP_S):
    """Fire `bursts` bursts of `per_burst` connections, each to a port of its own, with no wait inside
    a burst. Returns when each was made, by its port; a connect that failed was not made."""
    fired, n = {}, 0
    for burst in range(bursts):
        if burst:
            sleep(gap_s)
        for _ in range(per_burst):
            n += 1
            try:
                connect(BURST_PORT + n)
            except OSError:
                continue
            fired[BURST_PORT + n] = clock()
    return fired


def count(lines, fired, settle_s=egress.SETTLE_S, late_s=LATE_S, wait=None):
    """Wait for the lines of what was fired: as long as the monitor waits for a line, then `late_s`
    longer, so that a line that only came late is not called missing. Returns when each line was
    read, by its port."""
    wait = lines.wait if wait is None else wait

    def done():
        return all(port in lines.mine for port in fired)

    if not wait(done, settle_s):
        wait(done, late_s)
    return {port: lines.mine[port] for port in fired if port in lines.mine}


def judge_drop(fired, there, skipped, losses, load, unparsed, planned=BURSTS * PER_BURST, settle_s=egress.SETTLE_S):
    """The verdict on lost lines. `fired` and `there`: when each connection was made and when its
    line was read, by port. `skipped`: the lines the kernel counted as skipped meanwhile, by
    protocol, or None when its counts could not be read. `losses`: how often the stream said it
    lost messages. `load`: the load the bursts ran under, whose `why` says why that was no load.
    `planned`: how many connections the bursts were to fire. A line is late when it was read more
    than `settle_s` after its connection was made: the monitor waits that long at the end of a run."""
    n, logged = len(fired), len(there)
    missing = n - logged
    took = [there[port] - fired[port] for port in there]
    late = sum(1 for t in took if t > settle_s)
    out = {"fired": n, "logged": logged, "late": late, "missing": missing,
           "slowest_s": round(max(took), 3) if took else None}

    def said(drop, why):
        return dict(out, drop=drop, why=why)

    def times(k):
        return "%d time%s" % (k, "" if k == 1 else "s")

    if not n:
        return said(kr.UNMEASURED, "no connection was fired, so there was nothing to count")
    if not logged:
        return said(kr.UNMEASURED, "none of the %d connections fired was in the stream, so the stream cannot be shown to"
                                   " have been reading the kernel's connection log at all" % n)
    if unparsed:
        return said(kr.UNMEASURED, "%d line%s of the kernel's connection log came in a shape never measured, so what"
                                   " %s said is not known" % (unparsed, "" if unparsed == 1 else "s",
                                                              "it" if unparsed == 1 else "they"))
    if skipped is None:
        return said(kr.UNMEASURED, "the kernel's counts of skipped lines could not be read, so lines missing could not be"
                                   " told from lines the kernel skipped")
    if missing:
        if skipped["udp"] >= missing:
            return said(kr.DROP_COUNTED, "%d of the %d connections fired were not in the log, and the kernel counted %d"
                                         " UDP lines it skipped meanwhile (it writes at most 1,000 a minute for the whole"
                                         " Mac). Its own limit was reached, which the monitor sees in any run, so nothing"
                                         " here shows whether a line is ever lost without a count: run it again when"
                                         " the Mac is making fewer connections" % (missing, n, skipped["udp"]))
        return said(kr.DROP_SILENT, "%d of the %d connections fired were never in the log, and the kernel counted %d UDP"
                                    " line%s it skipped meanwhile. %s" % (
                                        missing, n, skipped["udp"], "" if skipped["udp"] == 1 else "s",
                                        "The stream said it lost messages %s, which the monitor does not read"
                                        % times(losses) if losses else "The stream said nothing of losing any"))
    # Every connection fired is in the log from here on, and none of what follows is "none".
    if losses:
        return said(kr.DROP_STREAM_LOSS, "every one of the %d connections fired was in the log, but the stream said it"
                                         " lost messages %s meanwhile. The monitor does not read that, so a line the"
                                         " stream lost would be missed with nothing said" % (n, times(losses)))
    if n < planned:
        return said(kr.DROP_PARTIAL, "only %d of the %d connections a reading fires could be made (the others failed to"
                                     " connect), so these were not the bursts a reading rests on. Every one made was in"
                                     " the log, which shows nothing of %d" % (n, planned, planned))
    if skipped["udp"] or skipped["tcp"]:
        return said(kr.DROP_SKIPPED, "every one of the %d connections fired was in the log, but the kernel counted %d UDP"
                                     " and %d TCP lines it left out meanwhile (it writes at most 1,000 a minute of each"
                                     " for the whole Mac), so the log was not whole while the bursts were fired and a"
                                     " full count shows nothing: run it again when the Mac is making fewer connections"
                                     % (n, skipped["udp"], skipped["tcp"]))
    if late:
        return said(kr.DROP_LATE, "%d of the %d connections fired had a line that came more than %ss after the connection"
                                  " was made (the slowest took %ss). The monitor waits %ss at the end of a run, so it"
                                  " would have ended that run without the line"
                                  % (late, n, _plain(settle_s), out["slowest_s"], _plain(settle_s)))
    if load.get("why"):
        return said(kr.UNMEASURED, "every one of the %d connections fired was in the log, but %s, and a log that loses no"
                                   " line on a quiet Mac shows nothing of a busy one" % (n, load["why"]))
    return said(kr.DROP_NONE, "every one of the %d connections fired in %s was in the log within the %ss the monitor"
                              " waits, under load, while the kernel skipped no line and the stream said it lost no"
                              " message" % (n, "bursts" if n > 1 else "one burst", _plain(settle_s)))


def _plain(seconds):
    return "%g" % seconds


def load_running(pgid, run=subprocess.run):
    """How many busy loops and how many process launching loops of the load window's group are
    running now, as (busy, launching). The group's other processes are helpers and are not
    counted: with every loop dead they would still be there. No group is (0, 0), and so is a
    process table that could not be read: load nobody could count is not load shown."""
    if not pgid or not str(pgid).isdigit():
        return 0, 0
    try:
        r = run([PS, "-A", "-ww", "-o", "pgid=,command="], capture_output=True, text=True, timeout=30, errors="replace")
    except (OSError, subprocess.TimeoutExpired):
        return 0, 0
    busy = launching = 0
    for row in (r.stdout or "").splitlines():
        group, _, command = row.strip().partition(" ")
        if group != str(pgid):
            continue
        busy += bool(BUSY_LOOP.match(command.strip()))
        launching += bool(LAUNCHING_LOOP.match(command.strip()))
    return busy, launching


load_gap = kr.load_gap  # one rule for the command's verdict and for the record the reader accepts


READINGS_FILE = os.path.join("payload", "skills", "verification-guides", "kernel-log-readings.json")
GIT_S = 120  # what one git step of recording is given, a clone over the network included
# Where a fresh clone holding a reading is made, in the home folder: the temporary folder is cleaned
# by macOS, and a reading not pushed yet would go with it. The sync mirrors ~/.claude alone.
KEPT_CLONES = ".claude-kernel-readings"
# Where --record puts a reading. `file` is the checkout's own readings file, or None when the change
# watcher can write over the checkout and the reading goes into a fresh clone of `origin` instead.
Recording = collections.namedtuple("Recording", "file checkout origin why")

# Asked in one bash process, so the state sc_watcher_possible leaves is still there to read. The
# clone the watcher runs from counts as watched: it is the one the watcher mirrors ~/.claude over.
# A hold is not asked about: it ends while a reading would still sit there uncommitted.
WATCHED_ASK = r'''
. "$1" 2>/dev/null || { echo "it could not be loaded" >&2; exit 3; }
for f in sc_clone_root_of sc_watcher_possible sc_watcher_unread_sentence sc_is_own_worktree; do
  declare -F "$f" >/dev/null || { echo "it has no $f" >&2; exit 3; }
done
root="$(sc_clone_root_of "$2")" || { echo "it found no clone of the sync tool holding $2" >&2; exit 4; }
if ! sc_watcher_possible; then
  printf 'unwatched\nno change watcher runs on this Mac\n'
elif sc_is_own_worktree "$root"; then
  printf 'unwatched\nit is a linked worktree on a branch of its own, which the change watcher never writes into\n'
elif [ "$SC_WATCHER_STATE" = live ]; then
  printf 'watched\na change watcher runs on this Mac (%s) and can write over payload/ of a checkout like this one\n' "$SC_WATCHER_CMD"
else
  printf 'watched\n%s\n' "$(sc_watcher_unread_sentence)"
fi
'''


def watched(checkout, env=None, library=None, run=subprocess.run):
    """Whether the sync's change watcher could write over `checkout`, as (True or False, why), asked of
    lib/sync-clone.sh, the library the payload write gate asks. A watcher that could not be read
    counts as one that may be live. Raises kr.Unreadable when the library cannot be loaded or gives
    no answer, which is never taken as a checkout nothing watches."""
    library = SYNC_CLONE if library is None else library

    def cannot(why):
        return kr.Unreadable("could not tell whether the change watcher can write over %s, so nothing would be"
                             " recorded: the library that answers it, %s, %s" % (checkout, library, why))
    try:
        r = run(["/bin/bash", "-c", WATCHED_ASK, "kernel_log_measure", library, checkout],
                env=os.environ if env is None else env, capture_output=True, text=True, errors="replace",
                stdin=subprocess.DEVNULL, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise cannot("could not be asked: %s" % e)
    lines = (r.stdout or "").splitlines()
    if r.returncode != 0 or len(lines) < 2 or lines[0] not in ("watched", "unwatched"):
        raise cannot(" ".join((r.stderr or "").split()) or "gave no answer (bash exited %s)" % r.returncode)
    return lines[0] == "watched", " ".join(lines[1:])


def record_target(checkout, home=None, env=None, library=None, run=subprocess.run):
    """Where --record puts a reading for the checkout folder it was given, as a Recording. Raises
    kr.Unreadable for the installed copy of the skills, however it is named, and for a folder that
    is no checkout: the installed copy is sent up by the sync, with no pull request for anybody to
    read. Raises it too where it cannot be told whether the change watcher can write over the
    checkout, and for a watched checkout whose origin cannot be read, so the command stops before it
    measures anything it could not keep."""
    home = os.path.expanduser("~") if home is None else home
    installed = os.path.realpath(os.path.join(home, ".claude"))
    real = os.path.realpath(checkout)
    skill = os.path.join(real, "payload", "skills", "verification-guides")
    target = os.path.join(skill, "kernel-log-readings.json")
    for named in (real, os.path.realpath(target)):
        if named == installed or named.startswith(installed + os.sep):
            raise kr.Unreadable("%s is in the installed copy of the skills (%s), which the sync sends up with no pull"
                                " request for anybody to read. Give --record the folder of a checkout of the"
                                " repository this skill is kept in" % (checkout, installed))
    if not os.path.exists(os.path.join(real, ".git")) or not os.path.isdir(skill):
        raise kr.Unreadable("%s is not a checkout of the repository this skill is kept in: it has no .git and"
                            " payload/skills/verification-guides. Give --record the folder of such a checkout"
                            % (checkout,))
    is_watched, why = watched(real, env, library, run)
    if not is_watched:
        return Recording(target, real, None, why)
    try:
        r = run(["git", "-C", real, "remote", "get-url", "origin"], env=os.environ if env is None else env,
                capture_output=True, text=True, errors="replace", stdin=subprocess.DEVNULL, timeout=60)
        origin, failed = (r.stdout or "").strip(), " ".join((r.stderr or "").split()) or "git exited %s" % r.returncode
    except (OSError, subprocess.TimeoutExpired) as e:
        origin, failed = "", "git could not be run: %s" % e
    if not origin:
        raise kr.Unreadable("%s is a checkout the change watcher can write over (%s), so a reading goes into a fresh"
                            " clone of its origin, and its origin could not be read: %s" % (checkout, why, failed))
    return Recording(None, real, origin, why)


SSH_SCHEMES = ("ssh", "git+ssh", "ssh+git")


SCHEME = "[A-Za-z][A-Za-z0-9+.-]*"
HELPER_ADDRESS = re.compile("(%s)::(.*)" % SCHEME, re.DOTALL)  # what git hands to a remote helper
URL_ADDRESS = re.compile("(%s)://(([^/?#]*).*)" % SCHEME, re.DOTALL)  # the scheme, all after it, the host's part of that
EXT_WORD = re.compile("(?:%.|[^ ])+", re.DOTALL)  # git splits an ext:: command at a space no percent sign stands before
EXT_ESCAPE = re.compile("%([ %])")  # the space and the percent sign such a command writes behind a percent sign


def flag_values(words):
    """What the words of an `ext::` command hand its flags: what follows the = of a word that starts
    with a dash, the word after one with no =, and what follows the letter of a single dash flag
    (`-tVALUE`). Which flags take a value cannot be known here, so each of those is taken for one.
    A word of nothing but dashes ends the flags, and is neither a flag nor a value."""
    for at, word in enumerate(words):
        if not word.startswith("-") or not word.strip("-"):
            continue
        _, equals, value = word.partition("=")
        if equals:
            yield value
        elif at + 1 < len(words) and words[at + 1].strip("-"):
            yield words[at + 1]
        if not word.startswith("--"):
            yield word[2:]


def userinfos(address):
    """(the scheme `address` is read under, what it writes before each @ that can end its user's
    part). An address with no scheme is scp style, which git reads as ssh: there an @ after a slash
    is inside a path and names no user, and a colon after the first @ stands before a path, so what
    follows it is no password. Under a scheme the user's part ends at the last @ before the first
    / ? or #, and a password is read up to every later @ as well, since one can hold any of those
    unescaped. With no @ before them, what follows a colon there is taken for the start of such a
    password when it can be no port number, and for a port, with nothing carried, when it can."""
    url = URL_ADDRESS.match(address)
    if not url:
        colon_first = ":" in address.partition("@")[0]
        befores = [address[:at.start()] for at in re.finditer("@", address)]
        return "ssh", [before for before in befores if "/" not in before and (colon_first or ":" not in before)]
    after_scheme, host_part = url.group(2), url.group(3)
    if "@" in host_part:
        password = ":" in host_part.rpartition("@")[0]
    else:
        port = host_part.partition(":")[2]
        password = bool(port) and not re.fullmatch("[0-9]*", port) and not host_part.startswith("[")
    ends = [at.start() for at in re.finditer("@", after_scheme)]
    return url.group(1).lower(), [after_scheme[:end] for end in ends if password or end < len(host_part)]


def carried(origin):
    """The passwords and user names the origin address carries that no message may show, each as the
    address writes it. The one user name left out is a plain ssh address's with no password, even an
    empty one (`git` in ssh://git@host or git@host:path), since there the key is the secret and the
    user name a common word that hiding would take out of every message. A plain ssh address has an
    ssh scheme or is scp style (user@host:path); one behind a helper (`https::`, `ext::`) is not
    plain. Every word of an `ext::` command is read as an address, and so is each value it hands a
    flag (see flag_values), which is carried whole as well: a token is passed that way. What such a
    command writes behind a percent sign is carried both ways.
    What stands between a colon and an @ of a scp style address is taken for a password though git
    reads none there, and a password is read up to each @ it could end at (see userinfos), so that a
    mistyped address hides more and never less."""
    helper = HELPER_ADDRESS.fullmatch(origin)
    ext = bool(helper) and helper.group(1).lower() == "ext"
    found = []
    if not helper:
        addresses = [origin]
    elif ext:
        addresses = EXT_WORD.findall(helper.group(2))
        found = list(flag_values(addresses))
        addresses = addresses + found
    else:
        addresses = [helper.group(2)]
    for address in addresses:
        scheme, befores = userinfos(address)
        for before in befores:
            user, colon, password = before.lstrip("[").partition(":")
            found.append(password)
            if colon or helper or scheme not in SSH_SCHEMES:
                found.append(user)
    if ext:
        found = found + [EXT_ESCAPE.sub(r"\1", secret) for secret in found]
    return [secret for secret in found if secret]


def readings(secret):
    """`secret` as the address writes it, percent decoded, and decoded again until no escape is
    left: a program may print it having decoded it any number of times. A byte that decodes to no
    UTF-8 is kept as the lone surrogate Python's surrogateescape stands for it."""
    read = [secret]
    while True:
        raw = urllib.parse.unquote_to_bytes(read[-1].encode("utf-8", "surrogateescape"))
        again = raw.decode("utf-8", "surrogateescape")
        if again == read[-1]:
            return read
        read.append(again)


BACKSLASHED = {"\a": "\\a", "\b": "\\b", "\t": "\\t", "\n": "\\n", "\v": "\\v", "\f": "\\f", "\r": "\\r",
               "\\": "\\\\", '"': '\\"', "'": "\\'"}


BEGINS_ITS_OWN_ESCAPE = "%\\'"


def in_hex(text):
    """A pattern for `text`, which writes numbers in lower case hexadecimal, in either case."""
    return "".join("[%s%s]" % (c, c.upper()) if c in "abcdef" else re.escape(c) for c in text)


@functools.lru_cache(maxsize=None)
def written(char):
    """Patterns for the ways a message writes one character of a secret: as itself; percent
    escaped; behind a backslash as git quotes a path and Python writes a string (by name, by its
    bytes in octal or hexadecimal, by its number); as a shell's single quotes are left for a quote
    or an exclamation mark; and a space as the plus sign a form makes of it. A byte that is no
    UTF-8 is also written as the replacement character a reader puts in its place. The character
    itself comes first, but for a percent sign, a backslash and a single quote, which come last:
    each begins a longer way of writing itself, and the longer one is to be found."""
    raw = char.encode("utf-8", "surrogateescape")
    no_utf8 = "\udc80" <= char <= "\udcff"
    ways = list(written("\ufffd")) if no_utf8 else []
    ways.append(in_hex("".join("%%%02x" % byte for byte in raw)))
    if char in BACKSLASHED:
        ways.append(re.escape(BACKSLASHED[char]))
    if not (char.isascii() and char.isprintable()):
        ways.append(re.escape("".join("\\%03o" % byte for byte in raw)))
        ways.append(in_hex("".join("\\x%02x" % byte for byte in raw)))
        if not no_utf8:
            ways.append(in_hex(("\\x%02x" if ord(char) < 0x100 else "\\u%04x" if ord(char) < 0x10000 else "\\U%08x")
                               % ord(char)))
    if char == "'":
        ways += [re.escape("'\\''"), re.escape("'\"'\"'")]
    if char == "!":
        ways.append(re.escape("'\\!'"))
    if char == " ":
        ways.append(re.escape("+"))
    if not no_utf8:
        ways.insert(len(ways) if char in BEGINS_ITS_OWN_ESCAPE else 0, re.escape(char))
    return tuple(dict.fromkeys(ways))


# Chosen, not measured: a secret of fewer characters than this is hidden only where it stands as a
# word of its own, so that a short user name or password (`git`, `me`) is not taken out of every
# longer word that holds its letters.
WHOLE_WORD_UNDER = 8


def any_spelling(reading):
    """A pattern for one reading of a secret with each of its characters written any way of
    `written`, or None for a reading that is nothing but white space, which would be found
    everywhere. A run of white space is matched by any shorter run as well, and one at either end
    by none at all, since a message can reach unsaid with each run of its white space made one
    space and none left at its ends. Of bytes that are no UTF-8 standing together, each after the
    first may be missing, since a reader puts one replacement character for several. A reading
    shorter than WHOLE_WORD_UNDER, counted as the shortest text it matches unescaped, is found only
    with no letter, digit or underscore on either side."""
    runs = re.split(r"(\s+)", reading)  # the runs of white space are the odd ones
    if not "".join(runs[::2]):
        return None
    spelled = []
    for at, run in enumerate(runs):
        if at % 2:
            at_an_end = (at == 1 and not runs[0]) or (at == len(runs) - 2 and not runs[-1])
            escaped = sorted({way for char in run for way in written(char)[1:]})
            spelled.append("(?:%s){%d,%d}" % ("|".join(["\\s"] + escaped), 0 if at_an_end else 1, len(run)))
            continue
        for before, char in zip(" " + run, run):
            follows_one = "\udc80" <= before <= "\udcff" and "\udc80" <= char <= "\udcff"
            spelled.append("(?:%s)%s" % ("|".join(written(char)), "?" if follows_one else ""))
    if len(" ".join(reading.split())) < WHOLE_WORD_UNDER:
        return "(?<!\\w)(?:%s)(?!\\w)" % "".join(spelled)
    return "".join(spelled)


def unsaid(text, origin):
    """`text` with the origin address taken out, and with it every spelling of the passwords and
    user names it carries (see carried, readings and any_spelling): an address can hold a token.
    The address is found whatever a reader made of its white space."""
    if not origin:
        return text
    secrets = {reading for secret in carried(origin) for reading in readings(secret)}
    hide = [("\\s+".join(re.escape(part) for part in origin.split()), "<its origin>")]
    hide += [(any_spelling(secret), "<hidden>") for secret in sorted(secrets, key=lambda s: (-len(s), s))]
    # Every match is taken from the text as it came, so no secret is looked for inside another's
    # stand in, and of two that start together the origin's and then the longer secret's names it.
    found = sorted((match.start(), rank, match.end()) for rank, (pattern, _) in enumerate(hide) if pattern
                   for match in re.finditer(pattern, text) if match.end() > match.start())
    said, done = [], 0
    for start, rank, end in found:
        if start >= done:
            said += [text[done:start], hide[rank][1]]
        done = max(done, end)
    return "".join(said) + text[done:]


def record_reading(plan, rec, say, env=None, parent=None, run=subprocess.run, library=None):
    """Write the reading `rec` where `plan`, record_target's answer, says, and say where. 0 once it is
    there, or EXIT_NOT_RECORDED having said which step failed, and then nothing is said to be
    recorded. A checkout to be written in place is asked about again first, since a watcher may have
    started while the reading was taken. Into a fresh clone, made under `parent` (KEPT_CLONES in the
    home folder unless given), the reading is committed on a branch of its own and the command that
    pushes it is printed; nothing is pushed here."""
    env = os.environ if env is None else env
    if plan.origin is None:
        try:
            plan = record_target(plan.checkout, env=env, library=library, run=run)
        except kr.Unreadable as e:
            say("NOT recorded: %s" % e)
            return EXIT_NOT_RECORDED
    if plan.origin is None:
        try:
            kr.write_reading(plan.file, rec)
        except kr.Unreadable as e:
            say("NOT recorded: %s" % e)
            return EXIT_NOT_RECORDED
        say("Recorded as %s in %s. Nothing reads it until that file is merged through a pull request."
            % (rec["label"], plan.file))
        return 0
    branch = "kernel-log-reading-%s-%s" % (rec["label"], rec["date"])
    if parent is None:
        parent = os.path.join(env.get("HOME") or os.path.expanduser("~"), KEPT_CLONES)
    try:
        os.makedirs(parent, mode=0o700, exist_ok=True)
        clone = tempfile.mkdtemp(prefix="%s-%s-" % (rec["label"], rec["date"]), dir=parent)
    except OSError as e:
        say("NOT recorded: the step that makes a folder for a fresh clone in %s failed: %s." % (parent, e))
        return EXIT_NOT_RECORDED
    target = os.path.join(clone, READINGS_FILE)

    def git(argv, cwd=None):
        try:
            r = run(["git"] + argv, cwd=cwd, env=env, capture_output=True, text=True, errors="replace",
                    stdin=subprocess.DEVNULL, timeout=GIT_S)
        except (OSError, subprocess.TimeoutExpired) as e:
            return "git could not be run: %s" % e
        return None if r.returncode == 0 else " ".join((r.stderr or "").split()) or "git exited %s" % r.returncode

    def write():
        try:
            kr.write_reading(target, rec)
        except kr.Unreadable as e:
            return str(e)
        return None

    message = ("Record the kernel connection log reading of %s on macOS %s\n\nTaken on %s with"
               " kernel_log_measure.py: %s." % (rec["label"], rec["macos"], rec["date"], rec["drop"]))
    steps = (("makes a fresh clone of the origin of %s" % plan.checkout,
              lambda: git(["clone", "--quiet", "--depth", "1", "--", plan.origin, clone], cwd=plan.checkout)),
             ("makes the branch %s" % branch, lambda: git(["-C", clone, "switch", "--quiet", "-c", branch])),
             ("writes the reading into %s" % target, write),
             ("stages the reading", lambda: git(["-C", clone, "add", "--", READINGS_FILE])),
             ("commits the reading", lambda: git(["-C", clone, "commit", "--quiet", "-m", message])))
    for what, do in steps:
        failed = do()
        if failed:
            say("NOT recorded: the step that %s failed: %s. The clone at %s is left as it is, and nothing in it was"
                " pushed." % (what, unsaid(failed, plan.origin), clone))
            return EXIT_NOT_RECORDED
    say("Recorded as %s in %s, committed on the branch %s of a fresh clone at %s, because %s is a checkout the change"
        " watcher can write over (%s). Nothing reads it until that branch is pushed and merged through a pull"
        " request. Push it with:" % (rec["label"], target, branch, clone, plan.checkout, plan.why))
    say("    git -C %s push -u origin %s" % (shlex.quote(clone), shlex.quote(branch)))
    return 0


def checkout_root(payload=None, run=subprocess.run):
    """The top level of the checkout whose payload folder `payload` is (this copy's own unless
    given), as (top, None), or (None, why) when it is no checkout's payload, as for a copy installed
    in ~/.claude. Asked of hooks/lib/checkout-root.sh, the one test of what a checkout is."""
    payload = PAYLOAD if payload is None else payload
    try:
        r = run(["/bin/bash", CHECKOUT_ROOT, payload], capture_output=True, text=True, errors="replace",
                stdin=subprocess.DEVNULL, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        return None, "%s could not be asked whether %s is a checkout's payload: %s" % (CHECKOUT_ROOT, payload, e)
    top = (r.stdout or "").strip()
    if r.returncode != 0 or not top:
        return None, " ".join((r.stderr or "").split()) or "%s exited %s and named no checkout" % (CHECKOUT_ROOT,
                                                                                                    r.returncode)
    return top, None


def find_load_window(checkout=None, payload=None, run=subprocess.run):
    """tools/load-window.sh, which only a checkout has, as (tool, None): that of the checkout this
    copy of the command is in, or else of the checkout `checkout` that --record named. (None, why)
    when neither is one: a copy installed in ~/.claude has no checkout around it, and a clone is
    never guessed at."""
    payload = PAYLOAD if payload is None else payload
    whys = []
    for what, folder in (("this copy of the command is installed, not in a checkout", payload),
                         ("the folder --record names is no checkout either", checkout and os.path.join(checkout, "payload"))):
        if not folder:
            continue
        top, why = checkout_root(folder, run)
        if top is None:
            whys.append("%s (%s)" % (what, why))
            continue
        tool = os.path.join(top, "tools", "load-window.sh")
        if os.path.isfile(tool):
            return tool, None
        whys.append("the checkout at %s has no tools/load-window.sh" % top)
    return None, "; and ".join(whys)


def window_argv(tool, argv, workers, spawners):
    """This command, with its own arguments, as the command of one load window."""
    return (["/bin/bash", tool, "--seconds", str(WINDOW_S), "--workers", str(workers), "--spawners", str(spawners),
             "--label", WINDOW_LABEL, "--", sys.executable, os.path.abspath(__file__)] + list(argv))


def attempted(returncode, output):
    """Why an nscurl request to an address nothing answers was not shown to have been made, or None.
    Made means tried for its whole timeout: any other ending may never have left."""
    if TIMED_OUT in output:
        return None
    if not output.strip():
        return "nscurl said nothing (exit %s)" % returncode
    return "nscurl did not end in a timeout (exit %s): %s" % (returncode, " ".join(output.split())[-300:])


def judge_request(lines, control, attempt):
    """The verdict on one request through NSURLSession. `lines`: the connects read to the request's
    port by any process but this one. `control`: whether the plain connect of this process to the
    same address was in the log. `attempt`: why the request was not shown to have been made, or None."""
    if lines:
        return kr.NS_LINE, "the log has a line for it, by %s" % ", ".join(sorted(
            {"%s on %s" % (c["process"], c["interface"] or "no interface") for c in lines}))
    if not control:
        return kr.UNMEASURED, ("a plain connect to the same address left no line either, so nothing can be said of"
                               " NSURLSession there")
    if attempt:
        return kr.UNMEASURED, "the request was not shown to have been made: %s" % attempt
    return kr.NS_NO_LINE, "a plain connect to the same address left a line and the request left none"


def exit_code(drop, request):
    if drop not in DROP_EXIT or request not in REQUEST_EXIT:
        return EXIT_UNKNOWN
    return DROP_EXIT[drop] + REQUEST_EXIT[request]


def recordable(drop):
    """Why a reading with this verdict is not written into the readings, or None. Only a reading
    that showed something is kept: one that found nothing lost, and one that found something lost."""
    if drop == kr.UNMEASURED:
        return "nothing was measured of lost lines"
    if drop == kr.DROP_COUNTED:
        return "the kernel's own limit was reached, which shows nothing either way"
    if drop in (kr.DROP_PARTIAL, kr.DROP_SKIPPED, kr.DROP_LATE):
        return "a reading that came out %s shows nothing either way of lost lines" % drop
    if drop not in (kr.DROP_NONE, kr.DROP_SILENT, kr.DROP_STREAM_LOSS):
        return "its verdict is not one this command knows"
    return None


def reading(label, macos, build, date, cores, load, drop, skipped, losses, nsurlsession):
    """One record of the readings file. It names the Mac by its label alone."""
    return {"label": label, "macos": macos, "build": build, "date": date, "cores": cores,
            "load": {k: load.get(k) for k in ("workers", "spawners", "running", "average_1m")},
            "bursts": dict({k: drop[k] for k in ("fired", "logged", "late", "missing", "slowest_s")},
                           bursts=BURSTS, per_burst=PER_BURST),
            "skipped": skipped, "stream_losses": losses, "drop": drop["drop"], "drop_why": drop["why"],
            "nsurlsession": nsurlsession}


# -- the measurement itself, which only a Mac can run ----------------------------------------------

def plain_connect(host, port):
    """A TCP connect by this process that does not wait to be answered. The caller closes it."""
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setblocking(False)
    try:
        s.connect((host, port))
    except BlockingIOError:
        pass
    except OSError:
        s.close()
        raise
    return s


def nscurl(url, run=subprocess.run):
    """One request through NSURLSession. Returns (exit, what it said), or (None, why it did not run)."""
    try:
        r = run([NSCURL, "-m", str(REQUEST_S), url], capture_output=True, text=True, errors="replace",
                stdin=subprocess.DEVNULL, timeout=REQUEST_S + REQUEST_SLACK_S)
    except subprocess.TimeoutExpired:
        return None, "nscurl did not end within %ss" % (REQUEST_S + REQUEST_SLACK_S)
    except OSError as e:
        return None, "nscurl could not run: %s" % e
    return r.returncode, (r.stdout or "") + (r.stderr or "")


def own_address():
    """This Mac's own address on its network, found the way the monitor's reader connects: a UDP
    connect, which sends no packet. None when it has none but loopback."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("198.51.100.1", ATTACH_PORT))
            ip = s.getsockname()[0]
    except OSError:
        return None
    return None if ip.startswith("127.") or ip == "0.0.0.0" else ip


def off_machine_request(lines, settle_s=egress.SETTLE_S):
    control = None
    try:
        control = plain_connect(OFF_MACHINE, CONTROL_PORT)
        seen = lines.wait(lambda: bool(lines.by_me("tcp", CONTROL_PORT)), settle_s)
    except OSError:
        seen = False
    finally:
        if control is not None:
            control.close()
    code, said = nscurl("http://%s:%d/" % (OFF_MACHINE, REQUEST_PORT))
    lines.wait(lambda: bool(lines.to("tcp", REQUEST_PORT, but=lines.pid)), settle_s)
    return judge_request(lines.to("tcp", REQUEST_PORT, but=lines.pid), seen,
                         said if code is None else attempted(code, said))


def this_mac_request(lines, settle_s=egress.SETTLE_S):
    own = own_address()
    if own is None:
        return kr.UNMEASURED, "this Mac has no address on a network to listen on"
    got = []
    try:
        listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        listener.bind((own, 0))
        listener.listen(8)
    except OSError as e:
        return kr.UNMEASURED, "a listener on this Mac's own address could not start: %s" % e
    port = listener.getsockname()[1]

    def serve():
        while True:
            try:
                conn, _ = listener.accept()
            except OSError:
                return
            try:
                conn.settimeout(REQUEST_S)
                asked = conn.recv(4096)
                if asked.startswith(b"GET "):
                    got.append(asked[:16])
                    conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
            except OSError:
                pass
            finally:
                conn.close()

    threading.Thread(target=serve, daemon=True).start()
    control = None
    try:
        control = plain_connect(own, port)
        seen = lines.wait(lambda: bool(lines.by_me("tcp", port)), settle_s)
    except OSError:
        seen = False
    finally:
        if control is not None:
            control.close()
    code, said = nscurl("http://%s:%d/" % (own, port))
    lines.wait(lambda: bool(lines.to("tcp", port, but=lines.pid)), settle_s)
    listener.close()
    attempt = said if code is None else None if got else "the listener never received the request"
    return judge_request(lines.to("tcp", port, but=lines.pid), seen, attempt)


def requests(lines):
    """Both requests through NSURLSession, for the record."""
    if not os.access(NSCURL, os.X_OK):
        why = "%s is not on this Mac" % NSCURL
        return {"client": "nscurl", "off_machine": kr.UNMEASURED, "this_mac": kr.UNMEASURED, "why": why,
                "this_mac_why": why}
    off, off_why = off_machine_request(lines)
    here, here_why = this_mac_request(lines)
    return {"client": "nscurl", "off_machine": off, "why": off_why, "this_mac": here, "this_mac_why": here_why}


def build_version(run=subprocess.run):
    try:
        return run([SW_VERS, "-buildVersion"], capture_output=True, text=True, timeout=30, errors="replace").stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def today():
    """The date in US Eastern time, where the readings are read."""
    try:
        import zoneinfo
        return datetime.datetime.now(zoneinfo.ZoneInfo("America/New_York")).date().isoformat()
    except Exception:
        return datetime.date.today().isoformat()


def measure(args, env):
    """Take the reading. Returns the record, whatever it found."""
    pgid = env.get(WINDOW_ENV, "")
    cores = os.cpu_count() or 0  # the record's cores and the load it is held to are one number
    load = {"workers": args.workers, "spawners": args.spawners, "running": {"workers": [0, 0], "spawners": [0, 0]},
            "average_1m": [None, None], "why": None}

    def note_load(point):
        busy, launching = load_running(pgid)
        load["running"]["workers"][point], load["running"]["spawners"][point] = busy, launching
        load["average_1m"][point] = round(os.getloadavg()[0], 2)

    lines = Lines(os.getpid())
    stream = Stream(lines)
    nothing = {"fired": 0, "logged": 0, "late": 0, "missing": 0, "slowest_s": None}
    skipped = None
    try:
        before = egress.kernel_settings()
        why = egress.settings_gap(before)
        if why:
            raise egress.Unavailable(why)
        stream.start()
        attach(lines)
        note_load(0)
        fired = fire_bursts(egress.probe_connect, time.sleep, time.monotonic)
        note_load(1)
        load["why"] = load_gap(args.workers, args.spawners, load["running"], cores)
        there = count(lines, fired)
        try:
            after = egress.kernel_settings()
            skipped = {p: max(0, max(lines.high[p], after["net.inet.%s.log.rate_exceeded_total" % p])
                              - before["net.inet.%s.log.rate_exceeded_total" % p]) for p in ("udp", "tcp")}
        except egress.Unavailable:
            skipped = None
        drop = judge_drop(fired, there, skipped, lines.losses, load, lines.unparsed)
        if lines.ended and drop["missing"]:
            drop = dict(drop, drop=kr.UNMEASURED, why="the stream ended while its lines were being counted, so a line"
                                                      " that is missing may only never have been read")
        request = requests(lines)
    except (egress.Unavailable, OSError) as e:
        # A connect of this command's own that fails (a Mac on no network) is an OSError.
        why = str(e) if isinstance(e, egress.Unavailable) else "a connection of this command's own could not be made: %s" % e
        drop = dict(nothing, drop=kr.UNMEASURED, why=why)
        request = {"client": "nscurl", "off_machine": kr.UNMEASURED, "this_mac": kr.UNMEASURED, "why": why,
                   "this_mac_why": why}
    finally:
        stream.stop()
    return reading(args.label, kr.macos_version(), build_version(), today(), cores, load, drop, skipped,
                   lines.losses, request), load


def report(rec, load, say):
    b, request = rec["bursts"], rec["nsurlsession"]
    running = load["running"]
    say("The kernel's connection log on macOS %s (%s), %d cores. Load average %s before the bursts and %s after. Of the"
        " load window's %d busy loops, %d were running before and %d after; of its %d process launching loops, %d and %d."
        % (rec["macos"] or "?", rec["build"] or "?", rec["cores"], load["average_1m"][0], load["average_1m"][1],
           load["workers"], running["workers"][0], running["workers"][1],
           load["spawners"], running["spawners"][0], running["spawners"][1]))
    say("1. Lines lost in bursts: %s (%s)." % (rec["drop"].upper(), rec["drop_why"]))
    say("   Fired %d in %d bursts of %d, %d in the log, %d of them later than the monitor waits, slowest %s s. The"
        " kernel counted %s skipped. The stream said it lost messages %d time%s."
        % (b["fired"], b["bursts"], b["per_burst"], b["logged"], b["late"], b["slowest_s"],
           "no count it could be asked for" if rec["skipped"] is None
           else "%d UDP and %d TCP lines" % (rec["skipped"]["udp"], rec["skipped"]["tcp"]),
           rec["stream_losses"], "" if rec["stream_losses"] == 1 else "s"))
    say("2. A request through NSURLSession to a host off this machine: %s (%s)."
        % (request["off_machine"].upper(), request["why"]))
    say("   The same to this Mac's own address: %s (%s)." % (request["this_mac"].upper(), request["this_mac_why"]))


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        sys.stderr.write("kernel_log_measure: %s\n" % message)
        raise SystemExit(EXIT_USAGE)


def main(argv=None, env=None, find=find_load_window, say=print, execv=os.execv):
    argv = sys.argv[1:] if argv is None else list(argv)
    env = os.environ if env is None else env
    workers, spawners = kr.load_asked(os.cpu_count() or 1)
    parser = Parser(prog="kernel_log_measure.py", description="Measure whether the kernel's connection log loses lines in"
                    " bursts under load, and whether a request through NSURLSession leaves a line (claude-config#5274).")
    parser.add_argument("--label", help="a name for this Mac in the readings, never its host name")
    parser.add_argument("--record", metavar="CHECKOUT",
                        help="write the reading into this checkout of the repository the skill is kept in, for a pull"
                             " request, or, where the sync's change watcher could write over it, into a fresh clone"
                             " of its origin, committed on a branch of its own. Never the installed copy under"
                             " ~/.claude")
    parser.add_argument("--workers", type=int, default=workers,
                        help="busy loops of the load window (default and least: the cores, %d)" % workers)
    parser.add_argument("--spawners", type=int, default=spawners,
                        help="process launching loops of the load window (default and least: half the cores, %d)"
                             % spawners)
    args = parser.parse_args(argv)
    plan = None
    if args.record is not None:
        if not args.label:
            parser.error("--record needs --label, the name this Mac's reading is kept under")
        try:
            plan = record_target(args.record, env=env)
        except kr.Unreadable as e:
            parser.error(str(e))
    if args.label is not None and kr.label_gap(args.label):
        parser.error(kr.label_gap(args.label))
    if args.workers < workers or args.spawners < spawners:
        parser.error("--workers is at least %d and --spawners at least %d on this Mac: a reading rests on the load, and"
                     " one taken under less is not believed" % (workers, spawners))
    if WINDOW_ENV not in env:
        tool, why = find(args.record)
        if tool is None:
            say("Nothing was measured: the bursts are only a reading when fired in this Mac's load window, and"
                " tools/load-window.sh is in a checkout of the repository alone: %s. Run the copy of this command"
                " that is inside a checkout, or give --record the folder of one." % why)
            return EXIT_NO_WINDOW
        say("Starting in this Mac's load window (%s), which waits for its turn and for merges and full suites to end."
            % tool)
        sys.stdout.flush()
        execv("/bin/bash", window_argv(tool, argv, args.workers, args.spawners))
        return EXIT_NO_WINDOW  # reached only where execv is a stand in: the real one does not return
    args.label = args.label or "unrecorded"
    rec, load = measure(args, env)
    report(rec, load, say)
    code = exit_code(rec["drop"], rec["nsurlsession"]["off_machine"])
    if plan is not None:
        why = recordable(rec["drop"])
        if why:
            say("Not recorded: %s." % why)
        elif record_reading(plan, rec, say, env=env):
            code = EXIT_NOT_RECORDED
    else:
        say("Not recorded: run it with --label and --record <a checkout of the repository> to keep this reading.")
    say("Exit %d." % code)
    return code


if __name__ == "__main__":
    sys.exit(main())
