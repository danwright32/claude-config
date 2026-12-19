"""A verification run's own copy of this skill's scripts (claude-config#5419).

`run_session.py start` copies the skill, its tests left out, into the run's own folder
(kept/<receipt id>/skill/ under VERIFICATION_HOME) before it starts anything of the project, and
starts the run's supervisor from that copy. Every later command that names the run hands itself to
the copy before it imports anything else beside it: `run_session.py` drive, stop, status and
screenshots, `screenshots.py shoot`, and `verification.py` record render and receipt show. So a
config pull that installs new scripts while a run is going changes nothing for that run, whichever
path a session types. A run that keeps no copy, one started by a harness from before this file, is
gone by with whatever is installed, as before.

What callers can rely on: the copy's place is a contract between the version installed now and
every version that started a run still going, so it never moves. This file imports nothing beside
it, since it runs before the rest are loaded, so a later install of them that cannot even be
imported still stops nothing a run already going does.
"""

import io
import json
import os
import re
import subprocess
import sys

RECEIPT_ID_RE = re.compile(r"^\d{8}T\d{6}Z-[0-9a-f]{7}-[0-9a-f]{6}\Z")
KEPT, COPY = "kept", "skill"


def home():
    return os.environ.get("VERIFICATION_HOME") or os.path.expanduser("~/.claude-verification")


def copy_folder(receipt_id, at=None):
    """Where the run `receipt_id` keeps its copy of the skill."""
    return os.path.join(at or home(), KEPT, receipt_id, COPY)


def skill_root():
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def left_out(name):
    """Whether a file or folder of the skill stays out of a run's copy: tests, caches and dotfiles,
    which no step of a run runs."""
    return name.startswith(("test", ".")) or name == "__pycache__"


def keep(dest, source=None):
    """Copy the skill at `source` (this file's own) to `dest`, which must not exist yet, and return
    the copy's scripts folder. Each file is made anew and never written through a symlink, and only
    regular files are copied. Raises OSError, the copy then partial, for `start` to abandon the run.

    The copy is made with plain reads and writes, not shutil, so a test that fails the copy of a
    guide fails that copy alone."""
    source = source or skill_root()
    os.mkdir(dest, 0o700)
    for folder, dirs, files in os.walk(source):
        dirs[:] = sorted(d for d in dirs if not left_out(d) and not os.path.islink(os.path.join(folder, d)))
        rel = os.path.relpath(folder, source)
        into = dest if rel == "." else os.path.join(dest, rel)
        if rel != ".":
            os.mkdir(into, 0o700)
        for name in sorted(files):
            path = os.path.join(folder, name)
            if left_out(name) or os.path.islink(path) or not os.path.isfile(path):
                continue
            with open(path, "rb") as f:
                data = f.read()
            fd = os.open(os.path.join(into, name), os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o400)
            with os.fdopen(fd, "wb") as out:
                out.write(data)
    return os.path.join(dest, "scripts")


def run_named(words):
    """The receipt id the words after a command name as their first positional word, or None.
    Every option of the commands that hand off takes a value, and a `--` ends the words read: what
    follows it is the drive helper's."""
    words = iter(words)
    for word in words:
        if word == "--":
            return None
        if word.startswith("-"):
            if "=" not in word:
                next(words, None)
            continue
        return word
    return None


def draft_run(data):
    """The receipt id a draft on standard input names, or None."""
    try:
        draft = json.loads(data.decode("utf-8", "strict"))
    except ValueError:
        return None
    return draft.get("receipt_id") if isinstance(draft, dict) else None


def hand_off(entry, argv, commands, render=False):
    """Run the command `argv` of the script `entry` by the copy of that script the run it names
    keeps, when `argv` starts with one of `commands` (each a tuple of the words before the receipt
    id) and that copy is not `entry` itself. Returns without doing anything otherwise: a command
    that names no run, a run that keeps no copy, and the copy itself, which then goes on as it is.

    With `render`, `record render` is handed off too. Its run is named by the draft on standard
    input, which is read whole to find it, then handed on to the copy, or put back for `entry` to
    read when nothing is handed off."""
    argv = list(argv)
    named = [c for c in commands if tuple(argv[:len(c)]) == tuple(c)]
    if render and argv[:2] == ["record", "render"]:
        data = sys.stdin.buffer.read()
        receipt_id = draft_run(data)
    elif named:
        data, receipt_id = None, run_named(argv[len(named[0]):])
    else:
        return
    copy = own_copy(entry, receipt_id)
    if copy is None:
        if data is not None:
            sys.stdin = io.TextIOWrapper(io.BytesIO(data), encoding="utf-8", errors="strict")
        return
    if data is None:
        os.execv(sys.executable, [sys.executable, copy] + argv)
    else:
        sys.stdout.flush()
        sys.exit(subprocess.run([sys.executable, copy] + argv, input=data).returncode)


def own_copy(entry, receipt_id):
    """The path of the run's copy of the script `entry`, or None where there is none to hand to."""
    if not isinstance(receipt_id, str) or not RECEIPT_ID_RE.match(receipt_id):
        return None
    copy = os.path.join(copy_folder(receipt_id), "scripts", os.path.basename(entry))
    try:
        if os.path.samefile(copy, entry):
            return None
    except FileNotFoundError:
        return None
    return copy
