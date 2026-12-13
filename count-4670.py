#!/usr/bin/env python3
"""count-4670.py: for claude-config#4670 (issue #4329), what the change to mod-kit's shared command
reader (payload/mods/mod-kit/hooks/commands.ts, loopPrograms) does to the Bash commands sessions on
this Mac have run.

The change: a `for NAME in WORD...` loop whose words are all written out plainly is read once for
each word where a shell in its body runs `$NAME` (`for t in a.sh b.sh; do bash $t; done`), so the
overnight merge judge of sleep mode stops holding such a loop as a command that may run
merge-when-ready.sh. Every mod guard reads commands through the same reader, so what each of them
is handed changes with it.

Use, from the root of a checkout of the repository, with two detached worktrees inside it: one at
the commit the pull request's branch was cut from, one at the branch's head.

    git fetch origin fix/4329-sleep-loop-not-merge
    git worktree add --detach .claude/worktrees/count-4670-main "$(git merge-base origin/main origin/fix/4329-sleep-loop-not-merge)"
    git worktree add --detach .claude/worktrees/count-4670-branch origin/fix/4329-sleep-loop-not-merge
    python3 -I count-4670.py --main .claude/worktrees/count-4670-main --branch .claude/worktrees/count-4670-branch \
        --out <results folder> --work <scratch folder> --minutes 9
    git worktree remove .claude/worktrees/count-4670-main
    git worktree remove .claude/worktrees/count-4670-branch

--out holds the finished results (state.json, judged.txt and the detail files): they cost the
count's whole run time to make again, so keep them in the session's notes folder, never in a folder
a restart empties. --work holds only what is rebuilt in seconds (the worker's source file), so it
belongs in the scratchpad. The same command with the same --out carries on where the last run
stopped, as long as neither side's code has changed; --minutes stops each run after that long.

What it does, over every distinct pair of a Bash command and the folder it ran in, read from the
transcripts under ~/.claude/projects, the newest transcript first. One bun worker process loads
both sides' code and, for each pair, asks each side:

  1. the reader's readings: pipeline() with no options, with assignments, with follow and with
     both (what $.modkit.pipeline and $.modkit.commands hand every mod guard), pipelineIn() in the
     recorded folder (what a guard asking with a cwd is handed) and commandWrites() (what
     $.modkit.writes hands the no build guard), each compared as text. A pair whose readings differ
     anywhere is READ DIFFERENTLY.
  2. the overnight merge judge: scope-modes' actsOf over each command the mod reads (tests/read.ts,
     the mod's own reading), on a branch that is not the default one. A pair with any act is HELD.
  3. the no build guard of sleep mode: noBuildRefusal for the Bash call. REFUSED or not.

It runs no recorded command: each is handed as text to the two copies of the reader and judges.
The worker is replaced every --batch pairs so memory stays flat, and a pair that takes longer than
--seconds is counted as out of time, never as a verdict.

Of a command it prints only its first words: at most three, each cut at 24 characters, a word
holding = cut at the =, and nothing past a quote, a $ or a backquote. The commands in full go only
to files under --out and are never printed.

The CONTROL lines come first. The count means nothing unless the two sides are seen to differ where
the change says they do, so the script stops there when they do not.
"""
import argparse
import glob
import hashlib
import json
import os
import re
import select
import shutil
import subprocess
import sys
import time

sys.dont_write_bytecode = True
ISSUE = 4670

WORKER = r"""
const [mainRoot, branchRoot, home] = process.argv.slice(2)
const load = async (root: string) => ({
  kit: await import(`${root}/payload/mods/mod-kit/hooks/commands.ts`),
  writes: await import(`${root}/payload/mods/mod-kit/hooks/writes.ts`),
  read: await import(`${root}/payload/mods/scope-modes/tests/read.ts`),
  md: await import(`${root}/payload/mods/scope-modes/hooks/mergedeploy.ts`),
  nb: await import(`${root}/payload/mods/scope-modes/hooks/nobuild.ts`),
})
const sides = [await load(mainRoot), await load(branchRoot)]
const WHERE = { defaultBranch: 'main', currentBranch: 'count-branch', scripts: null }
const OPTS: [string, object][] = [['pipeline', {}], ['pipeline assignments', { assignments: true }], ['pipeline follow', { follow: true }], ['pipeline assignments follow', { assignments: true, follow: true }]]
const text = (f: () => unknown): string => { try { return JSON.stringify(f()) ?? 'undefined' } catch (e) { return 'raised' } }
const judge = (s: any, cmd: string, cwd: string) => {
  const r: Record<string, string> = {}
  for (const [name, o] of OPTS) r[name] = text(() => s.kit.pipeline(cmd, o))
  r['pipelineIn'] = text(() => s.writes.pipelineIn(cmd, cwd || '/', home, {}))
  let writes: unknown
  r['writes'] = text(() => (writes = s.writes.commandWrites(cmd, cwd || '/', home, 'zsh')))
  let commands: unknown
  const acts = text(() => (commands = s.read.readCommands(cmd)).flatMap((c: any) => s.md.actsOf(c, WHERE)))
  const nobuild = commands === undefined || r['writes'] === 'raised' ? 'raised'
    : text(() => s.nb.noBuildRefusal({ tool: 'Bash', input: { command: cmd }, commands, writes }) ?? null)
  return { r, acts, nobuild }
}
const verdict = (t: string) => (t === 'raised' ? 'raised' : t === '[]' || t === 'null' ? 'passed' : 'held')
let buf = ''
process.stdin.setEncoding('utf8')
process.stdout.write('ready\n')
for await (const chunk of process.stdin) {
  buf += chunk
  let nl: number
  while ((nl = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, nl)
    buf = buf.slice(nl + 1)
    if (!line) continue
    const { cmd, cwd } = JSON.parse(line)
    const a = judge(sides[0], cmd, cwd)
    const b = judge(sides[1], cmd, cwd)
    const differs = Object.keys(a.r).filter(k => a.r[k] !== b.r[k])
    const raised = Object.keys(b.r).filter(k => a.r[k] === 'raised' || b.r[k] === 'raised')
    process.stdout.write(JSON.stringify({
      differs, raised,
      merge: [verdict(a.acts), verdict(b.acts), a.acts === b.acts],
      nobuild: [verdict(a.nobuild), verdict(b.nobuild), a.nobuild === b.nobuild],
      acts: a.acts === b.acts ? undefined : [a.acts, b.acts],
    }) + '\n')
  }
}
"""

CONTROLS = [
    # (label, command, read differently, merge judge on main, on the branch)
    ("a plain echo", "echo ok", False, "passed", "passed"),
    ("test suites run by `bash $t` in a loop over written out paths, behind a cd",
     "cd /w/tree && for t in tests/test-alpha.sh tests/test-beta.sh; do bash $t; done", True, "held", "passed"),
    ("the merge helper named by a loop over one written out word",
     'for t in merge-when-ready.sh; do bash "$t" 12 --repo o/r; done', True, "held", "held"),
    ("a loop over a substitution", "for t in $(ls tests); do bash $t; done", False, "held", "held"),
]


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


CODE_FILES = ["payload/mods/mod-kit/hooks/commands.ts", "payload/mods/mod-kit/hooks/writes.ts",
              "payload/mods/scope-modes/tests/read.ts", "payload/mods/scope-modes/tests/mod-kit/hooks/commands.ts",
              "payload/mods/scope-modes/hooks/mergedeploy.ts", "payload/mods/scope-modes/hooks/nobuild.ts"]


def code_of(root):
    h = hashlib.sha256(WORKER.encode())
    for name in CODE_FILES:
        try:
            with open(os.path.join(root, name), "rb") as f:
                h.update(f.read())
        except OSError:
            h.update(b"(no such file)")
    return h.hexdigest()[:16]


class Worker:
    """One bun process holding both sides' code, asked one pair at a time."""

    def __init__(self, bun, source, main_root, branch_root, seconds):
        self.args = [bun, source, main_root, branch_root, os.path.expanduser("~")]
        self.seconds = seconds
        self.p = None
        self.asked = 0

    def start(self):
        self.p = subprocess.Popen(self.args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  cwd=os.path.dirname(self.args[1]))
        self.asked = 0
        line = self._line(120)
        if line != "ready":
            self.stop()
            sys.exit("the bun worker did not start (it said %r); no count is given" % (line,))

    def stop(self):
        if self.p:
            self.p.kill()
            self.p.wait()
            self.p = None

    def _line(self, seconds):
        fd = self.p.stdout.fileno()
        got = b""
        end = time.time() + seconds
        while not got.endswith(b"\n"):
            left = end - time.time()
            if left <= 0 or not select.select([fd], [], [], left)[0]:
                return None
            piece = os.read(fd, 1 << 20)
            if not piece:
                return None
            got += piece
        return got.decode("utf-8", "replace").strip()

    def ask(self, cmd, cwd):
        if self.p is None:
            self.start()
        self.p.stdin.write((json.dumps({"cmd": cmd, "cwd": cwd}) + "\n").encode())
        self.p.stdin.flush()
        self.asked += 1
        line = self._line(self.seconds)
        if line is None:
            self.stop()
            return None
        return json.loads(line)


def controls(worker):
    ok = True
    for label, cmd, moved, main_v, branch_v in CONTROLS:
        a = worker.ask(cmd, "/w/tree")
        if a is None:
            print("CONTROL %s: out of time" % label)
            ok = False
            continue
        got = (bool(a["differs"]), a["merge"][0], a["merge"][1])
        print("CONTROL %s: read differently %s (want %s), merge judge on main %s (want %s), on the branch %s (want %s)" % (
            label, "yes" if got[0] else "no", "yes" if moved else "no", got[1], main_v, got[2], branch_v))
        ok = ok and got == (moved, main_v, branch_v)
    return ok


def bump(d, key, n=1):
    d[key] = d.get(key, 0) + n


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--main", required=True, help="a worktree at the commit the branch was cut from")
    ap.add_argument("--branch", required=True, help="a worktree at the pull request's head")
    ap.add_argument("--out", required=True, help="the results folder: keep it in the session's notes folder")
    ap.add_argument("--work", required=True, help="a scratch folder for the worker's source, rebuilt each run")
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--days", type=float, default=0.0, help="only transcripts changed in this many days; 0 reads all")
    ap.add_argument("--minutes", type=float, default=0.0, help="stop judging after this long; 0 judges every pair")
    ap.add_argument("--batch", type=int, default=2000, help="pairs one worker judges before it is replaced")
    ap.add_argument("--seconds", type=float, default=30.0, help="longest one pair may take before it counts as out of time")
    ap.add_argument("--bun", default=shutil.which("bun") or "bun")
    args = ap.parse_args()
    main_root, branch_root = os.path.abspath(args.main), os.path.abspath(args.branch)
    out, work = os.path.abspath(args.out), os.path.abspath(args.work)
    for r in (main_root, branch_root):
        if not os.path.isfile(os.path.join(r, CODE_FILES[0])):
            sys.exit("no %s in %s" % (CODE_FILES[0], r))
    os.makedirs(out, exist_ok=True)
    os.makedirs(work, exist_ok=True)
    began = time.time()
    code = {"main": code_of(main_root), "branch": code_of(branch_root)}
    print("claude-config#%d: mod-kit's command reading and sleep mode's judges on recorded Bash commands, main against the branch" % ISSUE)
    print("code: main %s, branch %s (sha256 of the reader, the judges and this script's worker)" % (code["main"], code["branch"]))

    state_path, judged_path = os.path.join(out, "state.json"), os.path.join(out, "judged.txt")
    state = {"code": code, "judged": 0, "seconds": 0.0, "read_differently": 0, "by_reading": {}, "raised": 0,
             "outoftime": 0, "merge": {}, "nobuild": {}, "merge_changed": {}, "nobuild_changed": {}, "moved_words": {}}
    judged = set()
    if os.path.exists(state_path):
        with open(state_path) as f:
            kept = json.load(f)
        if kept.get("code") != code:
            print("%s was written for other code (%s). Give --out a new folder. No count is given." % (state_path, kept.get("code")))
            return 1
        state = kept
        with open(judged_path) as f:
            judged = {bytes.fromhex(line.strip()) for line in f if line.strip()}
        print("carrying on: %d pairs were judged by earlier runs, in %.0f s" % (len(judged), state["seconds"]))

    source = os.path.join(work, "count-%d-worker.ts" % ISSUE)
    with open(source, "w") as f:
        f.write(WORKER)
    worker = Worker(args.bun, source, main_root, branch_root, args.seconds)
    try:
        if not controls(worker):
            print("CONTROL FAILED: the two sides do not differ where the change says they do. No count is given.")
            return 1
        worker.stop()

        paths, age = transcripts(args.root, args.days)
        deadline = began + args.minutes * 60 if args.minutes else None
        seen, unread, left = set(), 0, 0
        pending = []

        def save():
            with open(judged_path, "a") as f:
                f.write("".join(d.hex() + "\n" for d in pending))
            pending.clear()
            spent = state["seconds"] + time.time() - began
            with open(state_path + ".tmp", "w") as f:
                json.dump(dict(state, seconds=spent), f)
            os.replace(state_path + ".tmp", state_path)
            with open(os.path.join(out, "progress.txt"), "w") as f:
                f.write("%d pairs judged after %.0f s; read differently %d\n" % (state["judged"], spent, state["read_differently"]))

        moved_f = open(os.path.join(out, "moved.jsonl"), "a")
        changed_f = open(os.path.join(out, "verdicts-changed.jsonl"), "a")
        timed_f = open(os.path.join(out, "outoftime.jsonl"), "a")
        for path in paths:
            try:
                for cmd, cwd in pairs_of(path):
                    d = digest_of(cmd, cwd)
                    if d in seen:
                        continue
                    seen.add(d)
                    if d in judged:
                        continue
                    if deadline and time.time() > deadline:
                        left += 1
                        continue
                    if worker.p is not None and worker.asked >= args.batch:
                        worker.stop()
                    a = worker.ask(cmd, cwd)
                    state["judged"] += 1
                    pending.append(d)
                    if a is None:
                        state["outoftime"] += 1
                        timed_f.write(json.dumps({"cwd": cwd, "command": cmd}) + "\n")
                    else:
                        if a["raised"]:
                            state["raised"] += 1
                        bump(state["merge"], a["merge"][1])
                        bump(state["nobuild"], a["nobuild"][1])
                        if a["differs"]:
                            state["read_differently"] += 1
                            for k in a["differs"]:
                                bump(state["by_reading"], k)
                            bump(state["moved_words"], first_words(cmd))
                            moved_f.write(json.dumps({"differs": a["differs"], "cwd": cwd, "command": cmd}) + "\n")
                        for judge in ("merge", "nobuild"):
                            was, now, same = a[judge]
                            if was != now or not same:
                                key = "%s on main, %s on the branch" % (was, now) if was != now else "held on both, for other reasons"
                                words = state[judge + "_changed"].setdefault(key, {})
                                bump(words, first_words(cmd))
                                changed_f.write(json.dumps({"judge": judge, "main": was, "branch": now, "acts": a.get("acts"),
                                                            "cwd": cwd, "command": cmd}) + "\n")
                    if len(pending) >= 500:
                        moved_f.flush()
                        changed_f.flush()
                        save()
            except OSError:
                unread += 1
        moved_f.close()
        changed_f.close()
        timed_f.close()
        save()
    finally:
        worker.stop()

    state["seconds"] += time.time() - began
    with open(state_path + ".tmp", "w") as f:
        json.dump(state, f)
    os.replace(state_path + ".tmp", state_path)
    print("host: %s" % os.uname().nodename)
    print("read %d transcript files (%d unreadable), the oldest %.0f days old, newest first: %d distinct pairs of a command and its folder" % (
        len(paths), unread, age, len(seen)))
    print("pairs judged: %d of %d%s" % (state["judged"], len(seen), (
        "; %d were left unjudged when the --minutes ran out, the ones from the oldest transcripts. The same command carries on from here." % left)
        if left else ", all of them"))
    print("out of time (no verdict): %d ; a reading or judge raised on: %d" % (state["outoftime"], state["raised"]))
    print("READ DIFFERENTLY (any reading a mod guard is handed): %d" % state["read_differently"])
    print("   by reading: %s" % (", ".join("%s %d" % kv for kv in sorted(state["by_reading"].items())) or "none"))
    for judge, title in (("merge", "overnight merge judge (actsOf)"), ("nobuild", "sleep mode's no build guard (noBuildRefusal)")):
        print("%s, the branch's verdicts: %s" % (title, ", ".join("%s %d" % kv for kv in sorted(state[judge].items()))))
        changed = state[judge + "_changed"]
        newly = sum(sum(w.values()) for k, w in changed.items() if k.startswith("passed on main, held"))
        no_longer = sum(sum(w.values()) for k, w in changed.items() if k.startswith("held on main, passed"))
        print("   NEWLY held %d ; NO LONGER held (newly allowed) %d ; held on both for other reasons %d ; other %d" % (
            newly, no_longer, sum(sum(w.values()) for k, w in changed.items() if k.startswith("held on both")),
            sum(sum(w.values()) for k, w in changed.items() if "raised" in k)))
        for key in sorted(changed):
            for w, n in sorted(changed[key].items(), key=lambda kv: (-kv[1], kv[0]))[:40]:
                print("      %s: %d x [%s]" % (key, n, w))
    print("first words of the commands read differently:")
    tally = sorted(state["moved_words"].items(), key=lambda kv: (-kv[1], kv[0]))
    for w, n in tally[:40]:
        print("      %d x [%s]" % (n, w))
    if len(tally) > 40:
        print("      and %d more first words, in moved.jsonl" % (len(tally) - 40))
    print("took %.0f s in all; the commands in full are in %s and nowhere else" % (state["seconds"], out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
