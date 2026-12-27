#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/old-pull-requests.py"
SKILL="$DIR/SKILL.md"
GATE_READER="$DIR/../../hooks/lib/merge-read.sh"

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [$3]"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [$3]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [$3]" ;; *) check "$1" ok ;; esac; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/old-pull-requests-runs-test.XXXXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
G="$SCRATCH/gh"
printf '#!/bin/bash\nexec python3 -I %q "$@"\n' "$DIR/tests/fake-gh.py" > "$SCRATCH/gh-run"
export GH_ALLOWANCE_STATE_DIR="$SCRATCH/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true
chmod +x "$SCRATCH/gh-run"
NOW=2026-12-08T12:00:00Z
LISTS="$SCRATCH/lists"
reset(){ rm -rf "$G" "$LISTS"; mkdir -p "$G"; printf '["dan-a","dan-b"]\n' > "$G/accounts.json"; }

prs(){
  local file="$1"; shift
  python3 -I - "$G/$file" "$@" <<'PY'
import json, sys
out, specs = sys.argv[1], sys.argv[2:]
rows = []
for s in specs:
    o = json.loads(s)
    n = o["number"]
    r = {"number": n, "title": f"Change {n}", "url": f"https://github.com/o/r/pull/{n}",
         "createdAt": "2026-12-01T12:00:00Z", "isDraft": False, "mergeable": "MERGEABLE",
         "reviewDecision": "", "statusCheckRollup": [{"__typename": "CheckRun", "name": "tests", "status": "COMPLETED", "conclusion": "SUCCESS"}], "author": {"login": "dan-a"},
         "headRefName": f"fix/{n}0-change", "baseRefName": "main", "isCrossRepository": False,
         "body": "", "changedFiles": 1,
         "files": [{"path": "README.md", "additions": 1, "deletions": 0}], "closingIssuesReferences": []}
    r.update(o)
    rows.append(r)
json.dump(rows, open(out, "w"))
PY
}

printf '#!/bin/bash\nprintf "%%s\\n" "$1" >> "$FAKE_GH_DIR/slept"\n' > "$SCRATCH/sleep-rec"
printf '#!/bin/bash\nprintf "HTTP/2.0 403 Forbidden\\r\\nRetry-After: 90\\r\\n\\r\\n{}\\n"\n' > "$SCRATCH/probe"
chmod +x "$SCRATCH/sleep-rec" "$SCRATCH/probe"
export OLD_PRS_SLEEP="$SCRATCH/sleep-rec" GH_POLL_STATE_DIR="$SCRATCH/poll" GH_POLL_PROBE="$SCRATCH/probe" GH_POLL_LOCK_SLEEP=true
export CLAUDE_CODE_SESSION_ID=old-prs-runs-suite
unset GH_POLL_PER_MINUTE OLD_PRS_POLL_LIB 2>/dev/null || true

run(){
  : > "$G/calls"; : > "$G/slept"; rm -rf "$GH_POLL_STATE_DIR"
  OLD_PRS_GH="$SCRATCH/gh-run" FAKE_GH_DIR="$G" OLD_PRS_LISTS="$LISTS" python3 "$HELPER" "$@" > "$SCRATCH/out" 2> "$SCRATCH/err"
  code=$?
  out="$(cat "$SCRATCH/out")"; err="$(cat "$SCRATCH/err")"
}
row(){ printf '%s\n' "$out" | grep "^OLD PR #$1 " ; }
calls(){ cat "$G/calls"; }

EARLY=2026-12-01T22:30:15Z
LATER=2026-12-01T22:32:25Z
LATEST=2026-12-01T22:40:00Z
QUEUED_AT=0001-01-01T00:00:00Z
JOB=https://github.com/o/r/actions/runs/1/job/1

started(){ case "$1" in none) ;; *) printf ',"startedAt":"%s"' "$1" ;; esac; }
job(){
  printf '{"__typename":"CheckRun","name":"%s","status":"COMPLETED","conclusion":"%s","workflowName":"%s","detailsUrl":"%s"%s}' \
    "$1" "$2" "${4-CI}" "${5-$JOB}" "$(started "$3")"
}
going(){
  printf '{"__typename":"CheckRun","name":"%s","status":"%s","conclusion":"","workflowName":"%s","detailsUrl":"%s"%s}' \
    "$1" "$2" "${4-CI}" "${5-$JOB}" "$(started "$3")"
}
status(){ printf '{"__typename":"StatusContext","context":"%s","state":"%s","targetUrl":"https://ci.example/s","%s":"%s"}' "$1" "$2" "${4:-startedAt}" "$3"; }
pr(){ local n="$1"; shift; local IFS=,; printf '{"number":%s,"statusCheckRollup":[%s]}' "$n" "$*"; }

MERGES="] merge: it has no conflict and every check on it is green"
RED="checks red] ask: 1 check did not pass (description)"
RUNNING="checks running] ask: 1 check has not finished (description)"

reset
prs prs.json \
  "$(pr 101 "$(job description SUCCESS "$LATER")" "$(job description FAILURE "$EARLY")")" \
  "$(pr 102 "$(job description FAILURE "$EARLY")" "$(job description SUCCESS "$LATER")")" \
  "$(pr 103 "$(job description SUCCESS "$EARLY")" "$(job description FAILURE "$LATER")")" \
  "$(pr 104 "$(job description FAILURE "$LATER")" "$(job description SUCCESS "$EARLY")")" \
  "$(pr 105 "$(job description SUCCESS "$EARLY")" "$(going description IN_PROGRESS "$LATER")")" \
  "$(pr 106 "$(job description SUCCESS "$EARLY")" "$(going description QUEUED "$QUEUED_AT")")" \
  "$(pr 107 "$(job description FAILURE "$EARLY")" "$(going description IN_PROGRESS "$LATER")")" \
  "$(pr 108 "$(job description FAILURE "$EARLY" CI)" "$(job description SUCCESS "$LATER" "Pull request description")")" \
  "$(pr 109 "$(job description FAILURE "$EARLY" "" https://ci.example/s)" "$(status description SUCCESS "$LATER")")" \
  "$(pr 110 "$(job description FAILURE "$EARLY" "" https://one.example/build/7)" "$(job description SUCCESS "$LATER" "" https://two.example/build/9)")" \
  "$(pr 111 "$(job description FAILURE none)" "$(job description SUCCESS "$LATER")")" \
  "$(pr 112 "$(job description FAILURE 2026-12-01T22:30:15.250Z)" "$(job description SUCCESS "$LATER")")" \
  "$(pr 113 "$(job description FAILURE "$LATER")" "$(job description SUCCESS "$LATER")")" \
  "$(pr 114 "$(job description FAILURE "$EARLY")" "$(job description SKIPPED "$LATER")")" \
  "$(pr 115 "$(job description SUCCESS "$EARLY")" "$(job description SKIPPED "$LATER")")" \
  "$(pr 116 "$(job description SUCCESS "$EARLY")" "$(job description CANCELLED "$LATER")")" \
  "$(pr 117 "$(job description FAILURE "$EARLY")" "$(job description CANCELLED "$LATER")")" \
  "$(pr 118 '{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE","workflowName":"CI","startedAt":"'"$EARLY"'"}' '{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS","workflowName":"CI","startedAt":"'"$LATER"'"}')" \
  "$(pr 119 "$(status description FAILURE "$EARLY" createdAt)" "$(status description SUCCESS "$LATER" createdAt)")" \
  "$(pr 120 "$(status description SUCCESS "$EARLY" createdAt)" "$(status description ERROR "$LATER" createdAt)")" \
  "$(pr 121 "$(job description FAILURE "$EARLY")" "$(job description SUCCESS "$LATER")" "$(job description FAILURE "$LATEST")")" \
  "$(pr 122 "$(job description SUCCESS "$EARLY")" "$(job description FAILURE "$LATER")" "$(job description SUCCESS "$LATEST")")" \
  "$(pr 123 "$(job description FAILURE "$EARLY")" "$(job description SUCCESS "$LATER")" "$(job build FAILURE "$LATER")")" \
  "$(pr 124 "$(job description FAILURE "$EARLY")" "$(job description FAILURE "$LATER")")" \
  "$(pr 125 "$(job description FAILURE "$EARLY" "" https://one.example/build/7)" "$(job description SUCCESS "$LATER" "" https://one.example/build/9)")" \
  "$(pr 126 "$(job description FAILURE "$EARLY")" "$(job description "" "$LATER")" "$(job description SUCCESS "$LATEST")")" \
  "$(pr 127 "$(going description IN_PROGRESS "$EARLY")" "$(job description SUCCESS "$LATER")")" \
  "$(pr 128 "$(job description FAILURE "$EARLY" "" https://one.example/build/7)" "$(going description IN_PROGRESS "$LATER" "" https://two.example/build/9)")" \
  "$(pr 129 "$(going description IN_PROGRESS "$LATER" "" https://two.example/build/9)" "$(job description SUCCESS "$EARLY" "" https://one.example/build/7)")"
run list --now "$NOW"
same "newest run: the listing exits 0" 0 "$code"
has "newest run: a check that failed and then passed on the same head is green, the newer run listed first" "#101 [7 days, waiting$MERGES" "$(row 101)"
has "newest run: and the same with the newer run listed last, so the order of the list decides nothing" "#102 [7 days, waiting$MERGES" "$(row 102)"
has "newest run: a pass followed by a newer failure did not pass" "$RED" "$(row 103)"
has "newest run: whichever is listed first" "$RED" "$(row 104)"
has "newest run: a pass followed by a newer run still going has not finished" "$RUNNING" "$(row 105)"
has "newest run: a queued run GitHub dates at the zero time is not older than the pass before it" "$RUNNING" "$(row 106)"
has "newest run: a failure followed by a run still going has not finished, as the merge gate reads it" "$RUNNING" "$(row 107)"
has "newest run: a pass in one workflow never answers for a failure of the same name in another" "$RED" "$(row 108)"
has "newest run: a commit status never answers for a check run of the same name" "$RED" "$(row 109)"
has "newest run: a check from one app never answers for the same name from another" "$RED" "$(row 110)"
has "newest run: a run still going at one app never hides the same name's failure at another" "$RED" "$(row 128)"
has "newest run: a pass at one app never hides the same name still going at another" "$RUNNING" "$(row 129)"
has "newest run: a run with no start time cannot be put in order, so every run counts" "$RED" "$(row 111)"
has "newest run: a start time in a form that does not sort as text is no start time" "$RED" "$(row 112)"
has "newest run: runs that started in the same second both count" "$RED" "$(row 113)"
has "newest run: a newer skipped run never answers for a failure" "$RED" "$(row 114)"
has "newest run: a pass followed by a newer skipped run still passed" "#115 [7 days, waiting$MERGES" "$(row 115)"
has "newest run: a pass followed by a newer canceled run did not pass" "$RED" "$(row 116)"
has "newest run: a failure followed by a newer canceled run did not pass" "$RED" "$(row 117)"
has "newest run: checks with no name are never read as one check" "checks red] ask: 1 check did not pass (unnamed)" "$(row 118)"
has "newest run: commit statuses are dated by createdAt where they carry no startedAt" "#119 [7 days, waiting$MERGES" "$(row 119)"
has "newest run: and a newer failed status stands" "$RED" "$(row 120)"
has "newest run: of three runs the newest decides, a failure" "$RED" "$(row 121)"
has "newest run: of three runs the newest decides, a pass" "#122 [7 days, waiting$MERGES" "$(row 122)"
has "newest run: a superseded failure clears only its own check" "checks red] ask: 1 check did not pass (build)" "$(row 123)"
has "newest run: a check that failed twice is named once" "$RED" "$(row 124)"
has "newest run: one app's check that failed and then passed is green" "#125 [7 days, waiting$MERGES" "$(row 125)"
has "newest run: a run GitHub calls completed with no conclusion is never passed over for a newer pass" "checks red] ask: 1 check did not pass (description)" "$(row 126)"
has "newest run: a run still going has not finished, even where a run that started after it passed" "$RUNNING" "$(row 127)"
same "newest run: every pull request of the listing is sorted" 29 "$(printf '%s\n' "$out" | grep -c '^OLD PR #')"

run check 101 --now "$NOW"
same "newest run: check passes a pull request whose failed check then passed" 0 "$code"
has "newest run: and says it may merge" "MERGE #101 it has no conflict and every check on it is green" "$out"
run check 103 --now "$NOW"
same "newest run: check refuses one whose check passed and then failed" 4 "$code"
has "newest run: naming the check" "NOT MERGED #103 is in the ask bucket: 1 check did not pass (description)" "$out"
run check 105 --now "$NOW"
same "newest run: check refuses one whose newest run has not finished" 4 "$code"
run check 107 --own --now "$NOW"
same "newest run: the session that opened it hands a rerun still going to the watcher" 0 "$code"
has "newest run: claiming only that none has failed" "MERGE #107 it has no conflict and none of its checks has failed" "$out"
run check 103 --own --now "$NOW"
same "newest run: and is refused a newest run that failed" 4 "$code"

python3 -I - "$SCRATCH/plain.jsonl" "$SCRATCH/odd.jsonl" <<'PY'
import json, random, sys
rnd = random.Random(5656)
TIMES = ["2026-12-01T10:00:00Z", "2026-12-01T10:00:05Z", "2026-12-01T10:07:00Z", "2026-12-02T09:00:00Z"]
ENDED = ["SUCCESS"] * 6 + ["FAILURE"] * 3 + ["SKIPPED"] * 2 + ["NEUTRAL", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED", "STALE", "STARTUP_FAILURE"]
GOING = ["QUEUED", "IN_PROGRESS", "WAITING", "PENDING", "REQUESTED"]
STATES = ["SUCCESS"] * 6 + ["FAILURE", "ERROR", "PENDING", "EXPECTED"]
CHECKS = [(kind, name, workflow) for kind in ("CheckRun", "StatusContext") for name in ("test", "lint")
          for workflow in (("CI", "Pull request description", "") if kind == "CheckRun" else ("",))]


def when():
    roll = rnd.random()
    if roll < 0.82:
        return {"startedAt": rnd.choice(TIMES)}
    if roll < 0.87:
        return {}
    if roll < 0.91:
        return {"startedAt": None}
    if roll < 0.95:
        return {"startedAt": "2026-12-01T10:00:05.250Z"}
    if roll < 0.98:
        return {"startedAt": "0001-01-01T00:00:00Z"}
    return {"startedAt": "2026-12-01T10:07:00+00:00"}


def entry(kind, name, workflow):
    if kind == "StatusContext":
        c = {"__typename": kind, "context": name, "state": rnd.choice(STATES), "targetUrl": "https://ci.example/s"}
        at = when()
        if at.get("startedAt") and rnd.random() < 0.4:
            at = {"createdAt": at["startedAt"]}
        elif rnd.random() < 0.1:
            at = {"startedAt": None, "createdAt": rnd.choice(TIMES)}
        c.update(at)
        return c
    unfinished = rnd.random() < 0.1
    c = {"__typename": kind, "name": name, "workflowName": workflow,
         "status": rnd.choice(GOING) if unfinished else "COMPLETED",
         "conclusion": "" if unfinished else rnd.choice(ENDED),
         "detailsUrl": f"https://github.com/o/r/actions/runs/{rnd.randrange(9)}/job/{rnd.randrange(99)}" if workflow
         else "https://ci.example/build"}
    c.update({"startedAt": "0001-01-01T00:00:00Z"} if unfinished and rnd.random() < 0.5 else when())
    return c


def odd(c):
    roll = rnd.random()
    if roll < 0.08:
        c.pop("name", None), c.pop("context", None)
    elif roll < 0.12 and "name" in c:
        c["name"] = ""
    elif roll < 0.2 and c["__typename"] == "CheckRun":
        c["workflowName"] = rnd.choice([None, ""])
        c["detailsUrl"] = rnd.choice(["https://one.example/a", "https://two.example/b", "http://[broken", None])
    elif roll < 0.25 and c["__typename"] == "CheckRun":
        c["status"], c["conclusion"] = rnd.choice([("COMPLETED", ""), ("IN_PROGRESS", "SUCCESS"), ("", "SUCCESS"), ("COMPLETED", None)])
    elif roll < 0.28 and c["__typename"] == "CheckRun":
        del c["__typename"]
    elif roll < 0.31:
        c["startedAt"] = ""
        c["createdAt"] = rnd.choice(TIMES)
    return c


def rollup(spoil):
    out = []
    for kind, name, workflow in rnd.sample(CHECKS, rnd.randint(1, 3)):
        for _ in range(rnd.choice([1, 1, 2, 2, 3])):
            c = entry(kind, name, workflow)
            out.append(odd(c) if spoil else c)
    rnd.shuffle(out)
    return {"statusCheckRollup": out}


for path, spoil in ((sys.argv[1], False), (sys.argv[2], True)):
    with open(path, "w") as f:
        for _ in range(2000):
            f.write(json.dumps(rollup(spoil)) + "\n")
PY
( . "$GATE_READER" && mt_check_verdicts < "$SCRATCH/plain.jsonl" > "$SCRATCH/plain.gate" && mt_check_verdicts < "$SCRATCH/odd.jsonl" > "$SCRATCH/odd.gate" )
same "against the merge gate: its reader of checks read every generated list" 0 "$?"
python3 -I -B - "$HELPER" "$SCRATCH/plain.jsonl" "$SCRATCH/plain.gate" "$SCRATCH/odd.jsonl" "$SCRATCH/odd.gate" > "$SCRATCH/agreed" <<'PY'
import importlib.util, json, sys
sys.dont_write_bytecode = True
spec =importlib.util.spec_from_file_location("old_pull_requests", sys.argv[1])
sorter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sorter)
GREEN = {"SUCCESS", "NEUTRAL", "SKIPPED"}
WAITING = {"", "PENDING", "EXPECTED"}


def read(rollups, verdicts):
    with open(rollups) as f:
        asked = [json.loads(line) for line in f]
    with open(verdicts) as f:
        answered = [json.loads(line) for line in f]
    return asked, answered


def both(pr, verdicts):
    failed, pending, green = sorter.checks(pr)
    gate_failed = sorted({v["name"] for v in verdicts if v["result"] not in GREEN | WAITING})
    gate_pending = sorted({v["name"] for v in verdicts if v["result"] in WAITING})
    return (sorted(set(failed)), sorted(set(pending)), green), (gate_failed, gate_pending)


plain, plain_gate = read(sys.argv[2], sys.argv[3])
differ, green_in_both, several_runs, cleared = [], 0, 0, 0
for pr, verdicts in zip(plain, plain_gate):
    (failed, pending, green), (gate_failed, gate_pending) = both(pr, verdicts)
    if (failed, pending) != (gate_failed, gate_pending):
        differ.append(f"{json.dumps(pr)} sorter {failed} {pending} gate {gate_failed} {gate_pending}")
    several_runs += len(pr["statusCheckRollup"]) > len(verdicts)
    if not failed and not pending and green:
        green_in_both += 1
        cleared += any(c.get("conclusion") == "FAILURE" or c.get("state") in ("FAILURE", "ERROR") for c in pr["statusCheckRollup"])
print(f"plain {len(plain)} lists, {len(plain_gate)} read by the gate, {len(differ)} read differently")
print("\n".join(differ[:3]))
print(f"plain green in both: {'some' if green_in_both >= 60 else green_in_both}")
print(f"plain lists holding a run that does not count: {'some' if several_runs >= 60 else several_runs}")
print(f"plain green with a failed run a newer run cleared: {'some' if cleared >= 10 else cleared}")

odd, odd_gate = read(sys.argv[4], sys.argv[5])
greener, stricter = [], 0
for pr, verdicts in zip(odd, odd_gate):
    (failed, pending, green), (gate_failed, gate_pending) = both(pr, verdicts)
    if not failed and not pending and (gate_failed or gate_pending):
        greener.append(f"{json.dumps(pr)} gate {gate_failed} {gate_pending}")
    stricter += bool(failed or pending) and not (gate_failed or gate_pending)
print(f"odd {len(odd)} lists, {len(odd_gate)} read by the gate, {len(greener)} green here and not at the gate")
print("\n".join(greener[:3]))
print(f"odd lists the sorter holds back and the gate would pass: {'some' if stricter >= 5 else stricter}")
PY
same "against the merge gate: the two readings were compared to the end" 0 "$?"
agreed="$(cat "$SCRATCH/agreed")"
same "against the merge gate: reading the sorter as a module leaves no bytecode beside it" "" "$(find "$DIR" -name '__pycache__' -newer "$SCRATCH/plain.jsonl")"
has "against the merge gate: every plain generated list is read as the gate reads it" "plain 2000 lists, 2000 read by the gate, 0 read differently" "$agreed"
has "against the merge gate: and the lists are not all red, so agreeing is not both refusing" "plain green in both: some" "$agreed"
has "against the merge gate: and many hold a run that does not count" "plain lists holding a run that does not count: some" "$agreed"
has "against the merge gate: and some are green only because a newer run cleared a failure" "plain green with a failed run a newer run cleared: some" "$agreed"
has "against the merge gate: no odd generated list is green here and not at the gate" "odd 2000 lists, 2000 read by the gate, 0 green here and not at the gate" "$agreed"
has "against the merge gate: and where the two differ on an odd list, the sorter is the one holding back" "odd lists the sorter holds back and the gate would pass: some" "$agreed"

LEFT="older than 2 days and opened by an account not signed in to gh on this Mac, so not counted as Dan's and not listed, merged or offered:"
WHOSE="An account not signed in here can be Dan's on another Mac or somebody else's"

reset
prs prs.json '{"number":201,"author":{"login":"elsewhere"}}' '{"number":202,"author":{"login":"elsewhere"}}' \
  '{"number":203,"author":{"login":"teammate"},"mergeable":"CONFLICTING"}' '{"number":204,"author":{"login":"elsewhere"},"createdAt":"2026-12-07T12:00:00Z"}' \
  '{"number":205,"createdAt":"2026-12-07T12:00:00Z"}'
run list --now "$NOW"
same "left out: the listing exits 0" 0 "$code"
same "left out: with none of Dan's old, the one line says how many were left out and by which account" \
  "LEFT OUT 3 of 5 open pull requests here are $LEFT elsewhere (2), teammate (1). $WHOSE; read from GitHub just now" "$out"
run list --now 2026-12-08T15:00:00Z
same "left out: the kept list says it again, with the age of the reading" \
  "LEFT OUT 3 of 5 open pull requests here are $LEFT elsewhere (2), teammate (1). $WHOSE; as read 3 hours ago (old-pull-requests.py list --fresh reads GitHub now)" "$out"
same "left out: without reading GitHub for it" "repo view --json nameWithOwner" "$(calls)"
run offer --now "$NOW"
same "left out: none of them is offered to Dan" "" "$out"
same "left out: and the offer exits 0" 0 "$code"
run check 201 --now "$NOW"
same "left out: check refuses one, however green" 4 "$code"
has "left out: naming the account that opened it" "NOT MERGED #201 was opened by elsewhere, not by one of Dan's accounts" "$out"

kept_file="$(find "$LISTS" -type f -name '*.json' -print -quit)"
python3 -I -c 'import json, sys; p = sys.argv[1]; d = json.load(open(p)); del d["left_out"]; json.dump(d, open(p, "w"))' "$kept_file"
run offer --now 2026-12-08T16:00:00Z
same "left out: an offer, which says none of them, still reads a list kept before the count of them was" "repo view --json nameWithOwner" "$(calls)"
run list --now 2026-12-08T16:00:00Z
has "left out: a listing reads GitHub again for such a list, never taking it for none left out" "pr list" "$(calls)"
has "left out: and says them" "LEFT OUT 3 of 5 open pull requests here are " "$out"
python3 -I -c 'import json, sys; p = sys.argv[1]; d = json.load(open(p)); d["left_out"] = {"elsewhere": "many"}; json.dump(d, open(p, "w"))' "$kept_file"
run list --now 2026-12-08T17:00:00Z
has "left out: a kept count that is no number is read again from GitHub" "pr list" "$(calls)"
has "left out: and said as read" "elsewhere (2), teammate (1)" "$out"

reset
prs prs.json '{"number":211}' '{"number":212,"mergeable":"CONFLICTING"}' '{"number":213,"author":{"login":"elsewhere"},"isDraft":true}'
run list --now "$NOW"
has "left out: Dan's own rows are listed as before" "OLD PR #211 [7 days, waiting] merge: " "$out"
has "left out: and counted as before" "OLD PRS 2 of 3 open pull requests here are Dan's and older than 2 days: 1 to merge, 1 to ask Dan about, 0 to ask him about closing, read from GitHub just now" "$out"
same "left out: the line comes last, in the singular for one" \
  "LEFT OUT 1 of 3 open pull requests here is $LEFT elsewhere (1). $WHOSE; read from GitHub just now" "$(printf '%s\n' "$out" | tail -1)"
lacks "left out: one is never a row" "OLD PR #213 " "$out"
same "left out: one line, however many rows" 1 "$(printf '%s\n' "$out" | grep -c '^LEFT OUT ')"
run offer --now "$NOW"
has "left out: the offer is Dan's own pull request" "ASK PR #212 " "$out"
lacks "left out: and never names one left out" "213" "$out"
lacks "left out: nor counts it as waiting on him" "ASK MORE" "$out"

reset
prs prs.json '{"number":221}'
run list --now "$NOW"
lacks "left out: with every old one opened by an account signed in here, nothing is said of any left out" "LEFT OUT" "$out"
has "left out: and the row is listed" "OLD PR #221 " "$out"
reset
mkdir -p "$LISTS"
printf '{"repo":"o/r","read":"2026-12-08T11:00:00Z","days":2,"open":1,"rows":[{"number":21,"created":"2026-12-01T12:00:00+00:00","state":"waiting","bucket":"merge","why":"it has no conflict and every check on it is green","title":"Change 21"}],"left_out":{},"offered":{}}\n' > "$LISTS/o__r.json"
prs prs.json '{"number":21}'
run list --now "$NOW"
has "left out: a kept list that counted none left out is said as it is" "OLD PR #21 [7 days, waiting] merge: " "$out"
same "left out: without reading GitHub for it" "repo view --json nameWithOwner" "$(calls)"
lacks "left out: and says nothing of any" "LEFT OUT" "$out"
reset
prs prs.json '{"number":222,"createdAt":"2026-12-07T12:00:00Z"}' '{"number":223,"author":{"login":"elsewhere"},"createdAt":"2026-12-07T12:00:00Z"}'
run list --now "$NOW"
same "left out: none old, whoever opened them, prints nothing" "" "$out"

reset
prs prs.json '{"number":231,"author":{"login":"a"}}' '{"number":232,"author":{"login":"b"}}' '{"number":233,"author":{"login":"c"}}' \
  '{"number":234,"author":{"login":"d"}}' '{"number":235,"author":{"login":"e"}}' '{"number":236,"author":{"login":"f"}}' \
  '{"number":237,"author":{"login":"g"}}' '{"number":238,"author":{"login":"g"}}' '{"number":239,"author":null}' \
  '{"number":240,"author":null}' '{"number":241,"author":null}'
run list --now "$NOW"
has "left out: the accounts with the most come first, five named and the rest counted, one with no login said so" \
  "offered: an account GitHub does not name (3), g (2), a (1), b (1), c (1), and 3 more accounts (3). $WHOSE" "$out"

reset
prs prs-o_one.json '{"number":61}' '{"number":62,"author":{"login":"elsewhere"}}'
prs prs-o_two.json '{"number":71,"author":{"login":"elsewhere"}}'
run count --repo o/one --repo o/two --now "$NOW" --lists-out "$LISTS"
has "left out: the daily count still counts only Dan's" "REPO	o/one	1	7" "$out"
has "left out: in each repository" "REPO	o/two	0	-" "$out"
lacks "left out: and its lines stay the two kinds the scheduled count reads" "LEFT OUT" "$out"
printf 'o/two\n' > "$G/repo.txt"
run list --now 2026-12-08T15:00:00Z
same "left out: the list the daily count kept says them, where the list used to print nothing" \
  "LEFT OUT 1 of 1 open pull requests here is $LEFT elsewhere (1). $WHOSE; as read 3 hours ago (old-pull-requests.py list --fresh reads GitHub now)" "$out"
same "left out: without reading GitHub for them" "repo view --json nameWithOwner" "$(calls)"

skill="$(cat "$SKILL")"
has "skill: names the line for pull requests left out" "\`LEFT OUT\`" "$skill"
has "skill: passes it on to Dan" "pass that line on to Dan" "$skill"
has "skill: and acts on none of them" "merge, close or offer none of them" "$skill"
has "skill: that line alone still means none of Dan's waits" "When it is the only line printed, none of his waits here and the picker holds only issues" "$skill"
has "skill: says a check is judged by its newest run" "judged by its newest run, as the merge gate judges it" "$skill"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
