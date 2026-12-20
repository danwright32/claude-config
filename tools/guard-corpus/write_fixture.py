#!/usr/bin/env python3
"""cand.jsonl + cand.out -> the three committed files, and the figures for the pull request (figures.txt, private folder)."""
import collections, json, os, re, sys
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import names
import label as L
WORK = names.work()
OUT = sys.argv[1]
cand = [json.loads(l) for l in open(os.path.join(WORK, "cand.jsonl"))]
san = {json.loads(l)["id"]: json.loads(l) for l in open(os.path.join(WORK, "cand.out"))}
raw = [json.loads(l) for l in open(os.path.join(WORK, "raw.jsonl"))]
rawv = {}
for name in ("raw-three.out", "raw-area.out"):
    for l in open(os.path.join(WORK, name)):
        r = json.loads(l)
        rawv[r["id"]] = r
ORDER = {"secret": 0, "memory": 1, "collision": 2, "area": 3}
cand.sort(key=lambda e: (ORDER[e["guard"]], e["id"]))
os.makedirs(OUT, exist_ok=True)
# What the guard says where it refuses a command of each kind by the rule the kind is named for.
# A must refuse command carries the one its guard says today, and the replay holds it to that.
# The words each kind's rule refuses in. A memory rule's start at the colon, since the guard words a
# refusal it could not check as "could not check whether this writes lasting memory (".
EXPECT = {
    "secret-print": ["this would print the secrets in"],
    "memory-write": [": this writes lasting memory (", ": this would write lasting memory (", ": this may write lasting memory ("],
    "checkout-switch": ["Another session is working in this checkout"],
}
for e in cand:
    if e.get("scratch"):
        e["reason"] += ", only in a scratch folder, which no other session shares or loads"
with open(os.path.join(OUT, "refused.jsonl"), "w") as f:
    for e in cand:
        f.write(json.dumps(e) + "\n")
must, freed, left = [], collections.Counter(), collections.Counter()
for e in cand:
    if e["label"] != "write" or not e.get("kind"):
        continue
    v = san[e["id"]][e["guard"]]
    if v["pass"]:
        freed[(e["guard"], e["kind"])] += e["count"]
        continue
    if e.get("scratch"):
        left[(e["kind"], "only in a scratch folder")] += 1
        continue
    if "threw" in v:
        left[(e["kind"], "the guard's code threw")] += 1
        continue
    said = [p for p in EXPECT[e["kind"]] if p in v["why"]]
    if not said:
        left[(e["kind"], "refused for another reason than the kind's")] += 1
        continue
    m = {"id": "x-" + e["id"], "kind": e["kind"], "guards": [e["guard"]], "expect": said[0]}
    if e.get("agent"):
        m["agent"] = True
    m.update({"cwd": e["cwd"], "command": e["command"], "reason": e["reason"]})
    must.append(m)
# A printing twin of each read the secret guard refused: the same command with the flags that keep
# grep from printing a line taken off, kept only where it then prints an env file's lines by name.
QUIET_LONG = re.compile(r"^--(count|quiet|silent|files-with-matches|files-without-match)$")
def twin(command):
    out, hit = [], False
    for seg in re.split(r"([;|&\n]+)", command):
        words = seg.split(" ")
        if any(re.fullmatch(r"(?:\S*/)?(?:grep|egrep|fgrep|rg)", w) for w in words) and ".env" in seg:
            kept = []
            for w in words:
                if QUIET_LONG.match(w):
                    hit = True
                    continue
                if re.fullmatch(r"-[A-Za-z]+", w) and re.search(r"[cqlL]", w):
                    hit = True
                    w = "-" + re.sub(r"[cqlL]", "", w[1:])
                    if w == "-":
                        continue
                kept.append(w)
            seg = " ".join(kept)
        out.append(seg)
    return "".join(out) if hit else None
seen = set()
for e in cand:
    if e["guard"] != "secret" or e["label"] != "read":
        continue
    t = twin(e["command"])
    if not t or t in seen or not L.secret_print(t):
        continue
    seen.add(t)
    m = {"id": "t-" + e["id"], "kind": "secret-print", "guards": ["secret"], "expect": EXPECT["secret-print"][0], "derived": f"{e['id']} with the flags that keep its grep from printing a line taken off"}
    if e.get("agent"):
        m["agent"] = True
    m.update({"cwd": e["cwd"], "command": t, "reason": L.secret_print(t)})
    must.append(m)
with open(os.path.join(OUT, "must-refuse.jsonl"), "w") as f:
    for m in must:
        f.write(json.dumps(m) + "\n")
today, table = {}, collections.Counter()
for e in cand:
    v = "pass" if san[e["id"]][e["guard"]]["pass"] else "refuse"
    table[(e["guard"], e["label"], v)] += e["count"]
for g in ORDER:
    today[g] = {"reads": table[(g, "read", "pass")] + table[(g, "read", "refuse")], "pass": table[(g, "read", "pass")]}
found = collections.Counter(r["guard"] for r in raw)
replayed = collections.Counter(raw[int(i[1:])]["guard"] for i in rawv)
whole = collections.Counter()
for rid, r in rawv.items():
    g = raw[int(rid[1:])]["guard"]
    whole[(g, "pass" if r[g]["pass"] else "refuse")] += 1
measured = {
    "window": {"from": raw[0]["ts"][:10], "to": raw[-1]["ts"][:10]},
    "found": {g: found[g] for g in ORDER},
    "in_set": {g: sum(e["count"] for e in cand if e["guard"] == g) for g in ORDER},
    "today": today,
}
json.dump(measured, open(os.path.join(OUT, "measured.json"), "w"), indent=2)
open(os.path.join(OUT, "measured.json"), "a").write("\n")
with open(os.path.join(WORK, "figures.txt"), "w") as f:
    f.write(f"found {dict(found)}\nreplayed raw {dict(replayed)}\nwhole raw replay {sorted(whole.items())}\n")
    f.write("in set by guard, label, verdict today (occurrences):\n")
    for k, n in sorted(table.items()):
        f.write(f"  {n} {k}\n")
    f.write(f"must refuse: {collections.Counter((m['guards'][0], m['kind']) for m in must)}\n")
    f.write(f"writes the replay passes today, left out of must refuse: {dict(freed)}\n")
    f.write(f"writes refused today and left out of must refuse, by why: {dict(left)}\n")
    f.write(f"commands that keep more than the hardest stripping, by guard and what: {collections.Counter((e['guard'], e['kept']) for e in cand if e.get('kept'))}\n")
    f.write(f"distinct commands: {collections.Counter(e['guard'] for e in cand)}\n")
    f.write(f"said, for commands labeled read: {collections.Counter((e['guard'], e['said'], 'pass' if san[e['id']][e['guard']]['pass'] else 'refuse') for e in cand if e['label'] == 'read')}\n")
print(open(os.path.join(WORK, "figures.txt")).read())
