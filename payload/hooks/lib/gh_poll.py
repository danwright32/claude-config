"""Python's way onto the one polling policy for asking GitHub the same question until the answer
changes, gh-poll.sh beside this file (#1482): the wait that grows while nothing changes, the pause on
a rate limit answer, and the session's looks a minute shared with every other loop in the session.

The counterpart of mod-kit's hooks/ghpoll.ts, in the same shape. Python cannot source a shell
library, so it runs the library as a command and reads its one line; the rules stay in the library
alone, and nothing here holds a number of the policy's. hooks/test-gh-poll.sh holds these readers
to the real library.

Nothing here sleeps or reads a clock: the caller passes the time and waits through its own sleep.
Every reader raises PollError on an answer it cannot read or a library that cannot run, never
reading it as a yes or a no; what a failure means is the caller's to say.

The session whose budget a look spends is CLAUDE_CODE_SESSION_ID from the environment, which every
Bash call of a session carries, unless `session` names another.
"""
import os
import subprocess
from typing import NamedTuple, Optional

LIB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gh-poll.sh")


class PollError(Exception):
    """The polling policy could not be asked, or answered something this cannot read."""


class Wait(NamedTuple):
    """Do not look yet: why is pause (a rate limit is in force) or cap (the session's minute is full)."""
    why: str
    seconds: int
    said: str


class Paused(NamedTuple):
    """A rate limit answer paused the session's looks for this long."""
    seconds: int
    said: str


def _ask(args, lib=LIB, session=None, timeout=30.0):
    env = dict(os.environ)
    if session:
        env["CLAUDE_CODE_SESSION_ID"] = session
    try:
        proc = subprocess.run(["bash", lib] + [str(a) for a in args], capture_output=True, text=True,
                              stdin=subprocess.DEVNULL, env=env, timeout=timeout, errors="replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise PollError(f"gh-poll.sh could not be run ({e})")
    if proc.returncode != 0:
        raise PollError(proc.stderr.strip() or f"gh-poll.sh exited {proc.returncode}")
    return proc.stdout[:-1] if proc.stdout.endswith("\n") else proc.stdout


def _whole(text):
    return text.isdigit()


def take(now, lib=LIB, session=None) -> Optional[Wait]:
    """Take one look for the session at `now` (epoch seconds): None when it may be made, else a Wait."""
    out = _ask(["take", int(now)], lib, session)
    if out == "ok":
        return None
    parts = out.split("\t")
    if len(parts) >= 3 and parts[0] == "wait" and parts[1] in ("pause", "cap") and _whole(parts[2]):
        return Wait(parts[1], int(parts[2]), "\t".join(parts[3:]))
    raise PollError(f'gh-poll.sh answered a look with "{out}"')


def failed(now, text, lib=LIB, session=None) -> Optional[Paused]:
    """Hand over a failed read's error text: a rate limit answer pauses the session's looks."""
    out = _ask(["failed", int(now), text], lib, session)
    if out == "other":
        return None
    parts = out.split("\t")
    if len(parts) >= 2 and parts[0] == "paused" and _whole(parts[1]):
        return Paused(int(parts[1]), "\t".join(parts[2:]))
    raise PollError(f'gh-poll.sh answered a failed read with "{out}"')


def answered(lib=LIB, session=None) -> None:
    """A read was answered: the next rate limit pause starts again at its first wait."""
    out = _ask(["answered"], lib, session)
    if out != "ok":
        raise PollError(f'gh-poll.sh answered an answered read with "{out}"')


def next_wait(wait, changed, base=None, ceiling=None, lib=LIB, session=None) -> int:
    """The next wait in seconds: grown from `wait` when the look saw no change, the base when it did,
    between the caller's own base and ceiling when it names them, else the policy's."""
    args = ["next", int(wait), "1" if changed else "0"]
    if (base is None) != (ceiling is None):
        raise PollError("next_wait takes a base and a ceiling together, or neither")
    if base is not None:
        args += [int(base), int(ceiling)]
    out = _ask(args, lib, session)
    if not _whole(out):
        raise PollError(f'gh-poll.sh answered the next wait with "{out}"')
    return int(out)
