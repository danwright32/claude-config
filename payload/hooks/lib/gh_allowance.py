"""gh_allowance.py: the Python twin of gh-allowance.sh, the floor of GitHub allowance every bulk
reader stops at so merges and status checks keep room (claude-config#4841).

It runs the shell helper for every call, so the reading, the floor, the stop and its wording are
the shell's one rule and never a copy of it (L370). A Python reader calls GitHub through run() in
place of running gh itself:

    run(ARGS, exe=None, **kw)  `gh ARGS` through the helper, as subprocess.run would run it
                               (output captured as text unless the caller says otherwise); exe is
                               the gh to run when it is not the one on PATH. Raises
                               Stopped when the run is stopped: the call was not made, or a paged
                               listing stopped between pages (without --slurp its pages so far
                               are on e.stdout; with --slurp e.stdout is empty, since its pages
                               are printed only once the listing is whole).
    stop_exit(WHAT)            the reader's last word, the shell's sentence, and exit 75.
    floor(LIMIT)               the floor for a bucket of LIMIT.

The run is GHA_RUN, set here to this process and a random part when nothing set it (the system
hands a process id out again), and passed to every call, so a stop found by one call holds for the
rest of the process and for any shell reader it starts.
"""

import os
import signal
import subprocess
import sys
from pathlib import Path

HELPER = Path(__file__).resolve().with_name("gh-allowance.sh")
STOP_EXIT = 75
MARK = "STOPPED FOR THE GITHUB ALLOWANCE:"

os.environ.setdefault("GHA_RUN", "py%d.%s" % (os.getpid(), os.urandom(4).hex()))


class Stopped(Exception):
    """The run is under the floor. said is the helper's sentence; stdout what a paged call printed."""

    def __init__(self, said, stdout=""):
        super().__init__(said)
        self.said = said
        self.stdout = stdout


def _said(stderr):
    # The shell's line is MARK, its sentence, then its own closing words ("This call was not made."):
    # the sentence holds no ". ", so it ends at the first one.
    for line in stderr.splitlines():
        if line.startswith(MARK):
            return line[len(MARK):].strip().split(". ", 1)[0].rstrip(".")
    return None


def run(args, exe=None, **kw):
    env = dict(kw.pop("env", None) or os.environ)
    env.setdefault("GHA_RUN", os.environ["GHA_RUN"])
    if exe:
        env["GH_ALLOWANCE_GH"] = exe
    timeout = kw.pop("timeout", None)
    text = kw.pop("text", True)
    kw.pop("capture_output", None)
    given = kw.pop("input", None)
    stdin = subprocess.PIPE if given is not None else kw.pop("stdin", None)
    # Its own process group, so a timeout ends gh as well as the shell running it.
    proc = subprocess.Popen(["bash", str(HELPER), "call"] + list(args), env=env, text=text, stdin=stdin,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True, **kw)
    try:
        out, err = proc.communicate(given, timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.communicate()
        raise
    result = subprocess.CompletedProcess(proc.args, proc.returncode, out, err)
    if proc.returncode == STOP_EXIT:
        err_text = err if isinstance(err, str) else err.decode("utf-8", "replace")
        said = _said(err_text)
        if said is not None:
            raise Stopped(said, out)
    return result


def floor(limit=5000):
    out = subprocess.run(["bash", str(HELPER), "floor", str(limit)], capture_output=True, text=True, errors="replace")
    return int(out.stdout.strip())


def stop_exit(what):
    subprocess.run(["bash", str(HELPER), "stop-exit", what])
    sys.exit(STOP_EXIT)
