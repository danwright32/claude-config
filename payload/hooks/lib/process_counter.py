#!/usr/bin/env python3
"""The resident process counter (claude-config#4036).

launchd keeps this running under Dan's user (`claude-sync count-processes`, label
com.claudesync.processes). Every 20 seconds it reads his processes from inside itself, through the
macOS process library, and counts the live copies of each whole command line. When one line reaches
the threshold (300 to start), or his total reaches half the per user process limit, it writes a
warning file the session notice process-runaway-notice.sh reads, and posts one Mac notification at
the first crossing. It stops nothing and starts no process apart from that one notification.

Callers can rely on these files in the state folder (PROCESS_COUNTER_DIR, by default
$CLAUDE_HOME/state/process-count), each tab separated:

  heartbeat   one line, rewritten every poll: time, pid, version, ok|failed, top count, its
              program, total, limit (0 when unreadable), unreadable=N, reason (- when all was judged)
  warning     present only while an episode stands: `episode <start>`, `why line|total|line+total`
              (what was last over), `total <total> <limit> <threshold>`, `unread <count>`,
              `peak <count> <program> <first word> <line id> <count now, - when nothing could be read>
              <highest total>`, one `line <count> <program> <first word> <line id> <oldest start>
              <oldest pid>` per line at or over the threshold (when none is, the peak's line, or the
              top line where the peak never reached the threshold or its line can no longer be read;
              no row when no command line could be read),
              `notified <state> <detail>`
  history     one line per ended episode: start, end, peak count, program, first word, line id,
              peak total, limit, yes|no for whether the total came within 10 of the limit
  hourly.log  one line per hour: hour, top count, program, line id, highest total, limit, highest
              unreadable, polls; rows older than 30 days are dropped

No whole command line is ever written. A line is named by its program, its first argument only when
that is plain lowercase letters, and a line id keyed with a random secret kept on this Mac only.

Commands: `run` (the resident loop), `poll` (one poll, then exit), `top [N]` (print the top lines,
write nothing). Test settings: PROCESS_COUNTER_FIXTURE (a canned list: pid, start, program, command
line, tab separated, `-` for arguments that could not be read), PROCESS_COUNTER_LIMIT,
PROCESS_COUNTER_THRESHOLD, PROCESS_COUNTER_NOW, PROCESS_COUNTER_INTERVAL, PROCESS_COUNTER_MAX_POLLS,
PROCESS_COUNTER_NOTIFIER, PROCESS_COUNTER_SHELL.
"""
import ctypes
import ctypes.util
import fcntl
import hashlib
import hmac
import json
import os
import re
import secrets
import subprocess
import sys
import time

THRESHOLD = 300
INTERVAL = 20.0
LINES_KEPT = 10
QUIET_POLLS_TO_END = 3
FILLED_MARGIN = 10
KEEP_HOURS_DAYS = 30
ASLEEP_RETRY_POLLS = 15
NOTIFIER_WAIT = 10
FIRST_WORD = re.compile(rb"[a-z][a-z0-9]{0,19}")
PROGRAM_CHARS = re.compile(r"[^A-Za-z0-9._+-]")
NO_LIMIT = "the per user process limit could not be read, so half the limit is not judged"
NOTHING_READ = "no command line could be read, so copies of one command line are not judged"
# Started once for a notification. The sleep check is lib/sleep.sh's own predicate, so the counter
# stays quiet while Dan is asleep exactly as claude-sync's notify does.
NOTIFY_SCRIPT = (
    'if [ -f "$1" ] && . "$1" 2>/dev/null && sleep_active; then exit 3; fi\n'
    'command -v "$2" >/dev/null 2>&1 || exit 4\n'
    '"$2" -title "$3" -message "$4" >/dev/null 2>&1\n'
)

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.abspath(__file__), "rb") as _own:
    VERSION = hashlib.sha256(_own.read()).hexdigest()[:10]
_waiting_notifiers = []


class ListError(Exception):
    """The process list could not be read, so nothing can be judged from this poll."""


def setting(name, default, kind=str):
    raw = os.environ.get(name, "")
    if raw == "":
        return default
    try:
        return kind(raw)
    except ValueError:
        raise ListError("%s=%r is not a %s" % (name, raw, kind.__name__))


def state_dir():
    home = os.environ.get("CLAUDE_HOME") or os.path.join(os.path.expanduser("~"), ".claude")
    return os.environ.get("PROCESS_COUNTER_DIR") or os.path.join(home, "state", "process-count")


def program_name(name):
    if not name or name == "?":
        return "?"
    name = PROGRAM_CHARS.sub("_", name)[:16]
    return name or "?"


# ---------- reading the list ----------

def read_fixture(path):
    rows = []
    try:
        with open(path, "rb") as f:
            lines = f.read().splitlines()
    except OSError as e:
        raise ListError("the process list %s could not be read: %s" % (path, e.strerror))
    for n, raw in enumerate(lines, 1):
        if not raw.strip() or raw.startswith(b"#"):
            continue
        parts = raw.split(b"\t", 3)
        try:
            if len(parts) != 4:
                raise ValueError
            pid, start = int(parts[0]), int(parts[1])
        except ValueError:
            raise ListError("line %d of the process list %s is not a pid, a start time, a program and a "
                            "command line separated by tabs" % (n, path))
        args = None if parts[3] == b"-" else parts[3].split(b" ")
        rows.append((pid, start, program_name(parts[2].decode("utf-8", "replace")), args))
    if not rows:
        raise ListError("the process list %s holds no process" % path)
    return rows


class System:
    """Dan's processes, read through libproc and sysctl from inside this process."""

    PROC_UID_ONLY = 4
    PROC_PIDTBSDINFO = 3
    BSDINFO_SIZE = 136  # struct proc_bsdinfo: pbi_comm at 48, pbi_start_tvsec at 120

    def __init__(self):
        try:
            self.libproc = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
            self.libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
        except OSError as e:
            raise ListError("the macOS process library could not be loaded: %s" % e)
        self.libc.sysctl.argtypes = [ctypes.POINTER(ctypes.c_int), ctypes.c_uint, ctypes.c_void_p,
                                     ctypes.POINTER(ctypes.c_size_t), ctypes.c_void_p, ctypes.c_size_t]
        self.libc.sysctlbyname.argtypes = [ctypes.c_char_p, ctypes.c_void_p,
                                           ctypes.POINTER(ctypes.c_size_t), ctypes.c_void_p, ctypes.c_size_t]
        argmax = self.int_sysctl(b"kern.argmax") or 1048576
        self.args_buf = ctypes.create_string_buffer(argmax)
        self.info = ctypes.create_string_buffer(self.BSDINFO_SIZE)

    def int_sysctl(self, name):
        value = ctypes.c_int(0)
        size = ctypes.c_size_t(ctypes.sizeof(value))
        if self.libc.sysctlbyname(name, ctypes.byref(value), ctypes.byref(size), None, 0) != 0:
            return 0
        return value.value

    def pids(self, uid):
        need = self.libproc.proc_listpids(self.PROC_UID_ONLY, uid, None, 0)
        if need <= 0:
            raise ListError("proc_listpids returned %d (errno %d)" % (need, ctypes.get_errno()))
        for _ in range(4):
            slots = need // 4 + 512
            buf = (ctypes.c_int * slots)()
            got = self.libproc.proc_listpids(self.PROC_UID_ONLY, uid, buf, ctypes.sizeof(buf))
            if got <= 0:
                raise ListError("proc_listpids returned %d (errno %d)" % (got, ctypes.get_errno()))
            if got < ctypes.sizeof(buf):
                return [p for p in buf[: got // 4] if p > 0]
            need = got * 2
        raise ListError("the process list kept growing faster than it could be read")

    def one(self, pid):
        start, name = 0, "?"
        if self.libproc.proc_pidinfo(pid, self.PROC_PIDTBSDINFO, 0, self.info, self.BSDINFO_SIZE) == self.BSDINFO_SIZE:
            raw = self.info.raw
            start = int.from_bytes(raw[120:128], "little")
            name = raw[48:64].split(b"\0")[0].decode("utf-8", "replace")
        args = None
        size = ctypes.c_size_t(len(self.args_buf))
        mib = (ctypes.c_int * 3)(1, 49, pid)  # CTL_KERN, KERN_PROCARGS2
        if self.libc.sysctl(mib, 3, self.args_buf, ctypes.byref(size), None, 0) == 0 and size.value > 4:
            raw = self.args_buf.raw[: size.value]
            argc = int.from_bytes(raw[:4], "little")
            rest = raw[4:]
            cut = rest.find(b"\0")
            if cut >= 0 and argc > 0:
                parts = rest[cut:].lstrip(b"\0").split(b"\0")[:argc]
                if parts and parts[0]:
                    args = parts
        return (pid, start, program_name(name), args)

    def rows(self):
        out = []
        for pid in self.pids(os.getuid()):
            try:
                out.append(self.one(pid))
            except Exception:  # one process's bad data never costs the whole poll
                out.append((pid, 0, "?", None))
        return out

    def limit(self):
        return self.int_sysctl(b"kern.maxprocperuid")


def read_list(system):
    fixture = os.environ.get("PROCESS_COUNTER_FIXTURE")
    if fixture:
        rows = read_fixture(fixture)
        limit = setting("PROCESS_COUNTER_LIMIT", 0, int)
    else:
        rows = system.rows()
        limit = setting("PROCESS_COUNTER_LIMIT", 0, int) or system.limit()
    return rows, limit


# ---------- counting ----------

def group(rows):
    """Copies of each whole command line: key -> [count, oldest start, oldest pid, program, first word]."""
    groups = {}
    unreadable = 0
    for pid, start, prog, args in rows:
        if args is None:
            unreadable += 1
            continue
        key = b" ".join(args)
        first = args[1].decode(errors="replace") if len(args) > 1 and FIRST_WORD.fullmatch(args[1]) else "-"
        g = groups.get(key)
        if g is None:
            groups[key] = [1, start, pid, prog, first]
            continue
        g[0] += 1
        if start and (not g[1] or start < g[1]):
            g[1], g[2] = start, pid
    ranked = sorted(groups.items(), key=lambda kv: -kv[1][0])
    return ranked, unreadable


def line_id(secret, key):
    return hmac.new(secret, key, hashlib.sha256).hexdigest()[:10]


def load_secret(folder, create):
    path = os.path.join(folder, "secret")
    try:
        with open(path, "rb") as f:
            value = f.read()
        if len(value) >= 16:
            return value
    except OSError:
        pass
    if not create:
        return secrets.token_bytes(32)
    value = secrets.token_bytes(32)
    fd = os.open(path + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(value)
    os.replace(path + ".new", path)
    return value


# ---------- files ----------

def write_whole(path, text):
    tmp = "%s.%d.new" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8", errors="replace") as f:
        f.write(text)
    os.replace(tmp, path)


def tsv(*fields):
    return "\t".join(str(f).replace("\t", " ").replace("\n", " ") for f in fields) + "\n"


def write_heartbeat(folder, now, outcome, top=0, prog="-", total=0, limit=0, unreadable="-", reason="-"):
    os.makedirs(folder, exist_ok=True)
    write_whole(os.path.join(folder, "heartbeat"),
                tsv(int(now), os.getpid(), VERSION, outcome, top, prog, total, limit,
                    "unreadable=%s" % unreadable, reason or "-"))


def load_state(folder):
    try:
        with open(os.path.join(folder, "state.json"), encoding="utf-8", errors="replace") as f:
            state = json.load(f)
        if isinstance(state, dict):
            return state
    except (OSError, ValueError):
        pass
    return {"polls": 0, "hour": None, "episode": None}


def hour_key(now):
    return time.strftime("%Y-%m-%dT%H", time.localtime(now))


def write_hour_row(folder, hour, now):
    path = os.path.join(folder, "hourly.log")
    row = tsv(hour["key"], hour["top"], hour["prog"], hour["lineid"], hour["total"], hour["limit"],
              hour["unreadable"], hour["polls"])
    oldest = now - KEEP_HOURS_DAYS * 86400
    kept = []
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                try:
                    when = time.mktime(time.strptime(line.split("\t", 1)[0], "%Y-%m-%dT%H"))
                except ValueError:
                    continue
                if when >= oldest:
                    kept.append(line)
    except OSError:
        pass
    write_whole(path, "".join(kept) + row)


# ---------- notification ----------

def notify(message):
    """One notification attempt. Returns the state to record and a detail."""
    shell = os.environ.get("PROCESS_COUNTER_SHELL") or "/bin/bash"
    notifier = os.environ.get("PROCESS_COUNTER_NOTIFIER") or "terminal-notifier"
    for waiting in list(_waiting_notifiers):
        if waiting.poll() is not None:
            _waiting_notifiers.remove(waiting)
    try:
        child = subprocess.Popen(
            [shell, "-c", NOTIFY_SCRIPT, "process-counter-notify", os.path.join(HERE, "sleep.sh"),
             notifier, "claude-sync", message],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            close_fds=True, start_new_session=True)
    except OSError as e:
        return "failed", "the notifier could not be started: %s" % (e.strerror or e)
    try:
        rc = child.wait(timeout=NOTIFIER_WAIT)
    except subprocess.TimeoutExpired:
        _waiting_notifiers.append(child)
        return "unknown", "the notifier had not finished after %d seconds" % NOTIFIER_WAIT
    if rc == 0:
        return "posted", "-"
    if rc == 3:
        return "asleep", "held while Dan is asleep"
    if rc == 4:
        return "no-notifier", "%s is not on this Mac" % notifier
    return "failed", "the notifier exited %d" % rc


def notice_text(episode, top):
    count, prog, first = top
    what = prog if first == "-" else "%s %s" % (prog, first)
    if episode["why"] == "total":
        return ("Your user has %d processes, more than half its limit of %d. Nothing was stopped. "
                "The next Claude session says more." % (episode["total"], episode["limit"]))
    return ("%d copies of one command line (%s) are running, oldest since %s. Nothing was stopped. "
            "The next Claude session says more." % (count, what, time.strftime("%-I:%M %p", time.localtime(episode["oldest"]))))


# ---------- one poll ----------

def poll(folder, system, now):
    threshold = setting("PROCESS_COUNTER_THRESHOLD", THRESHOLD, int)
    rows, limit = read_list(system)
    ranked, unreadable = group(rows)
    total = len(rows)
    os.makedirs(folder, exist_ok=True)
    secret = load_secret(folder, create=True)
    top, oldest, prog, first, top_id = 0, 0, "-", "-", "-"
    if ranked:
        top_key, (top, oldest, _pid, prog, first) = ranked[0]
        top_id = line_id(secret, top_key)
    state = load_state(folder)
    state["polls"] = int(state.get("polls") or 0) + 1

    hour = state.get("hour")
    key = hour_key(now)
    if hour and hour.get("key") != key:
        write_hour_row(folder, hour, now)
        hour = None
    if not hour:
        hour = {"key": key, "top": 0, "prog": "-", "lineid": "-", "total": 0, "limit": limit,
                "unreadable": 0, "polls": 0}
    hour["polls"] += 1
    if top > hour["top"]:
        hour.update(top=top, prog=prog, lineid=top_id)
    hour["total"] = max(hour["total"], total)
    hour["unreadable"] = max(hour["unreadable"], unreadable)
    hour["limit"] = limit
    state["hour"] = hour

    over_line = top >= threshold
    over_total = bool(limit) and total * 2 >= limit
    episode = state.get("episode")
    said = ""
    if episode is None and (over_line or over_total):
        episode = {"start": int(now), "peak": 0, "prog": prog, "first": first, "lineid": top_id,
                   "peak_total": 0, "unread_low": unreadable, "quiet": 0, "notified": "pending",
                   "detail": "-", "next_try": 0}
        said = "a runaway began"
    if episode is not None:
        if over_line or over_total:
            episode["why"] = "line+total" if over_line and over_total else ("total" if over_total else "line")
        episode.update(total=total, limit=limit, oldest=oldest)
        if top > episode["peak"]:
            episode.update(peak=top, prog=prog, first=first, lineid=top_id)
        episode["peak_total"] = max(episode["peak_total"], total)
        episode["unread_low"] = min(episode.get("unread_low", unreadable), unreadable)
        most_possible = top + unreadable - episode["unread_low"] if ranked else total
        quiet = most_possible * 2 < threshold and not over_total
        episode["quiet"] = episode["quiet"] + 1 if quiet else 0
        if episode["quiet"] >= QUIET_POLLS_TO_END:
            filled = "yes" if limit and episode["peak_total"] >= limit - FILLED_MARGIN else "no"
            with open(os.path.join(folder, "history"), "a", encoding="utf-8", errors="replace") as f:
                f.write(tsv(episode["start"], int(now), episode["peak"], episode["prog"], episode["first"],
                            episode["lineid"], episode["peak_total"], limit, filled))
            try:
                os.remove(os.path.join(folder, "warning"))
            except FileNotFoundError:
                pass
            episode = None
            said = "the runaway ended"
        else:
            due = episode["notified"] in ("pending", "failed") or (
                episode["notified"] == "asleep" and state["polls"] >= episode["next_try"])
            if due and (over_line or over_total):
                episode["notified"], episode["detail"] = notify(notice_text(episode, (top, prog, first)))
                episode["next_try"] = state["polls"] + ASLEEP_RETRY_POLLS
            peak_line = [(k, g) for k, g in ranked if line_id(secret, k) == episode["lineid"]]
            peak_now = "-" if not ranked else (peak_line[0][1][0] if peak_line else 0)
            lines = [(k, g) for k, g in ranked[:LINES_KEPT] if g[0] >= threshold]
            if not lines:
                lines = peak_line if peak_line and episode["peak"] >= threshold else ranked[:1]
            text = tsv("episode", episode["start"]) + tsv("why", episode["why"])
            text += tsv("total", total, limit, threshold) + tsv("unread", unreadable)
            text += tsv("peak", episode["peak"], episode["prog"], episode["first"], episode["lineid"], peak_now,
                        episode["peak_total"])
            for k, g in lines:
                text += tsv("line", g[0], g[3], g[4], line_id(secret, k), g[1], g[2])
            text += tsv("notified", episode["notified"], episode["detail"])
            write_whole(os.path.join(folder, "warning"), text)
    state["episode"] = episode
    write_whole(os.path.join(folder, "state.json"), json.dumps(state))
    reason = ", and ".join(([] if limit else [NO_LIMIT]) + ([] if ranked else [NOTHING_READ])) or "-"
    write_heartbeat(folder, now, "ok", top, prog, total, limit, unreadable, reason)
    return {"total": total, "top": top, "prog": prog, "limit": limit, "said": said,
            "active": episode is not None}


def take_lock(folder, wait):
    os.makedirs(folder, exist_ok=True)
    handle = open(os.path.join(folder, "lock"), "a", encoding="utf-8", errors="replace")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
    except BlockingIOError:
        handle.close()
        return None
    return handle


def own_file_stamp():
    try:
        st = os.stat(os.path.abspath(__file__))
        return (st.st_ino, st.st_size, st.st_mtime_ns)
    except OSError:
        return None


def fail_poll(folder, now, reason):
    print("process counter: this poll FAILED, so nothing was judged from it: %s" % reason, file=sys.stderr)
    try:
        write_heartbeat(folder, now, "failed", reason=reason)
    except OSError as e:
        print("process counter: and its heartbeat could not be written in %s: %s" % (folder, e), file=sys.stderr)


def now_seconds():
    fixed = os.environ.get("PROCESS_COUNTER_NOW", "")
    return int(fixed) if fixed.isdigit() else time.time()


def system_or_none():
    if os.environ.get("PROCESS_COUNTER_FIXTURE"):
        return None
    return System()


def most_copies(result):
    if not result["top"]:
        return "no command line could be read"
    return "the most copies of one command line %d (%s)" % (result["top"], result["prog"])


def cmd_poll(folder):
    lock = take_lock(folder, wait=False)
    if lock is None:
        print("another copy of the process counter is polling (it holds %s), so this one wrote nothing."
              % os.path.join(folder, "lock"))
        return 0
    now = now_seconds()
    try:
        result = poll(folder, system_or_none(), now)
    except ListError as e:
        fail_poll(folder, now, str(e))
        return 1
    print("process counter: %d processes, %s, limit %s.%s"
          % (result["total"], most_copies(result), result["limit"] or "unreadable",
             " A runaway warning stands." if result["active"] else ""))
    return 0


def cmd_run(folder):
    lock = take_lock(folder, wait=True)
    interval = setting("PROCESS_COUNTER_INTERVAL", INTERVAL, float)
    max_polls = setting("PROCESS_COUNTER_MAX_POLLS", 0, int)
    stamp = own_file_stamp()
    system = None
    polls = 0
    active = False
    print("process counter %s: started, pid %d, polling every %g seconds." % (VERSION, os.getpid(), interval),
          file=sys.stderr)
    while True:
        now = now_seconds()
        try:
            if system is None:
                system = system_or_none()
            result = poll(folder, system, now)
            active = result["active"]
            if result["said"]:
                print("process counter: %s: %s, %d processes of %s."
                      % (result["said"], most_copies(result), result["total"], result["limit"]),
                      file=sys.stderr)
        except ListError as e:
            fail_poll(folder, now, str(e))
        except Exception as e:  # a fault in this program is recorded, and the next poll tries again
            fail_poll(folder, now, "%s: %s" % (type(e).__name__, e))
        polls += 1
        if max_polls and polls >= max_polls:
            print("process counter: stopped after %d polls (PROCESS_COUNTER_MAX_POLLS)." % polls, file=sys.stderr)
            lock.close()
            return 0
        if not active and own_file_stamp() != stamp:
            print("process counter: a newer copy of this program is on disk, so this one ends and launchd "
                  "starts that one.", file=sys.stderr)
            lock.close()
            return 0
        time.sleep(interval)


def cmd_top(folder, n):
    try:
        rows, _limit = read_list(system_or_none())
    except ListError as e:
        print("process counter: the process list could not be read: %s" % e, file=sys.stderr)
        return 1
    ranked, unreadable = group(rows)
    secret = load_secret(folder, create=False)
    for key, (count, oldest, pid, prog, first) in ranked[:n]:
        print(tsv(count, prog, first, line_id(secret, key), oldest, pid), end="")
    if unreadable:
        sys.stdout.flush()
        print("process counter: %d processes could not be read, so they are in no row above." % unreadable,
              file=sys.stderr)
    return 0


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    sys.stderr.reconfigure(errors="replace")
    folder = state_dir()
    command = argv[1] if len(argv) > 1 else ""
    if command == "run":
        return cmd_run(folder)
    if command == "poll":
        return cmd_poll(folder)
    if command == "top":
        return cmd_top(folder, int(argv[2]) if len(argv) > 2 and argv[2].isdigit() else 20)
    print("usage: process_counter.py run | poll | top [N]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
