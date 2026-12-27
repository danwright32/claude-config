#!/usr/bin/env python3
"""Refit a drafts gate cost row's line from main's runs (claude-config#5135).

    python3 tools/gate-cost-refit.py <starting commit> [<row>]

Reads main's proved trees from the starting commit on, the same way the walk over main's runs in
tools/ci-cold-cost-streak.sh does: each commit's tree, the run that left its green-tree-<tree>
record, and that run's part-cost-rows and part-cold-cost records, each run's share of its limit read
by tools/gate-cost-rows.py's own reader. For the row named, or every row, it prints each run's share
newest first with the middle of the nine from it back, the middle of the last nine, the median and
one run's sd over the whole window, and the line the fit written above ROW_LINES gives: that middle
plus 3.29 times 1.25 of the sd over 3. The sd is the whole window's, since runs close together share
a runner's load. Every commit in the window that changed the gate's code is named with the files it
changed there, as a bar between the runs that hold it and those that do not, with each side's
median, so a reader sees where the readings split and can choose a later start. It prints and never
edits ROW_LINES: a line is Dan's to set.

A row gets no fitted line where it has fewer than RUNS readings, is held both ways, is a control
held past its limit (its line is fixed by rule), or has budget readings taken against a yardstick
beside readings that were not, which are two different measures.

The caller gives the starting commit (the issue's recommended answer): which files count as code a
row reads differs by row, so the command names what changed rather than choosing where to start.
The gate's code is counted as the gate counts it when it asks whether a change touched it.

From the environment: REFIT_REF, the ref read as main (default origin/main, so fetch first, and
the first line says which commit it was); REFIT_REPO, owner/name on GitHub (default the origin
remote); REFIT_GH, the gh to run (default gh); REFIT_GIT_DIR, the checkout read (default the one
holding this file). Every gh call goes through the GitHub allowance helper (gh_allowance.py,
#4841); a stop there ends the walk with exit 75 and fits nothing from a part of the window.

Exit 0 once a row is printed, 1 where no run in the window read the row asked for (or any row), 2 on
a usage error or a starting commit that is not on main.
"""
import importlib.util
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("gate_cost_rows", os.path.join(HERE, "gate-cost-rows.py"))
rows = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(rows)

# The gate's own code, as the gate counts it when it asks whether a change touched it (untouched()
# in payload/hooks/lib/slack-drafts-gate-cost-harness.sh): its two files and its lib folder.
GATE_CODE = ("payload/hooks/slack-drafts-only-gate.sh", "payload/hooks/slack_drafts_only_gate.py", "payload/hooks/lib/")
# The fit written above ROW_LINES for rows whose runs make one window: the middle of nine plus 3.29
# times 1.25 of one run's sd over 3, the scatter of a middle of nine under a normal curve.
FIT_Z, FIT_SCATTER = 3.29, 1.25


def git(args):
    """git's answer in the checkout read, or None where git refused."""
    where = os.environ.get("REFIT_GIT_DIR") or os.path.join(HERE, "..")
    env = dict(os.environ, TZ="America/New_York")
    p = subprocess.run(["git", "-C", where] + args, capture_output=True, text=True, env=env, errors="replace")
    return p.stdout if p.returncode == 0 else None


def repo_name():
    named = os.environ.get("REFIT_REPO")
    if named:
        return named
    url = (git(["remote", "get-url", "origin"]) or "").strip()
    m = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$", url)
    return m.group(1) if m else None


def gate_changes(since, head):
    """{sha: (date in ET, subject, files of the gate's code it changed)} after since, up to head, or
    None where git could not list them."""
    log = git(["log", "--first-parent", "--date=format-local:%Y-%m-%d %H:%M", "--format=%x00%H%x09%cd%x09%s",
               "--name-only", "%s..%s" % (since, head), "--"] + list(GATE_CODE))
    if log is None:
        return None
    changes, cur = {}, None
    for l in log.splitlines():
        if l.startswith("\0"):
            sha, date, subject = l[1:].split("\t", 2)
            cur = changes[sha] = (date, subject, [])
        elif l.strip() and cur is not None:
            cur[2].append(l.strip())
    return changes


def run_rows(run_id, repo, gh_run, work):
    """{case: (share, held, mark)} for a run, or a sentence saying why it has none."""
    d = os.path.join(work, run_id)
    got = gh_run(["run", "download", run_id, "-R", repo, "-p", "part-cost-rows-*", "-p", "part-cold-cost-*", "-D", d])
    # A run hands its cold row back in both records, so a line is read once.
    text, seen = [], set()
    for root, _, files in sorted(os.walk(d)):
        for f in sorted(files):
            if f in ("cost-rows.txt", "cold-cost.txt"):
                with open(os.path.join(root, f), errors="replace") as fh:
                    for l in fh.read().splitlines():
                        if l not in seen:
                            seen.add(l)
                            text.append(l)
    if not text:
        return "run %s handed back no cost record%s" % (run_id, "" if got.returncode == 0 else " (%s)" % (got.stderr or "").strip()[:200])
    return rows.run_shares("\n".join(text), "run %s" % run_id) or "run %s's records held no cost line" % run_id


def walk(since, head, repo, gh_run):
    """(commits [(sha, subject)], runs [(sha, run id, {case: (share, held, mark)})], skipped [(sha,
    why)]) for main from head back to since, newest first, or None where git could not list them.
    gh_run(args) answers as gh_allowance.run does, so a test hands in a stand in."""
    listed = git(["log", "--first-parent", "--format=%H%x09%T%x09%s", "%s..%s" % (since, head)])
    first = git(["log", "-1", "--format=%H%x09%T%x09%s", since])
    if listed is None or first is None:
        return None
    commits = [l.split("\t", 2) for l in (listed + first).splitlines() if l.count("\t") >= 2]
    runs, skipped, trees, by_run = [], [], set(), {}
    work = tempfile.mkdtemp(prefix="gate-cost-refit.")
    try:
        for sha, tree, _ in commits:
            # Two commits holding one tree were proved by one run, read once, for the newer.
            if tree in trees:
                skipped.append((sha, "its tree was read already for a newer commit"))
                continue
            trees.add(tree)
            got = gh_run(["api", "repos/%s/actions/artifacts?name=green-tree-%s&per_page=20" % (repo, tree)])
            try:
                arts = json.loads(got.stdout) if got.returncode == 0 else None
            except ValueError:
                arts = None
            if not isinstance(arts, dict):
                skipped.append((sha, "the search for its tree's green record failed"))
                continue
            live = sorted((a for a in arts.get("artifacts") or [] if not a.get("expired")), key=lambda a: a.get("created_at", ""))
            run_id = str((live[-1].get("workflow_run") or {}).get("id", "")) if live else ""
            if not run_id.isdigit():
                skipped.append((sha, "no live green record of its tree (its run failed, is still running, or the record expired)"))
                continue
            if run_id not in by_run:
                by_run[run_id] = run_rows(run_id, repo, gh_run, work)
            if isinstance(by_run[run_id], str):
                skipped.append((sha, by_run[run_id]))
                continue
            runs.append((sha, run_id, by_run[run_id]))
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return [(s, subj) for s, _, subj in commits], runs, skipped


def median_text(values):
    return "%.3f" % statistics.median(values) if values else "-"


def row_lines(case, commits, changes, runs):
    """The lines printed for one row."""
    order = {sha: i for i, (sha, _) in enumerate(commits)}
    mine = [(sha, rid, got[case]) for sha, rid, got in runs if case in got]
    read = [v for _, _, v in mine if v[0] != "unfilled"]
    shares = [float(v[0]) for v in read]
    helds = {v[1] for _, _, v in mine}
    held = next(iter(helds)) if len(helds) == 1 else None
    runs_n = rows.RUNS
    # The middle of the nine readings from each run back, where nine are left.
    middle = {i: sorted(shares[i:i + runs_n])[(runs_n + 1) // 2 - 1] for i in range(len(shares) - runs_n + 1)}
    out = ["%s, held %s its limit, its line now %.3f" % (case, held or "both ways", rows.line(case, held or "within")),
           "  %-10s  %-15s  %-5s  %s" % ("commit", "run", "share", "middle of nine from here back")]
    # Runs and changes in main's order, newest first: a change sits under its own commit's run,
    # which holds it, and over every older run, which does not.
    events = sorted([(order[sha], 0, sha, rid, v) for sha, rid, v in mine]
                    + [(order[sha], 1, sha, None, None) for sha in changes if sha in order])
    k, segments, count = 0, [], []
    for _, kind, sha, rid, v in events:
        if kind == 1:
            date, subject, files = changes[sha]
            out.append("  ---- %s changed the gate's code (%s ET, %s: %s): the runs above hold it, those below do not"
                       % (sha[:10], date, subject, ", ".join(files)))
            segments.append((sha, count))
            count = []
            continue
        if v[0] == "unfilled":
            out.append("  %-10s  %-15s  unfilled, its cache never filled, so not read" % (sha[:10], "run " + rid))
            continue
        mark = "  yardstick" if len(v) > 2 and v[2] == rows.YARDSTICK else ""
        out.append("  %-10s  %-15s  %.3f  %s%s" % (sha[:10], "run " + rid, shares[k], "%.3f" % middle[k] if k in middle else "-", mark))
        count.append(shares[k])
        k += 1
    if segments:
        parts = ["since %s: %d runs, median %s" % (s[:10], len(c), median_text(c)) for s, c in segments]
        parts.append("before %s: %d runs, median %s" % (segments[-1][0][:10], len(count), median_text(count)))
        out.append("  medians between the gate's changes, newest first:")
        out += ["    " + p for p in parts]
    marked = sum(1 for v in read if len(v) > 2 and v[2] == rows.YARDSTICK)
    if held is None:
        out.append("  %s is held within its limit in some runs and past it in others, so no line is fitted" % case)
    elif held == "past":
        out.append("  %s is a control held to read past its limit, whose line is %.3f by rule, so no line is fitted" % (case, rows.LINE["past"]))
    elif 0 < marked < len(read):
        out.append("  %s: %d of its runs were read against a yardstick and %d were not, two different measures, so no line is fitted; start the window where every run carries one"
                   % (case, marked, len(read) - marked))
    elif len(read) < runs_n:
        out.append("  %s: only %d runs had a reading, fewer than the %d a middle needs, so no line is fitted" % (case, len(read), runs_n))
    else:
        sd = statistics.stdev(shares)
        out.append("  middle of the last %d: %.3f; median of all %d: %.3f; one run's sd over all %d: %.4f"
                   % (runs_n, middle[0], len(shares), statistics.median(shares), len(shares), sd))
        out.append("  fitted line: %.3f + %.2f x %.2f x %.4f / 3 = %.3f, against its line now of %.3f"
                   % (middle[0], FIT_Z, FIT_SCATTER, sd, middle[0] + FIT_Z * FIT_SCATTER * sd / 3, rows.line(case, held)))
    return out


def allowance_gh():
    """gh through the GitHub allowance helper; a stop ends the walk with its exit, fitting nothing."""
    sys.path.insert(0, os.path.join(HERE, "..", "payload", "hooks", "lib"))
    import gh_allowance
    exe = os.environ.get("REFIT_GH") or None

    def run(args):
        try:
            return gh_allowance.run(args, exe=exe, errors="replace", stdin=subprocess.DEVNULL)
        except gh_allowance.Stopped:
            print("refit: the walk over main's runs stopped part way, so no line is fitted from it", file=sys.stderr)
            gh_allowance.stop_exit("the refit walk over main's runs")
    return run


def refit(since, case=None, gh_run=None):
    ref = os.environ.get("REFIT_REF", "origin/main")
    head = (git(["rev-parse", "--verify", "--quiet", ref + "^{commit}"]) or "").strip()
    if not head:
        print("refit: %s could not be read as main; fetch it first" % ref, file=sys.stderr)
        return 2
    full = (git(["rev-parse", "--verify", "--quiet", since + "^{commit}"]) or "").strip()
    if not full or git(["merge-base", "--is-ancestor", full, head]) is None:
        print("refit: %s is not a commit on main (%s at %s)" % (since, ref, head[:10]), file=sys.stderr)
        return 2
    repo = repo_name()
    if not repo:
        print("refit: no repository was named (REFIT_REPO) and origin names none on GitHub", file=sys.stderr)
        return 2
    walked = walk(full, head, repo, gh_run or allowance_gh())
    if walked is None:
        print("refit: git could not list main from %s to %s" % (full[:10], ref), file=sys.stderr)
        return 2
    commits, runs, skipped = walked
    changes = gate_changes(full, head)
    if changes is None:
        print("refit: git could not list the changes to the gate's code from %s to %s, so where the readings split is unknown"
              % (full[:10], ref), file=sys.stderr)
        return 2
    print("main read as %s at %s, from %s (%s) on: %d commits, %d runs with cost rows, %d skipped"
          % (ref, head[:10], full[:10], commits[-1][1] if commits else "", len(commits), len(runs), len(skipped)))
    for sha, why in skipped:
        print("  skipped %s: %s" % (sha[:10], why))
    if changes:
        print("The gate's code (%s) changed in the window at:" % ", ".join(GATE_CODE))
        for sha, _ in commits:
            if sha in changes:
                date, subject, files = changes[sha]
                print("  %s %s ET %s (%s)" % (sha[:10], date, subject, ", ".join(files)))
    else:
        print("The gate's code (%s) did not change in the window after %s." % (", ".join(GATE_CODE), full[:10]))
    cases = sorted({c for _, _, got in runs for c in got})
    if case is not None:
        if case not in cases:
            print("%s: no run in the window read it" % case)
            return 1
        cases = [case]
    if not cases:
        print("No run in the window handed back a cost row.")
        return 1
    for c in cases:
        print()
        print("\n".join(row_lines(c, commits, changes, runs)))
    return 0


def main(argv):
    if len(argv) in (1, 2) and not argv[0].startswith("-"):
        return refit(*argv)
    print("usage: gate-cost-refit.py <starting commit> [<row>]; see the docstring", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
