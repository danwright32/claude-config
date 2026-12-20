#!/usr/bin/env python3
"""raw.jsonl -> cand.jsonl (sanitized, labeled, deduped candidates), cand-map.json (private: which
raw rows each is) and private-slugs.txt (private: each repository a command names where one goes).

Each row is stripped as levels.json, which settle.py writes, says it must be to keep its verdict.
`build_fixture.py stats` prints the label counts over every raw row instead.
"""
import collections, json, os, sys
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import names
WORK = names.work()
import label as L
import rows as R
import sanitize as S

HOME = names.HOME
rows = R.raw(WORK)

if sys.argv[1:] == ["stats"]:
    by = collections.Counter()
    for i, r in enumerate(rows):
        tag, why, kind = L.label(r["guard"], r["command"], r.get("cwd") or HOME)
        by[(r["guard"], tag, L.said(r["guard"], r["text"]))] += 1
    for k, n in sorted(by.items()):
        print(n, k)
    sys.exit(0)

chosen = R.chosen(WORK, rows)
levels = json.load(open(os.path.join(WORK, "levels.json")))
# Every repository is learned before any command is stripped, so a name is replaced in a command
# that only mentions it as well as in the one that names it where a repository goes.
for _, r in chosen:
    S.learn(r["command"])
    S.learn(r.get("cwd") or HOME)
with open(os.path.join(WORK, "private-slugs.txt"), "w") as f:
    for slug in sorted(S.SEEN.values()):
        f.write(slug + "\n")

groups = collections.OrderedDict()
for rid, r in chosen:
    cwd = r.get("cwd") or HOME
    tag, why, kind = L.label(r["guard"], r["command"], cwd)
    level = levels[rid]
    key = (r["guard"], bool(r.get("agent")), S.clean(cwd, (), level["paths"]), S.clean(r["command"], level["soft"], level["paths"]))
    g = groups.setdefault(key, {"raw": [], "labels": collections.Counter(), "why": {}, "kind": {}, "said": collections.Counter(), "scratch": set(), "level": set()})
    g["raw"].append(rid)
    g["labels"][tag] += 1
    g["why"][tag] = why
    g["kind"][tag] = kind
    g["said"][L.said(r["guard"], r["text"])] += 1
    g["scratch"].add(L.scratch_only(r["guard"], r["command"]))
    keeps = []
    if level["soft"]:
        keeps.append("every long run" if level["soft"] == "all" else "some lines of a long run" if all(isinstance(x, list) for x in level["soft"]) else "some long runs")
    if level["paths"] < 2:
        keeps.append("the guards' own words in paths" if level["paths"] == 1 else "ordinary words in paths")
    g["level"].add(("keeps " + " and ".join(keeps)) if keeps else "")

LETTER = {"secret": "s", "memory": "m", "collision": "c", "area": "a"}
n = collections.Counter()
mapping = {}
mixed = 0
with open(os.path.join(WORK, "cand.jsonl"), "w") as f:
    for (guard, agent, cwd, command), g in groups.items():
        n[guard] += 1
        cid = f"{LETTER[guard]}{n[guard]:03d}"
        if len(g["labels"]) > 1:
            mixed += 1
        tag = g["labels"].most_common(1)[0][0]
        e = {"id": cid, "guard": guard}
        if agent:
            e["agent"] = True
        e.update({"cwd": cwd, "command": command, "label": tag, "reason": g["why"][tag], "said": g["said"].most_common(1)[0][0], "count": len(g["raw"])})
        if g["kind"][tag]:
            e["kind"] = g["kind"][tag]
        # Only where every raw row of the group is one: a command that moves a shared checkout too is not.
        if g["scratch"] == {True}:
            e["scratch"] = True
        kept = sorted(k for k in g["level"] if k)
        if kept:
            e["kept"] = "; ".join(kept)
        f.write(json.dumps(e) + "\n")
        mapping[cid] = g["raw"]
json.dump(mapping, open(os.path.join(WORK, "cand-map.json"), "w"))
print("candidates", dict(n), "from raw rows", sum(len(v) for v in mapping.values()), "; groups with mixed labels", mixed)
print("stand ins", len(S.STAND), "; kept words", len(S.KEPT), "; repositories", len(S.REPOS), "; owners the list does not hold", len(S.ORG))
with open(os.path.join(WORK, "kept-words.txt"), "w") as f:
    for w, k in sorted(S.KEPT.items(), key=lambda x: -x[1]):
        f.write(f"{k}\t{w}\n")
