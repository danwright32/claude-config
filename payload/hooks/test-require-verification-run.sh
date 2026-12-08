#!/usr/bin/env bash
#
# test-require-verification-run.sh: the merge check that requires a passing verification run per
# touched area (claude-config#1529), and verification-tally-notice.sh, the main session hook that
# asks Dan to switch a repository to block once its warn tally reaches its count.
#
# Every case runs the REAL hook with a fake `gh` first on PATH, so what is tested is the hook's own
# reading of GitHub's answers and its own words, not a rewrite of its logic here (L52). The judgment
# itself (merge_check.py) has its own cases in skills/verification-guides/scripts/test_merge_check.py;
# this suite proves every refusal reaches a person through the hook, and the hook's own: GitHub
# unreadable, the read budget running out, a missing interpreter, the override, and the no op on a
# repository whose base branch holds no areas.json, which is every repository today.
#
# The merge command is assembled from $MERGE rather than written out, because writing it literally
# makes this file trip the merge gates on the way in.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$HOOK_DIR/require-verification-run.sh"
NOTICE="$HOOK_DIR/verification-tally-notice.sh"
SCRIPTS="$HOOK_DIR/../skills/verification-guides/scripts"
MERGE="gh pr me""rge"
# The override is the hook's own, and a test that inherited it from the shell would pass every case
# for the wrong reason.
unset ALLOW_UNVERIFIED_MERGE
# merge-when-ready.sh's read budget for the gates it asks (claude-config#1615): a case that wants it
# sets it.
unset MT_GATE_READ_BUDGET_SECONDS
# A sleep record that does not exist, so the notice hook is never silenced by this Mac really being
# asleep while the suite runs (lib/sleep.sh).
export CLAUDE_SLEEP_RECORD="/nonexistent/sleep-record.json"
unset CLAUDE_DETACHED_RUN

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
denied() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]]; }
says() {  # $1 = the hook output, $2 = a LITERAL needle
  [[ "$1" == *"$2"* ]]
}
expect_deny() {  # $1 = what, $2 = output, $3.. = needles
  local what="$1" out="$2" n; shift 2
  if ! denied "$out"; then fail "$what: not refused: ${out:0:400}"; return; fi
  for n in "$@"; do
    says "$out" "$n" || { fail "$what: the refusal does not say [$n]: ${out:0:600}"; return; }
  done
  pass
}
expect_allow() {  # $1 = what, $2 = output
  if [ -z "$2" ]; then pass; else fail "$1: wanted a silent allow, got: ${2:0:400}"; fi
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-vrun.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# The refused sign ins this suite fakes are recorded here, never as this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/gh-signin"
HEAD="1111111111111111111111111111111111111111"
OLD="2222222222222222222222222222222222222222"
BASE="3333333333333333333333333333333333333333"

# The fake gh. Each answer is a file in $FAKE; a <name>.fail file makes that read fail with its text
# on stderr, and a <name>.flaky file fails it once with its text and then answers.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/log"
answer(){  # $1 = name
  if [ -f "$FAKE/$1.flaky" ]; then cat "$FAKE/$1.flaky" >&2; rm -f "$FAKE/$1.flaky"; exit 1; fi
  if [ -f "$FAKE/$1.fail" ]; then cat "$FAKE/$1.fail" >&2; exit 1; fi
  if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; exit 0; fi
  echo 'gh: Not Found (HTTP 404)' >&2; exit 1
}
case "$*" in
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*) answer view.json ;;
  # The one GraphQL read of file modes (#3574). What was sent is kept, so a case can read it.
  "api graphql --input "*) cp "${@: -1}" "$FAKE/modes.ask" 2>/dev/null; answer modes.json ;;
  *"contents/.claude/verification/areas.json"*) answer areas.json ;;
  *"contents/.claude/verification/guides/invoices.md"*) answer guide-invoices.md ;;
  *"contents/.claude/verification/guides/clients.md"*) answer guide-clients.md ;;
  *"/files"*) answer files.json ;;
  *"/comments"*) answer comments.json ;;
  *"/compare/"*)
    # A compare of two commits a case names has its own answer (#3574); any other gets the one.
    pair='/compare/([0-9a-f]{40}\.\.\.[0-9a-f]{40})'
    if [[ "$*" =~ $pair ]] && ls "$FAKE/compare-${BASH_REMATCH[1]}.json"* >/dev/null 2>&1; then
      answer "compare-${BASH_REMATCH[1]}.json"
    else answer compare.json; fi ;;
  *"/contents/pr-"*) answer listing.json ;;
  *" repos/acme/widget") answer repo.json ;;
  *) echo "fake gh: no answer for: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$WORK/bin/gh"

# The fixtures are written by Python through verification.py's own constants, so a record or a
# receipt here has the shape the real writers give it.
cat > "$WORK/fixture.py" <<'PY'
import json, os, sys
sys.dont_write_bytecode = True  # verification.py is carried by the sync: leave no cache beside it (#2919)
sys.path.insert(0, os.environ["SCRIPTS"])
import verification as v
fake, home, spec = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
HEAD, OLD, BASE = "1" * 40, "2" * 40, "3" * 40
GUIDE = ("# Invoices\n\n## Roles\nOwner.\n\n## Reach\n/invoices\n\n## State setup\nDemo.\n\n## Checks\n"
         "- [C1] The list shows every sent invoice.\n- [C2] Opening an invoice shows its total.\n"
         "- [C3] A draft can be sent.\n\n## Known traps\nNone.\n")
CHECKS = [("C1", "The list shows every sent invoice."), ("C2", "Opening an invoice shows its total."),
          ("C3", "A draft can be sent.")]
def w(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write(text)
mode = spec.get("mode", "block")
areas = {"schema": "verification-areas/1", "mode": mode, "url": "http://127.0.0.1:4173",
         "commands": {"serve": "x", "ready": "true", "stop": "true", "drive": "x"},
         "areas": [{"name": "invoices", "guide": ".claude/verification/guides/invoices.md", "owns": ["src/invoices/**"]},
                   {"name": "clients", "guide": ".claude/verification/guides/clients.md", "owns": ["src/clients/**"]}],
         "exempt": [{"glob": "docs/**", "why": "documentation only"}]}
if spec.get("screens"):
    # The pictures check (#2516): invoices declares one screen, shot with a seed declared made up.
    areas["seeds"] = {"demo": {"synthetic": True, "why": "made up invoices from the fixture seed"}}
    areas["areas"][0]["screens"] = [{"name": "list", "path": "/invoices", "seed": "demo"}]
    if spec.get("shots_mode"):
        areas["screenshots"] = {"mode": spec["shots_mode"]}
if spec.get("areas") != "absent":
    w(os.path.join(fake, "areas.json"), spec.get("areas_text") or json.dumps(areas))
w(os.path.join(fake, "guide-invoices.md"), GUIDE)
pr = spec.get("pr", 7)
w(os.path.join(fake, "view.json"), json.dumps({
    "number": pr, "url": "https://github.com/acme/widget/pull/%d" % pr, "headRefOid": HEAD, "baseRefOid": BASE,
    "baseRefName": "main", "body": "Fixes it.", "changedFiles": len(spec.get("files", ["src/invoices/list.ts"]))}))
w(os.path.join(fake, "files.json"), json.dumps([{"filename": f} for f in spec.get("files", ["src/invoices/list.ts"])]))
sha = OLD if spec.get("older") else HEAD
rid = "20261022T230000Z-%s-a1b2c3" % sha[:7]
rec = {"schema": "verification-run/1", "area": "invoices", "head_sha": sha, "receipt_id": rid,
       "machine": spec.get("record_machine") or v.machine_name(), "runner_agent_id": "agent-abc123",
       "checks": [dict({"id": c, "text": t, "result": "fail" if c in spec.get("fail", []) else "pass", "note": "seen"},
                       **({"blame": "code"} if c in spec.get("fail", []) else {})) for c, t in CHECKS],
       "done_when": [], "screenshots": [], "guide_edits": []}
body = "## Verification run\n```verification-run\n%s\n```\n" % json.dumps(rec, indent=2)
w(os.path.join(fake, "comments.json"), json.dumps([{"body": "LGTM"}] + ([] if spec.get("no_record") else [{"body": body}])))
w(os.path.join(fake, "compare.json"), json.dumps({"status": "ahead", "files": [{"filename": f} for f in spec.get("since", [])]}))
if spec.get("merged"):
    # main was merged into the branch after the record, and main changed the file the pull request
    # changes (#3574). The four versions of the file, and every patch derived from them: "clean"
    # leaves the pull request's own line as the run saw it, "own" changes it as well.
    import difflib
    MB_THEN, MB_NOW = "4" * 40, "5" * 40
    def entry(old, new):
        text = "\n".join(list(difflib.unified_diff(old, new, lineterm="", n=3))[2:])
        marks = [line[0] for line in text.split("\n")]
        return [{"filename": "src/invoices/list.ts", "status": "modified", "additions": marks.count("+"),
                 "deletions": marks.count("-"), "patch": text}]
    def own(rows, value):
        return ["const row20 = %d;" % value if r == "const row20 = 20;" else r for r in rows]
    then = ["const row%d = %d;" % (i, i) for i in range(1, 31)]
    now = ["import a;"] + then
    at_record, at_head = own(then, 2000), own(now, 2000 if spec["merged"] == "clean" else 2001)
    # Files the head's list does not name that changed since the record (#3838): "gone" ones the
    # pull request changed when the run was made, "mains" ones main alone changed and was merged in.
    gone, mains = ([{"filename": p, "status": "modified"} for p in spec.get(k, [])] for k in ("gone", "mains"))
    w(os.path.join(fake, "compare.json"), json.dumps({
        "status": "ahead", "total_commits": 2,
        "commits": [{"sha": MB_NOW, "parents": [{"sha": MB_THEN}]}, {"sha": HEAD, "parents": [{"sha": OLD}, {"sha": MB_NOW}]}],
        "files": entry(at_record, at_head) + gone + mains}))
    for a, b, status, mb, old, new, more in ((BASE, OLD, "diverged", MB_THEN, then, at_record, gone),
                                             (BASE, HEAD, "ahead", MB_NOW, now, at_head, []),
                                             (MB_THEN, MB_NOW, "ahead", MB_THEN, then, now, mains)):
        w(os.path.join(fake, "compare-%s...%s.json" % (a, b)), json.dumps({
            "status": status, "merge_base_commit": {"sha": mb}, "files": entry(old, new) + more}))
    # The file's mode at the four commits compared, as GitHub's GraphQL API answers: main's at the
    # record, the branch's at the record, main's at the head's merge base, the branch's at the head.
    # 33188 is an ordinary file (100644) and 33261 an executable one (100755).
    modes = spec.get("modes", [33188, 33188, 33188, 33188])
    w(os.path.join(fake, "modes.json"), json.dumps({"data": {"repository": {
        "c%d" % i: {"oid": c, "f0": {"path": "src/invoices/list.ts", "mode": m, "type": "blob"}}
        for i, (c, m) in enumerate(zip((MB_THEN, OLD, MB_NOW, HEAD), modes))}}}))
if not spec.get("no_receipt"):
    egress = {"verdict": "unmeasured", "why": "no egress monitor exists"} if spec.get("unmeasured") else {"verdict": "clean", "why": "measured"}
    w(os.path.join(home, "receipts", rid, "receipt.json"), json.dumps({
        "schema": "verification-receipt/1", "receipt_id": rid, "machine": v.machine_name(), "head_sha": sha,
        "checkout_sha": sha, "areas": ["invoices"], "stopped_at": "2026-10-22T23:10:00Z", "stopped_by": "stop",
        "build_stamp": sha, "build_stamp_source": "stamp-command", "egress": egress}))
    w(os.path.join(home, "receipts", rid, "drives.jsonl"), json.dumps({"area": "invoices", "exit": 0}) + "\n")
    # The record posted is the one record render wrote (#1572), unless the case edits it afterwards.
    if not spec.get("unrendered"):
        v.remember_rendered(rid, [dict(rec, checks=[dict(c, result="fail") for c in rec["checks"]])] if spec.get("edited") else [rec], home)
if spec.get("block"):
    # A pictures block as screenshots.py publish and render make it, its pictures added in COMMIT.
    import screenshots as s
    COMMIT = "c" * 40
    parsed = v.parse_areas(json.dumps(areas))
    req = s.required_shots(parsed, ["invoices"])
    folder = "pr-%d/%s" % (pr, HEAD)
    base_rid = "20261022T225000Z-3333333-d4e5f6"
    w(os.path.join(home, "receipts", base_rid, "receipt.json"), json.dumps({
        "schema": "verification-receipt/1", "receipt_id": base_rid, "head_sha": BASE, "areas": ["invoices"]}))
    m = {"schema": s.SCHEMA, "repo": "acme/widget", "pr": pr, "head_sha": HEAD, "base_sha": BASE,
         "head_receipt": rid, "base_receipt": base_rid, "mode": "images", "link": None, "commit": COMMIT,
         "folder": folder, "no_visible_change": False,
         "screens": [{"area": "invoices", "screen": "list", "path": "/invoices", "seed": "demo", "synthetic": True}],
         "shots": [dict(r, sha256="0" * 64, url=s.image_url("acme/widget", COMMIT, folder, r["name"])) for r in req]}
    view = json.load(open(os.path.join(fake, "view.json")))
    view["body"] = s.render_into_body(m, view["body"], home=home)
    w(os.path.join(fake, "view.json"), json.dumps(view))
    w(os.path.join(fake, "listing.json"), json.dumps([{"name": r["name"], "type": "file"} for r in req]))
    w(os.path.join(fake, "repo.json"), json.dumps({"full_name": "acme/widget", "private": False}))
PY

N=0
setup() {  # $1 = fixture spec JSON ; sets FAKE, HOME_V and REPO for this case
  N=$((N + 1))
  FAKE="$WORK/case$N/fake"; HOME_V="$WORK/case$N/home"; REPO="$WORK/case$N/repo"
  mkdir -p "$FAKE" "$HOME_V" "$REPO"
  ( cd "$REPO" && git init -q && git remote add origin https://github.com/acme/widget.git )
  SCRIPTS="$SCRIPTS" python3 "$WORK/fixture.py" "$FAKE" "$HOME_V" "$1" || echo "  (fixture failed for case $N)"
}

payload() {  # $1 = command, $2 = cwd, $3 = extra JSON fields (with a leading comma) or empty
  python3 -c 'import json,sys; print(json.dumps(dict({"tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}, **json.loads(sys.argv[3] or "{}"))))' "$1" "$2" "${3:-}"
}

run_hook() {  # $1 = command ; extra env through the environment of the call
  payload "$1" "$REPO" | ( cd "$REPO" && PATH="$WORK/bin:$PATH" FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" \
    VR_SLEEP="${VR_SLEEP:-true}" bash "$HOOK" )
}

echo "require-verification-run: a repository whose base branch holds no areas.json is untouched"
setup '{"areas": "absent"}'
out="$(run_hook "$MERGE 7 --squash")"; rc=$?
expect_allow "no areas.json at the base commit" "$out"
[ "$rc" = 0 ] && pass || fail "the no op exited $rc"
calls="$(grep -c . "$FAKE/log")"
# The whole cost of the no op: the pull request read once and the file looked for once at its base.
if [ "$calls" = 2 ] && grep -q "pr view" "$FAKE/log" && grep -q "areas.json?ref=$BASE" "$FAKE/log"; then pass
else fail "the no op asked gh $calls things, wanted the pull request and areas.json at $BASE: $(cat "$FAKE/log")"; fi

echo "require-verification-run: what is not a merge, and the override"
setup '{}'
out="$(run_hook "git status")"; expect_allow "a command that is not a merge" "$out"
out="$(run_hook "ALLOW_UNVERIFIED_MERGE=1 $MERGE 7 --squash")"; expect_allow "the visible override" "$out"
[ ! -s "$FAKE/log" ] && pass || fail "the override still read GitHub: $(cat "$FAKE/log")"
out="$(run_hook "$MERGE 7 --squash && $MERGE 8 --squash")"
expect_deny "a command merging two pull requests" "$out" "Cannot judge"

echo "require-verification-run: GitHub unreadable"
setup '{}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$FAKE/view.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the pull request cannot be read" "$out" "HTTP 403" "ALLOW_UNVERIFIED_MERGE=1"
setup '{}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$FAKE/areas.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "areas.json at the base cannot be read" "$out" "areas.json" "HTTP 403"
setup '{}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$FAKE/comments.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the comments cannot be read, in block mode" "$out" "comments" "HTTP 403"

echo "require-verification-run: the read budget runs out (refuses)"
# The sleep is injected, so no case here waits on a real clock (L524), and the stub records every
# wait it was asked for, which a budget that has run out must never ask for.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s/slept"\n' "$WORK" > "$WORK/sleep-stub"; chmod +x "$WORK/sleep-stub"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.fail"
: > "$WORK/slept"
out="$(VR_READ_BUDGET_SECONDS=0 VR_READ_RETRY_SECONDS=5 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a transient failure with no budget left" "$out" "budget"
[ ! -s "$WORK/slept" ] && pass || fail "a retry was waited for past the budget: $(cat "$WORK/slept")"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/view.json.fail"
out="$(VR_READ_BUDGET_SECONDS=0 VR_READ_RETRY_SECONDS=5 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the pull request read times out with no budget left" "$out" "budget"
[ ! -s "$WORK/slept" ] && pass || fail "a retry was waited for past the budget: $(cat "$WORK/slept")"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.flaky"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a read that fails once inside the budget is asked again and answers" "$out"

echo "require-verification-run: a refused sign in is asked again, and said as one (claude-config#1615)"
# GitHub answering 401 to a request that carried no token, as it did to merge-when-ready.sh 1606 three
# times at a load average of 342 on 2026-10-23, is asked again; one that outlasts the tries refuses in
# its own words, never as GitHub being unreadable (L11), and never allows.
SIGNIN='HTTP 401: Requires authentication (https://api.github.com/graphql)'
setup '{}'
printf '%s\n' "$SIGNIN" > "$FAKE/areas.json.flaky"
: > "$WORK/slept"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "an areas.json read whose sign in is refused once is asked again and answers" "$out"
[ "$(grep -c . "$WORK/slept")" = 1 ] && pass || fail "the refused sign in was not waited for once: $(cat "$WORK/slept")"
setup '{}'
printf '%s\n' "$SIGNIN" > "$FAKE/view.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a pull request read refused on every try" "$out" "GitHub refused the sign in 3 times" "ALLOW_UNVERIFIED_MERGE=1"
case "$out" in *"could not be read"*) fail "a refused sign in was said as GitHub unreadable: $out" ;; *) pass ;; esac
setup '{}'
printf '%s\n' "$SIGNIN" > "$FAKE/areas.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "areas.json refused on every try" "$out" "GitHub refused the sign in 3 times reading .claude/verification/areas.json at the base commit"

echo "require-verification-run: a network to GitHub that failed every try is refused as that (claude-config#1728)"
# Since #1675 a failed connection is asked again, but once the tries ran out the refusal said GitHub
# "could not be read", which reads as GitHub refusing (L11). The dial failure is the one that stopped
# #1732 on 2026-10-25, word for word.
DIAL='Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'
setup '{}'
printf '%s\n' "$DIAL" > "$FAKE/view.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a pull request read whose network failed every try" "$out" "could not connect to GitHub 3 times reading the pull request #7" "ALLOW_UNVERIFIED_MERGE=1"
case "$out" in *"could not be read"*) fail "a failed connection was said as GitHub unreadable: $out" ;; *) pass ;; esac
setup '{}'
printf '%s\n' "$DIAL" > "$FAKE/areas.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "areas.json whose network failed every try" "$out" "could not connect to GitHub 3 times reading .claude/verification/areas.json at the base commit"
case "$out" in *"could not be read"*) fail "a failed areas.json connection was said as GitHub unreadable: $out" ;; *) pass ;; esac

echo "require-verification-run: asked by merge-when-ready.sh, it takes the helper's read budget (claude-config#1615)"
# On 2026-10-23, at a load average of 342, its own 15 seconds were spent before it read areas.json, twice. Asked by
# merge-when-ready.sh it runs under no harness timeout, so the helper names a longer budget: a retry
# 20 seconds out is made inside 60 and refused inside the default 15. Either way nothing allows on a
# read that never answered.
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.flaky"
: > "$WORK/slept"
out="$(VR_READ_RETRY_SECONDS=20 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a retry past its own 15 seconds is not made" "$out" "budget"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.flaky"
: > "$WORK/slept"
out="$(MT_GATE_READ_BUDGET_SECONDS=60 VR_READ_RETRY_SECONDS=20 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "the same retry is made inside the budget merge-when-ready.sh hands it" "$out"
[ "$(cat "$WORK/slept")" = 20 ] && pass || fail "the retry inside the helper's budget was not waited for once: $(cat "$WORK/slept")"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/view.json.fail"
out="$(MT_GATE_READ_BUDGET_SECONDS=60 VR_READ_RETRY_SECONDS=20 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a read that never answers still refuses inside the helper's budget" "$out" "ALLOW_UNVERIFIED_MERGE=1"

echo "require-verification-run: every refusal, in block mode"
setup '{}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a passing run at the head, clean egress, stamp and a drive" "$out"
setup '{"no_record": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "no record" "$out" "no verification-run record" "invoices" "ALLOW_UNVERIFIED_MERGE=1"
setup '{"fail": ["C2"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a failing record" "$out" "fails C2"
setup '{"no_receipt": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the receipt missing" "$out" "is not on this machine"
setup '{"record_machine": "Some-Other-Mac"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a receipt from another machine" "$out" "was run on Some-Other-Mac"
setup '{"files": ["src/invoices/list.ts", "src/billing/new.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "an unowned file" "$out" "src/billing/new.ts is owned by no area"
setup '{"older": true, "since": ["src/invoices/list.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a stale record" "$out" "since then this pull request changed src/invoices/list.ts"
grep -q "compare/$OLD...$HEAD" "$FAKE/log" && pass || fail "the compare was not asked from the record's commit to the head: $(cat "$FAKE/log")"
# With no merge since the record the change is the pull request's own, and that one compare is all.
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 1 ] && pass || fail "a stale record with no merge since asked GitHub for $compares compares, wanted 1: $(cat "$FAKE/log")"
setup '{"older": true, "files": ["src/invoices/list.ts", "docs/notes.md"], "since": ["docs/notes.md"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a record from an older commit whose later patch leaves the area alone" "$out"

echo "require-verification-run: a merge of main after the run, where main changed a file the pull request changes (claude-config#3574)"
MB_THEN="4444444444444444444444444444444444444444"
MB_NOW="5555555555555555555555555555555555555555"
setup '{"older": true, "merged": "clean"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "#3574 the pull request's own patch is unchanged, so the record still describes the head" "$out"
# What it costs: three compares more than the one every older record takes, each asked once.
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 4 ] && pass || fail "#3574 the merged case asked GitHub for $compares compares, wanted 4: $(cat "$FAKE/log")"
for pair in "$OLD...$HEAD" "$BASE...$OLD" "$BASE...$HEAD" "$MB_THEN...$MB_NOW"; do
  [ "$(grep -c "compare/$pair" "$FAKE/log")" = 1 ] && pass || fail "#3574 the compare $pair was not asked exactly once: $(cat "$FAKE/log")"
done
# And one read more for the file's mode, which no compare shows: the four commits compared and the
# file, each sent as a variable of the query.
modes_asked="$(grep -c "^api graphql " "$FAKE/log")"
[ "$modes_asked" = 1 ] && pass || fail "#3574 the merged case asked GitHub for the modes $modes_asked times, wanted 1: $(cat "$FAKE/log")"
asked="$(jq -r '[.variables | to_entries[] | select(.key | test("^[cp][0-9]+$")) | .value] | sort | join(" ")' "$FAKE/modes.ask" 2>/dev/null)"
[ "$asked" = "$HEAD $OLD $MB_THEN $MB_NOW src/invoices/list.ts" ] && pass || fail "#3574 the modes were asked for [$asked], wanted the four commits compared and the file"
setup '{"older": true, "merged": "own"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3574 the pull request's own patch changed as well as the merge" "$out" "since then this pull request changed src/invoices/list.ts" "patch to it differs"
modes_asked="$(grep -c "^api graphql " "$FAKE/log")"
[ "$modes_asked" = 0 ] && pass || fail "#3574 a record that is stale anyway asked GitHub for the modes $modes_asked times, wanted 0: $(cat "$FAKE/log")"
# The pull request made the file executable after the run, and main, which changed the file
# elsewhere, was merged in: every compare reads as the clean merge's, and only the mode shows it.
setup '{"older": true, "merged": "clean", "modes": [33188, 33188, 33188, 33261]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3574 the pull request changed the file's mode after the run" "$out" "since then this pull request changed src/invoices/list.ts" "change to its mode is not the one the run saw" "Run it again there"
setup '{"older": true, "merged": "clean", "modes": [33188, 33188, 33261, 33261]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "#3574 a mode only main changed is main's change, so the record still describes the head" "$out"
# A read that fails is never a record that still describes the head, and says what to do next.
for pair in "$BASE...$OLD" "$BASE...$HEAD" "$MB_THEN...$MB_NOW"; do
  setup '{"older": true, "merged": "clean"}'
  printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/compare-$pair.json.fail"
  out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
  expect_deny "#3574 the compare $pair could not be read" "$out" "GitHub could not be read for the changes from ${pair:0:7} to" "HTTP 502" "Try the merge again, or run this area again at ${HEAD:0:7}" "ALLOW_UNVERIFIED_MERGE=1"
done
setup '{"older": true, "merged": "clean"}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/modes.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3574 the file's mode could not be read" "$out" "GitHub could not be read for the mode of src/invoices/list.ts" "HTTP 502" "Try the merge again, or run this area again at ${HEAD:0:7}" "ALLOW_UNVERIFIED_MERGE=1"

echo "require-verification-run: a file the pull request changed at the run and no longer changes (claude-config#3838)"
# The record's commit held a change to a file the head's list of changed files does not name, and
# no merge came since: the pull request's own commits took it out, which that one compare shows.
setup '{"older": true, "since": ["src/invoices/other.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 a file dropped after the run" "$out" "since then src/invoices/other.ts changed and is no longer among the files this pull request changes" "Run it again there"
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 1 ] && pass || fail "#3838 a dropped file with no merge since asked GitHub for $compares compares, wanted 1: $(cat "$FAKE/log")"
# After a merge of main the same file may be one main alone changed. The pull request's patch at
# the record says which: it names a dropped file, and does not name main's.
setup '{"older": true, "merged": "clean", "gone": ["src/invoices/other.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 a file dropped after the run, with main merged in since" "$out" "since then src/invoices/other.ts changed and is no longer among the files this pull request changes" "GitHub lists it in this pull request's patch at the record and not in its files at the head"
[ "$(grep -c "compare/$BASE...$OLD" "$FAKE/log")" = 1 ] && pass || fail "#3838 the pull request's patch at the record was not asked for exactly once: $(cat "$FAKE/log")"
modes_asked="$(grep -c "^api graphql " "$FAKE/log")"
[ "$modes_asked" = 0 ] && pass || fail "#3838 a record that is stale anyway asked GitHub for the modes $modes_asked times, wanted 0: $(cat "$FAKE/log")"
setup '{"older": true, "merged": "clean", "mains": ["src/invoices/other.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "#3838 a file main alone changed, which the pull request never listed, leaves the record standing" "$out"
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 4 ] && pass || fail "#3838 the merged case with a file of main's asked GitHub for $compares compares, wanted 4: $(cat "$FAKE/log")"
# A read that failed says what to do next (#3838): a list every merge needs, and an older record's
# first compare, which a record made at the head would not need.
setup '{}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/comments.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 the comments could not be read" "$out" "GitHub could not be read for this pull request's comments" "HTTP 502" "Try the merge again: this is a read of GitHub that failed, and no new run replaces it"
setup '{"older": true, "since": ["src/invoices/list.ts"]}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/compare.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 the changes since an older record could not be read" "$out" "GitHub could not be read for the changes since its newest record at ${OLD:0:7}" "HTTP 502" "Try the merge again, or run this area again at ${HEAD:0:7}: a record made at the head needs none of these reads"
setup '{"unmeasured": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "unmeasured egress is never clean" "$out" "egress as unmeasured"
setup '{"unrendered": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a record record render never wrote" "$out" "record render"
setup '{"edited": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a record edited after render" "$out" "changed after it was rendered"
setup '{}'
out="$(run_hook "$MERGE 7 --squash")"
expect_deny "an unpinned merge" "$out" "does not pin" "--match-head-commit $HEAD"
setup '{"areas_text": "{\"schema\": \"verification-areas/1\"}"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a malformed areas.json on the base branch" "$out" "is malformed"

echo "require-verification-run: a missing interpreter is named"
. "$HOOK_DIR/lib/no-python-path.sh"
NOPY="$WORK/nopy"
npp_build_bin "$NOPY" jq
ln -s "$WORK/bin/gh" "$NOPY/gh"
if npp_reaches_python3 "$NOPY"; then fail "the premise: $NOPY still reaches python3"; else pass; fi
setup '{}'
# A repository's own merge tool, read by the shell, so nothing before the judge needs python3.
out="$(payload "./scripts/merge-when-green.sh 7" "$REPO" | ( cd "$REPO" && PATH="$NOPY" FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" "$NOPY/bash" "$HOOK" ))"
expect_deny "no python3" "$out" "python3 is not on PATH"
setup '{}'
out="$(VR_SCRIPTS="$WORK/no-such-scripts" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the judge itself missing" "$out" "$WORK/no-such-scripts/merge_check.py"

echo "require-verification-run: a redirection in front of gh is the shell's, never the command's name (claude-config#2235)"
# `2>/dev/null gh pr merge 7` merges. The reader took the redirection for the command's name, so the
# gate saw a command named 2>/dev/null and the unverified merge went through. Each case also runs
# through a copy of the hooks whose reader passes no redirection over, which must let it through (L1).
# The copy is the hooks folder alone, so VR_SCRIPTS names the real judge beside this suite.
if python3 -B "$HOOK_DIR/lib/loose-reader.py" "$HOOK_DIR" "$WORK/loose-redirects" redirects; then pass
else fail "#2235 the loose copy of the hooks is made"; fi
vr_redirected() {  # $1 = what, $2 = command
  setup '{"no_record": true}'
  out="$(run_hook "$2")"
  expect_deny "#2235 $1" "$out" "no verification-run record"
  out="$(payload "$2" "$REPO" | ( cd "$REPO" && PATH="$WORK/bin:$PATH" FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" \
    VR_SLEEP=true VR_SCRIPTS="$SCRIPTS" bash "$WORK/loose-redirects/require-verification-run.sh" ))"
  expect_allow "#2235 the loose copy lets it through, so the case is one the fix decides: $1" "$out"
}
vr_redirected "a merge behind an error redirection" "2>/dev/null $MERGE 7 --squash --match-head-commit $HEAD"
vr_redirected "a merge behind an output redirection" "> /dev/null $MERGE 7 --squash --match-head-commit $HEAD"
vr_redirected "a merge behind input and an assignment" "</dev/null A=1 $MERGE 7 --squash --match-head-commit $HEAD"

echo "require-verification-run: the screenshots check (#2516) warns first, blocks when switched, and has its own override"
setup '{"screens": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
if denied "$out"; then fail "warn mode screenshots refused the merge: ${out:0:400}"
elif says "$ctx" "invoices list base 1440 light" && says "$ctx" "invoices list head 1280 dark" && says "$ctx" "warn mode"; then pass
else fail "a UI pull request with no pictures did not warn, naming each one, behind a passing block mode run: ${out:0:600}"; fi
setup '{"screens": true, "shots_mode": "block"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "screenshots in block mode with none in the body" "$out" "invoices list head 1440 light" "ALLOW_NO_SCREENSHOTS=1"
out="$(run_hook "ALLOW_NO_SCREENSHOTS=1 $MERGE 7 --squash --match-head-commit $HEAD")"
ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
if denied "$out"; then fail "ALLOW_NO_SCREENSHOTS=1 did not let the merge through: ${out:0:400}"
elif says "$ctx" "overridden"; then pass
else fail "the screenshots override was not said to the session: ${out:0:400}"; fi
setup '{"screens": true, "shots_mode": "block", "block": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a rendered pictures block whose files the branch holds, in block mode" "$out"
grep -q "contents/pr-7/$HEAD?ref=cccccccccccccccccccccccccccccccccccccccc" "$FAKE/log" && grep -q " repos/acme/widget$" "$FAKE/log" \
  && pass || fail "the pictures folder and the repository's visibility were not read: $(cat "$FAKE/log")"
setup '{"screens": true, "shots_mode": "block", "block": true}'
printf '[]' > "$FAKE/listing.json"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a pictures block whose files the branch does not hold" "$out" "do not resolve"
setup '{"screens": true, "shots_mode": "block", "block": true}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/listing.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the pictures folder cannot be listed" "$out" "HTTP 502"
setup '{}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "block mode with no screens declared stays silent" "$out"

echo "require-verification-run: warn mode allows, says the verdict, and tallies it by pull request"
for pr in 1 2 3 4 5; do
  setup "{\"mode\": \"warn\", \"unmeasured\": true, \"pr\": $pr}"
  # One receipt home across the five, as on a real Mac.
  rm -rf "$HOME_V"; HOME_V="$WORK/warn-home"
  SCRIPTS="$SCRIPTS" python3 "$WORK/fixture.py" "$FAKE" "$HOME_V" "{\"mode\": \"warn\", \"unmeasured\": true, \"pr\": $pr}"
  out="$(run_hook "$MERGE $pr --squash --match-head-commit $HEAD")"
  if denied "$out"; then fail "warn mode refused PR $pr: ${out:0:300}"; continue; fi
  ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
  if says "$ctx" "warn mode" && says "$ctx" "would be refused" && says "$ctx" "egress as unmeasured"; then pass
  else fail "warn mode's verdict for PR $pr did not reach the session: ${out:0:400}"; fi
done
lines="$(cat "$HOME_V/merge-tally/acme/widget.jsonl" 2>/dev/null | grep -c .)"
[ "$lines" = 5 ] && pass || fail "the tally holds $lines lines, wanted 5"
says "$ctx" "5 pull requests judged" && pass || fail "the last verdict does not count the tally: $ctx"

echo "verification-tally-notice: the count reached raises the switch to block picker, in the main session only"
notice() {  # $1 = extra payload JSON or empty
  # A guard that leaves before reading stdin closes the pipe on the writer, which is the hook doing
  # its job, so the writer's broken pipe is not reported.
  payload "ls" "$REPO" "${1:-}" 2>/dev/null | VERIFICATION_HOME="$HOME_V" bash "$NOTICE"
}
out="$(notice '{"agent_id": "abc"}')"
expect_allow "a subagent is never asked to raise a picker" "$out"
out="$(CLAUDE_DETACHED_RUN=1 notice)"
expect_allow "a headless run has nobody to ask" "$out"
# Run by its bare name from its own folder, BASH_SOURCE holds no slash. The folder the hook hands its
# inline python was cut with %/*, which leaves a bare name whole, so the folder was not found and the
# notice ended with nothing said (the lessons review of claude-config#2678). On a copy of the tally,
# so the asked once mark it leaves does not reach the checks below.
cp -R "$HOME_V" "$WORK/home-bare"
out="$(payload "ls" "$REPO" "" 2>/dev/null | (cd "$HOOK_DIR" && VERIFICATION_HOME="$WORK/home-bare" bash verification-tally-notice.sh))"
if [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = block ] && says "$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)" "Switch to block"; then pass
else fail "run by its bare name from its own folder, the notice did not ask for the picker: ${out:0:300}"; fi
# Asleep nobody is there to answer the picker, so the notice stands down. In the session Dan took
# out of the night with /wake-here (claude-config#4437) it asks again, and in no other session.
# Each on a copy of the tally, as above.
boot="$(sysctl -n kern.boottime 2>/dev/null | sed -n -E 's/^\{ sec = ([0-9]+).*/\1/p')"
mkdir -p "$WORK/night/awake/g-test"
printf '{"v":1,"generation":"g-test","until":%s000,"bootTime":%s}\n' "$(( $(date +%s) + 3600 ))" "${boot:-0}" > "$WORK/night/current.json"
notice_at_night() {  # $1 = a name for its copy of the tally, $2 = the session the payload names
  cp -R "$HOME_V" "$WORK/home-$1"
  payload "ls" "$REPO" "{\"session_id\": \"$2\"}" 2>/dev/null | CLAUDE_SLEEP_RECORD="$WORK/night/current.json" VERIFICATION_HOME="$WORK/home-$1" bash "$NOTICE"
}
out="$(notice_at_night asleep s1)"
expect_allow "asleep, the notice stands down" "$out"
printf '{"v":1,"generation":"g-test","session":"s1","at":0}\n' > "$WORK/night/awake/g-test/s1.json"
out="$(notice_at_night left s1)"
if [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = block ] && says "$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)" "Switch to block"; then pass
else fail "in the session Dan took out of the night, the notice did not ask for the picker: ${out:0:300}"; fi
out="$(notice_at_night other s2)"
expect_allow "with only another session out of the night, the notice still stands down" "$out"
out="$(notice)"
reason="$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)"
if [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = block ] && says "$reason" "AskUserQuestion" \
   && says "$reason" "acme/widget" && says "$reason" "Switch to block" && says "$reason" "egress-unmeasured"; then pass
else fail "the notice did not ask for the picker with the tally: ${out:0:500}"; fi
says "$reason" "Recommended: Keep warn" && pass || fail "with every refusal unmeasured egress, keeping warn is not what it recommends: $reason"
out="$(notice)"
expect_allow "asked once, then quiet until five more pull requests" "$out"
rm -rf "$WORK/empty-home"; mkdir -p "$WORK/empty-home"
out="$(payload "ls" "$REPO" "" | VERIFICATION_HOME="$WORK/empty-home" bash "$NOTICE")"
expect_allow "no tally at all" "$out"

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
