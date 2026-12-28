"""gh_allowance.py: the Python twin of gh-allowance.sh, the floor of GitHub allowance every bulk
reader stops at so merges and status checks keep room (claude-config#4841).

Every call is answered by the shell helper, so the reading, the floor, the stop and its wording are
the shell's one rule and never a copy of it (L370). The helper is started once for this process
(gh-allowance-serve.sh, which runs the commands of gh-allowance.sh and gh-allowance-checkpoint.sh) and answers every call after, each one as a command of
its own would, since starting bash and reading the helper cost more than most of a call. A Python
reader calls GitHub through run() in place of running gh itself:

    run(ARGS, exe=None, **kw)  `gh ARGS` through the helper, as subprocess.run would run it
                               (output captured as text unless the caller says otherwise); exe is
                               the gh to run when it is not the one on PATH. It takes env, cwd,
                               timeout, text, encoding, errors, universal_newlines, input, and stdin
                               of None, DEVNULL or PIPE. Raises
                               Stopped when the run is stopped: the call was not made, GitHub
                               refused it for the rate limit (it was made), or a paged
                               listing stopped between pages (without --slurp its pages so far
                               are on e.stdout; with --slurp e.stdout is empty, since its pages
                               are printed only once the listing is whole);
                               subprocess.TimeoutExpired once timeout seconds have passed, the
                               call's whole process group killed.
    stop_exit(WHAT)            the reader's last word, the shell's sentence, and exit 75.
    floor(LIMIT)               the floor for a bucket of LIMIT.
    failed()                   the shell's gha_failed: why the last call gave up on server errors
                               or a secondary rate limit, in short, or None.
    checkpoint_open(NAME, KEY) the shell's checkpoint, opened for this process and every call it
                               makes: returns (the first run's start when it resumed or None, how
                               many answers it can read back), or (None, 0) with no checkpoint.
                               Raises CheckpointHeld when another run still going has it open:
                               nothing should be asked then.
    checkpoint_value(NAME, DEFAULT), checkpoint_close(), replays()   as the shell's.

Any of them raises HelperFailed, an OSError, when the helper has ended, or has not taken up a call
or reported a call's end within GH_ALLOWANCE_HELPER_LIMIT seconds (30 by default). What that call
asked of GitHub is then unknown; the helper is not started again in this process, so every later
call raises it too.

Retries of server errors and secondary rate limits and, with GH_ALLOWANCE_WAIT=1 in the environment, the wait for GitHub's
reset are the shell's, so every call through run() has them.

The run is GHA_RUN, set here to this process and a random part when nothing set it (the system
hands a process id out again), and passed to every call, so a stop found by one call holds for the
rest of the process and for any shell reader it starts.
"""

import atexit
import io
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

HELPER = Path(__file__).resolve().with_name("gh-allowance.sh")
SERVE = Path(__file__).resolve().with_name("gh-allowance-serve.sh")
STOP_EXIT = 75
MARK = "STOPPED FOR THE GITHUB ALLOWANCE:"
HELPER_LIMIT = 30.0

os.environ.setdefault("GHA_RUN", "py%d.%s" % (os.getpid(), os.urandom(4).hex()))


class Stopped(Exception):
    """The run is under the floor. said is the helper's sentence; stdout what a paged call printed."""

    def __init__(self, said, stdout=""):
        super().__init__(said)
        self.said = said
        self.stdout = stdout


class CheckpointHeld(Exception):
    """Another run still going has this checkpoint open; the message is the helper's, naming it."""


class HelperFailed(OSError):
    """The shell helper this process sends its calls to has ended or stopped answering."""


def _said(stderr):
    # The shell's line is MARK, its sentence, then its own closing words ("This call was not made."):
    # the sentence holds no ". ", so it ends at the first one.
    for line in stderr.splitlines():
        if line.startswith(MARK):
            return line[len(MARK):].strip().split(". ", 1)[0].rstrip(".")
    return None


def _limit():
    try:
        v = float(os.environ.get("GH_ALLOWANCE_HELPER_LIMIT") or HELPER_LIMIT)
    except ValueError:
        return HELPER_LIMIT
    return v if v > 0 else HELPER_LIMIT


def _b(s):
    return os.fsencode(os.fspath(s))


def _kill(pid):
    try:
        os.killpg(pid, signal.SIGKILL)
    except OSError:
        pass


class _Helper:
    """One gh-allowance-serve.sh, and the thread reading its answers."""

    def __init__(self):
        self.owner = os.getpid()
        self.dir = tempfile.mkdtemp(prefix="gh-allowance.")
        # The environment the helper starts with; each call sends only how its own differs.
        self.base = {_b(k): _b(v) for k, v in os.environ.items()}
        self.cond = threading.Condition()
        self.seen = {}
        self.going = set()
        self.dead = None
        self.said = ""
        self.ended = threading.Event()
        self.next = 0
        self.wlock = threading.Lock()
        # Set under wlock when this process's exit closes the helper's requests: the descriptor's
        # number is then free for the system to hand to another file, so nothing more is sent.
        self.closed = False
        # Held by whoever reaps the helper and whoever signals its group, so no signal can come
        # between a look that finds it unreaped and its reaping.
        self.reap_lock = threading.RLock()
        # Requests go on the helper's standard input and answers come on its standard output; this
        # process's own standard input goes as its standard error, which the helper moves to where
        # a call that inherits it finds it (gh-allowance-serve.sh).
        try:
            mine = os.dup(0)
        except OSError:
            mine = subprocess.DEVNULL
        try:
            # A session of its own, so no call it runs has a terminal, as before.
            self.proc = subprocess.Popen(["bash", str(SERVE), self.dir], stdin=subprocess.PIPE,
                                         stdout=subprocess.PIPE, stderr=mine, start_new_session=True)
        except BaseException:
            self._remove()
            raise
        finally:
            if mine != subprocess.DEVNULL:
                os.close(mine)
        self.w = self.proc.stdin.fileno()
        threading.Thread(target=self._listen, name="gh-allowance helper", daemon=True).start()

    def _remove(self):
        # A helper that ended whole has removed the folder already.
        try:
            names = os.listdir(self.dir)
        except OSError:
            return
        for name in names:
            try:
                os.unlink(os.path.join(self.dir, name))
            except OSError:
                pass
        try:
            os.rmdir(self.dir)
        except OSError:
            pass

    def _listen(self):
        for line in self.proc.stdout:
            parts = line.rstrip(b"\n").decode("ascii", "replace").split(" ", 2)
            if len(parts) < 2:
                continue
            with self.cond:
                self.seen.setdefault(parts[0], {})[parts[1]] = parts[2] if len(parts) > 2 else ""
                self.cond.notify_all()
        # The answers' pipe ends only with the helper: no call holds it once it has begun.
        self._end("ended with exit %s" % self._reap_helper())

    def _end(self, why, limit=None):
        """Gives up on the helper for good, and ends every call still going, whose answers are now
        unknown. LIMIT bounds each wait in it (the helper's own limit when None)."""
        limit = _limit() if limit is None else limit
        with self.cond:
            first = self.dead is None
            if first:
                self.dead = why
            going = list(self.going)
            self.cond.notify_all()
        if not first:
            # Whoever came first is ending it: this returns once that is done.
            self.ended.wait(limit)
            return
        # Every later call and this process's exit wait on ended, so it is set whatever fails here.
        try:
            self._kill_helper()
            for pid in going:
                _kill(pid)
            # The helper removes its folder when it ends whole, but for helper.said, which says why
            # it stopped; ended here, it cannot, and helper.log holds what its shell said.
            try:
                self.proc.wait(limit)
            except subprocess.TimeoutExpired:
                pass
            said = []
            for name in ("helper.said", "helper.log"):
                try:
                    with open(os.path.join(self.dir, name), "rb") as fh:
                        said.append(fh.read().decode("utf-8", "replace").strip())
                except OSError:
                    pass
            self.said = " ".join(s for s in said if s)
            self._remove()
        finally:
            self.ended.set()

    def _kill_helper(self):
        # Once reaped, its process group id is free for the system to hand out again.
        with self.reap_lock:
            if self.proc.returncode is None:
                _kill(self.proc.pid)

    def _reap_helper(self):
        """Waits for the helper to exit, then reaps it under reap_lock: its exit status."""
        try:
            # Waits without reaping, so the wait itself holds no lock a kill needs.
            os.waitid(os.P_PID, self.proc.pid, os.WEXITED | os.WNOWAIT)
        except ChildProcessError:
            pass   # an ending's own wait reaped it first
        except (OSError, AttributeError):
            # No wait that leaves it unreaped here: reaped as before, never holding the lock while
            # it waits, or a kill of a helper that will not end would wait with it.
            return self.proc.wait()
        with self.reap_lock:
            return self.proc.wait()

    def _failed(self, why=None):
        self._end(why or self.dead or "stopped answering")
        return HelperFailed("the GitHub allowance helper (%s) %s, so what this call asked of GitHub "
                            "is unknown, and nothing more is asked through it in this process.%s"
                            % (SERVE, self.dead, (" It said: %s" % self.said[-600:]) if self.said else ""))

    def _send(self, fields):
        data = b"".join(f + b"\0" for f in fields)
        with self.wlock:
            if self.closed:
                raise self._failed("was sent no more requests, since this process is exiting")
            try:
                _write(self.w, data)
            except OSError as e:
                raise self._failed("could not be sent a request (%s)" % e)

    def _wait(self, key, words, until):
        """The answers from KEY once one of WORDS is among them, or None when the helper has ended
        or the monotonic time UNTIL came first."""
        with self.cond:
            while True:
                got = self.seen.get(key, {})
                if any(w in got for w in words):
                    return dict(got)
                if self.dead is not None:
                    return None
                left = until - time.monotonic()
                if left <= 0:
                    return None
                self.cond.wait(left)

    def call(self, words, env, cwd, inmode, data, timeout):
        """Runs gha_checkpoint_command WORDS in the helper: (returncode, stdout bytes, stderr bytes)."""
        limit = _limit()
        rid, pipe, made, fds, pid, reaped, feeder = None, None, [], {}, None, False, None
        try:
            try:
                # Checked and made under the lock that marks the helper ended, and an ending lists
                # the folder only after marking it: so it lists either before this call, which then
                # sees the helper ended and makes nothing, or after these pipes are there, and
                # removes them with the folder.
                with self.cond:
                    if self.dead is None:
                        self.next += 1
                        rid = str(self.next)
                        pipe = os.path.join(self.dir, rid)
                        made.append(pipe + ".rc")
                        for end in ("out", "err") + (("in",) if inmode == "fifo" else ()):
                            os.mkfifo(pipe + "." + end, 0o600)
                            made.append(pipe + "." + end)
                if rid is not None:
                    # Opened before the request, without waiting for a writer, so the call's own
                    # open of each never waits on this process.
                    for end in ("out", "err"):
                        fds[end] = os.open(pipe + "." + end, os.O_RDONLY | os.O_NONBLOCK)
            except OSError:
                # The folder goes when the helper ends, which may be under way as this call starts.
                if self.dead is not None or not os.path.isdir(self.dir):
                    raise self._failed(None if self.dead else "removed the folder its calls use") from None
                raise
            if rid is None:
                raise self._failed()
            if inmode == "fifo":
                feeder = threading.Thread(target=_feed, args=(pipe + ".in", data), daemon=True)
                feeder.start()
            env = {_b(k): _b(v) for k, v in env.items()}
            unset = [k for k in self.base if k not in env]
            changed = [k + b"=" + v for k, v in env.items() if self.base.get(k) != v]
            fields = [b"call", rid.encode(), inmode.encode(), _b(cwd) if cwd else b""]
            for group in (unset, changed, [_b(w) for w in words]):
                fields += [str(len(group)).encode()] + group
            start = time.monotonic()
            deadline = None if timeout is None else start + timeout
            self._send(fields)
            got = self._wait(rid, ("pid",), start + limit)
            if got is None:
                raise self._failed(None if self.dead else "did not start a call within %g seconds" % limit)
            pid = int(got["pid"])
            with self.cond:
                self.going.add(pid)
            got = self._wait(rid, ("go", "cwd"), start + limit)
            if got is None:
                raise self._failed(None if self.dead else "did not take up a call within %g seconds" % limit)
            if "go" not in got:
                raise PermissionError(13, "Permission denied", cwd)
            out, err, timed_out = _drain(fds, deadline, pid, limit)
            if timed_out:
                self._reap(pid, limit)
                reaped = True
                raise subprocess.TimeoutExpired(["bash", str(HELPER)] + list(words), timeout)
            rc = _read_rc(pipe + ".rc")
            if rc is not None and self.dead is None:
                self._reap(pid, limit)
                reaped = True
            elif rc is None:
                # No rc: the call was killed, and wait's status is 128 and the signal.
                status = self._reap(pid, limit)
                reaped = True
                rc = -(status - 128) if status > 128 else status
            return rc, out, err
        finally:
            if pid is not None:
                if not reaped:
                    _kill(pid)
                    if self.dead is None:
                        try:
                            self._send([b"reap", str(pid).encode()])
                        except HelperFailed:
                            pass
                with self.cond:
                    self.going.discard(pid)
                    self.seen.pop("p%d" % pid, None)
            for fd in fds.values():
                os.close(fd)
            if feeder is not None:
                _unblock(pipe + ".in")
                feeder.join(1)
            for path in made:
                try:
                    os.unlink(path)
                except OSError:
                    pass
            with self.cond:
                self.seen.pop(rid, None)

    def _reap(self, pid, limit):
        self._send([b"reap", str(pid).encode()])
        got = self._wait("p%d" % pid, ("reaped",), time.monotonic() + limit)
        if got is None:
            raise self._failed(None if self.dead else "did not report a call's end within %g seconds" % limit)
        return int(got["reaped"])


def _read_rc(path):
    try:
        with open(path, "rb") as fh:
            return int(fh.read().strip())
    except (OSError, ValueError):
        return None


def _write(fd, data):
    view = memoryview(data)
    while view:
        view = view[os.write(fd, view):]


def _feed(path, data):
    try:
        fd = os.open(path, os.O_WRONLY)
    except OSError:
        return
    try:
        _write(fd, data)
    except OSError:
        pass
    finally:
        os.close(fd)


def _unblock(path):
    # A feeder still waiting for the call to open its input is let go by a reader of our own.
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    except OSError:
        return
    os.close(fd)


def _read_all(fd, chunks):
    while True:
        try:
            data = os.read(fd, 65536)
        except InterruptedError:
            continue
        except OSError:
            return
        if not data:
            return
        chunks.append(data)


def _drain(fds, deadline, pid, limit):
    """Reads both pipes to their end: (stdout, stderr, whether DEADLINE came first and the call was
    killed). Each is read with blocking reads on a thread of its own, since on macOS neither poll
    nor select reports the end of a fifo opened without waiting for its writer."""
    for fd in fds.values():
        os.set_blocking(fd, True)
    chunks = {name: [] for name in fds}
    readers = [threading.Thread(target=_read_all, args=(fds[name], chunks[name]), daemon=True) for name in fds]
    for t in readers:
        t.start()
    timed_out = False
    for t in readers:
        t.join(None if deadline is None else max(0.0, deadline - time.monotonic()))
        if t.is_alive():
            timed_out = True
            _kill(pid)
            break
    if timed_out:
        # The call's group is gone and with it the pipes' other ends, so the reads end at once
        # unless something it started has left the group.
        for t in readers:
            t.join(limit)
    return b"".join(chunks["out"]), b"".join(chunks["err"]), timed_out


_state = {"helper": None}
_start = threading.Lock()


def _forget_after_fork():
    # A forked child has none of the parent's threads, so it starts a helper of its own.
    global _start
    _start = threading.Lock()
    _state["helper"] = None


if hasattr(os, "register_at_fork"):
    os.register_at_fork(after_in_child=_forget_after_fork)


@atexit.register
def _settle():
    # The helper's folder goes before this process does, waiting at most the helper's own limit in
    # all. A helper still going is sent the end of its requests, so it kills any call still going
    # and removes its folder, and the thread reading it sees it end; one that ended on its own is
    # cleaned up by that thread, which exit would cut short. Past the limit it is killed and its
    # folder removed here.
    h = _state["helper"]
    if h is None or h.owner != os.getpid():
        return
    until = time.monotonic() + _limit()
    if h.dead is None and h.wlock.acquire(timeout=_limit()):
        try:
            h.closed = True
            h.proc.stdin.close()
        except OSError:
            pass
        finally:
            h.wlock.release()
    if h.ended.wait(max(0.0, until - time.monotonic())):
        return
    # Ended here without waiting any longer, so its ending is marked done as every ending's is; an
    # ending already under way elsewhere is cut short by exit, so the folder is removed here too.
    h._end("did not end within %g seconds of this process exiting" % _limit(), 0)
    h._remove()


def _helper():
    with _start:
        h = _state["helper"]
        if h is None or h.owner != os.getpid():
            h = _state["helper"] = _Helper()
        return h


def _ask(words, env=None, cwd=None, inmode="inherit", data=b"", timeout=None):
    if cwd is not None:
        cwd = os.path.abspath(os.fspath(cwd))
        if not os.path.isdir(cwd):
            os.stat(cwd)   # raises as subprocess would for a folder that is not there
            raise NotADirectoryError(20, "Not a directory", cwd)
    else:
        # The folder this process is in now, which may not be the one it started the helper in.
        try:
            cwd = os.getcwd()
        except OSError:
            cwd = None
    return _helper().call(words, dict(os.environ) if env is None else env, cwd, inmode, data, timeout)


def _codec(encoding, errors):
    # The codec subprocess would read a captured stream with in text mode.
    if hasattr(io, "text_encoding"):
        encoding = io.text_encoding(encoding)
    w = io.TextIOWrapper(io.BytesIO(), encoding=encoding, errors=errors)
    return w.encoding, w.errors


def _text(data, encoding, errors):
    return data.decode(encoding, errors).replace("\r\n", "\n").replace("\r", "\n")


def run(args, exe=None, **kw):
    env = dict(kw.pop("env", None) or os.environ)
    env.setdefault("GHA_RUN", os.environ["GHA_RUN"])
    if exe:
        env["GH_ALLOWANCE_GH"] = exe
    timeout = kw.pop("timeout", None)
    text = kw.pop("text", True)
    kw.pop("capture_output", None)
    encoding = kw.pop("encoding", None)
    errors = kw.pop("errors", None)
    universal = kw.pop("universal_newlines", None)
    text = bool(encoding or errors or text or universal)
    cwd = kw.pop("cwd", None)
    given = kw.pop("input", None)
    stdin = kw.pop("stdin", None)
    if kw:
        raise TypeError("gh_allowance.run() does not pass on %s" % ", ".join(sorted(kw)))
    if given is not None or stdin == subprocess.PIPE:
        inmode = "fifo"
    elif stdin is None:
        inmode = "inherit"
    elif stdin == subprocess.DEVNULL:
        inmode = "null"
    else:
        raise ValueError("gh_allowance.run() gives gh no standard input but this process's own, "
                         "subprocess.DEVNULL, subprocess.PIPE or input=")
    enc = errs = None
    if text:
        enc, errs = _codec(encoding, errors)
    data = b""
    if given is not None:
        data = given.encode(enc, errs) if text else bytes(given)
    rc, out, err = _ask(["call"] + list(args), env=env, cwd=cwd, inmode=inmode, data=data, timeout=timeout)
    if text:
        out, err = _text(out, enc, errs), _text(err, enc, errs)
    result = subprocess.CompletedProcess(["bash", str(HELPER), "call"] + list(args), rc, out, err)
    if rc == STOP_EXIT:
        err_text = err if isinstance(err, str) else err.decode("utf-8", "replace")
        said = _said(err_text)
        if said is not None:
            raise Stopped(said, out)
    return result


def floor(limit=5000):
    _, out, _ = _ask(["floor", str(limit)])
    return int(out.decode("utf-8", "replace").strip())


def stop_exit(what):
    _, out, err = _ask(["stop-exit", what], env=_owned_env())
    # Straight to the descriptors, as the helper wrote when it ran as a command of its own.
    _write(1, out)
    _write(2, err)
    sys.exit(STOP_EXIT)


def _owned_env():
    # The checkpoint's lock holds this process's pid, not that of the helper serving one step.
    return dict(os.environ, GHA_CKPT_OWNER=str(os.getpid()))


class _Step:
    def __init__(self, rc, out, err):
        self.returncode = rc
        self.stdout = out.decode("utf-8", "replace")
        self.stderr = err.decode("utf-8", "replace")


def _helper_step(*args):
    return _Step(*_ask(list(args), env=_owned_env()))


def failed():
    out = _helper_step("failed")
    return out.stdout.strip() or None if out.returncode == 0 else None


def checkpoint_open(name, key):
    out = _helper_step("checkpoint-open", name, key)
    if out.stderr:
        sys.stderr.write(out.stderr)
    if out.returncode != 0:
        os.environ.pop("GHA_CHECKPOINT", None)
        if out.returncode == 2:
            raise CheckpointHeld(out.stderr.strip())
        return None, 0
    folder, resumed, kept = (out.stdout.rstrip("\n").split("\t") + ["", "", "0"])[:3]
    os.environ["GHA_CHECKPOINT"] = folder
    return (resumed or None), int(kept or 0)


def checkpoint_value(name, default):
    return _helper_step("checkpoint-value", name, str(default)).stdout.rstrip("\n")


def checkpoint_close():
    _helper_step("checkpoint-close")
    os.environ.pop("GHA_CHECKPOINT", None)


def replays():
    return int(_helper_step("replays").stdout.strip() or 0)
