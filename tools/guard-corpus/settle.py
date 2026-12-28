#!/usr/bin/env python3
"""Find the least each command must keep for its own guard to give it the verdict its original got.

  settle.py start   every chosen command stripped hardest (no word of a long run, only the guards'
                    names in a path), written to try.jsonl
  settle.py next    reads try.out, the replay of try.jsonl, settles each command whose verdict held
                    on the least text, and writes the next try.jsonl for the rest

Run `next` after each replay until it prints "settled". levels.json then says, for each raw row,
what sanitize.clean is told: which long runs keep the public vocabulary, and how much a path keeps.

The order a command is tried in, each step only for a command the step before did not settle:
  1. nothing kept;
  2. paths widened, one long run kept, or both, or every long run kept: of those that hold the
     verdict, the one that leaves the fewest words;
  3. where every long run had to be kept, each run taken back out by itself;
  4. every run that could be taken out by itself, taken out together;
  5. the lines of the runs still kept taken out a share at a time, first half of them, then smaller
     shares, until taking out any one line more loses the verdict.
A command no step settles keeps everything the public vocabulary allows, and is listed. A line is
the least that is kept: a kept line holds every word of it the public vocabulary allows.
"""
import collections, json, os, re, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import names
WORK = names.work()
import rows as R
import sanitize as S

HOME = names.HOME
SINGLES = 12        # a command of more long runs than this has only its longest tried one at a time
ROUNDS = 80         # a command still losing lines after this many replays keeps what it has reached
STATE = os.path.join(WORK, "settle.json")
raw = R.raw(WORK)
chosen = R.chosen(WORK, raw)
was = R.replayed(WORK, "raw-three.out", "raw-area.out")
for _, r in chosen:
    S.learn(r["command"])
    S.learn(r.get("cwd") or HOME)


def stripped(r, cand):
    return S.clean(r.get("cwd") or HOME, (), cand["paths"]), S.clean(r["command"], cand["soft"], cand["paths"])


def soft_of(lines):
    """Kept lines, as [run, line] pairs -> what clean takes."""
    by = collections.OrderedDict()
    for run, line in lines:
        by.setdefault(run, []).append(line)
    return [[run, got] for run, got in by.items()]


def shares(lines, n):
    """The kept lines with each of n even shares taken out in turn."""
    size, extra = divmod(len(lines), n)
    out, at = [], 0
    for i in range(n):
        end = at + size + (i < extra)
        out.append(lines[:at] + lines[end:])
        at = end
    return out


def to_lines(r, st):
    """Settled on whole runs: start taking lines out of them, or finish where there is one line."""
    text = S.prepare(r["command"])
    spans = S.runs(text)
    soft = st["choice"]["soft"]
    runs_kept = range(len(spans)) if soft == "all" else soft
    lines = [[i, j] for i in runs_kept for j, line in enumerate(text[spans[i][0]:spans[i][1]].split("\n")) if re.search(r"[A-Za-z]{3,}", line)]
    if len(lines) < 2:
        st.update(stage="done", held=True, cands=[])
        return False
    paths = st["choice"]["paths"]
    # The first candidate is every line with a word in it, which a kept run differs from only by
    # the figures of its other lines: it must hold before any line is taken out.
    st.update(stage=5, lines=lines, n=2, rounds=0, cands=[{"soft": soft_of(l), "paths": paths} for l in [lines] + shares(lines, 2)])
    return True


def kept(text):
    """How many words of three letters or more a stripped command still holds."""
    return len(re.findall(r"(?<![A-Za-z0-9])[A-Za-z]{3,}(?![A-Za-z0-9])", text))


def write_try(state):
    n = 0
    with open(os.path.join(WORK, "try.jsonl"), "w") as f:
        for rid, r in chosen:
            for i, cand in enumerate(state[rid].get("cands", [])):
                cwd, command = stripped(r, cand)
                e = {"id": f"{rid}~{i}", "guard": r["guard"], "cwd": cwd, "command": command}
                if r.get("agent"):
                    e["agent"] = True
                f.write(json.dumps(e) + "\n")
                n += 1
    json.dump(state, open(STATE, "w"))
    return n


if sys.argv[1:] == ["start"]:
    state = {}
    for rid, r in chosen:
        spans = S.runs(S.prepare(r["command"]))
        text = S.prepare(r["command"])
        state[rid] = {"sizes": [len(re.findall(r"[A-Za-z]{3,}", text[a:b])) for a, b in spans], "stage": 1, "cands": [{"soft": [], "paths": 2}]}
    print("round 1:", write_try(state), "commands to replay")
    sys.exit(0)
if sys.argv[1:] != ["next"]:
    sys.exit("usage: settle.py start | settle.py next")

state = json.load(open(STATE))
got = R.replayed(WORK, "try.out")
pending = 0
for rid, r in chosen:
    st = state[rid]
    if st["stage"] == "done":
        continue
    g = r["guard"]
    want = R.verdict(g, was[rid][g])
    holds = [i for i, c in enumerate(st["cands"]) if f"{rid}~{i}" in got and "gaps" not in got[f"{rid}~{i}"][g] and R.verdict(g, got[f"{rid}~{i}"][g]) == want]
    k = len(st["sizes"])
    if st["stage"] == 1:
        if holds:
            st.update(stage="done", choice=st["cands"][0], held=True, cands=[])
            continue
        longest = sorted(range(k), key=lambda i: -st["sizes"][i])[:SINGLES]
        softs = [[]] + [[i] for i in sorted(longest)] + (["all"] if k > 1 else [])
        st.update(stage=2, cands=[{"soft": s, "paths": p} for p in (2, 1, 0) for s in softs if (s, p) != ([], 2)])
    elif st["stage"] == 2:
        if not holds:
            st.update(stage="done", choice={"soft": "all", "paths": 0}, held=False, cands=[])
            continue
        best = min(holds, key=lambda i: (kept(stripped(r, st["cands"][i])[1]), i))
        choice = st["cands"][best]
        if choice["soft"] == "all" and 1 < k <= 2 * SINGLES:
            st.update(stage=3, choice=choice, cands=[{"soft": [i for i in range(k) if i != j], "paths": choice["paths"]} for j in range(k)])
        else:
            st.update(choice=choice)
            if not to_lines(r, st):
                continue
    elif st["stage"] == 3:
        out = [j for j in range(k) if j in holds]
        if len(out) > 1:
            st.update(stage=4, out=out, cands=[{"soft": [i for i in range(k) if i not in out], "paths": st["choice"]["paths"]}])
        else:
            if out:
                st.update(choice=st["cands"][out[0]])
            if not to_lines(r, st):
                continue
    elif st["stage"] == 4:
        if holds:
            choice = st["cands"][0]
        else:
            # Taken out together they lose the verdict, so only the longest of them is taken out.
            j = max(st["out"], key=lambda i: st["sizes"][i])
            choice = {"soft": [i for i in range(k) if i != j], "paths": st["choice"]["paths"]}
        st.update(choice=choice)
        if not to_lines(r, st):
            continue
    elif st["stage"] == 5:
        first = st["rounds"] == 0
        if first and 0 not in holds:
            # The figures of a line with no word hold the verdict, so the runs stay whole.
            st.update(stage="done", held=True, cands=[])
            continue
        lines, n, paths = st["lines"], st["n"], st["choice"]["paths"]
        took = [i - first for i in holds if i >= first]
        if took:
            best = min(took, key=lambda i: (kept(stripped(r, st["cands"][i + first])[1]), i))
            lines = shares(lines, n)[best]
            n = max(n - 1, 2)
        elif n >= len(lines):
            n = 0
        else:
            n = min(2 * n, len(lines))
        st.update(lines=lines, n=n, rounds=st["rounds"] + 1, choice={"soft": soft_of(lines), "paths": paths})
        if n == 0 or len(lines) < 2 or st["rounds"] >= ROUNDS:
            st.update(stage="done", held=True, cands=[])
            continue
        st["n"] = n = min(n, len(lines))
        st["cands"] = [{"soft": soft_of(l), "paths": paths} for l in shares(lines, n)]
    pending += 1

if pending:
    print("next round:", write_try(state), "commands to replay, for", pending, "rows not settled")
    sys.exit(0)
json.dump(state, open(STATE, "w"))
levels = {rid: {"soft": state[rid]["choice"]["soft"], "paths": state[rid]["choice"]["paths"], "held": state[rid]["held"]} for rid, _ in chosen}
json.dump(levels, open(os.path.join(WORK, "levels.json"), "w"))
tally = collections.Counter()
for rid, r in chosen:
    c = levels[rid]
    runs = "no long run kept" if c["soft"] == [] else "every long run kept" if c["soft"] == "all" else "some lines of a long run kept" if all(isinstance(x, list) for x in c["soft"]) else "some long runs kept"
    tally[(r["guard"], runs, ("the guards' names", "the guards' own words", "the public vocabulary")[2 - c["paths"]] + " in paths", "verdict held" if c["held"] else "VERDICT NOT HELD")] += 1
print("settled", len(chosen), "rows")
for key, n in sorted(tally.items()):
    print(" ", n, key)
