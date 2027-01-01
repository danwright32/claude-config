#!/usr/bin/env python3
"""Prompt cache hit rate per main session and per subagent, from the transcripts (claude-config#1503).

    python3 tools/cache-usage.py [--days 7] [--now ISO] [--root ~/.claude/projects]
                                 [--rules ~/.claude/CLAUDE.md] [--summary]
                                 [--post] [--agents ~/.claude/agents]

Reads the usage fields of each assistant message, and from the request records only sizes, digests,
names of tools, models, cache lengths and prompt ids; it prints no content (transcripts hold private
work, L222). Measured on Claude Code 2.1.309, 2026-10-23:

- A main session is `<root>/<project>/<session>.jsonl`; its lines carry `isSidechain: false`.
- A subagent is `<root>/<project>/<session>/subagents/agent-<id>.jsonl`; its lines carry
  `isSidechain: true` and `agentId`, and `agent-<id>.meta.json` beside it names its `agentType`.
  The kind is taken from the lines' `isSidechain`, the path only when no line says.
- One API response is written as one line per content block, every line repeating the same
  `message.id` and usage, so requests are counted by `message.id` (the last line's usage wins).
- `usage.cache_creation` splits each write into `ephemeral_5m_input_tokens` and
  `ephemeral_1h_input_tokens`, the two cache lifetimes.
- `model: "<synthetic>"` lines are written by the client, not the API, and are not requests.

Hit rate is cache read over all input (input + cache read + cache write). A subagent's FIRST request
cache write is its startup cost: the always loaded rules plus its brief, written uncached. It is set
against the size of the rules measured now: `--rules` and every `@file` it imports, in characters,
with tokens ESTIMATED as characters / 4 (labelled so; nothing here calls a tokenizer).

A transcript active in the window with no usage field at all is UNMEASURED, never zero (L90).
Exits 1 with NO TRANSCRIPTS ROOT or NO REQUESTS IN WINDOW rather than report an empty measurement.

Output is tab separated: WINDOW, then (not with `--post`) sentences, not columns, that say how far back
each kind of session record goes, RULES, SESSION rows (main and subagent), UNMEASURED rows, SUMMARY
per kind (main also split by `entrypoint`: `cli` is an interactive session, `sdk-cli` a headless
`claude -p` run), CONTEXT per kind (requests over the context line, `--context-line`, and their
share of requests and of tokens, claude-config#1960), COMPACTIONS (main sessions compacted at least
`--compactions` times in the window and the share of main tokens they read, claude-config#1940),
STARTUP, MALFORMED, END. Both defaults are read from payload/hooks/lib/context_size.py, the hook
that enforces them. `--summary` leaves out the per transcript rows.

COST BY KIND OF SESSION (claude-config#4408). A kind is a main session's `entrypoint` (`cli`
interactive, `sdk-cli` headless) or `subagent:<agentType>` from the meta file. Rows, before
MALFORMED:
- WEIGHTED per kind and for all: weighted units (input 1, 5 minute write 1.25, 1 hour write 2,
  read 0.1, output 5), requests, prompts (distinct `promptId` of the user lines, per session), units
  per request, per prompt and per session, and the split by token type. A write with no
  `cache_creation` split is weighed as five minute and shown as write_unsplit. DAY: one per day in
  Eastern time and kind.
- WRITE per kind: 1 hour writes, and those no later request of the transcript read within the
  hour (not_yet_known when the hour runs past the window). FINDING: every 1 hour write by a
  headless run (sdk-cli, sdk-ts, sdk-py) or a subagent. UNCLASSIFIED: every 1 hour write by a main
  session whose entrypoint is missing or not listed, which may be interactive.
- LOSS: cached context lost between two requests of one transcript (the earlier request's read
  plus write, less the later one's read), by the pause before the later request and by what
  changed in its `api-request` record. A pair is lost when the fraction lost reaches the cutoff,
  chosen from the spread of fractions above zero: the middle of the longest run of the emptiest
  10% buckets from 10% to 90%, printed with the spread.
- START: the size in characters of each part of a transcript's first request, from its
  `api-request-shape` (system blocks, tools) and `api-request-blob` (message blocks) records,
  beside the tokens its usage says it sent.
A transcript with no `api-request` record is UNMEASURED for LOSS and START, never zero.

`--post` prints only totals by kind and by part: no session, project, path, connector or agent
type defined outside the agents folder (`--agents`) or the built in set, and every field is checked
against that grammar before anything prints. No form prints what a session said, and the tool
writes no file.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import statistics
import sys
from zoneinfo import ZoneInfo

IMPORT = re.compile(r"^@(\S+)\s*$")
EASTERN = ZoneInfo("America/New_York")
WEIGHTS = (("input", 1.0), ("write_5m", 1.25), ("write_1h", 2.0), ("read", 0.1), ("output", 5.0))
INTERACTIVE = {"cli", "claude-vscode", "claude-desktop"}
HEADLESS = {"sdk-cli", "sdk-ts", "sdk-py"}
ENTRYPOINTS = INTERACTIVE | HEADLESS | {"unknown"}
PAUSES = ("under_5m", "5_to_60m", "over_60m", "untimed")
CHANGES = ("model", "cache_length", "tools", "system", "shape", "compaction", "unrecorded", "nothing")
CUTOFF_RULE = "middle of the longest run of the emptiest 10% buckets from 10% to 90%"

# The context line and the long session nudge (claude-config#1960, #1940): their defaults and the
# sum that measures a request's context come from the hook that enforces them, so this report
# re-measures exactly what the hook judges (L83, L316).
sys.dont_write_bytecode = True   # no cache left in the hooks lib (#2600)
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "payload", "hooks", "lib"))
import context_size  # noqa: E402
import transcript_records  # noqa: E402


def parse_ts(text):
    if not isinstance(text, str):
        return None
    try:
        dt = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None
    # A timestamp written without an offset is read as UTC, the zone every transcript line uses,
    # rather than left naive to crash the comparison against the window.
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=datetime.timezone.utc)


def iso(dt):
    return dt.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else 0


def rate(read, total):
    return "n/a" if total <= 0 else "%.1f%%" % (100.0 * read / total)


def measure_rules(path):
    """(files [(path, chars)], missing [path]) for a CLAUDE.md and its @imports, followed once each."""
    files, missing, seen, todo = [], [], set(), [os.path.abspath(path)]
    while todo:
        p = todo.pop(0)
        if p in seen:
            continue
        seen.add(p)
        try:
            with open(p, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
        except OSError:
            missing.append(p)
            continue
        files.append((p, len(text)))
        base = os.path.dirname(p)
        for line in text.splitlines():
            m = IMPORT.match(line)
            if m:
                target = os.path.expanduser(m.group(1))
                todo.append(os.path.abspath(os.path.join(base, target)))
    return files, missing


def read_transcript(path, since, until, counters):
    """Usage records of one transcript: a dict describing it, or None when it was not active."""
    is_side, agent_id, session_id, entrypoint = None, None, None, None
    requests = {}
    order = []
    no_usage = 0
    any_usage = False
    active = False
    first = None
    compactions = 0
    # The transcript in order, for the floor of each stretch (#2283): None for a compaction, else
    # the index of a request in `order`, at the line it first appears.
    events = []
    # The request record each response answers (#4408): an `api-request` line precedes the lines of
    # its response, so the latest unanswered one is paired with the next new message id.
    info, pending, compacted = {}, None, False
    shapes, blobs, first_req, query_source, has_req = {}, {}, None, None, False
    prompts = set()
    try:
        fh = open(path, encoding="utf-8", errors="replace")
    except OSError:
        counters["unreadable"] += 1
        return None
    with fh:
        for line in fh:
            if not line.strip():
                continue
            try:
                d = json.loads(line)
            except ValueError:
                counters["malformed"] += 1
                continue
            if not isinstance(d, dict):
                counters["malformed"] += 1
                continue
            ts = parse_ts(d.get("timestamp"))
            in_window = ts is not None and since <= ts < until
            if in_window:
                active = True
            if isinstance(d.get("isSidechain"), bool) and is_side is None:
                is_side = d["isSidechain"]
            if agent_id is None and isinstance(d.get("agentId"), str):
                agent_id = d["agentId"]
            if session_id is None and isinstance(d.get("sessionId"), str):
                session_id = d["sessionId"]
            if d.get("type") == "system" and d.get("subtype") == "compact_boundary":
                # Every compaction starts a stretch, in the window or not; only those in it are counted.
                events.append(None)
                compacted = True
                if in_window:
                    compactions += 1
            kind = d.get("type")
            if kind == "api-request":
                has_req = True
                pending = request_record(d, ts)
                if first_req is None:
                    first_req = pending
                    query_source = d.get("querySource") if isinstance(d.get("querySource"), str) else None
                else:
                    pending["tail"] = None   # only the first request is sized, and a week holds many
                continue
            if kind == "api-request-shape":
                if isinstance(d.get("shapeHash"), str):
                    shapes[d["shapeHash"]] = shape_sizes(d.get("shape"))
                continue
            if kind == "api-request-blob":
                h = d.get("hash")
                if isinstance(h, str) and (first_req is None or h in first_req["tail"]):
                    blobs[h] = blob_sizes(d.get("message"))
                continue
            if kind == "user":
                if in_window and not d.get("isCompactSummary") and isinstance(d.get("promptId"), str):
                    prompts.add((d.get("sessionId"), d["promptId"]))
                continue
            if kind != "assistant":
                continue
            msg = d.get("message") if isinstance(d.get("message"), dict) else {}
            if msg.get("model") == "<synthetic>":
                continue
            usage = msg.get("usage")
            if not isinstance(usage, dict):
                if in_window:
                    no_usage += 1
                continue
            any_usage = True
            key = msg.get("id") or d.get("requestId") or ("line", counters["lines"])
            counters["lines"] += 1
            if key not in requests:
                events.append(len(order))
                order.append(key)
                if ts is None:
                    # No usable timestamp: it cannot be placed in or out of the window, so it is
                    # counted where the report says so, never silently dropped.
                    counters["untimed"] += 1
                if first is None:
                    first = (ts, usage)
                info[key] = {"req": pending, "compacted": compacted, "last_ts": ts}
                pending, compacted = None, False
            elif ts is not None:
                info[key]["last_ts"] = ts
            requests[key] = (ts, in_window, usage)
            if entrypoint is None and isinstance(d.get("entrypoint"), str):
                entrypoint = d["entrypoint"]
    if not active:
        return None
    return {
        "is_side": is_side, "agent_id": agent_id, "session_id": session_id,
        "entrypoint": entrypoint, "requests": [requests[k] for k in order],
        "no_usage": no_usage, "any_usage": any_usage, "first": first,
        "compactions": compactions, "events": events,
        "info": [info[k] for k in order], "shapes": shapes, "blobs": blobs, "first_req": first_req,
        "query_source": query_source, "has_req": has_req, "prompts": prompts,
    }


def request_record(d, ts):
    """What an `api-request` line asked for, never what it carried."""
    params = d.get("params") if isinstance(d.get("params"), dict) else {}
    ttls = set()
    for c in d.get("cacheControl") or []:
        value = c.get("value") if isinstance(c, dict) and isinstance(c.get("value"), dict) else {}
        ttls.add(value.get("ttl") if isinstance(value.get("ttl"), str) else "5m")
    tail = [h for h in d.get("tail") or [] if isinstance(h, str)]
    return {"ts": ts, "model": params.get("model"), "ttls": frozenset(ttls),
            "shape": d.get("shapeHash"), "tail": tail}


def shape_sizes(shape):
    """Sizes of a request's system blocks and tools, and a digest of each list."""
    shape = shape if isinstance(shape, dict) else {}
    system = [b for b in shape.get("system") or [] if isinstance(b, dict)]
    tools = [t for t in shape.get("tools") or [] if isinstance(t, dict)]
    texts = [b.get("text") if isinstance(b.get("text"), str) else json.dumps(b) for b in system]
    names = [t.get("name") if isinstance(t.get("name"), str) else "" for t in tools]
    tool_json = [json.dumps(t, sort_keys=True) for t in tools]
    return {
        "system": [len(t) for t in texts],
        "system_digest": hashlib.sha256("\0".join(texts).encode("utf-8", "replace")).hexdigest(),
        "tools": [(n, len(json.dumps(t))) for n, t in zip(names, tools)],
        "tools_digest": hashlib.sha256("\0".join(tool_json).encode("utf-8", "replace")).hexdigest(),
    }


def blob_sizes(message):
    """(role, block label, characters) for each block of one message: a label, never its text."""
    message = message if isinstance(message, dict) else {}
    role = message.get("role") if message.get("role") in ("user", "assistant", "system") else "other"
    content = message.get("content")
    blocks = [{"type": "text", "text": content}] if isinstance(content, str) else content
    out = []
    for b in blocks if isinstance(blocks, list) else []:
        if not isinstance(b, dict):
            continue
        btype = b.get("type") if isinstance(b.get("type"), str) and re.fullmatch(r"[a-z_]{1,20}", b["type"]) else "other"
        if btype == "text" and isinstance(b.get("text"), str):
            label = "reminder" if b["text"].lstrip().startswith("<system-reminder>") else "text"
            out.append((role, label, len(b["text"])))
        elif btype == "thinking" and isinstance(b.get("thinking"), str):
            out.append((role, btype, len(b["thinking"])))
        else:
            out.append((role, btype, len(json.dumps(b))))
    return out


def judge(t, line):
    """The line as the hook judges it (#2283), from context_size's own floor and band functions.

    Returns (pairs, floors, stretches): (context, band) of each request in the window, in order;
    ("start" or "after", context) of each floor request in the window; and, for each stretch holding
    a request in the window, how many requests into it the line was first crossed, or None."""
    pairs, floors, stretches = [], [], []
    stretch = context_size.fresh_stretch()
    crossed, seen, after = None, False, False
    for ev in t["events"]:
        if ev is None:
            if seen:
                stretches.append(crossed)
            context_size.reset_floor(stretch)
            crossed, seen, after = None, False, True
            continue
        _, in_window, usage = t["requests"][ev]
        ctx = context_size.context_of(usage)
        context_size.fold_floor(stretch, ctx, False)
        band = context_size.band_of(ctx, stretch, line)
        if not in_window:
            continue
        seen = True
        if stretch["stretch_requests"] == 1:
            floors.append(("after" if after else "start", ctx))
        if band >= 1 and crossed is None:
            crossed = stretch["stretch_requests"]
        pairs.append((ctx, band))
    if seen:
        stretches.append(crossed)
    return pairs, floors, stretches


def spread(values):
    """median, min and max, or n/a for each when there are none (never a zero, L90)."""
    if not values:
        return "median=n/a\tmin=n/a\tmax=n/a"
    return "median=%d\tmin=%d\tmax=%d" % (statistics.median(values), min(values), max(values))


def totals(usages):
    t = {"requests": 0, "input": 0, "read": 0, "write": 0, "w5": 0, "w1": 0}
    for u in usages:
        t["requests"] += 1
        t["input"] += num(u.get("input_tokens"))
        t["read"] += num(u.get("cache_read_input_tokens"))
        t["write"] += num(u.get("cache_creation_input_tokens"))
        cc = u.get("cache_creation") if isinstance(u.get("cache_creation"), dict) else {}
        t["w5"] += num(cc.get("ephemeral_5m_input_tokens"))
        t["w1"] += num(cc.get("ephemeral_1h_input_tokens"))
    t["all"] = t["input"] + t["read"] + t["write"]
    return t


def token_split(u):
    """Tokens of one request by type, and the part of its write that carries no lifetime split."""
    cc = u.get("cache_creation") if isinstance(u.get("cache_creation"), dict) else {}
    w5, w1 = num(cc.get("ephemeral_5m_input_tokens")), num(cc.get("ephemeral_1h_input_tokens"))
    unsplit = max(0, num(u.get("cache_creation_input_tokens")) - w5 - w1)
    return {"input": num(u.get("input_tokens")), "write_5m": w5 + unsplit, "write_1h": w1,
            "read": num(u.get("cache_read_input_tokens")), "output": num(u.get("output_tokens"))}, unsplit


def units_of(u):
    split, _ = token_split(u)
    return sum(split[k] * w for k, w in WEIGHTS)


def per(units, n):
    return "n/a" if n <= 0 else "%.0f" % (units / n)


def kind_order(k):
    rank = 0 if k == "cli" else 1 if k == "sdk-cli" else 3 if k.startswith("subagent:") else 2
    return (rank, k)


def post_kind(rec, agents_dir):
    """The kind as --post may name it: a platform entrypoint, or a subagent type that is built in
    or defined in the shared agents folder. Anything else is `other`, never its own name."""
    if not rec["kind"].startswith("subagent:"):
        return rec["kind"] if rec["kind"] in ENTRYPOINTS else "main:other"
    agent_type = rec["kind"][len("subagent:"):]
    if agent_type == "unknown":
        return rec["kind"]
    builtin = (rec["query_source"] or "") == "agent:builtin:" + agent_type
    shared = bool(agents_dir) and os.path.isfile(os.path.join(agents_dir, agent_type + ".md"))
    if re.fullmatch(r"[A-Za-z0-9_-]{1,40}", agent_type) and (builtin or shared):
        return rec["kind"]
    return "subagent:other"


def request_start(rec, i):
    """When request i was sent: its request record's time, else its response's first line."""
    req = rec["info"][i]["req"]
    return req["ts"] if req and req["ts"] is not None else rec["requests"][i][0]


def changes(rec, i):
    """What changed in the request record between request i-1 and request i."""
    a, b = rec["info"][i - 1]["req"], rec["info"][i]["req"]
    found = []
    if rec["info"][i]["compacted"]:
        found.append("compaction")
    if a is None or b is None:
        return found or ["unrecorded"]
    if a["model"] != b["model"]:
        found.append("model")
    if a["ttls"] != b["ttls"]:
        found.append("cache_length")
    if a["shape"] != b["shape"]:
        sa, sb = rec["shapes"].get(a["shape"]), rec["shapes"].get(b["shape"])
        if sa is None or sb is None:
            found.append("shape")
        else:
            if sa["tools_digest"] != sb["tools_digest"]:
                found.append("tools")
            if sa["system_digest"] != sb["system_digest"]:
                found.append("system")
            if sa["tools_digest"] == sb["tools_digest"] and sa["system_digest"] == sb["system_digest"]:
                found.append("shape")
    found.sort(key=CHANGES.index)
    return found or ["nothing"]


def loss_pairs(rec):
    """(pause, change, cached, lost) for each pair of requests whose later one is in the window."""
    out = []
    for i in range(1, len(rec["requests"])):
        _, inw, u = rec["requests"][i]
        if not inw:
            continue
        prev = rec["requests"][i - 1][2]
        cached = num(prev.get("cache_read_input_tokens")) + num(prev.get("cache_creation_input_tokens"))
        if cached <= 0:
            continue
        lost = max(0, cached - num(u.get("cache_read_input_tokens")))
        end, start = rec["info"][i - 1]["last_ts"], request_start(rec, i)
        if end is None or start is None:
            pause = "untimed"
        else:
            gap = (start - end).total_seconds()
            pause = "under_5m" if gap < 300 else "5_to_60m" if gap <= 3600 else "over_60m"
        out.append((pause, "+".join(changes(rec, i)), cached, lost))
    return out


def choose_cutoff(fractions):
    """(cutoff or None, histogram): ten 10% buckets of the fractions above zero, and the middle of
    the longest run of the emptiest buckets from 10% to 90% (the trough between the small edits and
    the full losses)."""
    hist = [0] * 10
    for f in fractions:
        if f > 0:
            hist[min(9, int(f * 10))] += 1
    if not any(hist):
        return None, hist
    inner = hist[1:9]
    low = min(inner)
    best_len, best_start, i = 0, 0, 0
    while i < len(inner):
        if inner[i] != low:
            i += 1
            continue
        j = i
        while j < len(inner) and inner[j] == low:
            j += 1
        if j - i > best_len:
            best_len, best_start = j - i, i
        i = j
    return (best_start + 1 + best_len / 2.0) / 10.0, hist


def start_parts(rec, post):
    """{part: characters} of the transcript's first request, and how many of its blobs are missing."""
    req = rec["first_req"]
    shape = rec["shapes"].get(req["shape"])
    parts = {}
    for i, chars in enumerate(shape["system"]):
        parts["system:%d" % i] = parts.get("system:%d" % i, 0) + chars
    for name, chars in shape["tools"]:
        if name.startswith("mcp__"):
            part = "tools:connectors" if post else "tools:mcp:" + name.split("__")[1]
        else:
            part = "tools:builtin"
        parts[part] = parts.get(part, 0) + chars
    missing = 0
    for h in req["tail"]:
        if h not in rec["blobs"]:
            missing += 1
            continue
        for role, label, chars in rec["blobs"][h]:
            part = "messages:%s:%s" % (role, label)
            parts[part] = parts.get(part, 0) + chars
    return parts, missing


def kind_rows(recs, until, post, keyf):
    """WEIGHTED, DAY, WRITE, FINDING, LOSS, START and UNMEASURED rows, grouped by keyf(rec)."""
    out = []
    measured = [r for r in recs if r["usages"]]
    kinds = sorted({keyf(r) for r in recs}, key=kind_order)

    def weighted(name, group):
        tok = {k: 0 for k, _ in WEIGHTS}
        unsplit, units, requests = 0, 0.0, 0
        for r in group:
            for u in r["usages"]:
                split, extra = token_split(u)
                for k in tok:
                    tok[k] += split[k]
                unsplit += extra
                units += units_of(u)
                requests += 1
        # A subagent's lines carry the prompt id of the parent turn that started it, so a prompt is
        # counted once per session however many of its transcripts saw it.
        prompts = len(set().union(*[r["prompts"] for r in group]))
        out.append("WEIGHTED\tkind=%s\ttranscripts=%d\trequests=%d\tprompts=%d\tunits=%.0f\tunits_per_request=%s"
                   "\tunits_per_prompt=%s\tunits_per_session=%s\t%s\t%s\twrite_unsplit=%d"
                   % (name, len(group), requests, prompts, units, per(units, requests), per(units, prompts),
                      per(units, len(group)), "\t".join("%s=%d" % (k, tok[k]) for k, _ in WEIGHTS),
                      "\t".join("units_%s=%.0f" % (k, tok[k] * w) for k, w in WEIGHTS), unsplit))

    for k in kinds:
        group = [r for r in measured if keyf(r) == k]
        if group:
            weighted(k, group)
    weighted("all", measured)

    days = {}
    for r in measured:
        for ts, inw, u in r["requests"]:
            if inw and ts is not None:
                cell = days.setdefault((ts.astimezone(EASTERN).strftime("%Y-%m-%d"), keyf(r)), [0, 0.0])
                cell[0] += 1
                cell[1] += units_of(u)
    for (day, k) in sorted(days, key=lambda dk: (dk[0], kind_order(dk[1]))):
        n, units = days[(day, k)]
        out.append("DAY\tday=%s\tkind=%s\trequests=%d\tunits=%.0f" % (day, k, n, units))

    findings, unclassified = {}, {}
    for k in kinds:
        cells = {"requests": 0, "tokens": 0, "unread": 0, "unread_tokens": 0, "pending": 0}
        group = [r for r in measured if keyf(r) == k]
        if not group:
            continue
        for r in group:
            mine = [0, 0]
            for i, (ts, inw, u) in enumerate(r["requests"]):
                w1 = token_split(u)[0]["write_1h"]
                if not inw or w1 <= 0:
                    continue
                cells["requests"] += 1
                cells["tokens"] += w1
                mine[0] += 1
                mine[1] += w1
                end = r["info"][i]["last_ts"]
                if end is None:
                    continue
                hour = end + datetime.timedelta(hours=1)
                read = any(num(r["requests"][j][2].get("cache_read_input_tokens")) > 0
                           and request_start(r, j) is not None and end < request_start(r, j) <= hour
                           for j in range(i + 1, len(r["requests"])))
                if read:
                    continue
                if hour > until:
                    cells["pending"] += 1
                else:
                    cells["unread"] += 1
                    cells["unread_tokens"] += w1
            if mine[0] and r["kind"] not in INTERACTIVE:
                # A missing or unlisted entrypoint may be an interactive session, which may ask for
                # the 1 hour cache, so its write is not counted as a headless one.
                headless = r["kind"] in HEADLESS or r["kind"].startswith("subagent:")
                f = (findings if headless else unclassified).setdefault(k, [0, 0, 0, []])
                f[0] += 1
                f[1] += mine[0]
                f[2] += mine[1]
                f[3].append((r["ident"], mine[0], mine[1]))
        out.append("WRITE\tkind=%s\twrite_1h_requests=%d\twrite_1h_tokens=%d\tunread_within_hour=%d"
                   "\tunread_tokens=%d\tnot_yet_known=%d"
                   % (k, cells["requests"], cells["tokens"], cells["unread"], cells["unread_tokens"], cells["pending"]))
    for k in sorted(findings, key=kind_order):
        n, reqs, toks, each = findings[k]
        if post:
            out.append("FINDING\tkind=%s\ttranscripts=%d\trequests=%d\ttokens=%d" % (k, n, reqs, toks))
        else:
            for ident, rq, tk in each:
                out.append("FINDING\t1h write\tkind=%s\t%s\trequests=%d\ttokens=%d" % (k, ident, rq, tk))
    if not findings:
        out.append("FINDING\tkind=all\ttranscripts=0\trequests=0\ttokens=0" if post else
                   "FINDING\tnone\tno headless or subagent request wrote the 1 hour cache")
    for k in sorted(unclassified, key=kind_order):
        n, reqs, toks, each = unclassified[k]
        if post:
            out.append("UNCLASSIFIED\tkind=%s\ttranscripts=%d\trequests=%d\ttokens=%d" % (k, n, reqs, toks))
        else:
            for ident, rq, tk in each:
                out.append("UNCLASSIFIED\t1h write\tkind=%s\t%s\trequests=%d\ttokens=%d" % (k, ident, rq, tk))

    pairs = {r["n"]: loss_pairs(r) for r in measured if r["has_req"]}
    cutoff, hist = choose_cutoff([lost / cached for ps in pairs.values() for _, _, cached, lost in ps])
    spread = "/".join("%d-%d%%:%d" % (10 * i, 10 * i + 10, hist[i]) for i in range(10))
    every = sum(len(ps) for ps in pairs.values())
    some = sum(1 for ps in pairs.values() for p in ps if p[3] > 0)
    out.append("LOSS\tcutoff=%s\tspread=%s\tpairs=%d\tpairs_with_loss=%d%s"
               % ("n/a" if cutoff is None else "%.2f" % cutoff, spread, every, some,
                  "" if post else "\trule=" + CUTOFF_RULE))
    for k in kinds:
        group = [r for r in measured if keyf(r) == k]
        with_req = [r for r in group if r["has_req"]]
        if group and not with_req:
            out.append("LOSS\tkind=%s\tUNMEASURED\ttranscripts=%d" % (k, len(group)))
            continue
        if not with_req:
            continue
        mine = [p for r in with_req for p in pairs[r["n"]]]

        def cells(sel):
            lost = [cutoff is not None and p[3] / p[2] >= cutoff for p in sel]
            return "pairs=%d\tlost=%d\tlost_tokens=%d\tpartial_tokens=%d" % (
                len(sel), sum(lost), sum(p[3] for p, x in zip(sel, lost) if x),
                sum(p[3] for p, x in zip(sel, lost) if not x))
        for pause in PAUSES:
            sel = [p for p in mine if p[0] == pause]
            if sel or pause != "untimed":
                out.append("LOSS\tkind=%s\tpause=%s\t%s" % (k, pause, cells(sel)))
        for change in sorted({p[1] for p in mine}, key=lambda c: [CHANGES.index(x) for x in c.split("+")]):
            out.append("LOSS\tkind=%s\tchange=%s\t%s" % (k, change, cells([p for p in mine if p[1] == change])))

    for k in kinds:
        group = [r for r in measured if keyf(r) == k]
        started = [r for r in group if r["start_state"] == "measured"]
        if not group:
            continue
        if not started:
            if any(r["start_state"] != "outside" for r in group):
                out.append("START\tkind=%s\tUNMEASURED\ttranscripts=%d"
                           % (k, sum(1 for r in group if r["start_state"] != "outside")))
            continue
        per_part, firsts, approx, missing = {}, [], [], 0
        for r in started:
            parts, miss = start_parts(r, post)
            missing += miss
            approx.append(sum(parts.values()) // 4)
            for part, chars in parts.items():
                per_part.setdefault(part, []).append(chars)
            if r["start_tokens"] is not None:
                firsts.append(r["start_tokens"])
        for part in sorted(per_part):
            vals = per_part[part]
            out.append("START\tkind=%s\tpart=%s\ttranscripts=%d\tmedian_chars=%d\ttotal_chars=%d"
                       % (k, part, len(vals), statistics.median(vals), sum(vals)))
        out.append("START\tkind=%s\tfirst_request\ttranscripts=%d\tmedian_tokens=%s"
                   "\tmedian_approx_tokens_from_parts=%d\tmissing_blobs=%d"
                   % (k, len(started), ("%d" % statistics.median(firsts)) if firsts else "n/a",
                      statistics.median(approx), missing))

    for k in kinds:
        group = [r for r in recs if keyf(r) == k]
        no_usage = sum(1 for r in group if not r["any_usage"])
        no_req = sum(1 for r in group if r["any_usage"] and r["usages"] and not r["has_req"])
        no_shape = sum(1 for r in group if r["start_state"] == "no_shape")
        if no_usage or no_req or no_shape:
            out.append("UNMEASURED\tkind=%s\tno_usage=%d\tno_request_records=%d\tno_shape=%d"
                       % (k, no_usage, no_req, no_shape))
    return out


POST_ROWS = {"WINDOW", "WEIGHTED", "DAY", "WRITE", "FINDING", "UNCLASSIFIED", "LOSS", "START", "UNMEASURED", "MALFORMED", "END"}
POST_BARE = {"UNMEASURED", "first_request"}
POST_KEY = re.compile(r"[a-z0-9_]{1,40}")
POST_NUMBER = re.compile(r"n/a|[0-9][0-9.:/%-]*|[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
POST_KIND = re.compile(r"all|main:other|subagent:[A-Za-z0-9_-]{1,40}|" + "|".join(re.escape(e) for e in sorted(ENTRYPOINTS)))
POST_PART = re.compile(r"system:[0-9]+|tools:(builtin|connectors)|messages:(user|assistant|system|other):[a-z_]{1,20}")


def post_faults(lines, kinds):
    """Each field of the --post form that is not a total by kind or by part, by position only: the
    field itself is never echoed, since it may be the name it should not hold."""
    faults = []
    for n, line in enumerate(lines):
        fields = line.split("\t")
        if fields[0] not in POST_ROWS:
            faults.append("line %d: row" % n)
            continue
        for i, field in enumerate(fields[1:], 1):
            if field in POST_BARE:
                continue
            key, eq, value = field.partition("=")
            if not eq or not POST_KEY.fullmatch(key):
                faults.append("line %d field %d: not a key and value" % (n, i))
            elif key == "kind":
                if not (POST_KIND.fullmatch(value) and (value == "all" or value in kinds)):
                    faults.append("line %d field %d: kind" % (n, i))
            elif key == "part":
                if not POST_PART.fullmatch(value):
                    faults.append("line %d field %d: part" % (n, i))
            elif key == "pause":
                if value not in PAUSES:
                    faults.append("line %d field %d: pause" % (n, i))
            elif key == "change":
                if not all(c in CHANGES for c in value.split("+")):
                    faults.append("line %d field %d: change" % (n, i))
            elif not POST_NUMBER.fullmatch(value):
                faults.append("line %d field %d: value" % (n, i))
    return faults


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--rules", default=os.path.expanduser("~/.claude/CLAUDE.md"))
    ap.add_argument("--days", type=float, default=7)
    ap.add_argument("--now", default=None)
    ap.add_argument("--summary", action="store_true")
    ap.add_argument("--post", action="store_true")
    ap.add_argument("--agents", default=os.path.expanduser("~/.claude/agents"))
    ap.add_argument("--context-line", type=int, default=context_size.DEFAULT_LINE)
    ap.add_argument("--compactions", type=int, default=context_size.DEFAULT_COMPACTIONS)
    a = ap.parse_args(argv)

    until = parse_ts(a.now) if a.now else datetime.datetime.now(datetime.timezone.utc)
    if until is None:
        print("BAD --now: %s" % a.now)
        return 2
    if until.tzinfo is None:
        until = until.replace(tzinfo=datetime.timezone.utc)
    since = until - datetime.timedelta(days=a.days)
    if not os.path.isdir(a.root):
        print("NO TRANSCRIPTS ROOT" if a.post else "NO TRANSCRIPTS ROOT: %s" % a.root)
        return 1

    try:
        reading = transcript_records.read(root=a.root, since=since.timestamp(),
                                          until=until.timestamp() if a.now else None, say=None)
    except transcript_records.NoRecords as e:
        print("NO TRANSCRIPTS ROOT" if a.post else "NO TRANSCRIPTS ROOT: %s" % e)
        return 1
    agents = reading.paths("agents")
    subagents = [p for p in agents if os.path.basename(os.path.dirname(p)) == "subagents"]
    left_out = ["workflow_agents_left_out=%d" % (len(agents) - len(subagents))] if len(agents) > len(subagents) else []
    out = ["\t".join(["WINDOW", "since=%s" % iso(since), "until=%s" % iso(until)] + reading.window_fields() + left_out),
           reading.statement()]
    rule_files, rule_missing = measure_rules(a.rules)
    for p, chars in rule_files:
        out.append("RULES\tfile\t%s\tchars=%d" % (p, chars))
    for p in rule_missing:
        out.append("RULES\tmissing\t%s" % p)
    rule_chars = sum(c for _, c in rule_files)
    rule_tokens = rule_chars // 4
    out.append("RULES\ttotal\tfiles=%d\tchars=%d\tapprox_tokens=%d (chars/4, an estimate)"
               % (len(rule_files), rule_chars, rule_tokens))

    paths = reading.paths("sessions") + subagents
    counters = {"malformed": 0, "unreadable": 0, "lines": 0, "untimed": 0}
    rows, unmeasured = [], []
    kinds = {kind: {"usages": [], "transcripts": 0, "unmeasured": 0, "over": 0, "per": [],
                    "pairs": [], "floors": [], "stretches": []} for kind in ("main", "subagent")}
    starts = []
    by_entry = {}
    recs, unmeasured_kinds = [], []
    since_epoch = since.timestamp()
    for path in sorted(paths):
        try:
            if os.path.getmtime(path) < since_epoch:
                continue
        except OSError:
            continue
        t = read_transcript(path, since, until, counters)
        if t is None:
            continue
        in_sub_dir = os.path.basename(os.path.dirname(path)) == "subagents"
        kind = "subagent" if (t["is_side"] if t["is_side"] is not None else in_sub_dir) else "main"
        if kind == "subagent":
            ident = t["agent_id"] or re.sub(r"^agent-", "", os.path.basename(path)[:-6])
            parent = os.path.basename(os.path.dirname(os.path.dirname(path)))
            agent_type = "unknown"
            meta = path[:-6] + ".meta.json"
            try:
                with open(meta, encoding="utf-8") as fh:
                    m = json.load(fh)
                if isinstance(m, dict) and isinstance(m.get("agentType"), str):
                    agent_type = m["agentType"]
            except (OSError, ValueError):
                pass
            label = "subagent\t%s\tparent=%s\ttype=%s" % (ident, parent, agent_type)
        else:
            ident = t["session_id"] or os.path.basename(path)[:-6]
            project = os.path.basename(os.path.dirname(path))
            label = "main\t%s\t%s\tentrypoint=%s" % (ident, project, t["entrypoint"] or "unknown")
        usages = [u for _, inw, u in t["requests"] if inw]
        rec = dict(t, n=len(recs), ident=ident, usages=usages,
                   kind=("subagent:" + agent_type) if kind == "subagent" else (t["entrypoint"] or "unknown"))
        rec["start_state"], rec["start_tokens"] = start_state(rec, since, until)
        if not t["any_usage"] or usages:
            recs.append(rec)
        if t["any_usage"] and usages and not t["has_req"]:
            unmeasured_kinds.append("UNMEASURED\tLOSS,START\t%s\tno api-request records" % label)
        elif rec["start_state"] == "no_shape" and usages:
            unmeasured_kinds.append("UNMEASURED\tSTART\t%s\tno api-request-shape record for its first request" % label)
        if not t["any_usage"]:
            kinds[kind]["unmeasured"] += 1
            unmeasured.append("UNMEASURED\t%s\tno usage field on any request" % label.split("\tentrypoint=")[0])
            continue
        if not usages:
            continue
        kinds[kind]["transcripts"] += 1
        kinds[kind]["usages"].extend(usages)
        contexts = [context_size.context_of(u) for u in usages]
        pairs, floors, stretches = judge(t, a.context_line)
        if any(band >= 1 for _, band in pairs):
            kinds[kind]["over"] += 1
        kinds[kind]["pairs"].extend(pairs)
        kinds[kind]["floors"].extend(floors)
        kinds[kind]["stretches"].extend(stretches)
        kinds[kind]["per"].append((t["compactions"], sum(contexts)))
        tt = totals(usages)
        first_ts, first_u = t["first"]
        first_write = num(first_u.get("cache_creation_input_tokens"))
        if kind == "subagent" and first_ts is not None and since <= first_ts < until:
            starts.append(first_write)
        if kind == "main":
            by_entry.setdefault(t["entrypoint"] or "unknown", [0, []])
            by_entry[t["entrypoint"] or "unknown"][0] += 1
            by_entry[t["entrypoint"] or "unknown"][1].extend(usages)
        rows.append("SESSION\t%s\trequests=%d\tinput=%d\tcache_read=%d\tcache_write=%d\thit_rate=%s"
                    "\tfirst_write=%d\tfirst_read=%d\tlines_without_usage=%d"
                    % (label, tt["requests"], tt["input"], tt["read"], tt["write"],
                       rate(tt["read"], tt["all"]), first_write,
                       num(first_u.get("cache_read_input_tokens")), t["no_usage"]))

    if not kinds["main"]["usages"] and not kinds["subagent"]["usages"]:
        if a.post:
            print("NO REQUESTS IN WINDOW: between %s and %s, of which each kind of record has %s"
                  % (iso(since), iso(until), " ".join(reading.window_fields())))
            return 1
        print("\n".join(out))
        print("NO REQUESTS IN WINDOW: no transcript under %s recorded a usage field between %s and %s"
              % (a.root, iso(since), iso(until)))
        return 1

    tail = ["MALFORMED\tlines=%d\tunreadable_files=%d\tuntimed_requests=%d"
            % (counters["malformed"], counters["unreadable"], counters["untimed"]), "END"]
    if a.post:
        named = {r["n"]: post_kind(r, a.agents) for r in recs}
        post = [out[0]] + kind_rows(recs, until, True, lambda r: named[r["n"]]) + tail
        faults = post_faults(post, set(named.values()))
        if faults:
            print("POST REFUSED: %d fields are not totals by kind or by part (%s)" % (len(faults), "; ".join(faults[:5])))
            return 1
        print("\n".join(post))
        return 0

    if not a.summary:
        out.extend(rows)
    out.extend(unmeasured)
    for kind in ("main", "subagent"):
        k = kinds[kind]
        tt = totals(k["usages"])
        out.append("SUMMARY\t%s\ttranscripts=%d\tunmeasured=%d\trequests=%d\tinput=%d\tcache_read=%d"
                   "\tcache_write=%d\twrite_5m=%d\twrite_1h=%d\thit_rate=%s"
                   % (kind, k["transcripts"], k["unmeasured"], tt["requests"], tt["input"], tt["read"],
                      tt["write"], tt["w5"], tt["w1"], rate(tt["read"], tt["all"])))
        if kind == "main":
            for entry in sorted(by_entry):
                n, us = by_entry[entry]
                et = totals(us)
                out.append("SUMMARY\tmain\tentrypoint=%s\ttranscripts=%d\trequests=%d\tinput=%d"
                           "\tcache_read=%d\tcache_write=%d\twrite_5m=%d\twrite_1h=%d\thit_rate=%s"
                           % (entry, n, et["requests"], et["input"], et["read"], et["write"],
                              et["w5"], et["w1"], rate(et["read"], et["all"])))
    for kind in ("main", "subagent"):
        k = kinds[kind]
        contexts = [c for c, _ in k["pairs"]]
        over = [c for c, band in k["pairs"] if band >= 1]
        whole = [c for c in contexts if c // a.context_line >= 1]
        out.append("CONTEXT\t%s\tline=%d\ttranscripts_over=%d\trequests_over=%d\tshare_of_requests=%s"
                   "\tshare_of_tokens=%s\twhole_context_requests_over=%d"
                   % (kind, a.context_line, k["over"], len(over), rate(len(over), len(contexts)),
                      rate(sum(over), sum(contexts)), len(whole)))
    for kind in ("main", "subagent"):
        k = kinds[kind]
        firsts = [c for where, c in k["floors"] if where == "start"]
        afters = [c for where, c in k["floors"] if where == "after"]
        out.append("FLOOR\t%s\tsession_starts=%d\t%s\tafter_compaction=%d\t%s"
                   % (kind, len(firsts), spread(firsts), len(afters), spread(afters)))
        crossed = [n for n in k["stretches"] if n is not None]
        out.append("STRETCHES\t%s\tline=%d\tstretches=%d\tcrossed=%d\tmedian_requests_to_cross=%s"
                   % (kind, a.context_line, len(k["stretches"]), len(crossed),
                      ("%d" % statistics.median(crossed)) if crossed else "n/a"))
    per = kinds["main"]["per"]
    hit = [(c, tok) for c, tok in per if c >= a.compactions]
    out.append("COMPACTIONS\tmain\tnudge_at=%d\ttranscripts=%d\tat_or_over=%d\tshare_of_tokens=%s\tmax=%d"
               % (a.compactions, len(per), len(hit), rate(sum(tok for _, tok in hit), sum(tok for _, tok in per)),
                  max([c for c, _ in per] or [0])))
    if starts:
        med = statistics.median(starts)
        ratio = ("%.1fx" % (med / rule_tokens)) if rule_tokens > 0 else "n/a"
        out.append("STARTUP\tsubagent\tstarts=%d\tmedian_first_write=%d\ttotal_first_write=%d"
                   "\tmedian_vs_rules=%s" % (len(starts), med, sum(starts), ratio))
    else:
        out.append("STARTUP\tsubagent\tstarts=0\tno subagent made its first request in the window")
    out.extend(unmeasured_kinds)
    out.extend(kind_rows(recs, until, False, lambda r: r["kind"]))
    out.extend(tail)
    print("\n".join(out))
    return 0


def start_state(rec, since, until):
    """Whether the transcript's first request can be sized, and the tokens its usage says it sent."""
    req = rec["first_req"]
    if not rec["has_req"] or req is None:
        return "no_req", None
    if req["ts"] is None or not since <= req["ts"] < until:
        return "outside", None
    tokens = None
    for i, inf in enumerate(rec["info"]):
        if inf["req"] is req:
            u = rec["requests"][i][2]
            tokens = (num(u.get("input_tokens")) + num(u.get("cache_read_input_tokens"))
                      + num(u.get("cache_creation_input_tokens")))
            break
    if req["shape"] not in rec["shapes"]:
        return "no_shape", tokens
    return "measured", tokens


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
