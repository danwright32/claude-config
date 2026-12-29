import json
import mmap
import os
import re
import shutil
import stat
import sys

NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
KEY = re.compile(r"^[A-Za-z0-9._-]+$")
SESSION_ID = re.compile(r"^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")
SCRATCHPAD_KEY = b'"scratchpadDirectory":"'
ISSUE = "claude-config#2490"


def claude_home():
    return os.environ.get("CLAUDE_HOME") or os.path.expanduser("~/.claude")


def tmp_root():
    return os.environ.get("SESSION_NOTES_TMP") or "/private/tmp"


def is_name(value):
    return isinstance(value, str) and bool(NAME.match(value)) and value not in (".", "..")


def project_key(d):
    t = d.get("transcript_path")
    if isinstance(t, str) and t:
        key = os.path.basename(os.path.dirname(t))
        # Claude Code's keys start with the - a leading / folds to, so not a plain name.
        if KEY.match(key) and key not in (".", ".."):
            return key
    cwd = d.get("cwd")
    if isinstance(cwd, str) and cwd.startswith("/"):
        return re.sub(r"[^A-Za-z0-9]", "-", cwd)
    return None


def notes_dir(d, home=None):
    """The session's notes folder, or None when the payload names no usable session."""
    session = d.get("session_id")
    key = project_key(d)
    if not is_name(session) or not key:
        return None
    return os.path.join(home or claude_home(), "state", "session-notes", key, session)


def scratchpad_in_row(line, session):
    try:
        row = json.loads(line)
    except ValueError:
        return None
    if not isinstance(row, dict) or row.get("type") != "attachment" or row.get("sessionId") != session:
        return None
    attachment = row.get("attachment")
    if not isinstance(attachment, dict) or attachment.get("type") != "environment":
        return None
    snapshot = attachment.get("snapshot")
    folder = snapshot.get("scratchpadDirectory") if isinstance(snapshot, dict) else None
    return folder if isinstance(folder, str) and folder else None


def named_scratchpads(d):
    session = d.get("session_id")
    transcript = d.get("transcript_path")
    if not is_name(session) or not isinstance(transcript, str):
        return []
    if os.path.basename(transcript) != session + ".jsonl":
        return []
    folders = []
    try:
        with open(transcript, "rb") as f:
            if not os.fstat(f.fileno()).st_size:
                return []
            with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as rows:
                end = len(rows)
                while True:
                    at = rows.rfind(SCRATCHPAD_KEY, 0, end)
                    if at < 0:
                        return folders
                    start = rows.rfind(b"\n", 0, at) + 1
                    stop = rows.find(b"\n", at)
                    folder = scratchpad_in_row(rows[start:stop if stop >= 0 else len(rows)], session)
                    if folder and folder not in folders:
                        folders.append(folder)
                    end = start
    except FileNotFoundError:
        return []


def built_scratchpad(d):
    session = d.get("session_id")
    key = project_key(d)
    if not is_name(session) or not key:
        return None
    return os.path.join(tmp_root(), "claude-%d" % os.getuid(), key, session, "scratchpad")


def folder_fault(folder, session):
    mine = "claude-%d" % os.getuid()
    root = os.path.realpath(tmp_root())
    rel = None
    for base in (tmp_root(), root):
        top = os.path.join(base, mine) + os.sep
        if folder.startswith(top) and os.path.normpath(folder) == folder:
            rel = folder[len(top):]
            break
    if rel is None:
        return "outside Claude Code's temp folder"
    if any(SESSION_ID.match(part) and part != session for part in rel.split(os.sep)):
        return "named for another session"
    if os.path.realpath(folder) != os.path.join(root, mine, rel):
        return "reached through a link"
    st = os.lstat(folder)
    if not stat.S_ISDIR(st.st_mode):
        return "not a folder"
    if st.st_uid != os.getuid():
        return "not this user's"
    return None


def note_fault(note):
    st = os.lstat(note)
    if stat.S_ISLNK(st.st_mode):
        return "a link"
    if not stat.S_ISREG(st.st_mode):
        return "not a regular file"
    if st.st_uid != os.getuid():
        return "not this user's"
    return None


def scratchpad_note(d):
    try:
        folders = named_scratchpads(d)
    except (OSError, ValueError) as err:
        return None, ("the session's transcript could not be read (%s), so a handoff.md in its "
                      "scratchpad was not looked for" % (getattr(err, "strerror", None) or err))
    if not folders:
        built = built_scratchpad(d)
        folders = [built] if built else []
    refused = None
    for folder in folders:
        note = os.path.join(folder, "handoff.md")
        try:
            os.lstat(note)
            why = folder_fault(folder, d.get("session_id"))
            if why:
                why = "the scratchpad %s is %s, so the handoff.md there was not copied in" % (folder, why)
            else:
                why = note_fault(note)
                if not why:
                    return note, refused
                why = "%s is %s, so it was not copied in" % (note, why)
        except (FileNotFoundError, NotADirectoryError):
            continue
        except OSError as err:
            why = "%s could not be read (%s), so it was not copied in" % (note, err.strerror or err)
        refused = refused or why
    return None, refused


def ensure(d, home=None):
    out = {"dir": notes_dir(d, home), "note": None, "had_note": False, "carried": None, "error": None}
    if out["dir"] is None:
        out["error"] = "the payload names no session id and project this folder could be keyed by"
        return out
    out["note"] = os.path.join(out["dir"], "handoff.md")
    try:
        os.makedirs(out["dir"], mode=0o700, exist_ok=True)
    except OSError as err:
        out["error"] = err.strerror or str(err)
        return out
    out["had_note"] = os.path.isfile(out["note"])
    old_note = None
    if not out["had_note"]:
        old_note, out["error"] = scratchpad_note(d)
    if old_note:
        tmp = "%s.%d.tmp" % (out["note"], os.getpid())
        try:
            shutil.copy2(old_note, tmp)
            os.link(tmp, out["note"])
            out["carried"] = old_note
        except FileExistsError:
            pass
        except OSError as err:
            failed = ("the scratchpad's handoff.md could not be copied in (%s), so it is still only "
                      "in the scratchpad" % (err.strerror or err))
            out["error"] = "%s, and %s" % (out["error"], failed) if out["error"] else failed
        finally:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    return out


def start_notice(d):
    """SessionStart's answer: (context for the session, message for Dan or "")."""
    r = ensure(d)
    if r["dir"] is None:
        msg = ("The session notes folder (%s) was not set up: %s. A handoff note written in the "
               "scratchpad is lost if this Mac restarts." % (ISSUE, r["error"]))
        return msg, msg
    if r["error"] and not os.path.isdir(r["dir"]):
        msg = ("The session notes folder %s could not be created (%s), so this session has nowhere a "
               "restart cannot clear: a handoff note written in the scratchpad is lost if this Mac "
               "restarts (%s)." % (r["dir"], r["error"], ISSUE))
        return msg, msg
    parts = [
        "This session's notes folder is %s (%s). It is on this Mac's disk and never synced, and a "
        "restart does not clear it, while the scratchpad under /private/tmp is emptied by every "
        "restart. Write handoff.md there, at %s, and give each agent you dispatch its own subfolder "
        "there for its working files. A worktree goes in the repository's own .claude/worktrees "
        "folder, never under /tmp." % (r["dir"], ISSUE, r["note"])
    ]
    if r["carried"]:
        parts.append("handoff.md was copied there from the scratchpad (%s), which a restart clears: "
                     "read it, and write it in the notes folder from now on." % r["carried"])
    elif r["had_note"]:
        parts.append("It holds handoff.md from earlier in this session: read it before picking up "
                     "where that left off.")
    system = ""
    if r["error"]:
        parts.append("But %s." % r["error"])
        system = "Session notes: %s (%s)." % (r["error"], ISSUE)
        if r["carried"]:
            system += " An older note, %s, was copied in." % r["carried"]
    return " ".join(parts), system


def emit_start(ctx, system):
    out = {"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": ctx}}
    if system:
        out["systemMessage"] = system
    sys.stdout.write(json.dumps(out) + "\n")


def main(argv):
    raw = sys.stdin.buffer.read()
    try:
        d = json.loads(raw.decode("utf-8", "replace"))
        if not isinstance(d, dict):
            raise ValueError("the payload is not a JSON object")
    except ValueError as err:
        msg = ("The session notes folder (%s) was not set up: the SessionStart payload could not be "
               "read (%s)." % (ISSUE, err))
        emit_start(msg, msg)
        return 0
    if argv[1:] == ["start"]:
        emit_start(*start_notice(d))
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    try:
        sys.exit(main(sys.argv))
    except Exception as err:  # a crash must never fail a session start
        emit_start("The session notes folder (%s) was not set up: %s." % (ISSUE, err),
                   "The session notes folder (%s) was not set up: %s." % (ISSUE, err))
        sys.exit(0)
