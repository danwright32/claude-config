"""payload-write-refusal-log.py: names every reading that refused a call of payload-write-gate.sh,
and writes the refusal to the gate's log on this Mac.

Run by the gate's exit trap, for a refusal made before a call and for nothing else. It writes the
record, then prints one sentence naming the readings, which also says so when the record could not
be written. Neither can change the gate's answer: the gate has decided before this runs, exits with
its own code whatever this does, and takes nothing from it but that sentence. So every failure here
is a record lost, never a call let through. It ends by itself within TIME_MAX seconds, with exit 3
when that limit is what ended it and exit 0 otherwise; the gate reads neither.

In:
  stdin        the hook payload, as the gate was given it
  descriptor 3 the first line the gate's reading of a Bash command printed: for each destination
               every reading that named it, in the order they named it, the text table rows that
               set text aside for each reading, and the files the reading opened. Empty for any
               other refusal.
  PWG_READING  the reading the gate named itself, for a refusal no destination made
  PWG_LINE     the destination line that refused, as the reading printed it
  PWG_TOOL     the tool, as the gate read it
  PWG_GATE     the gate file, whose git blob the record names
  PWG_LOG      the log folder as a full path; empty, or anything else, is no log
  PWG_REDACT   lib/ai-review-common.sh, whose ar_redact (lib/review-redact.sed) takes keys out

The log folder, this account's alone (0700, each file 0600), never followed through a link:
  refusals.jsonl     one record a line, the newest last
  refusals.1.jsonl   the file before it, set aside once the live one passed LIVE_MAX
  lost.jsonl         one line for each record that could not be written, one the time limit cut
                     off included: when, and why, and nothing of the call
  .lock

A record keeps the least a replay needs (tools/payload-gate-replay.sh): for a Bash call the command
and the folder it ran in, with every key the redactor finds taken out; for an Edit, Write,
MultiEdit or NotebookEdit the paths alone, never the text written. A command the redactor cannot
run on, or longer than CMD_MAX, is withheld whole, never kept raw or cut short. Of each file the
reading opened it keeps the path and a hash, never the text: a file git tracks by its git blob,
which a replay reads back from git, and any other file by its sha256, which a replay checks the
file on disk against. A file's text can hold what a command never shows, an env file's values
among them.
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
# The part of TIME_MAX kept back for counting a record lost once the rest has run out.
LOST_TIME = 0.5
LIVE_MAX = 1024 * 1024
AGE_MAX_DAYS = 90
CMD_MAX = 64 * 1024
FILES_NAMED_MAX = 16
LIVE, SET_ASIDE, LOST, LOCK = "refusals.jsonl", "refusals.1.jsonl", "lost.jsonl", ".lock"
PLACEHOLDER = "REDACTED_SECRET"
NOT_WRITTEN = " It was not written to the refusal log (%s)."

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
    "script files at start": "the script file reading taken again in a folder the call may still stand in: a folder "
                             "change in front of the command does not move what the text of a script file names, "
                             "and a cd that may fail, one not joined to the command by &&, leaves the shell where it was, "
                             "and a pushd, a popd or a cd - moves the shell where the reading of cd alone does not follow",
    "more writes": "the reading of the writes a call's words do not show: through a name the call sets, or named by a diff",
    "unread text": "the reading of text the shared reader could not read",
    "real path": "the real path reading, where the system says a destination really is",
    "pattern": "the pattern reading, a destination written as a pattern",
    "tool path": "the tool's own path, the file an Edit, Write, MultiEdit or NotebookEdit writes",
    "library": "no reading: a library the gate needs could not be loaded",
    "unread call": "no reading: the tool call itself could not be read",
    "failed reading": "no reading: the reading of where the command writes failed partway",
}
MARKS = "\x01\x02\x03\x04\x05\x07\x08"
OUT_OF_TIME = "the writer ran out of its time"
# What the time limit's handler needs: the sentence once it is known, the log folder where one was
# named, when the refusal was, and whether its record is in the log yet.
SAID = {"sentence": "", "folder": "", "at": "", "written": False}


def out_of_time(*_):
    """Says the sentence, then counts the record lost where it is not in the log. The count comes
    last and has LOST_TIME of its own, since whatever used up the time may hold the log folder
    too, and the gate waits on this process. The gate reads no exit code from this; 3 tells a test
    the time limit is what ended it."""
    lost = bool(SAID["folder"]) and not SAID["written"]
    if SAID["sentence"]:
        try:
            os.write(1, (SAID["sentence"] + (NOT_WRITTEN % OUT_OF_TIME if lost else "") + "\n").encode("utf-8", "replace"))
        except OSError:
            pass
    if lost:
        signal.signal(signal.SIGALRM, lambda *_: os._exit(3))
        signal.setitimer(signal.ITIMER_REAL, LOST_TIME)
        note_lost(SAID["folder"], SAID["at"] or time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), OUT_OF_TIME)
    os._exit(3)


def readings_of(origins, line, explicit, tool):
    """Every reading that refused the call, in the order they named its destination."""
    if explicit:
        return [explicit]
    if tool and tool != "Bash":
        return ["tool path"]
    by = origins.get("by") if isinstance(origins.get("by"), dict) else {}
    found = by.get(line)
    if found is None:
        # A reading marks the path a link is made at and the text a link holds, and the real
        # path step hands the same path on without its mark.
        plain = {}
        for k, v in by.items():
            plain.setdefault(k.lstrip("\x03\x05\x07\x08"), v)
        found = plain.get(line.lstrip("\x03\x05\x07\x08"))
    if isinstance(found, str):
        found = [found]
    found = [r for r in (found or []) if isinstance(r, str)]
    if found:
        return found
    if line.startswith("\x04"):
        return ["pattern"]
    if line[:1] in ("\x01", "\x02", "/"):
        return ["real path"]
    return ["unknown"]


def sentence_of(readings, rows):
    named = ["%s (%s)" % (READINGS.get(r, "a reading this gate does not name"), r) for r in readings]
    if len(named) == 1:
        said = "The reading that refused this call: %s." % named[0]
    else:
        said = "The readings that refused this call, each naming the destination it refused: %s." % "; ".join(named)
    aside = ["for %s, %s" % (r, ", ".join(rows[r])) for r in readings if rows.get(r)]
    if aside:
        said += " Rows of the text table (TEXT_KINDS) that set text aside first: %s." % "; ".join(aside)
    return said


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
        p = subprocess.run(["bash", "-c", '. "$1" && ar_redact', "_", common], input=(text + "\n").encode("utf-8", "strict"),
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


def tracked(path):
    """Whether git tracks the file. core.fsmonitor is set off: git runs it on reading the index."""
    folder, name = os.path.split(path)
    try:
        p = subprocess.run(["git", "-c", "core.fsmonitor=false", "-C", folder or ".", "ls-files", "--error-unmatch",
                            "--", name], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=0.5)
    except Exception:
        return False
    return p.returncode == 0


def file_entry(path):
    """The path and a hash of what the gate read, never the text."""
    entry = {"path": path}
    try:
        with open(path, "rb") as f:
            size = os.fstat(f.fileno()).st_size
            blob, whole = hashlib.sha1(b"blob %d\0" % size), hashlib.sha256()
            for chunk in iter(lambda: f.read(1 << 16), b""):
                blob.update(chunk)
                whole.update(chunk)
    except OSError as e:
        entry["tracked"] = False
        entry["why"] = "it could not be read again (%s)" % (e.strerror or type(e).__name__)
        return entry
    if tracked(path):
        entry["tracked"], entry["blob"] = True, blob.hexdigest()
    else:
        entry["tracked"], entry["sha256"] = False, whole.hexdigest()
    return entry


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
        raise OSError("it is not a plain file")
    return fd


def append_line(name, dfd, line):
    """One write of the whole line. A file whose last line has no end gets one first, so a write
    cut short before never swallows this one."""
    fd = open_file(name, dfd, os.O_RDWR | os.O_APPEND | os.O_CREAT)
    try:
        data = (line + "\n").encode("utf-8", "strict")
        size = os.fstat(fd).st_size
        if size and os.pread(fd, 1, size - 1) != b"\n":
            data = b"\n" + data
        while data:
            data = data[os.write(fd, data):]
    finally:
        os.close(fd)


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
        f.write(text.encode("utf-8", "replace"))
    os.rename(tmp, name, src_dir_fd=dfd, dst_dir_fd=dfd)


def record_at(line):
    """A record's time, or None for a line whose age cannot be read, which is never dropped for age."""
    try:
        r = json.loads(line)
    except ValueError:
        return None
    at = r.get("at") if isinstance(r, dict) else None
    return at if isinstance(at, str) else None


def set_aside_if_full(dfd):
    """A live file past LIVE_MAX set aside, replacing the one set aside before."""
    st = os.stat(LIVE, dir_fd=dfd, follow_symlinks=False)
    if stat.S_ISREG(st.st_mode) and st.st_size >= LIVE_MAX:
        os.rename(LIVE, SET_ASIDE, src_dir_fd=dfd, dst_dir_fd=dfd)


def drop_old(dfd, now):
    """Every record older than AGE_MAX_DAYS dropped from both files."""
    oldest = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - AGE_MAX_DAYS * 86400))
    for name in (LIVE, SET_ASIDE):
        lines = read_lines(name, dfd)
        if not lines:
            continue
        old = [(record_at(ln) or oldest) < oldest for ln in lines]
        if not any(old):
            continue
        kept = [ln for ln, o in zip(lines, old) if not o]
        if kept:
            write_whole(name, dfd, "\n".join(kept) + "\n")
        else:
            os.unlink(name, dir_fd=dfd)


def write_log(folder, rec, now):
    """Appends the record. The upkeep around it runs under the lock and in its own try, so it can
    never cost the record; a writer that missed the lock still adds a whole record."""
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
            try:
                set_aside_if_full(dfd)
            except OSError:
                pass
        append_line(LIVE, dfd, json.dumps(rec, ensure_ascii=True))
        SAID["written"] = True
        if held:
            try:
                drop_old(dfd, now)
            except Exception:
                pass
    finally:
        os.close(dfd)


def note_lost(folder, at, why):
    """A line beside the log for a record that could not be written: when and why, nothing of the
    call. Where the folder itself cannot be written, the refusal's own sentence is the only trace."""
    try:
        dfd = open_dir(folder)
    except Exception:
        return
    try:
        append_line(LOST, dfd, json.dumps({"v": 1, "at": at, "why": why}, ensure_ascii=True))
    except Exception:
        pass
    finally:
        os.close(dfd)


def main():
    folder = os.environ.get("PWG_LOG", "")
    folder = SAID["folder"] = folder if os.path.isabs(folder) else ""
    signal.signal(signal.SIGALRM, out_of_time)
    signal.setitimer(signal.ITIMER_REAL, TIME_MAX - LOST_TIME)
    # A reading's words can hold half of a character pair, which stdout would refuse whole.
    sys.stdout.reconfigure(errors="replace")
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
    readings = readings_of(origins, line, os.environ.get("PWG_READING", ""), tool)
    all_rows = origins.get("rows") if isinstance(origins.get("rows"), dict) else {}
    rows = {r: list(all_rows.get(r) or []) for r in readings if all_rows.get(r)}
    SAID["sentence"] = sentence_of(readings, rows)

    lost = ""
    if folder:
        now = time.time()
        at = SAID["at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now))
        try:
            write_log(folder, record_of(payload, tool, line, readings, rows, origins, at), now)
        except Exception as e:
            lost = getattr(e, "strerror", None) or str(e) or type(e).__name__
            note_lost(folder, at, lost)
    signal.setitimer(signal.ITIMER_REAL, 0)
    sys.stdout.write(SAID["sentence"] + (NOT_WRITTEN % lost if lost else "") + "\n")
    sys.stdout.flush()


def record_of(payload, tool, line, readings, rows, origins, at):
    common = os.environ.get("PWG_REDACT", "")
    rec = {"v": 1, "at": at, "gate": os.environ.get("PWG_GATE", ""), "gate_blob": "", "event": "", "tool": tool,
           "cwd": "", "session_id": "", "tool_use_id": "", "readings": readings, "rows": rows, "what": "",
           "input": None, "withheld": "", "redacted": 0, "files": []}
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
    files = origins.get("files") if isinstance(origins.get("files"), list) else []
    for path in list(dict.fromkeys(p for p in files if isinstance(p, str)))[:FILES_NAMED_MAX]:
        rec["files"].append(file_entry(path))
    return rec


try:
    main()
except BaseException:
    pass
