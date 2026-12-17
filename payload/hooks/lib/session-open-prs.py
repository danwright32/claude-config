#!/usr/bin/env python3
"""The end of turn check that a session is not about to leave its pull requests open (#4691).

Run by session-open-prs.sh at the end of a turn. It tells the session about the pull requests the
session itself opened that are still open and Dan's, with what the sorter
(skills/next-issue/old-pull-requests.py) says of each: one with no conflict and no failed check
is merged through the sorter's check and the watcher, which waits for its checks to be green; one
that is not ready is said with what keeps it, for the session to put right or ask Dan about; and
one whose issues are all closed is put to Dan. What a pull request changes is not judged. Nothing
is merged or closed here.

WHERE THE CHECK RUNS. The command handed over names the repository to both the check and the
watcher, so the pull request checked is the one merged whatever folder the session is in.

THE VERIFICATION RUN. Where the pull request's base branch holds .claude/verification/areas.json
(the sorter reads that, the last field of its line), the merge check refuses a merge that needs a
verification run and has none attempted, so the command is handed over with the step that asks
first, merge_check.py need, and the RUN step named (claude-config#5284). Where that file could not
be read the step is handed over too, and said to be unknown: need answers for a repository that
holds none.

WHICH ARE ITS OWN. Only a pull request the transcript proves this session opened: a Bash call of
its own that runs `gh pr create`, whose result is not an error and holds a line that is only a
pull request's link, which is what gh prints for the one it opened. The pr-link records Claude
Code writes are no such proof: one is written when a session only views a pull request, so they
name other sessions' pull requests too.

WHAT IT COSTS. A turn end with no pull request of its own left to tell reads the turn's own lines
and asks GitHub nothing. Otherwise each gh call is held to OLD_PRS_GH_TIMEOUT seconds (5) and the
whole reading to OLD_PRS_DEADLINE seconds (12). A pull request that could not be read is said in
one line at every turn end it could not be read, and read again at the next. One not reached in
that time, where nothing failed, is read at the next turn end and nothing is said of it.

Each open pull request is told once per session. One the session leaves open anyway is listed by
/next-issue and counted by the daily count once it is 2 days old. One the session already put to
Dan with leave_pr_open is not told.

State, one JSON file per session in --state-dir: the transcript offset read up to, the ids of
`gh pr create` calls whose results are not in yet and of the last ones whose results are, the pull
requests opened, those told, those found merged, closed or not Dan's (never asked again), and
those put to Dan. A fault that stops the check is said once a session, recorded in
session-open-prs-faults/<session>.txt in the temporary folder.

Usage: session-open-prs.py --transcript <path> --session <id> --state-dir <dir> --helper <path>
Prints the block's JSON, or nothing. Always exits 0: a check that cannot run says so in its block.
"""
import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile

# No bytecode cache beside the hooks, from this file or the reader it loads.
sys.dont_write_bytecode = True

LEAVE_TOOL = "mcp__scope-modes__leave_pr_open"
LEAVE_BYTES = LEAVE_TOOL.encode("utf-8", "strict")
READER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "shell-words.py")
_SW = []
LINK_LINE = re.compile(r"^\s*https://github\.com/([\w.-]+/[\w.-]+)/pull/(\d+)\s*$", re.M)
CHECK = "python3 ~/.claude/skills/next-issue/old-pull-requests.py check"
WATCHER = "bash ~/.claude/hooks/lib/merge-when-ready.sh"
NEED = "python3 ~/.claude/skills/verification-guides/scripts/merge_check.py need"
AREAS_FILE = ".claude/verification/areas.json"
# The most of an exception's words a "could not run" block quotes (not measured).
WHY_CHARS = 200


class NoReader(Exception):
    """lib/shell-words.py could not be loaded, so no command can be read."""


def shell_words():
    """lib/shell-words.py, loaded the first time a command needs reading: most turn ends hold none."""
    if not _SW:
        try:
            spec = importlib.util.spec_from_file_location("shell_words", READER)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
        except Exception as e:  # noqa: BLE001  any failure to load leaves nothing to read with
            raise NoReader(f"{READER} could not be loaded: {type(e).__name__}: {e}") from e
        _SW.append(mod)
    return _SW[0]


def creates_pr(command):
    """Whether the command runs `gh pr create`, by the shared reader of which gh subcommand a
    command runs: past variables set for it and the words that run it, inside a string handed to a
    shell, and never the words of a string or a comment."""
    sw = shell_words()
    try:
        texts = [text for _, text, _, _, _ in sw.every_command(command)]
    except Exception:  # noqa: BLE001  the crude reading still finds the commands
        texts = [text for _, text in sw.crude_commands(command)]
    for text in texts:
        # From the command's own text, as push-scope.sh reads it: split into words first, a value
        # set for it that holds a command substitution would be cut at its spaces.
        found = sw.tool_read(sw.tool_words(sw.command_rest(text)[0]))
        if found and found[:3] == ("gh", "pr", "create"):
            return True
    return False


def load_state(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            s = json.load(f)
        if isinstance(s, dict):
            return s
    except (OSError, ValueError):
        pass
    return {}


def save_state(path, state):
    tmp = f"{path}.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8", errors="replace") as f:
        json.dump(state, f)
    os.replace(tmp, path)


def strings(st, key):
    return [k for k in st.get(key, []) if isinstance(k, str)] if isinstance(st.get(key), list) else []


def text_of(content):
    if isinstance(content, str):
        return content
    return "\n".join(p.get("text", "") for p in content if isinstance(p, dict) and isinstance(p.get("text"), str)) \
        if isinstance(content, list) else ""


def read_new(transcript, offset, pending, done, created, handed):
    """Reads the whole lines after offset: the pull requests this session opened, and its
    leave_pr_open calls. Returns the new offset, and why reading stopped short or None. A line
    whose command cannot be read is left unread, for the next turn end to read again."""
    try:
        size = os.path.getsize(transcript)
        f = open(transcript, "rb")
    except OSError:
        return offset, None
    with f:
        f.seek(offset if offset <= size else 0)
        offset = f.tell()
        for raw in f:
            if not raw.endswith(b"\n"):
                break
            start, offset = offset, offset + len(raw)
            # Most lines are neither: a create call, the result of one awaited, or a leave_pr_open call.
            if (b"create" not in raw and LEAVE_BYTES not in raw
                    and not any(i.encode("utf-8", "replace") in raw for i in pending)):
                continue
            try:
                o = json.loads(raw)
            except ValueError:
                continue
            content = o.get("message", {}).get("content") if isinstance(o, dict) and isinstance(o.get("message"), dict) else None
            for part in content if isinstance(content, list) else []:
                if not isinstance(part, dict):
                    continue
                inp = part.get("input") if isinstance(part.get("input"), dict) else {}
                if part.get("type") == "tool_use" and part.get("name") == "Bash":
                    # A call can be written to the transcript twice, the second time after its result.
                    command = str(inp.get("command") or "")
                    try:
                        opens = (isinstance(part.get("id"), str) and part["id"] not in pending
                                 and part["id"] not in done and "create" in command and creates_pr(command))
                    except NoReader as e:
                        del pending[:-20], done[:-100]
                        return start, str(e)
                    if opens:
                        pending.append(part["id"])
                elif part.get("type") == "tool_use" and part.get("name") == LEAVE_TOOL:
                    if isinstance(inp.get("pr"), int):
                        handed.append(f"{str(inp.get('repo') or '*').lower()}#{inp['pr']}")
                elif part.get("type") == "tool_result" and part.get("tool_use_id") in pending:
                    pending.remove(part["tool_use_id"])
                    done.append(part["tool_use_id"])
                    if part.get("is_error"):
                        continue
                    for repo, n in LINK_LINE.findall(text_of(part.get("content"))):
                        key = f"{repo.lower()}#{n}"
                        if key not in created:
                            created.append(key)
    # A result is awaited for a turn or two, and a second writing follows its result closely.
    del pending[:-20], done[:-100]
    return offset, None


def is_handed(key, handed):
    repo, _, n = key.partition("#")
    return f"{repo}#{n}" in handed or f"*#{n}" in handed


def seconds(name, default):
    try:
        v = float(os.environ.get(name) or default)
    except ValueError:
        return default
    return v if v > 0 else default


def need_words(repo, n, runs):
    """The step before the merge command in a repository that holds a merge for a verification run:
    the merge check refuses one with no run attempted at its head, so a session handed only the
    command would walk into that refusal. Nothing for a repository that asks for no runs."""
    if runs == "no-runs":
        return ""
    then = (f"So before that command, ask whether this one needs a run: {NEED} --repo {repo} --pr {n}. Where it "
            "answers run, do the verification-guides skill's RUN step for the areas it names first.")
    if runs == "runs":
        return (f" {repo} asks for a verification run before a merge (its base branch holds {AREAS_FILE}), and the "
                f"merge check refuses a merge with none attempted at its head. {then}")
    return (f" Whether {repo} asks for a verification run before a merge could not be read, and the merge check "
            f"refuses a merge with none attempted at its head in a repository that does. {then} It answers for a "
            "repository that asks for none too.")


def told_words(key, bucket, why, title, runs):
    repo, _, n = key.partition("#")
    name = f"{key} ({title})" if title else key
    # The check names the repository, so it reads this pull request whatever folder it is run from.
    merge = (f"{CHECK} {n} --own --repo {repo} && {WATCHER} {n} --repo {repo} --squash --delete-branch (the "
             f"repository's usual merge method in place of --squash).{need_words(repo, n, runs)}")
    if bucket == "merge":
        return (f"{name} may merge: {why}. Merge it once its checks are green, from a checkout of {repo}, with the "
                f"check and the watcher in one command, so nothing merges that the check refuses: {merge} If the "
                f"check refuses it and that is not this session's to put right, ask Dan with {LEAVE_TOOL}, giving the "
                "check's reason. Never close it without his answer.")
    if bucket == "ask about closing":
        return (f"{name} may no longer be wanted: {why}. Never merge or close it without his answer. Ask Dan now, in a "
                f"picker that names pull request {n} and no other, with the answers Merge it once green, Close it "
                "unmerged and Leave it open, and do only what he picks.")
    return (f"{name} is not ready to merge: {why}. If that is this session's to put right, put it right and merge it "
            f"the same way as any other, from a checkout of {repo}: {merge} The check refuses it until it is ready. "
            f"Otherwise ask Dan now with {LEAVE_TOOL}, giving that reason. Never close it without his answer.")


def main():
    """The check, and its block. An error it did not expect is said in the block rather than left
    to a traceback on stderr, which nobody reads at a turn end, and the hook still exits 0."""
    sys.stdout.reconfigure(errors="replace")
    ap = argparse.ArgumentParser()
    for a in ("--transcript", "--session", "--state-dir", "--helper"):
        ap.add_argument(a, required=True)
    o = ap.parse_args()
    if not re.fullmatch(r"[\w.-]+", o.session):
        return 0
    try:
        return check(o)
    except Exception as e:  # noqa: BLE001  every failure is said, whatever raised it
        why = " ".join(f"{type(e).__name__}: {e}".split())
        why = why if len(why) <= WHY_CHARS else why[:WHY_CHARS - 3] + "..."
        if not fault_said_before(o.session, why):
            print(json.dumps({"decision": "block", "reason": (
                f"OPEN PULL REQUESTS: this check could not run ({why}), so whether a pull request this "
                "session opened is still open and waiting to be settled is unknown. It runs again at the next "
                "turn end, and says this fault once a session.")}))
        return 0


def fault_said_before(session, why):
    """Whether this session was already told of this fault, recorded in the temporary folder since
    the state folder may be the fault. A record that cannot be read or written says it again: a
    fault said twice costs a turn, one never said hides every pull request the session left open."""
    path = os.path.join(tempfile.gettempdir(), "session-open-prs-faults", f"{session}.txt")
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            if why in f.read().splitlines():
                return True
    except OSError:
        pass
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a", encoding="utf-8", errors="replace") as f:
            f.write(why + "\n")
    except OSError:
        pass
    return False


def check(o):
    os.makedirs(o.state_dir, exist_ok=True)
    path = os.path.join(o.state_dir, f"{o.session}.json")
    st = load_state(path)
    pending, done, created, handed = (strings(st, k) for k in ("pending", "done", "created", "handed"))
    told, settled = set(strings(st, "told")), set(strings(st, "settled"))
    before = st.get("offset") if isinstance(st.get("offset"), int) and st.get("offset") >= 0 else 0
    offset, unread = read_new(o.transcript, before, pending, done, created, handed)
    asked = [k for k in created if k not in told and k not in settled and not is_handed(k, handed)]
    said = None
    if asked:
        allowed = seconds("OLD_PRS_DEADLINE", 12.0)
        args = ["python3", o.helper, "mine", "--deadline", f"{allowed:g}"]
        for k in asked:
            args += ["--pr", k]
        env = dict(os.environ, OLD_PRS_GH_TIMEOUT=f"{seconds('OLD_PRS_GH_TIMEOUT', 5.0):g}")
        try:
            # The helper stops asking GitHub at its deadline; this is only for a helper that hangs.
            run = subprocess.run(args, capture_output=True, text=True, errors="replace", timeout=allowed + 10, env=env)
            out, code, err = run.stdout, run.returncode, run.stderr.strip()
        except (OSError, subprocess.TimeoutExpired) as e:
            out, code, err = "", 2, str(e)
        still, failed, later = [], [], 0
        for line in out.splitlines():
            f = line.split("\t")
            if len(f) < 2 or f[1] not in asked:
                continue
            if f[0] == "OPEN" and len(f) >= 5:
                # A sorter that says nothing of verification runs is read as not having read it.
                still.append(told_words(f[1], f[2], f[3], f[4], f[5] if len(f) > 5 else "unread"))
                told.add(f[1])
            elif f[0] in ("SETTLED", "FOREIGN"):
                settled.add(f[1])
            elif f[0] == "FAILED":
                failed.append(f"{f[1]} ({f[2] if len(f) > 2 else 'no reason given'})")
            elif f[0] == "LATER":
                later += 1
        if code not in (0, 2) or (code == 2 and not failed):
            failed = [f"{', '.join(asked)} (old-pull-requests.py mine exited {code}: "
                      f"{err.splitlines()[0] if err else 'it printed nothing'})"]
        parts = []
        if still:
            parts.append("OPEN PULL REQUESTS: this session opened " + plural_prs(len(still)) + " still open. " + " ".join(still)
                         + " Each is said once; if you are already seeing one through, carry on. One still open in "
                         "2 days is listed by /next-issue.")
        if failed:
            parts.append(f"OPEN PULL REQUESTS: could not read {'; '.join(failed)}, which this session opened, so whether "
                         f"{'it' if len(failed) == 1 else 'each'} still waits to be settled is unknown"
                         + (f", and {later} more {'was' if later == 1 else 'were'} not reached in the time allowed" if later else "")
                         + ". All of these are read again at the next turn end.")
        said = " ".join(parts) or None
    if unread:
        said = (said + " " if said else "") + (
            "OPEN PULL REQUESTS: this check could not read whether this session's commands opened a pull request, "
            f"so one it opened may go untold ({unread}). That command is read again at the next turn end.")
    state = dict(offset=offset, pending=pending, done=done, created=created, told=sorted(told), settled=sorted(settled),
                 handed=handed)
    if state != {k: st.get(k) for k in state}:
        try:
            save_state(path, state)
        except OSError as e:
            said = (said + " " if said else "") + f"OPEN PULL REQUESTS: this check could not record what it said in {path} ({e}), so it may say it again."
    if said:
        print(json.dumps({"decision": "block", "reason": said}))
    return 0


def plural_prs(n):
    return "a pull request that is" if n == 1 else f"{n} pull requests that are"


if __name__ == "__main__":
    sys.exit(main())
