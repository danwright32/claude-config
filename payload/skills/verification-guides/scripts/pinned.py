"""A verification run's own copy of this skill's scripts (claude-config#5419).

`run_session.py start` copies the skill, its tests left out, into the run's own folder
(kept/<receipt id>/skill/ under VERIFICATION_HOME) before it starts anything of the project, and
starts the run's supervisor from that copy. A start with `--scripts-of <head receipt id>`, the base
run of a comparison, is itself run by the head run's copy, and its own place is a link to that copy
(share): the two runs of one comparison run one version and keep one copy (claude-config#5468).
Every later command that names the run hands itself to
the copy before it imports anything else beside it: `run_session.py` drive, stop, status,
screenshots and compare, `screenshots.py shoot`, and `verification.py` record render and receipt show. So a
config pull that installs new scripts while a run is going does not reach those steps, whichever
path a session types; run-folders.md names what it can still reach. A run that keeps no copy, one started
by a harness from before this file, is gone by with whatever is installed, as before.

What callers can rely on: the copy's place is a contract between the version installed now and
every version that started a run still going, so it never moves. This file imports nothing beside
it, since it runs before the rest are loaded, so a later install of them that cannot even be
imported still stops nothing a run already going does.
"""

import errno
import json
import os
import re
import shutil
import signal
import subprocess
import sys

RECEIPT_ID_RE = re.compile(r"^\d{8}T\d{6}Z-[0-9a-f]{7}-[0-9a-f]{6}\Z")
KEPT, COPY = "kept", "skill"

# Standard input that hand_off read whole and did not hand on, kept as bytes for stdin_bytes.
_read_back = None


def stdin_bytes():
    """Standard input as bytes, read whole: what hand_off already read, where it read it, so the
    script that goes on reads the same draft it would have read with no hand off."""
    global _read_back
    if _read_back is not None:
        data, _read_back = _read_back, None
        return data
    return sys.stdin.buffer.read()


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
    regular files are copied. Raises OSError for `start` to abandon the run.

    The copy is made in a folder beside `dest` and renamed into place once whole, so `dest` is the
    whole copy or is not there: a run's copy found without a script it should hold is refused
    (own_copy), never run in part. The copy is made with plain reads and writes, not shutil, so a
    test that fails the copy of a guide fails that copy alone."""
    source = source or skill_root()
    if os.path.lexists(dest):
        raise FileExistsError(errno.EEXIST, "the run already keeps a copy of its scripts", dest)
    part = dest + ".partial"
    os.mkdir(part, 0o700)
    try:
        for folder, dirs, files in os.walk(source):
            dirs[:] = sorted(d for d in dirs if not left_out(d) and not os.path.islink(os.path.join(folder, d)))
            rel = os.path.relpath(folder, source)
            into = part if rel == "." else os.path.join(part, rel)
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
        os.rename(part, dest)
    except BaseException:
        shutil.rmtree(part, ignore_errors=True)
        raise
    return os.path.join(dest, "scripts")


def share(dest, copy):
    """Make `dest`, which must not exist yet, the place of a run that runs by the copy at `copy`,
    and return its scripts folder. It is one link, made in one step, so `dest` is whole or not
    there, and it names `copy` from beside `dest`, so the two still meet if VERIFICATION_HOME moves.
    A link whose copy is gone is refused by own_copy like any copy without its script."""
    if os.path.lexists(dest):
        raise FileExistsError(errno.EEXIST, "the run already keeps a copy of its scripts", dest)
    os.symlink(os.path.relpath(copy, os.path.dirname(dest)), dest)
    return os.path.join(dest, "scripts")


def option_value(words, name):
    """The value the words after a command give the option `name`, or None. A `--` ends the words
    read."""
    words = iter(words)
    for word in words:
        if word == "--":
            return None
        if word == name:
            return next(words, None)
        if word.startswith(name + "="):
            return word[len(name) + 1:]
    return None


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


def hand_off(entry, argv, commands, render=False, options=None):
    """Run the command `argv` of the script `entry` by the copy of that script the run it names
    keeps, when `argv` starts with one of `commands` (each a tuple of the words before the receipt
    id), or with a command `options` maps to the option whose value names the run, and that copy is
    not `entry` itself. Returns without doing anything otherwise: a command
    that names no run, a run that keeps no copy, and the copy itself, which then goes on as it is.

    With `render`, `record render` is handed off too. Its run is named by the draft on standard
    input, which is read whole to find it, then handed on to the copy, or kept for `entry` to read
    through stdin_bytes when nothing is handed off."""
    global _read_back
    argv = list(argv)
    named = [c for c in commands if tuple(argv[:len(c)]) == tuple(c)]
    if render and argv[:2] == ["record", "render"]:
        data = sys.stdin.buffer.read()
        receipt_id = draft_run(data)
    elif named:
        data, receipt_id = None, run_named(argv[len(named[0]):])
    elif argv[:1] and argv[0] in (options or {}):
        data, receipt_id = None, option_value(argv[1:], options[argv[0]])
    else:
        return
    copy = own_copy(entry, receipt_id)
    if copy is None:
        _read_back = data
        return
    if data is None:
        os.execv(sys.executable, [sys.executable, copy] + argv)
    else:
        sys.stdout.flush()
        code = subprocess.run([sys.executable, copy] + argv, input=data).returncode
        if code < 0:  # the copy was killed: end by the same signal, so the caller sees the kill
            try:
                signal.signal(-code, signal.SIG_DFL)
            except (OSError, ValueError):
                pass
            os.kill(os.getpid(), -code)
            code = 128 - code
        sys.exit(code)


def own_copy(entry, receipt_id):
    """The path of the run's copy of the script `entry`, or None where the run keeps no copy or
    `entry` is that copy. A copy without `entry` in it is refused by name, exit 8, and nothing is
    run: a run is run by the scripts it started with or not at all."""
    if not isinstance(receipt_id, str) or not RECEIPT_ID_RE.match(receipt_id):
        return None
    folder = copy_folder(receipt_id)
    copy = os.path.join(folder, "scripts", os.path.basename(entry))
    try:
        if os.path.samefile(copy, entry):
            return None
    except FileNotFoundError:
        if not os.path.lexists(folder):
            return None
        print("verification: run-copy-incomplete: run %s keeps its own copy of the scripts at %s, but %s is not"
              " in it, so nothing was run for it: a run is run only by the scripts it started with. Start a"
              " new run" % (receipt_id, folder, os.path.join("scripts", os.path.basename(entry))), file=sys.stderr)
        sys.exit(8)
    return copy
