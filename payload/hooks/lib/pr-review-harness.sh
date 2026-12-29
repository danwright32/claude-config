#!/usr/bin/env bash

PRV_LIB="${BASH_SOURCE[0]%/*}"; [ "$PRV_LIB" != "${BASH_SOURCE[0]}" ] || PRV_LIB=.; PRV_LIB="$(cd "${PRV_LIB:-/}" && pwd)"
PRV_DIR="$(cd "$PRV_LIB/.." && pwd)"
LIB="$PRV_DIR/lib/pr-review.sh"
. "$PRV_LIB/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so no wait on a review can be bounded. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"
CREATE_HOOK="$PRV_DIR/ai-review-on-pr.sh"
GATE="$PRV_DIR/pr-review-gate.sh"
NUDGE="$PRV_DIR/ai-review-nudge.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

export AI_REVIEW_STATE_DIR="$WORKDIR/state"
export MWR_PHASE_DIR="$WORKDIR/phases"
export CLAUDECODE=1
export PR_REVIEW_DEADLINE_SECONDS=30
export AI_REVIEW_HOST="Daniels-MacBook-Pro-2"
unset AI_REVIEW_HOSTS SKIP_PR_REVIEW 2>/dev/null || true

FAKEBIN="$WORKDIR/bin"; mkdir -p "$FAKEBIN"
export FAKE_LOG="$WORKDIR/fakelog"; mkdir -p "$FAKE_LOG"
export FAKE_STREAM="$PRV_DIR/lib/fake-claude-stream.py"
cat > "$FAKEBIN/claude" <<'EOS'
#!/usr/bin/env bash
[ "${1:-}" = --version ] && { echo "${FAKE_CLAUDE_VERSION:-2.1.325} (Claude Code)"; exit 0; }
if [ -n "${FAKE_CLAUDE_REFUSE_OPTION:-}" ]; then
  for a in "$@"; do
    [ "$a" = "$FAKE_CLAUDE_REFUSE_OPTION" ] && { echo "error: unknown option '$a'" >&2; exit 1; }
  done
fi
for a in "$@"; do
  if [ "$a" = stream-json ] && [ -z "${FAKE_STREAM_INNER:-}" ]; then
    FAKE_STREAM_INNER=1 "$0" "$@" | python3 "$FAKE_STREAM"; exit "${PIPESTATUS[0]}"
  fi
done
printf 'called\n' >> "$FAKE_LOG/calls"
printf '%s\x1e' "$@" > "$FAKE_LOG/args"
prev=""; for a in "$@"; do
  [ "$prev" = --append-system-prompt-file ] && cat "$a" > "$FAKE_LOG/appended"; prev="$a"
done
env > "$FAKE_LOG/env"
cat > "$FAKE_LOG/stdin.$$"
cp "$FAKE_LOG/stdin.$$" "$FAKE_LOG/stdin"
grp="$(awk 'match($0, /THIS REVIEW IS GROUP [0-9]+/) { print substr($0, RSTART + 21, RLENGTH - 21); exit }' "$FAKE_LOG/stdin.$$")"
if [ -n "$grp" ]; then
  mv "$FAKE_LOG/stdin.$$" "$FAKE_LOG/stdin.g$grp"
  v="FAKE_GROUP_${grp}_SLEEP"; sleep "${!v:-0}"
  v="FAKE_GROUP_${grp}_OUT"; [ -n "${!v:-}" ] && { printf '%s\n' "${!v}"; exit 0; }
else
  rm -f "$FAKE_LOG/stdin.$$"
fi
sleep "${FAKE_CLAUDE_SLEEP:-0}"
if [ -n "${FAKE_CLAUDE_HOLD:-}" ]; then
  t0=$SECONDS
  while [ ! -e "$FAKE_CLAUDE_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do sleep 0.1; done
fi
[ -n "${FAKE_CLAUDE_STDERR_FILE:-}" ] && cat "$FAKE_CLAUDE_STDERR_FILE" >&2
[ -n "${FAKE_CLAUDE_EXIT:-}" ] && { echo "fake claude: simulated failure" >&2; exit "$FAKE_CLAUDE_EXIT"; }
[ -n "${FAKE_CLAUDE_EMPTY:-}" ] && exit 0
if [ -n "${FAKE_CLAUDE_TOOL:-}" ]; then
  offered=1; in_list=0
  for a in "$@"; do
    case "$a" in
      --disallowedTools=*|--disallowed-tools=*) in_list=0; a="${a#*=}" ;;
      --disallowedTools|--disallowed-tools) in_list=1; continue ;;
      -*) in_list=0; continue ;;
      *) [ "$in_list" = 1 ] || continue ;;
    esac
    for t in $(printf '%s' "$a" | tr ',' ' '); do [ "$t" = "ReportFindings" ] && offered=0; done
  done
  if [ "$offered" = 1 ]; then
    printf 'I reported 1 finding through ReportFindings. It is rated plausible; I did not run any code.\n\n1. **App/Sync.swift:3**, deleteEvent still swallows the error.\n'
  else
    printf 'App/Sync.swift:3: deleteEvent still swallows the error createEvent now reports (L215). Should be: report it the same way. [severity: major]\n'
  fi
  exit 0
fi
if [ -n "${FAKE_CLAUDE_OUT_FILE:-}" ]; then cat "$FAKE_CLAUDE_OUT_FILE"; exit 0; fi
if [ -n "${FAKE_CLAUDE_OUT:-}" ]; then printf '%s\n' "$FAKE_CLAUDE_OUT"; exit 0; fi
printf 'App/Sync.swift:3: deleteEvent still swallows the error createEvent now reports (L215). Should be: report it the same way. [severity: major]\n'
EOS
chmod +x "$FAKEBIN/claude"

cat > "$FAKEBIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG/gh-calls"
case "$*" in
  "auth status"*) exit 0 ;;
  "api graphql"*HeadRefForcePushedEvent*)
    [ -n "${FAKE_PUSHES_FAIL:-}" ] && { printf '%s\n' "$FAKE_PUSHES_FAIL" >&2; exit 1; }
    n=""
    for a in "$@"; do case "$a" in number=*) [ -n "$n" ] || n="${a#number=}" ;; esac; done
    [ -f "$FAKE_LOG/pushes-$n.json" ] && { cat "$FAKE_LOG/pushes-$n.json"; exit 0; }
    printf '%s\n' '{"data":{"repository":{"pullRequest":{"timelineItems":{"nodes":[]}}}}}'; exit 0 ;;
  "api graphql"*) [ -n "${FAKE_NODE_FAIL:-}" ] && { printf '%s\n' "$FAKE_NODE_FAIL" >&2; exit 1; }
                  printf '%s\n' "${FAKE_NODE_JSON:-}"; exit 0 ;;
  "pr view"*) case "$*" in *body,comments*) [ -n "${FAKE_GH_PR_ERR:-}" ] && { printf '%s\n' "$FAKE_GH_PR_ERR" >&2; exit 1; } ;; esac
              [ -f "$FAKE_LOG/pr-view-$3.json" ] && { cat "$FAKE_LOG/pr-view-$3.json"; exit 0; }
              [ -f "$FAKE_LOG/pr-view.json" ] && { cat "$FAKE_LOG/pr-view.json"; exit 0; }
              echo "no pull requests found for branch" >&2; exit 1 ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
EOS
chmod +x "$FAKEBIN/gh"
cat > "$FAKEBIN/fake-sleep" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$FAKE_LOG/sleeps"
EOS
chmod +x "$FAKEBIN/fake-sleep"
export PR_REVIEW_SLEEP="$FAKEBIN/fake-sleep"
export PATH="$FAKEBIN:$PATH"
calls(){ [ -f "$FAKE_LOG/calls" ] && grep -c . "$FAKE_LOG/calls" || echo 0; }

ORIGIN="$WORKDIR/origin.git"
git init -q --bare "$ORIGIN"
REPO="$WORKDIR/repo"
mkdir -p "$REPO/App"
git init -q "$REPO"
G(){ git -C "$REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G symbolic-ref HEAD refs/heads/main
printf 'func createEvent() {}\nfunc deleteEvent() {}\n' > "$REPO/App/Sync.swift"
printf '# fixture\n' > "$REPO/README.md"
G add App/Sync.swift README.md
G commit -q -m seed
G remote add origin "$ORIGIN"
G push -q -u origin main 2>/dev/null
git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
G remote set-head origin main 2>/dev/null || true

G checkout -q -b feat/sync
printf 'func createEvent() throws {}\nfunc deleteEvent() {}\n// two\n' > "$REPO/App/Sync.swift"
G commit -q -am "one"
printf '# fixture\n\nMore.\n' > "$REPO/README.md"
G commit -q -am "two"
G push -q -u origin feat/sync 2>/dev/null
HEAD_SHA="$(G rev-parse HEAD)"
BASE_SHA="$(G merge-base origin/main HEAD)"

path_without(){
  local dest="$WORKDIR/$1" d t b n skip
  shift
  if [ ! -d "$dest" ]; then
    mkdir -p "$dest"
    for d in /bin /usr/bin /usr/local/bin /opt/homebrew/bin "$FAKEBIN"; do
      [ -d "$d" ] || continue
      for t in "$d"/*; do
        b="$(basename "$t")"; skip=0
        for n in "$@"; do
          # shellcheck disable=SC2254
          case "$b" in $n) skip=1 ;; esac
        done
        [ "$skip" = 1 ] && continue
        [ -e "$dest/$b" ] || ln -s "$t" "$dest/$b" 2>/dev/null
      done
    done
  fi
  printf '%s' "$dest"
}
prr(){ bash "$LIB" "$@" 2>&1; }
key(){ bash -c ". \"$PRV_DIR/lib/ai-review-common.sh\"; ar_repo_key '$REPO'"; }
KEY="$(key)"
final_of(){ printf '%s/%s-pr-%s.txt' "$AI_REVIEW_STATE_DIR" "$KEY" "$1"; }
wait_final(){
  local f; f="$(final_of "$1")"
  hang_wait '[ -e "$f" ] || [ ! -e "$f.pending" ]'
  [ -e "$f" ] || return 1
  local n="${f##*/}"; n="${n%.txt}"
  hang_wait '! { [ -e "$AI_REVIEW_STATE_DIR/$n.diff" ] || compgen -G "$AI_REVIEW_STATE_DIR/parts/$n.*" >/dev/null; }'
  return 0
}
. "$PRV_LIB/review-runners-done.sh" || {
  echo "FAIL: $(basename "$0"): lib/review-runners-done.sh is missing, so the state folder could be wiped under a runner. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
reset_state(){
  runners_done || bad "a reviewer runner from the case before was still running ${HANG_S}s later, the hang ceiling, so this case could read its answer"
  rm -rf "$AI_REVIEW_STATE_DIR" "$FAKE_LOG"; mkdir -p "$FAKE_LOG"
}
meta(){ awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' "$1"; }
answered_of(){ awk '/not counted|so none is new/ { on = 1 } on' <<<"$1"; }
new_of(){ awk '/not counted|so none is new/ { exit } { print }' <<<"$1"; }
none_answered(){ check_eq "$1" "" "$(answered_of "$2")"; }

create_payload(){
  python3 -c '
import json, sys
r = {"stdout": sys.argv[4], "stderr": sys.argv[5]}
if sys.argv[3] != "":
    r["exit_code"] = int(sys.argv[3])
print(json.dumps({"session_id": "s1", "cwd": sys.argv[1], "hook_event_name": "PostToolUse", "tool_name": "Bash",
                  "tool_input": {"command": sys.argv[2]}, "tool_response": r}))' "$REPO" "$1" "$2" "${3:-}" "${4:-}"
}
fire_create(){ create_payload "$@" | bash "$CREATE_HOOK" 2>&1; }
key_in(){ [[ "$1" =~ PR_REVIEW_READ=([a-f0-9]+) ]] && printf '%s' "${BASH_REMATCH[1]}"; }
fire_gate(){
  python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$REPO" "$1" \
    | bash "$GATE" 2>&1
}
pr_reads(){ if [ -f "$FAKE_LOG/gh-calls" ]; then grep -c 'body,comments' "$FAKE_LOG/gh-calls" || true; else echo 0; fi; }

pr_json(){
  python3 - "$@" > "$FAKE_LOG/pr-view-$1.json" <<'PY'
import json, os, sys
def comment(c):
    assoc, when, body = c.split("|", 2)
    who = "danwright32" if assoc != "NONE" else "stranger"
    return {"author": {"login": who}, "authorAssociation": assoc, "createdAt": when, "body": body}
n, state, head, body = sys.argv[1:5]
files = [{"path": p} for p in os.environ.get("PRJ_FILES", "").split(",") if p]
print(json.dumps({"number": int(n), "state": state, "headRefName": head, "baseRefName": "main",
  "headRefOid": "", "isCrossRepository": False, "body": body, "files": files,
  "comments": [comment(c) for c in sys.argv[5:]]}))
PY
}
rw_start(){
  FAKE_CLAUDE_OUT="$4" prr start --dir "$REPO" --sha "$1" --base-ref main --branch "$2" --pr "$3" >/dev/null
  wait_final "$1" || bad "#1340 the review of ${1:0:7} finished"
}
rw_check(){ prr check --dir "$REPO" --sha "$1" --base-ref main --branch "$2" --pr "$3"; }
claim_of(){
  case "$2" in
    first) printf '%s:14: fetchAll swallows the decoding error and returns an empty list, so a bad payload reads as no rows (L10). Should be: throw it. [severity: major]' "$1" ;;
    again) printf '%s:14: fetchAll still swallows the decoding error and returns an empty list, so a bad payload looks like no rows (L10). Should be: rethrow it. [severity: major]' "$1" ;;
    other) printf '%s:14: the retry count is read from a constant the tests cannot change, so a test of the backoff waits for real (L524). Should be: inject it. [severity: major]' "$1" ;;
  esac
}

prv_push_fix(){
  printf 'func pushed() {}\n' >> "$REPO/App/Sync.swift"; G commit -q -am "fix after review"
  G push -q 2>/dev/null
  PUSHED_SHA="$(G rev-parse HEAD)"
}
OG(){ git -C "$OTHER" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
prv_move_origin_main(){
  OTHER="$WORKDIR/other-clone"
  git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
  OG checkout -q main
  for n in 1 2 3; do printf 'moved %s\n' "$n" >> "$OTHER/Moved.md"; OG add Moved.md; OG commit -q -m "main moved $n"; done
  OG push -q origin main 2>/dev/null
  NEW_MAIN="$(OG rev-parse HEAD)"
}
prv_later_state(){
  prv_push_fix
  prv_move_origin_main
  if [ "$(G rev-parse HEAD)" != "$HEAD_SHA" ] && [ "$(git -C "$ORIGIN" rev-parse main)" = "$NEW_MAIN" ] \
    && [ "$(G rev-parse origin/main)" != "$NEW_MAIN" ]; then ok
  else bad "setup: feat/sync is a commit past its first head and origin's main is three past this checkout's copy"; fi
}

prv_result(){
  echo
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [[ "$fail" -eq 0 ]]
}
