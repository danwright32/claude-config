"""payload-write-refusal-log.py: names the reading that made a refusal of payload-write-gate.sh, and
writes the refusal to the gate's log on this Mac (claude-config#5148).

Run by the gate's exit trap, for a refusal made before a call and for nothing else. It prints one
sentence naming the reading, then writes the record. Neither can change the gate's answer: the gate
has decided before this runs, exits with its own code whatever this does, and takes nothing from it
but that sentence. So every failure here ends this quietly: a log that cannot be written is a record
lost, never a call let through. It ends by itself within TIME_MAX seconds, with exit 3 when that
limit is what ended it and exit 0 otherwise; the gate reads neither.

In:
  stdin        the hook payload, as the gate was given it
  descriptor 3 the first line the gate's reading of a Bash command printed: for each destination the
               reading that first named it, the text table rows that set text aside for each
               reading, and the script files the reading opened. Empty for any other refusal.
  PWG_READING  the reading the gate named itself, for a refusal no destination made
  PWG_LINE     the destination line that refused, as the reading printed it
  PWG_TOOL     the tool, as the gate read it
  PWG_GATE     the gate file, whose git blob the record names
  PWG_LOG      the log folder, or empty for no log
  PWG_REDACT   lib/ai-review-common.sh, whose ar_redact (lib/review-redact.sed) takes keys out

The log folder, this account's alone (0700, each file 0600), never followed through a link:
  refusals.jsonl     one record a line, the newest last
  refusals.1.jsonl   the file before it, set aside once the live one passed LIVE_MAX
  files/<blob>       a copy of a script file the gate read, named by the git blob of what it read
  .lock

A record keeps the least a replay needs (tools/payload-gate-replay.sh): for a Bash call the command
and the folder it ran in, with every key the redactor finds taken out; for an Edit, Write,
MultiEdit or NotebookEdit the paths alone, never the text written. A command the redactor cannot
run on, or longer than CMD_MAX, is withheld whole, never kept raw or cut short.
"""
import fcntl
import hashlib
import json
import os
import signal
import stat
import subprocess
import sys
import time

TIME_MAX = 3
LIVE_MAX = 1024 * 1024
AGE_MAX_DAYS = 90
CMD_MAX = 64 * 1024
COPY_MAX = 64 * 1024
COPIES_MAX = 200
FILES_NAMED_MAX = 16
LIVE, SET_ASIDE, FILES, LOCK = "refusals.jsonl", "refusals.1.jsonl", "files", ".lock"
PLACEHOLDER = "REDACTED_SECRET"

# Each reading the gate names, and the words the refusal's last sentence gives it.
READINGS = {
    "lines": "the heredoc line reading, which reads every line as shell, a heredoc body's included",
    "commands": "the command reading, the commands the shell runs as lib/shell-words.py reads them",
    "strings": "the shell string reading, a command string a script hands to a shell",
    "paths": "the path reading, a quoted payload path in a script that writes",
    "places": "the path reading of an inline Python script, the places it makes or holds",
    "again": "the reading of each command again, in the folder the shell really runs it in",
    "fed": "the reading of a command put together here: words a pipeline feeds xargs, or a command read whole",
    "crude": "the crude reading of a command the shared reader could not read",
    "row: sed expression": "the sed expression row of the text table (TEXT_KINDS), the file sed -i would edit",
    "script files": "the script file reading, a script file the command runs",
    "unread text": "the reading of text the shared reader could not read",
    "real path": "the real path reading, where the system says a destination really is",
    "pattern": "the pattern reading, a destination written as a pattern",
    "tool path": "the tool's own path, the file an Edit, Write, MultiEdit or NotebookEdit writes",
    "library": "no reading: a library the gate needs could not be loaded",
    "unread call": "no reading: the tool call itself could not be read",
    "failed reading": "no reading: the reading of where the command writes failed partway",
}
MARKS = "\x01\x02\x03\x04\x05"


def quit_quietly(*_):
    # The gate reads no exit code from this; 3 tells a test the time limit is what ended it.
    os._exit(3)


def reading_of(origins, line, explicit, tool):
    if explicit:
        return explicit
    if tool and tool != "Bash":
        return "tool path"
    by = origins.get("by") or {}
    if line in by:
        return by[line]
    plain = {}
    for k, v in by.items():
        plain.setdefault(k.lstrip("\x03\x05"), v)
    if line.lstrip("\x03\x05") in plain:
        return plain[line.lstrip("\x03\x05")]
    if line.startswith("\x04"):
        return "pattern"
    if line[:1] in ("\x01", "\x02", "/"):
        return "real path"
    return "unknown"


def what_of(line):
    body = line.lstrip(MARKS)
    if line[:1] in ("\x01", "\x02", "\x04"):
        body = body.split("\t", 1)[0]
    return body[1:] if body.startswith("?") else body


def blob_of(data):
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def redact(text, common):
    """(text with every key the one redactor finds taken out, how many) or (None, why)."""
    if not common or not os.path.isfile(common):
        return None, "the redactor (lib/ai-review-common.sh) is missing"
    try:
        p = subprocess.run(["bash", "-c", '. "$1" && ar_redact', "_", common], input=(text + "\n").encode(),
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=1.5)
    except Exception as e:
        return None, "the redactor did not run (%s)" % type(e).__name__
    if p.returncode != 0:
        return None, "the redactor failed (exit %d)" % p.returncode
    out = p.stdout.decode("utf-8", "replace")
    if out.endswith("\n"):
        out = out[:-1]
    n = out.count("[REDACTED]") - text.count("[REDACTED]")
    # Brackets are a pattern to the shell, and a replay must read the same words the gate read.
    return out.replace("[REDACTED]", PLACEHOLDER), max(n, 0)


def input_of(tool, ti):
    if tool == "Bash":
        return {"command": ti.get("command") or ""}
    kept = {}
    for key in ("file_path", "notebook_path"):
        if ti.get(key):
            kept[key] = ti[key]
    edits = [{"file_path": e["file_path"]} for e in (ti.get("edits") or []) if isinstance(e, dict) and e.get("file_path")]
    if edits:
        kept["edits"] = edits
    return kept


def open_dir(path, parent_fd=None):
    try:
        os.mkdir(path, 0o700, dir_fd=parent_fd)
    except FileExistsError:
        pass
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent_fd)
    st = os.fstat(fd)
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
        os.close(fd)
        raise OSError("not this account's folder")
    if stat.S_IMODE(st.st_mode) != 0o700:
        os.fchmod(fd, 0o700)
    return fd


def open_file(name, dfd, flags):
    fd = os.open(name, flags | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=dfd)
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        os.close(fd)
        raise OSError("not a plain file")
    return fd


def read_lines(name, dfd):
    try:
        fd = open_file(name, dfd, os.O_RDONLY)
    except OSError:
        return None
    with os.fdopen(fd, "rb") as f:
        return f.read().decode("utf-8", "replace").splitlines()


def write_whole(name, dfd, text):
    tmp = name + ".new"
    try:
        os.unlink(tmp, dir_fd=dfd)
    except OSError:
        pass
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=dfd)
    with os.fdopen(fd, "wb") as f:
        f.write(text.encode())
    os.rename(tmp, name, src_dir_fd=dfd, dst_dir_fd=dfd)


def record_at(line):
    try:
        return json.loads(line).get("at") or ""
    except Exception:
        return ""


def keep_bounded(dfd, now):
    """Under the lock: a live file past LIVE_MAX set aside, replacing the one set aside before,
    and every record older than AGE_MAX_DAYS dropped from both."""
    try:
        st = os.stat(LIVE, dir_fd=dfd, follow_symlinks=False)
        if stat.S_ISREG(st.st_mode) and st.st_size >= LIVE_MAX:
            os.rename(LIVE, SET_ASIDE, src_dir_fd=dfd, dst_dir_fd=dfd)
    except OSError:
        pass
    oldest = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - AGE_MAX_DAYS * 86400))
    for name in (LIVE, SET_ASIDE):
        lines = read_lines(name, dfd)
        if not lines or record_at(lines[0]) >= oldest:
            continue
        kept = [ln for ln in lines if record_at(ln) >= oldest]
        if kept:
            write_whole(name, dfd, "\n".join(kept) + "\n")
        else:
            os.unlink(name, dir_fd=dfd)


def keep_copies(dfd):
    """Under the lock: every copy no record names removed, and past COPIES_MAX the oldest."""
    named = set()
    for name in (LIVE, SET_ASIDE):
        for ln in read_lines(name, dfd) or ():
            try:
                for f in json.loads(ln).get("files") or ():
                    if f.get("kept"):
                        named.add(f.get("blob"))
            except Exception:
                continue
    try:
        ffd = open_dir(FILES, dfd)
    except OSError:
        return
    try:
        kept = []
        for n in os.listdir(ffd):
            if n not in named:
                os.unlink(n, dir_fd=ffd)
            else:
                kept.append((os.stat(n, dir_fd=ffd, follow_symlinks=False).st_mtime, n))
        for _, n in sorted(kept)[:max(0, len(kept) - COPIES_MAX)]:
            os.unlink(n, dir_fd=ffd)
    finally:
        os.close(ffd)


def copy_files(dfd, copies):
    if not copies:
        return
    ffd = open_dir(FILES, dfd)
    try:
        for blob, text in copies:
            try:
                fd = os.open(blob, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=ffd)
            except FileExistsError:
                os.utime(blob, dir_fd=ffd, follow_symlinks=False)
                continue
            with os.fdopen(fd, "wb") as f:
                f.write(text.encode())
    finally:
        os.close(ffd)


def write_log(folder, rec, copies, now):
    dfd = open_dir(folder)
    try:
        lock = os.open(LOCK, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=dfd)
        held = False
        for _ in range(20):
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                held = True
                break
            except OSError:
                time.sleep(0.025)
        if held:
            keep_bounded(dfd, now)
        # One write of the whole line, appended: a writer that missed the lock still adds a whole
        # record, and only the upkeep waits for its next turn.
        fd = open_file(LIVE, dfd, os.O_WRONLY | os.O_APPEND | os.O_CREAT)
        try:
            data = (json.dumps(rec, ensure_ascii=True) + "\n").encode()
            while data:
                data = data[os.write(fd, data):]
        finally:
            os.close(fd)
        copy_files(dfd, copies)
        if held:
            keep_copies(dfd)
    finally:
        os.close(dfd)


def main():
    signal.signal(signal.SIGALRM, quit_quietly)
    signal.alarm(TIME_MAX)
    raw = sys.stdin.buffer.read().decode("utf-8", "replace")
    try:
        origins = json.loads(os.fdopen(3, "rb").read().decode("utf-8", "replace") or "{}")
        if not isinstance(origins, dict):
            origins = {}
    except Exception:
        origins = {}
    try:
        payload = json.loads(raw)
        if not isinstance(payload, dict):
            payload = None
    except Exception:
        payload = None
    tool = os.environ.get("PWG_TOOL") or ((payload or {}).get("tool_name") or "")
    line = os.environ.get("PWG_LINE", "")
    reading = reading_of(origins, line, os.environ.get("PWG_READING", ""), tool)
    rows = list((origins.get("rows") or {}).get(reading) or [])
    sentence = "The reading that refused this call: %s (%s)." % (READINGS.get(reading, "a reading this gate does not name"), reading)
    if rows:
        sentence += " Rows of the text table (TEXT_KINDS) that set text aside for it first: %s." % ", ".join(rows)
    sys.stdout.write(sentence + "\n")
    sys.stdout.flush()

    folder = os.environ.get("PWG_LOG", "")
    if not folder:
        return
    now = time.time()
    common = os.environ.get("PWG_REDACT", "")
    rec = {"v": 1, "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now)), "gate": os.environ.get("PWG_GATE", ""),
           "gate_blob": "", "event": "", "tool": tool, "cwd": "", "session_id": "", "tool_use_id": "",
           "reading": reading, "rows": rows, "what": "", "input": None, "withheld": "", "redacted": 0, "files": []}
    try:
        with open(rec["gate"], "rb") as f:
            rec["gate_blob"] = blob_of(f.read())
    except OSError:
        pass
    redacted = 0
    what, n = redact(what_of(line), common) if line else ("", 0)
    rec["what"] = what if what is not None else ""
    redacted += n if what is not None else 0
    if payload is None:
        rec["withheld"] = "the hook payload could not be read as JSON, so nothing of it is kept"
    else:
        for key in ("hook_event_name", "cwd", "session_id", "tool_use_id"):
            v = payload.get(key)
            rec["event" if key == "hook_event_name" else key] = v if isinstance(v, str) else ""
        ti = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
        kept = input_of(tool, ti)
        if tool == "Bash":
            cmd = kept["command"]
            if len(cmd.encode("utf-8", "replace")) > CMD_MAX:
                kept, rec["withheld"] = None, "the command is longer than 64 KB, and a record keeps none cut short"
            else:
                clean, n = redact(cmd, common)
                if clean is None:
                    kept, rec["withheld"] = None, "the command is not kept: %s" % n
                else:
                    kept, redacted = {"command": clean}, redacted + n
        rec["input"] = kept
    rec["redacted"] = redacted
    copies = []
    for path in list(dict.fromkeys(origins.get("files") or []))[:FILES_NAMED_MAX]:
        entry = {"path": path, "blob": "", "kept": False, "why": "", "redacted": 0}
        try:
            with open(path, "rb") as f:
                data = f.read(COPY_MAX + 1)
            if len(data) > COPY_MAX:
                entry["why"] = "it is larger than 64 KB, so no copy is kept"
                with open(path, "rb") as f:
                    entry["blob"] = blob_of(f.read())
            else:
                entry["blob"] = blob_of(data)
                text, n = redact(data.decode("utf-8", "replace"), common)
                if text is None:
                    entry["why"] = "no copy is kept: %s" % n
                else:
                    entry["kept"], entry["redacted"] = True, n
                    copies.append((entry["blob"], text))
        except OSError as e:
            entry["why"] = "it could not be read again (%s)" % (e.strerror or type(e).__name__)
        rec["files"].append(entry)
    try:
        write_log(folder, rec, copies, now)
    except Exception:
        pass


try:
    main()
except BaseException:
    pass
