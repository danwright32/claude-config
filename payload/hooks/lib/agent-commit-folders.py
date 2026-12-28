#!/usr/bin/env python3
"""The folders an agent's own commit commands ran in, read from its own transcript
(claude-config#5338). For builder-handback-check.sh, which judges a tree only when this names one.

    python3 -I -B agent-commit-folders.py <the agent's transcript> <the agent's id>

The answer is on standard output and the exit is 0 for every answer:

    folders                 the whole transcript was read. Each line after it is one folder a
                            commit command of this agent's ran in, each once, in the order first
                            used. No line after it means no commit command ran.
    untold<TAB><why>        a commit command ran in a folder that cannot be told from its text
    unread<TAB><why>        the transcript was not read to its end

Exit 64 is a call with no transcript or no agent id. Any other exit is this reader failing, and a
caller takes it as unread.

WHAT COUNTS AS A COMMIT COMMAND. A Bash call on a record of this agent's whose command runs
`git commit`, read by lib/shell-words.py as every gate here reads a command, so a commit behind
`cd`, inside `bash -c` or after `rtk` is one, and the word commit in a message or an echo is not.
A call a hook or the platform refused never ran and is left out, by lib/agent-overrides.py's
rule; one that ran and failed is kept, since the agent was working there.

WHERE IT RAN. The folder git's -C options name, taken from the folder the command stood in when
they are relative; with no -C, the folder the command stood in. That folder is the record's own
working directory moved by any `cd` before the commit on the same line. A folder written with a
variable or a command substitution, a plain commit on a record with no working directory, and a
commit that names its own git directory or work tree cannot be told, and the answer is untold:
a caller that judged the folders it could read would be judging part of what the agent did.

WHOSE RECORDS. Only a record carrying this agent's id is read. A transcript in which no record
carries it (another agent's, or the session's own, whose records carry none) is unread, never an
agent that committed nothing: the session's transcript holds every agent's dispatch and none of
their commands.

A BOUNDED READ. The file is read a line at a time and never past MAX_BYTES
(AGENT_COMMIT_FOLDERS_MAX_BYTES, for the tests). A transcript larger than that is unread: reading
its start alone would name some of the folders as if they were all of them. No more than
LINE_BYTES of one line is held at once. A longer line is passed over when its start is a request
record or holds no tool call with the word commit, and makes the answer unread otherwise.
"""
import importlib.util
import json
import os
import re
import sys

sys.dont_write_bytecode = True

MAX_BYTES = 256 * 1024 * 1024
LINE_BYTES = 8 * 1024 * 1024
MAX_FOLDERS = 20
PLAIN = re.compile(r"^[A-Za-z0-9_-]+$")
# Claude Code repeats earlier calls inside its request records, which are no turn of the agent's.
REQUEST_RECORD = re.compile(rb'"type"\s*:\s*"api-request-')
UNTELLABLE = re.compile(r"[$`\n]")
OWN_GIT_DIR = ("--git-dir", "--work-tree")
OWN_GIT_DIR_ENV = ("GIT_DIR", "GIT_WORK_TREE")


def _reader():
    """lib/agent-overrides.py, the one reader of what an agent ran, and the shell reader it loads."""
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("agent_overrides", os.path.join(here, "agent-overrides.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def commit_folders(command, cwd, ao):
    """(folders, why) for one command line: every folder a `git commit` in it runs in, and why one
    of them cannot be told, "" when all can."""
    sw = ao.sw
    folders = []
    try:
        records = sw._records(command, cwd or "", 0)[0]
    except Exception as e:  # a command the shell reader cannot read is not read as holding no commit
        return [], "a command holding the word commit could not be read (%s)" % type(e).__name__
    for stood, _text, _wrap, rest, assigns, _field, _depth in records:
        reading = sw.git_read(sw.command_words(rest))
        if not reading or reading[0] != "commit":
            continue
        front = reading[1]
        named = [w for w in front if w.split("=", 1)[0] in OWN_GIT_DIR]
        named += [a.split("=", 1)[0] for a in (assigns or "").split("\n") if a.split("=", 1)[0].strip() in OWN_GIT_DIR_ENV]
        if named:
            return [], "a commit command names its own git directory or work tree (%s)" % ", ".join(named)
        where = sw.git_dir(rest)
        if where.startswith("/"):
            folder = where
        elif not stood.startswith("/"):
            return [], "a commit command ran on a record with no working directory to place it in"
        else:
            folder = os.path.join(stood, where) if where else stood
        if UNTELLABLE.search(folder):
            return [], "a commit command names its folder through a variable or a substitution"
        folder = os.path.normpath(folder)
        if folder not in folders:
            folders.append(folder)
    return folders, ""


def read(transcript, agent, max_bytes=MAX_BYTES):
    """(status, detail): ("folders", [folder, ...]), ("untold", why) or ("unread", why)."""
    if not PLAIN.match(agent or ""):
        return "unread", "the agent id %r is not one this reader can match a record by" % agent
    try:
        f = open(transcript, "rb")
    except OSError as e:
        return "unread", "the transcript could not be opened (%s)" % (e.strerror or type(e).__name__)
    ao = None
    own = re.compile(rb'"agentId"\s*:\s*"' + agent.encode("ascii", "strict") + rb'"')
    seen_own = False
    uses = []      # (tool use id, folders, why), in order
    wanted = {}    # tool use id -> its bytes, while no result has been read for it
    results = {}
    taken = 0
    with f:
        while True:
            line = f.readline(min(LINE_BYTES, max_bytes - taken) + 1)
            if not line:
                break
            taken += len(line)
            if taken > max_bytes:
                return "unread", ("the transcript is larger than the %d bytes this reader takes, so it was not "
                                  "read in part" % max_bytes)
            long_line = not line.endswith(b"\n") and len(line) > LINE_BYTES
            if long_line:
                # The rest of the line is counted and dropped, a piece at a time.
                while True:
                    more = f.readline(min(LINE_BYTES, max_bytes - taken) + 1)
                    taken += len(more)
                    if taken > max_bytes:
                        return "unread", ("the transcript is larger than the %d bytes this reader takes, so it "
                                          "was not read in part" % max_bytes)
                    if not more or more.endswith(b"\n"):
                        break
            if REQUEST_RECORD.search(line):
                continue
            if own.search(line):
                seen_own = True
            is_use = b'"tool_use"' in line and b"commit" in line
            is_result = bool(wanted) and b'"tool_result"' in line and any(w in line for w in wanted.values())
            if not (is_use or is_result):
                continue
            if long_line:
                if is_use:
                    return "unread", ("a record longer than %d bytes holds a tool call and the word commit, "
                                      "and was not read" % LINE_BYTES)
                continue
            try:
                d = json.loads(line.decode("utf-8", "replace"))
            except ValueError:
                continue
            if not isinstance(d, dict) or d.get("agentId") != agent or d.get("type") not in ("assistant", "user"):
                continue
            msg = d.get("message")
            content = msg.get("content") if isinstance(msg, dict) else None
            if not isinstance(content, list):
                continue
            cwd = d.get("cwd") if isinstance(d.get("cwd"), str) else ""
            for b in content:
                if not isinstance(b, dict):
                    continue
                if d["type"] == "assistant" and b.get("type") == "tool_use" and b.get("name") == "Bash":
                    inp = b.get("input")
                    cmd = inp.get("command") if isinstance(inp, dict) else None
                    tid = b.get("id")
                    if not isinstance(cmd, str) or "commit" not in cmd or not isinstance(tid, str):
                        continue
                    if ao is None:
                        ao = _reader()
                    folders, why = commit_folders(cmd, cwd, ao)
                    if folders or why:
                        uses.append((tid, folders, why))
                        wanted[tid] = tid.encode("utf-8", "replace")
                elif d["type"] == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in wanted:
                    c = b.get("content")
                    if isinstance(c, list):
                        c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                    results[b["tool_use_id"]] = (bool(b.get("is_error")), str(c or ""))
                    del wanted[b["tool_use_id"]]
    if not seen_own:
        return "unread", "no record in the transcript carries this agent's id, so it is not this agent's own"
    out = []
    for tid, folders, why in uses:
        if ao.refused(results.get(tid)):
            continue
        if why:
            return "untold", why
        for folder in folders:
            if folder not in out:
                out.append(folder)
    if len(out) > MAX_FOLDERS:
        return "untold", "its commit commands ran in more than %d folders" % MAX_FOLDERS
    return "folders", out


def main(argv):
    if len(argv) != 3:
        sys.stderr.write("usage: agent-commit-folders.py <the agent's transcript> <the agent's id>\n")
        return 64
    cap = os.environ.get("AGENT_COMMIT_FOLDERS_MAX_BYTES", "")
    cap = int(cap) if cap.isdigit() and int(cap) > 0 else MAX_BYTES
    status, detail = read(argv[1], argv[2], cap)
    if status == "folders":
        sys.stdout.write("\n".join(["folders"] + detail) + "\n")
    else:
        sys.stdout.write("%s\t%s\n" % (status, detail.replace("\t", " ").replace("\n", " ")))
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
