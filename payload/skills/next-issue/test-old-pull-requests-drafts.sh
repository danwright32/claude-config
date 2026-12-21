#!/usr/bin/env bash
# Tests for how old-pull-requests.py reads a draft in a repository whose pull requests open as drafts
# that wait for their merge turn (claude-config#5018, phase 3). They sit apart from
# test-old-pull-requests.sh, whose run the Slack drafts gate cannot follow (it reaches claude-sync's
# count), so these can be run on their own. The fixtures are that suite's: gh is tests/fake-gh.py,
# answering from files this suite writes, so nothing reaches GitHub.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/old-pull-requests.py"

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [$3]"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [$3]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [$3]" ;; *) check "$1" ok ;; esac; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/old-pull-requests-drafts-test.XXXXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
G="$SCRATCH/gh"
printf '#!/bin/bash\nexec python3 -I %q "$@"\n' "$DIR/tests/fake-gh.py" > "$SCRATCH/gh-run"
export GH_ALLOWANCE_STATE_DIR="$SCRATCH/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true
chmod +x "$SCRATCH/gh-run"
NOW=2026-12-08T12:00:00Z
LISTS="$SCRATCH/lists"
reset(){ rm -rf "$G" "$LISTS"; mkdir -p "$G"; printf '["dan-a","dan-b"]\n' > "$G/accounts.json"; }

# prs <file> <spec>...: the listing, each spec the fields that differ from an old, mergeable pull
# request of Dan's with one green check, as test-old-pull-requests.sh builds it.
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
export CLAUDE_CODE_SESSION_ID=old-prs-drafts-suite
unset GH_POLL_PER_MINUTE OLD_PRS_POLL_LIB 2>/dev/null || true

# run [helper args...]: sets out, err, code.
run(){
  : > "$G/calls"; : > "$G/slept"; rm -rf "$GH_POLL_STATE_DIR"
  OLD_PRS_GH="$SCRATCH/gh-run" FAKE_GH_DIR="$G" OLD_PRS_LISTS="$LISTS" python3 "$HELPER" "$@" > "$SCRATCH/out" 2> "$SCRATCH/err"
  code=$?
  out="$(cat "$SCRATCH/out")"; err="$(cat "$SCRATCH/err")"
}
row(){ printf '%s\n' "$out" | grep "^OLD PR #$1 " ; }
calls(){ cat "$G/calls"; }

# ==== a repository whose drafts wait for their merge turn (#5018, phase 3) ====
# Where .claude/drafts-until-turn.json says enabled, every pull request opens as a draft and the
# merge helper marks it ready at its turn, so being a draft holds nothing there: the other rules
# decide. Everywhere else a draft is still a question for Dan. The switch is read once a listing,
# through lib/drafts_until_turn.py, the reading the helper and the opening step share.
reset
printf '{"enabled": true}\n' > "$G/drafts-o_r"
prs prs.json '{"number":51,"isDraft":true}' '{"number":52,"isDraft":true,"mergeable":"CONFLICTING"}' \
  '{"number":53,"isDraft":true,"body":"Held for Dan'"'"'s sign off."}' '{"number":54}' \
  '{"number":55,"isDraft":true,"statusCheckRollup":[{"__typename":"CheckRun","name":"deal","status":"COMPLETED","conclusion":"SKIPPED"},{"__typename":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SUCCESS"}]}'
run list --now "$NOW"
same "drafts wait: exits 0" 0 "$code"
has "drafts wait: a draft with no conflict and nothing red goes to the merge bucket" "OLD PR #51 [7 days, draft] merge: " "$(row 51)"
has "drafts wait: saying it is a draft the helper marks ready at its turn" "it is a draft, which the merge helper marks ready at its turn, starting the run that tests it" "$(row 51)"
has "drafts wait: a draft is still asked about for a conflict" "OLD PR #52 [7 days, draft, conflicting] ask: it conflicts with its base" "$(row 52)"
has "drafts wait: and for a sign off its description waits on" "OLD PR #53 [7 days, draft] ask: its description mentions Dan's sign off" "$(row 53)"
has "drafts wait: one that is not a draft is merged as before, with no word of drafts" "OLD PR #54 [7 days, waiting] merge: it has no conflict and every check on it is green" "$(row 54)"
lacks "drafts wait: one that is not a draft says nothing of a turn" "marks ready" "$(row 54)"
has "drafts wait: a draft whose suites skipped merges too, the helper's run testing it at its turn" "OLD PR #55 [7 days, draft] merge: " "$(row 55)"
same "drafts wait: the switch is read once for the listing" 1 "$(grep -c 'drafts-until-turn' "$G/calls")"
has "drafts wait: from the repository the listing runs in" "api repos/{owner}/{repo}/contents/.claude/drafts-until-turn.json" "$(calls)"

# check, the step before a merge, judges a draft the same way.
run check 51 --now "$NOW"
same "drafts wait: check passes a draft there" 0 "$code"

# A draft whose title or description says it is held is still a question where drafts wait for
# their turn: being a draft no longer holds it, so those words are the only hold it has.
reset
printf '{"enabled": true}\n' > "$G/drafts-o_r"
prs prs.json '{"number":61,"isDraft":true,"body":"## Do not merge\n\nThe second migration is not written."}' \
  '{"number":62,"isDraft":true,"body":"Please don\u0027t merge this yet."}' \
  '{"number":63,"isDraft":true,"body":"## Held as a draft\n\nIt waits on #5600."}' \
  '{"number":64,"isDraft":true,"body":"This pull request is held until the vendor answers."}' \
  '{"number":65,"isDraft":true,"body":"Hold this until the count is in."}' \
  '{"number":66,"isDraft":true,"body":"Draft until the migration lands."}' \
  '{"number":67,"isDraft":true,"title":"WIP: Change 67"}' \
  '{"number":68,"isDraft":true,"body":"Work in progress: the second half is not written."}' \
  '{"number":69,"isDraft":true,"body":"It is on hold for now."}' \
  '{"number":70,"isDraft":true,"body":"The lock is held until the hook deadline cuts it, and the rules hold. The old check exiting 0 on HOLD as on FREE is gone."}'
run list --now "$NOW"
same "draft held by its words: exits 0" 0 "$code"
has "draft held by its words: a Do not merge heading is asked about" "OLD PR #61 [7 days, draft] ask: it is a draft whose description holds it (\"do not merge\")" "$(row 61)"
has "draft held by its words: don't merge" "OLD PR #62 [7 days, draft] ask: it is a draft whose description holds it (\"don't merge\")" "$(row 62)"
has "draft held by its words: a Held as a draft heading" "OLD PR #63 [7 days, draft] ask: it is a draft whose description holds it (\"held\")" "$(row 63)"
has "draft held by its words: this pull request is held" "OLD PR #64 [7 days, draft] ask: it is a draft whose description holds it (\"held\")" "$(row 64)"
has "draft held by its words: hold this until" "OLD PR #65 [7 days, draft] ask: it is a draft whose description holds it (\"hold\")" "$(row 65)"
has "draft held by its words: draft until" "OLD PR #66 [7 days, draft] ask: it is a draft whose description holds it (\"draft until\")" "$(row 66)"
has "draft held by its words: WIP in its title" "OLD PR #67 [7 days, draft] ask: it is a draft whose title holds it (\"WIP\")" "$(row 67)"
has "draft held by its words: work in progress" "OLD PR #68 [7 days, draft] ask: it is a draft whose description holds it (\"work in progress\")" "$(row 68)"
has "draft held by its words: on hold" "OLD PR #69 [7 days, draft] ask: it is a draft whose description holds it (\"on hold\")" "$(row 69)"
has "draft held by its words: held and hold in sentences about code hold nothing, so it merges" "OLD PR #70 [7 days, draft] merge: " "$(row 70)"
run check 61 --now "$NOW"
same "draft held by its words: check refuses it" 4 "$code"

# A switch file that is there but says neither on nor off is not off: the draft is a question
# naming what is wrong with the file.
reset
printf 'enabled: true\n' > "$G/drafts-o_r"
prs prs.json '{"number":51,"isDraft":true}'
run list --now "$NOW"
has "drafts broken switch: the draft is asked about, naming the file's fault" "OLD PR #51 [7 days, draft] ask: it is a draft, and this repository's drafts switch (.claude/drafts-until-turn.json) says neither on nor off: the file is not JSON" "$(row 51)"

# The switch off, or no switch: a draft is a question, as it always was.
reset
printf '{"enabled": false}\n' > "$G/drafts-o_r"
prs prs.json '{"number":51,"isDraft":true}'
run list --now "$NOW"
has "drafts held: switched off, a draft is asked about" "OLD PR #51 [7 days, draft] ask: it is a draft" "$(row 51)"
reset
prs prs.json '{"number":51,"isDraft":true}'
run list --now "$NOW"
has "drafts held: with no switch, a draft is asked about" "OLD PR #51 [7 days, draft] ask: it is a draft" "$(row 51)"
lacks "drafts held: and its words claim no read failed" "could not be read" "$(row 51)"

# A switch that could not be read is not read as on: the draft is a question, and says why.
reset
touch "$G/drafts-o_r.fail"
prs prs.json '{"number":51,"isDraft":true}'
run list --now "$NOW"
has "drafts unread: the draft is asked about, saying the switch could not be read" "OLD PR #51 [7 days, draft] ask: it is a draft, and whether this repository's drafts wait for their merge turn could not be read (" "$(row 51)"

# An unread switch is something a later reading may answer differently, so the end of turn check
# never tells a session's own draft as waiting on Dan for it.
reset
touch "$G/drafts-o_r.fail"
prs prs-o_r.json '{"number":51,"isDraft":true}'
run mine --pr o/r#51
has "drafts unread: mine says whether it may merge could not be read" "FAILED	o/r#51	it is open, but whether it may merge could not be read: it is a draft, and whether this repository's drafts wait for their merge turn could not be read (" "$out"
lacks "drafts unread: mine never tells it as an ask" "OPEN	o/r#51	ask" "$out"

# No draft: the switch is never asked for.
reset
printf '{"enabled": true}\n' > "$G/drafts-o_r"
prs prs.json '{"number":54}'
run list --now "$NOW"
same "no draft: the switch is not read" 0 "$(grep -c 'drafts-until-turn' "$G/calls")"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
