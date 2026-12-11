#!/usr/bin/env python3
"""The record of one reading of a command's script files, kept for the merge gates of one tool call.

Every merge gate reads the script files a Bash command runs (lib/merge-target.sh,
mt__script_route), and each gate is a process of its own. The first to read keeps its answer here
and the gates beside it take that answer. A record is an answer about one moment, so it is bound to
the one tool call whose gates run together, and to everything the reading was made from.

  take <folder> <lib> <pid>    stdin: the hook payload, the session's folder, the command and what the
                               cut of the script files printed, each ended by a NUL byte
      prints one of
        hit <key> <rc>\\n<sentence>x   a record of this reading: its answer, and for a merge its sentence
        mine <key>                    no record, and this process now holds the claim to make one
        held <key> <pid> <start>      no record, and the process <pid>, started at <start>, holds the
                                      claim (<pid> 0 and no start when the claim names none, or this
                                      process's start could not be read to make one)
        none                          nothing is shared: the payload names no tool call, or the folder
                                      is not one only this user can write
  give <folder> <key> <rc> <pid>    stdin: the sentence
      writes the record, lets go of this process's claim, and takes away records past their time

The key is a SHA-256 of the tool call's id, the folder the reader's libraries are in and every
program in it, the session's folder, the command, what the cut printed, and the bytes of each script
file the cut names. A record is used only when it is a regular file of this user's, no older than
MAX_AGE, whole to its last line, says the key it is filed under, and ends in a code only a holder of
the gates' secret can work out; anything else is no record.

A claim holds the claiming process's number and its start, as ps prints it in the C locale and UTC
with its spaces made single, so a waiting gate can tell the claimer from a later process given the
same number (lib/merge-target.sh, mt__share_alive, reads the start the same way).

The secret is a file beside the folder, <folder>.key, made and read by lib/judgement-cache.py's
signing_key as that cache's own is: for its owner alone, made once, never replaced. With no usable
secret no record is taken and none is kept, so each gate reads for itself.
"""
import hashlib
import hmac
import importlib.util
import json
import os
import re
import stat
import subprocess
import sys
import time

FORMAT = b"mt-script-reading 2"
# A chosen setting, past the time the gates of one tool call are given to answer in: a record older
# than it was read for a moment that has passed.
MAX_AGE = 120
PRUNE_AGE = 600
KEEP = 256
MAX_RECORD = 1 << 20
NAME = re.compile(r"^[0-9a-f]{64}(\.claim|\.[0-9]+\.tmp)?$")
KEY = re.compile(r"^[0-9a-f]{64}$")

# Loading lib/judgement-cache.py by path must leave no bytecode beside it in the installed lib/.
sys.dont_write_bytecode = True


def secret(directory, create):
    """The bytes the records in directory are signed with, or None where there is no usable secret."""
    try:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "judgement-cache.py")
        mod = importlib.util.module_from_spec(importlib.util.spec_from_file_location("mt_judgement_cache", path))
        mod.__spec__.loader.exec_module(mod)
        return mod.signing_key(directory, create)
    # Whatever stops the secret being read stops records being shared, and never a gate's own reading.
    except Exception:
        return None


def folder(path, make):
    """True when the folder is one only this user can write: theirs, no link, closed to all others."""
    if make and not os.path.lexists(path):
        try:
            os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
            os.mkdir(path, 0o700)
        except OSError:
            pass
    try:
        st = os.lstat(path)
    except OSError:
        return False
    return stat.S_ISDIR(st.st_mode) and st.st_uid == os.geteuid() and stat.S_IMODE(st.st_mode) & 0o077 == 0


def call_id(payload):
    try:
        data = json.loads(payload.decode("utf-8", "replace"))
    except ValueError:
        return b""
    got = data.get("tool_use_id") if isinstance(data, dict) else None
    return got.encode("utf-8", "replace") if isinstance(got, str) else b""


def file_hash(path):
    try:
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest().encode("ascii", "strict")
    except OSError:
        return b"unread"


def reader_hash(lib):
    h = hashlib.sha256()
    for name in sorted(os.listdir(lib)):
        if name.endswith((".sh", ".py")):
            h.update(os.fsencode(name) + b"\0" + file_hash(os.path.join(lib, name)) + b"\0")
    return h.hexdigest().encode("ascii", "strict")


def key_of(call, lib, session, command, cut):
    parts = [FORMAT, call, os.fsencode(lib), reader_hash(lib), session, command, cut]
    for rec in cut.split(b"\x1e"):
        path = rec.split(b"\x1f", 1)[0]
        if path and not path.startswith(b"\x1d"):
            parts.append(path + b"\0" + file_hash(path))
    h = hashlib.sha256()
    for part in parts:
        h.update(str(len(part)).encode("ascii", "strict") + b":" + part)
    return h.hexdigest()


def record(key, rc, why, signed_with):
    body = FORMAT + b" " + key.encode("ascii", "strict") + b"\n" + rc + b" " + str(len(why)).encode("ascii", "strict") + b"\n" + why + b"\n"
    return body + b"end " + hmac.new(signed_with, body, hashlib.sha256).hexdigest().encode("ascii", "strict") + b"\n"


def sound(rc, why):
    # A merge has a sentence and no merge has none: the only two answers a walk gives.
    return (rc == b"0" and why != b"") or (rc == b"1" and why == b"")


def read(directory, key):
    """The answer a record holds, as (rc, sentence), or None when it is no record of this key."""
    path = os.path.join(directory, key)
    try:
        st = os.lstat(path)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or st.st_size > MAX_RECORD:
            return None
        if not -5 <= time.time() - st.st_mtime <= MAX_AGE:
            return None
        with open(path, "rb") as f:
            data = f.read(MAX_RECORD + 1)
    except OSError:
        return None
    head = FORMAT + b" " + key.encode("ascii", "strict") + b"\n"
    if not data.startswith(head):
        return None
    line, sep, rest = data[len(head):].partition(b"\n")
    fields = line.split(b" ")
    if not sep or len(fields) != 2 or not fields[1].isdigit():
        return None
    rc, size = fields[0], int(fields[1])
    why = rest[:size]
    if len(why) != size or not sound(rc, why):
        return None
    signed_with = secret(directory, False)
    if signed_with is None or not hmac.compare_digest(data, record(key, rc, why, signed_with)):
        return None
    return rc, why


START = re.compile(rb"^[A-Z][a-z]{2} [A-Z][a-z]{2} [0-9]{1,2} [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$")


def started(pid):
    """When the process pid started, as a claim holds it, or None where ps cannot say."""
    try:
        out = subprocess.run(["ps", "-o", "lstart=", "-p", pid.decode("ascii", "strict")],
                             env=dict(os.environ, LC_ALL="C", TZ="UTC0"), stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError):
        return None
    start = b" ".join(out.stdout.split())
    return start if out.returncode == 0 and START.match(start) else None


def holder(path):
    """The pid and the start a claim holds, as bytes, or None where it cannot be read."""
    try:
        with open(path, "rb") as f:
            held = f.read(64).strip()
    except OSError:
        return None
    pid, _, start = held.partition(b" ")
    return pid, start


def claim(path, pid):
    """This process's claim to make the record: "mine", or the pid and start the claim already names."""
    for _ in range(2):
        held = holder(path)
        if held is not None:
            if held[0] == pid:
                return "mine"
            if held[0].isdigit() and int(held[0]) > 0 and START.match(held[1]):
                return "%s %s" % (held[0].decode("ascii", "strict"), held[1].decode("ascii", "strict"))
            return "0"
        # A claim a waiting gate could not tell from a later process given the same number is
        # never made: each gate then reads for itself.
        start = started(pid)
        if start is None:
            return "0"
        # Written whole under another name, then linked into place: a claim is never seen half written.
        tmp = "%s.%s.tmp" % (path[:-len(".claim")], pid.decode("ascii", "strict"))
        try:
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "wb") as f:
                f.write(pid + b" " + start)
            os.link(tmp, path)
            return "mine"
        except FileExistsError:
            continue
        except OSError:
            return "0"
        finally:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    return "0"


def take(argv):
    directory, lib, pid = argv[0], argv[1], argv[2].encode("ascii", "replace")
    parts = sys.stdin.buffer.read().split(b"\0")
    if len(parts) != 5 or parts[4] != b"" or not pid.isdigit():
        return "none"
    call = call_id(parts[0])
    if not call or not folder(directory, True):
        return "none"
    key = key_of(call, lib, parts[1], parts[2], parts[3])
    got = read(directory, key)
    if got is not None:
        sys.stdout.buffer.write(("hit %s " % key).encode("ascii", "strict") + got[0] + b"\n" + got[1] + b"x")
        return ""
    who = claim(os.path.join(directory, key + ".claim"), pid)
    return "mine %s" % key if who == "mine" else "held %s %s" % (key, who)


def prune(directory, keep):
    now, left = time.time(), []
    try:
        with os.scandir(directory) as entries:
            for e in entries:
                if not NAME.match(e.name):
                    continue
                try:
                    st = e.stat(follow_symlinks=False)
                    if now - st.st_mtime > PRUNE_AGE:
                        os.unlink(e.path)
                    elif KEY.match(e.name):
                        left.append((st.st_mtime, e.path))
                except OSError:
                    continue
    except OSError:
        return
    for _, path in sorted(left)[:max(0, len(left) - keep)]:
        try:
            os.unlink(path)
        except OSError:
            pass


def give(argv):
    directory, key, rc, pid = argv[0], argv[1], argv[2].encode("ascii", "replace"), argv[3].encode("ascii", "replace")
    why = sys.stdin.buffer.read()
    if not KEY.match(key) or not pid.isdigit() or not folder(directory, False):
        return 1
    path = os.path.join(directory, key)
    try:
        signed_with = secret(directory, True) if sound(rc, why) and b"\0" not in why else None
        if signed_with is not None:
            # Written whole under another name, then moved into place: a record is never seen half written.
            tmp = "%s.%s.tmp" % (path, pid.decode("ascii", "strict"))
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(record(key, rc, why, signed_with))
                os.replace(tmp, path)
            except OSError:
                os.unlink(tmp)
                raise
    finally:
        held = holder(path + ".claim")
        if held is not None and held[0] == pid:
            try:
                os.unlink(path + ".claim")
            except OSError:
                pass
        # A lower bound is a suite's own, read only under the hooks' test runner.
        try:
            keep = int(os.environ.get("MT_READING_KEEP", "")) if os.environ.get("HOOK_TESTS_RUNNING") == "1" else KEEP
        except ValueError:
            keep = KEEP
        prune(directory, keep if 0 < keep <= KEEP else KEEP)
    return 0


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    if len(argv) == 5 and argv[1] == "take":
        said = take(argv[2:])
        if said:
            sys.stdout.write(said + "\n")
        return 0
    if len(argv) == 6 and argv[1] == "give":
        try:
            return give(argv[2:])
        except OSError:
            return 1
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
