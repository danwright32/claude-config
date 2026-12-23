#!/usr/bin/env bash
several=""
# Every SUITE-NOTE this part prints goes through here and is counted, because run-all-tests shows a
# passing suite's first SUITE_NOTE_MAX of them and drops the rest (#505): the note holding the
# readings must come before the cap, and this count is how the suite knows it did (#3170).
notes_n=0
phase_notes=""
live_phase_notes=""
suite_note() { notes_n=$((notes_n + 1)); printf 'SUITE-NOTE %s\n' "$1"; }
# A cost case's answer from cost.py, counted: ok or a failure as every check is, and where cost.py
# answered unmeasured, a part this machine could not measure, in the one shape run-all-tests reads
# for that (L411, #3170, #3406, Dan's decisions of 2026-11-21, "Build it", and 2026-11-26). The line
# is printed on every run it happens in, under the suite's own line and in the run's summary, so a
# runner where this is unmeasured every time is seen as that, never as a pass (L557).
cost_case() {  # <the check's name> <cost.py's answer> [<the issue the line is filed under>]
  case "$2" in
    "unmeasured: "*) echo "SUITE-PART-UNMEASURED ${3:-#3170}: $1: ${2#unmeasured: }" ;;
    *) check "$1" "$2" ;;
  esac
}
# The answer for this tree's own copy of the claude-sync suite (suite-live, #4870), which main's
# runs watch and no run fails on alone: a reading past its limit passes, its figures in the cost
# log as every reading's are, and any answer that is no reading goes to cost_case as before.
live_case() {  # <the check's name> <cost.py's answer>
  case "$2" in
    "judging it took"*) check "$1" ok ;;
    *) cost_case "$1" "$2" "#3406" ;;
  esac
}
# The limit each cost case is held to, in units of the yardstick, for a platform (uname -s; this
# machine's when none is given). The one place the limits that differ by platform live (#3170).
# Two limits are the same on every platform and are set where they are judged, not here: three
# lessons (66) and the slow reader (1.25 times the run's own one lesson reading). The fallback
# case, where the gate's seconds run out (short-budget), takes the one lesson limit through here
# by design.
#
# ONE LESSON: 36 ON macOS AND 46 OFF IT (#3170, Dan's choice of 2026-11-25: "1.1 Limit 46 on Linux
# (Recommended)", the option reading "Your 11-23 rule, top reading plus 15%: 40.3 times 1.15. macOS
# stays 36."). The rule is the one suite-cold's limit took on 2026-11-23 (#3406): the highest
# reading that platform gave, times 1.15, to the nearest unit. Linux: 77 attempts of the tests
# workflow on 2026-11-25 printed readings; one lesson read a median of 33.0, 90 percent at or under
# 35.6, and at most 40.3 (run 45733139735 attempt 1, a Xeon 6975P-C), so 46. The fallback case read
# at most 39.3 that day, under the same 46. 5 of those 77 attempts failed the old limit of 36, every
# one on these two cases only and every one passing on the runner's own second try. The reading
# moves with the runner's processor model: the one lesson median that day ran from 35.5 on the
# fastest (EPYC 9V45) down to 29.7 on the slowest (EPYC 7763) for the same gate code. macOS keeps
# 36, set from the personal MacBook on 2026-11-15 (see the ceilings of 36 and 66 above).
# What 46 no longer catches, from the 2026-11-25 medians: a gate up to about 29 percent dearer
# passes on the fastest runner model and up to about 55 percent on the slowest; 36 already let 21
# percent through on the slowest and caught about 1 percent on the fastest. The counted work and the
# slow reader check below (1.25 times the run's own one lesson reading) are unaffected.
#
# SUITE-COLD OFF macOS: THE LIMIT FOLLOWS THE RUNNER'S SPEED (#3863, Dan's choice of 2026-11-27:
# "Limit follows machine speed (Recommended)"). It is written line:<headroom>:<seconds>:<units>:
# <fastest unit>, and cost.py holds each reading to the headroom times (<units> + <seconds> over the
# runner's unit), the unit being the whole run's median yardstick sample (cost_unit). With these
# numbers that is 63.0 units plus 2.65 s over the unit: 95.3 units on a runner at 0.0822 s a unit,
# 83.2 at 0.1314 s and 79.9 at 0.1574 s.
# Why not one number: on the same gate work the reading moves with the processor the job lands on.
# Measured from 34 pull request run attempts of 2026-11-27, the first reading had a middle of 80.5
# units on fast runners (a unit under 0.100 s), 73.3 on middle ones and 66.2 on slow ones (0.140 s
# and over), so one limit of 83.2 sat 3 percent over a fast runner's ordinary reading, which one
# runner's readings cross between runs, and 26 percent over a slow one's.
# The numbers: 2.25 s and 53.5 units are the least squares line through those 34 first readings,
# seconds against the unit the case had then. 1.178 is the headroom 83.2 had over the median
# reading of all runners (70.6). The line reads 70.6 at 0.1314 s a unit, so there the limit is 83.2;
# a slower runner gets a lower limit and a faster one a higher. 0.0768 s is the fastest runner the
# line was fitted on: a faster one is held to that runner's 97.5 units, because the line was not
# measured past it and would only raise the limit there.
# What it gives up: a rise under about 18 percent on a fast runner passes, where 83.2 caught 3 to 5
# percent. The line is two measured numbers, so when the gate's work for this command or GitHub's
# processors change a lot, fit it again from the notes a passing run prints (L316). macOS keeps 67
# by the least sample: nothing was read on a Mac.
#
# SUITE-LIVE, THIS TREE'S OWN COPY OF THAT SUITE (#4870): no run fails on it alone, so its limit
# sets only the share main's runs watch, by the line tools/gate-cost-rows.py gives the row. The same
# line, with the headroom refit so the middle reading sits at 0.850 of the limit: measured on
# 2026-12-10 over main's 20 tests runs from 48465213790 to 48681895601, whose cold case then judged
# this same copy, the reading over the line had a median of 1.099 with no trend by runner speed, and
# 1.099 over 0.850 is 1.293. macOS takes 67 scaled the same way, 74: nothing was read on a Mac.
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
# A limit as a check's name says it: a number of units of the sample it is in, or, for a limit that
# follows the runner's speed (#3863), its headroom and the line it is read from. Worded from the
# limit itself, so a name cannot say one limit while the case is held to another.
limit_words() {  # <a limit, as cost_limit gives it> <the yardstick sample, as cost_unit gives it>
  case "$1" in
    line:*) awk -F: -v s="$2" '{ printf "%.1f percent of the line by the runner\047s speed, %s s and %s units of the yardstick\047s %s sample,", ($2 - 1) * 100, $3, $4, s }' <<< "$1" ;;
    *) printf "%s units of the yardstick's %s sample" "$1" "$2" ;;
  esac
}
# The yardstick sample each cost case's readings are divided by, for a platform, the one place it
# is set (#3406). "least" is the least of the samples taken by then, as every case has been divided
# since #2918; "median" is their median. Each limit above is in the units of its own case's sample.
#
# SUITE-COLD OFF macOS: THE MEDIAN (#3406, Dan's choice of 2026-11-26: "3.65.1 Median, limit 83.2,
# Linux only (Recommended)"). Measured that day from 139 pull request run attempts of the tests
# workflow (2026-11-25 3:09 PM to 2026-11-26 11:42 AM ET), every one's printed seconds and yardstick
# samples, recorded on issue #3406: by the least sample 16 of them read past 91 on the same gate
# work, every one with a first judgement that ran out of the gate's seconds; the least sample
# catches the runner's fastest moment, while a judgement of 7 to 15 s spans its slow and fast
# spells alike. The limit set with it, 83.2, kept the headroom 91 had: 91 over the median green first
# reading by the least sample (77.2) is 1.178, times the median green first reading by the median
# sample of the whole run (70.6). That headroom is now held over a line by the runner's speed
# (#3863, cost_limit above), read at this same median. The median is the WHOLE run's (Dan's choice of 2026-11-26, picker
# 3.71: "3.71.1 Whole run median (Recommended)"), the rule 83.2 was measured with: cost.py divides
# every reading by the median of every sample the case took. Judged that way, all 139 of those run
# attempts give 137 green, none red, and 2 that cannot be told (runs 45752799634 and 45825401342,
# whose one reading, 85.1 and 84.0, would now be followed by readings CI never took). Replayed here
# on CI's own records (slack-drafts-cost-fixtures): the reds pass, the greens stay green, and a
# gate 20 percent dearer than that median green fails. macOS keeps the least and 67: nothing was
# read on a Mac.
cost_unit() {
  local platform="${2:-$(uname -s)}"
  case "$1" in
    suite-cold|suite-live) case "$platform" in Darwin) echo least ;; *) echo median ;; esac ;;
    one-lesson|short-budget|own-suite|own-suite-folder) echo least ;;
    *) echo "no yardstick sample is set for $1" >&2; return 1 ;;
  esac
}
# Each platform's limits, asked for by platform name, so a Mac run holds the Linux numbers too
# (#3170): only this machine's branch is ever judged against a reading.
# THE REFERENCE GATE (#4054, #4328). The four cases that hold a cold judgement's work (one lesson,
# three lessons, the short budget case and bash tests/test-claude-sync.sh) are held to a share over
# what the gate of one fixed commit takes for the same line, on this machine, in the same run,
# reading for reading. A limit in units of the yardstick is one number for every runner, and the
# same gate work reads apart by the runner's processor: over 431 attempts of the tests workflow
# from 2026-11-27 to 2026-12-03 three lessons had a middle first reading of 48.8 units on one
# processor model and 63.9 on another, and 27 of the 31 reds on these four cases fell on three of
# the seven models. Two gates judging the same kind of line on one machine, back to back, differ by
# what they cost and by nothing the machine adds.
# The numbers, one place: `commit` is main as it stood when those attempts were read. Each percent
# is the unit limit the case had over the middle first reading of every runner at that commit (the
# 69 attempts from 2026-12-02 2:01 PM ET on): 46 over 39.5 for one lesson, 66 over 58.4 for three,
# and the cold line's first reading at 90.9 percent of its limit, which is 10.0 percent, and 11 here
# because a first reading sits a middle 0.7 percent over the least of two beside it (the same
# attempts) and tools/ci-cold-cost-streak.sh holds the first reading's share of this limit over
# main's last runs, so that check stays where it stood. So at the middle runner one lesson and
# three lessons are held where they were (16.5 against 16.5, 13.0 against 13.0), the short budget
# case is tighter (16.5 against 17.9), and the cold line is ONE POINT LOOSER for a single run (11
# against 10.0), the price of leaving the check over main's last runs where it stood. A processor
# that read high is no longer over its limit and one that read low no longer far under: by
# processor the share is up to 13 points looser than the old limit was (three lessons, where the
# old limit sat on the middle reading) and up to 17 points tighter (the slowest unit).
# The short budget case takes one lesson's, as it took its limit.
# What moves these: a rise the gate is to carry from here on is taken by naming a later commit, and
# that is a decision about the limit, as changing a number of units was.
# Where no checkout here holds the commit (an installed copy beside a shallow clone) there is no
# reference tree: each case is held to its limit in units, and the run prints an unmeasured part
# saying so (reference_unpack below).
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
# The limit is a number of units, or a line by the runner's speed (#3863), written
# line:<headroom>:<seconds>:<units>:<fastest unit>: a judgement on a runner whose unit is u may take
# the headroom times (<seconds> + <units> x u), which in units is the headroom times (<units> +
# <seconds> / u). The reading of some runners sits higher than others on the same gate work, the
# faster the higher, and one number of units holds the fastest to a few percent and the slowest to
# a quarter; the line holds each to the same share over what a runner of its speed takes. A unit
# faster than <fastest unit>, the fastest runner the line was fitted on, is read as that unit, so
# the limit in units never passes that runner's: the line was not measured there and would only
# rise. Anything else is refused, never read as a number or given a default.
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
# A REFERENCE GATE (#4054): with SLACK_GATE_COST_REFERENCE_HOOK set, the limit is no number of units
# given from outside. It is SLACK_GATE_COST_OVER_REFERENCE percent over the least processor time
# that gate takes for the same line (SLACK_GATE_COST_REFERENCE_LINE where its files are elsewhere),
# judged from an empty cache right after this case's own readings, on this machine in this run. The
# yardstick is a different kind of work from the gate, and the same gate work reads up to 30 percent
# apart in its units by the runner's processor; another gate judging the same line is the same
# kind of work, so only a difference in what the two cost is left. The limit is still printed and
# judged in units (the reference's least seconds over the unit, times the share), so every record
# and every reader of one keeps its shape. The limit given in units is then printed beside the
# verdict and decides nothing.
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
# --line <command line> judges that line instead of claude-sync lessons (#2918).
line = sys.argv[5] if sys.argv[4] == "--line" else " ; ".join("%s lesson %s" % (cs, l) for l in sys.argv[4:])
# The yardstick (#2918) has one home, lib/gate-yardstick.py, named by SLACK_GATE_YARDSTICK, which
# says why it is the workload it is; the scripts suite's budget row reads it too (#4991).
try:
    spec = importlib.util.spec_from_file_location("gate_yardstick", os.environ["SLACK_GATE_YARDSTICK"])
    ys = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ys)
except Exception as e:
    print("the yardstick could not be loaded from SLACK_GATE_YARDSTICK (%r): %s" % (os.environ.get("SLACK_GATE_YARDSTICK"), e)); sys.exit()
def yard():
    return ys.sample(time.process_time)
# SLACK_GATE_COST_REPLAY names a doctored record to judge in place of the gate (#3170): a JSON list
# of judgements, each with its "units", what the cache "said" of it and, for a refusal, its "exit"
# and "stderr". With it set no gate is run and no yardstick is timed (the code sets the unit to one
# second, which is not a measurement, so a judgement's seconds are its units); everything after
# that, which samples are taken, what each must show and the verdict, is the code every measurement
# runs. It is how the suite sees the cached cases' verdicts on records this machine cannot make, a
# judgement that ran out of the gate's seconds among them. No measurement sets it.
# A record can also be an object, {"yard": [...], "judgements": [...]}, holding a CI run's own
# yardstick samples in the order they were taken, each judgement then carrying its processor
# "seconds" (#3406): the samples are handed out in that order, so the unit is the one that run had,
# and a record with too few of them fails rather than reusing one (L98).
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
# Several samples, and the least is the unit (L656): load only ever adds to a sample.
# SLACK_GATE_COST_UNIT=median divides by their median instead, which the suite's cost_unit gives
# the cold case off macOS (#3406, Dan's choice of 2026-11-26): a judgement of 7 to 15 s spans a
# runner's slow and fast spells alike, and the least sample catches only its fastest moment. The
# least is of the samples taken by each reading's time, as ever. The median is of the WHOLE run
# (Dan's choice of 2026-11-26, picker 3.71: "3.71.1 Whole run median (Recommended)"): after every
# judgement each reading so far is divided again by the median of every sample taken so far, and
# whether to take another reading is decided on those figures. The case stops only once one of them
# is at or under the ceiling, and no sample is taken after it stops, so the figures it stopped on are
# the final ones the record prints and the verdict reads. The side texts are worded at the end from
# the final figures too, but for one: the note the cold case writes for the cached case the moment
# its first judgement runs out, before the last sample, which says its unit is provisional. Any
# other word is refused rather than read as one.
UNIT_KIND = os.environ.get("SLACK_GATE_COST_UNIT", "least")
if UNIT_KIND not in ("least", "median"):
    print("SLACK_GATE_COST_UNIT is %r, and the unit is the least or the median yardstick sample" % UNIT_KIND); sys.exit()
if LINE is not None and UNIT_KIND != "median":
    # The line was fitted against the median sample, and by the least each reading has a unit of
    # its own, so no one limit could be named for the case.
    print("a limit that follows the runner's speed is read at the median yardstick sample, and SLACK_GATE_COST_UNIT is %r (#3863)" % UNIT_KIND); sys.exit()
def unit_of(samples):
    unit = statistics.median(samples) if UNIT_KIND == "median" else min(samples)
    # A unit that is no time at all cannot place a reading or a limit. The case fails on it in
    # words: it must never pass, and never answer unmeasured, which counts as no failure (#3863).
    if not (unit > 0 and math.isfinite(unit)):
        print("the runner's speed could not be measured: the %s yardstick sample read %r s, which is no time a unit of work can take, so no reading can be held to a limit and this case fails (#3863)" % (UNIT_KIND, unit)); sys.exit()
    return unit
samples = [yard() for _ in range(5)]
def payload_for(command):
    return json.dumps({"session_id": "s", "transcript_path": "/tmp/t.jsonl", "cwd": os.environ.get("SLACK_GATE_COST_CWD") or "/", "permission_mode": "auto",
                       "hook_event_name": "PreToolUse", "tool_name": "Bash",
                       "tool_input": {"command": command, "description": "d"}, "tool_use_id": "t"})
PAYLOAD = payload_for(line)
# One judgement is one sample, and one sample cannot be told from noise (L656, L395): on a CI runner
# one reading of 12.5 crossed a ceiling of 12 that the personal MacBook measures at 10.8 (#2915). So
# a judgement past the ceiling is measured again, up to three in all, and the least is judged, each
# against yardstick samples taken around it. A cold measurement (an empty cache to start) is
# repeated from an empty cache each time, so no sample is answered from the one before.
# SLACK_GATE_COST_SAMPLES asks for that many judgements whether or not the first is inside the
# ceiling (#3170), for a case whose limit is to be placed from its readings on a runner (L172): the
# verdict is the same, the least of them against the ceiling, and the log then holds the spread.
cache = os.environ.get("SLACK_GATE_CACHE_DIR", "")
cold = bool(cache) and os.path.isdir(cache) and not os.listdir(cache)
# What the judgement cache did for each judgement, in its own words (SLACK_GATE_CACHE_TRACE): "hit"
# where it answered, "miss: ..." or "off: ..." where the gate judged afresh. A cold measurement holds
# the gate's whole work only while the cache answers none of its samples (L102), and the least
# sample is the one judged, so a single answered sample, at about 2 units, would pass any ceiling.
# So every sample of a cold measurement must be one the cache says it did not answer, and the
# measurement fails otherwise, whatever the units (#3255). The warm cases are held the other way:
# handed a cache that already holds something, every sample must be one the cache says it answered.
# One trace file for every run of this script: its name is part of the cache's key (KEY_ENV), and
# a judgement asked a second time has to be asked under the key the first was kept under.
trace = os.path.join(os.path.dirname(cache.rstrip("/")), "cost-cache-trace.log") if cache else ""
# Every cache folder one of this case's own judgements used, for what a kept judgement says it read.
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
        # The gate times its phases only where it is handed a phase log, and the timing is work.
        # So the reference gate is handed one wherever the case's own gate is, in a file of its
        # own, or the same code would read dearer than itself by that timing.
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
# A cached case is handed the folder an earlier cold measurement made its first judgement in, and
# needs that judgement kept there. The gate keeps only a judgement it finished, so where that one
# ran out of the gate's seconds the folder holds no judgement, and nothing the cached case does can
# put the earlier one there. On 2026-11-21 that failed a pull request that did not touch the gate
# (run 44965167694, a runner at 0.151 s a unit): the cold judgement ran out after 10.4 s, and the
# cached case failed on its own first sample, 52.0 units, where the cache traced "miss: no entry |
# stored", though the next was answered from the cache at 1.7. It is a state this case cannot set
# and can see, so it says unmeasured and never fails or passes on it (L411; Dan's decision of
# 2026-11-21, "Build it", with no limit changed).
# What it sees, both required: the cold measurement wrote down here that the one judgement it made
# in the folder it was handed was refused for running out (its exit code and its refusal, never the
# cache's word, L345; later cold samples get folders of their own and write nothing), and the
# cache's own trace for this case's first sample says nothing was kept: "miss: no entry", or "miss:
# no signing key" where the judgement ran out before anything at all was kept and left the folder
# empty. Every other miss is the defect these cases exist to catch and still fails: no such record
# (the entry should have been there), an entry that was there and not used, a stale one, and any
# later sample the cache did not answer, the first having stored it. The later samples' least is
# still held to the ceiling.
unfilled_log = os.path.join(os.path.dirname(cache.rstrip("/")), "cost-cache-unfilled.log") if cache else ""
ran_out_before = None
if unfilled_log and os.path.exists(unfilled_log):
    with open(unfilled_log, encoding="utf-8", errors="replace") as f:
        for l in f:
            parts = l.rstrip("\n").split("\t")
            if len(parts) == 3 and parts[0] == os.path.basename(cache.rstrip("/")):
                ran_out_before = (parts[1], parts[2])
# Such a folder can be empty and is a cached case's all the same, never a cold measurement's.
cold = cold and not ran_out_before
warm = bool(cache) and os.path.isdir(cache) and not cold
NOTHING_KEPT = ("miss: no entry", "miss: no signing key")
UNFILLED = "unmeasured: the cache this case was handed was never filled: the judgement that fills it (%s) ran out of the gate's seconds on this machine, after %s, and a judgement that runs out is not kept. "
filled_here = ""
ratios, ran_out, unfit = [], [], []
# How many yardstick samples had been taken when each reading's unit was read, printed beside the
# readings (#3170) and used for nothing else.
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
        # The gate's budget is seconds, and how many of them this machine needs for one unit of work
        # is not the gate's doing: on CI's slowest runners (a unit of 0.16 to 0.22 s against 0.095 s on
        # the personal MacBook) a gate inside its ceiling still ran out of its 11 seconds, and the
        # check failed on the runner's speed (claude-config#3170, four runs to 2026-11-20). This
        # check holds the gate's work, in units, so where the seconds ran out the same line is
        # judged again from an empty cache on the step clock, which no speed can end, and those
        # units are held to the same ceiling: a gate that does more work still fails here, on any
        # machine (L411). That the seconds ran out is recorded beside the reading.
        # The seconds it ran and the unit at this moment; the record words it at the end (#3406).
        ran_out.append((spent, unit))
        if not attempt:
            # The one judgement made in the folder this measurement was handed, so the folder holds
            # no judgement: written down for the cached case that is handed the folder next. It is
            # written now, before the case has taken its last sample, so by the whole run's median
            # the unit here is the median so far and says so (#3406); the least is as it was.
            with open(unfilled_log, "a", encoding="utf-8", errors="replace") as f:
                f.write("%s\t%s\t%s\n" % (os.path.basename(cache.rstrip("/")), os.environ.get("SLACK_GATE_COST_LABEL", "?"),
                        "%.1f s at %.3f s a unit" % (spent, unit)
                        + (", provisional: the median of the %d yardstick samples taken by then" % len(samples) if UNIT_KIND == "median" else "")))
        env.update(HOOK_TESTS_RUNNING="1", SLACK_GATE_TICK_BUDGET="1000000000",
                   SLACK_GATE_CACHE_DIR=tempfile.mkdtemp(dir=os.path.dirname(cache.rstrip("/"))))
        p, spent, said = judge(env)
        samples += [yard(), yard()]
        unit = unit_of(samples)
    # The first sample of a cached case whose cache was never filled, by both things it must see.
    empty = bool(warm and ran_out_before and not ratios and "hit" not in said and any(s in NOTHING_KEPT for s in said))
    if p.returncode != 0:
        if empty and "ran out of time judging this call" in p.stderr:
            print((UNFILLED + "This case's first judgement found nothing kept and ran out as well, after %.1f s of processor time at %.3f s a unit, where the cache traced %s, so nothing could be kept on this machine and no answer from the cache was there to measure")
                  % (ran_out_before + (spent, unit, " | ".join(s[:80] for s in said)))); sys.exit()
        print("the line was refused (exit %d) after %.1f s of processor time: %s" % (p.returncode, spent, p.stderr[:200])); sys.exit()
    ratios.append((spent / unit, spent, unit))
    taken.append(len(samples))
    if UNIT_KIND == "median":
        # The whole run's median so far (#3406, picker 3.71): every reading divided again by it.
        ratios = [(s / unit, s, unit) for _, s, _ in ratios]
        taken = [len(samples)] * len(ratios)
    # A trace that says neither is no evidence the sample was cold, so it fails too (L98). A
    # measurement handed a cache that already holds something is one of the cache answering (the
    # warm cases), and there every sample must be a "hit": the same reading of the trace, required
    # to say the opposite, so each run of the suite shows it telling the two apart.
    afresh = "hit" not in said and any(s.startswith(("miss: ", "off: ")) for s in said)
    if empty:
        # It did the whole work and, where its trace says "stored", filled the cache itself. It is
        # not a sample of the cache answering and not a defect; every sample after it is held as ever.
        filled_here = " | ".join(s[:80] for s in said)
    elif (cold and not afresh) or (warm and "hit" not in said):
        # Its figure is worded at the end, from the final readings (#3406).
        unfit.append((len(ratios) - 1, " | ".join(s[:80] for s in said) or "nothing"))
    if REF_HOOK:
        # Two readings of the reference gate after the first of the case's own, so one slow moment
        # on its side cannot lift the limit, and one more after each later reading still past it,
        # so the reference has as many chances at its least time as the case has had.
        on_steps = env.get("HOOK_TESTS_RUNNING") == "1"
        while len(ref_secs) < 2:
            ref_secs.append(judge_reference(on_steps))
        if len(ratios) > 1 and min(r[1] for r in ratios) > (1 + REF_OVER / 100) * min(ref_secs):
            ref_secs.append(judge_reference(on_steps))
    # A line's limit is read at the unit every reading so far was just divided by, the whole run's
    # median so far, so the reading and its limit always come from the same samples (#3863). A
    # reference gate's is read at the unit of the least reading, the one it is held against.
    if len(ratios) >= need and min(ratios)[0] <= ceiling_at(min(ratios)[2]):
        break
ratio, spent, unit = min(ratios)
# The limit the verdict reads: a number of units as given, or the line's at the final unit, which
# the case stopped on. Printed to one place as the readings are, and judged unrounded.
ceiling = ceiling_at(unit)
ceiling_text = "%s" % ceiling if LINE is None and not REF_HOOK else "%.1f" % ceiling
# The limit in units the case was given, which a reference gate replaces: printed beside the
# verdict in every record, so how often the two would have differed can be counted from any run.
unit_ceiling = unit_ceiling_at(unit)
# The side texts, worded now that the readings are final: a judgement that ran out with the unit
# it was read at, which by the whole run's median is the final unit (#3406, picker 3.71) and by the
# least is the least of the samples taken by then, as ever; a sample the cache misread, and the
# sample that filled the cache, by their final readings.
ran_out_text = ["%.1f s at %.3f s a unit" % (s, unit if UNIT_KIND == "median" else u) for s, u in ran_out]
unfit = ["sample %d, %.1f units, where the cache traced %s" % (i + 1, ratios[i][0], t) for i, t in unfit]
if filled_here:
    filled_here = "%.1f units, where the cache traced %s" % (ratios[0][0], filled_here)
# Every measurement is recorded where the suite prints it, passing or not, so the ceiling's premise
# can be measured again from any run's log, a CI runner's included (L316).
# PRINTED ONLY, never judged (#3170, Dan's decision of 2026-11-21, "Measure more first"): after the
# readings, each one's processor seconds ("seconds per reading"), the unit it was divided by and how
# many yardstick samples that unit was the least of ("yardstick per reading", "0.0841 from 7", or
# "0.0841 median of 13" where the unit is the median of all 13 the case took, #3406; 5 before the first
# judgement and 2 after each, 2 more where the seconds ran out), every yardstick sample in the order
# taken ("yardstick N samples"), and their least, median and greatest. Some CI runners read a case
# over its limit with the gate unchanged, and the logs held the seconds and the unit for one case
# only and the least sample alone, so whether a busy spell moved the gate and not the yardstick
# could not be read. These are the figures the case already took; no extra sample is timed for
# them, and the verdict below reads none of them. The suite holds that with
# tools/gate-cost-rows.py check, which fails unless each reading is its seconds over the sample its
# record names (the least of those taken by then, or the median of all the case took) and the judged
# reading is the least of them.
log = os.environ.get("SLACK_GATE_COST_LOG")
if log:
    with open(log, "a", encoding="utf-8", errors="replace") as f:
        f.write("%s %s: %.1f (%.2f s of processor time, unit %.3f s, ceiling %s, samples %s%s%s; %s)\n"
                % (os.environ.get("SLACK_GATE_COST_LABEL", "?"), line[-40:], ratio, spent, unit, ceiling_text,
                   ", ".join("%.1f" % r[0] for r in ratios),
                   "; the gate's 11 s ran out on this machine, after %s, so those were read on the step clock"
                   % " and ".join(ran_out_text) if ran_out else "",
                   # Read by tools/gate-cost-rows.py for its last column, so the words are held there
                   # too; no bar and no bracket, which separate the entries of the note this goes in.
                   "; the cache was never filled, the judgement that fills it having run out of the gate's seconds after %s, so the first reading here filled it"
                   % ran_out_before[1] if filled_here else "",
                   "seconds per reading %s; yardstick per reading %s; yardstick %d samples %s; yardstick least %.4f, median %.4f, greatest %.4f"
                   % (", ".join("%.3f" % r[1] for r in ratios),
                      ", ".join(("%.4f median of %d" if UNIT_KIND == "median" else "%.4f from %d") % (r[2], n) for r, n in zip(ratios, taken)),
                      len(samples), ", ".join("%.4f" % y for y in samples),
                      min(samples), statistics.median(samples), max(samples))
                   # How a limit that follows the runner's speed was reached, so the record alone
                   # says why its ceiling is that figure. No bar, bracket or colon, as above.
                   + ("; ceiling by the runner's speed, %s times %s units and %s s over the unit, the unit read as no faster than %s s" % (LINE[0], LINE[2], LINE[1], LINE[3]) if LINE is not None and not REF_HOOK else "")
                   # No bar, bracket or colon here either. "by the unit limit alone" is read by
                   # tools/gate-cost-rows.py verdicts.
                   + ("; ceiling by the reference gate, %g percent over its least of %d readings, %s s; by the unit limit alone, %.1f, %s"
                      % (REF_OVER, len(ref_secs), " and ".join("%.3f" % r for r in ref_secs), unit_ceiling, "inside" if ratio <= unit_ceiling else "past") if REF_HOOK else "")
                   # A control, which this suite holds to read PAST its ceiling. Read by
                   # tools/gate-cost-rows.py, which holds such a row past its limit over main's
                   # runs rather than within it (#4370). No bar, bracket or colon, as above.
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
# A READING PAST ITS LIMIT ON A CHANGE THAT TOUCHES NOTHING THE JUDGEMENT READ (#4054) is not that
# change's doing: the cost is the one the commit it is compared with already had, and failing the
# change for it sends the red to whichever pull request the runner picked. SLACK_GATE_COST_CHANGED
# names a file: the checkout, the commit compared with, then every path that differs from it, a NUL
# after each, so a name holds whatever characters it holds. What
# the judgement read is the gate's own record, the one its cache stands on: every question it asked
# of the file system, kept with the judgement. So the case answers unmeasured, with the reading,
# only where a kept judgement of this case says what it read, none of those paths is a changed one
# or holds or sits under one, and the change is not the gate's script, its Python file or anything
# under its lib folder. Anything it cannot show (no list, no kept judgement, a list it cannot read,
# a question it cannot read as a path) fails as every reading past a limit does.
# THE GATE'S OWN FOLDER is the one in the checkout, which SLACK_GATE_COST_GATE_DIR names: the gate
# judged can be a copy of it somewhere no changed path can be, and the folder of that copy says
# nothing about what the change did to the code it was copied from. A copy outside the checkout
# with no folder named cannot show its code is unchanged, so its reading fails.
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
    # The same paths as they are written under the checkout as it was named, for a question about
    # a path that is a link: the link is what changed, and its real path is the file it leads to.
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
        # A replayed read is a path, taken as a file read; a pair of the kind of question and its
        # path; or a question as a kept judgement holds it, with its arguments in a list. Each is
        # turned into the last, so one reader reads a replayed judgement and a kept one.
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
    # A change that is, or holds, a path exactly as a question named it is held whatever that path
    # leads to.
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
                # The change is somewhere under a folder the judgement asked about. Asked only
                # whether the folder is there, the answer is the same while it stood before and
                # stands now. Asked what it holds, the answer is the same only when the change is
                # deeper, inside a folder of it that stood before and stands now. Any other
                # question about it is taken as changed.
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
# A case asked for it (SLACK_GATE_COST_RAN_OUT_UNMEASURED=1, the cold suite case alone) is not
# failed on step clock readings only (#3406, Dan's decision of 2026-11-26, "3.60.1 Read it as
# unmeasured"). Over the 2026-11-26 pull request runs every red on that case began with a first
# judgement that ran out of the gate's seconds; a first judgement that finished inside them read
# 66.8 to 88.5, with the gate's work the same count on each. In 2 of the 8 reds whose logs were read
# every sample ran out; in the other 6 samples 2 and 3 finished inside the seconds and read past the
# limit as well (92.0 to 98.1), so those stay red under this rule. The rule: a reading
# past the ceiling is unmeasured only where EVERY sample taken ran out and was read on the step
# clock. One sample that finished inside the seconds and is past the ceiling fails the case as ever,
# since it is the reading this limit is for; any sample at or under the ceiling passes as ever. This
# rule moves no limit, and tools/ci-cold-cost-streak.sh turns main red when this has been the
# answer on main several trees in a row, so a real slowdown cannot hide here.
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
  # The reference gate's tree (cost_reference above), unpacked once from whichever checkout holds
  # the commit: this one, or the clone claude-sync is read from where the suite runs installed.
  ref_commit="$(cost_reference commit)"
  # reference_unpack <commit> <folder to unpack into> <checkout>...: sets ref_tree to the folder
  # once it holds that commit's claude-sync and gate, taken from the first checkout that has the
  # commit, and leaves it empty otherwise.
  # WITH NO REFERENCE TREE THE FOUR CASES ARE HELD TO THEIR LIMITS IN UNITS, AND THE RUN SAYS SO
  # (#4054). The
  # limits in units are the ones the shares replaced because they read up to 30 percent apart by
  # the runner's processor, so a run judged by them is not a run the shares passed, and a passing
  # suite prints nothing but its notes and its unmeasured parts. So it prints one unmeasured part,
  # here, where the tree is looked for, and each cause in its own words: no checkout holds the
  # commit (a shallow clone), or one does and its tree would not unpack.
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
  # Through a file, never a pipe: a pipe would run it in a shell of its own and lose ref_tree.
  reference_unpack "$ref_commit" "$T/reference" "$REPO" "$(dirname "$CS")" > "$T/reference.out" 2>&1
  cat "$T/reference.out"
  # What this change touches, for a reading past its limit (#4054): the checkout, the commit it is
  # compared with, then every path that differs from that commit, untracked ones too. A cost case
  # whose judgement read none of them cannot have been moved by this change, and says so in place
  # of failing it. Any step failing leaves no list, and then every reading past its limit fails as
  # ever.
  # cost_base_of <checkout>: the commit its change is compared with, or nothing. A branch is
  # compared with the commit it left main at. On main itself the change is the whole push, which
  # can hold several commits, and only the push's own event says where it began: the commit it
  # names as before, where the event is a push that ends at the commit checked out and that commit
  # descends from it. With no such event (a checkout of main on a Mac, a run started by hand, a
  # forced push) nothing says what the change is, so there is no list.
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
  # cost_changed_list <checkout> <commit> <file>: write the list there, a NUL after each entry;
  # fails where a step does. Without rename detection, which names a moved file by its new path
  # alone, and with -z, which prints a name as it is where git would otherwise quote it.
  cost_changed_list() {
    # Untracked files come from status, ignored ones included and sorted back into one list, because
    # naming git's plainer file listing command would put this suite, minutes long, in the push gate.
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
  # ref_on <case> <the line the reference gate judges>: hold the next cost.py to the reference gate.
  # ref_off: stop, so no later case inherits it. With no reference tree ref_on sets nothing.
  # The gate's folder in the checkout goes with the list from here, the one place a case is handed
  # it, so a case that judges a copy of the gate cannot leave it out.
  ref_off() { unset SLACK_GATE_COST_REFERENCE_HOOK SLACK_GATE_COST_REFERENCE_LINE SLACK_GATE_COST_OVER_REFERENCE SLACK_GATE_COST_CHANGED SLACK_GATE_COST_GATE_DIR; }
  ref_on() {
    ref_off
    [ -n "$ref_tree" ] || return 0
    export SLACK_GATE_COST_REFERENCE_HOOK="$ref_tree/payload/hooks/slack-drafts-only-gate.sh" SLACK_GATE_COST_REFERENCE_LINE="$2"
    SLACK_GATE_COST_OVER_REFERENCE="$(cost_reference "$1")"; export SLACK_GATE_COST_OVER_REFERENCE
    [ -z "$cost_changed" ] || export SLACK_GATE_COST_CHANGED="$cost_changed" SLACK_GATE_COST_GATE_DIR="$DIR"
  }
  ref_off
  # What a check's name says its case is held to: the share over the reference gate, or, with no
  # reference tree, the limit in units it falls back to.
  within() {  # <case> <the limit in units, in words>
    if [ -n "$ref_tree" ]; then printf '%s percent of what the gate at %s takes on this machine in the same run' "$(cost_reference "$1")" "${ref_commit:0:9}"; else printf '%s' "$2"; fi
  }
  cost_control
  # EVERY ROW THAT JUDGES CLAUDE-SYNC JUDGES THE REFERENCE COMMIT'S COPY (#4932), as the cold row
  # judges its copy of the suite (#4870): claude-sync and the libs it sources grow with most merges,
  # and judged against the reference gate's reading of the commit's own copy, that growth moved the
  # share with no change to the gate. On one frozen input the share moves only when the gate's code
  # does. With no reference tree there is no frozen copy, and the rows judge this tree's.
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
