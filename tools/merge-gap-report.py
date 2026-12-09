#!/usr/bin/env python3
"""merge-gap-report.py: where the gap between two merges goes, in every repository the merge helper
merges in (claude-config#4769, which absorbed #4366). Read only: it reads GitHub and this Mac's
timings lines, and writes nothing but its own cache.

  merge-gap-report.py fetch  [--cache <folder>] [--repo owner/name ...] [--days 60] [--now <ISO time>]
                             [--price busy|all]
  merge-gap-report.py report [--cache <folder>] [--timings <folder>] [--days 60] [--windows 4]
                             [--now <ISO time>] [--json] [--anonymous]

The cache defaults to ~/.claude/state/merge-gap-cache, which is never synced: it holds the names of
every repository priced, work ones included, so it must not sit in a checkout or a synced folder.

fetch lists each repository's merged pull requests in the window (one GraphQL search per stretch of
at most a week, so no search reaches GitHub's 1,000 result cap), adds them to those already in the
cache, records the span it read in fetched.json, and prices each wanted pull request through
payload/hooks/lib/merge-ahead.sh price --keep, the one pricing rule the spending brake is to use,
which leaves that pull request's runs and jobs in the cache. A whole price is kept and never read
again. A price read while a job was still running is a floor, so it is kept apart and read again by
the next fetch. fetch exits 3 when a pricing it wanted could not be read, after saying which. With
no --repo, the repositories are the ones this Mac's merge helper has merged in: the folders of its
turn queue and of its timings lines.

report reads only the cache and the timings lines. For each repository and each of --windows equal
windows of the last --days days it gives (a window outside every span fetched says so, and nothing
else, rather than reading as a window with no merges):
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
  - main runs that failed on a merge whose own head passed, out of the pull requests whose runs
    were read (only priced ones are);
  - the median runner queue of the merged heads' runs and the median and mean price in minutes,
    over whole prices only, with how many were left out as floors and how many wanted a price and
    have none;
and, over every timings line, how many settle waits followed a retaken turn, with any line that
could not be read counted. Medians and their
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
import tempfile
from zoneinfo import ZoneInfo

HERE = os.path.dirname(os.path.abspath(__file__))
# The pricer can be swapped only so the suite can answer with a price read mid run.
MERGE_AHEAD = os.environ.get("MERGE_GAP_REPORT_PRICER") or os.path.join(HERE, "..", "payload", "hooks", "lib", "merge-ahead.sh")
DEFAULT_CACHE = os.path.expanduser("~/.claude/state/merge-gap-cache")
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
    p = subprocess.run(["gh"] + args, capture_output=True, text=True, encoding="utf-8", errors="replace",
                       stdin=subprocess.DEVNULL)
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


def join_spans(spans):
    """Spans as [from, to] ISO pairs, sorted, with any that touch or overlap joined."""
    out = []
    for lo, hi in sorted((iso(x), iso(y)) for x, y in spans):
        if out and lo <= out[-1][1]:
            out[-1][1] = max(out[-1][1], hi)
        else:
            out.append([lo, hi])
    return [[isostr(lo), isostr(hi)] for lo, hi in out]


def price_fields(text):
    return dict(x.split("=", 1) for x in text.split()[1:] if "=" in x)


def whole_price(path):
    """Whether the price kept at path is whole: read with every job finished."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return int(price_fields(f.read()).get("unpriced", "1")) == 0
    except (OSError, ValueError):
        return False


def fetch(a):
    now = int(iso(a.now) if a.now else dt.datetime.now(dt.timezone.utc).timestamp())
    start = now - a.days * 86400
    repos = a.repo or default_repos()
    if not repos:
        die("no repository given, and this Mac's merge helper has merged in none")
    any_failed = False
    for repo in repos:
        d = cache_dir(a.cache, repo)
        os.makedirs(d, exist_ok=True)
        prs = {p["number"]: p for p in load_cache_json(os.path.join(d, "prs.json"), [])}
        meta = load_cache_json(os.path.join(d, "fetched.json"), {})
        got = set()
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
                    got.add(n["number"])
                if not res["pageInfo"]["hasNextPage"]:
                    break
                after = res["pageInfo"]["endCursor"]
            t = u
        order = sorted(prs.values(), key=lambda p: p["mergedAt"])
        write_json(os.path.join(d, "prs.json"), order)
        # The span is recorded only once its pull requests are saved, so a span on record was read.
        span = [[isostr(start), isostr(now)]]
        meta["ranges"] = join_spans(meta.get("ranges", []) + span)
        meta["priced_all"] = join_spans(meta.get("priced_all", []) + (span if a.price == "all" else []))
        meta.pop("price", None)
        write_json(os.path.join(d, "fetched.json"), meta)
        priced = failed = partial = 0
        if a.price == "busy":
            # Each pull request costs GitHub several reads, so by default only those ending a busy
            # gap, the ones the split needs, are priced. The spend baseline needs --price all.
            wanted = {order[i]["number"] for i in range(1, len(order)) if order[i]["number"] in got and busy_at(order, i)}
        else:
            wanted = set(got)
        for n in sorted(wanted):
            pd = os.path.join(d, "pr-%d" % n)
            if whole_price(os.path.join(pd, "price.txt")):
                continue
            p = subprocess.run(["bash", MERGE_AHEAD, "price", repo, str(n), "--keep", pd],
                               capture_output=True, text=True, encoding="utf-8", errors="replace",
                               stdin=subprocess.DEVNULL)
            if p.returncode == 0 and p.stdout.startswith("priced "):
                try:
                    whole = int(price_fields(p.stdout).get("unpriced", "1")) == 0
                except ValueError:
                    whole = False
                # A floor is kept apart, never as the price, so the next fetch reads it again.
                name, gone = ("price.txt", "price-partial.txt") if whole else ("price-partial.txt", "price.txt")
                os.makedirs(pd, exist_ok=True)
                with open(os.path.join(pd, name), "w", encoding="utf-8", errors="strict") as f:
                    f.write(p.stdout)
                if os.path.exists(os.path.join(pd, gone)):
                    os.remove(os.path.join(pd, gone))
                if whole:
                    priced += 1
                else:
                    partial += 1
            else:
                failed += 1
                print("merge-gap-report: %s#%d not priced: %s" % (repo, n, (p.stdout + p.stderr).strip()[:300]), file=sys.stderr)
        print("%s: %d merged pull requests fetched, %d to price, %d priced now, %d priced while a run was still going (fetch again later to price them whole), not priced %d of %d" % (
            repo, len(got), len(wanted), priced, partial, failed, len(wanted)))
        any_failed = any_failed or failed > 0
    if any_failed:
        sys.exit(3)


# --- report ---------------------------------------------------------------------------------------

def load_json(path, default):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def load_cache_json(path, default):
    """prs.json or fetched.json. Missing is the default; present but unreadable stops the run, since
    read as empty it would make every span on record look fetched with no merges."""
    if not os.path.exists(path):
        return default
    try:
        with open(path, encoding="utf-8", errors="strict") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        die("%s could not be read (%s). It is left as it is: move it aside and fetch again." % (path, str(e)[:200]))


def write_json(path, obj):
    """Written whole or not at all: to a file beside it, then renamed over it."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix="." + os.path.basename(path) + ".", suffix=".part")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", errors="strict") as f:
            json.dump(obj, f)
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise


def pr_detail(d, p):
    """The merged head's runs and jobs, main's runs, and the price, from the cache."""
    pd = os.path.join(d, "pr-%d" % p["number"])
    runs = load_json(os.path.join(pd, "runs.json"), None)
    # Most pull requests are never priced, so their runs were never read: unknown, not empty.
    runs_read = isinstance(runs, list)
    runs = runs if runs_read else []
    out = {"runs_read": runs_read, "head_runs": [], "main_runs": [], "minutes": None, "unsure": 0,
           "partial": False, "queue": None, "created": None, "done": None, "head_green": False}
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
        with open(os.path.join(pd, "price.txt"), encoding="utf-8", errors="replace") as f:
            fields = price_fields(f.read())
        # A price read with a job still running is a floor (a cache from before fetch kept these
        # apart can hold one here), so it is counted apart and never in the median or mean.
        if int(fields.get("unpriced", 0)) > 0:
            out["partial"] = True
        else:
            out["minutes"] = int(fields["minutes"])
            out["unsure"] = int(fields.get("unsure", 0))
    except (OSError, KeyError, ValueError):
        out["partial"] = os.path.exists(os.path.join(pd, "price-partial.txt"))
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
    """The repository's timings lines, and how many could not be read (a line two runs ending
    together tore, or a full disk cut short)."""
    lines, bad = [], 0
    if not folder:
        return lines, bad
    for f in glob.glob(os.path.join(folder, repo.split("/")[0], repo.split("/")[1] + ".jsonl")):
        with open(f, "rb") as fh:
            for raw in fh:
                if not raw.strip():
                    continue
                try:
                    # A byte that is not UTF-8 makes the line unreadable, never the report.
                    o = json.loads(raw.decode("utf-8", errors="strict"))
                except ValueError:  # UnicodeDecodeError is a ValueError
                    bad += 1
                    continue
                if not isinstance(o, dict):
                    bad += 1
                elif o.get("repo") == repo:
                    lines.append(o)
    return lines, bad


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
    prs = sorted(load_cache_json(os.path.join(d, "prs.json"), []), key=lambda p: p["mergedAt"])
    start = now - days * 86400
    prs = [p for p in prs if start <= iso(p["mergedAt"]) <= now]
    det = {p["number"]: pr_detail(d, p) for p in prs}
    tl, bad = read_timings(timings, repo)
    merged_lines = {o.get("pr"): o for o in tl if o.get("merged")}
    meta = load_cache_json(os.path.join(d, "fetched.json"), {})
    spans = [(iso(x), iso(y)) for x, y in meta.get("ranges", [])]
    # A cache from before the mode was kept per span held one mode for every span.
    all_spans = [(iso(x), iso(y)) for x, y in meta.get("priced_all", meta.get("ranges", []) if meta.get("price") == "all" else [])]
    width = days * 86400 / windows
    out = []
    for w in range(windows):
        lo, hi = start + w * width, start + (w + 1) * width
        price_all = any(x <= lo and hi <= y for x, y in all_spans)
        if not any(x <= lo and hi <= y for x, y in spans):
            # Never fetched, or only in part: its figures would read as a quiet window (L171).
            held = "; ".join("%s to %s" % (et(x), et(y)) for x, y in meta.get("ranges", []))
            out.append({"from": isostr(lo), "to": isostr(hi), "fetched": False, "merges": None,
                        "held": held or None})
            continue
        inw = [i for i, p in enumerate(prs) if lo <= iso(p["mergedAt"]) < hi or (w == windows - 1 and iso(p["mergedAt"]) == hi)]
        gaps, busy, splits, tparts, polls = [], [], [], [], []
        unmeasured = 0
        wanted = set(prs[i]["number"] for i in inw) if price_all else set()
        for i in inw:
            if i == 0:
                continue
            prev, t = iso(prs[i - 1]["mergedAt"]), iso(prs[i]["mergedAt"])
            # With a hole never fetched between the two, the merge before this one is unknown.
            if not any(x <= prev and t <= y for x, y in spans):
                unmeasured += 1
                continue
            gaps.append(t - prev)
            if not busy_at(prs, i):
                continue
            busy.append(t - prev)
            p = prs[i]
            wanted.add(p["number"])
            s = split_gap(prev, t, det[p["number"]], iso(p["approvedAt"]) if p.get("approvedAt") else None)
            if s:
                splits.append(s)
            line = merged_lines.get(p["number"])
            if line and line.get("head") == p["headRefOid"]:
                tparts.append(line.get("parts", {}))
                polls.append(line.get("poll"))
        tree_known = [p for p in (prs[i] for i in inw) if p.get("headTree") and p.get("mergeTree")]
        read = [det[prs[i]["number"]] for i in inw if det[prs[i]["number"]]["runs_read"]]
        mains_red = sum(1 for x in read if x["head_green"]
                        and any(r.get("conclusion") == "failure" for r in x["main_runs"])) if read else None
        minutes = [det[prs[i]["number"]]["minutes"] for i in inw if det[prs[i]["number"]]["minutes"] is not None]
        keys = sorted({k for tp in tparts for k in tp})
        out.append({
            "from": isostr(lo), "to": isostr(hi), "fetched": True, "merges": len(inw), "gaps": len(gaps), "gaps_unmeasured": unmeasured,
            "under_20": round(100 * sum(1 for g in gaps if g < 1200) / len(gaps)) if gaps else None,
            "median_gap": median(gaps), "busy_gaps": len(busy), "median_busy_gap": median(busy),
            "split": {k: median([s[k] for s in splits]) for k in PARTS}, "split_n": len(splits),
            "timings_n": len(tparts), "timing_parts": {k: median([tp.get(k) for tp in tparts]) for k in keys},
            "poll": median(polls),
            "tree_equal": {"equal": sum(1 for p in tree_known if p["headTree"] == p["mergeTree"]), "of": len(tree_known)},
            "main_red_after_green": mains_red, "main_red_read": len(read),
            "queue_median": median([det[prs[i]["number"]]["queue"] for i in inw]),
            "minutes_median": median(minutes),
            "minutes_mean": round(statistics.mean(minutes), 1) if minutes else None,
            "priced": len(minutes),
            "priced_unsure": sum(det[prs[i]["number"]]["unsure"] for i in inw),
            "price_partial": sum(1 for i in inw if det[prs[i]["number"]]["partial"]),
            "price_wanted": len(wanted),
            "price_missing": sum(1 for n in wanted if det[n]["minutes"] is None and not det[n]["partial"]),
        })
    spread = {}
    done = [x for x in out if x["fetched"]]
    for k in ("median_gap", "median_busy_gap", "under_20", "queue_median", "minutes_median"):
        vals = [x[k] for x in done if x[k] is not None]
        spread[k] = {"min": min(vals), "max": max(vals), "windows": len(vals)} if vals else None
    for k in PARTS:
        vals = [x["split"][k] for x in done if x["split"][k] is not None]
        spread["split_" + k] = {"min": min(vals), "max": max(vals), "windows": len(vals)} if vals else None
    sr = settle_after_retake(tl)
    sr["unreadable"] = bad
    return {"repo": repo, "windows": out, "spread": spread, "settle_after_retake": sr}


def mins(s):
    if s is None:
        return "none"
    s = int(round(s))
    return "%dm %02ds" % (s // 60, s % 60)


def num(x):
    return "none" if x is None else str(x)


def et(s):
    """An ISO UTC time as Dan reads it, in US Eastern time."""
    t = dt.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc)
    return t.astimezone(ZoneInfo("America/New_York")).strftime("%Y-%m-%d %H:%M ET")


def text(res):
    c = res["covered"]
    lines = ["merge gap report covering %s to %s, in %d windows%s" % (
        et(c["from"]), et(c["to"]), res["windows"],
        " (ending where the latest fetch ended, not now: run fetch for anything newer)" if res["now_capped"] else "")]
    for r in res["repos"]:
        lines.append("%s" % r["repo"])
        for i, w in enumerate(r["windows"]):
            head = "  window %d of %d, %s to %s:" % (i + 1, len(r["windows"]), et(w["from"]), et(w["to"]))
            if not w["fetched"]:
                lines.append(head + " not fetched (%s)" % (
                    "the cache holds " + w["held"] if w["held"] else "the cache records no fetched span: run fetch again"))
                continue
            if not w["merges"]:
                lines.append(head + " no merges")
                continue
            lines.append(head + " %d merges, %d gaps%s, %s%% under 20 min, median gap %s" % (
                w["merges"], w["gaps"],
                " (%d gap%s not measured, previous merge not fetched)" % (w["gaps_unmeasured"], "" if w["gaps_unmeasured"] == 1 else "s") if w["gaps_unmeasured"] else "",
                "none" if w["under_20"] is None else w["under_20"], mins(w["median_gap"])))
            lines.append("    busy gaps (2+ waiting): %d, median %s; split (median, %d split): before run %s, queue %s, CI %s, after CI %s (approval %s)" % (
                w["busy_gaps"], mins(w["median_busy_gap"]), w["split_n"], mins(w["split"]["before"]), mins(w["split"]["queue"]),
                mins(w["split"]["ci"]), mins(w["split"]["after"]), mins(w["split"]["approval"])))
            if w["timings_n"]:
                lines.append("    from %d timings lines: %s; poll %s" % (
                    w["timings_n"], ", ".join("%s %s" % (k, mins(v)) for k, v in w["timing_parts"].items() if v), mins(w["poll"])))
            lines.append("    squash tree equals head tree: %d of %d; main red after its head passed: %s; runner queue median %s; price per merged pull request: median %s, mean %s minutes over %d whole prices (%d left out, priced while a run was still going; jobs priced on a guess: %d); not priced %d of %d wanted" % (
                w["tree_equal"]["equal"], w["tree_equal"]["of"],
                "not measured" if w["main_red_after_green"] is None else "%d of %d read" % (w["main_red_after_green"], w["main_red_read"]),
                mins(w["queue_median"]),
                num(w["minutes_median"]), num(w["minutes_mean"]), w["priced"], w["price_partial"], w["priced_unsure"],
                w["price_missing"], w["price_wanted"]))
        for k, v in r["spread"].items():
            if v:
                shown = "%s to %s" % (v["min"], v["max"]) if k in ("under_20", "minutes_median") else "%s to %s" % (mins(v["min"]), mins(v["max"]))
                lines.append("  spread of %s over %d windows: %s" % (k, v["windows"], shown))
        s = r["settle_after_retake"]
        lines.append("  timings lines: %d (%d unreadable, left out); settle waits %d, %d after a retaken turn (%d runs retook one), %d after a turn taken from the line (%d runs took one)" % (
            s["lines"], s["unreadable"], s["settle_waits"], s["after_retake"], s["runs_retook"], s["after_line_wait"], s["runs_waited"]))
    return "\n".join(lines)


def report(a):
    dirs = sorted(x for x in glob.glob(os.path.join(a.cache, "*")) if os.path.isfile(os.path.join(x, "prs.json")))
    if not dirs:
        die("no repository in the cache %s: run fetch first" % a.cache)
    capped = False
    if a.now:
        now = iso(a.now)
    else:
        # Run after a fetch, the clock is past every span fetched, which would leave the newest
        # window not fetched; it ends at the latest fetch instead, and says so.
        now = int(dt.datetime.now(dt.timezone.utc).timestamp())
        ends = [iso(s[1]) for d in dirs for s in load_cache_json(os.path.join(d, "fetched.json"), {}).get("ranges", [])]
        if ends and max(ends) < now:
            now, capped = max(ends), True
    res = {"now": isostr(now), "now_capped": capped, "days": a.days, "windows": a.windows,
           "covered": {"from": isostr(now - a.days * 86400), "to": isostr(now)}, "repos": []}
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
    f.add_argument("--cache", default=DEFAULT_CACHE, help="default %(default)s, never synced")
    f.add_argument("--repo", action="append")
    f.add_argument("--days", type=int, default=60)
    f.add_argument("--now")
    f.add_argument("--price", choices=("busy", "all"), default="busy")
    r = sub.add_parser("report")
    r.add_argument("--cache", default=DEFAULT_CACHE, help="default %(default)s")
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
