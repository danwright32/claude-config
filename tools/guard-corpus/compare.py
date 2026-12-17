#!/usr/bin/env python3
"""Does each stripped command get the verdict its raw rows got? Reads cand.jsonl, cand.out and the
replay of the raw rows, and prints a tally. A verdict is that the guard passed the command, that
its code threw, or the kind of thing it said in refusing (rows.verdict), so a command refused for
another kind of reason than its original counts as differing. Exit 1 where a command's own guard
differs, with the ids in cand-bad.json in the work folder."""
import sys
import collections, json, os
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import names
WORK = names.work()
import rows as R
raw = R.replayed(WORK, "raw-three.out", "raw-area.out")
cand = {json.loads(l)["id"]: json.loads(l) for l in open(os.path.join(WORK, "cand.jsonl"))}
san = R.replayed(WORK, "cand.out")
mapping = json.load(open(os.path.join(WORK, "cand-map.json")))
tally = collections.Counter()
bad = collections.defaultdict(list)
for cid, rids in mapping.items():
    for g in R.GUARDS:
        was = {R.verdict(g, raw[r][g]) for r in rids if g in raw[r] and "gaps" not in raw[r][g]}
        if not was or g not in san[cid] or "gaps" in san[cid][g]:
            continue
        own = "own" if cand[cid]["guard"] == g else "other"
        if len(was) > 1:
            tally[(own, g, "raw rows disagree")] += 1
            bad[(own, g)].append(cid)
        elif R.verdict(g, san[cid][g]) in was:
            tally[(own, g, "same")] += 1
        else:
            tally[(own, g, "differs")] += 1
            bad[(own, g)].append(cid)
for k, n in sorted(tally.items()):
    print(n, k)
for k, ids in sorted(bad.items()):
    print(k, " ".join(ids[:60]))
json.dump({f"{a}:{b}": v for (a, b), v in bad.items()}, open(os.path.join(WORK, "cand-bad.json"), "w"))
sys.exit(1 if any(own == "own" for own, _ in bad) else 0)
