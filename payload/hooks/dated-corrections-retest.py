#!/usr/bin/env python3
"""Re-test the dated corrections in the global rules against what sessions on this Mac really ran
(claude-config#5334).

    python3 ~/.claude/hooks/dated-corrections-retest.py            the re-test, over the last 30 days
    python3 ~/.claude/hooks/dated-corrections-retest.py --check    only: is every dated line sorted?

A dated line in CLAUDE.md records something that went wrong once. Some are corrections of a
mistake a model made, and a later model may no longer make it. lib/dated-corrections.tsv sorts
every dated line that does not name Dan with its date as a correction, a fact about the machine or
a decision, and gives each correction a signature: a way to count its mistake in the Bash calls of
the session transcripts under ~/.claude/projects.

The re-test counts each signature over the window, by model, and prints four lists:

  No longer showing up    the line is in the rules, nothing enforces it, and its mistake was not
                          made on a model with enough calls to tell. A candidate to delete, not a
                          proof: the line was loaded in every call counted.
  Still happening         the mistake was made with the line loaded.
  Held by a check         a hook or mod refuses the mistake, so the line is not what holds it.
  Cannot tell             no mistake counted, on too few calls for that to mean anything, or
                          beside commands the judge or the shared reader could not read. Such a
                          command counts neither as the mistake nor as free of it, and every list
                          says how many there were.

It changes no rule and no transcript. It prints, and it records in ~/.claude/state/dated-corrections
that a run finished for each model seen, which is what dated-corrections-notice.sh reads to stop
saying a re-test is due. One run at a time: a second one finds the first's lock and stops.

Exit 0 a finished run (or a clean --check), 1 a registry that does not sort the rules (each fault
is printed, and nothing is counted), 3 another run is going, 4 no transcripts or no Bash call in
the window, 5 the run cannot be recorded.

Flags, for a run by hand and for the suite: --days N, --rules FILE, --registry FILE, --projects
DIR, --state DIR.
"""
import argparse
import collections
import fcntl
import glob
import importlib.util
import math
import os
import re
import sys
import time
from multiprocessing import Pool

# Loading the libraries must leave no bytecode beside them (claude-config#2080).
sys.dont_write_bytecode = True
HOOKS = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HOOKS, "lib"))
from conversation_records import conversation_records  # noqa: E402

KINDS = ("correction", "fact", "decision")
DATE = re.compile(r"20[0-9]{2}-[0-9]{2}-[0-9]{2}")
# A line that names Dan with the date he said it records a decision of his, never a correction.
ATTRIBUTED = re.compile(r"(?:Dan|his words|his spec), 20[0-9]{2}-[0-9]{2}-[0-9]{2}")
# With no rate recorded for a row, a zero means something only on this many calls.
DEFAULT_FLOOR = 100000
# Transcripts of harness runs in temporary folders are not sessions anybody worked in.
HARNESS = ("-private-var-", "-private-tmp-")

# The quick test of a call the word splitting gate could refuse: its judge is asked only then.
SETS_A_STRING = re.compile(r"""[A-Za-z0-9_]=("|'|\$\(|`)""")
READS_A_VARIABLE = re.compile(r"\$[{A-Za-z_]")
# rg's -r takes the next letters of its own word as the replacement, so -rl and -rn rewrite every
# match. A letter that takes a value of its own before the r owns it instead (-tr is the type r).
RG_NAMED = re.compile(r"(?:^|[\s;&|(/])rg\s")
RG_CLUSTER = re.compile(r"-[A-Za-z]*r[A-Za-z]+\Z")
RG_TAKES_A_VALUE = set("ABCEMTdefgjmt")
# How a result says its command went on running in the background, and how a later record says a
# background job ended.
MOVED = re.compile(r"background with ID: (\S+?)\.?\s|moved to the background \(ID: ([^\s)]+)\)"
                   r"|manually backgrounded by user with ID: (\S+?)\.?\s")
NOTIFY = re.compile(r"<task-id>([^<]+)</task-id>.*?<status>([^<]+)</status>", re.S)
ENDERS = ("TaskStop", "KillShell", "KillBash", "mcp__job-watcher__keep_job")
SERVER = re.compile(r"\b(npm|pnpm|yarn|npx|bun)\s+(exec\s+|run\s+)?(next\s+)?(dev|start|preview|serve)\b|wrangler\s+dev"
                    r"|next\s+dev|vite\b(?!st)|http\.server|ngrok|supabase\s+start|\bserve\b")
WATCH = re.compile(r"tail\s+-f|--watch\b|\bfswatch\b|\bnodemon\b")
LOOP = re.compile(r"\b(until|while)\b")
BOUND = re.compile(r"seq\s+\d|\$\(\(\s*\$\(date|date \+%s|for\s+i\s+in|-ge\s+\$?\w*end|timeout\s+\d|max|tries|attempt"
                   r"|deadline|-lt\s+\d", re.I)

_loaded = {}


def _load(name, path):
    if name not in _loaded:
        spec = importlib.util.spec_from_file_location(name, path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _loaded[name] = module
    return _loaded[name]


def zsh_words(command):
    """The word splitting gate's own answer for one command, so the count is the gate's predicate
    and never a second reading beside it. None when the judge could not read the command."""
    if not (SETS_A_STRING.search(command) and READS_A_VARIABLE.search(command)):
        return False
    gate = _load("zsh_words_gate", os.path.join(HOOKS, "zsh_words_gate.py"))
    if gate.sw is None:
        raise RuntimeError("lib/shell-words.py could not be loaded")
    try:
        return gate.refusal(command, "zsh") is not None
    except Exception:
        return None


def rg_replace_cluster(command):
    """rg run with its replace flag clustered in front of other letters. None when the shared
    reader could not cut the command."""
    if not RG_NAMED.search(command):
        return False
    reader = _load("shell_words", os.path.join(HOOKS, "lib", "shell-words.py"))
    try:
        records = list(reader.every_command(command))
    except Exception:
        return None
    for _, text, _, _, _ in records:
        words = text.split()
        if not words or os.path.basename(words[0]) != "rg":
            continue
        for word in words[1:]:
            if word == "--":
                break
            if RG_CLUSTER.match(word) and not (set(word[1:word.index("r")]) & RG_TAKES_A_VALUE):
                return True
    return False


# The signatures counted call by call: each is asked of one Bash command and says whether it holds
# the mistake, or None when the command could not be read, which is counted as neither answer.
# background-left is counted from the jobs of a transcript instead (see scan).
PER_CALL = {"zsh-words": zsh_words, "rg-replace-cluster": rg_replace_cluster}
SIGNATURES = tuple(PER_CALL) + ("background-left",)


def runs_until_stopped(command):
    if SERVER.search(command) or WATCH.search(command):
        return True
    return bool(LOOP.search(command) and not BOUND.search(command))


def _text_of(content):
    if isinstance(content, str):
        return content
    parts = []
    for block in content if isinstance(content, list) else []:
        if isinstance(block, dict):
            inner = block.get("text") if isinstance(block.get("text"), str) else block.get("content")
            if isinstance(inner, str):
                parts.append(inner)
            elif isinstance(inner, list):
                parts.append(_text_of(inner))
    return "\n".join(parts)


def scan(job):
    """One transcript: its Bash calls by model, each per call signature's count by model with a few
    of the commands, for a main session its background jobs by whether they run until stopped and
    whether the transcript shows them ending, and each per call signature's count by model of the
    commands it could not read."""
    path, since, wanted = job
    calls = collections.Counter()
    hits = {name: collections.Counter() for name in wanted if name in PER_CALL}
    blind = {name: collections.Counter() for name in hits}
    seen = {name: [] for name in hits}
    pending, started, ended = {}, {}, set()
    try:
        handle = open(path, "rb")
    except OSError:
        return None
    with handle:
        for record in conversation_records(handle):
            if (record.get("timestamp") or since) < since:
                continue
            message = record.get("message") or {}
            content = message.get("content")
            blocks = [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []
            if record.get("type") == "assistant":
                model = message.get("model") or "?"
                for block in blocks:
                    if block.get("type") != "tool_use":
                        continue
                    given = block.get("input") or {}
                    if block.get("name") in ENDERS:
                        ended.add(str(given.get("task_id") or given.get("shell_id") or ""))
                    command = given.get("command") if block.get("name") == "Bash" else None
                    if not isinstance(command, str) or model == "<synthetic>":
                        continue
                    calls[model] += 1
                    pending[block.get("id")] = (command, model)
                    for name, holds in hits.items():
                        answer = PER_CALL[name](command)
                        if answer is None:
                            blind[name][model] += 1
                        elif answer:
                            holds[model] += 1
                            if len(seen[name]) < 3:
                                seen[name].append(command)
            else:
                for job_id, _ in NOTIFY.findall(_text_of(content)):
                    ended.add(job_id.strip())
                for block in blocks:
                    if block.get("type") == "tool_result" and block.get("tool_use_id") in pending:
                        command, model = pending.pop(block.get("tool_use_id"))
                        moved = MOVED.search(_text_of(block.get("content"))[:400] + " ")
                        if moved:
                            started[next(g for g in moved.groups() if g)] = (command, model)
    jobs = collections.Counter()
    # An agent's transcript does not carry the notices of its own jobs ending, so only a main
    # session's jobs can be told apart.
    if "/subagents/" not in path:
        for job_id, (command, model) in started.items():
            jobs[(model, runs_until_stopped(command), job_id in ended)] += 1
    return calls, hits, seen, jobs, blind


def read_registry(path):
    """(rows, faults). A row is a dict of the six columns, with its line number."""
    rows, faults = [], []
    try:
        lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    except OSError as error:
        return rows, ["the registry %s could not be read (%s), so no dated line is sorted" % (path, error.strerror)]
    for number, line in enumerate(lines, 1):
        if not line.strip() or line.startswith("#"):
            continue
        cells = line.split("\t")
        if len(cells) != 6:
            faults.append("%s line %d has %d columns where six are needed (kind, key, signature, check, per100k, "
                          "note, a tab between each): %s" % (path, number, len(cells), line[:80]))
            continue
        row = dict(zip(("kind", "key", "signature", "check", "per100k", "note"), (c.strip() for c in cells)))
        row["at"] = number
        rows.append(row)
    return rows, faults


def sort_rules(rows, rule_lines, payload):
    """The faults of a registry against the rules, and for each row the rule line it answers to
    (its number, or None for a line that is gone)."""
    faults = []
    for row in rows:
        where = "%s (registry line %d)" % (row["key"][:60] or "a row with no key", row["at"])
        answers = [n for n, line in rule_lines if row["key"] and row["key"] in line]
        row["line"] = answers[0] if len(answers) == 1 else None
        if row["kind"] not in KINDS:
            faults.append("%s is sorted as \"%s\", which is none of correction, fact and decision" % (where, row["kind"]))
        if not row["key"]:
            faults.append("registry line %d has no key, the words that find its line in the rules" % row["at"])
        elif len(answers) > 1:
            faults.append("%s answers to %d lines of the rules (%s): make the key words only one line holds"
                          % (where, len(answers), ", ".join(str(n) for n in answers)))
        check = "" if row["check"] == "-" else row["check"]
        if check and not os.path.exists(os.path.join(payload, check)):
            faults.append("%s names the check %s, which is not in the payload" % (where, check))
        if not answers and not check:
            faults.append("%s answers to no line of the rules and names no check: delete the row, or name the hook "
                          "or mod that replaced the line" % where)
        signature = "" if row["signature"] == "-" else row["signature"]
        if row["kind"] == "correction" and not signature:
            faults.append("%s is a correction with no signature, so nothing could re-test it" % where)
        if signature and signature not in SIGNATURES:
            faults.append("%s names the signature %s, and this tool has %s" % (where, signature, ", ".join(SIGNATURES)))
        if row["per100k"] != "-":
            try:
                if float(row["per100k"]) < 0:
                    raise ValueError
            except ValueError:
                faults.append("%s gives the rate \"%s\", which is neither a number nor -" % (where, row["per100k"]))
    for number, line in rule_lines:
        if DATE.search(line) and not ATTRIBUTED.search(line) and not any(r["key"] and r["key"] in line for r in rows):
            faults.append("line %d of the rules is dated and no row sorts it as a correction, a fact or a decision: %s"
                          % (number, line[:110]))
    return faults


def floor_of(row):
    """The calls a model needs before a zero for this row means anything: enough to expect three
    of the mistake at the rate the row was sorted at."""
    try:
        rate = float(row["per100k"])
    except ValueError:
        return DEFAULT_FLOOR
    return max(1, math.ceil(3 * 100000 / rate)) if rate > 0 else DEFAULT_FLOOR


def record_run(state, models, now):
    """Write that a run finished for each model. False when one could not be written."""
    runs = os.path.join(state, "runs")
    try:
        os.makedirs(runs, exist_ok=True)
        for model in models:
            name = re.sub(r"[^A-Za-z0-9._-]", "_", model)
            temporary = os.path.join(runs, ".%s.%d" % (name, os.getpid()))
            with open(temporary, "w", encoding="utf-8", errors="replace") as handle:
                handle.write("%d\n" % now)
            os.replace(temporary, os.path.join(runs, name))
    except OSError:
        return False
    return True


def main():
    parser = argparse.ArgumentParser(description="Re-test the dated corrections in the global rules.")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--days", type=int, default=30)
    parser.add_argument("--rules", default=os.path.join(HOOKS, "..", "CLAUDE.md"))
    parser.add_argument("--registry", default=os.path.join(HOOKS, "lib", "dated-corrections.tsv"))
    parser.add_argument("--projects", default=os.path.join(HOOKS, "..", "projects"))
    parser.add_argument("--state", default=os.path.join(HOOKS, "..", "state", "dated-corrections"))
    args = parser.parse_args()

    try:
        rule_lines = list(enumerate(open(args.rules, encoding="utf-8", errors="replace").read().splitlines(), 1))
    except OSError as error:
        print("The rules file %s could not be read (%s), so nothing was sorted or counted." % (args.rules, error.strerror))
        return 1
    rows, faults = read_registry(args.registry)
    faults += sort_rules(rows, rule_lines, os.path.dirname(os.path.abspath(args.rules)))
    if faults:
        print("The registry does not sort the rules, so nothing was counted. %d to put right:" % len(faults))
        for fault in faults:
            print("  " + fault)
        return 1
    dated = sum(1 for _, line in rule_lines if DATE.search(line) and not ATTRIBUTED.search(line))
    if args.check:
        print("%d dated lines sorted, and %d rows each answer to a line or name the check that replaced it." % (dated, len(rows)))
        return 0

    try:
        os.makedirs(args.state, exist_ok=True)
        lock = open(os.path.join(args.state, "lock"), "w", encoding="utf-8", errors="replace")
    except OSError as error:
        print("This run could not be recorded in %s (%s), so the session start notice would go on saying a re-test is "
              "due. Nothing was counted. Put the folder right and run it again." % (args.state, error.strerror))
        return 5
    try:
        # Held until this process ends, however it ends, so a run that died leaves nothing to clear.
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("Stopped: another re-test is running on this Mac (it holds %s). Its report is the one to read." % lock.name)
        return 3

    now = time.time()
    since_seconds = now - args.days * 86400
    since = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(since_seconds))
    if not os.path.isdir(args.projects):
        print("The transcripts folder %s is not there, so nothing was counted. That is not a window with no mistakes."
              % args.projects)
        return 4
    files = [p for p in glob.glob(os.path.join(args.projects, "**", "*.jsonl"), recursive=True)
             if not os.path.relpath(p, args.projects).startswith(HARNESS) and os.path.getmtime(p) >= since_seconds]
    wanted = sorted({r["signature"] for r in rows if r["signature"] in PER_CALL})
    calls = collections.Counter()
    hits = {name: collections.Counter() for name in wanted}
    blind = {name: collections.Counter() for name in wanted}
    seen = {name: [] for name in wanted}
    jobs = collections.Counter()
    unread = 0
    with Pool(4) as pool:
        for result in pool.imap_unordered(scan, [(p, since, wanted) for p in files], chunksize=20):
            if result is None:
                unread += 1
                continue
            calls.update(result[0])
            jobs.update(result[3])
            for name in wanted:
                hits[name].update(result[1][name])
                blind[name].update(result[4][name])
                seen[name] += result[2][name][:max(0, 3 - len(seen[name]))]
    total = sum(calls.values())
    if not total:
        print("No Bash call was found in %d transcripts changed in the last %d days under %s, so nothing was counted. "
              "That is not a window with no mistakes." % (len(files), args.days, args.projects))
        return 4

    def comma(n):
        return format(n, ",")

    def by_model(counter):
        return ", ".join("%s %s" % (m, comma(n)) for m, n in counter.most_common()) or "none"

    gone, still, held, few = [], [], [], []
    for row in rows:
        if row["kind"] != "correction":
            continue
        name, check = row["signature"], ("" if row["check"] == "-" else row["check"])
        title = row["key"]
        if name == "background-left":
            lasting = sum(n for (_, endless, _), n in jobs.items() if endless)
            lasting_left = sum(n for (_, endless, done), n in jobs.items() if endless and not done)
            ending = sum(n for (_, endless, _), n in jobs.items() if not endless)
            ending_left = sum(n for (_, endless, done), n in jobs.items() if not endless and not done)
            count, not_read = lasting_left, 0
            measure = ("%s of %s background jobs that run until stopped never ended in their transcript, beside %s of "
                       "%s that end by themselves (a session closing early gives both)"
                       % (comma(lasting_left), comma(lasting), comma(ending_left), comma(ending)))
            enough, short = sorted(calls), []
        else:
            count = sum(hits[name].values())
            measure = "%s in %s Bash calls" % (comma(count), comma(total))
            if count:
                measure += " (%s)" % by_model(hits[name])
            # A command nothing could read is neither the mistake nor free of it.
            not_read = sum(blind[name].values())
            if not_read:
                measure += "; %s more could not be read (%s), and count as neither" % (comma(not_read), by_model(blind[name]))
            need = floor_of(row)
            enough = sorted(m for m, n in calls.items() if n >= need)
            short = sorted(m for m, n in calls.items() if n < need)
        examples = ["      " + " ".join(c.split())[:160] for c in seen.get(name, [])]
        if check:
            state = "its line is still in the rules" if row["line"] else "its line is gone from the rules"
            held.append(["  %s" % title, "    held by %s; %s. %s." % (check, state, measure)] + examples)
        elif count:
            still.append(["  %s" % title, "    %s." % measure] + examples)
        elif not_read:
            few.append(["  %s" % title, "    %s, so this is not a zero." % measure])
        elif enough:
            line = "    0 in %s Bash calls; enough to tell on %s" % (comma(total), ", ".join(enough))
            if short:
                line += "; too few calls on %s (%s needed)" % (", ".join(short), comma(need))
            gone.append(["  %s" % title, line + "."])
        else:
            few.append(["  %s" % title, "    0 in %s Bash calls, and a zero means something only on %s calls of one model."
                        % (comma(total), comma(need))])

    def section(heading, items):
        print(heading)
        if not items:
            print("  none")
        for item in items:
            print("\n".join(item))
        print()

    print("Dated corrections re-test: the last %d days on this Mac, %s transcripts, %s Bash calls."
          % (args.days, comma(len(files)), comma(total)))
    print("By model: %s." % by_model(calls))
    if unread:
        print("%d transcripts could not be opened and were not counted." % unread)
    print()
    section("No longer showing up (candidates to delete, each not a proof: its line was loaded in every call counted, "
            "and only a run without the line can show the line is not what holds it):", gone)
    section("Still happening with the line loaded (keep the line, or turn it into a check):", still)
    section("Held by a check (the check is what holds it):", held)
    section("Cannot tell (too few calls, or commands that could not be read):", few)
    facts = sum(1 for r in rows if r["kind"] == "fact")
    decisions = sum(1 for r in rows if r["kind"] == "decision")
    print("Not re-tested here: %d fact%s about the machine and its tools, and %d decision%s."
          % (facts, "" if facts == 1 else "s", decisions, "" if decisions == 1 else "s"))

    if not record_run(args.state, calls, int(now)):
        print("\nThis run could not be recorded in %s, so the session start notice will go on saying a re-test is due."
              % os.path.join(args.state, "runs"))
        return 5
    return 0


if __name__ == "__main__":
    sys.exit(main())
