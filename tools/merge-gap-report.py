#!/usr/bin/env python3
"""merge-gap-report.py: where the gap between two merges goes, in every repository the merge helper
merges in (claude-config#4769, which absorbed #4366). Read only: it reads GitHub and this Mac's
timings lines, and writes nothing but its own cache.

  merge-gap-report.py fetch  --cache <folder> [--repo owner/name ...] [--days 60] [--now <ISO time>]
  merge-gap-report.py report --cache <folder> [--timings <folder>] [--days 60] [--windows 4]
                             [--now <ISO time>] [--json] [--anonymous]

fetch lists each repository's merged pull requests in the window (one GraphQL search per stretch of
at most a week, so no search reaches GitHub's 1,000 result cap) and prices each through
payload/hooks/lib/merge-ahead.sh price --keep, the one pricing rule the spending brake also uses,
which leaves that pull request's runs and jobs in the cache. A pull request already in the cache is
not read again. With no --repo, the repositories are the ones this Mac's merge helper has merged in:
the folders of its turn queue and of its timings lines.

report reads only the cache and the timings lines. For each repository and each of --windows equal
windows of the last --days days it gives:
  - the gaps between consecutive merges, the share under 20 minutes and their median;
  - the busy gaps, those starting at a merge when two or more pull requests were waiting. A pull
    request counts as waiting from when it was opened until it merged, so one opened early and
    worked on for hours counts as waiting all that while: the count is an upper bound;
  - each busy gap split into before its merged head's first run (the turn, settling and the update),
    the runner queue (the longest any job of that head's runs waited for a runner), CI, and after
    CI to the merge (the poll, the lessons review, gates and the merge call), with the part of the
    last spent waiting for an approval given after CI. The four parts tile the gap;
  - the same busy gaps from the helper's timings lines where one exists for that merge;
  - how often the squash commit's tree equals the merged head's tree (when it does, a tree built
    ahead on that head is the tree main gets);
  - main runs that failed on a merge whose own head passed;
  - the median runner queue of the merged heads' runs and the median and mean price in minutes;
and, over every timings line, how many settle waits followed a retaken turn. Medians and their
spread over the windows are given, since one window's figure cannot be told from noise (L395). A
window with no figure says so, never zero (L98).
"""
import argparse
import datetime as dt
import glob
import json
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MERGE_AHEAD = os.path.join(HERE, "..", "payload", "hooks", "lib", "merge-ahead.sh")
PARTS = ("before", "queue", "ci", "after", "approval")


def iso(s):
    return int(dt.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc).timestamp())


def isostr(t):
    return dt.datetime.fromtimestamp(t, dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def median(xs):
    xs = [x for x in xs if x is not None]
    if not xs:
        return None
    m = statistics.median(xs)
    return int(m) if m == int(m) else round(m, 1)


def die(msg):
    print("merge-gap-report: " + msg, file=sys.stderr)
    sys.exit(1)


def busy_at(prs, i):
    """Whether the gap ending at merge i (prs sorted by merge) began with two or more waiting."""
    prev = iso(prs[i - 1]["mergedAt"])
    return sum(1 for k, q in enumerate(prs) if k != i - 1 and iso(q["createdAt"]) <= prev < iso(q["mergedAt"])) >= 2


def cache_dir(cache, repo):
    return os.path.join(cache, repo.replace("/", "__"))


# --- fetch ----------------------------------------------------------------------------------------

QUERY = """query($q: String!, $after: String) {
  search(query: $q, type: ISSUE, first: 50, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes { ... on PullRequest {
      number createdAt mergedAt headRefOid
      commits(last: 1) { nodes { commit { oid tree { oid } } } }
      mergeCommit { oid tree { oid } }
      reviews(states: APPROVED, last: 1) { nodes { submittedAt } }
    } }
  }
}"""


def gh_json(args):
    p = subprocess.run(["gh"] + args, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if p.returncode != 0:
        die("gh %s failed: %s" % (" ".join(args[:3]), (p.stderr or p.stdout).strip()[:300]))
    return json.loads(p.stdout)


def default_repos():
    home = os.path.expanduser("~/.claude/state")
    found = set()
    for d in glob.glob(os.path.join(home, "merge-turns", "*", "*")):
        if os.path.isdir(d):
            found.add("/".join(d.split(os.sep)[-2:]))
    tdir = os.environ.get("MWR_TIMINGS_DIR") or os.path.join(home, "merge-timings")
    for f in glob.glob(os.path.join(tdir, "*", "*.jsonl")):
        found.add(f.split(os.sep)[-2] + "/" + os.path.basename(f)[:-6])
    return sorted(found)


def fetch(a):
    now = iso(a.now) if a.now else dt.datetime.now(dt.timezone.utc).timestamp()
    start = now - a.days * 86400
    repos = a.repo or default_repos()
    if not repos:
        die("no repository given, and this Mac's merge helper has merged in none")
    for repo in repos:
        d = cache_dir(a.cache, repo)
        os.makedirs(d, exist_ok=True)
        prs = {}
        t = start
        while t < now:
            u = min(t + 7 * 86400, now)
            q = "repo:%s is:pr is:merged merged:%s..%s" % (repo, isostr(t), isostr(u))
            after = None
            while True:
                args = ["api", "graphql", "-f", "query=" + QUERY, "-f", "q=" + q]
                if after:
                    args += ["-f", "after=" + after]
                res = gh_json(args)["data"]["search"]
                for n in res["nodes"]:
                    if not n or not n.get("mergedAt"):
                        continue
                    last = (n.get("commits") or {}).get("nodes") or []
                    head_tree = last[0]["commit"]["tree"]["oid"] if last and last[0]["commit"]["oid"] == n["headRefOid"] else None
                    mc = n.get("mergeCommit") or {}
                    rv = (n.get("reviews") or {}).get("nodes") or []
                    prs[n["number"]] = {
                        "number": n["number"], "createdAt": n["createdAt"], "mergedAt": n["mergedAt"],
                        "headRefOid": n["headRefOid"], "headTree": head_tree,
                        "mergeTree": (mc.get("tree") or {}).get("oid"),
                        "approvedAt": rv[0]["submittedAt"] if rv else None,
                    }
                if not res["pageInfo"]["hasNextPage"]:
                    break
                after = res["pageInfo"]["endCursor"]
            t = u
        with open(os.path.join(d, "prs.json"), "w") as f:
            json.dump(sorted(prs.values(), key=lambda p: p["mergedAt"]), f)
        priced = failed = 0
        order = sorted(prs.values(), key=lambda p: p["mergedAt"])
        if a.price == "busy":
            # Each pull request costs GitHub several reads, so by default only those ending a busy
            # gap, the ones the split needs, are priced. The spend baseline needs --price all.
            wanted = {order[i]["number"] for i in range(1, len(order)) if busy_at(order, i)}
        else:
            wanted = set(prs)
        for n in sorted(wanted):
            pd = os.path.join(d, "pr-%d" % n)
            if os.path.exists(os.path.join(pd, "price.txt")):
                continue
            p = subprocess.run(["bash", MERGE_AHEAD, "price", repo, str(n), "--keep", pd],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL)
            if p.returncode == 0 and p.stdout.startswith("priced "):
                with open(os.path.join(pd, "price.txt"), "w") as f:
                    f.write(p.stdout)
                priced += 1
            else:
                failed += 1
                print("merge-gap-report: %s#%d not priced: %s" % (repo, n, (p.stdout + p.stderr).strip()[:300]), file=sys.stderr)
        print("%s: %d merged pull requests, %d to price, %d priced now, %d could not be" % (repo, len(prs), len(wanted), priced, failed))


# --- report ---------------------------------------------------------------------------------------

def load_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def pr_detail(d, p):
    """The merged head's runs and jobs, main's runs, and the price, from the cache."""
    pd = os.path.join(d, "pr-%d" % p["number"])
    runs = load_json(os.path.join(pd, "runs.json"), [])
    out = {"head_runs": [], "main_runs": [], "minutes": None, "unsure": 0, "queue": None,
           "created": None, "done": None, "head_green": False}
    for r in runs:
        if r.get("part") == "main":
            out["main_runs"].append(r)
        elif r.get("head_sha") == p["headRefOid"]:
            out["head_runs"].append(r)
            if r.get("conclusion") == "success":
                out["head_green"] = True
    waits, dones, made = [], [], []
    for r in out["head_runs"]:
        made.append(iso(r["created_at"]))
        for j in load_json(os.path.join(pd, "jobs-%s.json" % r["id"]), {}).get("jobs", []):
            if j.get("created_at") and j.get("started_at"):
                waits.append(iso(j["started_at"]) - iso(j["created_at"]))
            if j.get("completed_at"):
                dones.append(iso(j["completed_at"]))
    out["created"] = min(made) if made else None
    out["queue"] = max(waits) if waits else None
    out["done"] = max(dones) if dones else None
    try:
        with open(os.path.join(pd, "price.txt")) as f:
            fields = dict(x.split("=", 1) for x in f.read().split()[1:] if "=" in x)
        out["minutes"] = int(fields["minutes"])
        out["unsure"] = int(fields.get("unsure", 0)) + int(fields.get("unpriced", 0))
    except (OSError, KeyError, ValueError):
        pass
    return out


def split_gap(prev, t, det, approved):
    """The gap from prev to t, before, queue, CI and after: four parts that add up to it."""
    gap = t - prev
    if det["created"] is None or det["done"] is None:
        return None
    before = min(max(det["created"] - prev, 0), gap)
    start = max(det["created"], prev)
    queue = min(max((det["queue"] or 0) - max(prev - det["created"], 0), 0), gap - before)
    ci = min(max(min(det["done"], t) - start - queue, 0), gap - before - queue)
    after = gap - before - queue - ci
    ci_end = max(det["done"], prev)
    approval = 0
    if approved is not None and approved > ci_end:
        approval = min(approved, t) - ci_end
    return {"before": before, "queue": queue, "ci": ci, "after": after, "approval": approval}


def read_timings(folder, repo):
    lines = []
    if not folder:
        return lines
    for f in glob.glob(os.path.join(folder, repo.split("/")[0], repo.split("/")[1] + ".jsonl")):
        with open(f) as fh:
            for raw in fh:
                try:
                    o = json.loads(raw)
                except ValueError:
                    continue
                if o.get("repo") == repo:
                    lines.append(o)
    return lines


def settle_after_retake(lines):
    """Settle waits after a turn taken back once lost, and after a turn taken from the line (the
    first turn taken after any wait in line, when the holder ahead has usually just merged)."""
    waits = after = retook = after_line = waited = 0
    for o in lines:
        turns = sorted(x.get("taken", 0) for x in o.get("turns", []))
        retake_at = turns[1] if len(turns) > 1 else None
        line_at = turns[0] if turns and turns[0] > 0 else None
        retook += retake_at is not None
        waited += line_at is not None
        for s in o.get("settles", []):
            waits += 1
            after += retake_at is not None and s.get("at", 0) >= retake_at
            after_line += line_at is not None and s.get("at", 0) >= line_at
    return {"lines": len(lines), "settle_waits": waits, "after_retake": after, "runs_retook": retook,
            "after_line_wait": after_line, "runs_waited": waited}


def report_repo(d, repo, timings, now, days, windows):
    prs = sorted(load_json(os.path.join(d, "prs.json"), []), key=lambda p: p["mergedAt"])
    start = now - days * 86400
    prs = [p for p in prs if start <= iso(p["mergedAt"]) <= now]
    det = {p["number"]: pr_detail(d, p) for p in prs}
    tl = read_timings(timings, repo)
    merged_lines = {o["pr"]: o for o in tl if o.get("merged")}
    width = days * 86400 / windows
    out = []
    for w in range(windows):
        lo, hi = start + w * width, start + (w + 1) * width
        inw = [i for i, p in enumerate(prs) if lo <= iso(p["mergedAt"]) < hi or (w == windows - 1 and iso(p["mergedAt"]) == hi)]
        gaps, busy, splits, tparts, polls = [], [], [], [], []
        for i in inw:
            if i == 0:
                continue
            prev, t = iso(prs[i - 1]["mergedAt"]), iso(prs[i]["mergedAt"])
            gaps.append(t - prev)
            if not busy_at(prs, i):
                continue
            busy.append(t - prev)
            p = prs[i]
            s = split_gap(prev, t, det[p["number"]], iso(p["approvedAt"]) if p.get("approvedAt") else None)
            if s:
                splits.append(s)
            line = merged_lines.get(p["number"])
            if line and line.get("head") == p["headRefOid"]:
                tparts.append(line.get("parts", {}))
                polls.append(line.get("poll"))
        tree_known = [p for p in (prs[i] for i in inw) if p.get("headTree") and p.get("mergeTree")]
        mains_red = sum(1 for i in inw if det[prs[i]["number"]]["head_green"]
                        and any(r.get("conclusion") == "failure" for r in det[prs[i]["number"]]["main_runs"]))
        minutes = [det[prs[i]["number"]]["minutes"] for i in inw if det[prs[i]["number"]]["minutes"] is not None]
        keys = sorted({k for tp in tparts for k in tp})
        out.append({
            "from": isostr(lo), "to": isostr(hi), "merges": len(inw), "gaps": len(gaps),
            "under_20": round(100 * sum(1 for g in gaps if g < 1200) / len(gaps)) if gaps else None,
            "median_gap": median(gaps), "busy_gaps": len(busy), "median_busy_gap": median(busy),
            "split": {k: median([s[k] for s in splits]) for k in PARTS}, "split_n": len(splits),
            "timings_n": len(tparts), "timing_parts": {k: median([tp.get(k) for tp in tparts]) for k in keys},
            "poll": median(polls),
            "tree_equal": {"equal": sum(1 for p in tree_known if p["headTree"] == p["mergeTree"]), "of": len(tree_known)},
            "main_red_after_green": mains_red,
            "queue_median": median([det[prs[i]["number"]]["queue"] for i in inw]),
            "minutes_median": median(minutes),
            "minutes_mean": round(statistics.mean(minutes), 1) if minutes else None,
            "priced": len(minutes),
            "priced_unsure": sum(det[prs[i]["number"]]["unsure"] for i in inw),
        })
    spread = {}
    for k in ("median_gap", "median_busy_gap", "under_20", "queue_median", "minutes_median"):
        vals = [x[k] for x in out if x[k] is not None]
        spread[k] = {"min": min(vals), "max": max(vals), "windows": len(vals)} if vals else None
    for k in PARTS:
        vals = [x["split"][k] for x in out if x["split"][k] is not None]
        spread["split_" + k] = {"min": min(vals), "max": max(vals), "windows": len(vals)} if vals else None
    return {"repo": repo, "windows": out, "spread": spread, "settle_after_retake": settle_after_retake(tl)}


def mins(s):
    if s is None:
        return "none"
    s = int(round(s))
    return "%dm %02ds" % (s // 60, s % 60)


def text(res):
    lines = []
    for r in res["repos"]:
        lines.append("%s" % r["repo"])
        for i, w in enumerate(r["windows"]):
            head = "  window %d of %d, %s to %s:" % (i + 1, len(r["windows"]), w["from"][:10], w["to"][:10])
            if not w["merges"]:
                lines.append(head + " no merges")
                continue
            lines.append(head + " %d merges, %d gaps, %s%% under 20 min, median gap %s" % (
                w["merges"], w["gaps"], "none" if w["under_20"] is None else w["under_20"], mins(w["median_gap"])))
            lines.append("    busy gaps (2+ waiting): %d, median %s; split (median, %d split): before run %s, queue %s, CI %s, after CI %s (approval %s)" % (
                w["busy_gaps"], mins(w["median_busy_gap"]), w["split_n"], mins(w["split"]["before"]), mins(w["split"]["queue"]),
                mins(w["split"]["ci"]), mins(w["split"]["after"]), mins(w["split"]["approval"])))
            if w["timings_n"]:
                lines.append("    from %d timings lines: %s; poll %s" % (
                    w["timings_n"], ", ".join("%s %s" % (k, mins(v)) for k, v in w["timing_parts"].items() if v), mins(w["poll"])))
            lines.append("    squash tree equals head tree: %d of %d; main red after its head passed: %d; runner queue median %s; price per merged pull request: median %s, mean %s minutes over %d (jobs unpriced or priced on a guess: %d)" % (
                w["tree_equal"]["equal"], w["tree_equal"]["of"], w["main_red_after_green"], mins(w["queue_median"]),
                w["minutes_median"], w["minutes_mean"], w["priced"], w["priced_unsure"]))
        for k, v in r["spread"].items():
            if v:
                shown = "%s to %s" % (v["min"], v["max"]) if k in ("under_20", "minutes_median") else "%s to %s" % (mins(v["min"]), mins(v["max"]))
                lines.append("  spread of %s over %d windows: %s" % (k, v["windows"], shown))
        s = r["settle_after_retake"]
        lines.append("  timings lines: %d; settle waits %d, %d after a retaken turn (%d runs retook one), %d after a turn taken from the line (%d runs took one)" % (
            s["lines"], s["settle_waits"], s["after_retake"], s["runs_retook"], s["after_line_wait"], s["runs_waited"]))
    return "\n".join(lines)


def report(a):
    now = iso(a.now) if a.now else dt.datetime.now(dt.timezone.utc).timestamp()
    dirs = sorted(x for x in glob.glob(os.path.join(a.cache, "*")) if os.path.isfile(os.path.join(x, "prs.json")))
    if not dirs:
        die("no repository in the cache %s: run fetch first" % a.cache)
    res = {"now": isostr(now), "days": a.days, "windows": a.windows, "repos": []}
    for i, d in enumerate(dirs):
        repo = os.path.basename(d).replace("__", "/", 1)
        r = report_repo(d, repo, a.timings, now, a.days, a.windows)
        if a.anonymous:
            r["repo"] = "repository " + chr(ord("A") + i)
        res["repos"].append(r)
    print(json.dumps(res, indent=1) if a.json else text(res))


def main():
    ap = argparse.ArgumentParser(description="Where the gap between merges goes (claude-config#4769).")
    sub = ap.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("fetch")
    f.add_argument("--cache", required=True)
    f.add_argument("--repo", action="append")
    f.add_argument("--days", type=int, default=60)
    f.add_argument("--now")
    f.add_argument("--price", choices=("busy", "all"), default="busy")
    r = sub.add_parser("report")
    r.add_argument("--cache", required=True)
    r.add_argument("--timings", default=os.environ.get("MWR_TIMINGS_DIR") or os.path.expanduser("~/.claude/state/merge-timings"))
    r.add_argument("--days", type=int, default=60)
    r.add_argument("--windows", type=int, default=4)
    r.add_argument("--now")
    r.add_argument("--json", action="store_true")
    r.add_argument("--anonymous", action="store_true")
    a = ap.parse_args()
    if a.cmd == "fetch":
        fetch(a)
    else:
        if a.windows < 1 or a.days < 1:
            die("--days and --windows must be at least 1")
        report(a)


if __name__ == "__main__":
    main()
