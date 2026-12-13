#!/usr/bin/env python3
"""count-4663.py: for claude-config#4663, how many of the Bash commands sessions on this Mac have
run get a different verdict from the Slack drafts gate once it reads the command zsh runs behind
one of its short forms (`for x (1) cmd`, `if [[ -n x ]] cmd`, `{ a } always { cmd }`,
`case x { x) cmd ;; }`).

Use, from a checkout of the pull request's branch (fix/4663-slack-short-forms), with a worktree of
the commit the branch was cut from inside the same repository:

    git worktree add --detach .claude/worktrees/count-4663-main "$(git merge-base origin/main HEAD)"
    python3 -I count-4663.py --new payload/hooks --old .claude/worktrees/count-4663-main/payload/hooks --out <a folder>
    git worktree remove .claude/worktrees/count-4663-main

What it does, over every distinct pair of a Bash command and the folder it ran in, read from the
transcripts under ~/.claude/projects, the newest transcript first:

  1. Asks the gate as the pull request leaves it for its verdict, in process, as the gate's own
     main() judges a Bash call, and counts how many commands behind a short form that judging
     found (in the command itself or in a script it runs).
  2. Where it found none, the change cannot have moved the verdict: the new reading is the only
     code the two gates differ by, and it answers nothing where it finds no such command. That
     is checked, not assumed: about one in --sample-every of those pairs is also put to the gate
     of the commit the branch was cut from, and the two verdicts must agree on every one.
  3. Where it found one, asks the old gate too and compares. A changed verdict is listed by the
     command's first words only.

It runs no recorded command: the gate reads a command's text, and the files that text names, and
runs nothing. A folder that no longer exists is read as it would be today, so a script deleted
since cannot be read and the count is a lower bound there.

MEMORY AND TIME. One worker process judges, and a fresh one is started for every batch of
--batch pairs, because the gate's code keeps what it has read for as long as its process lives
(four long lived workers reached about 15 GB each on 2026-12-08). The transcripts are read a line
at a time, and of a pair only a 16 byte digest is kept, to tell a repeat. Expect about a tenth
of a second of processor time a pair. --minutes stops the judging after that long and the
summary then says how many pairs were judged of how many there are. The same command with the
same --out carries on from where the last run stopped (state.json and judged.txt in --out), as
long as neither gate's code has changed since.

Of a command it prints only its first words: at most three, each cut at 24 characters, a word
holding = cut at the =, and nothing past a quote, a $ or a backquote. The commands in full go only
to files under --out and are never printed.

The CONTROL lines come first. The count means nothing unless the two gates are seen to differ
where the change says they do, so the script stops there when they do not. The control is a
command both gates refuse without any Slack address in it: a script written by a program the
gate cannot read and then run by bash (`./cat calm.sh > run.sh; bash run.sh`, in an empty
folder). With `for x (1)` in front of the bash, the old gate must allow it and the new one
refuse it. A harmless command behind the same head must be allowed by both, with the new gate
seen to find it.
"""
import argparse
import concurrent.futures
import glob
import hashlib
import importlib.util
import json
import os
import re
import sys
import time

sys.dont_write_bytecode = True
ISSUE = 4663
HEAD = "for x (1) "
WRITES = "./cat calm.sh > run.sh; "
RUNS = "bash run.sh"


def pairs_of(path):
    """Each (command, folder) of the Bash calls one transcript file holds, a line at a time."""
    with open(path, "rb") as f:
        for raw in f:
            if b'"Bash"' not in raw:
                continue
            try:
                d = json.loads(raw.decode("utf-8", "replace"))
            except ValueError:
                continue
            if not isinstance(d, dict):
                continue
            content = (d.get("message") or {}).get("content")
            if not isinstance(content, list):
                continue
            cwd = d.get("cwd") if isinstance(d.get("cwd"), str) else ""
            for c in content:
                if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "Bash":
                    cmd = (c.get("input") or {}).get("command")
                    if isinstance(cmd, str) and cmd:
                        yield cmd, cwd


def digest_of(cmd, cwd):
    return hashlib.blake2b((cwd + "\0" + cmd).encode("utf-8", "replace"), digest_size=16).digest()


def transcripts(root, days):
    """The transcript files, newest first, and the oldest one's age in days."""
    since = time.time() - days * 86400 if days else 0
    found = []
    for path in glob.glob(os.path.join(root, "**", "*.jsonl"), recursive=True):
        try:
            m = os.path.getmtime(path)
        except OSError:
            continue
        if m >= since:
            found.append((m, path))
    found.sort(reverse=True)
    return [p for _, p in found], ((time.time() - found[-1][0]) / 86400 if found else 0.0)


def first_words(cmd):
    """The first words of a command, safe to print: at most three, none past a quote, a $ or a
    backquote, a word holding = cut at the =, each cut at 24 characters."""
    out = []
    for w in cmd.split()[:3]:
        if re.search(r"[\"'$`]", w):
            out.append("...")
            break
        if "=" in w:
            w = w.split("=", 1)[0] + "=..."
        out.append(w[:24])
    return " ".join(out) or "(blank)"


_GATES = {}
FOUND = [0]


def load_gate(name, hooks):
    """The gate's code from one hooks folder, with its libraries loaded from that same folder."""
    path = os.path.join(hooks, "slack_drafts_only_gate.py")
    os.environ["GATE_DIR"] = hooks
    try:
        spec = importlib.util.spec_from_file_location(name, path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
    finally:
        del os.environ["GATE_DIR"]
    return mod


def gates(old_dir, new_dir):
    key = (old_dir, new_dir)
    if key not in _GATES:
        os.environ.pop("SLACK_GATE_UNWORKED_PATHS", None)
        old, new = load_gate("gate_old", old_dir), load_gate("gate_new", new_dir)
        inner = new.Judge.form_bodies

        def counted(self, text):
            got = inner(self, text)
            if got:
                FOUND[0] += len(got[1])
            return got

        new.Judge.form_bodies = counted
        _GATES[key] = (old, new)
    return _GATES[key]


def verdict(gate, cmd, cwd):
    """allowed, refused, outoftime or crashed, as the gate's main() judges a Bash call that its
    cache does not answer."""
    try:
        sw = gate.load_reader()
        judge = gate.Judge(sw)
        try:
            judge.watch()
            try:
                reason = judge.line(cmd, cwd, 0, cmd)
                if reason is None and gate.handed_unread(sw, cmd, cwd):
                    reason = judge.unfollow(gate.HANDED_WHY)
            except gate.NulPath:
                reason = judge.unfollow(gate.NUL_WHY)
            except gate.UnsureComment:
                reason = "a comment the gate could not be sure of"
            finally:
                judge.unwatch()
            if judge.overran:
                raise judge.overran
        except gate.OutOfTime:
            return "outoftime"
    except Exception:  # counted and reported, never taken for a verdict
        return "crashed"
    return "refused" if reason else "allowed"


def judge_batch(job):
    """For one batch of (command, folder, in the sample): (new verdict, commands found behind a
    form, old verdict or None where the old gate was not asked) for each. Run in a process of
    its own that ends with the batch."""
    old_dir, new_dir, batch = job
    old, new = gates(old_dir, new_dir)
    out = []
    for cmd, cwd, sampled in batch:
        FOUND[0] = 0
        now = verdict(new, cmd, cwd)
        found = FOUND[0]
        was = None
        if found or sampled:
            was = verdict(old, cmd, cwd)
            if found and "outoftime" in (now, was) and now != was:
                # The clock, not the change, may be what differs: both are asked once more.
                now = verdict(new, cmd, cwd)
                was = verdict(old, cmd, cwd)
        out.append((now, found, was))
    return out


def controls(old, new, folder):
    """The control lines, and whether they hold. folder is an empty folder the control commands
    are read in, so no file they name exists."""
    FOUND[0] = 0
    plain = (verdict(old, "echo ok", folder), verdict(new, "echo ok", folder), FOUND[0])
    print(f"CONTROL a command with no form: old {plain[0]}, new {plain[1]}, found behind a form {plain[2]}")
    ok = plain == ("allowed", "allowed", 0)
    FOUND[0] = 0
    calm = (verdict(old, HEAD + "echo ok", folder), verdict(new, HEAD + "echo ok", folder), FOUND[0])
    print(f"CONTROL a harmless command behind `{HEAD.strip()}`: old {calm[0]}, new {calm[1]}, "
          f"found behind a form {calm[2]}")
    ok = ok and calm[:2] == ("allowed", "allowed") and calm[2] > 0
    bare = (verdict(old, WRITES + RUNS, folder), verdict(new, WRITES + RUNS, folder))
    print(f"CONTROL `{WRITES}{RUNS}`: old {bare[0]}, new {bare[1]}")
    ok = ok and bare == ("refused", "refused")
    behind = (verdict(old, WRITES + HEAD + RUNS, folder), verdict(new, WRITES + HEAD + RUNS, folder))
    print(f"CONTROL `{WRITES}{HEAD}{RUNS}`: old {behind[0]}, new {behind[1]}")
    return ok and behind == ("allowed", "refused")


def code_of(hooks):
    h = hashlib.sha256()
    for name in ("slack_drafts_only_gate.py", os.path.join("lib", "zsh-short-forms.py")):
        try:
            with open(os.path.join(hooks, name), "rb") as f:
                h.update(f.read())
        except OSError:
            h.update(b"(no such file)")
    return h.hexdigest()[:16]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--new", required=True, help="the hooks folder as the pull request leaves it")
    ap.add_argument("--old", required=True, help="the hooks folder of the commit the branch was cut from")
    ap.add_argument("--out", required=True, help="a folder for the state and the detail files, never printed")
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--days", type=float, default=0.0, help="only transcripts changed in this many days; 0, the default, reads all")
    ap.add_argument("--minutes", type=float, default=0.0, help="stop judging after this long; 0, the default, judges every pair")
    ap.add_argument("--batch", type=int, default=200, help="how many pairs one worker process judges before it is replaced")
    ap.add_argument("--sample-every", type=int, default=100, help="one pair in this many with no form found is also put to the old gate")
    args = ap.parse_args()
    old_dir, new_dir = os.path.abspath(args.old), os.path.abspath(args.new)
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    began = time.time()
    code = {"old": code_of(old_dir), "new": code_of(new_dir)}
    print(f"claude-config#{ISSUE}: the Slack drafts gate's verdict on recorded Bash commands, old against new")
    for label in ("old", "new"):
        print(f"{label} gate: sha256 of its code and the new reading's file {code[label]}")

    state_path, judged_path = os.path.join(out, "state.json"), os.path.join(out, "judged.txt")
    state = {"code": code, "judged": 0, "tally": {}, "with_form": 0, "changed": {}, "unsettled": 0,
             "sampled": 0, "sample_differs": 0, "seconds": 0.0}
    judged = set()
    if os.path.exists(state_path):
        with open(state_path) as f:
            kept = json.load(f)
        if kept.get("code") != code:
            print(f"{state_path} was written for other code ({kept.get('code')}). Give --out a new folder. No count is given.")
            return 1
        state = kept
        with open(judged_path) as f:
            judged = {bytes.fromhex(line.strip()) for line in f if line.strip()}
        print(f"carrying on: {len(judged)} pairs were judged by earlier runs, in {state['seconds']:.0f} s")

    old, new = gates(old_dir, new_dir)
    folder = os.path.join(out, "control-folder")
    os.makedirs(folder, exist_ok=True)
    if os.listdir(folder):
        print(f"{folder} is not empty, so the control commands cannot be read in it. No count is given.")
        return 1
    if not controls(old, new, folder):
        print("CONTROL FAILED: the two gates do not differ where the change says they do. No count is given.")
        return 1

    paths, age = transcripts(args.root, args.days)
    deadline = began + args.minutes * 60 if args.minutes else None
    seen, folders, unread, left = set(), set(), 0, 0
    batch, digests = [], []

    def flush(pool):
        if not batch:
            return
        rows = pool.submit(judge_batch, (old_dir, new_dir, list(batch))).result()
        with open(os.path.join(out, "changed.tsv"), "a") as changed_f, \
                open(os.path.join(out, "unsettled.tsv"), "a") as unsettled_f, \
                open(os.path.join(out, "sample-differs.tsv"), "a") as differs_f:
            for (cmd, cwd, _), (now, found, was) in zip(batch, rows):
                state["tally"][now] = state["tally"].get(now, 0) + 1
                line = f"{was}\t{now}\t{cwd}\t{json.dumps(cmd)}\n"
                if found:
                    state["with_form"] += 1
                    if "outoftime" in (now, was) or "crashed" in (now, was):
                        if now != was:
                            state["unsettled"] += 1
                            unsettled_f.write(line)
                    elif now != was:
                        key = f"{was} before, {now} now"
                        words = state["changed"].setdefault(key, {})
                        words[first_words(cmd)] = words.get(first_words(cmd), 0) + 1
                        changed_f.write(line)
                elif was is not None:
                    state["sampled"] += 1
                    if was != now and "outoftime" not in (now, was):
                        state["sample_differs"] += 1
                        differs_f.write(line)
        with open(judged_path, "a") as f:
            f.write("".join(d.hex() + "\n" for d in digests))
        state["judged"] += len(batch)
        spent = state["seconds"] + time.time() - began
        with open(state_path + ".tmp", "w") as f:
            json.dump(dict(state, seconds=spent), f)
        os.replace(state_path + ".tmp", state_path)
        with open(os.path.join(out, "progress.txt"), "w") as f:
            f.write(f"{state['judged']} pairs judged after {spent:.0f} s; a command found behind a form in "
                    f"{state['with_form']}, changed verdicts {sum(sum(w.values()) for w in state['changed'].values())}\n")
        batch.clear()
        digests.clear()

    # A fresh process for each batch: what the gate's code keeps in memory ends with it.
    with concurrent.futures.ProcessPoolExecutor(max_workers=1, max_tasks_per_child=1) as pool:
        for path in paths:
            try:
                for cmd, cwd in pairs_of(path):
                    d = digest_of(cmd, cwd)
                    if d in seen:
                        continue
                    seen.add(d)
                    folders.add(cwd)
                    if d in judged:
                        continue
                    if deadline and time.time() > deadline:
                        left += 1
                        continue
                    batch.append((cmd, cwd, int.from_bytes(d[:8], "big") % args.sample_every == 0))
                    digests.append(d)
                    if len(batch) >= args.batch:
                        flush(pool)
            except OSError:
                unread += 1
        flush(pool)

    state["seconds"] += time.time() - began
    with open(state_path + ".tmp", "w") as f:
        json.dump(state, f)
    os.replace(state_path + ".tmp", state_path)
    gone = sum(1 for d in folders if d and not os.path.isdir(d))
    print(f"read {len(paths)} transcript files ({unread} unreadable), the oldest {age:.0f} days old, newest first: "
          f"{len(seen)} distinct pairs of a command and its folder")
    print(f"folders among them that no longer exist: {gone} of {len(folders)}")
    print(f"pairs judged: {state['judged']} of {len(seen)}" + (
        f"; {left} were left unjudged when the --minutes ran out, the ones from the oldest transcripts. "
        "The same command carries on from here." if left else ", all of them"))
    print("the new gate's verdicts: " + ", ".join(f"{k} {v}" for k, v in sorted(state["tally"].items())))
    print(f"pairs in whose judging a command behind a short form was found: {state['with_form']}")
    print(f"of those, verdicts that changed: {sum(sum(w.values()) for w in state['changed'].values())}")
    for key in sorted(state["changed"]):
        words = state["changed"][key]
        print(f"  {key}: {sum(words.values())}")
        for w, n in sorted(words.items(), key=lambda kv: (-kv[1], kv[0])):
            print(f"    {n}  {w}")
    print(f"of those, one gate ran out of time or crashed and the other did not, twice: {state['unsettled']}")
    print(f"sample with no form found, put to the old gate too: {state['sampled']}, verdicts that differ: {state['sample_differs']}")
    print(f"took {state['seconds']:.0f} s in all; the commands in full are in {out} and nowhere else")
    return 0 if not state["sample_differs"] else 2


if __name__ == "__main__":
    sys.exit(main())
