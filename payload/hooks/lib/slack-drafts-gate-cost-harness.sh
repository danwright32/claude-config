#!/usr/bin/env bash
several=""
notes_n=0
phase_notes=""
live_phase_notes=""
suite_note() { notes_n=$((notes_n + 1)); printf 'SUITE-NOTE %s\n' "$1"; }
cost_case() {  # <the check's name> <cost.py's answer> [<the issue the line is filed under>]
  case "$2" in
    "unmeasured: "*) echo "SUITE-PART-UNMEASURED ${3:-#3170}: $1: ${2#unmeasured: }" ;;
    *) check "$1" "$2" ;;
  esac
}
live_case() {  # <the check's name> <cost.py's answer>
  case "$2" in
    "judging it took"*) check "$1" ok ;;
    *) cost_case "$1" "$2" "#3406" ;;
  esac
}
cost_limit() {
  local platform="${2:-$(uname -s)}"
  case "$1" in
    one-lesson) case "$platform" in Darwin) echo 36 ;; *) echo 46 ;; esac ;;
    short-budget) cost_limit one-lesson "$platform" ;;
    suite-cold) case "$platform" in Darwin) echo 67 ;; *) echo line:1.178:2.25:53.5:0.0768 ;; esac ;;
    suite-live) case "$platform" in Darwin) echo 74 ;; *) echo line:1.293:2.25:53.5:0.0768 ;; esac ;;
    own-suite) case "$platform" in Darwin) echo 17 ;; *) echo 18 ;; esac ;;
    own-suite-folder) echo 75 ;;  # no run fails on it: lib/slack-drafts-gate-cost-folder.sh (#4991)
    *) echo "no cost limit is set for $1" >&2; return 1 ;;
  esac
}
limit_words() {  # <a limit, as cost_limit gives it> <the yardstick sample, as cost_unit gives it>
  case "$1" in
    line:*) awk -F: -v s="$2" '{ printf "%.1f percent of the line by the runner\047s speed, %s s and %s units of the yardstick\047s %s sample,", ($2 - 1) * 100, $3, $4, s }' <<< "$1" ;;
    *) printf "%s units of the yardstick's %s sample" "$1" "$2" ;;
  esac
}
cost_unit() {
  local platform="${2:-$(uname -s)}"
  case "$1" in
    suite-cold|suite-live) case "$platform" in Darwin) echo least ;; *) echo median ;; esac ;;
    one-lesson|short-budget|own-suite|own-suite-folder) echo least ;;
    *) echo "no yardstick sample is set for $1" >&2; return 1 ;;
  esac
}
cost_reference() {
  case "$1" in
    commit) echo e360e95f962a79888d7c32f19f94fe5d841c9667 ;;
    one-lesson) echo 16.5 ;;
    short-budget) cost_reference one-lesson ;;
    three-lessons) echo 13 ;;
    suite-cold) echo 11 ;;
    *) echo "no share over the reference gate is set for $1" >&2; return 1 ;;
  esac
}
if [ -n "$CS" ]; then
  cat > "$T/cost.py" <<'PY'
import importlib.util, json, math, os, re, resource, statistics, subprocess, sys, tempfile, time
sys.dont_write_bytecode = True
sys.stdout.reconfigure(errors="replace")
hook, cs = sys.argv[1], sys.argv[2]
LINE = None
if sys.argv[3].startswith("line:"):
    try:
        LINE = tuple(float(x) for x in sys.argv[3].split(":")[1:])
    except ValueError:
        LINE = ()
    if len(LINE) != 4 or not all(x > 0 and math.isfinite(x) for x in LINE) or LINE[0] < 1:
        print("the limit %s is not one this check reads: a line is line:<headroom>:<seconds>:<units>:<fastest unit>, four numbers above zero with a headroom of 1 or more, so no limit could be placed (#3863)" % sys.argv[3]); sys.exit()
else:
    fixed_ceiling = float(sys.argv[3])
REF_HOOK = os.environ.get("SLACK_GATE_COST_REFERENCE_HOOK", "")
REF_OVER = None
if REF_HOOK:
    try:
        REF_OVER = float(os.environ.get("SLACK_GATE_COST_OVER_REFERENCE", ""))
    except ValueError:
        REF_OVER = float("nan")
    if not (REF_OVER >= 0 and math.isfinite(REF_OVER)):
        print("SLACK_GATE_COST_OVER_REFERENCE is %r, and a case held to a reference gate needs the percent it may cost over that gate, a number of 0 or more, so no limit could be placed (#4054)" % os.environ.get("SLACK_GATE_COST_OVER_REFERENCE")); sys.exit()
ref_secs = []
def unit_ceiling_at(unit):
    """The limit in units this case was given from outside, for a runner whose unit takes this many seconds."""
    if LINE is None:
        return fixed_ceiling
    headroom, seconds, units, fastest = LINE
    return headroom * (units + seconds / max(unit, fastest))
def ceiling_at(unit):
    """The limit in units for a runner whose yardstick unit takes this many seconds."""
    if REF_HOOK:
        return (1 + REF_OVER / 100) * min(ref_secs) / unit
    return unit_ceiling_at(unit)
line = sys.argv[5] if sys.argv[4] == "--line" else " ; ".join("%s lesson %s" % (cs, l) for l in sys.argv[4:])
try:
    spec = importlib.util.spec_from_file_location("gate_yardstick", os.environ["SLACK_GATE_YARDSTICK"])
    ys = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ys)
except Exception as e:
    print("the yardstick could not be loaded from SLACK_GATE_YARDSTICK (%r): %s" % (os.environ.get("SLACK_GATE_YARDSTICK"), e)); sys.exit()
def yard():
    return ys.sample(time.process_time)
replay = None
if os.environ.get("SLACK_GATE_COST_REPLAY"):
    with open(os.environ["SLACK_GATE_COST_REPLAY"], encoding="utf-8", errors="replace") as f:
        replay = json.load(f)
    if isinstance(replay, dict):
        replay_yard = list(replay["yard"])
        replay = list(replay["judgements"])
        def yard():
            if not replay_yard:
                print("the replayed record ran out of yardstick samples, so its unit cannot be read"); sys.exit()
            return float(replay_yard.pop(0))
    else:
        yard = lambda: 1.0
UNIT_KIND = os.environ.get("SLACK_GATE_COST_UNIT", "least")
if UNIT_KIND not in ("least", "median"):
    print("SLACK_GATE_COST_UNIT is %r, and the unit is the least or the median yardstick sample" % UNIT_KIND); sys.exit()
if LINE is not None and UNIT_KIND != "median":
    print("a limit that follows the runner's speed is read at the median yardstick sample, and SLACK_GATE_COST_UNIT is %r (#3863)" % UNIT_KIND); sys.exit()
def unit_of(samples):
    unit = statistics.median(samples) if UNIT_KIND == "median" else min(samples)
    if not (unit > 0 and math.isfinite(unit)):
        print("the runner's speed could not be measured: the %s yardstick sample read %r s, which is no time a unit of work can take, so no reading can be held to a limit and this case fails (#3863)" % (UNIT_KIND, unit)); sys.exit()
    return unit
samples = [yard() for _ in range(5)]
def payload_for(command):
    return json.dumps({"session_id": "s", "transcript_path": "/tmp/t.jsonl", "cwd": os.environ.get("SLACK_GATE_COST_CWD") or "/", "permission_mode": "auto",
                       "hook_event_name": "PreToolUse", "tool_name": "Bash",
                       "tool_input": {"command": command, "description": "d"}, "tool_use_id": "t"})
PAYLOAD = payload_for(line)
cache = os.environ.get("SLACK_GATE_CACHE_DIR", "")
cold = bool(cache) and os.path.isdir(cache) and not os.listdir(cache)
trace = os.path.join(os.path.dirname(cache.rstrip("/")), "cost-cache-trace.log") if cache else ""
tree_caches = []
replay_reference, replay_reads = [], None
def judge(env, hook=hook, payload=None, own=True):
    """One judgement: the finished process, its processor seconds, and what the cache traced for it."""
    global replay_reads
    payload = PAYLOAD if payload is None else payload
    if replay is not None:
        r = replay.pop(0)
        ref = r.get("reference", [])
        replay_reference.extend(ref if isinstance(ref, list) else [ref])
        if r.get("reads"):
            replay_reads = (replay_reads or []) + list(r["reads"])
        return subprocess.CompletedProcess(["replay"], r.get("exit", 0), "", r.get("stderr", "")), float(r["seconds"] if "seconds" in r else r["units"]), list(r["said"])
    if trace:
        env["SLACK_GATE_CACHE_TRACE"] = trace
    at = os.path.getsize(trace) if trace and os.path.exists(trace) else 0
    was = resource.getrusage(resource.RUSAGE_CHILDREN)
    p = subprocess.run(["bash", hook], input=payload, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
    now = resource.getrusage(resource.RUSAGE_CHILDREN)
    if own:
        tree_caches.append(env.get("SLACK_GATE_CACHE_DIR", ""))
    said = []
    if trace and os.path.exists(trace):
        with open(trace, errors="replace") as f:
            f.seek(at)
            said = [s for s in f.read().splitlines() if not s.startswith("parse ")]
    return p, (now.ru_utime - was.ru_utime) + (now.ru_stime - was.ru_stime), said
def judge_reference(step_clock):
    """One judgement of the same line by the reference gate, from an empty cache of its own: its
    processor seconds. Where this case's reading was taken on the step clock, the gate's seconds
    having run out, so is this one, and so is one that runs out of them itself: the two are
    compared as work, which no clock ends. A reference gate that refuses the line gives no limit,
    and the case fails in words, never passes and never answers unmeasured."""
    if replay is not None:
        if not replay_reference:
            print("the replayed record ran out of reference readings, so no limit could be read from it"); sys.exit()
        r = replay_reference.pop(0)
        if isinstance(r, dict):
            print("the reference gate refused the line (exit %d): %s, so no limit could be read from it (#4054)" % (r.get("exit", 0), r.get("stderr", "")[:200])); sys.exit()
        return float(r)
    for on_steps in ((True,) if step_clock else (False, True)):
        env = dict(os.environ)
        if env.get("SLACK_GATE_PHASE_LOG"):
            env["SLACK_GATE_PHASE_LOG"] += ".reference"
        env["SLACK_GATE_CACHE_DIR"] = tempfile.mkdtemp(dir=os.path.dirname(cache.rstrip("/")))
        if on_steps:
            env.update(HOOK_TESTS_RUNNING="1", SLACK_GATE_TICK_BUDGET="1000000000")
        p, spent, _ = judge(env, REF_HOOK, REF_PAYLOAD, own=False)
        if p.returncode == 0:
            return spent
        if "ran out of time judging this call" not in p.stderr:
            break
    print("the reference gate refused the line (exit %d) after %.1f s of processor time: %s, so no limit could be read from it (#4054)" % (p.returncode, spent, p.stderr[:200])); sys.exit()
REF_PAYLOAD = payload_for(os.environ.get("SLACK_GATE_COST_REFERENCE_LINE") or line) if REF_HOOK else None
if REF_HOOK and replay is None and not cold:
    print("a case held to a reference gate starts from an empty cache folder, and SLACK_GATE_CACHE_DIR is %r, so the two readings would not be the same work (#4054)" % cache); sys.exit()
unfilled_log = os.path.join(os.path.dirname(cache.rstrip("/")), "cost-cache-unfilled.log") if cache else ""
ran_out_before = None
if unfilled_log and os.path.exists(unfilled_log):
    with open(unfilled_log, encoding="utf-8", errors="replace") as f:
        for l in f:
            parts = l.rstrip("\n").split("\t")
            if len(parts) == 3 and parts[0] == os.path.basename(cache.rstrip("/")):
                ran_out_before = (parts[1], parts[2])
cold = cold and not ran_out_before
warm = bool(cache) and os.path.isdir(cache) and not cold
NOTHING_KEPT = ("miss: no entry", "miss: no signing key")
UNFILLED = "unmeasured: the cache this case was handed was never filled: the judgement that fills it (%s) ran out of the gate's seconds on this machine, after %s, and a judgement that runs out is not kept. "
filled_here = ""
ratios, ran_out, unfit = [], [], []
taken = []
need =int(os.environ.get("SLACK_GATE_COST_SAMPLES", "1"))
for attempt in range(max(need, int(os.environ.get("SLACK_GATE_COST_ATTEMPTS", "3")))):
    env = dict(os.environ)
    if cold and attempt:
        env["SLACK_GATE_CACHE_DIR"] = tempfile.mkdtemp(dir=os.path.dirname(cache.rstrip("/")))
    p, spent, said = judge(env)
    samples += [yard(), yard()]
    unit = unit_of(samples)
    if p.returncode != 0 and cold and env.get("HOOK_TESTS_RUNNING") != "1" and "ran out of time judging this call" in p.stderr:
        ran_out.append((spent, unit))
        if not attempt:
            with open(unfilled_log, "a", encoding="utf-8", errors="replace") as f:
                f.write("%s\t%s\t%s\n" % (os.path.basename(cache.rstrip("/")), os.environ.get("SLACK_GATE_COST_LABEL", "?"),
                        "%.1f s at %.3f s a unit" % (spent, unit)
                        + (", provisional: the median of the %d yardstick samples taken by then" % len(samples) if UNIT_KIND == "median" else "")))
        env.update(HOOK_TESTS_RUNNING="1", SLACK_GATE_TICK_BUDGET="1000000000",
                   SLACK_GATE_CACHE_DIR=tempfile.mkdtemp(dir=os.path.dirname(cache.rstrip("/"))))
        p, spent, said = judge(env)
        samples += [yard(), yard()]
        unit = unit_of(samples)
    empty = bool(warm and ran_out_before and not ratios and "hit" not in said and any(s in NOTHING_KEPT for s in said))
    if p.returncode != 0:
        if empty and "ran out of time judging this call" in p.stderr:
            print((UNFILLED + "This case's first judgement found nothing kept and ran out as well, after %.1f s of processor time at %.3f s a unit, where the cache traced %s, so nothing could be kept on this machine and no answer from the cache was there to measure")
                  % (ran_out_before + (spent, unit, " | ".join(s[:80] for s in said)))); sys.exit()
        print("the line was refused (exit %d) after %.1f s of processor time: %s" % (p.returncode, spent, p.stderr[:200])); sys.exit()
    ratios.append((spent / unit, spent, unit))
    taken.append(len(samples))
    if UNIT_KIND == "median":
        ratios = [(s / unit, s, unit) for _, s, _ in ratios]
        taken = [len(samples)] * len(ratios)
    afresh = "hit" not in said and any(s.startswith(("miss: ", "off: ")) for s in said)
    if empty:
        filled_here = " | ".join(s[:80] for s in said)
    elif (cold and not afresh) or (warm and "hit" not in said):
        unfit.append((len(ratios) - 1, " | ".join(s[:80] for s in said) or "nothing"))
    if REF_HOOK:
        on_steps = env.get("HOOK_TESTS_RUNNING") == "1"
        while len(ref_secs) < 2:
            ref_secs.append(judge_reference(on_steps))
        if len(ratios) > 1 and min(r[1] for r in ratios) > (1 + REF_OVER / 100) * min(ref_secs):
            ref_secs.append(judge_reference(on_steps))
    if len(ratios) >= need and min(ratios)[0] <= ceiling_at(min(ratios)[2]):
        break
ratio, spent, unit = min(ratios)
ceiling = ceiling_at(unit)
ceiling_text = "%s" % ceiling if LINE is None and not REF_HOOK else "%.1f" % ceiling
unit_ceiling = unit_ceiling_at(unit)
ran_out_text = ["%.1f s at %.3f s a unit" % (s, unit if UNIT_KIND == "median" else u) for s, u in ran_out]
unfit = ["sample %d, %.1f units, where the cache traced %s" % (i + 1, ratios[i][0], t) for i, t in unfit]
if filled_here:
    filled_here = "%.1f units, where the cache traced %s" % (ratios[0][0], filled_here)
log = os.environ.get("SLACK_GATE_COST_LOG")
if log:
    with open(log, "a", encoding="utf-8", errors="replace") as f:
        f.write("%s %s: %.1f (%.2f s of processor time, unit %.3f s, ceiling %s, samples %s%s%s; %s)\n"
                % (os.environ.get("SLACK_GATE_COST_LABEL", "?"), line[-40:], ratio, spent, unit, ceiling_text,
                   ", ".join("%.1f" % r[0] for r in ratios),
                   "; the gate's 11 s ran out on this machine, after %s, so those were read on the step clock"
                   % " and ".join(ran_out_text) if ran_out else "",
                   "; the cache was never filled, the judgement that fills it having run out of the gate's seconds after %s, so the first reading here filled it"
                   % ran_out_before[1] if filled_here else "",
                   "seconds per reading %s; yardstick per reading %s; yardstick %d samples %s; yardstick least %.4f, median %.4f, greatest %.4f"
                   % (", ".join("%.3f" % r[1] for r in ratios),
                      ", ".join(("%.4f median of %d" if UNIT_KIND == "median" else "%.4f from %d") % (r[2], n) for r, n in zip(ratios, taken)),
                      len(samples), ", ".join("%.4f" % y for y in samples),
                      min(samples), statistics.median(samples), max(samples))
                   + ("; ceiling by the runner's speed, %s times %s units and %s s over the unit, the unit read as no faster than %s s" % (LINE[0], LINE[2], LINE[1], LINE[3]) if LINE is not None and not REF_HOOK else "")
                   + ("; ceiling by the reference gate, %g percent over its least of %d readings, %s s; by the unit limit alone, %.1f, %s"
                      % (REF_OVER, len(ref_secs), " and ".join("%.3f" % r for r in ref_secs), unit_ceiling, "inside" if ratio <= unit_ceiling else "past") if REF_HOOK else "")
                   + ("; held past this ceiling, a control" if os.environ.get("SLACK_GATE_COST_HELD_PAST") == "1" else "")))
if unfit:
    print("%d of the %d samples of this measurement from %s, so the least of them (%s) is not the cost this limit is for: %s"
          % (len(unfit), len(ratios),
             "an empty cache were not shown to be judged afresh" if cold else "a filled cache were not answered from it",
             ", ".join("%.1f" % r[0] for r in ratios), "; ".join(unfit)))
    sys.exit()
if filled_here and ratio <= ceiling:
    later = ratios[1:]
    print((UNFILLED + "So the first sample here did the whole work, %s, and %s; an answer from a judgement kept by an earlier measurement was not measured")
          % (ran_out_before + (filled_here,
             "the %d after it %s answered from the cache, at %s units" % (len(later), "was" if len(later) == 1 else "were", ", ".join("%.1f" % r[0] for r in later))
             if later else "no sample was taken after it")))
    sys.exit()
def untouched():
    """What shows this change cannot have moved this reading, in words, or None."""
    path = os.environ.get("SLACK_GATE_COST_CHANGED", "")
    if not path:
        return None
    try:
        with open(path, errors="surrogateescape") as f:
            rows = f.read().split("\0")
    except OSError:
        return None
    if len(rows) < 2 or not rows[0].startswith("/") or not rows[1]:
        return None
    root, base = os.path.realpath(rows[0]), rows[1]
    names = [c.rstrip("/") for c in rows[2:] if c]
    changed = [os.path.join(root, c) for c in names]
    written = set(changed) | set(os.path.normpath(os.path.join(rows[0], c)) for c in names)
    def paths_asked(questions):
        """[(the kind of question, the path it is about)] for one judgement's questions, each as a
        kept judgement holds it (the kind, its arguments, its answer), or None where one of them
        cannot be read as a path.
        A question about a path is one of the kinds named here, and its first argument is the path;
        a question about the first bytes of a file carries their number after it. A path written
        from the directory the judgement ran in is read under the one directory its own getcwd
        question answered. A question of the environment, of that directory or of a user's home
        names no path. Any other question (another kind, an argument that is no text, more
        arguments than the kind takes, a path from a directory the judgement did not name) is
        about a path this cannot name, so no change can be shown to leave it alone."""
        ran_in = set(q[2][1] for q in questions
                     if q[0] == "getcwd" and len(q) > 2 and isinstance(q[2], list) and len(q[2]) == 2
                     and q[2][0] == "ok" and isinstance(q[2][1], str) and q[2][1].startswith("/"))
        got = []
        for q in questions:
            kind, args = q[0], q[1]
            if kind in ("env", "getcwd", "home"):
                continue
            if kind not in ("isfile", "isdir", "exists", "lexists", "islink", "realpath", "listdir", "dirsplit", "glob", "read", "head"):
                return None
            if not isinstance(args, list) or not args or not isinstance(args[0], str):
                return None
            if len(args) > 1 and not (kind == "head" and len(args) == 2 and type(args[1]) is int):
                return None
            asked = args[0]
            if not asked.startswith("/"):
                if len(ran_in) != 1:
                    return None
                asked = os.path.join(next(iter(ran_in)), asked)
            got.append((kind, asked))
        return got
    reads = None
    if replay is not None:
        try:
            reads = paths_asked([["read", [r]] if isinstance(r, str) else [r[0], [r[1]]] + list(r[2:]) if isinstance(r[1], str) else list(r)
                                 for r in replay_reads or []])
        except (KeyError, TypeError, IndexError):
            return None
    else:
        for d in tree_caches:
            try:
                names = [n for n in os.listdir(d) if n.endswith(".json") and not n.startswith("parse-")]
            except OSError:
                continue
            for n in names:
                try:
                    with open(os.path.join(d, n), encoding="utf-8", errors="replace") as f:
                        entry = json.load(f)
                    asked = paths_asked(entry["reads"])
                except (OSError, ValueError, KeyError, TypeError, IndexError):
                    return None
                if asked is None:
                    return None
                reads = (reads or []) + asked
    if not reads:
        return None
    def asked_about(op, r):
        """The path a question is about. A pattern is asked about as the folder before the first
        part of it that holds a wildcard, since a new entry anywhere under that folder can match."""
        if op != "glob":
            return r
        fixed = re.split(r"[*?\[]", r, maxsplit=1)[0]
        return fixed[:fixed.rfind(os.sep)] or os.sep
    for a in set(os.path.normpath(asked_about(op, r)) for op, r in reads):
        if any(a == c or a.startswith(c + os.sep) for c in written):
            return None
    reads = sorted(set((op, os.path.realpath(asked_about(op, r))) for op, r in reads))
    judged = os.path.dirname(os.path.realpath(hook))
    named = os.environ.get("SLACK_GATE_COST_GATE_DIR", "")
    if not named and not (judged + os.sep).startswith(root.rstrip(os.sep) + os.sep):
        return None
    gates = set([judged] + ([os.path.realpath(named)] if named else []))
    own = set(os.path.join(g, n) for g in gates for n in ("slack-drafts-only-gate.sh", "slack_drafts_only_gate.py"))
    libs = [os.path.join(g, "lib") for g in gates]
    stood = {}
    def stood_before(folder):
        """Whether this folder was one in the commit compared with, by git's own word. The checkout
        itself was, and so was every folder above it, which no path inside the checkout can change:
        the gate asks whether the directory a command starts in is one, and that can be /."""
        if folder == root or root.startswith(folder.rstrip(os.sep) + os.sep):
            return True
        if folder not in stood:
            try:
                p = subprocess.run(["git", "-C", root, "cat-file", "-t", "%s:%s" % (base, os.path.relpath(folder, root))], capture_output=True, text=True, encoding="utf-8", errors="replace")
                stood[folder] = p.returncode == 0 and p.stdout.strip() == "tree"
            except OSError:
                stood[folder] = False
        return stood[folder]
    for c in changed:
        if c in own or any(c == l or c.startswith(l + os.sep) for l in libs):
            return None
        for op, r in reads:
            if r == c or r.startswith(c + os.sep):
                return None
            if c.startswith(r.rstrip(os.sep) + os.sep):
                inner = os.path.join(r, os.path.relpath(c, r).split(os.sep)[0])
                if op in ("isdir", "isfile", "exists", "lexists", "islink", "realpath") and os.path.isdir(r) and stood_before(r):
                    continue
                if op in ("listdir", "dirsplit") and inner != c and os.path.isdir(inner) and stood_before(inner):
                    continue
                return None
    return "%d files read, %d paths changed against %s" % (len(set(r for op, r in reads if op in ("read", "head"))), len(changed), base[:9])
if ratio > ceiling:
    why = untouched()
    if why:
        print("unmeasured: this change touches nothing this judgement read (%s), nor the gate's own code, so the reading is the cost that commit already had and is not held against this change: %.1f units against the limit of %s, in each of %d samples (%s)%s"
              % (why, ratio, ceiling_text, len(ratios), ", ".join("%.1f" % r[0] for r in ratios),
                 ", the limit being %g percent over the %.3f s the reference gate took at its least of %d readings (#4054)" % (REF_OVER, min(ref_secs), len(ref_secs)) if REF_HOOK else " (#4054)"))
        sys.exit()
if (ratio > ceiling and ran_out and len(ran_out) == len(ratios)
        and os.environ.get("SLACK_GATE_COST_RAN_OUT_UNMEASURED") == "1"):
    print("unmeasured: every judgement of this case ran out of the gate's seconds on this machine, after %s, so each was read on the step clock instead, at %s units against the limit of %s, and a reading taken only on the step clock is not held to the limit, while a sample that finishes inside the seconds is held to it as ever (#3406)"
          % (" and ".join(ran_out_text), ", ".join("%.1f" % r[0] for r in ratios), ceiling_text))
    sys.exit()
print("ok" if ratio <= ceiling else "judging it took at least %.1f s of processor time, %.1f units of the fixed yardstick (%.3f s each), past %s, in each of %d samples (%s)"
      % (spent, ratio, unit, ceiling_text, len(ratios), ", ".join("%.1f" % r[0] for r in ratios))
      + (", the limit for a runner of this speed being %s times %s units and %s s over its unit (#3863)" % (LINE[0], LINE[2], LINE[1]) if LINE is not None and not REF_HOOK and ratio > ceiling else "")
      + (", the limit being %g percent over the %.3f s the reference gate took at its least of %d readings on this machine in this run (#4054)" % (REF_OVER, min(ref_secs), len(ref_secs)) if REF_HOOK and ratio > ceiling else ""))
PY
  export SLACK_GATE_COST_LOG="$T/cost.log" SLACK_GATE_YARDSTICK="$DIR/lib/gate-yardstick.py"
  ref_commit="$(cost_reference commit)"
  reference_unpack() {
    local commit="$1" into="$2" g held="" looked=""
    shift 2
    ref_tree=""
    for g in "$@"; do
      [ -n "$g" ] || continue
      case ", $looked, " in *", $g, "*) continue ;; esac
      looked="$looked${looked:+, }$g"
      git -C "$g" cat-file -e "$commit^{commit}" 2>/dev/null || continue
      held="$g"
      rm -rf "$into" 2>/dev/null; mkdir -p "$into" 2>/dev/null && git -C "$g" archive "$commit" 2>/dev/null | tar -x -C "$into" 2>/dev/null
      if [ -f "$into/claude-sync" ] && [ -f "$into/payload/hooks/slack-drafts-only-gate.sh" ]; then ref_tree="$into"; return 0; fi
    done
    if [ -n "$held" ]; then
      echo "SUITE-PART-UNMEASURED #4054: the checkout at $held holds commit ${commit:0:9}, whose gate the four cold cost cases are held to a share over, and its tree could not be unpacked into $into with its claude-sync and its gate, so each of the four was held to its limit in units in place of its share over that gate"
    else
      echo "SUITE-PART-UNMEASURED #4054: no checkout here holds commit ${commit:0:9}, whose gate the four cold cost cases are held to a share over (looked in: ${looked:-no checkout at all}), so each of the four was held to its limit in units in place of its share over that gate; a clone with the whole history holds it"
    fi
  }
  reference_unpack "$ref_commit" "$T/reference" "$REPO" "$(dirname "$CS")" > "$T/reference.out" 2>&1
  cat "$T/reference.out"
  cost_base_of() {
    local base head
    base="$(git -C "$1" merge-base HEAD origin/main 2>/dev/null)" || return 0
    head="$(git -C "$1" rev-parse HEAD 2>/dev/null)" || return 0
    [ -n "$base" ] && [ -n "$head" ] || return 0
    if [ "$base" = "$head" ]; then
      [ "${GITHUB_EVENT_NAME:-}" = push ] && [ -f "${GITHUB_EVENT_PATH:-}" ] || return 0
      base="$(python3 -B -c '
import json, re, sys
sys.stdout.reconfigure(errors="replace")
try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
        event = json.load(f)
except (OSError, ValueError):
    sys.exit()
if not isinstance(event, dict) or event.get("after") != sys.argv[2]:
    sys.exit()
before = event.get("before")
if isinstance(before, str) and re.fullmatch("[0-9a-f]{40}", before) and before.strip("0") and before != sys.argv[2]:
    print(before)
' "$GITHUB_EVENT_PATH" "$head" 2>/dev/null)" || return 0
      [ -n "$base" ] && git -C "$1" cat-file -e "$base^{commit}" 2>/dev/null && git -C "$1" merge-base --is-ancestor "$base" "$head" 2>/dev/null || return 0
    fi
    printf '%s\n' "$base"
  }
  cost_changed_list() {
    { printf '%s\0%s\0' "$1" "$2" && git -C "$1" diff --no-renames --name-only -z "$2" -- \
      && git -C "$1" --no-optional-locks status --porcelain=v1 -z --no-renames --untracked-files=all --ignored=traditional \
      | python3 -B -c 'import sys; sys.stdout.buffer.write(b"".join(sorted(e[3:] + b"\0" for e in sys.stdin.buffer.read().split(b"\0") if e[:3] in (b"?? ", b"!! "))))'; } > "$3" 2>/dev/null
  }
  cost_changed=""
  cost_base=""
  if [ -n "$REPO" ]; then
    cost_base="$(cost_base_of "$REPO")"
    if [ -n "$cost_base" ] && cost_changed_list "$REPO" "$cost_base" "$T/cost-changed.txt"; then
      cost_changed="$T/cost-changed.txt"
    fi
  fi
  ref_off() { unset SLACK_GATE_COST_REFERENCE_HOOK SLACK_GATE_COST_REFERENCE_LINE SLACK_GATE_COST_OVER_REFERENCE SLACK_GATE_COST_CHANGED SLACK_GATE_COST_GATE_DIR; }
  ref_on() {
    ref_off
    [ -n "$ref_tree" ] || return 0
    export SLACK_GATE_COST_REFERENCE_HOOK="$ref_tree/payload/hooks/slack-drafts-only-gate.sh" SLACK_GATE_COST_REFERENCE_LINE="$2"
    SLACK_GATE_COST_OVER_REFERENCE="$(cost_reference "$1")"; export SLACK_GATE_COST_OVER_REFERENCE
    [ -z "$cost_changed" ] || export SLACK_GATE_COST_CHANGED="$cost_changed" SLACK_GATE_COST_GATE_DIR="$DIR"
  }
  ref_off
  within() {  # <case> <the limit in units, in words>
    if [ -n "$ref_tree" ]; then printf '%s percent of what the gate at %s takes on this machine in the same run' "$(cost_reference "$1")" "${ref_commit:0:9}"; else printf '%s' "$2"; fi
  }
  cost_control
  lesson_cs="$CS"; [ -z "$ref_tree" ] || lesson_cs="$ref_tree/claude-sync"
  slow="$T/slow-gate"
  mkdir -p "$slow" && cp "$HOOK" "$DIR/slack_drafts_only_gate.py" "$slow/" && cp -RL "$DIR/lib" "$slow/lib"
  cat >> "$slow/lib/shell-words.py" <<'PY'
_plain_commands = commands
def commands(*a, **k):
    import time
    t = time.process_time()
    got = _plain_commands(*a, **k)
    end = time.process_time() + 10 * (time.process_time() - t)
    while time.process_time() < end:
        pass
    return got
PY
fi
return 0
