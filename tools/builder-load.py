#!/usr/bin/env python3
"""Starting load and growth of subagent runs by agent type, from their own transcripts (claude-config#3389).

    python3 -I tools/builder-load.py --since ISO_UTC [--until ISO_UTC] [--root DIR] [--runs]
    python3 -I tools/builder-load.py --since type [--before-days N]

'--since type' starts the window at the first run of type builder on record under --root, printed on
a BUILDER_FIRST_RUN line; with '--before-days N' it measures the N days before that instead (the
other arm, when too few general purpose runs came after). It never reads the builder type file's
time: the sync rewrites that file whenever it renders it anew, so its time is the latest rewrite. The
first builder run is taken as the start only when a run of another type is on record before it (so
older transcripts are not simply gone) and no run before it whose type or start cannot be read could
be an earlier builder run. Otherwise it prints START NOT KNOWN with the reason and the --since to
pass to measure the runs on record anyway, measures nothing and exits 1; with no builder run on
record it prints NO BUILDER RUN and exits 1.

Read only. Reads <root>/<project>/<session>/subagents/agent-*.jsonl (root default
~/.claude/projects) and the agent-*.meta.json beside each, whose agentType names the run's type; a
measured run with no readable type is counted as untyped on the FILES line and reported as
"(untyped)", so the two agree. A run in the window with no requests is counted on the FILES line
as in_window_no_requests only, and a transcript that cannot be read or decoded, or read again for
the hand check, as unreadable. A line that is not a JSON object, or has a field of a shape the tool
does not read, is skipped; a meta file that is not a JSON object leaves the run untyped. Text nested
too deep to parse counts as not a JSON object.
Prints only counts, tokens, types, models and dates: never a path, a project name (claude-config
excepted, the rest printed as other-1, other-2 and so on), a session id or any transcript text.
Exits 1 when no run in the window was measured, so an empty report is never read as zero. An error
of a kind not foreseen ends the run with one line naming only its kind on standard error, a last
line on standard output beginning STOPPED that says the report is not whole, and exit 2. A run
whose first request names no model is reported under the model "(no model)".

Needs Python 3.11 or newer, the first whose datetime reads a time ending in Z. On an older one it
prints one line on standard error naming the version needed and the version found, and exits 3,
before reading any argument or file: run there, every run would fall outside the window.

A run belongs to the window when its first timestamped line falls in it, from --since inclusive to
--until exclusive, compared as instants: a Z or an offset on either side is honored, and a time
with neither is read as UTC. Requests are counted once per message.id, the last line's usage
winning; '<synthetic>' lines are not requests. A request's tokens are input + cache read + cache
write. The starting load is the tokens of the first request whose tokens are above zero.

Types are printed most runs first, then by name; a type's models by name; its runs in the order they
started, runs starting at the same instant ordered by the row printed for them, then by the first
line the hand check reads, then by the transcript's path under --root, which is never printed. No
printed order depends on how a folder is listed, so the report is the same on every machine.

Growth checks, per run:
- payload: the first tool call that touches a file under payload/ (Read, Edit, Write, MultiEdit,
  NotebookEdit, Grep or Glob naming such a path, or a shell command naming payload/ other than a git object path
  'rev:payload/'). The jump is the next request's tokens minus this request's.
- claude_md: the first tool call that reads a CLAUDE.md outside payload/ (Read naming it, or a
  shell command naming CLAUDE.md). Same jump.
- reload: an 'instructions' attachment after the run's first request (rule files loaded mid run).
Outcome: a SubagentHandback call; 'context line' in the hand back text or the last text written;
the context notice ('past the context line') among the run's attachments.
"""
import sys

# Checked before anything else is imported or read: below 3.11 a time ending in Z, as Claude Code
# writes every time, does not parse, so every run would count as outside the window and the report
# would read as an honest empty one.
if sys.version_info < (3, 11):
    sys.stderr.write("builder-load: needs Python 3.11 or newer, and this is Python %d.%d.%d\n"
                     % tuple(sys.version_info[:3]))
    sys.exit(3)

import argparse  # noqa: E402
import datetime  # noqa: E402
import json  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import statistics  # noqa: E402
from collections import Counter, defaultdict  # noqa: E402

sys.dont_write_bytecode = True   # no cache left in the hooks lib (#2600)
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "payload", "hooks", "lib"))
import context_size  # noqa: E402
import transcript_records  # noqa: E402

BASH_PAYLOAD = re.compile(r"(?<![:\w/.-])(?:[\w./~-]*/)?payload/")
FILE_TOOLS = ("Read", "Edit", "Write", "NotebookEdit", "MultiEdit")
STOPPED = re.compile(r"(stop\w*|hand\w* back)\s+(at|on reaching|near)\s+(the\s+|my\s+|its\s+)?context line")
# Work above the first request, judged at the hook's own line so the two never disagree.
LINE = context_size.DEFAULT_LINE
# The agent type whose first run on record starts the window of --since type.
BUILDER = "builder"
# What json raises for text that is not JSON: RecursionError, not ValueError, for nesting deeper than
# the interpreter's recursion limit.
NOT_JSON = (ValueError, RecursionError)
# The model printed for a run whose first request names none, so models still sort as text.
NO_MODEL = "(no model)"


def med(xs):
    return int(statistics.median(xs)) if xs else 0


class Malformed(Exception):
    """A transcript line with a field of a shape the tool does not read; the line is skipped."""


def count(v):
    """A token count as written, absent or empty read as 0."""
    if isinstance(v, (list, dict)):
        raise Malformed
    try:
        return int(v or 0)
    except (ValueError, OverflowError):
        raise Malformed


def instant(text):
    """A time as an instant: a Z or an offset is honored, and a time with neither is read as UTC."""
    t = datetime.datetime.fromisoformat(text)
    return t if t.tzinfo else t.replace(tzinfo=datetime.timezone.utc)


def text_of(v):
    return v if isinstance(v, str) else ""


def request(d, m):
    """(id, input, cache read, cache write, model) when the line is a request, else None."""
    if not isinstance(m, dict) or m.get("role") != "assistant" or m.get("model") == "<synthetic>":
        return None
    u = m.get("usage") or {}
    mid = m.get("id") or d.get("uuid")
    model = m.get("model")
    if not isinstance(u, dict) or isinstance(mid, (list, dict)) or not (model is None or isinstance(model, str)):
        raise Malformed
    return (mid, count(u.get("input_tokens")), count(u.get("cache_read_input_tokens")),
            count(u.get("cache_creation_input_tokens")), model)


def first_line_tokens(path):
    """The first assistant line's tokens, read again with no grouping or filtering, as a hand check
    of the figure read_run gives; None when the file cannot be read a second time."""
    try:
        with open(path) as fh:
            for line in fh:
                try:
                    d = json.loads(line)
                except NOT_JSON:
                    continue
                m = d.get("message") if isinstance(d, dict) else None
                if not (isinstance(m, dict) and m.get("role") == "assistant"):
                    continue
                u = m.get("usage") or {}
                try:
                    if not isinstance(u, dict):
                        raise Malformed
                    return sum(count(u.get(k)) for k in
                               ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"))
                except Malformed:
                    continue
    except (OSError, ValueError):
        return None
    return None


def touches_payload(name, inp):
    if not isinstance(inp, dict):
        return False
    if name in FILE_TOOLS:
        return "/payload/" in str(inp.get("file_path") or inp.get("notebook_path") or "")
    if name in ("Grep", "Glob"):
        # A Glob pattern is a path; a Grep pattern is a regular expression searched for, never a path.
        return "/payload/" in str(inp.get("path") or "") or (name == "Glob" and "payload/" in str(inp.get("pattern") or ""))
    if name == "Bash":
        return bool(BASH_PAYLOAD.search(str(inp.get("command") or "")))
    return False


def reads_claude_md(name, inp):
    if not isinstance(inp, dict):
        return False
    if name == "Read":
        fp = str(inp.get("file_path") or "")
        return fp.endswith("/CLAUDE.md") and "/payload/" not in fp
    if name == "Bash":
        c = str(inp.get("command") or "")
        return "CLAUDE.md" in c and "payload/CLAUDE.md" not in c
    return False


def read_run(path):
    order, usage = [], {}
    first_ts = None
    payload_at = claude_at = None
    edited = False
    handback_text = None
    last_text = ""
    notice = False
    brief_chars = None
    reload_after_first = 0
    with open(path) as fh:
        for line in fh:
            try:
                d = json.loads(line)
            except NOT_JSON:
                continue
            if not isinstance(d, dict):
                continue
            ts = d.get("timestamp")
            m = d.get("message")
            is_attachment = d.get("type") == "attachment"
            a = d.get("attachment") or {}
            # Every field is checked before any is used, so a skipped line leaves no partial trace.
            try:
                if not (ts is None or isinstance(ts, str)) or (is_attachment and not isinstance(a, dict)):
                    raise Malformed
                req = None if is_attachment else request(d, m)
            except Malformed:
                continue
            if ts:
                first_ts = first_ts or ts
            if is_attachment:
                if a.get("type") == "instructions" and order:
                    reload_after_first += 1
                if "Context line (claude-config#1960" in line or "past the context line" in line:
                    notice = True
                continue
            if isinstance(m, dict) and m.get("role") == "user" and brief_chars is None:
                c = m.get("content")
                if isinstance(c, str):
                    brief_chars = len(c)
                elif isinstance(c, list):
                    brief_chars = sum(len(text_of(b.get("text"))) for b in c if isinstance(b, dict) and b.get("type") == "text")
            if req is None:
                continue
            mid = req[0]
            if mid not in usage:
                order.append(mid)
            usage[mid] = req[1:]
            k = mid
            c = m.get("content")
            if isinstance(c, list):
                text = ""
                for b in c:
                    if not isinstance(b, dict):
                        continue
                    if b.get("type") == "tool_use":
                        name, inp = b.get("name"), b.get("input")
                        if payload_at is None and touches_payload(name, inp):
                            payload_at = k
                        if claude_at is None and reads_claude_md(name, inp):
                            claude_at = k
                        if name in ("Edit", "Write", "NotebookEdit", "MultiEdit"):
                            edited = True
                        if name == "SubagentHandback":
                            handback_text = json.dumps(inp)
                    elif b.get("type") == "text":
                        text += text_of(b.get("text"))
                if text.strip():
                    last_text = text
    kept = [i for i in order if sum(usage[i][:3]) > 0]
    pos = {mid: n for n, mid in enumerate(kept)}
    reqs = [usage[i] for i in kept]
    totals = [a + b + c for a, b, c, _ in reqs]

    def jump(mid):
        k = pos.get(mid)
        if k is None or k + 1 >= len(totals):
            return None
        return totals[k + 1] - totals[k]

    steps = [totals[i + 1] - totals[i] for i in range(len(totals) - 1)]
    return {
        "first_ts": first_ts, "reqs": reqs, "totals": totals,
        "payload_at": payload_at, "payload_jump": jump(payload_at),
        "claude_at": claude_at, "claude_jump": jump(claude_at), "edited": edited,
        "median_step": med(steps),
        "handback": handback_text is not None,
        "ctx_in_report": "context line" in ((handback_text or "") + " " + last_text).lower(),
        "stopped_at_line": bool(STOPPED.search(((handback_text or "") + " " + last_text).lower())),
        "notice": notice, "reload": reload_after_first,
        "model": (reqs[0][3] or NO_MODEL) if reqs else None,
        "brief_chars": brief_chars or 0,
    }


def meta_of(path):
    """The meta file beside a transcript as a dict, empty when it is missing or not a JSON object."""
    try:
        with open(path[: -len(".jsonl")] + ".meta.json") as fh:
            meta = json.load(fh)
    except (OSError,) + NOT_JSON:
        return {}
    return meta if isinstance(meta, dict) else {}


def stamp(t):
    """An instant as it is printed, in UTC to the millisecond, and as --since reads it back."""
    return t.astimezone(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def builder_start(scanned):
    """The start of --since type: the first builder run on record, or the line saying why there is none.

    The builder type file's own time is never used: the sync rewrites that file whenever it renders
    it anew, so its time is the latest rewrite, not when builders began. The first builder run is the
    start only when a run of another type is on record before it, so older transcripts are not simply
    gone, and when no run that could be a builder (one whose type, or start, cannot be read) is."""
    builders = [s for _, _, s, m in scanned if m.get("agentType") == BUILDER and s is not None]
    if not builders:
        return "NO BUILDER RUN: no run of type %s is on record, so there is no start to measure from" % BUILDER
    first = min(builders)

    def other_type(m):
        t = m.get("agentType")
        return isinstance(t, str) and t != BUILDER

    doubt = sum(1 for _, _, s, m in scanned if not other_type(m) and (s is None or s < first))
    anchored = any(other_type(m) and s is not None and s < first for _, _, s, m in scanned)
    again = "To measure the runs on record anyway, pass --since %s." % stamp(first)
    if not anchored:
        return ("START NOT KNOWN: no run of another type is on record before the first builder run (%s UTC), so "
                "builder runs from before it may have been removed with older transcripts. %s" % (stamp(first), again))
    if doubt:
        return ("START NOT KNOWN: %d run%s whose type or start cannot be read could be a builder run from before the "
                "first one on record (%s UTC). %s" % (doubt, "" if doubt == 1 else "s", stamp(first), again))
    return first


def main(argv):
    ap = argparse.ArgumentParser(
        formatter_class=argparse.RawDescriptionHelpFormatter,
        description="Starting load and growth of subagent runs by agent type. Needs Python 3.11 or newer.",
        epilog="exit codes:\n  0 runs measured\n  1 no run in the window measured, or with --since type no start that can be told\n"
               "  2 a bad argument, or an error not foreseen\n"
               "  3 Python older than 3.11, refused before anything is read")
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--since", required=True)
    ap.add_argument("--until", default="9999")
    ap.add_argument("--runs", action="store_true", help="also print one row per run (counts only)")
    ap.add_argument("--before-days", type=float, default=None,
                    help="with --since type: measure the N days BEFORE the first builder run on record instead")
    a = ap.parse_args(argv)
    from_type = a.since == "type"
    try:
        since_at = None if from_type else instant(a.since)
        until_at = datetime.datetime.max.replace(tzinfo=datetime.timezone.utc) if a.until == "9999" else instant(a.until)
    except ValueError:
        ap.error("--since and --until take a date and time, such as 2026-11-30T12:00:00 (read as UTC), or one ending in Z or an offset")

    try:
        agents = transcript_records.read(root=a.root, say=None).paths("agents")
    except transcript_records.NoRecords:
        print("NO TRANSCRIPTS ROOT: the folder --root names is not there, is no folder, or is a link")
        return 1
    paths = [p for p in agents if os.path.basename(p).startswith("agent-")
             and os.path.basename(os.path.dirname(p)) == "subagents"]
    # Every transcript is read once, before any window is applied, because the start of --since type
    # is a fact about all of them: (path, run or None when unreadable, start or None, meta).
    scanned = []
    for p in paths:
        try:
            r = read_run(p)
        except (OSError, ValueError):
            # ValueError covers bytes that are not UTF-8, whose traceback would print the path.
            r = None
        try:
            started = instant(r["first_ts"]) if r and r["first_ts"] else None
        except ValueError:
            started = None
        scanned.append((p, r, started, meta_of(p)))
    if from_type:
        start = builder_start(scanned)
        if isinstance(start, str):
            print(start)
            return 1
        print("BUILDER_FIRST_RUN\t%s UTC" % stamp(start))
        since_at = start
        if a.before_days:
            until_at = start
            since_at = start - datetime.timedelta(days=a.before_days)
            a.until = stamp(until_at)
        a.since = stamp(since_at)

    rows, untyped, empty, before, unreadable = [], 0, 0, 0, 0
    for p, r, started, meta in scanned:
        if r is None:
            unreadable += 1
            continue
        if started is None or not (since_at <= started < until_at):
            before += 1
            continue
        r["started"] = started
        if not r["reqs"]:
            empty += 1
            continue
        raw_first = first_line_tokens(p)
        if raw_first is None:
            # Gone or changed since its first read, so its figures cannot be checked by hand.
            unreadable += 1
            continue
        t = meta.get("agentType")
        if not isinstance(t, str):
            untyped += 1
            t = "(untyped)"
        rel = os.path.relpath(p, a.root)
        proj = rel.split(os.sep)[0].split("--claude-worktrees")[0]
        r.update(type=t, finished=meta.get("finished") is True, session=p.split(os.sep)[-3], raw_first=raw_first,
                 project="claude-config" if proj.endswith("claude-config") else proj, rel=rel)
        rows.append(r)

    projects = sorted({r["project"] for r in rows if r["project"] != "claude-config"})
    alias = {p: "other-%d" % (i + 1) for i, p in enumerate(projects)}
    alias["claude-config"] = "claude-config"
    print(transcript_records.read(root=a.root, since=since_at.timestamp(), until=until_at.timestamp(), say=None)
          .statement(name_folders=False))
    print("WINDOW\tsince=%s\tuntil=%s" % (a.since, a.until))
    print("FILES\ttranscripts=%d\toutside_window=%d\tunreadable=%d\tin_window_no_requests=%d\tin_window_measured=%d\tuntyped=%d"
          % (len(paths), before, unreadable, empty, len(rows), untyped))

    def run_row(r):
        return ("%s\t%s\t%s\tfirst=%d\twrite=%d\tread=%d\treqs=%d\tpeak=%d\tpayload_jump=%s\tclaude_jump=%s\tstep=%d\thandback=%s\tfinished=%s"
                % (r["first_ts"][:16], alias[r["project"]], r["model"], r["totals"][0], r["reqs"][0][2],
                   r["reqs"][0][1], len(r["totals"]), max(r["totals"]), r["payload_jump"], r["claude_jump"],
                   r["median_step"], r["handback"], r["finished"]))

    # No order may follow the order the folder happens to be listed in, which differs between
    # machines. Runs starting at the same instant are ordered by the row printed for them, then by the
    # first line the hand check prints, so printed values decide wherever they differ. The path under
    # --root, never printed, comes last: every run has its own, so no two runs can swap, and runs
    # it orders print the same lines either way.
    by = defaultdict(list)
    for r in rows:
        by[r["type"]].append(r)
    for rs in by.values():
        rs.sort(key=lambda r: (r["started"], run_row(r), r["raw_first"], r["rel"]))
    for t, rs in sorted(by.items(), key=lambda kv: (-len(kv[1]), kv[0])):
        fin = [r for r in rs if r["finished"]]
        firsts = [r["totals"][0] for r in rs]
        writes = [r["reqs"][0][2] for r in rs]
        reads = [r["reqs"][0][1] for r in rs]
        print("\nTYPE\t%s\truns=%d\tfinished=%d\tsessions=%d\tprojects=%d\tmodels=%s"
              % (t, len(rs), len(fin), len({r["session"] for r in rs}), len({r["project"] for r in rs}),
                 dict(sorted(Counter(r["model"] for r in rs).items()))))
        print("START\tmedian=%d\tleast=%d\tmost=%d\tmedian_cache_write=%d\tmedian_cache_read=%d\tmedian_uncached=%d"
              "\tbrief_chars_median=%d\tbrief_chars_least=%d\tbrief_chars_most=%d"
              % (med(firsts), min(firsts), max(firsts), med(writes), med(reads), med([r["reqs"][0][0] for r in rs]),
                 med([r["brief_chars"] for r in rs]), min(r["brief_chars"] for r in rs), max(r["brief_chars"] for r in rs)))
        bx = [r["brief_chars"] for r in rs]
        if len(rs) >= 3 and len(set(bx)) > 1:
            fit = statistics.linear_regression(bx, firsts)
            print("START_FIT\tstart = %.0f + %.3f x brief_chars\t(least squares over %d runs; the intercept is the load with no brief)"
                  % (fit.intercept, fit.slope, len(rs)))
        for mdl in sorted({r["model"] for r in rs}):
            xs = [r["totals"][0] for r in rs if r["model"] == mdl]
            print("START_BY_MODEL\t%s\truns=%d\tmedian=%d\tleast=%d\tmost=%d" % (mdl, len(xs), med(xs), min(xs), max(xs)))
        for pj in sorted({r["project"] for r in rs}):
            xs = [r["totals"][0] for r in rs if r["project"] == pj]
            print("START_BY_PROJECT\t%s\truns=%d\tmedian=%d" % (alias[pj], len(xs), med(xs)))
        if fin:
            tot = sum(sum(r["totals"]) for r in fin)
            floor = sum(r["totals"][0] * len(r["totals"]) for r in fin)
            print("FINISHED_RUNS\trequests_median=%d\tpeak_median=%d\tpeak_most=%d\tinput_total=%d\tstart_reread=%d\tstart_share=%.0f%%"
                  % (med([len(r["totals"]) for r in fin]), med([max(r["totals"]) for r in fin]),
                     max(max(r["totals"]) for r in fin), tot, floor, 100.0 * floor / tot if tot else 0))
        pj = [r["payload_jump"] for r in rs if r["payload_jump"] is not None]
        cj = [r["claude_jump"] for r in rs if r["claude_jump"] is not None]
        print("GROWTH\tpayload_touch_runs=%d\tpayload_jump_median=%d\tpayload_jump_most=%d\tpayload_jump_ge_20000=%d"
              "\tclaude_md_read_runs=%d\tclaude_md_jump_median=%d\tclaude_md_jump_most=%d\tclaude_md_jump_ge_20000=%d"
              "\truns_median_step=%d\tinstructions_reloaded_runs=%d\tedit_runs=%d\tedit_runs_without_claude_md_read=%d"
              "\ttotal_requests_finished=%d"
              % (len(pj), med(pj), max(pj) if pj else 0, sum(1 for x in pj if x >= 20000),
                 len(cj), med(cj), max(cj) if cj else 0, sum(1 for x in cj if x >= 20000),
                 med([r["median_step"] for r in rs]), sum(1 for r in rs if r["reload"]),
                 sum(1 for r in rs if r["edited"]), sum(1 for r in rs if r["edited"] and r["claude_at"] is None),
                 sum(len(r["totals"]) for r in rs if r["finished"])))
        print("OUTCOME\thanded_back=%d\tcontext_line_in_report=%d\tstopped_at_line_in_report=%d\tcontext_notice_seen=%d"
              "\twork_over_%d=%d\tnot_finished=%d"
              % (sum(1 for r in fin if r["handback"]), sum(1 for r in fin if r["ctx_in_report"]),
                 sum(1 for r in fin if r["stopped_at_line"]), sum(1 for r in rs if r["notice"]),
                 LINE, sum(1 for r in rs if max(r["totals"]) - r["totals"][0] > LINE), len(rs) - len(fin)))
        if a.runs:
            for i, r in enumerate(rs):
                print("RUN\t%s\t%d\t%s" % (t, i, run_row(r)))
    # Hand control: for the first run of each type, the first assistant line of the file as written
    # (no message id grouping, no filtering) against the figure above.
    for t, rs in sorted(by.items()):
        r = rs[0]
        raw = r["raw_first"]
        print("HAND_CHECK\t%s\tfirst run %s\traw_first_line=%d\tscript=%d\t%s"
              % (t, r["first_ts"][:16], raw, r["totals"][0], "same" if raw == r["totals"][0] else "DIFFERENT"))
    print("\nEND")
    return 0 if rows else 1


def run_cli(argv):
    """main, with an error of any kind nobody foresaw ending the run in one fixed line, because a
    traceback names files under the home folder and this tool never prints a path."""
    try:
        return main(argv)
    except (Exception, KeyboardInterrupt) as e:
        kind = type(e).__name__
        # Standard output is often saved to a file, where the stop line on standard error never lands.
        try:
            print("\nSTOPPED\tnot a whole report: stopped on an error of kind %s before END" % kind)
            sys.stdout.flush()
        except (OSError, ValueError):
            pass   # standard output itself failed (a closed pipe); standard error still says why
        print("builder-load: stopped on an error of kind %s" % kind, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(run_cli(sys.argv[1:]))
