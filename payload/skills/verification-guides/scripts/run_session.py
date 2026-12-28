#!/usr/bin/env python3
"""The RUN harness of the verification-guides skill (claude-config#1528).

    run_session.py start --repo <checkout> --sha <40 hex head> --base <40 hex base> --areas <a,b>
                         [--scripts-of <head receipt id>]
    run_session.py drive <receipt id> --area <name> -- <drive helper arguments>
    run_session.py stop <receipt id>
    run_session.py status <receipt id>
    run_session.py screenshots <head receipt id> --areas-file <base areas.json> --repo <owner/name>
                               --pr <n> --base-receipt <id> [--link <private Artifact URL>]
    run_session.py compare <head receipt id> --areas-file <base areas.json> --repo <owner/name> --pr <n>
                           (--base <40 hex base> | --base-receipt <id>) [--link <private Artifact URL>]

`start` checks out the PR head in a DETACHED worktree under the run's receipt folder, starts the
project's serve command under a supervisor, waits for the project's ready command, and prints the
receipt id. `drive` runs the project's drive helper (never the Playwright tools, which a subagent
may not use) and logs every call against the area it was for. `stop` ends the run. A record of the
run can only be rendered once the receipt shows serve stopped. `start` also copies this skill into the
run's own folder and starts the supervisor from the copy, and every later command naming the run is
run by that copy (pinned.py), so an install of new scripts mid run does not reach those steps. The
base run of a comparison is started with `--scripts-of <head receipt id>`: that start is run by the
head run's copy and keeps no copy of its own, only a link to the head's, so the two runs of one
comparison run one version, and `screenshots` refuses a base run that does not.

`screenshots` publishes the pictures the head run and a run of the base took (screenshots.py shoot)
and writes their `## Screenshots` block into the pull request's description on GitHub, adding it or
replacing the one there and nothing else (claude-config#5227; screenshots.write_section). It prints
what it wrote, and keeps what came of it in the head receipt as `screenshots_section`, a refusal
with its kind and message included, so a write that failed is never read as one that landed.

A project whose areas are all native may give no serve, ready or url (claude-config#2951). Its run
starts no serve and waits for no ready command: the supervisor still holds the run's locks and its
egress monitor around every drive call, and still ends it on `stop` or the deadline, running the
project's stop command and removing the worktree. Its receipt records `url`, `serve_pid` and
`serve_pgid` as null, and the drive helper gets no VERIFICATION_URL.

A project may give a setup command (commands.setup, claude-config#5343): what must be fetched
before the app can be built. The supervisor runs it in the worktree, to its end, before serve is
started, under the egress monitor's profile for setup, and `start` waits for it. Whatever it left
running in its process group is killed before serve is started. A setup that fails or runs past
timeouts.setup_s ends the run with nothing served (`setup_failed`). A stop asked for while setup
runs ends setup and the run the same way, and the run records the stop's own reason (`stop` or
`caller_gone`). Either way the run's egress reads unmeasured, except where setup was seen to reach
a host off its own list, which reads not-clean.

Serve is stopped on EVERY path, which is why a supervisor and not the caller owns it. The
supervisor is a detached process that started serve in a process group of its own, holds a lock
for exactly as long as it lives, and stops serve, runs the project's stop command and removes the
worktree when any of these happens first: `stop` asks it to, the ready command never succeeds,
serve exits by itself, the run's deadline (timeouts.max_run_s) passes, the caller's lifeline ends
(for a run started with one, below), or the supervisor itself fails. If the supervisor is killed
outright before it began any of that, `stop` sees its lock free with no stop recorded and does the
same work itself, by the process groups it recorded (L1011). Waiting for the end of a run is
waiting for that lock, never a poll of a fixed length (L290).

The egress monitor's report stream and its beat program do not wait for that `stop`: each ends by
itself once its supervisor is gone, however it went, because each reads a pipe whose write end only
the supervisor holds (egress.STREAM_WATCHER, claude-config#5237; the beat program, #3576). A `stop`
may never come, and a stream filtered to one run's tag never writes again once the run is over, so
it would never learn that its reader had gone.

A supervisor never signals a process or group number unless something it holds pins that number to
its own child (the second claude-config#3807 review). A group's number is its leader's pid, and it
stays the group's only while the leader is a child of the supervisor that has not been collected.
After that the system hands the number to a new process within minutes, and a signal sent to it
lands on a stranger. So serve is collected LAST: the supervisor watches for it to go without
collecting it, signals what is left of its group and waits for that, and only then collects it,
whether or not the group was empty by then. Every signal this file sends to a child's group goes
through signal_own, which sends nothing for a child already collected, and no supervisor signals a
number read from the run's record. The egress monitor, which runs inside the supervisor, sends three
signals of its own that do not go through signal_own (egress.py: two in stop_stream, one in
_end_beat_program); the notes above signal_own say what holds each. What cannot be signalled is
said in the receipt's stop_detail and left.

`stop`, finding the supervisor gone with no ending recorded, is the exception: it has no child to
hold, so a number it signals from the run's record is pinned only by the start time the record
keeps beside it: each group is signaled only while its leader is the process that started then
(end_pinned_group, claude-config#5491), and a number with no start time recorded, as every number
of a run started by an older harness is, is signaled by nothing and named in stop_detail. It
signals one only for a supervisor that never began to end its children itself (the third #3807
review). The supervisor keeps a file in the run's own folder, `recover-by-receipt`, from before it
starts its first child (and
before it starts the thread that watches a lifeline, the sixth #3807 review), and
removes it as its first act when it begins to end its children, in a stop and in a cut off alike:
before the project's stop command, which is often what ends the app, and before any signal.
Removing a file works on a disk with no room left, where nothing new can be written. While the
file is there, the supervisor was killed outright, or left having signalled nothing (the next
paragraph), and `stop` goes by the numbers in the run's own record, each one (setup's, serve's,
the report stream's) only where the process under it started when the record says (why_unpinned);
the stream also ends by itself once its supervisor is gone. Once it is gone, the supervisor ended those groups itself or left, the numbers may be anybody's, and
`stop` signals none of its numbers: it records the run as `recovered` and unmeasured, stop_detail names the
groups it did not signal, and `stop` exits 8 as `serve-unconfirmed` where one of them was serve's,
because the app may still be running. The price is a supervisor killed outright after it removed
the file and before it recorded its ending, the project's stop command included: what was left of
its groups then is not ended by a later `stop`, and the receipt says so. A run started by a
version of this file older than `recover-by-receipt` has no such file, and `stop` treats it the
same way.

A supervisor never signals or collects serve, or the report stream of a monitor that started,
while, for all it can tell, that file is still whole (the fourth #3807 review). Those are the two
numbers a receipt holds. (The monitor ends two children of its own with the file whole, a stream
whose start failed and its beat program when a heartbeat fails; neither number is ever in a
receipt, so no `stop` can signal one.) It waits DISK_WAIT_S for the removal, and when the system
has not said in that time that the file is gone or emptied, a disk that hangs or refuses both, a
supervisor that still holds a child leaves with nothing signalled, nothing collected and no ending
recorded, as if it had been killed outright: after one log line and one flush, each given
DISK_WAIT_S. Serve keeps its number, and while the file is whole a later `stop` ends it by the
receipt; the report stream ends by itself once its supervisor is gone (egress.STREAM_WATCHER). The cost is that the app runs on until that `stop`, and one case is worse: a
removal that lands after the wait is over leaves the file gone with nothing signalled, a later
`stop` then signals no number from the record and exits 8. Once the system HAS
said yes the supervisor remembers it and does not ask again (the fifth #3807 review), so a disk
that begins to hang after a stop's first act does not stop a cut off from killing what it holds.
The kill is all that is promised then. A cut off reads the receipt before it kills, so where that
read hangs the kill comes from the limit's way out, and no ending is recorded: a later `stop`
records the run as `recovered`, signals no number from the record and exits 8 (the sixth #3807 review).

The supervisor starts in a session of its own because the run must outlive `start`: `start`
returns once serve is ready, and `drive` and `stop` come later from other processes, so in real use
the supervisor's parent is always gone and a signal to the caller's process group must not reach
it. A caller that wants the run to end with it instead, a test suite above all (claude-config#3682),
passes a LIFELINE: the read end of a pipe whose write end only it holds, named by
VERIFICATION_LIFELINE_FD. The supervisor reads it, and when every holder of the write end is gone,
killed outright or as a group included, the kernel ends the pipe and the supervisor stops the run,
recorded as `caller_gone`. The lifeline watches no pid, so it has none that could be recycled
(L1011, L409); what the supervisor may signal once the lifeline ends is the rule above. A run started
without one, every run a session starts by the skill, has no lifeline and outlives its caller.

A stop is never acted on while the supervisor is still starting its children. A stop signal that
arrives before serve's pid and group and the report stream's group are in the receipt is held and
acted on once they are, because a stop that interrupted the start of a child would leave that child
running in a session of its own with nothing recorded to stop it by. The signals are held by the
handler and never by blocking them: a blocked signal is inherited by every child started meanwhile,
and serve would then never see the SIGTERM that stops it (measured, claude-config#3807).

A stop that cannot finish is CUT OFF, in two places. Serve that is killed and still has not gone
within KILLED_WAIT_S ends the stop's own wait there; the cut off that follows waits up to
KILLED_WAIT_S more for it, and then runs ps and git, which have no limit of their own on that path.
And a supervisor whose caller is gone gives the
stop stop_longest_s to finish (every wait in a stop at its limit, so a slow stop is not taken for a
hung one), counted from when the lifeline ended and whether or not an earlier `stop` already
stands, then ends the run itself from the lifeline's thread, under a limit of its own. Cutting off
kills serve's group and the report stream's group, each only while the supervisor still holds that
child uncollected, collects serve last, runs the
project's stop command if the stop had not, removes the worktree, and writes the receipt with the
reason, a `stop_detail` saying the stop did not finish and naming any group it did not signal, and
egress `unmeasured`: the monitor is never
asked for a verdict on a run that was cut off. A cut off that fails or reaches its own limit kills
those two groups, writes nothing and leaves. The receipt then has no ending, which never passes for
clean either, and a later `stop` records the run as recovered without signalling anything (above).
The one cut off that kills neither group is one that cannot confirm its file is gone (above): it
leaves all the same. No file operation can keep that limit from ending the supervisor: from the
moment the lifeline ends, each one made before the limit is set, and each one on the limit's way
out, is waited for no longer than DISK_WAIT_S, and those inside the cut off are what the limit is
for. So a disk that hangs delays the end by seconds.
A run with no lifeline whose stop hangs anywhere else
is still not ended by anything; `stop` reports it as supervisor-hung.

The receipt (verification-receipt/1, read through verification.py) records what the harness
measured: the machine, the head and the commit actually checked out, when serve started, became
ready and stopped and why, the build stamp the project's optional stamp command printed, and every
drive call. It also records `egress`, the verdict of the egress monitor in egress.py (#1571): serve and
the drive helper run under a sandbox profile that reports every connection to a host outside this
machine, and the receipt lists each destination seen with its count, judged against areas.json's
egress.allow. The verdict is `clean` only when the monitor was proved live from before serve
started until after it stopped, every report the monitor asked for itself arrived (its canaries and
its test connections, #3576) and nothing outside the allowed hosts was reached; `not-clean`
names what was; `unmeasured` says why the monitor could not see, a Mac that did not report every
connection it was asked to among the reasons, and never passes for clean. Drive calls run under a
second profile that also refuses one kind of connection, the helper browser's UDP connect to port
443 off this machine, and the receipt counts each refusal in `egress.refused` (#3319). That is the
method that measures. A project whose areas.json says `egress.method: refuse` is run by the
monitor that refuses every connection off this machine and measures nothing (egress_monitor is
where the choice is made), and every receipt names its method in `egress.method` (#5393).

Env: VERIFICATION_HOME (see verification.py). VERIFICATION_LIFELINE_FD, read only by a start,
the one inside `compare` included: the number of a descriptor that is the read end of a pipe (the
lifeline above), or unset for a run with none; anything else is refused as `lifeline-bad` before a
run starts.

Three injectable clocks (L524), each a number of at
least 0 that multiplies seconds, default 1: VERIFICATION_TIME_SCALE scales every poll delay (the
ready interval, the wait for a stopped process group to empty), VERIFICATION_DEADLINE_SCALE scales
the run's deadline, and VERIFICATION_STOP_LIMIT_SCALE scales how long a supervisor whose caller is
gone gives the stop before it cuts the run off. They are separate so a test can make the ready
polls immediate without also firing the deadline, or cut off a stop it has hung without cutting
off every other. The last cannot make a receipt read better: it only cuts a run off sooner, and a
run that is cut off reads unmeasured.

Exit codes are verification.py's: 0 ok, 2 usage, 3 not found, 4 refused, 5 busy, 8 the run failed.
"""

import argparse
import contextlib
import errno
import fcntl
import hashlib
import json
import math
import os
import secrets
import select
import shutil
import shlex
import signal
import stat
import subprocess
import sys
import threading
import time
import traceback

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pinned  # noqa: E402

# Before anything else beside this file is imported: a command naming a run is run by the copy of
# this file that run keeps, so a later install does not reach a run already going (pinned.py).
SHARED = {"start": "--scripts-of"}  # the option naming the run whose copy a base run's start is run by
NAMING_A_RUN = (("drive",), ("stop",), ("status",), ("screenshots",), ("compare",))
if __name__ == "__main__":
    pinned.hand_off(__file__, sys.argv[1:], NAMING_A_RUN, options=SHARED)
import egress  # noqa: E402
import os_clock  # noqa: E402
import screenshots as shots  # noqa: E402
import verification as v  # noqa: E402

EGRESS_WHY = "the run has not stopped yet, and its egress verdict is written when it does"
EGRESS_RECOVERED = ("the supervisor was gone without stopping serve, and the egress monitor it ran went with"
                    " it, so this run's connections were not all seen")
EGRESS_LEFT = ("the supervisor was gone before it recorded how the run ended, and the egress monitor it ran went"
               " with it, so this run's connections were not all seen")
EGRESS_CUT_OFF = ("the run was cut off before its stop had finished (%s), and the egress monitor is never asked"
                  " for a verdict on a run that was cut off, so this run's connections were not all seen")
# The file a supervisor keeps in the run's own folder for as long as a later `stop` may recover the
# run by the process group numbers in the run's record, and what it holds (see forbid_recovery). The `stop`
# that reads it can be a later version of this file than the supervisor that wrote it.
RECOVER_BY_RECEIPT, RECOVER_BY_RECEIPT_SAYS = "recover-by-receipt", "held\n"
LAST_LIST, LIST_WRITE_S = "started.json", 1.0
STOP_REASONS = ("stop", "ready_failed", "caller_gone")
READY_ATTEMPT_MAX_S = 30
GONE_POLL_S = 0.05
KILLED_WAIT_S = 30  # how long serve is waited for once it has been killed, before the stop is cut off
# How long a serve that was seen to go is waited for to be collected, which is at once, and how long
# a cut off gives the rest of serve's group to go after its SIGKILL before it lists what is left.
COLLECT_S = 5
COLLECTING_WAIT_S = 1  # how long a signal waits for a Popen that something else is collecting right now
CUT_OFF_ROOM_S = 60
# How long a supervisor waits for one file operation where a wait with no limit would be a supervisor
# that never ends: removing its file before it ends its children, and every read and log line between
# a caller that is gone and the supervisor leaving (see within). A disk that hangs raises nothing.
# Long enough that a working disk on a busy Mac has answered, since a removal that lands after the
# wait is over leaves the app running with nothing to end it by; short beside the limits it sits in.
DISK_WAIT_S = 5
STOP_SIGNALS = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)
# One thread at a time decides how a run ended, and the first ending recorded is the one kept: a stop
# that finishes after its run was cut off must not rewrite the receipt with a verdict.
ENDING = threading.Lock()
# What the project's stop command exited with, by receipt folder, once a stop in this process has
# run it ("running" while it is), so that cutting the run off neither runs it twice nor skips it.
STOP_COMMAND = {}
# Held to signal the group a child of this process leads and to collect that child, so the two never
# cross (see held). Held across no wait that can hang: signal_own holds it while it waits at most
# COLLECTING_WAIT_S for a Popen something else is collecting, and collect holds it across one
# waitpid that does not wait. So nothing on a supervisor's way out waits on it for longer than that.
PIN = threading.Lock()
# The members of serve's group still alive when a stop in this process had dealt with it, by receipt
# folder, read while serve was not yet collected, or None when ps could not list them. A cut off
# that comes after serve was collected reports these: by then the number is nobody's, and what `ps`
# shows under it may be a stranger's.
LEFT = {}
# The receipt folders whose `recover-by-receipt` the system has told THIS process is gone or emptied
# (see forbid_recovery). Once that is so it stays so for the life of the process: the file is made
# in one place, allow_recovery, which a supervisor calls once, before its first child and before
# it starts the lifeline's thread, the one other thread that asks for a removal, and which takes
# the folder out of here before it writes. No removal can then be confirmed between that
# forgetting and the write, so the file is never whole while its folder is in here (the sixth
# #3807 review). So an ask that follows a yes need not go to the
# disk again, and a cut off that finds the disk hanging after its own stop had the system's yes
# still ends the children it holds (the fifth #3807 review).
FORBIDDEN = set()
# What a stop that could not read what was left of serve's group records as its egress verdict in
# place of a monitor's "clean" (the fifth #3807 review). On main that stop left no ending, and the
# later `stop` recorded the run as unmeasured, which the merge check refuses. A stop records it
# whenever it is about to record serve_survivors as None, whatever made it None: a ps that failed
# or could not be started, or serve found already collected by a cut off (the sixth #3807 review).
EGRESS_UNREAD = ("the stop could not read what was left of serve's process group (%s), so serve's group was not"
                 " seen to its end, and a reading that found nothing outside the allowed hosts is not taken as a"
                 " measurement of the whole run")
# What a stop records in place of a monitor's "clean" when a process the run started was still
# running after the stop had killed it, or when what the run started could not be listed
# (claude-config#5444): such a process goes on under the run's profile with nothing watching it.
EGRESS_LEFT_RUNNING = ("the stop could not end every process the run started (%s), so the run was not watched to the"
                       " end of everything it started, and a reading that found nothing outside the allowed hosts is"
                       " not taken as a measurement of the whole run")
EGRESS_UNLISTED = ("the stop could not list what the run started outside its process groups (%s), so nothing shows"
                   " that all of it had ended, and a reading that found nothing outside the allowed hosts is not taken"
                   " as a measurement of the whole run")
# Why a stop with no monitor lists nothing of what the run started: the list is the monitor's.
NOT_WATCHED = ("this stop had no monitor to ask: the list of what a run started is kept by the monitor its supervisor"
               " runs, and that supervisor was gone or never had one, and wrote no list of it")
LIST_UNREAD = "the list of what the run started that its supervisor kept, %s, could not be read: %s"
LIST_UNMADE = "the supervisor could not list what the run started: %s"
LIST_LAST = ("this stop had no monitor to ask, and went by the last list its supervisor wrote (started.json), at %s,"
             " and by the record of which process started which (lineage.json): what the run started that is in"
             " neither was in no list")
LIST_LATER = "; the supervisor could not make a list after that one, from %s on: %s"
LINEAGE, LINEAGE_HELD, COMMAND_WALK_S = "lineage.json", "lineage.lock", 0.2
PS_MAX_S = 20
LAST_WALK_WAIT_S = PS_MAX_S + DISK_WAIT_S
LINEAGES = {}
LINEAGE_LOCK = threading.Lock()
LINEAGE_UNREAD = "the record of which process started which, %s, could not be read: %s"
LINEAGE_FAILED = "the record of which process started which could not be kept up to date: %s"
NO_START = "when it started could not be read, so nothing pinned its number and it was not signalled: %s"
UNREAD_UNCHECKED = "; whether it was still running at this stop could not be read: %s"
# What the stops of this process have ended of what a run started outside its process groups, by
# receipt folder, so that a cut off which follows a stop records what the stop ended with its own.
ALSO_ENDED = {}
LEFT_NAMED = 20  # how many processes left running a reason or a refusal names
# How many times a stop lists what the run started and ends what is new in the list. A process
# started while the stop was ending the others is in no earlier list, so the stop lists again, and
# a run that starts one at every list cannot keep the stop for ever.
LIST_TURNS = 3


class StopRequested(BaseException):
    """A stop signal. A BaseException, so no `except Exception` on the way (the egress monitor's
    start among them) can swallow it and carry on starting serve."""


class NothingRun(Exception):
    """The run's egress monitor could not start on a machine that has the reporting sandbox, so the
    supervisor ends the run before it runs anything of the project. The message is the reason."""


NOT_MEASURABLE = "egress_unavailable"  # the receipt's stopped_by for a run NothingRun ended


class SetupFailed(Exception):
    """The project's setup command did not run to its end, so the supervisor starts no serve
    (claude-config#5343). The message is the reason."""


SETUP_FAILED = "setup_failed"  # the receipt's stopped_by for a run SetupFailed ended
SETUP_POLL_S = 0.2  # how often the wait for setup looks for a stop that was asked for meanwhile
TURN_POLL_S = 5
TURN_SAY_S = 60


def time_scale(name="VERIFICATION_TIME_SCALE"):
    raw = os.environ.get(name, "1")
    try:
        scale = float(raw)
    except ValueError:
        scale = -1.0
    if scale < 0 or math.isnan(scale):
        v.fail("bad-time-scale", "%s=%r must be a number of at least 0" % (name, raw))
    return scale


def nap(seconds):
    time.sleep(seconds * time_scale())


def say(text):
    """One line in the supervisor's log. Never raises: the log is on the same disk as the receipt,
    and a disk with no room left must not stop the thing the line was about (the second #3807 review)."""
    try:
        print(text, file=sys.stderr, flush=True)
    except (OSError, ValueError):
        pass


def within(limit_s, work, *args):
    """Do work(*args) on a thread of its own and wait limit_s for it (the fourth #3807 review).

    For a file operation at a point where waiting on it with no limit is a supervisor that never
    ends: a disk that hangs gives no error to catch, so a `try` does nothing for it. Returns
    (True, what the work returned) when it returned by the limit, and otherwise (False, why not):
    what it raised, or None when it had not returned by then or no thread could be started. Work
    that has not returned is left behind on a daemon thread, and nothing may rest on whether it
    ever finishes. The thread is born with the stop signals blocked, so that one sent from outside
    still lands on the main thread, where the wait it must interrupt is."""
    got = []

    def run():
        try:
            got.append((True, work(*args)))
        except Exception as e:
            got.append((False, e))

    try:
        mask = signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
        try:
            thread = threading.Thread(target=run, daemon=True)
            thread.start()
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, mask)
    except Exception:  # no thread to be had: the work was not done
        return False, None
    thread.join(limit_s)
    return got[0] if got else (False, None)


def why_not(said):
    """What `within` said of work that was not done, as words for the log."""
    return "it had not returned %ss later" % DISK_WAIT_S if said is None else "%s: %s" % (type(said).__name__, said)


def say_within(text):
    """say, waited for no longer than DISK_WAIT_S: the log is a file on the receipt's disk, and on
    a supervisor's way out a line that cannot be written must not be what keeps it (see within)."""
    within(DISK_WAIT_S, say, text)


def deadline_s(doc):
    return doc["timeouts"]["max_run_s"] * time_scale("VERIFICATION_DEADLINE_SCALE")


def git(repo, *args, check=True):
    r = subprocess.run(["git", "-C", repo] + list(args), capture_output=True, text=True, errors="replace")
    if check and r.returncode != 0:
        v.fail("git-failed", "git %s failed in %s: %s" % (" ".join(args), repo, r.stderr.strip()[:300]))
    return r


def tail(rdir, name, n=12):
    """The last lines of a log left in the receipt folder, for a message and nothing else."""
    try:
        return "".join(egress.shown_end(rdir, name).splitlines(True)[-n:]).strip()
    except FileNotFoundError:
        return "(no %s)" % name
    except OSError as e:
        return "(%s could not be read: %s)" % (name, e.strerror)


# ---------------------------------------------------------------------------------------------
# the run's record, kept where nothing the run serves can reach it, and the receipt left for a reader
#
# The receipt folder is serve's and the drive helper's to write in, so nothing in it decides what
# this file removes, signals or runs (claude-config#5352). The record the harness goes by is in the
# run's own folder (egress.kept_folder), with the run's copy of areas.json, its log of drive calls,
# its locks, and what the supervisor says of its stop. The receipt beside the run is a copy of that
# record, written whole after every change and never read back except to be compared with it: one
# that differs was rewritten by something else, and is refused by name (refused).

RECEIPT, RECEIPT_WAS, RECEIPT_LOCK = egress.RECEIPT, egress.RECEIPT_WAS, egress.RECEIPT_LOCK
AREAS, DRIVES, SUPERVISOR_LOCK, STOP_REASON = "areas.json", egress.DRIVES, "supervisor.lock", "stop-reason"
REFUSALS_KEPT = 20  # how many refusals of a rewritten receipt a record keeps


def kept(rdir, name):
    """A file of the run's own folder."""
    return os.path.join(egress.kept_folder(rdir), name)


def run_id(rdir):
    return os.path.basename(os.path.normpath(rdir))


def not_kept(rdir):
    """Refuse, by name, to go by a run that keeps no record of its own. Never returns.

    A run started by a harness from before the run's own folder has only the receipt beside it,
    which the app it served can rewrite. Nothing there is acted on: what it names is quoted, so a
    person can look before ending anything by hand."""
    try:
        there = egress.beside(rdir)
        if there is None:
            v.fail("receipt-missing", "no receipt %s at %s" % (run_id(rdir), egress.shown(rdir, RECEIPT)))
        said = v.app_json(there)
        said = said if isinstance(said, dict) else {}
        claims = "; ".join("%s %s" % (what, v.quoted(said.get(key), written=True)) for what, key in (
            ("it stopped at", "stopped_at"), ("its supervisor was process", "supervisor_pid"),
            ("serve's process group was", "serve_pgid"), ("the report stream's process group was", "egress_monitor_pgid"),
            ("its worktree was", "worktree")))
    except ValueError as e:
        claims = "it cannot be read (%s)" % e
    v.fail("run-not-kept", "run %s keeps no record of its own at %s, so nothing was signaled, removed or run for"
           " it: it was started by a harness from before that folder, and the receipt beside it, %s, can be"
           " rewritten by the app it served. Its app may still be running. What that receipt says, which nothing"
           " here went by: %s. Look with ps before ending anything by hand, and start a new run"
           % (run_id(rdir), egress.kept_folder(rdir), egress.shown(rdir, RECEIPT), claims))


def read_receipt(rdir):
    """The run's own record. A run that keeps none is refused by name (not_kept)."""
    try:
        with open(kept(rdir, RECEIPT), errors="replace") as f:
            return json.load(f)
    except FileNotFoundError:
        not_kept(rdir)


def write_whole(path, text, mode):
    """Write a file whole and rename it into place, never through a symlink left under its name."""
    tmp = path + ".tmp"
    try:
        os.unlink(tmp)
    except FileNotFoundError:
        pass
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    with os.fdopen(fd, "w", errors="replace") as f:
        f.write(text)
    os.replace(tmp, path)


def append_line(fd, line):
    """Append one line to the file open at `fd` in one write, and close it."""
    try:
        os.write(fd, line.encode("ascii", "strict"))
    finally:
        os.close(fd)


def update_receipt(rdir, first=False, **fields):
    """Merge fields into the run's own record under its lock, written whole and renamed into place,
    and leave a copy beside the run for a reader. Only `start` makes a record (`first`): for any
    other caller a run that keeps none is refused by name (not_kept).

    Before the copy is written over, what is beside the run is compared with the record, and a
    receipt something else rewrote is refused by name in the record itself (receipt_refused): the
    copy written next would otherwise put it right in silence. A copy that cannot be written is
    refused the same way and stops nothing: serve can leave a folder under its name. So is a
    receipt folder that is no longer a folder, with nothing compared or written through it."""
    try:
        lock = open(kept(rdir, RECEIPT_LOCK), "a", errors="replace")
    except FileNotFoundError:
        if first:
            v.fail("start-error", "the run's own folder, %s, could not be made, so run %s has no record and this could"
                   " not be written in one" % (egress.kept_folder(rdir), run_id(rdir)))
        not_kept(rdir)
    with lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            with open(kept(rdir, RECEIPT), errors="replace") as f:
                own = f.read()
        except FileNotFoundError:
            if not first:
                not_kept(rdir)
            rec = {}
        else:
            rec = json.loads(own)
            try:
                with open(kept(rdir, RECEIPT_WAS), errors="replace") as f:
                    was = f.read()
            except FileNotFoundError:
                was = own
            how = egress.differs(rdir, (own, was))
            if how:
                refuse(rec, how)
            write_whole(kept(rdir, RECEIPT_WAS), own, 0o600)
        rec.update(fields)
        text = json.dumps(rec, indent=2) + "\n"
        write_whole(kept(rdir, RECEIPT), text, 0o600)
        # Serve can write in the receipt folder, and a file opened there by name is opened wherever
        # a symlink left under that name leads, so the copy is made anew and renamed into place.
        try:
            egress.write_shown(rdir, RECEIPT, text, 0o666)
        except OSError as e:
            refuse(rec, "it could not be written again (%s%s)" % (
                e.strerror or type(e).__name__, ": %s" % e.filename if e.filename == rdir else ""))
            write_whole(kept(rdir, RECEIPT), json.dumps(rec, indent=2) + "\n", 0o600)
    return rec


def refuse(rec, how):
    rec["receipt_refused"] = ((rec.get("receipt_refused") or []) + [{"at": v.utc_now(), "how": how}])[-REFUSALS_KEPT:]


def refused(rec):
    """Why a run's receipt was refused, as the problem to raise, or None when it never was: the
    receipt beside the run differed from the run's own record, so something else rewrote it."""
    found = rec.get("receipt_refused")
    if not found:
        return None
    return ("receipt-disagrees", "the receipt beside run %s was not the run's own record: %s. Nothing in it was"
            " gone by: what was removed, signaled and run came from the run's own folder, and the receipt was"
            " written again from it. The app this run served can write that receipt, so stop this run and start"
            " a new run" % (rec.get("receipt_id"), "; ".join(
                "%s (found at %s)" % (v.quoted(r["how"], v.QUOTED_HOW_MOST), r["at"]) for r in found)))


# ---------------------------------------------------------------------------------------------
# the supervisor's lock: held for exactly the supervisor's life


def supervisor_alive(rdir):
    if not os.path.exists(kept(rdir, SUPERVISOR_LOCK)):
        return False
    with open(kept(rdir, SUPERVISOR_LOCK), "a", errors="replace") as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
        fcntl.flock(f, fcntl.LOCK_UN)
        return False


def wait_for_supervisor(rdir, timeout_s):
    """Block until the supervisor has exited, however it exited. Returns nothing; raises when hung."""
    f = open(kept(rdir, SUPERVISOR_LOCK), "a", errors="replace")

    def hung(signum, frame):
        raise TimeoutError()

    old = signal.signal(signal.SIGALRM, hung)
    signal.alarm(max(1, int(math.ceil(timeout_s))))
    try:
        fcntl.flock(f, fcntl.LOCK_EX)
    except TimeoutError:
        v.fail("supervisor-hung", "the supervisor of %s did not finish stopping within %ss; serve.log: %s"
               % (run_id(rdir), timeout_s, tail(rdir, "serve.log")))
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, old)
        f.close()


def listing_s(grace_s):
    return grace_s + PS_MAX_S + (LIST_TURNS + 1) * GONE_POLL_S + LIST_TURNS * (COLLECT_S + PS_MAX_S * 3)


def stop_wait_s(timeouts):
    return (timeouts["stop_s"] * 2 + LAST_WALK_WAIT_S + listing_s(timeouts["stop_s"]) + 30
            + egress.finish_budget_s(timeouts.get("egress_s", v.TIMEOUT_DEFAULTS["egress_s"])))


def stop_longest_s(timeouts):
    return stop_wait_s(timeouts) + timeouts["stop_s"] * 2 + KILLED_WAIT_S + COLLECT_S


def run_longest_s(timeouts):
    starting = (egress.CODESIGN_MAX_S + timeouts.get("egress_s", v.TIMEOUT_DEFAULTS["egress_s"])
                + len(egress.CANARY_PARTS) * egress.CANARY_RUN_MAX_S)
    return int(starting + timeouts["setup_s"] + timeouts["max_run_s"] + stop_longest_s(timeouts))


def cut_off_longest_s(timeouts):
    return timeouts["stop_s"] + LAST_WALK_WAIT_S + listing_s(0) + CUT_OFF_ROOM_S


def record_stop_reason(rdir, reason):
    """Record why the run is being stopped. False when an earlier request stands, whose reason is the one kept."""
    path = kept(rdir, STOP_REASON)
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL)
    except FileExistsError:
        return False
    try:
        os.write(fd, reason.encode("utf-8", "replace"))
    except OSError:
        # A reason that could not be written (a full disk) must not be left as an empty file: that
        # would stand as an earlier request for ever, and read as `stop`.
        with contextlib.suppress(OSError):
            os.unlink(path)
        raise
    finally:
        os.close(fd)
    return True


def request_stop(rdir, reason):
    record_stop_reason(rdir, reason)
    rec = read_receipt(rdir)
    pid = rec.get("supervisor_pid")
    # Signal only while the supervisor's lock is held (L1011), and only while the process under the
    # number is the one that started when the record says (signal_pinned). A held lock is not proof
    # the supervisor is alive: a `stop` that is recovering a run holds the same lock for its whole
    # recovery, and by then the supervisor's number may be another program's. Where nothing was
    # sent because the number is free or another's, the wait that follows sees the lock let go.
    if pid and supervisor_alive(rdir):
        started = rec.get("supervisor_started")
        why = signal_pinned(pid, started, signal.SIGTERM)
        if why is not None and started is None:
            v.fail("supervisor-unconfirmed", "the supervisor of %s (process %s) was not signalled: %s. Its lock is"
                   " still held, so it, or a `stop` recovering the run, may still be running. A run's record"
                   " holds no start time for its supervisor when a version of the harness that recorded none"
                   " started it, or when the supervisor's own start time could not be read as it began. Look with ps -o lstart=,command= -p %s before ending anything by hand, then run stop"
                   " again" % (run_id(rdir), pid, why, pid))
        if why is not None:
            say("verification: the supervisor (process %s) was not signalled: %s" % (pid, why))


def requested_reason(rdir, unrecorded="stop"):
    """Why the stop was asked for, as recorded; `unrecorded` when no reason could be recorded."""
    try:
        with open(kept(rdir, STOP_REASON), errors="replace") as f:
            reason = f.read().strip()
    except FileNotFoundError:
        return unrecorded
    return reason if reason in STOP_REASONS else "stop"


# ---------------------------------------------------------------------------------------------
# whether a later `stop` may recover a run by the numbers in its record (the third #3807 review)
#
# `stop`, finding the supervisor gone with no ending recorded, can only go by the process group
# numbers the run's record holds (setup's, serve's, the report stream's). Each is signaled only while
# its leader started when the record says (why_unpinned), but a leader that has gone pins nothing.
# That is sound for one case alone: a supervisor killed outright before it began to end its children,
# whose serve is as a rule still running and still has its number. A supervisor that began to end its
# groups itself, in a stop or a cut off, and then died or left before it could record an ending (a
# full disk is enough) leaves the same numbers in the receipt with nothing behind them.
#
# So the supervisor says which case it is, in a file in the run's own folder. It makes the file before
# it starts its first child, while a write can still be refused loudly, and REMOVES it as its first
# act when it begins to end its children. Removing a file is the one thing here that works on a
# disk with no room left (measured on a full APFS volume, 2026-11-27: a new one byte file and a
# rewritten receipt were refused; unlink, and emptying the file, both worked). `stop` signals a
# number from the receipt only while that file is there and whole. Gone, empty or unreadable all
# read as "no": every doubt falls on the side of signalling nothing.
#
# A SUPERVISOR NEVER SIGNALS OR COLLECTS SERVE, OR THE REPORT STREAM OF A MONITOR THAT STARTED, WHILE,
# FOR ALL IT CAN TELL, THE FILE IS STILL WHOLE (the fourth #3807 review). Those are the two numbers
# a receipt holds. The monitor has two children the rule does not cover, because their numbers are
# in no receipt and no `stop` can signal them: a report stream whose start failed, and its beat
# program, which egress.py ends whenever a heartbeat fails, at any time in a run. Removing the file
# is a call to the disk, which can refuse and can also hang, so the supervisor waits DISK_WAIT_S for
# it and goes on to its first signal only when the system has said the file is gone or emptied.
# When that is not CONFIRMED, a supervisor that still holds a child LEAVES (leave_unended): it
# signals nothing, collects nothing, runs no stop command and records no ending, exactly as if it
# had been killed outright, after one log line and one flush of at most DISK_WAIT_S each. Leaving
# kills the supervisor's own process group, which ends a ps or a git of its own still running. Its
# children then still hold their own numbers and the file still says so. A later `stop` ends serve
# by the receipt; the report stream ends by itself once the supervisor is gone (egress.STREAM_WATCHER),
# and `stop` signals it only where its start time still matches. What that costs: the app runs on
# until that `stop`. Two cases are no better
# than that. One is main's own gap, a supervisor killed outright: a serve that had already exited
# is collected by the system the moment the supervisor is gone, so unless something else in its
# group lives on, its number is free with the file whole. The other is a removal that was asked
# for, not answered in time, and lands late, in the supervisor's last waits or after it is gone:
# the file is then gone with nothing signalled, and a later `stop` signals no number from the
# record and exits 8.
#
# A YES IS REMEMBERED (the fifth #3807 review). The removal is asked for once per process: when the
# system has said the file is gone or emptied, forbid_recovery keeps the receipt folder in
# FORBIDDEN and answers from there afterwards. The file cannot come back while it is remembered as
# gone: allow_recovery is the one thing that makes it, it forgets the folder first, and a
# supervisor calls it before any other thread that asks for the removal exists. (Until the sixth
# #3807 review the lifeline's thread was started first, and a removal confirmed on it between the
# forgetting and the write would have been remembered with the file whole.) So a cut off that
# follows a stop in the same supervisor does not go back to a disk that may by then be hanging: it
# kills the children it holds, through signal_own, as the stop's own yes entitles it to. Before
# this, that cut off left with the app running and the file gone, and nothing could ever end the
# app. Whether an ending is then recorded is for the disk to say. cut_off reads the receipt before
# it kills, so on a disk still hanging it gets no further than that read: the kill comes from the
# limit's way out (`out` in cut_off_and_leave), cut_off_longest_s later, and nothing is
# written (the sixth #3807 review).


def recover_path(rdir):
    return kept(rdir, RECOVER_BY_RECEIPT)


def allow_recovery(rdir):
    """Say, in the run's own folder, that the run's process groups are still the run's: a `stop` that
    finds this supervisor gone with no ending may end them by the numbers in the run's record. Raises
    when it cannot be written, and the run then does not start. The one place the file is made, so
    it is also where a removal this process remembers is forgotten (see FORBIDDEN), before the write.
    Called only while no other thread that can ask for the removal exists: one confirmed between
    the forgetting and the write would be remembered with the file whole. supervise calls it before
    it starts the lifeline's thread, and a test holds that order (the sixth #3807 review)."""
    FORBIDDEN.discard(rdir)
    with open(recover_path(rdir), "w", errors="replace") as f:
        f.write(RECOVER_BY_RECEIPT_SAYS)


def remove_recovery(path):
    """Remove the file, or empty it where the system will not remove it; neither needs room on the
    disk. Returns None when the file is gone or emptied, else what the system said of the refusal."""
    for way in (os.unlink, lambda p: os.truncate(p, 0)):
        try:
            way(path)
            return None
        except FileNotFoundError:
            return None
        except OSError as e:
            refused = "%s: %s" % (type(e).__name__, e)
    return refused


def forbid_recovery(rdir):
    """Take that back: from here on this supervisor ends its children's groups itself, and their
    numbers can come free at any moment. Its first act in a stop and in a cut off, before any signal
    and before the project's stop command. Never raises, and never waits longer than DISK_WAIT_S and
    one log line. True ONLY when the system said, in that time, that the file is gone or emptied, or
    had said so to this process before (see FORBIDDEN): the disk is then not asked again, since the
    file cannot have come back and a disk that has begun to hang would only fail to say so. False
    when it refused both or had not answered: the file may still be whole, which is said in the log,
    and the caller must then end no child (see leave_unended)."""
    if rdir in FORBIDDEN:
        return True
    path = recover_path(rdir)
    done, said = within(DISK_WAIT_S, remove_recovery, path)
    if done and said is None:
        FORBIDDEN.add(rdir)
        return True
    say_within("verification: %s could not be confirmed removed or emptied (%s)"
               % (path, said if done else why_not(said)))
    return False


def holds_a_child(proc, monitor):
    """Whether this process still holds a child whose group it would go on to signal or collect
    (see held): serve, or its monitor's report stream. One it was given and has since collected is
    not held: the stream of a monitor that failed its own start is collected then and kept on the
    monitor, and a supervisor with nothing else has no number to leave for (the fifth #3807 review).
    A `stop` from another process holds neither."""
    return held(proc) or held(getattr(monitor, "proc", None))


def stream_started(monitor):
    """When the report stream's leader started (see process_started), read while this supervisor
    holds it uncollected, so the pid is still its own; None when it cannot be read, and a later
    `stop` then signals no number for the stream (see finish_egress)."""
    return pinned_start(monitor.proc.pid)


def leave_unended(rdir, leave=None):
    """What a supervisor that holds a child does when forbid_recovery said False: it leaves, as if
    it had been killed outright. forbid_recovery says False only to a process the system has never
    told the file is gone (see FORBIDDEN), and every signal to serve's group or to the report
    stream of a monitor that started, and every collecting of either, comes after a yes. So this
    supervisor has signalled and collected neither number in the receipt, has run no stop command
    and has recorded no ending, and while the file is whole a later `stop` ends serve by the
    receipt's number; the report stream ends by itself once this supervisor is gone. (A monitor that fails its own start ends the stream it had begun, and its
    beat program whenever a heartbeat fails, file or no file: neither number is ever in a receipt,
    so no `stop` can signal one.) Says so in the log first, which
    with the flush in leave_now is up to two waits of DISK_WAIT_S. With the real `leave` this never
    returns, and that leave kills the supervisor's own process group, which ends a ps or a git of
    its own still running (see leave_now); a stand in's return is passed on as None.

    What the log line cannot promise: a removal that was asked for and not answered in time may
    still land, in those two waits or after the supervisor is gone. The file is then gone with
    nothing signalled, and a later `stop` signals no number from the record and exits 8 saying so.
    The line says both."""
    say_within("verification: leaving without ending the run: the system has not told this supervisor that %s is"
               " gone, so it has signalled neither process group in the receipt, serve's or the report stream's,"
               " has collected neither, and has recorded no ending. Serve's is left running, and the report stream"
               " ends by itself once this supervisor is gone. While that file is whole `run_session.py stop` ends"
               " serve by the number in the receipt, as it does for a supervisor that was killed outright. If the"
               " removal this supervisor asked for lands after all, `stop` signals no group number from the"
               " receipt, ends only what the last list of processes this supervisor wrote (started.json) or the"
               " record of which process started which (lineage.json) names, exits 8 and says so"
               % recover_path(rdir))
    (leave or leave_now)()
    return None


def recovery_allowed(rdir):
    """Whether `stop` may end this run's process groups by the numbers in its record: only while
    the supervisor's file is there and whole. A run started by a version of this file older than
    that file has none, and reads as no."""
    try:
        with open(recover_path(rdir), errors="replace") as f:
            return f.read() == RECOVER_BY_RECEIPT_SAYS
    except OSError:
        return False


# ---------------------------------------------------------------------------------------------
# stopping


def live_members(pgid):
    if not pgid:
        return []
    out = subprocess.run(["ps", "-A", "-o", "pid=,pgid=,stat="], capture_output=True, text=True, errors="replace")
    if out.returncode != 0:
        v.fail("ps-failed", "ps could not list processes: %s" % out.stderr.strip())
    live = []
    for line in out.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] == str(pgid) and not parts[2].startswith("Z"):
            live.append(int(parts[0]))
    return live


def signal_group(pgid, sig):
    try:
        os.killpg(pgid, sig)
    except ProcessLookupError:
        return False  # the group is already empty
    except PermissionError:
        # Nothing in the group is ours to signal: macOS says this of a group whose only member is a
        # leader that has exited and is not yet collected, and of another user's processes.
        return False
    return True


def process_started(pid):
    """When the process `pid` started, to the microsecond, as the kernel keeps it, or None when no
    process has that pid. A pid with its start time names one process for good: the system hands
    a freed number to a new process with a later start time. Raises OSError when it cannot be read,
    and on Linux ValueError for a /proc line it cannot parse. The monitor's reader of the process table knows serve by the same reading (egress.py)."""
    return egress.process_started(pid)


def pinned_start(pid):
    """When the process `pid` started, for the run's record, read while this process holds it as an
    uncollected child (or is it), so the number is still its own; None when it cannot be read, and
    nothing is then ever signaled by that number from the record (see why_unpinned)."""
    try:
        return process_started(pid)
    except (OSError, ValueError):
        return None


# EVERY SIGNAL TO A NUMBER THE RUN RECORDED GOES THROUGH why_unpinned (claude-config#5491): a number
# read from the run's record, or from the monitor's record of the process table, is signaled only
# while the process under it is the one that started when the record says. A number with no start
# time recorded, which is every number a run started by an older harness recorded, is signaled by
# nothing, and the receipt names it as left. test_run_session_cutoff.SignalScanTests refuses a new
# signal anywhere in these scripts that is not in a function it names, each with why it may send one.


NO_PROCESS = "no process has that number now"


def why_unpinned(number, started):
    """None while the process under `number` is the one that started at `started` (see
    process_started), and otherwise why not, in words that follow the number's name."""
    if started is None:
        return "the run's record holds no start time for it, so nothing pins the number"
    try:
        now = process_started(number)
    except (OSError, ValueError) as e:
        return "when the process under it started could not be read (%s), so nothing pins the number" % e
    if now is None:
        return NO_PROCESS
    if now != started:
        return ("the process under it now started at %s, not at %s as the record says, so the number is another"
                " program's" % (now, started))
    return None


def signal_pinned(number, started, sig, group=False):
    """Send `sig` to the process `number`, or with `group` to the process group it leads, only while
    why_unpinned says nothing against it. Returns why nothing was sent, or None once it was. The
    read and the signal are a few instructions apart, with nothing to hold the number between them."""
    why = why_unpinned(number, started)
    if why is not None:
        return why
    if group:
        return None if signal_group(number, sig) else "its process group had no member this user may signal"
    try:
        os.kill(number, sig)
    except OSError as e:
        return "the system refused the signal (%s)" % e
    return None


def end_pinned_group(pgid, started, first, limit_s):
    """End a process group the run's record names, for a `stop` that holds no child to pin it:
    `first` (SIGTERM, or SIGKILL at once), and SIGKILL to what has not gone limit_s later, then
    limit_s more. The first signal is sent only while the group's leader started at `started`.
    The SIGKILL is sent without that check, since the leader is often what the SIGTERM ended, and
    only right after the group was seen with a member: POSIX keeps a number from being handed to
    a new process while a process group goes by it, so the group is still the one first signaled.
    Returns (why nothing was sent, or None once the first signal was; whether the group was seen
    empty at the end). Raises as live_members does."""
    why = signal_pinned(pgid, started, first, group=True)
    if why is not None:
        return why, None
    if first != signal.SIGKILL and not wait_gone(pgid, limit_s):
        signal_group(pgid, signal.SIGKILL)
    return None, wait_gone(pgid, limit_s)


def may_still_run(pgid):
    """Whether something may still be running in a process group under `pgid`, which was not
    signaled: a member ps lists, or a list that cannot be made. A stop names such a group and
    exits 8 (group-unconfirmed), since what is left of the run may be in it."""
    try:
        return bool(live_members(pgid))
    except (v.VerificationError, OSError, subprocess.SubprocessError):
        return True


# A NUMBER IS SIGNALLED ONLY WHILE SOMETHING THIS PROCESS HOLDS PINS IT TO ITS OWN CHILD (the second
# #3807 review). A process group's number is its leader's pid. The system keeps that number for the
# leader, and so for its group, for as long as the leader is a child of this process that has not
# been collected, whether it is running or has exited. Once it is collected and the group is empty
# the number is free, and the system gives it to a new process within minutes: on this Mac every
# number came round about every 90 seconds. A signal sent to it then lands on whatever has it now.
# So every signal this file sends to a child's group goes through signal_own, which sends while the
# child is uncollected and not otherwise, and serve is collected in one place, collect, which a stop
# calls LAST, after it has signalled serve's group and waited for it. No supervisor signals a number
# read from the run's record: only `stop` does, below, and only through why_unpinned. Three signals a supervisor sends do NOT go through
# signal_own: the egress monitor's own, in egress.py (stop_stream, twice, to the report stream's
# group, and _end_beat_program, to the beat program's). Each follows a poll or a timed out wait on
# the same child; the stream's are sound because only the main thread collects the stream, and the
# beat program's has a gap of a few instructions against the heartbeat thread.
#
# `stop`, finding the supervisor gone with no ending, is the one caller that signals a number read
# from the receipt: it has no child to hold. It does so only while the supervisor's file says the
# groups were never ended by the supervisor itself (see forbid_recovery), which is the case of a
# supervisor killed outright. Even then each number is signaled only while the process under it
# started when the record says (why_unpinned).


def held(child):
    """Whether `child`, a Popen of this process or a stand in for one, still pins its own number."""
    return child is not None and child.returncode is None and not child.__dict__.get("lost")


def signal_own(child, sig):
    """Signal the process group `child` leads, only while `child` pins that number (see held).

    Returns whether the group had a member to signal, or None, with nothing sent, when nothing pins
    the number: the child was collected, or something else is collecting it at this moment. The
    check and the signal are made under PIN, which collect takes too, and under the lock a real
    Popen collects under, which the egress monitor's own waits on its stream take: so no thread can
    collect the child between the check and the signal."""
    if child is None:
        return None
    inner = child.__dict__.get("_waitpid_lock")
    with PIN:
        if inner is not None and not inner.acquire(timeout=COLLECTING_WAIT_S):
            return None  # a wait with no limit holds it: that waiter may collect the child at any moment
        try:
            if not held(child):
                return None
            return signal_group(child.pid, sig)
        finally:
            if inner is not None:
                inner.release()


def collect(child, limit_s):
    """Collect a child of this process that has exited, waiting up to limit_s for it. Returns its
    exit as a Popen gives one (minus the signal that ended it), or None when it had not gone by the
    limit or its exit cannot be known. Once this returns an exit the child's number is nobody's,
    and `returncode` says so to every later signal_own. A poll on the condition, with a limit."""
    deadline = time.monotonic() + limit_s
    while True:
        with PIN:
            if child.returncode is not None:
                return child.returncode
            if child.__dict__.get("lost"):
                return None
            try:
                got, status = os.waitpid(child.pid, os.WNOHANG)
            except ChildProcessError:
                child.lost = True
                return None
            if got == child.pid:
                child.returncode = os.waitstatus_to_exitcode(status)
                return child.returncode
        if time.monotonic() >= deadline:
            return None
        time.sleep(GONE_POLL_S)


def exit_seen_kqueue(pid, limit_s):
    """Wait up to limit_s for the process to exit, by a kernel event. It is not collected."""
    with contextlib.closing(select.kqueue()) as kq:
        watch = select.kevent(pid, select.KQ_FILTER_PROC, select.KQ_EV_ADD | select.KQ_EV_ONESHOT,
                              select.KQ_NOTE_EXIT)
        try:
            seen = kq.control([watch], 1, max(0, limit_s))
        except ProcessLookupError:
            return True
        for event in seen:
            # A process that has already exited cannot be watched: the kernel says "no such process".
            if event.flags & select.KQ_EV_ERROR and event.data != errno.ESRCH:
                raise OSError(event.data, os.strerror(event.data))
        return bool(seen)


def exit_seen_waitid(pid, limit_s):
    """Wait up to limit_s for the child to exit, asking the system without collecting (WNOWAIT)."""
    deadline, delay = time.monotonic() + limit_s, 0.0005
    while True:
        if os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT) is not None:
            return True
        left = deadline - time.monotonic()
        if left <= 0:
            return False
        delay = min(delay * 2, left, 0.05)
        time.sleep(delay)


def exit_seen_ps(pid, limit_s):
    """Wait up to limit_s for the child to exit, reading its state from ps. The last resort."""
    deadline, delay = time.monotonic() + limit_s, 0.005
    while True:
        out = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True, errors="replace")
        if out.returncode not in (0, 1) or (out.returncode == 1 and out.stderr.strip()):
            raise OSError(errno.EIO, "ps could not read process %s: %s" % (pid, out.stderr.strip()[-200:]))
        state = out.stdout.strip()
        if not state or state.startswith("Z"):
            return True
        left = deadline - time.monotonic()
        if left <= 0:
            return False
        delay = min(delay * 2, left, 0.5)
        time.sleep(delay)


# The ways of seeing a child exit WITHOUT collecting it, best first; None where this machine has not
# got one. macOS has kqueue, and waitid only from Python 3.13; Linux has waitid; ps is everywhere.
EXIT_WATCHES = (exit_seen_kqueue if hasattr(select, "kqueue") else None,
                exit_seen_waitid if hasattr(os, "waitid") else None,
                exit_seen_ps)


def exited(child, limit_s):
    """True once `child` has exited, waiting up to limit_s, and False when it had not by then. The
    child is NOT collected by this, so its number stays its own and its group can still be signalled
    by it (see held). A child already collected has exited. A way of watching that fails gives way
    to the next, and when the last has failed too the answer is None, at once: it CANNOT BE TOLD
    whether the child has gone. None is never True, so a child nothing can watch is never taken
    for gone, and nothing is raised into the stop that asked."""
    if not held(child):
        return True
    ways = [w for w in EXIT_WATCHES if w is not None]
    for n, way in enumerate(ways, 1):
        try:
            return way(child.pid, limit_s)
        except (OSError, subprocess.SubprocessError) as e:
            say("verification: %s could not watch process %s (%s: %s); %s"
                % (getattr(way, "__name__", "a watch"), child.pid, type(e).__name__, e,
                   "trying another way" if n < len(ways) else "no way of watching it is left"))
    return None


def wait_gone(pgid, timeout_s):
    attempts = max(1, int(timeout_s / GONE_POLL_S))
    for _ in range(attempts):
        if not live_members(pgid):
            return True
        nap(GONE_POLL_S)
    return not live_members(pgid)


# WHAT A RUN STARTED OUTSIDE ITS PROCESS GROUPS (claude-config#5444). A process that serve, setup or
# a drive call started in a session of its own is in none of the groups above, and no child of this
# process pins its number. What says it is the run's is the monitor's record of the process table
# (egress.Kernel.still_running), and what pins its number is the time it started, which the kernel
# keeps: a freed number goes to a process that started later. So each signal below goes to ONE
# process, never a group, and only while the process under the number is the one that started when
# the number was pinned.


def look_now(monitor):
    """Have the monitor read the whole process table now, so that what is there is tied to its
    parent before a signal from here ends the parent. Never raises: a look that cannot be taken
    costs a tie, and the list a stop asks for afterwards says so when the table cannot be read."""
    look = getattr(monitor, "look", None)
    if look is None:
        return
    try:
        look()
    except Exception as e:
        say("verification: the process table could not be looked at: %s: %s" % (type(e).__name__, e))


def signal_started(pid, started, sig):
    """Signal the one process `pid`, only while it is the process that started at `started` (see
    process_started). Returns whether the signal was sent: False when no process has the number,
    another has it now, its start cannot be read, or the system refused the signal (signal_pinned)."""
    return signal_pinned(pid, started, sig) is None


def still_there(pinned):
    """Which of `pinned`, a start time by pid, are still running: there, not exited and waiting to
    be collected, and the process that started then. Raises as live_members does when ps fails."""
    running = running_pids()
    return [pid for pid, started in pinned.items() if pid in running and process_started(pid) == started]


def running_pids():
    out = subprocess.run(["ps", "-A", "-o", "pid=,stat="], capture_output=True, text=True, errors="replace",
                         timeout=PS_MAX_S)
    if out.returncode != 0:
        v.fail("ps-failed", "ps could not list processes: %s" % out.stderr.strip())
    running = set()
    for line in out.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].isdigit() and not parts[1].startswith("Z"):
            running.add(int(parts[0]))
    return running


def parent_table():
    out = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,stat=,comm="], capture_output=True, text=True,
                         errors="replace", timeout=PS_MAX_S)
    if out.returncode != 0:
        raise OSError("ps could not list processes: %s" % out.stderr.strip())
    table = {}
    for line in out.stdout.splitlines():
        parts = line.split(None, 3)
        if len(parts) >= 3 and parts[0].isdigit() and parts[1].isdigit() and not parts[2].startswith("Z"):
            table[int(parts[0])] = (int(parts[1]), os.path.basename(parts[3].strip()) if len(parts) > 3 else "")
    if not table:
        raise OSError("ps listed no process")
    return table


def wait_ended(pinned, there, limit_s):
    """Wait up to limit_s for each of `there` to go. Returns the ones still running then."""
    deadline = time.monotonic() + limit_s
    while there and time.monotonic() < deadline:
        nap(GONE_POLL_S)
        there = still_there({pid: pinned[pid] for pid in there})
    return there


def pin_started(monitor):
    lister = getattr(monitor, "still_running", None)
    if lister is None:
        return None, None, None, NOT_WATCHED
    try:
        listed = lister()
    except Exception as e:
        return None, None, None, ("%s" % e if isinstance(e, egress.Unavailable) else "%s: %s" % (type(e).__name__, e))
    pinned, entries, unread = {}, {}, []
    for rec, whose in listed:
        pid = rec["pid"]
        entry = {"pid": pid, "process": rec.get("name") or "a process with no name", "whose": whose}
        try:
            started = process_started(pid)
        except (OSError, ValueError) as e:
            unread.append(dict(entry, why="when it started could not be read, so nothing pinned its number and it"
                                          " was not signalled: %s" % e))
            continue
        if started is None:
            continue
        if rec.get("started") is None:
            unread.append(dict(entry, why="when it started was not read as the process table first showed it, so"
                                          " nothing pinned its number and it was not signaled"))
            continue
        if rec["started"] != started:
            continue
        pinned[pid], entries[pid] = started, entry
    return pinned, entries, unread, None


class LastList:
    def __init__(self, rdir):
        self.path, self.partial, self.mark_unread = kept(rdir, LAST_LIST), None, None

    def still_running(self):
        try:
            with open(self.path, errors="replace") as f:
                said = json.load(f)
        except FileNotFoundError:
            raise egress.Unavailable(NOT_WATCHED)
        except (OSError, ValueError) as e:
            raise egress.Unavailable(LIST_UNREAD % (self.path, "%s: %s" % (type(e).__name__, e)))
        why = said.get("why") if isinstance(said, dict) else None
        if why:
            raise egress.Unavailable(LIST_UNMADE % why)
        try:
            listed = [({"pid": e["pid"], "name": e["process"], "started": e["started"]}, e["whose"])
                      for e in said["processes"]]
            if not all(isinstance(rec["pid"], int) and rec["pid"] > 1 and isinstance(rec["name"], str)
                       and isinstance(rec["started"], str) and whose in egress.MARK_PARTS for rec, whose in listed):
                raise ValueError("an entry that is not a process the run started")
        except (KeyError, TypeError, ValueError) as e:
            raise egress.Unavailable(LIST_UNREAD % (self.path, "%s: %s" % (type(e).__name__, e)))
        later, unread = said.get("later"), said.get("mark_unread")
        self.partial = LIST_LAST % said.get("at") + (LIST_LATER % (said.get("later_at"), later) if later else "")
        self.mark_unread = still_unread(unread) if isinstance(unread, list) else None
        return listed


def still_unread(entries):
    entries = [e for e in entries if isinstance(e, dict) and type(e.get("pid")) is int]
    try:
        running = running_pids()
    except (v.VerificationError, OSError, subprocess.SubprocessError) as err:
        return [dict(e, why="%s%s" % (e.get("why"), UNREAD_UNCHECKED % err)) for e in entries]
    there = []
    for e in entries:
        if e["pid"] not in running:
            continue
        if "started" in e:
            try:
                now = process_started(e["pid"])
            except (OSError, ValueError):
                now = e["started"]
            if now != e["started"]:
                continue
        elif isinstance(e.get("seen"), (int, float)) and type(e["seen"]) is not bool:
            try:
                now = process_started(e["pid"])
                later = now is not None and os_clock.on_wall(float(now)) > e["seen"] + egress.TIE_EARLY_S
            except (OSError, ValueError, os_clock.Unread):
                later = False
            if later:
                continue
        there.append(e)
    return there


def with_starts(entries, listed_at=None):
    out = []
    for e in entries:
        if "started" not in e:
            seen = e.get("seen", listed_at)
            try:
                started = process_started(e["pid"])
                if started is not None and seen is not None and \
                        os_clock.on_wall_by(float(started), time.time) > seen + egress.TIE_EARLY_S:
                    continue
            except (OSError, ValueError, os_clock.Unread):
                started = None
            if started is not None:
                e = dict(e, started=started)
            elif "seen" not in e:
                e = dict(e, seen=time.time() if seen is None else seen)
        out.append(e)
    return out


def a_member(entry):
    return (isinstance(entry, dict) and type(entry.get("pid")) is int and entry["pid"] > 1
            and isinstance(entry.get("process"), str) and isinstance(entry.get("started"), str)
            and entry.get("whose") in egress.MARK_PARTS)


def machine_clock():
    return time.clock_gettime(time.CLOCK_MONOTONIC)


class Lineage:
    def __init__(self, rdir, table=None, started=None, clock=time.time):
        self.rdir = rdir
        self.path = kept(rdir, LINEAGE)
        self.table = table or (lambda: parent_table())
        self.started = started or (lambda pid: process_started(pid))
        self.clock = clock
        self.lock = threading.RLock()
        self.members, self.unread, self.why, self.later, self.at = {}, [], None, None, None
        self.failed_at, self.walked = None, None
        self.dropped, self.written, self.write_failed = set(), None, False
        self._load()

    def _on_disk(self):
        with open(self.path, "rb") as f:
            said = json.loads(f.read().decode("utf-8", errors="strict"))
        members = said["members"]
        if not isinstance(members, list) or not all(a_member(m) for m in members):
            raise ValueError("an entry that is not a process the run started")
        for m in members:
            float(m["started"])
        unread = said.get("unread")
        return said, members, [u for u in unread if isinstance(u, dict) and type(u.get("pid")) is int] \
            if isinstance(unread, list) else []

    def _load(self):
        try:
            said, members, unread = self._on_disk()
        except FileNotFoundError:
            return
        except (OSError, ValueError, KeyError, TypeError) as e:
            self.why = LINEAGE_UNREAD % (self.path, "%s: %s" % (type(e).__name__, e))
            return
        self._merge(members, unread)
        self._merge_walks(said)

    def _reread(self):
        try:
            said, members, unread = self._on_disk()
        except FileNotFoundError:
            self.why = None
            return True
        except (OSError, ValueError, KeyError, TypeError) as e:
            self.why = LINEAGE_UNREAD % (self.path, "%s: %s" % (type(e).__name__, e))
            return False
        self.why = None
        self._merge(members, unread)
        self._merge_walks(said)
        return True

    def _merge_walks(self, said):
        walked, failed_at = (said.get(k) if isinstance(said.get(k), (int, float)) else 0.0
                             for k in ("walked", "failed_at"))
        if self.walked is None or walked > self.walked:
            self.walked, self.at = walked, said.get("at")
        if said.get("later") and (self.later is None or failed_at > self.failed_at):
            self.later, self.failed_at = said["later"], failed_at
        self._settle()

    def _settle(self):
        if self.later is not None and self.walked is not None and self.walked > self.failed_at:
            self.later, self.failed_at = None, None

    def _merge(self, members, unread):
        for m in members:
            m = {k: m[k] for k in ("pid", "process", "started", "whose")}
            mine = self.members.get(m["pid"])
            if (m["pid"], m["started"]) in self.dropped:
                continue
            if mine is None or float(m["started"]) > float(mine["started"]):
                self.members[m["pid"]] = m
        named = {u["pid"] for u in self.unread}
        self.unread = self.unread + [u for u in unread if u["pid"] not in named and u["pid"] not in self.members
                                     and ("unread", u["pid"], u.get("seen")) not in self.dropped]

    def failure(self):
        return self.why or self.later

    def listed(self):
        with self.lock:
            return [dict(self.members[pid]) for pid in sorted(self.members)]

    def tie(self, pid, whose, process):
        with self.lock:
            named = False
            try:
                started = self.started(pid)
            except (OSError, ValueError) as e:
                self.unread = [u for u in self.unread if u["pid"] != pid] + [
                    {"pid": pid, "process": process, "whose": whose, "why": NO_START % e, "seen": self.clock()}]
                named = True
            else:
                if started is not None and pid > 1:
                    self.members[pid] = {"pid": pid, "process": process, "started": started, "whose": whose}
                    named = True
            return self._write() and named

    def _still_unread(self, table, judged):
        there = []
        for u in self.unread:
            if u["pid"] in self.members:
                continue
            if (u["pid"], u.get("seen")) not in judged:
                there.append(u)
                continue
            if u["pid"] not in table:
                continue
            try:
                now = self.started(u["pid"])
                later = now is not None and isinstance(u.get("seen"), (int, float)) and \
                    os_clock.on_wall_by(float(now), self.clock) > u["seen"] + egress.TIE_EARLY_S
            except (OSError, ValueError, os_clock.Unread):
                later = False
            if later:
                continue
            there.append(u)
        return there

    def grow(self, tied=()):
        with self.lock:
            self._reread()
            for entry, started in tied:
                member = {"pid": entry["pid"], "process": entry["process"], "started": started, "whose": entry["whose"]}
                if a_member(member):
                    self.members[member["pid"]] = member
            if not self.members and not self.unread:
                return
            judged = {pid: member["started"] for pid, member in self.members.items()}
            judged_unread = {(u["pid"], u.get("seen")) for u in self.unread}
            at, began = self.clock(), machine_clock()
        try:
            table = self.table()
        except Exception as e:
            with self.lock:
                self.later, self.failed_at = LINEAGE_FAILED % ("%s: %s" % (type(e).__name__, e)), machine_clock()
                self._write()
            return
        with self.lock:
            anchors = []
            for pid, member in list(self.members.items()):
                try:
                    now = self.started(pid) if pid in table else None
                except (OSError, ValueError):
                    continue
                if now == member["started"]:
                    anchors.append(pid)
                elif judged.get(pid) == member["started"]:
                    self.dropped.add((pid, member["started"]))
                    del self.members[pid]
            below = {}
            for pid, (parent, _) in table.items():
                below.setdefault(parent, []).append(pid)
            unread = self._still_unread(table, judged_unread)
            while anchors:
                parent = anchors.pop()
                for pid in below.get(parent, ()):
                    if pid in self.members:
                        continue
                    name = table[pid][1] or "a process with no name"
                    try:
                        started = self.started(pid)
                        after = started is not None and \
                            os_clock.on_wall_by(float(started), self.clock) > at + egress.TIE_EARLY_S
                    except (OSError, ValueError, os_clock.Unread) as e:
                        if pid not in {u["pid"] for u in unread}:
                            unread.append({"pid": pid, "process": name, "whose": self.members[parent]["whose"],
                                           "why": NO_START % e, "seen": at})
                        continue
                    if started is None or after:
                        continue
                    self.members[pid] = {"pid": pid, "process": name, "started": started,
                                         "whose": self.members[parent]["whose"]}
                    anchors.append(pid)
            kept_now = {(u["pid"], u.get("seen")) for u in unread}
            self.dropped.update(("unread", u["pid"], u.get("seen")) for u in self.unread
                                if (u["pid"], u.get("seen")) not in kept_now)
            self.unread = unread
            if self.walked is None or began > self.walked:
                self.walked, self.at = began, v.utc_now()
            self._settle()
            self._write()

    def _unwritten(self, e):
        if not self.write_failed:
            say("verification: the record of which process started which could not be written for a later"
                " stop: %s: %s" % (type(e).__name__, e))
        self.write_failed = True

    def _write(self):
        try:
            fd = os.open(kept(self.rdir, LINEAGE_HELD), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        except OSError as e:
            self._unwritten(e)
            return False
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            if not self._reread():
                if not self.write_failed:
                    say("verification: %s, so it was left as it is and not written over" % self.why)
                self.write_failed = True
                return False
            said = {"members": self.listed(), "unread": self.unread, "at": self.at, "later": self.later,
                    "failed_at": self.failed_at, "walked": self.walked}
            if said != self.written:
                write_whole(self.path, json.dumps(said) + "\n", 0o600)
                self.written = said
            return True
        except OSError as e:
            self._unwritten(e)
            return False
        finally:
            os.close(fd)


def lineage_of(rdir):
    with LINEAGE_LOCK:
        if rdir not in LINEAGES:
            LINEAGES[rdir] = Lineage(rdir)
        return LINEAGES[rdir]


def tie_root(rdir, pid, whose, process):
    try:
        return lineage_of(rdir).tie(pid, whose, process)
    except Exception as e:
        say("verification: %s (process %s) could not be put in the record of which process started which: %s: %s"
            % (process, pid, type(e).__name__, e))
        return False


def list_started(rdir, monitor):
    pinned, entries, unread, why = pin_started(monitor)
    measured = getattr(monitor, "mark_unread", None) if pinned is not None else None
    lineage = lineage_of(rdir)
    lineage.grow([(entries[pid], pinned[pid]) for pid in pinned] if pinned else ())
    members = lineage.listed()
    short = "; ".join(said for said in ((why if pinned is None else None), lineage.failure()) if said) or None
    if pinned is None and not members and not lineage.unread:
        return None, None, None, short, None, None
    pinned, entries, unread = dict(pinned or {}), dict(entries or {}), list(unread or [])
    for m in members:
        if m["pid"] not in pinned:
            pinned[m["pid"]], entries[m["pid"]] = m["started"], {k: m[k] for k in ("pid", "process", "whose")}
    unread = [u for u in unread if u["pid"] not in pinned]
    named_now = set(pinned) | {e["pid"] for e in unread}
    unread.extend({k: u[k] for k in ("pid", "process", "whose", "why") if k in u}
                  for u in lineage.unread if u.get("pid") not in named_now)
    return pinned, entries, unread, None, short, measured


def keep_list(rdir, monitor, done):
    last, good, failed, unkept = None, None, False, False
    lineage = lineage_of(rdir)
    while not done.wait(LIST_WRITE_S):
        pinned, entries, listed_at = None, None, time.time()
        try:
            pinned, entries, unread, why = pin_started(monitor)
            if pinned is None and good is not None:
                said, made = dict(good, later=why), good["at"]
            elif pinned is None:
                said, made = {"processes": None, "why": why}, None
            else:
                marks = getattr(monitor, "mark_unread", None)
                more = unread + [u for u in lineage.unread if u["pid"] not in {e["pid"] for e in unread}]
                said, made = {"processes": [dict(entries[pid], started=pinned[pid]) for pid in sorted(pinned)],
                              "why": None, "mark_unread": None if marks is None and not more else
                              with_starts(list(marks or []) + more, listed_at)}, None
            if said != last:
                now = v.utc_now()
                write_whole(kept(rdir, LAST_LIST), json.dumps(dict(said, at=made or now, later_at=made and now))
                            + "\n", 0o600)
                last = said
                if pinned is not None:
                    good = dict(said, at=now)
        except Exception as e:
            if not failed:
                say("verification: the list of what the run started could not be kept for a later stop: %s: %s"
                    % (type(e).__name__, e))
            failed = True
        try:
            lineage.grow([(entries[pid], pinned[pid]) for pid in pinned] if pinned else ())
        except Exception as e:
            if not unkept:
                say("verification: the record of which process started which could not be kept while the run"
                    " went on: %s: %s" % (type(e).__name__, e))
            unkept = True


def kill_started(monitor, rdir=None):
    listed = pin_started(monitor)[0] or {}
    for pid, started in listed.items():
        signal_started(pid, started, signal.SIGKILL)
    if rdir is None:
        return
    for pid, started in (list_started(rdir, monitor)[0] or {}).items():
        if listed.get(pid) != started:
            signal_started(pid, started, signal.SIGKILL)


def end_started(rdir, monitor, grace_s, kill_only=False):
    """End every process the run started outside its process groups that is still running.

    Each is asked to end (SIGTERM) and given grace_s, then killed and given COLLECT_S; with
    kill_only it is killed at once. A process started while that went on is in no list made
    before it, so the list is made again after each kill, and what is new in it is killed at once,
    until a list holds nothing new. A list is made LIST_TURNS times and no more: where the last
    one still held new processes, those are killed and waited for like the others, nothing is
    listed after them, and the answer is that the list was not a whole one.

    Returns (ended, left, unread, mark_unread), mark_unread being None unless this stop's own last
    listing was made: `ended`, an entry for each process a stop of this run
    signalled and saw gone, this one's and any earlier one's in this process; `left`, an entry
    with its reason for each process known to be still running at the end; and `unread`, None
    where the list was a whole one, and otherwise why it was not: what the run started could not
    be listed, could not be read once it was signalled, or was still growing. A process known to
    be still running is in `left` whatever `unread` says. `left` is None only where the list was
    not whole and no process is known to be still running: that is not an empty list, which says
    all of them ended. Never raises."""
    measured = [None]
    ended, left, unread = end_listed(rdir, monitor, grace_s, kill_only, measured)
    return ended, left, unread, measured[-1]


def end_listed(rdir, monitor, grace_s, kill_only, measured):
    if rdir not in ALSO_ENDED:
        ALSO_ENDED[rdir] = []
    ended, left, dealt, found = ALSO_ENDED[rdir], [], set(), []

    def not_whole(why):
        return ended, left or None, why

    for turn in range(LIST_TURNS):
        pinned, entries, unread, why, short, marks = list_started(rdir, monitor)
        measured.append(marks)
        if pinned is None:
            return not_whole(why if turn == 0 else "what the run started could not be listed again once the stop had"
                             " ended what it first listed: %s" % why)
        partial = "; ".join(said for said in (getattr(monitor, "partial", None), short) if said) or None
        left.extend(e for e in unread if e["pid"] not in [known["pid"] for known in left])
        new = {pid: started for pid, started in pinned.items() if (pid, started) not in dealt}
        dealt.update(new.items())
        sent, killed = set(), set()
        try:
            there = still_there(new) if new else []
            if not there:
                return not_whole(partial) if partial else (ended, left, None)
            found = [entries[pid] for pid in there]
            if turn == 0 and not kill_only:
                sent.update(pid for pid in there if signal_started(pid, new[pid], signal.SIGTERM))
                there = wait_ended(new, there, grace_s)
            killed.update(pid for pid in there if signal_started(pid, new[pid], signal.SIGKILL))
            there = wait_ended(new, there, COLLECT_S)
        except (v.VerificationError, OSError, ValueError, subprocess.SubprocessError) as e:
            for pid, started in new.items():
                signal_started(pid, started, signal.SIGKILL)
            return not_whole("which of the processes the run started (%s) were still running could not be read, so"
                             " each was killed unread: %s%s"
                             % (named([entries[pid] for pid in new]),
                                "" if isinstance(e, v.VerificationError) else type(e).__name__ + ": ", e))
        for pid in new:
            if pid in there:
                left.append(dict(entries[pid], why="it was killed and had not gone %ss later" % COLLECT_S
                                 if pid in killed else
                                 "the kill could not be sent to it, and it had not gone %ss later" % COLLECT_S))
            elif pid in sent | killed and entries[pid] not in ended:
                ended.append(entries[pid])
    return not_whole("the run was still starting processes while the stop ended them: each of %d lists held new ones,"
                     " the last of them %s, and nothing was listed after those were killed"
                     % (LIST_TURNS, named(found)))


def named(entries):
    """The processes of `entries` as words, each by its name and number."""
    said = ", ".join("%s (process %s)" % (e["process"], e["pid"]) for e in entries[:LEFT_NAMED])
    return said + (" and %d more" % (len(entries) - LEFT_NAMED) if len(entries) > LEFT_NAMED else "")


def command_wrap(rdir, rec):
    """What one of the project's own commands is run under for the run whose record is `rec`: the
    sandbox the run's monitor used and the profile of project commands (egress.command_profile_text),
    which shuts the command out of the ledger's folder and of what runs keep. Empty on a machine
    that has no such sandbox, where no run measures. Raises egress.Unavailable, with the reason,
    when a machine that has it leaves the command no profile to run under.

    The folders are the run's own, from its record and from where its receipt folder is: never
    from the environment of whoever asks, which moves the ledger's folder."""
    if egress.no_sandbox_here():
        return []
    sandbox, folder = rec.get("egress_sandbox"), rec.get("run_folder")
    if not sandbox:
        raise egress.Unavailable("the run's monitor never said what the run runs under")
    if not folder:
        raise egress.Unavailable("the run's record names no folder in the ledger's")
    try:
        return [sandbox[0], "-p", egress.command_profile_text(os.path.dirname(folder), egress.home_of(rdir))]
    except OSError as e:
        raise egress.Unavailable("its profile could not be written out (%s)" % (e.strerror or type(e).__name__))


def run_project_command(rdir, rec, cmd, timeout_s, though_unnamed=False):
    try:
        wrap = command_wrap(rdir, rec)
    except egress.Unavailable as e:
        return "not-run", "it would have run under no profile, so it was not run: %s" % e
    try:
        env, gate = marked_env(rec, "command"), Gate()
        p = start_held(gate, wrap, "command", cmd, cwd=rec["worktree"], env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace")
    except OSError as e:
        return "not-run", str(e)
    with p:
        try:
            tell_command(rdir, rec, p.pid)
            runs = tie_root(rdir, p.pid, "command", "a project command") or though_unnamed
            gate.release(runs)
        finally:
            gate.release(go=False)
        if not runs:
            p.communicate()
            return "not-run", UNNAMED % "it"
        done = threading.Event()
        walker = threading.Thread(target=keep_lineage, args=(rdir, done), daemon=True)
        walker.start()
        try:
            out, err = p.communicate(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
            return "timeout", "did not finish within %ss" % timeout_s
        except BaseException:
            p.kill()
            raise
        finally:
            done.set()
            walker.join(LAST_WALK_WAIT_S)
            if walker.is_alive():
                say("verification: the last walk of the record of which process started which, after a project"
                    " command, had not finished %ss after the command ended, so what the command started last may"
                    " be in no record" % LAST_WALK_WAIT_S)
    return p.returncode, (out + err).strip()[-400:]


def keep_lineage(rdir, done):
    while True:
        finished = done.is_set()
        try:
            lineage_of(rdir).grow()
        except Exception as e:
            say("verification: the record of which process started which could not be kept while a project command"
                " ran: %s: %s" % (type(e).__name__, e))
            return
        if finished:
            return
        done.wait(COMMAND_WALK_S)


def marked_env(rec, part):
    env = {k: val for k, val in os.environ.items() if k != egress.RUN_MARK_ENV}
    if rec.get("run_mark"):
        env[egress.RUN_MARK_ENV] = "%s:%s" % (rec["run_mark"], part)
    return env


def tell_command(rdir, rec, pid):
    try:
        said = egress.drive_wrap(run_id(rdir), rec.get("run_folder"))
        why = said and egress.command_started(said["ledger"], pid)
    except ValueError as e:
        why = str(e)
    if why:
        say("verification: which process the project's command runs in (%s) could not be recorded for the monitor,"
            " so the monitor does not tie what it starts by its parent: what it starts is tied to the run by the"
            " record of which process started which (lineage.json) where a walk of it sees that process, and"
            " otherwise only where it is first seen once its parent has gone, by the run's mark: %s"
            % (pid, why))


def worktree_path(rdir):
    """Where `start` makes the run's worktree: in the receipt folder, named as the system resolves
    it. Asked once, by `start`. From then on the path is the one in the run's own record."""
    return os.path.join(os.path.realpath(rdir), egress.WORKTREE)


def led_away(wt):
    """Where the path of the run's worktree leads now, when that is no longer where `start` made
    it; None while it is. `start` records the path as the system resolved it, and the worktree is
    in the receipt folder, where serve can put a symlink in its place or in a folder's above it:
    git follows one to whatever it names, another checkout's worktree included."""
    return os.path.realpath(wt) if os.path.lexists(wt) and os.path.realpath(wt) != wt else None


def remove_worktree(repo, wt):
    if os.path.exists(wt):
        git(repo, "worktree", "remove", "--force", wt, check=False)
    if os.path.exists(wt):
        shutil.rmtree(wt, ignore_errors=True)
    git(repo, "worktree", "prune", check=False)
    listed = git(repo, "worktree", "list", "--porcelain", check=False).stdout
    return not os.path.exists(wt) and ("worktree " + wt + "\n") not in listed + "\n"


def worktree_gone(repo, wt, detail):
    """remove_worktree for a stop and for a cut off, which must go on to record an ending whatever
    becomes of it (the sixth #3807 review). Returns whether the worktree is gone, and the detail.

    git is a new process, and a system that is refusing new processes, which is what keeps a ps
    from being started, refuses the git that follows a moment later: the call itself raises. That
    is caught here, the answer is False, and the detail says the worktree could not be removed and
    why. Raised out of the stop it left no ending with the supervisor's file already gone and serve
    collected, so a later `stop` signalled nothing. A git that RAN and failed raises nothing and is
    judged by what is left on disk, and one that hangs has no limit of its own: both as before.

    Nothing is removed through a path that no longer leads where the run made its worktree
    (led_away): the answer is False and the detail says where it leads."""
    away = led_away(wt)
    if away:
        return False, ((detail + "; " if detail else "") + "the worktree was not removed: its path, %s, now leads to"
                       " %s, which this run did not make" % (wt, away))
    try:
        return remove_worktree(repo, wt), detail
    except (OSError, subprocess.SubprocessError) as e:
        return False, ((detail + "; " if detail else "") + "the worktree (%s) could not be removed: git could not"
                       " be run (%s: %s)" % (wt, type(e).__name__, e))


def remove_beat_program(rec):
    """Remove the beat program the run's monitor left in the folder it keeps its profiles in
    (egress.run_folder). The folder is the one `start` wrote into the run's own record `rec`, and
    never one worked out again from the environment of whoever asks: the ledger's folder is moved
    by a variable there. Returns why it could not be removed, or None."""
    folder = rec.get("run_folder")
    if not folder:
        return "the run's beat program could not be looked for: the run's record names no folder for it"
    return egress.remove_beat_program(folder)


def egress_monitor(rdir, rec, doc):
    """The run's egress monitor, of the method the project's areas.json names (egress.method): the
    one place a run's method is chosen. The copy of areas.json a supervisor reads was written by
    `start`, which refuses a method that is no method, so one found here was put there afterwards:
    no monitor is made for it, and the run ends before anything of the project is run."""
    method = v.egress_method(doc["egress"])
    if method is None:
        raise NothingRun("the run's copy of areas.json names an egress method that is no method (%r)"
                         % (doc["egress"]["method"],))
    made_with = (rec["receipt_id"], doc["egress"]["allow"], doc["timeouts"]["egress_s"])
    told = {"setup_allow": doc["egress"].get("setup_allow"), "mark": rec.get("run_mark")}
    if method == v.EGRESS_REFUSE:
        return egress.RefusingMonitor(rdir, *made_with, **told)
    return egress.Monitor(rdir, *made_with, **told)


def egress_unmeasured(rec, why):
    """The egress field of a run that no monitor gave a verdict for, under the method its record
    was started with (see start). A record that names none is of a run started before runs
    recorded one, and every such run was of the method that measures."""
    was = rec.get("egress")
    return egress.unmeasured(why, was["method"] if isinstance(was, dict) and "method" in was else egress.MEASURE)


def finish_egress(rdir, rec, monitor, egress_why, by_receipt=False, unsent=None, unconfirmed=None):
    """The receipt's egress field, and the report stream stopped, whatever state the monitor is in.

    With a monitor (the supervisor's own path) its end canary is fired now, after serve's whole
    group is gone. Without one, nothing measured the run: the reason is recorded as unmeasured.
    For `stop` doing the work of a supervisor killed outright (by_receipt, passed only while
    recovery_allowed), a stream that supervisor left running is stopped by the process group it
    recorded (L1011), and no supervisor takes this path (see held). The stream ends by itself once
    its supervisor is gone (egress.STREAM_WATCHER), so by now its number is most often free or
    another program's: the group is signaled only while its leader is the process that started
    when egress_monitor_started says (end_pinned_group). A number that no process has is a stream
    that ended as it should; one held by another program, or one the record holds no start time
    for (a run started by an older harness), is not signaled, and is said in the egress reason and
    added to `unsent`, and to `unconfirmed` where something may still run under the number
    (may_still_run). Without by_receipt and without a monitor nothing is signaled. The monitor's
    beat program ended by itself when the supervisor's death closed its input; the copy of it left
    in the run's own folder is removed here (claude-config#3576).
    """
    if monitor is not None:
        return monitor.finish()
    left = remove_beat_program(rec)
    if left:
        egress_why += "; " + left
    pgid = rec.get("egress_monitor_pgid") if by_receipt else None
    if pgid:
        try:
            why, gone = end_pinned_group(pgid, rec.get("egress_monitor_started"), signal.SIGTERM,
                                         egress.STREAM_STOP_S)
            if why is None and not gone:
                egress_why += "; the report stream (process group %s) was killed and had not gone" % pgid
            elif why not in (None, NO_PROCESS):
                egress_why += "; the report stream (process group %s) was not signalled: %s" % (pgid, why)
                if unsent is not None:
                    unsent.append("the report stream's process group (%s): %s" % (pgid, why))
                if unconfirmed is not None and may_still_run(pgid):
                    unconfirmed.append("the report stream's process group (%s)" % pgid)
        except v.VerificationError as e:  # ps failed: said beside the reason, and the stop still recorded
            egress_why += "; the report stream (process group %s) may still be running: %s" % (pgid, e)
    return egress_unmeasured(rec, egress_why)


def project_stop(rdir, rec, detail):
    """Run the project's stop command in the run's worktree, unless a stop in this process already
    has. Returns what it exited with (None when it was not run), the detail with anything that went
    wrong added, and the project's stop_s."""
    doc = None
    try:
        with open(kept(rdir, AREAS), errors="replace") as f:
            doc = json.load(f)
    except (OSError, ValueError) as e:
        if rdir not in STOP_COMMAND:  # said once: a cut off that follows a stop in this process comes here again
            detail = (detail + "; " if detail else "") + "areas.json copy unreadable, project stop not run: %s" % e
            STOP_COMMAND[rdir] = "not-run"
    stop_s =(doc or {}).get("timeouts", {}).get("stop_s", v.TIMEOUT_DEFAULTS["stop_s"])
    if rdir in STOP_COMMAND:
        if STOP_COMMAND[rdir] == "running":
            return None, (detail + "; " if detail else "") + "the project's stop command had not finished", stop_s
        return STOP_COMMAND[rdir], detail, stop_s
    wt = rec["worktree"]
    stop_exit = None
    if doc and led_away(wt):
        # Said by worktree_gone, which every caller goes on to: the command is the project's own,
        # and it is not run in a folder this run did not make.
        STOP_COMMAND[rdir] = None
    elif doc and os.path.isdir(wt):
        STOP_COMMAND[rdir] = "running"
        stop_exit, out = run_project_command(rdir, rec, doc["commands"]["stop"], stop_s, though_unnamed=True)
        STOP_COMMAND[rdir] = stop_exit
        if stop_exit != 0:
            detail = (detail + "; " if detail else "") + "project stop exited %s: %s" % (stop_exit, out[-200:])
    return stop_exit, detail, stop_s


def record_ending(rdir, **fields):
    """Write how a run ended, once. The first ending recorded is the one kept: a stop that finishes
    after its run was cut off changes nothing, and gets the receipt as it stands."""
    with ENDING:
        rec = read_receipt(rdir)
        if rec.get("stopped_at"):
            return rec
        return update_receipt(rdir, stopped_at=v.utc_now(), **fields)


def do_stop(rdir, reason, proc=None, detail=None, monitor=None, egress_why=None, by_itself=False, by_receipt=False,
            leave=None):
    if not by_receipt and not forbid_recovery(rdir) and holds_a_child(proc, monitor):
        return leave_unended(rdir, leave)
    rec = read_receipt(rdir)
    look_now(monitor)
    stop_exit, detail, stop_s = project_stop(rdir, rec, detail)
    wt = rec["worktree"]
    serve_exit, survivors, unsent, unconfirmed = None, [], [], []
    if proc is not None:
        signal_own(proc, signal.SIGTERM)
        if not exited(proc, stop_s):
            signal_own(proc, signal.SIGKILL)
            seen = exited(proc, KILLED_WAIT_S)
            if not seen:
                why = ("serve (process %s) was killed and still could not be collected %ss later"
                       % (proc.pid, KILLED_WAIT_S) if seen is False else
                       "serve (process %s) was killed, and whether it had gone could not be read: no way of"
                       " watching it worked" % proc.pid)
                return cut_off(rdir, reason, why, detail=detail, proc=proc, monitor=monitor, leave=leave)
        if signal_own(proc, signal.SIGTERM) is not None:
            try:
                if not wait_gone(proc.pid, stop_s):
                    signal_own(proc, signal.SIGKILL)
                    wait_gone(proc.pid, stop_s)
                survivors = LEFT[rdir] = live_members(proc.pid)
            except (v.VerificationError, OSError, subprocess.SubprocessError) as e:
                # ps failed, or could not be started at all (a fork refused at the process limit),
                # so whether the group is empty cannot be read. That is never read as empty: the
                # group is killed while serve still pins its number, the ending says nothing was
                # read, and the stop goes on to record it, the git that removes the worktree being
                # caught the same way (see worktree_gone). Raised from here it would leave no ending
                # with the file already gone, and a later `stop` signals no number from the record. The run's egress
                # is then never recorded as clean (see EGRESS_UNREAD).
                signal_own(proc, signal.SIGKILL)
                survivors = LEFT[rdir] = None
                detail = ((detail + "; " if detail else "") + "whether serve's group is empty could not be read, so"
                          " it was killed unread: %s%s"
                          % ("" if isinstance(e, v.VerificationError) else type(e).__name__ + ": ", e))
        else:
            # A cut off on another thread collected serve first, and its ending is the one recorded
            # when it wrote one. When it did not, this stop's is, with what an earlier stop in this
            # process left in LEFT or else None: this stop holds nothing that pins the number, so
            # it read nothing of the group (and the check below then keeps "clean" out).
            survivors = LEFT.get(rdir)
        serve_exit = collect(proc, COLLECT_S)
        if by_itself:
            detail = "serve exited by itself with %s" % serve_exit + ("; " + detail if detail else "")
    elif by_receipt:
        # Setup's group is in the record only while setup runs (run_setup), so a number here is
        # of a setup the supervisor was killed in the middle of. Each group is ended only while its
        # leader is the process that started when the record says (end_pinned_group). A leader that
        # has gone leaves nothing to tell what is still in a group under its number: serve's
        # survivors are then not known, unless nothing at all is under it.
        for what, key, first in (("setup's", "setup", signal.SIGKILL), ("serve's", "serve", signal.SIGTERM)):
            pgid = rec.get(key + "_pgid")
            if not pgid:
                continue
            why = end_pinned_group(pgid, rec.get(key + "_started"), first, stop_s)[0]
            if why == NO_PROCESS:
                if not may_still_run(pgid):
                    why = None  # nothing of the run, or of anything else, is under that number
                else:
                    why = "its leader has gone, and what is still in a group under that number may be another program's"
            if why is not None:
                unsent.append("%s process group (%s): %s" % (what, pgid, why))
                if key == "serve":
                    survivors = None  # serve-unconfirmed says this one
                elif may_still_run(pgid):
                    unconfirmed.append("%s process group (%s)" % (what, pgid))
            elif key == "serve":
                survivors = live_members(pgid)
    elif rec.get("serve_pgid"):
        survivors = None  # not signalled and not read: nothing here holds that number
    # Before the monitor is settled: the list is the monitor's, and its end canary is fired only
    # once everything the run started has been ended.
    lister = monitor if monitor is not None and not by_receipt else LastList(rdir)
    also_ended, left_running, unlisted, mark_unread = end_started(rdir, lister, stop_s)
    egress_field = finish_egress(rdir, rec, monitor, egress_why or EGRESS_RECOVERED, by_receipt=by_receipt,
                                 unsent=unsent, unconfirmed=unconfirmed)
    if unsent:
        detail = ((detail + "; " if detail else "") + "not signalled: %s. Anything left of the run under such a"
                  " number may still be running" % "; and ".join(unsent))
    if survivors is None and egress_field.get("verdict") == "clean":
        # Tested on the very value the receipt is about to hold, so None never stands beside
        # "clean" whatever made it None (the sixth #3807 review): a ps that failed or could not be
        # started, or serve found already collected by a cut off with nothing in LEFT. The monitor
        # is still asked, which is what ends its stream, and what it SAW is kept: a verdict that
        # is not clean, or one already unmeasured, stands with its own words.
        egress_field = dict(egress_field, verdict="unmeasured", measured_to=None,
                            why=EGRESS_UNREAD % (proc.pid if proc is not None else rec.get("serve_pgid")))
    if (left_running or unlisted is not None) and egress_field.get("verdict") == "clean":
        # The same rule for what the run started outside its groups: a process still running, or a
        # list that was not a whole one, never stands beside "clean". A verdict that is not clean,
        # or one already unmeasured, stands with its own words.
        egress_field = dict(egress_field, verdict="unmeasured", measured_to=None,
                            why="; and ".join(([EGRESS_LEFT_RUNNING % named(left_running)] if left_running else [])
                                              + ([EGRESS_UNLISTED % unlisted] if unlisted is not None else [])))
    removed, detail = worktree_gone(rec["repo"], wt, detail)
    return record_ending(rdir, stopped_by=reason, stop_detail=detail,
                         serve_exit=serve_exit, stop_command_exit=stop_exit, worktree_removed=removed,
                         serve_survivors=survivors, egress=egress_field, also_ended=also_ended,
                         left_running=left_running, left_running_unread=unlisted, groups_unconfirmed=unconfirmed,
                         mark_unread=mark_unread)


def end_held(rdir, proc, monitor):
    """SIGKILL the group of each child this supervisor still holds: its serve, and the report stream
    of its monitor. First, and here so that no caller can leave it out, forbid_recovery: once these
    groups are killed their numbers come free, and no later `stop` may go by them. Never raises.
    Every wait in it has a limit: forbid_recovery's, which is the removal and one log line of
    DISK_WAIT_S each, or nothing at all when this process already had the system's yes (see
    FORBIDDEN); and for each of its two signals the wait for PIN and up to COLLECTING_WAIT_S for a
    child something else is collecting. Returns what signal_own said of each, which is None for one
    that was not signalled because nothing pins its number any longer. Returns None, with NOTHING
    signalled, when it holds a child and the system has never told this process the file is gone:
    the caller then leaves (see leave_unended)."""
    if not forbid_recovery(rdir) and holds_a_child(proc, monitor):
        return None
    said = []
    for child in (proc, getattr(monitor, "proc", None)):
        try:
            said.append(signal_own(child, signal.SIGKILL))
        except Exception:
            said.append(None)
    return said


def cut_off(rdir, reason, why, detail=None, proc=None, monitor=None, leave=None):
    """End a run whose stop cannot finish, and record that it was cut off (claude-config#3682, #3807).

    Only a supervisor calls this: from the stop itself when a killed serve has not gone, or from
    the lifeline's thread when its caller is gone and the stop has not finished. It kills serve's
    group and the report stream's group, each only while the supervisor still holds that child
    uncollected (see held), and never by a number read from the run's record or by matching a command
    (L1011). A group whose child was already collected is NOT signalled: the receipt's detail says
    so, and that anything left of it may still be running, and says the same of a group the stop
    had already dealt with and left survivors in, and of one the stop had killed without being able
    to list it. Serve is collected last, once its group has been signalled and waited for. What the
    run started outside its process groups is killed too, each process by its own number while its
    start time pins it (end_started), and recorded as a stop records it. It runs
    the project's stop command if the stop had not, and removes the worktree, or says in the detail
    that git could not be run to remove it (see worktree_gone). Before its first
    signal it takes back the leave a later `stop` had to recover the run by its record's numbers
    (see forbid_recovery), so a cut off that then cannot record its ending leaves no number to be
    signalled. A cut off that follows a stop in this process has that already, from the stop's own
    first act, and the disk is not asked again (see FORBIDDEN). When the system has never told this
    process the file is gone, and it holds a child, it does none of the above: it leaves (see
    leave_unended) and this returns None. Nothing of the run has been signalled by it then.

    The receipt then says the run was cut off and why, and its egress is unmeasured. The monitor is
    never asked for a verdict here: a run that was cut off was not watched to its end, so no reading
    of it may pass for a measurement. A run whose ending is already recorded is left exactly as it
    is, and nothing is signalled."""
    with ENDING:
        rec = read_receipt(rdir)
        if rec.get("stopped_at"):
            return rec
        say("verification: cutting the run off: %s" % why)
        stream = getattr(monitor, "proc", None)
        look_now(monitor)
        sent = end_held(rdir, proc, monitor)
        if sent is None:
            return leave_unended(rdir, leave)
        serve_sent, stream_sent = sent
        # True, False, or None when no way of watching serve works: then it cannot be told.
        gone = exited(proc, KILLED_WAIT_S) if serve_sent is not None else False
        detail = (detail + "; " if detail else "") + "the stop did not finish and the run was cut off: %s" % why
        stop_exit, detail, _ = project_stop(rdir, rec, detail)
        serve_exit, survivors, unsent = None, [], []
        if serve_sent is not None:
            try:
                # Read while serve still pins the number. The rest of the group got the same SIGKILL
                # and may take a moment longer to go: one still dying is not one that outlived it.
                wait_gone(proc.pid, COLLECT_S)
                survivors = live_members(proc.pid)
            except (v.VerificationError, OSError, subprocess.SubprocessError) as e:
                # ps failed or could not be started: said, and the ending still recorded
                survivors, detail = None, detail + ("; whether serve's group is empty could not be read: %s%s"
                                                    % ("" if isinstance(e, v.VerificationError)
                                                       else type(e).__name__ + ": ", e))
            # Seen to go, or killed with no way to see: collecting waits on the exit itself. Seen NOT
            # to go in KILLED_WAIT_S: one look, and no further wait.
            serve_exit = collect(proc, 0 if gone is False else COLLECT_S)
        elif proc is not None and rdir in LEFT:
            serve_exit, survivors = proc.returncode, LEFT[rdir]  # the stop had dealt with serve's group
            if survivors:  # they outlived the stop's own SIGKILL, and this cut off sends them nothing more
                unsent.append("serve's process group (%s)" % proc.pid)
            elif survivors is None:
                # The stop's own words for this were a local of the thread that then hung, and were
                # never written. Without them `stop` would say "stop_detail says why" of a detail
                # that does not (the fifth #3807 review).
                detail += ("; the stop had killed serve's process group (%s) without being able to list what was"
                           " left of it, so whether anything of it is still running was not read" % proc.pid)
        elif proc is not None or rec.get("serve_pgid"):
            serve_exit, survivors = getattr(proc, "returncode", None), None
            unsent.append("serve's process group (%s)" % (proc.pid if proc is not None else rec["serve_pgid"]))
        if stream_sent is None and (stream is not None or rec.get("egress_monitor_pgid")):
            unsent.append("the report stream's process group (%s)"
                          % (stream.pid if stream is not None else rec["egress_monitor_pgid"]))
        if unsent:
            detail += ("; not signalled: %s. The supervisor no longer held an uncollected child whose number that"
                       " was, so the number may by now be another program's. Anything left of the run under it"
                       " may still be running" % " and ".join(unsent))
        also_ended, left_running, unlisted, mark_unread = end_started(rdir, monitor, 0, kill_only=True)
        egress_why = EGRESS_CUT_OFF % why
        left = remove_beat_program(rec)
        if left:
            egress_why += "; " + left
        removed, detail = worktree_gone(rec["repo"], rec["worktree"], detail)
        return update_receipt(rdir, stopped_at=v.utc_now(), stopped_by=reason, stop_detail=detail,
                              serve_exit=serve_exit, stop_command_exit=stop_exit, worktree_removed=removed,
                              serve_survivors=survivors, egress=egress_unmeasured(rec, egress_why),
                              also_ended=also_ended, left_running=left_running, left_running_unread=unlisted,
                              mark_unread=mark_unread)


def leave_now():
    """End this supervisor at once, and with it whatever it was itself still waiting on (a ps, a git,
    the project's stop command): those run in the supervisor's own process group, which it leads.
    Serve and the report stream each lead a group of their own, and this touches neither. The log
    is given DISK_WAIT_S to be flushed and no longer: it is a file, and leaving waits on no file."""
    within(DISK_WAIT_S, lambda: sys.stderr.flush())
    if os.getpgrp() == os.getpid():
        os.killpg(os.getpid(), signal.SIGKILL)
    os._exit(1)


def cut_off_and_leave(rdir, reason, why, proc=None, monitor=None, limit_s=None, leave=None):
    leave = leave or leave_now

    def out():
        if end_held(rdir, proc, monitor) is None:
            return leave_unended(rdir, leave)
        within(DISK_WAIT_S, kill_started, monitor, rdir)
        leave()

    timer = None
    try:
        if limit_s is None:
            read, timeouts = within(DISK_WAIT_S, run_timeouts, rdir)
            limit_s = cut_off_longest_s(timeouts if read else v.TIMEOUT_DEFAULTS)
        timer = threading.Timer(limit_s, out)
        timer.daemon = True
        timer.start()
        cut_off(rdir, reason, why, proc=proc, monitor=monitor, leave=leave)
    except Exception:
        say_within("verification: the cut off failed: %s" % traceback.format_exc())
    finally:
        if timer is not None:
            timer.cancel()
        out()


def run_timeouts(rdir):
    """The run's timeouts from its copy of areas.json, or the defaults where that cannot be read."""
    try:
        with open(kept(rdir, AREAS), errors="replace") as f:
            return dict(v.TIMEOUT_DEFAULTS, **json.load(f)["timeouts"])
    except (OSError, ValueError, KeyError, TypeError):
        return dict(v.TIMEOUT_DEFAULTS)


# ---------------------------------------------------------------------------------------------
# supervise (the detached process start launches)


def wake_main():
    signal.pthread_kill(threading.main_thread().ident, signal.SIGTERM)


def watch_lifeline(rdir, fd, gone, finished, limit_s, holding, wake=wake_main, leave=None):
    """End this supervisor's run once every holder of its caller's lifeline is gone (claude-config#3682).

    The read ends only when the kernel ends the pipe, which it does when the last holder of the
    write end dies, however it died. Anything written down the pipe is not a goodbye and is read
    past. Then `gone` is set and the stop is asked for as `stop` asks: a recorded reason and then a
    signal, aimed at the main thread, where the wait it must interrupt is. The signal is sent even
    when an earlier stop request already stands: that request may have been recorded before there
    was a supervisor to signal, and a second signal does no harm, since only the first is ever acted
    on. Nothing that fails on the way, a log line or a reason that cannot be written on a full disk,
    saves the run: the signal is sent all the same, and `gone` is what says why. Nothing that HANGS
    on the way does either: every log line, the write of the reason and the read of it before a cut
    off are each given DISK_WAIT_S and no longer (see within; the fourth #3807 review). The thread is
    born with the stop signals blocked, so one sent from outside always lands on the main thread.

    Asking is not the end of it. The main thread sets `finished` when its stop is done, and this
    waits limit_s for that, whoever asked for the stop and whenever. A stop still not finished then
    is one that hung, as one asked for at 8:13 PM ET on 2026-11-26 did for good (claude-config#3820),
    and the run is cut off from here (see cut_off) with whatever `holding` says the supervisor holds,
    its serve and its monitor, and this process ends. The stop signals are unblocked in this thread
    first, so that the commands a cut off starts (the project's stop command, ps, git) are not born
    with them blocked: by then there is no wait left for a signal to interrupt."""
    try:
        while os.read(fd, 4096):
            pass
        why = "every holder of the lifeline it was started with is gone"
    except OSError as e:
        why = "its lifeline could not be read (%s: %s)" % (type(e).__name__, e)
    gone.set()
    say_within("verification: supervisor stopping the run: %s" % why)
    recorded, said = within(DISK_WAIT_S, record_stop_reason, rdir, "caller_gone")
    if not recorded:
        say_within("verification: the reason for the stop could not be recorded (%s); stopping all the same"
                   % why_not(said))
    try:
        wake()
    except Exception as e:
        say_within("verification: the supervisor could not be woken (%s: %s)" % (type(e).__name__, e))
    if finished.wait(limit_s):
        return
    proc, monitor = holding()
    what = "the stop"
    try:
        signal.pthread_sigmask(signal.SIG_UNBLOCK, STOP_SIGNALS)
    except Exception as e:
        say_within("verification: before the cut off: %s: %s" % (type(e).__name__, e))
    read, asked = within(DISK_WAIT_S, requested_reason, rdir, "caller_gone")
    if read:
        what = "the stop that followed" if asked == "caller_gone" else "a stop asked for earlier (%s)" % asked
    else:
        say_within("verification: before the cut off, the reason for the stop could not be read (%s)" % why_not(asked))
    cut_off_and_leave(rdir, "caller_gone", "its caller was gone and %s had not finished %ss later"
                      % (what, round(limit_s, 1)), proc=proc, monitor=monitor, leave=leave)


HELD_START = 'IFS= read -r go < "$1" || exit 125; [ "$go" = go ] || exit 125; shift; exec /bin/sh -c "$@"'
UNNAMED = "%s was not run: the record of which process started which could not name it"


class NotNamed(Exception):
    pass


class Gate:
    def __init__(self):
        self.waits, self.fd = os.pipe()

    def release(self, go=True):
        fd, self.fd = self.fd, None
        if fd is None:
            return
        try:
            if go:
                os.write(fd, b"go\n")
        except OSError:
            pass
        finally:
            os.close(fd)


def start_held(gate, wrap, name, cmd, args=(), *, cwd=None, **popen):
    try:
        return subprocess.Popen(list(wrap) + ["/bin/sh", "-c", HELD_START, name, "/dev/fd/%d" % gate.waits, cmd, "sh"]
                                + list(args), pass_fds=(gate.waits,), cwd=cwd, **popen)
    except BaseException:
        gate.release(go=False)
        raise
    finally:
        os.close(gate.waits)


def name_serve(rdir, proc, gate, monitor):
    try:
        if monitor is not None:
            monitor.serve_started(proc.pid)
        update_receipt(rdir, supervisor_pid=os.getpid(), supervisor_started=pinned_start(os.getpid()),
                       serve_pid=proc.pid, serve_pgid=proc.pid, serve_started=pinned_start(proc.pid))
        if not tie_root(rdir, proc.pid, "run", "serve's command"):
            raise NotNamed(UNNAMED % "serve")
        gate.release()
    finally:
        gate.release(go=False)


def run_drive_helper(rdir, wrap, cmd, args, *, cwd, env=None):
    gate = Gate()
    helper = start_held(gate, wrap, "drive", cmd, args, cwd=cwd, env=env)
    with helper:
        try:
            named = tie_root(rdir, helper.pid, "run", "a drive helper")
            gate.release(named)
            code = helper.wait()
        except BaseException:
            helper.kill()
            raise
        finally:
            gate.release(go=False)
    if not named:
        v.fail("drive-failed", UNNAMED % "the drive helper")
    return code


def run_setup(rdir, rec, doc, monitor, asked):
    """Run the project's setup command in the run's worktree, to its end, before serve is started
    (claude-config#5343). Returns why it did not run to its end, in words, or None when its
    command exited 0.

    Where the run measures, `monitor` is its live monitor and setup runs under the monitor's
    profile for setup, so each connection it makes is reported as setup's and judged against
    setup's own hosts. With None, on a machine that has no reporting sandbox, it runs under no
    profile, as serve does there. It gets timeouts.setup_s, and a stop asked for meanwhile
    (`asked`) ends it within SETUP_POLL_S: the supervisor only notes a stop signal until its
    children are recorded, and setup can take minutes.

    Setup is over when its command has gone. Whatever is left of its process group is killed then,
    while the command, not yet collected, still pins the group's number (see held). The number is
    taken out of the run's record before that signal, so a later `stop` never goes by the number
    of a group this supervisor had begun to end; a supervisor killed between the two leaves the
    group unsignaled. Only after the group has gone is the monitor told setup has ended: nothing
    of setup's group is left to connect after the moment the monitor takes for setup's end.

    What setup started in a session of its own is not in that group and is not ended here: it
    runs on beside serve and is ended when the run ends (end_started)."""
    wrap = [] if monitor is None else [monitor.sandbox, "-f", monitor.setup_profile]
    limit_s = doc["timeouts"]["setup_s"]
    with os.fdopen(egress.open_shown(rdir, "setup.log"), "ab") as log:
        if monitor is not None:
            # As around serve's start: setup's first connections could all fall between two beats.
            monitor.beat_now()
        env, gate = marked_env(rec, "setup"), Gate()
        child = start_held(gate, wrap, "setup", doc["commands"]["setup"], cwd=rec["worktree"], env=env,
                           start_new_session=True, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
    why, gone = None, False
    try:
        if monitor is not None:
            monitor.setup_started(child.pid)
        update_receipt(rdir, setup_pid=child.pid, setup_pgid=child.pid, setup_started=pinned_start(child.pid))
        if tie_root(rdir, child.pid, "setup", "setup's command"):
            gate.release()
        else:
            why = UNNAMED % "setup"
        if monitor is not None:
            monitor.beat_now()
        deadline = time.monotonic() + limit_s
        while why is None and not gone:
            left = deadline - time.monotonic()
            seen = exited(child, max(0.0, min(SETUP_POLL_S, left)))
            if seen:
                gone = True
            elif seen is None:
                why = "it (process %s) could not be watched by any way this machine has" % child.pid
            elif asked():
                why = "a stop was asked for while it was still running"
            elif left <= 0:
                why = "it did not finish within %ss (timeouts.setup_s)" % limit_s
    finally:
        # However the wait ended, an error on the way included: nothing of setup outlives it. The
        # number leaves the run's record first, since a killed group's number comes free and no
        # later `stop` may go by it.
        gate.release(go=False)
        try:
            update_receipt(rdir, setup_pgid=None)
        finally:
            # What setup started in a session of its own is tied to it by its parent, and a
            # process first seen once its parent has gone is tied to nothing.
            look_now(monitor)
            signaled = signal_own(child, signal.SIGKILL)
    left_running = bool(signaled) and gone  # its command had exited, and something was still in its group
    if not gone and not exited(child, KILLED_WAIT_S):
        why += "; it was killed and had not gone %ss later" % KILLED_WAIT_S
    if signaled is None:
        left = ("nothing pinned the number of its process group (%s), so what was left of it was neither ended"
                " nor read" % child.pid)
        why = left if why is None else why + "; " + left
    else:
        # Read whether or not a signal was sent: a group whose members are not this user's to
        # signal takes none, and its members are still there.
        try:
            emptied = wait_gone(child.pid, COLLECT_S)
            unread = None
        except (v.VerificationError, OSError, subprocess.SubprocessError) as e:
            emptied, unread = False, "%s%s" % ("" if isinstance(e, v.VerificationError) else type(e).__name__ + ": ", e)
        if not emptied:
            left_running = left_running or gone
            left = ("what was left of its process group (%s) %s" % (child.pid, "could not be read once it was killed: %s"
                    % unread if unread else "had not gone %ss after it was killed" % COLLECT_S))
            why = left if why is None else why + "; " + left
    collect(child, COLLECT_S)
    code = child.returncode  # collect sets it once the exit is known, and leaves it None when it is not
    if why is None and code != 0:
        why = "it exited with %s" % code if code is not None else "how it ended could not be read"
    update_receipt(rdir, setup_exit=code, setup_left=left_running)
    if monitor is not None:
        monitor.setup_ended(why)
    return why


def supervise(rdir, repo_lock_fd, pipe_w, lifeline_fd=None):
    # repo_lock_fd stays open, unread, for this process's whole life: holding it is the point.
    sup = open(kept(rdir, SUPERVISOR_LOCK), "a", errors="replace")
    fcntl.flock(sup, fcntl.LOCK_EX)

    # A stop signal is acted on once, and never while children are being started (the #3807 review).
    # Until every child's pid and group is in the receipt it is only noted, and acted on when they
    # are: a stop that broke into the start of a child would leave that child running in a session
    # of its own with nothing recorded to stop it by. It is held HERE, in the handler, and not by
    # blocking the signals, because a blocked signal is inherited by every child started meanwhile
    # and serve would then never see the SIGTERM that stops it. And the first stop to be acted on
    # has every later one ignored before it raises, so none can break into the stop under way.
    gate = {"recorded": False, "asked": False}

    def on_signal(signum, frame):
        if not gate["recorded"]:
            gate["asked"] = True
            return
        for s in STOP_SIGNALS:
            signal.signal(s, signal.SIG_IGN)
        raise StopRequested()

    for s in STOP_SIGNALS:
        signal.signal(s, on_signal)
    # The pipe "ok" is said down, named here until the moment it is closed and never after: the
    # number is taken out of the list before the close, so a stop acted on right as the close
    # returns finds nothing left to close a second time (the second #3807 review). A stop landing
    # between the two leaves it open until this process ends, which is when the stop is over.
    ok_pipe = [pipe_w]
    proc, monitor = None, None
    outcome = None  # (why the run ended, the detail), bound once and whole so a signal cannot split it
    gone, finished, listing = threading.Event(), threading.Event(), threading.Event()
    try:
        try:
            with open(kept(rdir, AREAS), errors="replace") as f:
                doc = json.load(f)
            rec = read_receipt(rdir)
            # Before the first child there is: from here until this supervisor begins to end its
            # children itself, a `stop` that finds it gone may end them by its record's numbers.
            # And BEFORE THE LIFELINE'S THREAD IS STARTED (the sixth #3807 review): that thread is
            # the one other thread of a supervisor that ever asks for the file's removal, in a cut
            # off, and allow_recovery forgets a remembered removal and then writes. A removal
            # confirmed between the two would be remembered with the file whole. Made here, the
            # file is whole before any thread that could confirm one exists, so no window is left:
            # this thread asks for nothing while it is inside allow_recovery, and a stop signal
            # that lands there is only noted (the gate above). The price is that a write which
            # hangs here is watched by no lifeline, as the two reads just above already were.
            allow_recovery(rdir)
            if lifeline_fd is not None:
                # Long enough that only a stop that hung is cut off, never one that is merely slow.
                limit = stop_longest_s(doc["timeouts"]) * time_scale("VERIFICATION_STOP_LIMIT_SCALE")
                signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)  # inherited by the thread made next
                try:
                    threading.Thread(target=watch_lifeline, daemon=True,
                                     args=(rdir, lifeline_fd, gone, finished, limit, lambda: (proc, monitor))).start()
                finally:
                    signal.pthread_sigmask(signal.SIG_UNBLOCK, STOP_SIGNALS)  # before any child is started
            # The egress monitor starts BEFORE serve, so it covers serve's whole life, and is proved live
            # by its canary first. One that cannot start on a machine that has the reporting sandbox
            # ends the run here, with its reason, before anything of the project is run: under no
            # profile the app could write this Mac's ledger, which every other run reads before it
            # may read clean, and the run's own folder. Only where the machine has no such sandbox,
            # and so no run that measures, is serve run unwrapped and the verdict left unmeasured.
            monitor = egress_monitor(rdir, rec, doc)
            unavailable = monitor.start()
            if unavailable and egress.no_sandbox_here() is None:
                raise NothingRun(unavailable)
            wrap = None if unavailable else [monitor.sandbox, "-f", monitor.profile]
            # Drive calls get a profile of their own: serve's, and the one refusal egress.py describes
            # (the helper browser's UDP connect to port 443 off this machine, claude-config#3319).
            # The receipt records what the run ran under, for a reader of it. A drive call takes
            # neither its sandbox nor its ledger from here: the receipt is serve's to rewrite, so
            # `drive` reads the monitor's own word in the run's own folder (egress.drive_wrap), and
            # the ledger is not recorded here at all.
            drive_wrap = None if unavailable else [monitor.sandbox, "-f", monitor.drive_profile]
            update_receipt(rdir, egress_sandbox=wrap, egress_drive_sandbox=drive_wrap,
                           egress_monitor_pgid=None if unavailable else monitor.proc.pid,
                           egress_monitor_started=None if unavailable else stream_started(monitor))
            signal.pthread_sigmask(signal.SIG_BLOCK, STOP_SIGNALS)
            try:
                threading.Thread(target=keep_list, args=(rdir, monitor, listing), daemon=True).start()
            finally:
                signal.pthread_sigmask(signal.SIG_UNBLOCK, STOP_SIGNALS)
            if v.sets_up(doc):
                # Setup runs to its end, and is collected, before serve is started: serve's
                # connections are then all made after setup's own hosts have stopped applying.
                # The supervisor's pid is recorded first: setup can take minutes, and a `stop`
                # signals only a supervisor whose pid the record holds.
                update_receipt(rdir, supervisor_pid=os.getpid(), supervisor_started=pinned_start(os.getpid()))
                unset = run_setup(rdir, rec, doc, None if unavailable else monitor, lambda: gate["asked"])
                if gate["asked"]:
                    # A stop asked for while setup ran. Setup is collected and no child is held,
                    # so the stop is acted on here, before serve can be started.
                    gate["recorded"] = True
                    on_signal(None, None)
                if unset:
                    raise SetupFailed(unset)
            if v.serves(doc):
                log = os.fdopen(egress.open_shown(rdir, "serve.log"), "ab")
                # One test connection right before serve is started and one right after: the heartbeat
                # makes one about every second, and serve's first connections could all fall between
                # two of them (claude-config#3576). The second waits until serve is in the receipt.
                if not unavailable:
                    monitor.beat_now()
                env, hold = marked_env(rec, "run"), Gate()
                proc = start_held(hold, wrap or [], "serve", doc["commands"]["serve"], cwd=rec["worktree"], env=env,
                                  start_new_session=True, stdin=subprocess.DEVNULL, stdout=log,
                                  stderr=subprocess.STDOUT)
                name_serve(rdir, proc, hold, None if unavailable else monitor)
                if not unavailable:
                    monitor.beat_now()
            else:
                # Every area is native and nothing is served (claude-config#2951): the supervisor still
                # holds the run, its lock and its egress monitor, until a stop or the deadline.
                update_receipt(rdir, supervisor_pid=os.getpid(), supervisor_started=pinned_start(os.getpid()))
            gate["recorded"] = True  # every child is recorded: a stop may be acted on from here
            if gate["asked"]:
                on_signal(None, None)
            os.write(ok_pipe[0], b"ok\n")
            os.close(ok_pipe.pop())
            if proc is None:
                time.sleep(deadline_s(doc))  # a stop signal raises StopRequested out of the sleep
                outcome = ("deadline", None)
            else:
                # Serve is watched for and NOT collected here: it is collected last, by the stop, once
                # its group is dealt with, so that its pid still pins the group's number (see held).
                # A stop signal raises StopRequested out of the watch.
                seen = exited(proc, deadline_s(doc))
                if seen is None:  # neither "serve exited" nor "the deadline passed": it cannot be told
                    raise OSError(errno.EIO, "serve (process %s) could not be watched by any way this machine"
                                  " has, so the run was stopped" % proc.pid)
                outcome = ("serve_exited" if seen else "deadline", None)
        except StopRequested:
            if outcome is None:  # else the run had already ended another way, and that stands
                outcome = (requested_reason(rdir, "caller_gone" if gone.is_set() else "stop"), None)
        except NothingRun as e:
            outcome = (NOT_MEASURABLE, "the egress monitor could not start, so serve was not started and no drive"
                                       " call can be made: %s" % e)
            STOP_COMMAND[rdir] = None  # nothing of the project was started, so its stop command is not run either
        except SetupFailed as e:
            # The project's stop command is still run: setup may have started what it ends.
            outcome = (SETUP_FAILED, "setup (commands.setup) did not run to its end, so serve was not started: %s" % e)
        except Exception as e:
            outcome = ("supervisor_error", "%s: %s" % (type(e).__name__, e))
            say(traceback.format_exc())
        finally:
            for s in STOP_SIGNALS:
                signal.signal(s, signal.SIG_IGN)
    except StopRequested:
        pass  # the one stop that is ever acted on, landing after the wait was over: `outcome` stands
    finally:
        while ok_pipe:
            os.close(ok_pipe.pop())  # start reads end of file with no "ok": the supervisor failed
        reason, detail = outcome or ("supervisor_error", None)
        listing.set()
        do_stop(rdir, reason, proc=proc, detail=detail, monitor=monitor, by_itself=reason == "serve_exited",
                egress_why="the supervisor stopped (%s) before the egress monitor existed" % reason)
        if proc is not None:
            # How serve ended, read off its handle now the stop is over, and said in the log. The
            # stop collects serve last (see collect), and that is what stores the exit on the handle.
            # It is asked for only once it is stored: a wait() on a serve nothing has collected
            # would collect it here, outside collect and whatever the supervisor's file says. One
            # line, given DISK_WAIT_S and no longer, so a log that hangs does not keep the supervisor.
            serve_exit = proc.wait() if proc.returncode is not None else None
            say_within("verification: serve (process %s) %s" % (proc.pid, "was not collected by this supervisor, so"
                       " how it ended was not read" if serve_exit is None else "ended with %s" % serve_exit))
        finished.set()
    return 0


# ---------------------------------------------------------------------------------------------
# start


def repo_lock(home, repo, place=None):
    locks = os.path.join(egress.kept_root(home), "locks", *([] if place is None else [repo_key(repo) + ".line"]))
    os.makedirs(locks, mode=0o700, exist_ok=True)
    return os.path.join(locks, repo_key(repo) + ".lock" if place is None else place)


def repo_key(repo):
    return hashlib.sha256(repo.encode("utf-8", "surrogatepass")).hexdigest()[:16]


def project_of(repo):
    return os.path.realpath(git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir").stdout.strip())


def take_place(home, project):
    name = "%020d-%d-%s" % (time.time_ns(), os.getpid(), secrets.token_hex(3))
    fd = os.open(repo_lock(home, project, "." + name), os.O_RDWR | os.O_CREAT | os.O_EXCL, 0o600)
    fcntl.flock(fd, fcntl.LOCK_EX)
    os.rename(repo_lock(home, project, "." + name), repo_lock(home, project, name))
    return home, project, name, fd


def leave_place(place):
    home, project, name, fd = place
    with contextlib.suppress(FileNotFoundError):
        os.unlink(repo_lock(home, project, name))
    os.close(fd)


def someone_ahead(place):
    home, project, mine, _fd = place
    line = os.path.dirname(repo_lock(home, project, mine))
    for name in sorted(n for n in os.listdir(line) if n < mine and not n.startswith(".")):
        try:
            fd = os.open(repo_lock(home, project, name), os.O_RDWR)
        except FileNotFoundError:
            continue
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with contextlib.suppress(FileNotFoundError):
                os.unlink(repo_lock(home, project, name))
        except BlockingIOError:
            return True
        finally:
            os.close(fd)
    return False


def take_turn(home, repo, limit_s, give_up):
    project = project_of(repo)
    lock_fd = os.open(repo_lock(home, project), os.O_RDWR | os.O_CREAT, 0o600)
    place, waited, first, mine = None, 0, None, False
    try:
        place = take_place(home, project)
        while True:
            ahead = os.pread(lock_fd, 200, 0).decode(errors="replace").strip()
            if not someone_ahead(place):
                try:
                    fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    ahead = run_of_one_checkout(home, repo, project)
                    if ahead is None:
                        mine = True
                        return lock_fd
                except BlockingIOError:
                    pass
            if ahead != first:
                waited, first = 0, ahead
            if give_up():
                v.fail("run-busy", "told to stop, or left by its caller, while waiting for run %s of the same project"
                       " as %s, so no run was started" % (ahead or "unknown", repo))
            if waited >= limit_s:
                v.fail("run-busy", "a verification run of the same project as %s is live (receipt %s), and this one"
                       " waited %d minutes for it, the longest one run may take: see how it is with run_session.py"
                       " status %s, and stop it only if it is yours"
                       % (repo, ahead or "unknown", waited // 60, ahead or "<id>"))
            if waited % TURN_SAY_S == 0:
                say("verification: %s for run %s, which has this project's app: %d of at most %d minutes so far"
                    % ("still waiting" if waited else "waiting", ahead or "unknown", waited // 60, limit_s // 60))
            nap(TURN_POLL_S)
            waited += TURN_POLL_S
    finally:
        if place is not None:
            leave_place(place)
        if not mine:
            os.close(lock_fd)


def checkouts(repo):
    listed = git(repo, "worktree", "list", "--porcelain", "-z").stdout.split("\0")
    return {repo} | {line[len("worktree "):] for line in listed if line.startswith("worktree ")}


def run_of_one_checkout(home, repo, project):
    for path in sorted(p for p in checkouts(repo) if os.path.realpath(p) != project):
        held = holder_of(home, path)
        if held is not None:
            return held
    return None


def caller_gone(lifeline):
    if lifeline is None:
        return False
    ready, _w, _x = select.select([lifeline], [], [], 0)
    return bool(ready) and os.read(lifeline, 1) == b""


def older_lock(home, repo):
    """The lock a harness from before the runs' own folders holds for a project for as long as a
    run of it is live: in a folder a served app can write in, which is why it is no longer the
    lock a run takes."""
    return os.path.join(home, "locks", repo_key(repo) + ".lock")


def held_by_an_older_run(home, repo):
    """The receipt id the older lock names while something holds it, "unknown" when it names none,
    and None when nothing holds it. A run an older harness started is one no `stop` here goes by
    (not_kept), and its app may be serving on the project's port: a run started beside it could be
    judged against that app.

    What is under the lock's name is the served app's to leave, so it is opened as a file alone,
    never waited on, and what it holds is quoted and decides nothing: a held lock refuses a start
    and nothing else. Anything there but a file is no lock a harness made, and holds nothing."""
    return holder_of(home, repo, older=True)


def holder_of(home, repo, older=False):
    try:
        fd = os.open(older_lock(home, repo) if older else repo_lock(home, repo), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return None
    except OSError as e:
        if e.errno in (errno.ELOOP, errno.EMLINK):  # a symlink, as each system says it
            return None
        raise
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return v.quoted(os.read(fd, 200).decode(errors="replace").strip()) or "unknown"
        return None
    finally:
        os.close(fd)


def abandon_start(err, repo, rdir, wt, lock_fd, opened=(), *, method):
    """Undo a start whose setup failed, record why, and raise the failure. Never returns.

    Runs for every failure, a named refusal or not (claude-config#1570). The original error is never
    replaced (L11): a VerificationError keeps its own problems, any other Exception becomes a named
    refusal carrying its own type and message, and an interrupt is raised again as itself. A cleanup
    step that fails is reported beside the original rather than hiding it, the steps after it still
    run, and the project's lock is released whatever happens.
    """
    if isinstance(err, v.VerificationError):
        stopped_by, detail = "start_failed", str(err)
    else:
        stopped_by = "start_error" if isinstance(err, Exception) else "start_interrupted"
        detail = "%s: %s" % (type(err).__name__, err) if str(err) else type(err).__name__
    detail = detail[:500]
    cleanup = []
    removed = False
    try:
        try:
            removed = remove_worktree(repo, wt)
            if not removed:
                cleanup.append("the worktree %s is still there or still listed by git; remove it with:"
                               " git -C %s worktree remove --force %s" % (wt, repo, wt))
        except Exception as e:
            cleanup.append("removing the worktree %s failed: %s: %s" % (wt, type(e).__name__, e))
        try:
            update_receipt(rdir, first=True, stopped_at=v.utc_now(), stopped_by=stopped_by,
                           worktree_removed=removed, stop_detail="; ".join([detail] + cleanup),
                           egress=egress.unmeasured("setup failed before serve started, so nothing was measured",
                                                    method))
        except Exception as e:
            cleanup.append("the stop could not be recorded in %s: %s: %s"
                           % (kept(rdir, RECEIPT), type(e).__name__, e))
    finally:
        for f in opened:
            # A descriptor this process opened a moment ago; closing it cannot lose anything, and
            # the cleanup's outcome is already decided above.
            with contextlib.suppress(OSError):
                if isinstance(f, int):
                    os.close(f)
                else:
                    f.close()
        os.close(lock_fd)
    problems = [("start-cleanup-failed", m) for m in cleanup]
    if isinstance(err, v.VerificationError):
        if not problems:
            raise err
        raise v.VerificationError(err.problems + problems) from err
    if isinstance(err, Exception):
        kind = "disk-full" if isinstance(err, OSError) and err.errno == errno.ENOSPC else "start-error"
        raise v.VerificationError([(kind, "setting up run %s failed before serve started: %s"
                                    % (run_id(rdir), detail))] + problems) from err
    for kind, message in problems:
        print("verification: %s: %s" % (kind, message), file=sys.stderr)
    raise err


def caller_lifeline():
    """The descriptor VERIFICATION_LIFELINE_FD names, or None when it is unset (claude-config#3682).

    Refused unless it is the READ end of a pipe: a write end held by the supervisor itself would keep
    the pipe open for ever, and anything else never ends when its caller does, so either would read
    as a lifeline that simply had not fired."""
    raw = os.environ.get("VERIFICATION_LIFELINE_FD", "")
    if raw == "":
        return None
    try:
        fd = int(raw)
        mode, flags = os.fstat(fd).st_mode, fcntl.fcntl(fd, fcntl.F_GETFL)
    except (ValueError, OSError) as e:
        v.fail("lifeline-bad", "VERIFICATION_LIFELINE_FD=%r names no open descriptor (%s)" % (raw, e))
    if not stat.S_ISFIFO(mode) or flags & os.O_ACCMODE != os.O_RDONLY:
        v.fail("lifeline-bad", "VERIFICATION_LIFELINE_FD=%r is not the read end of a pipe, so the run could"
               " never see its caller go" % raw)
    return fd


def end_unready(rdir, t, attempts, last):
    """End a run whose ready command never succeeded, and refuse as ready-timeout. A stop that could
    not signal the supervisor keeps its own refusal first, for its exit code (the app may still be
    running), with the ready-timeout and serve.log after it."""
    def ready_timeout():
        return ("ready-timeout", "the ready command never succeeded in %d attempts over %ss; last output: %s;"
                " serve.log: %s" % (attempts, t["ready_s"], last[-200:] or "(none)", tail(rdir, "serve.log")))

    try:
        request_stop(rdir, "ready_failed")
    except v.VerificationError as e:
        raise v.VerificationError(e.problems + [ready_timeout()])
    wait_for_supervisor(rdir, timeout_s=stop_wait_s(t))
    raise v.VerificationError(ready_timeout())


def fetched(repo, sha, what):
    if git(repo, "cat-file", "-e", sha + "^{commit}", check=False).returncode == 0:
        return
    got = git(repo, "fetch", "origin", sha, check=False)
    if got.returncode != 0:
        v.fail("base-fetch-failed", "commit %s is not in %s and could not be fetched from origin (%s), so %s"
               % (sha, repo, got.stderr.strip()[:300], what))


def text_at(repo, sha, path):
    if not git(repo, "ls-tree", sha, "--", path).stdout.strip():
        return None
    return git(repo, "show", "%s:%s" % (sha, path)).stdout


def checks_at_the_fork(repo, base, sha, area, judged):
    found = git(repo, "merge-base", base, sha, check=False)
    if found.returncode != 0:
        v.fail("fork-not-found", "the commit where %s left the base %s could not be found in %s (%s), so which checks this"
               " pull request changed cannot be told and no run was started. Fetch the whole history of both: git -C %s"
               " fetch --unshallow origin, or without --unshallow where that is refused" % (
                   sha[:7], base[:7], repo, found.stderr.strip()[:300] or "no common commit", repo))
    fork = found.stdout.strip()
    held = text_at(repo, fork, v.AREAS_PATH)
    try:
        then = {} if held is None else {a["name"]: a["guide"] for a in v.parse_areas(held)["areas"]}
        text = text_at(repo, fork, then.get(area["name"], area["guide"]))
        return judged if text is None else v.parse_guide_of_either_kind(text)["checks"]
    except v.VerificationError as e:
        v.fail("fork-guide-invalid", "the guide of %s, or %s, does not read at %s, the commit where this pull request left"
               " the base: %s. So which checks it changed cannot be told and no run was started. Merge the base branch"
               " into it, which moves that commit forward, and start again" % (
                   area["name"], v.AREAS_PATH, fork[:7], "; ".join(m for _, m in e.problems[:3])))


def proposal_shown(name, edits):
    return "# What the pull request changes in the checks of %s\n\n%s\n" % (name, "\n".join(
        "- [%s] %s" % (e["id"], "(taken out)" if e["new"] is None else e["new"]) for e in edits))


def areas_at_base(repo, base):
    held = text_at(repo, base, v.AREAS_PATH)
    try:
        return None if held is None else v.parse_areas(held)
    except v.VerificationError as e:
        v.fail("base-areas-invalid", "%s at the base commit %s is malformed, so which guide judges this run cannot be"
               " told: %s" % (v.AREAS_PATH, base[:7], "; ".join(m for _, m in e.problems[:3])))


def pictures_due(repo, base, wanted):
    due = {name: [] for name in wanted}
    on_base = areas_at_base(repo, base)
    for shot in shots.required_shots(on_base, wanted) if on_base else []:
        if shot["side"] == "head":
            due[shot["area"]].append(shot["name"])
    return due


def guides_from_base(repo, base, sha, doc, wanted):
    held = areas_at_base(repo, base)
    on_base = {} if held is None else {a["name"]: a["guide"] for a in held["areas"]}
    out = {}
    for area in doc["areas"]:
        name = area["name"]
        if name not in wanted:
            continue
        own = text_at(repo, sha, area["guide"])
        if own is None:
            v.fail("guide-missing", "%s does not exist at %s" % (area["guide"], sha))
        mine = v.parse_guide_of_either_kind(own)
        text = text_at(repo, base, on_base[name]) if name in on_base else None
        if text is None:
            out[name] = {"from": None, "judge": own, "proposed": []}
            continue
        try:
            checks = v.parse_guide_of_either_kind(text)["checks"]
        except v.VerificationError as e:
            v.fail("base-guide-invalid", "the guide of %s at the base commit %s, %s, is malformed: %s"
                   % (name, base[:7], on_base[name], "; ".join(m for _, m in e.problems[:3])))
        out[name] = {"from": base, "judge": text, "proposed": v.proposed_checks(
            checks, mine["checks"], checks_at_the_fork(repo, base, sha, area, checks))}
    return out


def start(repo, sha, areas_csv, scripts_of=None, base=None, give_up=lambda: False):
    if not v.SHA_RE.match(sha or ""):
        v.fail("bad-sha", "%r is not a full 40 character commit SHA (use the PR's headRefOid)" % sha)
    if not v.SHA_RE.match(base or ""):
        v.fail("bad-sha", "--base %r is not a full 40 character commit SHA (use the PR's baseRefOid)" % base)
    shared = None if scripts_of is None else running_copy_of(scripts_of)
    repo = os.path.realpath(repo)
    top = git(repo, "rev-parse", "--show-toplevel", check=False)
    if top.returncode != 0:
        v.fail("repo-not-git", "%s is not a git checkout" % repo)
    repo = os.path.realpath(top.stdout.strip())
    if git(repo, "cat-file", "-e", sha + "^{commit}", check=False).returncode != 0:
        v.fail("commit-missing", "commit %s is not in %s; fetch it first: git -C %s fetch origin pull/<number>/head"
               % (sha, repo, repo))
    fetched(repo, base, "the guide it is judged by could not be read and no run was started")
    shown = git(repo, "show", "%s:%s" % (sha, v.AREAS_PATH), check=False)
    if shown.returncode != 0:
        v.fail("areas-missing", "%s has no %s: this project has not opted in to verification guides"
               % (sha[:7], v.AREAS_PATH))
    doc = v.parse_areas(shown.stdout)
    wanted = [a.strip() for a in (areas_csv or "").split(",") if a.strip()]
    if not wanted:
        v.fail("bad-areas", "--areas needs at least one area name")
    unknown = [a for a in wanted if a not in v.area_names(doc)]
    if unknown:
        v.fail("area-unknown", "%s %s not defined in areas.json at %s (it defines %s)"
               % (", ".join(unknown), "is" if len(unknown) == 1 else "are", sha[:7], ", ".join(v.area_names(doc))))
    lifeline = caller_lifeline()

    home = v.verification_home()
    lock_fd = take_turn(home, repo, run_longest_s(doc["timeouts"]), lambda: give_up() or caller_gone(lifeline))
    try:
        older = held_by_an_older_run(home, repo)
    except OSError as e:
        os.close(lock_fd)
        v.fail("start-error", "whether a run of %s started by an older harness is still live could not be read from"
               " its lock, %s (%s), so no run was started" % (repo, older_lock(home, repo), e.strerror))
    if older:
        os.close(lock_fd)
        v.fail("run-busy", "a verification run of %s started by an older harness may still be live: its lock, %s, is"
               " held, and names receipt %s. `stop` goes by no such run (run-not-kept), so end it by hand: look with"
               " ps for its supervisor and its app, and start again once they are gone. The lock is let go when the"
               " process holding it ends" % (repo, older_lock(home, repo), older))

    rid = "%s-%s-%s" % (time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()), sha[:7], secrets.token_hex(3))
    rdir = v.receipt_dir(rid, home)
    wt = worktree_path(rdir)
    # Everything from here until the supervisor exists is setup, and ANY failure in it (a named
    # refusal, a full disk, an interrupt) gets the same cleanup: nothing else would remove the
    # worktree or record why the run never started (claude-config#1570).
    opened = []  # descriptors and files setup opened, closed again if it fails
    # The method the run's egress is judged by, which its record names from its first writing: a
    # stop that has no monitor to ask writes its field under the method the record names.
    method = doc["egress"]["method"]
    try:
        os.makedirs(rdir)
        # The run's own folder, before anything of the project exists to write in it.
        os.makedirs(egress.kept_folder(rdir), mode=0o700)
        # The run's own copy of these scripts, which its supervisor and every later step run.
        scripts = (pinned.keep(pinned.copy_folder(rid, home)) if shared is None
                   else pinned.share(pinned.copy_folder(rid, home), shared))
        os.ftruncate(lock_fd, 0)
        os.lseek(lock_fd, 0, os.SEEK_SET)
        os.write(lock_fd, rid.encode("utf-8", "replace"))
        update_receipt(rdir, first=True, run_folder=egress.run_folder(rid), receipt_refused=None,
                       schema=v.RECEIPT_SCHEMA, receipt_id=rid, machine=v.machine_name(), repo=repo,
                       head_sha=sha, checkout_sha=None, areas=wanted, url=doc.get("url"), started_at=v.utc_now(),
                       ready_at=None, stopped_at=None, stopped_by=None, stop_detail=None, serve_exit=None,
                       stop_command_exit=None, worktree=wt, worktree_removed=False, supervisor_pid=None,
                       serve_pid=None, serve_pgid=None, setup_pid=None, setup_pgid=None, setup_exit=None,
                       setup_left=None, build_stamp=None, build_stamp_source="none",
                       egress={"verdict": "unmeasured", "why": EGRESS_WHY, "method": method}, egress_sandbox=None,
                       egress_drive_sandbox=None, egress_monitor_pgid=None, egress_monitor_started=None,
                       drives="drives.jsonl", run_mark=secrets.token_hex(16))
        git(repo, "worktree", "add", "--detach", wt, sha)
        checkout = git(wt, "rev-parse", "HEAD").stdout.strip()
        update_receipt(rdir, checkout_sha=checkout)
        if checkout != sha:
            v.fail("checkout-mismatch", "the worktree is at %s, not %s" % (checkout, sha))
        doc = v.load_areas(os.path.join(wt, v.AREAS_PATH), root=wt)
        # With timeouts filled, so the supervisor reads one shape.
        write_whole(kept(rdir, AREAS), json.dumps(doc, indent=2), 0o600)
        guides = guides_from_base(repo, base, sha, doc, wanted)
        proposed = {name: g["proposed"] for name, g in guides.items() if g["proposed"]}
        egress.keep_guides(rdir, {egress.kept_guide(name + ".md"): g["judge"] for name, g in guides.items()})
        egress.leave_guides(rdir, {**{name + ".md": g["judge"] for name, g in guides.items()},
                                   **{name + ".proposed.md": proposal_shown(name, edits) for name, edits in proposed.items()}})
        update_receipt(rdir, guides_from={name: g["from"] for name, g in guides.items()},
                       guides_proposed=proposed, pictures_due=pictures_due(repo, base, wanted))
        r_fd, w_fd = os.pipe()
        opened.extend((r_fd, w_fd))
        log = os.fdopen(egress.open_shown(rdir, "supervisor.log"), "ab")
        opened.append(log)
        # A lifeline goes to the supervisor alone, as an argument: serve and the commands it runs
        # neither hold it nor see the variable naming it.
        tie = [] if lifeline is None else [lifeline]
        sup_env = {k: val for k, val in os.environ.items() if k not in ("VERIFICATION_LIFELINE_FD", egress.RUN_MARK_ENV)}
        sup = subprocess.Popen([sys.executable, os.path.join(scripts, "run_session.py"), "_supervise", rdir,
                                str(lock_fd), str(w_fd)] + [str(fd) for fd in tie], pass_fds=(lock_fd, w_fd, *tie),
                               start_new_session=True, env=sup_env,
                               stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, cwd=rdir)
    except BaseException as e:
        abandon_start(e, repo, rdir, wt, lock_fd, opened, method=method)
    os.close(w_fd)
    os.close(lock_fd)  # the supervisor holds the project's lock from here on
    said = b""
    while True:
        chunk = os.read(r_fd, 64)
        if not chunk:
            break
        said += chunk
    os.close(r_fd)
    if not said.startswith(b"ok"):
        exited = sup.poll()
        wait_for_supervisor(rdir, timeout_s=stop_wait_s(doc["timeouts"]))
        ended = read_receipt(rdir)
        if ended.get("stopped_by") == NOT_MEASURABLE:
            v.fail("egress-unavailable", "run %s was ended before anything was served: %s" % (rid, ended.get("stop_detail")))
        if ended.get("stopped_by") == SETUP_FAILED:
            v.fail("setup-failed", "run %s was ended before anything was served: %s; setup.log: %s"
                   % (rid, ended.get("stop_detail"), tail(rdir, "setup.log")))
        v.fail("supervisor-failed", "the supervisor did not start serve (exit %s): %s"
               % (exited, tail(rdir, "supervisor.log")))

    t = doc["timeouts"]
    attempts = max(1, int(math.ceil(t["ready_s"] / t["ready_interval_s"])))
    # With nothing served there is nothing to wait for: the run is ready once the supervisor is up.
    ready, last = not v.serves(doc), ""
    for i in range(attempts if v.serves(doc) else 0):
        rec = read_receipt(rdir)
        if rec.get("stopped_at"):
            v.fail("serve-stopped", "serve stopped before it was ready (%s); serve.log: %s"
                   % (rec.get("stopped_by"), tail(rdir, "serve.log")))
        code, last = run_project_command(rdir, rec, doc["commands"]["ready"], min(READY_ATTEMPT_MAX_S, t["ready_s"]))
        if code == 0:
            ready = True
            break
        if i < attempts - 1:
            nap(t["ready_interval_s"])
    if not ready:
        end_unready(rdir, t, attempts, last)

    stamp, source = None, "none"
    if doc["commands"].get("stamp"):
        code, out = run_project_command(rdir, read_receipt(rdir), doc["commands"]["stamp"], READY_ATTEMPT_MAX_S)
        line = out.strip().splitlines()[-1].strip() if out.strip() else ""
        stamp, source = (line, "stamp-command") if code == 0 and line else (None, "stamp-failed")
    rec = update_receipt(rdir, ready_at=v.utc_now(), build_stamp=stamp, build_stamp_source=source)
    if rec.get("stopped_at"):
        v.fail("serve-stopped", "serve stopped as it became ready (%s)" % rec.get("stopped_by"))
    print(json.dumps({"receipt_id": rid, "receipt_dir": rdir, "url": doc.get("url"), "worktree": wt,
                      "build_stamp": stamp, "build_stamp_source": source}), flush=True)
    return rid


# ---------------------------------------------------------------------------------------------
# drive, stop, status


def drive(rid, area, args):
    rdir = v.receipt_dir(rid)
    # The run's own record, written again so that a receipt rewritten beside it is found now and
    # not after the helper has run for an app that rewrote it.
    rec = update_receipt(rdir)
    if rec.get("stopped_at"):
        v.fail("run-stopped", "run %s has stopped (%s); start a new run" % (rid, rec.get("stopped_by")))
    if refused(rec):
        v.fail(*refused(rec))
    if area not in rec.get("areas", []):
        v.fail("area-not-in-run", "area %r is not one this run serves (%s)" % (area, ", ".join(rec.get("areas", []))))
    if not supervisor_alive(rdir):
        v.fail("run-stopped", "the supervisor of run %s is gone; run run_session.py stop %s" % (rid, rid))
    with open(kept(rdir, AREAS), errors="replace") as f:
        doc = json.load(f)
    env = dict(marked_env(rec, "run"), VERIFICATION_RECEIPT_DIR=rdir, VERIFICATION_WORKTREE=rec["worktree"],
               VERIFICATION_AREA=area)
    env.pop("VERIFICATION_URL", None)  # set only when this run serves, never inherited (claude-config#2951)
    if rec.get("url"):
        env["VERIFICATION_URL"] = rec["url"]
    env.pop(v.NATIVE_SHOT_ENV, None)
    if doc["commands"].get("native_shot"):
        env[v.NATIVE_SHOT_ENV] = doc["commands"]["native_shot"]
    # Under the reporting sandbox, so the run's egress verdict covers the drive helper too: the drive
    # profile, which reports as serve's does and also refuses the helper browser's UDP connect to port
    # 443 off this machine (claude-config#3319). What that is comes from the monitor's own word in
    # the folder the run's record names for it, which nothing under the run's profiles can write
    # (claude-config#5267). No word and a record naming no sandbox is a run on a machine with no
    # reporting sandbox: its verdict is unmeasured already and there is nothing to run the helper
    # under. A record that names a sandbox with no word behind it is refused.
    try:
        said = egress.drive_wrap(rid, rec.get("run_folder"))
    except ValueError as e:
        v.fail("drive-failed", "what this run's drive calls run under could not be read, so the drive helper was"
                               " not run: %s. Stop this run and start a new run" % e)
    if said is None and (rec.get("egress_drive_sandbox") or rec.get("egress_sandbox")):
        v.fail("drive-failed", "the record of run %s names a sandbox for its drive calls and the folder its monitor"
                               " keeps its word in, %s, does not say what they run under, so the drive helper was"
                               " not run. Stop this run and start a new run" % (rid, rec.get("run_folder")))
    wrap = said["sandbox"] if said else []
    # Under a monitor that asks for them (beats), one test connection right before the helper starts
    # and one right after it ends, which the run's monitor reads from this Mac's ledger
    # (claude-config#3576). A call that is interrupted makes no second one, and the run then reads
    # unmeasured: what the helper started may still be running. A monitor that asks for none is told
    # the call's process instead, below. None for a run with no monitor.
    around = said["ledger"] if said else None
    call = "%d-%d" % (os.getpid(), time.time_ns())
    beats = bool(said) and said["beats"]
    if said and not beats:
        # A monitor that asks for no test connection is told which process this call runs in
        # before the helper starts. Nothing else ties what the helper starts to the run, so a
        # call that cannot say it runs no helper: a stop would leave what it started running.
        why = egress.drive_harness(around, call)
        if why:
            v.fail("drive-failed", "which process this drive call runs in could not be recorded, so nothing would"
                                   " tie what the drive helper starts to the run, and the drive helper was not run:"
                                   " %s. Stop this run and start a new run" % why)

    def test_connection(side):
        why = beats and egress.drive_beat(rid, around, wrap[0], call, side)
        if why:
            say("verification: the test connection %s this drive call could not be made or recorded: %s" % (side, why))

    test_connection("before")
    try:
        code = run_drive_helper(rdir, wrap, doc["commands"]["drive"] + ' "$@"', args, cwd=rec["worktree"], env=env)
    except v.VerificationError:
        test_connection("after")
        raise
    test_connection("after")
    line = json.dumps({"at": v.utc_now(), "area": area, "args": list(args), "exit": code}) + "\n"
    # First in the run's own log, which the monitor counts, then in the copy a reader of the receipt
    # folder sees. The helper that just ran can leave a symlink or a pipe under the copy's name,
    # so that one is opened as neither and never waited on, and a copy that cannot be added to is
    # said and stops nothing.
    append_line(os.open(kept(rdir, DRIVES), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600), line)
    try:
        append_line(egress.open_shown(rdir, DRIVES), line)
    except OSError as e:
        say("verification: this drive call is in the run's own log, and the copy of that log beside the receipt,"
            " %s, could not be added to: %s" % (egress.shown(rdir, DRIVES), e.strerror or type(e).__name__))
    if code != 0:
        v.fail("drive-failed", "the drive helper exited %d" % code)
    return 0


def summary(rec):
    keys = ("receipt_id", "head_sha", "stopped_at", "stopped_by", "stop_detail", "serve_exit",
            "stop_command_exit", "worktree_removed", "serve_survivors", "left_running")
    return json.dumps({k: rec.get(k) for k in keys})


def left_unsignalled(rec):
    """The stop_detail of a run whose supervisor is gone with no ending and whose process groups
    `stop` may not end by number (see recovery_allowed): which groups it did not signal, and why."""
    groups = [what % rec[key] for what, key in (("setup's process group (%s)", "setup_pgid"),
                                                ("serve's process group (%s)", "serve_pgid"),
                                                ("the report stream's process group (%s)", "egress_monitor_pgid"))
              if rec.get(key)]
    detail = "the supervisor was gone and had recorded no ending"
    if groups:
        detail += ("; not signalled: %s. Nothing in the run's own folder says a number in its record is still this"
                   " run's: the"
                   " supervisor had begun to end its process groups itself, in a stop or a cut off, before it was"
                   " gone, or had asked for that record to be removed and left before the system answered, or the"
                   " run was started by a version of the harness that kept no such record. A"
                   " number may by now be another program's, and anything left of the run under it may still be"
                   " running" % " and ".join(groups))
    return detail


def stop(rid):
    rdir = v.receipt_dir(rid)
    # Everything below goes by the run's own record and folder. A run that keeps none, one started
    # by a harness from before that folder, is refused here by name with nothing signaled or
    # removed (not_kept): all that says which processes and which worktree were its own is the
    # receipt beside it, which the app it served can rewrite.
    rec = read_receipt(rdir)
    if not rec.get("stopped_at"):
        request_stop(rdir, "stop")
        wait_for_supervisor(rdir, timeout_s=stop_wait_s(run_timeouts(rdir)))
        rec = read_receipt(rdir)
        if not rec.get("stopped_at"):
            # The supervisor is gone and recorded no ending. Do what is left of its work here,
            # holding its lock so two recoveries cannot overlap.
            with open(kept(rdir, SUPERVISOR_LOCK), "a", errors="replace") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                rec = read_receipt(rdir)
                if rec.get("stopped_at"):
                    pass  # another recovery got there first
                elif recovery_allowed(rdir):
                    # Killed outright before it began to end its children, or left because the
                    # system never told it the file was gone (see leave_unended), having signalled
                    # nothing. By the numbers the run's record holds: this process has no child to
                    # hold, so only their recorded start times pin them (see end_pinned_group).
                    rec = do_stop(rdir, "recovered", detail="the supervisor was gone without stopping serve",
                                  by_receipt=True)
                else:
                    # It had begun to end its children itself, in a stop or a cut off, and died or
                    # left before it could record an ending; or a removal it had asked for and not
                    # seen answered landed after it left; or the run was started by a version of
                    # this file older than the supervisor's file. In each case nothing says the
                    # record's numbers are still this run's, so none is signalled.
                    rec = do_stop(rdir, "recovered", detail=left_unsignalled(rec), egress_why=EGRESS_LEFT)
    # Written once more, so that a receipt rewritten beside the run since its ending is found too.
    rec = update_receipt(rdir)
    print(summary(rec))
    return refuse_unclean(rec)


def refuse_unclean(rec):
    rewritten = [refused(rec)] if refused(rec) else []
    # A run whose worktree is still there has not been stopped clean, whatever else went well.
    left = [] if rec.get("worktree_removed") else [(
        "worktree-left", "the run is recorded as ended (%s), and its worktree, %s, was not removed. stop_detail says"
        " why: %s. Look at what is at that path before removing anything by hand: where it is a symlink, remove the"
        " symlink and never what it leads to, then run git -C %s worktree prune"
        % (rec.get("stopped_by"), rec.get("worktree"), rec.get("stop_detail"), rec.get("repo")))]
    # A project stop command that was never run has ended nothing of the project's.
    if rec.get("stop_command_exit") == "not-run":
        left.append((
            "stop-command-not-run", "the run is recorded as ended (%s), and the project's own stop command was not"
            " run, so whatever it ends may still be running. stop_detail says why: %s. Run the project's stop command"
            " (commands.stop in its areas.json) by hand, once you have read what it does"
            % (rec.get("stopped_by"), rec.get("stop_detail"))))
    # A process the run started outside its groups that the stop could not end is still running.
    if rec.get("left_running"):
        left.insert(0, (
            "left-running", "the run is recorded as ended (%s), and the stop could not end every process the run had"
            " started outside its process groups: %s. Each was still running when the stop gave up on it%s. Look at"
            " each by its number before ending anything by hand: a number may by now be another program's"
            % (rec.get("stopped_by"), "; ".join("%s (process %s): %s" % (e.get("process"), e.get("pid"), e.get("why"))
                                              for e in rec["left_running"][:LEFT_NAMED]),
               ", and there may be more, since its list of them was not a whole one (%s)"
               % rec["left_running_unread"] if rec.get("left_running_unread") else "")))
    # A group the stop did not signal, because nothing pinned its number to this run, that still
    # had something in it or could not be read.
    if rec.get("groups_unconfirmed"):
        left.insert(0, (
            "group-unconfirmed", "the run is recorded as ended (%s), and the stop did not signal %s: nothing pinned"
            " the number to this run, and something was still in a group under it or what was there could not be"
            " read, so what is left of the run may still be running. stop_detail says why: %s. Look with"
            " ps -o pid,pgid,lstart,command -g <number> before ending anything by hand: the number may by now be"
            " another program's" % (rec.get("stopped_by"), " and ".join(rec["groups_unconfirmed"]),
                                    rec.get("stop_detail"))))
    if rec.get("serve_survivors"):
        raise v.VerificationError([("serve-survived", "serve processes %s outlived the stop" % rec["serve_survivors"])]
                                  + left + rewritten)
    if rec.get("serve_pgid") and rec.get("serve_survivors") is None:
        # The run has an ending, and serve's group was not signalled or could not be read when it
        # was written: by a `stop` that could not go by its record's numbers, by a cut off that no
        # longer held serve or could not list its group, or by an ordinary stop whose ps failed or
        # could not be started, which killed the group unread. None is not "nothing left" (the
        # fourth #3807 review). A healthy stop records a list here, empty when all of serve went.
        # Each of those writes its reason into stop_detail, a cut off that follows a stop which had
        # killed the group unread included (the fifth #3807 review).
        raise v.VerificationError([(
            "serve-unconfirmed", "the run is recorded as ended (%s), and serve's process group (%s) was not"
            " signalled or could not be read when it ended, so the app may still be running and holding its"
            " port. stop_detail says why: %s" % (rec.get("stopped_by"), rec["serve_pgid"], rec.get("stop_detail")))]
            + left + rewritten)
    if left or rewritten:
        raise v.VerificationError(left + rewritten)
    return 0


def status(rid):
    """Print the run's own record, never the receipt beside the run, which the app the run served
    can write. Where that receipt is not the record, the record is still printed and the command
    then refuses by name (v.load_record), so what was printed is not taken for a run in order."""
    print(json.dumps(read_receipt(v.receipt_dir(rid)), indent=2))
    v.load_record(rid)
    return 0


def running_copy_of(head):
    """The copy of the scripts the run `head` keeps, when this start is run by it, which the hand
    off sees to; refused by name otherwise, before anything of a run is made."""
    if not pinned.RECEIPT_ID_RE.match(head):
        v.fail("receipt-bad-id", "--scripts-of %r is not a receipt id (shape 20261022T230000Z-0123456-a1b2c3)" % head)
    copy = pinned.copy_folder(head)
    if not os.path.lexists(copy):
        v.fail("run-copy-missing", "run %s keeps no copy of its scripts at %s, so a base run cannot run by them and"
               " none was started. A harness older than kept copies started it: start the head run again, which"
               " keeps a copy, then the base run with --scripts-of naming the new head run" % (head, copy))
    try:
        if os.path.samefile(pinned.skill_root(), copy):
            return copy
    except FileNotFoundError:
        pass
    v.fail("run-copy-not-used", "this start is run by the scripts at %s, not by the copy run %s keeps at %s, so no"
           " base run was started. Start it through the installed run_session.py, which hands it to that copy"
           % (pinned.skill_root(), head, copy))


def one_version(rid, base_rid):
    """Refuse a base run that does not run by the copy of the scripts the head run keeps: the two
    pictures of a comparison are then of two versions of the harness. Runs that both keep no copy,
    started before copies were kept, go on as before."""
    head, base = pinned.copy_folder(rid), pinned.copy_folder(base_rid)
    if not os.path.lexists(head) and not os.path.lexists(base):
        return
    try:
        if os.path.samefile(head, base):
            return
    except FileNotFoundError:
        pass
    v.fail("runs-not-one-version", "the base run %s does not run by the scripts the head run %s keeps at %s, so"
           " its pictures may be of another version of this harness and nothing was written. Start the base run"
           " again with run_session.py start ... --scripts-of %s, and stop it once shot" % (base_rid, rid, head, rid))


def write_screenshots(rid, areas_file, slug, pr, base_rid, link=None):
    """Write the pull request's Screenshots section from this run's pictures and a base run's, and
    keep what came of it in this run's receipt, whichever way it went."""
    rdir = v.receipt_dir(rid)
    # Each run's own record, with the receipt beside the run compared against it now, before
    # anything is written to GitHub: the section says which commit the pictures are of, and a
    # receipt the served app rewrote would have it say another. A run that keeps no record is
    # refused here too, when the outcome could not be kept.
    own = {}
    for one in dict.fromkeys((rid, base_rid)):
        own[one] = update_receipt(v.receipt_dir(one))
        if refused(own[one]):
            v.fail(*refused(own[one]))
    about = {"at": v.utc_now(), "repo": slug, "pr": pr, "base_receipt": base_rid}
    try:
        one_version(rid, base_rid)
        out = shots.write_section(v.load_areas(areas_file), slug, pr, base_rid, rid, link=link, receipts=own)
    except v.VerificationError as e:
        update_receipt(rdir, screenshots_section=dict(about, written=False, kind=e.problems[0][0],
                                                      detail=e.problems[0][1]))
        raise
    except Exception as e:
        update_receipt(rdir, screenshots_section=dict(about, written=False, kind="error",
                                                      detail="%s: %s" % (type(e).__name__, e)))
        raise
    update_receipt(rdir, screenshots_section=dict(about, kind=None, detail=None, **out))
    print(json.dumps(out))
    return 0


def stopped_record(rid, which):
    rec = update_receipt(v.receipt_dir(rid))
    if refused(rec):
        v.fail(*refused(rec))
    if not rec.get("stopped_at"):
        v.fail("%s-running" % which, "the %s run %s has not stopped, so nothing was run or written: stop it first"
               " with run_session.py stop %s" % (which, rid, rid))
    try:
        refuse_unclean(rec)
    except v.VerificationError as e:
        again = ("start a new head run of the pull request and compare that one" if which == "head" else
                 "run compare with --base <the base sha> in place of --base-receipt, which takes a new base run")
        raise v.VerificationError([(
            "%s-stop-unclean" % which, "the %s run %s is recorded as stopped, and its stop did not end clean, as the"
            " lines below say, so what it served may still be running and holding its port, and nothing was run or"
            " written. The record keeps how that stop ended, so this run is refused however often it is asked: deal"
            " with each line below, then %s" % (which, rid, again))] + e.problems) from None
    return rec


def not_the_head(head, sha, what):
    if sha == head.get("head_sha"):
        v.fail("base-is-head", "%s is at %s, the commit the head run %s was taken at. A base run is taken at the pull"
               " request's base commit (its baseRefOid), never at its head, so nothing was run or written"
               % (what, sha, head.get("receipt_id")))


def shoot_and_stop(base_rid, areas, phase):
    try:
        try:
            phase["now"] = "shooting"
            if phase["signal"] is not None:
                phase["now"] = "stopping"
                raise StopRequested()
            failed = shots.shoot(base_rid, "base", areas)
        finally:
            phase["now"] = "stopping"
    except BaseException as e:
        try:
            stop(base_rid)
        except v.VerificationError as s:
            if isinstance(e, v.VerificationError):
                raise v.VerificationError(s.problems + e.problems) from None
            raise
        raise
    missing = [] if not failed else [(
        "drive-failed", "the drive helper did not save %s in the base run %s, which is stopped, so nothing was"
        " written" % ("; ".join(shots.label(s) for s in failed), base_rid))]
    try:
        stop(base_rid)
    except v.VerificationError as s:
        raise v.VerificationError(s.problems + missing) from None
    if missing:
        raise v.VerificationError(missing)


def run_base(rid, head, base_sha, wanted, areas):
    phase = {"now": "starting", "signal": None, "base": None}

    def on_signal(signum, frame):
        phase["signal"] = signum
        if phase["now"] == "shooting":
            phase["now"] = "stopping"
            raise StopRequested()

    def signalled():
        return ("compare-signalled", "compare was sent signal %d while the base run %s ran, and ended or stopped that"
                " run as the lines here say, so nothing was written" % (phase["signal"], phase["base"] or "it started"))

    was = {s: signal.signal(s, on_signal) for s in STOP_SIGNALS}
    try:
        phase["base"] = start(head["repo"], base_sha, ",".join(wanted), scripts_of=rid, base=base_sha,
                              give_up=lambda: phase["signal"] is not None)
        try:
            shoot_and_stop(phase["base"], areas, phase)
        except StopRequested:
            pass
    except v.VerificationError as e:
        if phase["signal"] is None:
            raise
        raise v.VerificationError(e.problems + [signalled()]) from None
    finally:
        for s, handler in was.items():
            signal.signal(s, handler)
    if phase["signal"] is not None:
        raise v.VerificationError([signalled()])
    return phase["base"]


def compare(rid, areas_file, slug, pr, base_sha=None, base_rid=None, link=None):
    head = stopped_record(rid, "head")
    areas = v.load_areas(areas_file)
    wanted = [a for a in head.get("areas", []) if a in v.area_names(areas)]
    if not wanted:
        v.fail("base-areas-none", "none of run %s's areas (%s) is named in %s, the base's areas.json, so the base has"
               " nothing to picture and no base run was started" % (rid, ", ".join(head.get("areas", [])), areas_file))
    if not shots.required_shots(areas, head.get("areas", [])):
        v.fail("screenshots-no-screens", "run %s covers %s, and none of them declares screens in %s, so there is"
               " nothing to picture and no base run was started" % (rid, ", ".join(head.get("areas", [])), areas_file))
    if base_rid is not None:
        not_the_head(head, stopped_record(base_rid, "base").get("head_sha"), "the base run %s" % base_rid)
        return write_screenshots(rid, areas_file, slug, pr, base_rid, link)
    if not v.SHA_RE.match(base_sha):
        v.fail("bad-sha", "--base %r is not a full 40 character commit SHA (use the PR's baseRefOid)" % base_sha)
    not_the_head(head, base_sha, "--base")
    repo = head["repo"]
    fetched(repo, base_sha, "no base run was started")
    base_rid = run_base(rid, head, base_sha, wanted, areas)
    try:
        return write_screenshots(rid, areas_file, slug, pr, base_rid, link)
    except v.VerificationError as e:
        again = "run_session.py compare %s --base-receipt %s --areas-file %s --repo %s --pr %d%s" % (
            rid, base_rid, shlex.quote(areas_file), shlex.quote(slug), pr,
            "" if link is None else " --link %s" % shlex.quote(link))
        raise v.VerificationError(e.problems + [(
            "base-run-kept", "the base run %s was shot and stopped and is kept, so once the refusal above is dealt"
            " with, the section is written from it without running the base again by: %s" % (base_rid, again))])


def main(argv):
    # SIGCHLD is set back to its default. Where the system acts on an ignored SIGCHLD it collects
    # every child of the process the moment the child exits, and then no child would pin its number
    # (see held) and every exit would read as 0. Linux acts on a setting inherited from the caller.
    # This Mac does not (measured 2026-11-27, the third #3807 review: the exited child of a program
    # that had inherited the ignore stayed uncollected until it was waited for) and acts only on a
    # program that set the ignore itself. So for a supervisor that `start` launches on macOS this
    # line changes nothing, and nothing in this file rests on it there. Only the main thread may set
    # a signal's action, and this is always run on it.
    if threading.current_thread() is threading.main_thread():
        signal.signal(signal.SIGCHLD, signal.SIG_DFL)
    if argv[:1] == ["_supervise"] and len(argv) in (4, 5):
        return supervise(argv[1], int(argv[2]), int(argv[3]), int(argv[4]) if len(argv) == 5 else None)
    if argv[:1] == ["drive"]:
        # Written out rather than argparse, whose remainder would swallow --area: exactly
        # `drive <receipt id> --area <name> -- <helper arguments>`.
        if len(argv) < 5 or argv[2] != "--area" or argv[4] != "--":
            print("verification: usage: run_session.py drive <receipt id> --area <name> -- <helper arguments>",
                  file=sys.stderr)
            return 2
        argv_drive = argv
    else:
        argv_drive = None
    ap = argparse.ArgumentParser(prog="run_session.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("start")
    s.add_argument("--repo", required=True)
    s.add_argument("--sha", required=True)
    s.add_argument("--base", required=True)
    s.add_argument("--areas", required=True)
    s.add_argument("--scripts-of")
    for name in ("stop", "status"):
        sub.add_parser(name).add_argument("receipt_id")
    s = sub.add_parser("screenshots")
    s.add_argument("receipt_id")
    for k in ("--areas-file", "--repo", "--base-receipt"):
        s.add_argument(k, required=True)
    s.add_argument("--pr", required=True, type=int)
    s.add_argument("--link")
    s = sub.add_parser("compare")
    s.add_argument("receipt_id")
    for k in ("--areas-file", "--repo"):
        s.add_argument(k, required=True)
    s.add_argument("--pr", required=True, type=int)
    s.add_argument("--link")
    base = s.add_mutually_exclusive_group(required=True)
    base.add_argument("--base")
    base.add_argument("--base-receipt")
    a = ap.parse_args(argv) if argv_drive is None else None
    try:
        if argv_drive is not None:
            return drive(argv_drive[1], argv_drive[3], argv_drive[5:])
        if a.cmd == "start":
            start(a.repo, a.sha, a.areas, a.scripts_of, a.base)
            return 0
        if a.cmd == "stop":
            return stop(a.receipt_id)
        if a.cmd == "screenshots":
            return write_screenshots(a.receipt_id, a.areas_file, a.repo, a.pr, a.base_receipt, a.link)
        if a.cmd == "compare":
            return compare(a.receipt_id, a.areas_file, a.repo, a.pr, a.base, a.base_receipt, a.link)
        return status(a.receipt_id)
    except v.VerificationError as e:
        for kind, msg in e.problems:
            print("verification: %s: %s" % (kind, msg), file=sys.stderr)
        return e.code
    except OSError as e:
        if e.errno == errno.ENOSPC:
            print("verification: disk-full: %s" % e, file=sys.stderr)
            return 8
        raise


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv[1:]))
