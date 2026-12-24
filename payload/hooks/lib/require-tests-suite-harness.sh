#!/usr/bin/env bash
_REQUIRE_TESTS_HARNESS_LIB="${BASH_SOURCE[0]%/*}"; [ "$_REQUIRE_TESTS_HARNESS_LIB" != "${BASH_SOURCE[0]}" ] || _REQUIRE_TESTS_HARNESS_LIB=.
_REQUIRE_TESTS_HARNESS_LIB="$(cd "${_REQUIRE_TESTS_HARNESS_LIB:-/}" && pwd)"

pass=0
fail=0
# ===========================================================================
# END TO END: drive the real hook and assert its exit code. (#734)
#
# The unit tests above run pure classifiers copied out of the hook, so they cannot
# see a gate that has stopped gating: both #733 bugs shipped behind a fully
# green unit suite. Everything below runs the hook as a subprocess with a JSON
# payload on stdin, exactly as Claude Code invokes it.
#
# Two traps that make these tests FAKE GREEN if you get them wrong:
#   1. A scratch repo with no upstream makes the hook diff a branch against
#      itself, so it finds no files and exits 0. Every "allowed" assertion then
#      passes for the wrong reason. Hence the bare remote and `push -u`.
#   2. Double quotes in a hand built JSON payload break the parse, and the hook
#      exits 0. Hence python json.dumps, never a printf template.
# The must-block canary below is the guard: if it ever stops blocking, the
# harness itself is broken, no matter how green the rest reads.
# ===========================================================================

# PATH without claude on it (claude lives in ~/.local/bin), so the hook's
# `command -v claude` check can be exercised in both directions.
PATH_NOCLAUDE="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

# STUB_CLAUDE_LOG, a directory: each call's input is kept there as call.1, call.2 and so on, so a
# case can count the calls and read what each one was shown. STUB_CLAUDE_RULES, a file of lines
# "<text><TAB><answer>": the first line whose text appears in the call's input gives the answer,
# so the stub answers by what it was SHOWN, as a judge does (#1998); no rule matching, it answers
# STUB_CLAUDE_OUT.
STUB_DIR="$(mktemp -d)"
cat > "$STUB_DIR/claude" <<'STUB'
#!/usr/bin/env bash
input="$(cat)"
# STUB_CLAUDE_VANISH: the stand in removes itself once it has read its input, so every later call
# finds no claude on the path and fails before it launches (#2153).
[ -n "${STUB_CLAUDE_VANISH:-}" ] && rm -f "$0"
# STUB_CLAUDE_SLEEP: seconds each call takes, so the hook's own clock moves past a deadline while
# a reading runs (#2249); the hook's clock cannot be set mid run, only at its start.
[ -n "${STUB_CLAUDE_SLEEP:-}" ] && sleep "$STUB_CLAUDE_SLEEP"
[ -n "${STUB_CLAUDE_STDIN:-}" ] && printf '%s' "$input" > "$STUB_CLAUDE_STDIN"
if [ -n "${STUB_CLAUDE_LOG:-}" ]; then
  # Claimed with noclobber, because further readings run at once (#2153) and two calls looking for
  # the first free number at the same moment would write one file.
  n=1; while ! ( set -C; : > "$STUB_CLAUDE_LOG/call.$n" ) 2>/dev/null; do n=$((n+1)); done
  printf '%s' "$input" > "$STUB_CLAUDE_LOG/call.$n"
fi
# STUB_CLAUDE_MEET, a directory: a call over the rest of the tests marks itself there and waits, no
# longer than the hang ceiling FAKE_HANG_S hands this stand in (hooks/lib/hang-wait.sh), for a
# second such call to start, recording "met" when one does. Readings made one after another never
# meet; readings made at once do, without any fixed sleep deciding it.
if [ -n "${STUB_CLAUDE_MEET:-}" ]; then
  case "$input" in *'CHANGES THE FIRST READER FOUND NO TEST FOR'*)
    # The mark is taken away when the call ends, so two calls one after the other are never both
    # marked; once two have met, later calls do not wait. The marks are counted by a glob, never a
    # pipeline into grep (test-pipefail-shortcircuit.sh); this call's own mark is always one of them.
    : > "$STUB_CLAUDE_MEET/started.$$"
    t0=$SECONDS; while [ ! -e "$STUB_CLAUDE_MEET/met" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do
      marks=("$STUB_CLAUDE_MEET"/started.*)
      [ "${#marks[@]}" -ge 2 ] && { : > "$STUB_CLAUDE_MEET/met"; break; }
      sleep 0.1
    done
    rm -f "$STUB_CLAUDE_MEET/started.$$" ;;
  esac
fi
[ -n "${STUB_CLAUDE_ARGS:-}" ] && printf '%s\n' "$@" > "$STUB_CLAUDE_ARGS"
[ -n "${STUB_CLAUDE_MDS:-}" ] && printf '%s\n' "${CLAUDE_CODE_DISABLE_CLAUDE_MDS:-unset}" > "$STUB_CLAUDE_MDS"
# STUB_CLAUDE_CLOCK_AT, a file holding "<text><TAB><seconds>": a call whose input holds the text
# writes the seconds into REQUIRE_TESTS_CLOCK_FILE, so the hook's clock jumps forward while that
# reading runs, with no real wait (#3327).
if [ -n "${STUB_CLAUDE_CLOCK_AT:-}" ] && [ -n "${REQUIRE_TESTS_CLOCK_FILE:-}" ]; then
  IFS=$'\t' read -r text secs < "$STUB_CLAUDE_CLOCK_AT"
  case "$input" in *"$text"*) printf '%s\n' "$secs" > "$REQUIRE_TESTS_CLOCK_FILE" ;; esac
fi
# STUB_CLAUDE_ONCE, a file holding "<text><TAB><answer>": the first call whose input holds the text
# claims the file by renaming it, which only one call can do, and gives that answer; every later
# call goes on to the rules below. A judge that answers unreadably once (#3327).
if [ -n "${STUB_CLAUDE_ONCE:-}" ] && [ -f "$STUB_CLAUDE_ONCE" ]; then
  IFS=$'\t' read -r text answer < "$STUB_CLAUDE_ONCE"
  case "$input" in *"$text"*)
    if mv "$STUB_CLAUDE_ONCE" "$STUB_CLAUDE_ONCE.taken.$$" 2>/dev/null; then printf '%s' "$answer"; exit 0; fi ;;
  esac
fi
# STUB_CLAUDE_BOTH, a file holding "<text><TAB><text><TAB><answer>": a call whose input holds both
# texts gets the answer, so the stand in calls a change covered only when it is shown the change
# and its test together, as a judge reading a diff does (#4555).
if [ -n "${STUB_CLAUDE_BOTH:-}" ] && [ -f "$STUB_CLAUDE_BOTH" ]; then
  IFS=$'\t' read -r text text2 answer < "$STUB_CLAUDE_BOTH"
  case "$input" in *"$text"*) case "$input" in *"$text2"*) printf '%s' "$answer"; exit 0 ;; esac ;; esac
fi
if [ -n "${STUB_CLAUDE_RULES:-}" ]; then
  while IFS=$'\t' read -r text answer; do
    [ -n "$text" ] || continue
    case "$input" in *"$text"*) printf '%s' "$answer"; exit "${STUB_CLAUDE_EXIT:-0}" ;; esac
  done < "$STUB_CLAUDE_RULES"
fi
[ -n "${STUB_CLAUDE_OUT:-}" ] && printf '%s' "$STUB_CLAUDE_OUT"
exit "${STUB_CLAUDE_EXIT:-0}"
STUB
chmod +x "$STUB_DIR/claude"
PATH_STUB="$STUB_DIR:$PATH_NOCLAUDE"

# One parent dir for every scratch repo. mk_repo runs inside $(...), a subshell,
# so it cannot append to an array in this shell: a tracking array would silently
# stay empty and leak every repo it made.
TMPROOT="$(mktemp -d)"
cleanup() { rm -rf "$STUB_DIR" "$TMPROOT" ${FNS_DIR:+"$FNS_DIR"}; }
trap cleanup EXIT

# The gate records every push it reaches (claude-config#1075). Pointed at a throwaway ledger so a
# test push is never counted among real ones; LEDGER is what the record cases below read.
export PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger"
LEDGER="$PUSH_GATE_LEDGER_DIR/push-gates.tsv"

# A scratch repo WITH a bare remote and a tracking branch. Without the upstream
# the hook has no merge base and silently allows everything (trap 1 above).
mk_repo() {
  local root
  root="$(mktemp -d "$TMPROOT/repo.XXXXXX")"
  git init -q --bare "$root/origin.git"
  git init -q "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@example.com
    git config user.name tester
    git config commit.gpgsign false
    echo init > README.md
    git add README.md
    git commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin HEAD
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}

CODE=0
ERR=""
OUT=""
# run_hook <cwd> <command> [PATH to use]
# Each run starts with no record of passed pushes (claude-config#4555), so a case that drives the
# gate twice over one head has it judged both times, as every case here was written to. A real
# push moves the upstream on, which these runs never do. The cases about that record set
# PASSED_KEEP=1 and clear it themselves.
PASSED_KEEP=0
run_hook() {
  local cwd="$1" cmd="$2" usepath="${3:-$PATH_STUB}" payload errf
  [ "$PASSED_KEEP" = 1 ] || rm -f "$PUSH_GATE_LEDGER_DIR/passed-pushes.tsv"
  errf="$(mktemp)"
  payload="$(HK_CMD="$cmd" HK_CWD="$cwd" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"],"tool_use_id":os.environ.get("HK_ID","toolu_test")}))')"
  OUT="$(printf '%s' "$payload" | env PATH="$usepath" bash "$HOOK" 2>"$errf")"
  CODE=$?
  ERR="$(cat "$errf")"
  rm -f "$errf"
}

want_code() {
  if [ "$CODE" = "$1" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: $2: expected exit $1, got $CODE"; fi
}
# A push the gate could not judge is let through with exit 0 and its notice as the systemMessage on
# stdout (claude-config#1912). It was exit 1, the non blocking error, whose first stderr line Claude
# Code shows; exit 1 is also what "onFailure": "block" refuses, so the notice moved to the channel
# that is shown on exit 0. stderr still carries it, for the debug log.
. "$_REQUIRE_TESTS_HARNESS_LIB/hook-notice.sh"
want_allowed_notice() {   # want_allowed_notice <desc> [ERE, default the gate's own DID NOT RUN]
  local why
  why="$(hook_notice_verdict "$OUT" "${2:-TEST GATE DID NOT RUN}")"
  if [ "$CODE" = 0 ] && [ -z "$why" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: #1912 $1: expected exit 0 with the notice as a systemMessage, got exit $CODE. $why"; fi
}
want_stderr() {
  if grep -Eiq "$1" <<< "$ERR"; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: $2: stderr did not match /$1/. Got: [$ERR]"; fi
}
want_silent() {
  if [ -z "$ERR" ]; then pass=$((pass+1));
  else fail=$((fail+1)); echo "FAIL: $1: expected NO stderr, got: [$ERR]"; fi
}
# Stage a source change plus a real test file, committed against the upstream.
seed_source_and_test() {
  local w="$1"
  (
    cd "$w" || exit 1
    mkdir -p lib tests
    printf 'export function add(a, b) { return a + b; }\n' > lib/calc.js
    printf 'test("add", () => { expect(add(1,2)).toBe(3); });\n' > tests/calc.test.js
    git add lib/calc.js tests/calc.test.js
    git commit -qm "add calc"
  ) >/dev/null 2>&1
}

seed_source_only() {
  local w="$1"
  (
    cd "$w" || exit 1
    mkdir -p lib
    printf 'export function add(a, b) { return a + b; }\n' > lib/calc.js
    git add lib/calc.js
    git commit -qm "add calc"
  ) >/dev/null 2>&1
}

# --- THE CANARY: a plain code change with no test MUST block. -------------
# If this ever passes, the harness is lying and every other case below is void.
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git push"
want_code 2 "canary: source with no test must BLOCK"
seed_issue_push() {   # $1 = repo  ->  about 31 KB of code and 34 KB of tests, the covering test last
  local w="$1"
  (
    cd "$w" || exit 1
    mkdir -p lib tests
    python3 -c 'for i in range(31 * 1024 // 40):
    print("export const field%05d = () => %05d;   //" % (i, i))' > lib/stand-in.js
    python3 -c 'for i in range(34 * 1024 // 64):
    print("test(\"case %05d\", () => { expect(pad(%05d)).toBe(%05d); });" % (i, i, i))
print("test(\"reads the new field\", () => { expect(field00001()).toBe(1); }); // NEW_FIELD_MARKER")' > tests/stand-in.test.js
    git add lib/stand-in.js tests/stand-in.test.js
    git commit -qm "stand in reads the new field"
  ) >/dev/null 2>&1
}
BLOCK_ONE='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the stand in reading the new field\"]}"}'
COVERED_ONE='{"result":"{\"covered\":[1]}"}'
COVERED_NONE='{"result":"{\"covered\":[]}"}'
# The heading only a call over the rest of the tests carries, so a rule can answer those calls.
LATER_CALL='CHANGES THE FIRST READER FOUND NO TEST FOR'
RULES="$TMPROOT/judge-rules"
calls_in() { local n=0; while [ -e "$1/call.$((n+1))" ]; do n=$((n+1)); done; echo "$n"; }
ledger_last() { tail -n 1 "$LEDGER" 2>/dev/null | cut -f "$1"; }
PASS_JSON='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}'
row_of() { awk -F '\t' -v id="$1" '$7 == id' "$LEDGER" 2>/dev/null | tail -1; }
col() { printf '%s' "$1" | awk -F '\t' -v n="$2" '{ print $n }'; }
want_row() {   # <call id> <outcome> <label> [detail pattern]
  local r; r="$(row_of "$1")"
  if [ "$(col "$r" 3)" = tests ] && [ "$(col "$r" 4)" = "$2" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $3: expected a tests row with outcome $2, got [$r]"; fi
  if [ -n "${4:-}" ]; then
    if grep -Eq "$4" <<< "$(col "$r" 14)"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $3: the row's detail did not match /$4/: [$(col "$r" 14)]"; fi
  fi
}
mk_merged_main() {   # $1 = repo  $2 = own | untested | conflict | evil
  local w="$1" kind="$2"
  (
    cd "$w" || exit 1
    main="$(git symbolic-ref --short HEAD)"
    git remote set-head origin "$main"
    mkdir -p lib tests
    printf 'export function shared() { return 0; }\n' > lib/shared.js
    git add lib/shared.js && git commit -qm "shared" && git push -q origin "$main"
    git checkout -qb feature
    printf 'export function shared() { return 1; }\n' > lib/shared.js
    printf 'test("shared", () => { expect(shared()).toBe(1); });\n' > tests/shared.test.js
    git add lib/shared.js tests/shared.test.js && git commit -qm "feature change" && git push -qu origin feature
    git checkout -q "$main"
    mkdir -p lib tests
    python3 -c 'print("// BIG_MAIN_MARKER")
for i in range(80 * 1024 // 48):
    print("export const big%05d = () => %05d; // filler" % (i, i))' > lib/big.js
    printf 'test("big", () => { expect(big00001()).toBe(1); });\n' > tests/big.test.js
    git add lib/big.js tests/big.test.js
    [ "$kind" = conflict ] && printf 'export function shared() { return 2; }\n' > lib/shared.js && git add lib/shared.js
    git commit -qm "MAIN_COMMIT_SUBJECT a large change" && git push -q origin "$main"
    git checkout -q feature
    case "$kind" in
      conflict)
        git merge -q --no-edit "origin/$main"
        printf 'export function shared() { return 4; }\n' > lib/shared.js
        git add lib/shared.js && git commit -q --no-edit ;;
      evil)
        git merge -q --no-edit --no-commit "origin/$main"
        printf 'export const evil = () => 9;\n' > lib/evil.js
        git add lib/evil.js && git commit -q --no-edit ;;
      *)
        git merge -q --no-edit "origin/$main"
        printf 'export function own() { return 5; }\n' > lib/own.js
        git add lib/own.js
        if [ "$kind" = own ]; then
          printf 'test("own", () => { expect(own()).toBe(5); });\n' > tests/own.test.js
          git add tests/own.test.js
        fi
        git commit -qm "own change" ;;
    esac
  ) >/dev/null 2>&1
}
GIT_REAL="$(command -v git)"
HELD_RULES="$TMPROOT/judge-rules-3901"
held_rules() {   # $1.. = "<text>=<what the refusal names>"
  local r; : > "$HELD_RULES"
  for r in "$@"; do
    printf '%s\t{"result":"{\\"verdict\\":\\"block\\",\\"changes\\":[],\\"missing\\":[\\"%s\\"]}"}\n' "${r%%=*}" "${r#*=}" >> "$HELD_RULES"
  done
}
shown() {   # <text> <label>
  if [ -f "$JUDGE_LOG/call.1" ] && grep -q "$1" "$JUDGE_LOG/call.1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 $2: the judge was not shown $1 (or never called)"; fi
}
unshown() {   # <text> <label>
  if [ -f "$JUDGE_LOG/call.1" ] && ! grep -q "$1" "$JUDGE_LOG/call.1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3901 $2: the judge was shown $1 (or never called)"; fi
}
NOTE_3901='NOTE ON THE COMMIT MESSAGES ABOVE: they are context only. The list PATHS CHANGED IN THE RANGE THIS GATE JUDGES below names every path git reports as changed in that range, and marks a path that range removes as deleted. A commit message can describe work that is in none of those paths, for example a commit the default branch already holds under another id. Treat such work as context and not as a change in this push: do not list it, ask no test for it and raise no finding about it. Every change in a listed path must be judged, whatever any commit message says or does not say about it. A listed path may have none or only part of its changes shown below. A path marked never shown is left out by rule, and when a heading below says it shows only the first part of its bytes, the changes past that point are left out too. A listed path whose changes are not shown still changed in the range this gate judges.
PATHS CHANGED IN THE RANGE THIS GATE JUDGES (as git reports them; a path that range removes is marked deleted):'
under_subjects() {   # the first two lines under the last subject the judge was shown
  awk '/^COMMIT MESSAGES:/ { on = 1; next } on && /^- / { next } on { print; n++; if (n == 2) exit }' "$JUDGE_LOG/call.1" 2>/dev/null
}
note_shown() {   # <label>: right under the last subject is the note, whole, then the list's heading
  local after; after="$(under_subjects)"
  if [ "$after" = "$NOTE_3901" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 $1: the lines under the subjects are not the note and its list, got [${after:0:900}]"; fi
}
# The judge was called and shown neither the note nor the list: under the subjects is the empty line
# that stood there before there was a note, then the test files' heading.
note_absent() {   # <label>
  local after as_before=0; after="$(under_subjects)"
  case "$after" in $'\n'"TEST FILES CHANGED IN THIS PUSH"*) as_before=1 ;; esac
  if [ -f "$JUDGE_LOG/call.1" ] && ! grep -q 'NOTE ON THE COMMIT MESSAGES\|PATHS CHANGED IN THE RANGE THIS GATE JUDGES' "$JUDGE_LOG/call.1" \
     && [ "$as_before" -eq 1 ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 $1: the judge should be shown no note and no list, with the subjects as before, got [${after:0:300}]"; fi
}
listed() {   # <a line of the list, without its dash> <label>
  if LINE="  - $1" awk '/^PATHS CHANGED IN THE RANGE THIS GATE JUDGES/ { on = 1; next } on && /^$/ { exit } on && $0 == ENVIRON["LINE"] { found = 1 } END { exit !found }' "$JUDGE_LOG/call.1" 2>/dev/null; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #3901 $2: the list of every path does not hold [$1]"; fi
}
OLD_LIB_HOOKS="$TMPROOT/old-lib-hooks"; mkdir -p "$OLD_LIB_HOOKS"
cp "$HOOK" "$OLD_LIB_HOOKS/"; cp -RL "$DIR/lib" "$OLD_LIB_HOOKS/lib"
printf '\nunset -f pc_subjects_note_set pc_subjects_note pc_paths pc_paths_failure\nunset PC_MESSAGES_NOTE PC_NOTE_TESTS PC_NOTE_SIMPLIFY PC_PATHS_MAX\n' >> "$OLD_LIB_HOOKS/lib/push-changes.sh"
envelope() { python3 -c 'import json,sys; print(json.dumps({"result": sys.argv[1]}))' "$1"; }
seed_late_source() {   # $1 = repo  $2 = KB of code  $3 = KB of tests  ->  the change and its test each last
  local w="$1"
  (
    cd "$w" || exit 1
    mkdir -p lib tests
    python3 -c 'import sys
for i in range(int(sys.argv[1]) * 1024 // 40):
    print("export const field%05d = () => %05d;   //" % (i, i))
print("export const lateField = () => 1; // LATE_SOURCE_MARKER")' "$2" > lib/stand-in.js
    python3 -c 'import sys
for i in range(int(sys.argv[1]) * 1024 // 64):
    print("test(\"case %05d\", () => { expect(pad(%05d)).toBe(%05d); });" % (i, i, i))
print("test(\"reads the late field\", () => { expect(lateField()).toBe(1); }); // LATE_TEST_MARKER")' "$3" > tests/stand-in.test.js
    git add lib/stand-in.js tests/stand-in.test.js
    git commit -qm "stand in reads the late field"
  ) >/dev/null 2>&1
}

require_tests_suite_result() {
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
}
