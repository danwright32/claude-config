#!/usr/bin/env python3
"""raw.jsonl -> the replay's inputs, all in the private work folder: raw-entries.jsonl (id, guard,
cwd, command, agent), raw-roots.txt (every checkout, for the replay's --roots-file) and the two
files the replay is handed (raw-three.jsonl: the secret, memory and collision guards' refusals;
raw-area.jsonl: the area check's holds).

keep-ids.txt, where the work folder has one, lists the only rows the replay is handed: a gate on
this Mac can refuse to hand node a file that names something it guards, and the rows left out are
then counted in the pull request, never dropped quietly.
"""
import json, os, re, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import names

WORK = names.work()
HOME = names.HOME
checkouts = names.read()[0]
rows = [json.loads(l) for l in open(os.path.join(WORK, "raw.jsonl"))]
roots = {f"{HOME}/{c}" for c in checkouts} | {f"{HOME}/claude-config-sync"}
known = "|".join(re.escape(c) for c in sorted(checkouts, key=lambda c: (-len(c), c)))
for r in rows:
    cwd = r.get("cwd") or HOME
    m = re.match(re.escape(HOME) + r"/(?:" + known + r"|Apps/[^/]+|claude-config-wt/[^/]+)", cwd)
    if m:
        roots.add(m.group(0))
# Longest first, so a checkout inside another folder is matched before it.
roots = sorted(roots, key=lambda p: (-len(p), p))
with open(os.path.join(WORK, "raw-roots.txt"), "w") as f:
    f.write(",".join(roots))
listed = os.path.join(WORK, "keep-ids.txt")
keep = {l.strip() for l in open(listed)} if os.path.isfile(listed) else None
three = open(os.path.join(WORK, "raw-three.jsonl"), "w")
area = open(os.path.join(WORK, "raw-area.jsonl"), "w")
kept = 0
with open(os.path.join(WORK, "raw-entries.jsonl"), "w") as f:
    for i, r in enumerate(rows):
        e = {"id": f"r{i}", "guard": r["guard"], "cwd": r.get("cwd") or HOME, "command": r["command"]}
        if r.get("agent"):
            e["agent"] = True
        line = json.dumps(e) + "\n"
        f.write(line)
        if keep is None or e["id"] in keep:
            kept += 1
            (area if e["guard"] == "area" else three).write(line)
three.close()
area.close()
print(len(rows), "entries;", len(roots), "roots; handed to the replay", kept)
