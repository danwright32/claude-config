#!/usr/bin/env python3
"""The end of turn check that a session is not about to leave its pull requests open (#4691).

Run by session-open-prs.sh at the end of a turn that did work. It reads the pull requests this
session touched from the pr-link records Claude Code writes into the transcript (the same reading
the goal box uses), asks old-pull-requests.py which of them are still open and Dan's, and prints a
Stop hook block naming them, so the session settles each one (merge it, ask Dan with
leave_pr_open, or close it with a comment) before it ends.

Each pull request is told once per session: the reminder repeated at every turn end while a
session is seeing one through to merge would be read past. One the session leaves open anyway is
picked up by /next-issue and counted by the scheduled count once it is 2 days old. One the session
already put to Dan with leave_pr_open is not told.

State, one JSON file per session in --state-dir: the transcript offset read up to, the pull
requests linked so far, those told, and those found merged, closed or not Dan's (never asked
again). Reading from the offset keeps the work at a turn's end to the turn's own lines, whatever
the transcript's length.

Usage: session-open-prs.py --transcript <path> --session <id> --state-dir <dir> --helper <path>
Prints the block's JSON, or nothing. Always exits 0: a check that cannot run says so in its block.
"""
import argparse
import json
import os
import re
import subprocess
import sys

LEAVE_TOOL = "mcp__scope-modes__leave_pr_open"
REPO = re.compile(r"^[\w.-]+/[\w.-]+$")


def load_state(path):
    try:
        with open(path) as f:
            s = json.load(f)
        if isinstance(s, dict):
            return s
    except (OSError, ValueError):
        pass
    return {}


def save_state(path, state):
    tmp = f"{path}.{os.getpid()}"
    with open(tmp, "w") as f:
        json.dump(state, f)
    os.replace(tmp, path)


def read_new(transcript, offset, linked, handed):
    """Adds the pr-link records and leave_pr_open calls after offset; returns the new offset."""
    try:
        size = os.path.getsize(transcript)
    except OSError:
        return offset
    if offset > size:
        offset = 0
    with open(transcript, "rb") as f:
        f.seek(offset)
        data = f.read()
    end = data.rfind(b"\n") + 1
    for raw in data[:end].splitlines():
        if b"pr-link" not in raw and LEAVE_TOOL.encode() not in raw:
            continue
        try:
            o = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(o, dict):
            continue
        if o.get("type") == "pr-link":
            repo, n = o.get("prRepository"), o.get("prNumber")
            if isinstance(repo, str) and REPO.match(repo) and isinstance(n, int) and n > 0:
                key = f"{repo.lower()}#{n}"
                if key not in linked:
                    linked.append(key)
            continue
        content = (o.get("message") or {}).get("content") if isinstance(o.get("message"), dict) else None
        for part in content if isinstance(content, list) else []:
            if isinstance(part, dict) and part.get("type") == "tool_use" and part.get("name") == LEAVE_TOOL:
                inp = part.get("input") if isinstance(part.get("input"), dict) else {}
                if isinstance(inp.get("pr"), int):
                    handed.append(f"{str(inp.get('repo') or '*').lower()}#{inp['pr']}")
    return offset + end


def is_handed(key, handed):
    repo, _, n = key.partition("#")
    return f"{repo}#{n}" in handed or f"*#{n}" in handed


def main():
    ap = argparse.ArgumentParser()
    for a in ("--transcript", "--session", "--state-dir", "--helper"):
        ap.add_argument(a, required=True)
    o = ap.parse_args()
    if not re.fullmatch(r"[\w.-]+", o.session):
        return 0
    os.makedirs(o.state_dir, exist_ok=True)
    path = os.path.join(o.state_dir, f"{o.session}.json")
    st = load_state(path)
    linked = [k for k in st.get("linked", []) if isinstance(k, str)]
    told = set(k for k in st.get("told", []) if isinstance(k, str))
    settled = set(k for k in st.get("settled", []) if isinstance(k, str))
    handed = [k for k in st.get("handed", []) if isinstance(k, str)]
    offset = st.get("offset") if isinstance(st.get("offset"), int) else 0
    offset = read_new(o.transcript, offset, linked, handed)
    asked = [k for k in linked if k not in told and k not in settled and not is_handed(k, handed)]
    said = None
    if asked:
        args = ["python3", o.helper, "mine"]
        for k in asked:
            args += ["--pr", k]
        try:
            # Under the hook's own 60 second limit, each gh call held to 10 of them.
            env = dict(os.environ, OLD_PRS_GH_TIMEOUT=os.environ.get("OLD_PRS_GH_TIMEOUT") or "10")
            run = subprocess.run(args, capture_output=True, text=True, timeout=45, env=env)
            out, code, err = run.stdout, run.returncode, run.stderr.strip()
        except (OSError, subprocess.TimeoutExpired) as e:
            out, code, err = "", 2, str(e)
        still, failed = [], []
        for line in out.splitlines():
            f = line.split("\t")
            if len(f) >= 2 and f[1] in asked:
                if f[0] == "OPEN":
                    still.append((f[1], f[2] if len(f) > 2 else ""))
                elif f[0] in ("SETTLED", "FOREIGN"):
                    settled.add(f[1])
                elif f[0] == "FAILED":
                    failed.append(f"{f[1]} ({f[2] if len(f) > 2 else 'no reason given'})")
        if code not in (0, 2) or (code == 2 and not failed):
            failed = [f"old-pull-requests.py mine exited {code}: {err.splitlines()[0] if err else 'it printed nothing'}"]
        told.update(k for k, _ in still)
        parts = []
        if still:
            names = "; ".join(f"{k} ({t})" if t else k for k, t in still)
            parts.append(
                f"OPEN PULL REQUESTS: this session leaves {names} open. Before it ends, settle each one: merge it "
                "with bash ~/.claude/hooks/lib/merge-when-ready.sh <n> --repo <owner/name> --squash --delete-branch, "
                f"ask Dan with {LEAVE_TOOL} when it has to stay open, or close it with a comment saying why. "
                "If you are seeing it through to merge now, carry on. Each is said once; one left open is picked up "
                "by /next-issue once it is 2 days old.")
        if failed and not st.get("failure_told"):
            parts.append("OPEN PULL REQUESTS: whether these pull requests this session touched are still open could not "
                         f"be read: {'; '.join(failed)}. Check each with gh pr view before this session ends.")
            st["failure_told"] = True
        said = " ".join(parts) or None
    st.update(offset=offset, linked=linked, told=sorted(told), settled=sorted(settled), handed=handed)
    try:
        save_state(path, st)
    except OSError as e:
        said = (said + " " if said else "") + f"OPEN PULL REQUESTS: this check could not record what it said in {path} ({e}), so it may say it again."
    if said:
        print(json.dumps({"decision": "block", "reason": said}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
