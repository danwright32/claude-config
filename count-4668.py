#!/usr/bin/env python3
"""count-4597.py: for claude-config#4597, what the change to the shared command reader does to the
Bash commands sessions on this Mac have run.

The change: lib/shell-words.py reads past coproc, `repeat` with its count and zsh's short forms
(`for x (1) cmd`, `if [[ -n x ]] cmd`) in front of a command for every gate, as it already read
past the precommand modifiers. Before it, only the merge gates did. So a command such as
`coproc git push --force` is now a git push to every gate that asks for a command by its name.

Use, from a checkout of the pull request's branch (fix/4597-wrapper-forms-every-gate), with a
worktree of the commit the branch was cut from inside the same repository:

    git worktree add --detach .claude/worktrees/count-4597-main "$(git merge-base origin/main HEAD)"
    python3 -I count-4597.py --new payload/hooks --old .claude/worktrees/count-4597-main/payload/hooks --out <an empty folder>
    git worktree remove .claude/worktrees/count-4597-main

What it counts, over every distinct Bash command in the transcripts under ~/.claude/projects:

  1. The commands whose reading the change moves: the two readers give different records.
  2. What is newly read in those: which git or gh subcommand, a string a wrapper runs, a script
     file, a cd that now moves the commands after it.
  3. For every hook that runs before a Bash call (read from the new tree's settings.hooks.json),
     asked once as the main session and once as a subagent: how many of the moved commands it
     refuses or asks about now and passed before (NEWLY), how many it refused or asked about
     before and passes now (NO LONGER), and how many it allows outright now and did not before.
     Under each hook that answered differently, the first words of each such command.
  4. The Slack drafts gate's reading: the two readers asked as that gate asks them
     (MODIFIERS_NAME), over every command. It must differ on none.
  5. The first words of the commands whose reading moved, tallied.

It runs no recorded command. Each is handed as text to the two readers and, as the payload Claude
Code sends, to the two copies of each hook, started in an empty folder and told the session is in
a folder that does not exist, with HOME a folder of its own under --out and a gh that fails first
on the hook's search path, so no hook reaches the network. A hook that only judges inside a
repository therefore answers nothing here: for those, line 2 says how many commands are newly
read as the subcommand they guard. The hooks that run a repository's own checks on a push are not
asked about a command newly read as a git push, since that command may itself change into a real
repository; line 3 says how many such askings were left out.

Of a command it prints only its first words: at most three, each cut at 24 characters, a word
holding = cut at the =, and nothing past a quote, a $ or a backquote. The commands in full go
only to files under --out and are never printed.

The CONTROL line comes first. The count means nothing unless the two copies are seen to differ
where the change says they do, so the script stops there when they do not.
"""
import argparse
import concurrent.futures
import glob
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys
import time

sys.dont_write_bytecode = True
ISSUE = 4597
PLACEHOLDER = "__CLAUDE_HOME__"
# The folder each hook is told the session is in: one that does not exist, so it is no repository
# and no temporary folder whatever --out is, and a gate that judges where a command runs judges
# the same place on every Mac.
SESSION_DIR = "/opt/work/apps/proj"


def load(name, path, **asked):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    vars(mod).update(asked)
    spec.loader.exec_module(mod)
    return mod


def commands_in(path):
    """The Bash commands one transcript file holds."""
    found = set()
    try:
        with open(path, "rb") as f:
            for raw in f:
                if b'"Bash"' not in raw:
                    continue
                try:
                    d = json.loads(raw.decode("utf-8", "replace"))
                except ValueError:
                    continue
                content = (d.get("message") or {}).get("content") if isinstance(d, dict) else None
                if not isinstance(content, list):
                    continue
                for c in content:
                    if isinstance(c, dict) and c.get("type") == "tool_use" and c.get("name") == "Bash":
                        cmd = (c.get("input") or {}).get("command")
                        if isinstance(cmd, str) and cmd:
                            found.add(cmd)
    except OSError:
        return None
    return found


def recorded(root, days, jobs):
    """(every distinct Bash command, the files read, the files that could not be read, the oldest
    file's age in days)."""
    since = time.time() - days * 86400 if days else 0
    paths, oldest = [], time.time()
    for path in glob.glob(os.path.join(root, "**", "*.jsonl"), recursive=True):
        try:
            m = os.path.getmtime(path)
        except OSError:
            continue
        if m >= since:
            paths.append(path)
            oldest = min(oldest, m)
    seen, unread = set(), 0
    with concurrent.futures.ProcessPoolExecutor(max_workers=jobs) as pool:
        for found in pool.map(commands_in, paths, chunksize=16):
            if found is None:
                unread += 1
            else:
                seen |= found
    return sorted(seen), len(paths), unread, (time.time() - oldest) / 86400 if paths else 0.0


def reading(sw, cmd):
    """One reader's records for a command, and whether only the crude cut could read it."""
    records, crude = sw._records(cmd, "", 0)
    return [tuple(r) for r in records], bool(crude)


def tool_of(field):
    """`git push`, `gh pr merge` or `rtk init` from a record's tool reading, or "" for none."""
    if not field:
        return ""
    parts = field.split(chr(29))
    return " ".join(p for p in parts[:3] if p)


def newly_read(old, new):
    """What the new records hold that the old ones do not, as short labels with no word of the
    command in them but a git, gh or rtk subcommand."""
    labels = []
    before = {}
    for r in old:
        before[tool_of(r[5])] = before.get(tool_of(r[5]), 0) + 1
    for r in new:
        t = tool_of(r[5])
        if not t:
            continue
        if before.get(t, 0) > 0:
            before[t] -= 1
        else:
            labels.append(t)
    wraps_old = sorted(r[2].split(chr(29))[0] for r in old if r[2])
    wraps_new = sorted(r[2].split(chr(29))[0] for r in new if r[2])
    if wraps_new != wraps_old:
        for w in set(wraps_new):
            if wraps_new.count(w) > wraps_old.count(w):
                labels.append("a script file run" if w in ("direct", "source") else "a string or input a wrapper runs")
    if [r[0] for r in old] != [r[0] for r in new] and len(old) == len(new):
        labels.append("a cd that moves the commands after it")
    if len(old) != len(new):
        labels.append("a group in braces read as commands of its own")
    return labels or ["another program's name"]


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


_READERS = {}


def _readers(old_dir, new_dir):
    key = (old_dir, new_dir)
    if key not in _READERS:
        old_path = os.path.join(old_dir, "lib", "shell-words.py")
        new_path = os.path.join(new_dir, "lib", "shell-words.py")
        _READERS[key] = (load("sw_old", old_path), load("sw_new", new_path),
                         load("sw_old_names", old_path, MODIFIERS_NAME=True),
                         load("sw_new_names", new_path, MODIFIERS_NAME=True))
    return _READERS[key]


def read_chunk(job):
    """For a slice of the commands: (index, what is newly read or None, whether the reading asked
    for as names differs, whether a reader raised) for each."""
    old_dir, new_dir, start, cmds = job
    old_sw, new_sw, old_names, new_names = _readers(old_dir, new_dir)
    out = []
    for k, cmd in enumerate(cmds):
        try:
            ro, co = reading(old_sw, cmd)
            rn, cn = reading(new_sw, cmd)
            names_differ = reading(old_names, cmd) != reading(new_names, cmd)
        except Exception:
            out.append((start + k, None, False, True))
            continue
        what = sorted(set(newly_read(ro, rn))) if (ro != rn or co != cn) else None
        out.append((start + k, what, names_differ, False))
    return out


class Hooks:
    """One copy of the hooks, each asked as Claude Code asks it, with no network and no repository."""

    def __init__(self, hooks, work):
        self.hooks = hooks
        self.home = os.path.join(work, "home")
        self.cwd = os.path.join(work, "cwd")
        self.bin = os.path.join(work, "bin")
        for d in (os.path.join(self.home, ".claude"), self.cwd, self.bin):
            os.makedirs(d, exist_ok=True)
        with open(os.path.join(self.bin, "gh"), "w") as f:
            f.write("#!/bin/sh\nexit 1\n")
        os.chmod(os.path.join(self.bin, "gh"), 0o755)

    def verdict(self, hook, command, agent):
        sid = "count-%d-%s" % (ISSUE, hashlib.sha1((hook + chr(0) + command).encode("utf-8", "replace")).hexdigest()[:20])
        data = {"session_id": sid, "transcript_path": "/nonexistent/%s.jsonl" % sid, "cwd": SESSION_DIR,
                "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": command},
                "tool_use_id": "toolu_count%d" % ISSUE}
        if agent:
            data["agent_id"] = "a-count-%d" % ISSUE
            data["agent_type"] = "general-purpose"
        env = {"HOME": self.home, "PATH": self.bin + ":" + os.environ.get("PATH", "/usr/bin:/bin"),
               "TMPDIR": os.environ.get("TMPDIR", "/tmp"), "LANG": "en_US.UTF-8"}
        try:
            p = subprocess.run(["bash", os.path.join(self.hooks, hook)], input=json.dumps(data).encode(), env=env,
                               cwd=self.cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=180)
        except subprocess.TimeoutExpired:
            return "other"
        decision, rewritten = "", False
        try:
            answer = json.loads(p.stdout.decode("utf-8", "replace"))
            specific = answer.get("hookSpecificOutput") or {}
            decision = specific.get("permissionDecision", "") or answer.get("decision", "")
            rewritten = bool(specific.get("updatedInput"))
        except Exception:
            pass
        if p.returncode == 2 or decision in ("deny", "block"):
            return "refused"
        if p.returncode == 0 and decision == "ask":
            return "asked"
        if p.returncode == 0 and decision == "allow":
            return "allowed and rewritten" if rewritten else "allowed"
        if p.returncode == 0 and decision == "":
            return "passed"
        return "other"


def runs_checks(hook):
    """Whether a hook, by its name, is one that runs a repository's own checks when it sees a push."""
    return "before-push" in hook or hook == "pr-review-push-gate.sh"


def bash_hooks(new_hooks):
    """The hook files that run before a Bash call, from the settings beside the new hooks folder."""
    settings = os.path.join(os.path.dirname(os.path.abspath(new_hooks)), "settings.hooks.json")
    with open(settings, encoding="utf-8") as f:
        entries = json.load(f)["hooks"]["PreToolUse"]
    names = []
    for entry in entries:
        matcher = entry.get("matcher", "")
        try:
            on_bash = matcher in ("", "*") or re.fullmatch(matcher, "Bash") is not None
        except re.error:
            on_bash = False
        if not on_bash:
            continue
        for h in entry.get("hooks", []):
            words = h.get("command", "").split()
            if len(words) == 1 and words[0].startswith(PLACEHOLDER + "/hooks/"):
                name = words[0][len(PLACEHOLDER + "/hooks/"):]
                if name not in names:
                    names.append(name)
    return names


def controls(old_dir, new_dir, old, new):
    """Stops the run unless the two readers and the two copies of two gates differ exactly where
    the change says they do."""
    old_sw, new_sw, old_names, new_names = _readers(old_dir, new_dir)
    typed = "git push --force origin main"
    fronts = (("coproc", "coproc " + typed), ("repeat", "repeat 1 " + typed), ("a short for", "for x (1) " + typed))
    quiet = "repeat 3 echo git push --force"
    tree = "repeat 1 git worktree add /tmp/count-%d -b y" % ISSUE

    def reads(sw, cmd):
        return any(tool_of(r[5]) == "git push" for r in reading(sw, cmd)[0])

    got = {"base reader reads a typed force push": reads(old_sw, typed),
           "new reader reads a typed force push": reads(new_sw, typed),
           "new reader reads an echo behind repeat as a push": reads(new_sw, quiet),
           "base force push gate, a subagent's typed force push": old.verdict("amend-force-push-gate.sh", typed, True),
           "new force push gate, a subagent's typed force push": new.verdict("amend-force-push-gate.sh", typed, True),
           "new force push gate, an echo behind repeat": new.verdict("amend-force-push-gate.sh", quiet, True),
           "base worktree gate, a temp worktree behind repeat": old.verdict("temp-worktree-gate.sh", tree, False),
           "new worktree gate, a temp worktree behind repeat": new.verdict("temp-worktree-gate.sh", tree, False)}
    want = {"base reader reads a typed force push": True,
            "new reader reads a typed force push": True,
            "new reader reads an echo behind repeat as a push": False,
            "base force push gate, a subagent's typed force push": "refused",
            "new force push gate, a subagent's typed force push": "refused",
            "new force push gate, an echo behind repeat": "passed",
            "base worktree gate, a temp worktree behind repeat": "passed",
            "new worktree gate, a temp worktree behind repeat": "refused"}
    for label, cmd in fronts:
        got["base reader reads one behind " + label] = reads(old_sw, cmd)
        want["base reader reads one behind " + label] = False
        got["new reader reads one behind " + label] = reads(new_sw, cmd)
        want["new reader reads one behind " + label] = True
        got["new reader asked for names reads one behind " + label] = reads(new_names, cmd)
        want["new reader asked for names reads one behind " + label] = False
        got["base force push gate, one behind " + label] = old.verdict("amend-force-push-gate.sh", cmd, True)
        want["base force push gate, one behind " + label] = "passed"
        got["new force push gate, one behind " + label] = new.verdict("amend-force-push-gate.sh", cmd, True)
        want["new force push gate, one behind " + label] = "refused"
    wrong = ["%s: %s, wanted %s" % (k, got[k], want[k]) for k in want if got[k] != want[k]]
    if wrong:
        print("CONTROL: FAILED (%s)" % "; ".join(wrong))
        sys.exit("STOPPED: the two copies did not answer the controls as they must, so a count from them would mean nothing.")
    print("CONTROL: ok, %d of %d answers as expected (the base reader and gates pass a force push behind coproc, repeat "
          "and a short for and a temp worktree behind repeat, the new ones read and refuse them, the new reader asked "
          "for names reads none, and both leave an echo alone)" % (len(want), len(want)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--new", required=True, help="the hooks folder as the pull request leaves it")
    ap.add_argument("--old", required=True, help="the hooks folder of the commit the branch was cut from")
    ap.add_argument("--out", required=True, help="a folder for the detail files, never printed")
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--days", type=float, default=0.0, help="only transcripts changed in this many days; 0, the default, reads all")
    ap.add_argument("--jobs", type=int, default=6)
    ap.add_argument("--no-hooks", action="store_true", help="ask the readers only, and no hook past the controls")
    args = ap.parse_args()
    new_dir, old_dir, out = os.path.abspath(args.new), os.path.abspath(args.old), os.path.abspath(args.out)
    for h in (new_dir, old_dir):
        if not os.path.isfile(os.path.join(h, "lib", "shell-words.py")):
            sys.exit("no lib/shell-words.py in %s" % h)
    os.makedirs(out, exist_ok=True)
    old, new = Hooks(old_dir, os.path.join(out, "old")), Hooks(new_dir, os.path.join(out, "new"))
    controls(old_dir, new_dir, old, new)

    seen, files, unread, oldest = recorded(args.root, args.days, args.jobs)
    size = 500
    chunks = [(old_dir, new_dir, i, seen[i:i + size]) for i in range(0, len(seen), size)]
    moved, raised, labels, names_moved = [], 0, {}, []
    with concurrent.futures.ProcessPoolExecutor(max_workers=args.jobs) as pool:
        for rows in pool.map(read_chunk, chunks):
            for index, what, names_differ, failed in rows:
                if failed:
                    raised += 1
                    continue
                if names_differ:
                    names_moved.append(seen[index])
                if what is not None:
                    moved.append((seen[index], what))
                    for w in what:
                        labels[w] = labels.get(w, 0) + 1

    hooks = [] if args.no_hooks else bash_hooks(new_dir)
    missing = [h for h in hooks if not (os.path.isfile(os.path.join(new_dir, h)) and os.path.isfile(os.path.join(old_dir, h)))]
    hooks = [h for h in hooks if h not in missing]
    jobs = [(h, cmd, agent) for h in hooks for cmd, what in moved for agent in (False, True)
            if not (runs_checks(h) and "git push" in what)]
    left_out = 2 * len(hooks) * len(moved) - len(jobs)
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        answers = list(pool.map(lambda j: (j, old.verdict(*j), new.verdict(*j)), jobs))

    held = ("refused", "asked")
    per_hook, detail, said = {}, [], {}
    for (h, cmd, agent), a, b in answers:
        said[b] = said.get(b, 0) + 1
        row = per_hook.setdefault(h, {"newly": set(), "no longer": set(), "allowed": set(), "other": set()})
        if b in held and a not in held:
            row["newly"].add(cmd)
        if a in held and b not in held:
            row["no longer"].add(cmd)
        if b.startswith("allowed") and not a.startswith("allowed"):
            row["allowed"].add(cmd)
        if a != b and "other" in (a, b):
            row["other"].add(cmd)
        if a != b:
            detail.append({"hook": h, "as": "subagent" if agent else "main session", "base": a, "new": b, "command": cmd})

    with open(os.path.join(out, "moved.jsonl"), "w", encoding="utf-8") as f:
        for cmd, what in moved:
            f.write(json.dumps({"newly read": what, "command": cmd}) + "\n")
    with open(os.path.join(out, "verdicts-changed.jsonl"), "w", encoding="utf-8") as f:
        for d in detail:
            f.write(json.dumps(d) + "\n")
    with open(os.path.join(out, "names-reading-moved.jsonl"), "w", encoding="utf-8") as f:
        for cmd in names_moved:
            f.write(json.dumps({"command": cmd}) + "\n")

    print("host: %s" % os.uname().nodename)
    print("transcript files read: %d (could not be read: %d), the oldest changed %.0f days ago%s" % (
        files, unread, oldest, "" if not args.days else ", limited to the last %g days" % args.days))
    print("distinct Bash commands: %d ; the readers raised on: %d" % (len(seen), raised))
    print("1. commands whose reading the change moves: %d" % len(moved))
    print("2. what is newly read in them: %s" % (", ".join("%s %d" % kv for kv in sorted(labels.items(), key=lambda kv: (-kv[1], kv[0]))) or "nothing"))
    print("3. hooks asked: %d, each about %d command(s) as the main session and as a subagent (%d hook runs for each copy; "
          "left out because the hook runs a repository's checks on a push: %d)%s" % (
              len(hooks), len(moved), len(jobs), left_out, "" if not missing else "; not in both copies and not asked: " + ", ".join(missing)))
    print("   what the new copy answered: %s" % (", ".join("%s %d" % kv for kv in sorted(said.items())) or "nothing was asked"))
    any_change = False
    for h in hooks:
        row = per_hook.get(h)
        if not row or not any(row.values()):
            continue
        any_change = True
        print("   %s: NEWLY refused or asked about %d, NO LONGER refused or asked about %d, allowed outright now and not before %d, "
              "answered differently with no clear verdict %d" % (h, len(row["newly"]), len(row["no longer"]), len(row["allowed"]), len(row["other"])))
        for kind in ("newly", "no longer", "allowed", "other"):
            tally = {}
            for cmd in row[kind]:
                tally[first_words(cmd)] = tally.get(first_words(cmd), 0) + 1
            for words, n in sorted(tally.items(), key=lambda kv: (-kv[1], kv[0])):
                print("      %s: %d x [%s]" % (kind, n, words))
    if not any_change:
        print("   no hook answered any of them differently")
    print("   TOTAL commands NEWLY refused or asked about by some hook: %d ; NO LONGER by some hook: %d ; allowed outright now and not before: %d" % (
        len(set().union(*[r["newly"] for r in per_hook.values()] or [set()])),
        len(set().union(*[r["no longer"] for r in per_hook.values()] or [set()])),
        len(set().union(*[r["allowed"] for r in per_hook.values()] or [set()]))))
    print("4. commands the reader asked for names (the Slack drafts gate's asking) reads differently: %d" % len(names_moved))
    tally = {}
    for cmd, _what in moved:
        tally[first_words(cmd)] = tally.get(first_words(cmd), 0) + 1
    print("5. the first words of the commands whose reading moved:")
    for words, n in sorted(tally.items(), key=lambda kv: (-kv[1], kv[0]))[:60]:
        print("      %d x [%s]" % (n, words))
    if len(tally) > 60:
        print("      and %d more first words, in moved.jsonl" % (len(tally) - 60))
    print("details, not printed here: %s" % out)


if __name__ == "__main__":
    main()
