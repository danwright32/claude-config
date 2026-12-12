#!/usr/bin/env bash
#
# simplify-before-push.sh
# Claude Code PreToolUse(Bash) hook.
#
# Goal: nothing reaches GitHub un-simplified. Code is written to pass its tests, then this gate gives
# the source changes in a push one more read, through a model, and BLOCKS the push when it carries a
# material, high-confidence simplification: dead or unreachable code, an unused import / variable /
# parameter, commented-out code or a stray debug print left in, or needless complexity that has an
# obviously simpler equivalent. When it blocks, the fix is to simplify, re-run the tests (the push
# only ships committed code, so the simplified code must be re-tested), recommit, and push again.
#
# NOT this gate's job, deliberately:
#   - Duplication. check-duplication.sh already blocks newly added copies, deterministically and with
#     measured thresholds. Two gates on one fault would both cry wolf on the same copy and wear the
#     override habit in (L36, L613), so the rubric below tells the judge to leave duplication alone.
#   - Style, formatting, naming, or anything subjective enough that a competent reviewer would shrug.
#     The judge is told to pass when in doubt; a gate that blocks on taste rots into theatre (L36).
#
# Pipeline (cheap to expensive), mirroring require-tests-before-push.sh:
#   1. Not a `git push`, or SKIP_SIMPLIFY_CHECK=1 override ..... allow (silent)
#   2. No SOURCE files changed (docs/config/tests only) ....... allow (silent, judge never called)
#   3. Source changed -> model judges the diff ................ allow / BLOCK
#
# Override: SKIP_SIMPLIFY_CHECK=1 git push ...  (explain to the user first, never silently: what the
# judge flagged and why shipping it as-is is the right call. One push only.)
#
# Fails OPEN, never quietly: any parse / git / judge error allows the push AND says why via
# fail_open(), because blocking on infrastructure trouble is worse than allowing, but a push that was
# never judged must not look identical to one the gate approved (L98, L42).
# One exception refuses: a lib/push-scope.sh that is missing, or in place and leaving a function
# this gate calls undefined, empty or cut short, where the gate cannot tell a push from any other
# command. A command naming a push is refused then, naming the file, with no override (#4117). Any
# other library missing is still let through saying so.
#
# Every push it reaches is recorded, override included (claude-config#1075), so whether the cheap
# judge cries wolf is read from what it did rather than guessed: lib/push-gate-report.py.

JUDGE_MODEL="haiku"    # the simplification judgment is coarse (block only on blatant issues), so the
                       # cheap model carries it. Bump to sonnet here if it starts crying wolf: the
                       # record is what says whether it has (claude-config#1075).
JUDGE_TIMEOUT=90       # seconds for the model call
DIFF_BUDGET=60000      # max bytes of source diff sent to the model
# The gate's own finish line, inside the 120 seconds its registration in settings.hooks.json sets,
# as in require-tests-before-push.sh (settings, not measured). The work before the review grows with
# the files a push carries, so a review given its full JUDGE_TIMEOUT late ran past 120, and Claude
# Code stopped the hook and refused the push with no reason and no record (claude-config#4969). So
# the deadline is checked for every file read, the review is started only with JUDGE_MIN_SECONDS
# left and given no more than what is left, and where the time runs out the push is refused in
# words, recorded as cantjudge. A review given its full JUDGE_TIMEOUT that times out still fails
# open, as before. SIMPLIFY_CLOCK_FILE, set by the suite, holds seconds added to the clock.
SIMPLIFY_DEADLINE=110
JUDGE_MIN_SECONDS=20

# Allow the push, but surface WHY the gate did not run: exit 0 with the notice as a JSON
# systemMessage, which the person is shown (lib/hook-notice.sh, #1912). Not stderr alone, which
# Claude Code discards on exit 0, and no longer exit 1 (the require-tests-before-push.sh precedent,
# #735), which "onFailure": "block" would turn into a refusal saying the push was allowed.
# Recorded first once the command is known to be a push, so a gate that could not decide is counted.
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
fail_open() {   # $1 = why  $2 = judged, when a judge was called
  if [ "${PC_PUSH:-0}" = 1 ]; then pc_record failopen "$1" "${2:-}" || :; fi
  hook_allow_notice "SIMPLIFY GATE DID NOT RUN ($1). Push allowed unjudged."
}

# A silent allow, recorded. A record that could not be written is said in one line (a systemMessage,
# the push still runs), never swallowed and never turned into a refusal.
#
# A pass by a judge that read the commit subjects with no note (PC_NOTE_OFF, set where the judge's
# input is built) speaks when the missing note is a fault. A list too long to show is a property of
# the push, and is on the record's line only (pc_record).
allow() {   # $1 = outcome  $2 = detail  $3 = judged
  if pc_record "$1" "${2:-}" "${3:-}"; then
    [ "$1" = pass ] && [ -n "${PC_NOTE_OFF:-}" ] && [ "${PC_NOTE_FAULT:-0}" -eq 1 ] \
      && hook_allow_notice "SIMPLIFY GATE judged this push with no note on how to read its commit subjects ($PC_NOTE_OFF). The judge passed it, so the push is allowed."
    exit 0
  fi
  hook_allow_notice "SIMPLIFY GATE allowed this push ($1), but its record could not be written to $(pc_ledger_path)."
}

# The gate's clock, left in GATE_NOW: the seconds the hook has run, plus the whole number above zero
# SIMPLIFY_CLOCK_FILE holds when the suite names one. With no clock file it starts no subshell.
gate_now() {
  local skew=0 v=""
  if [ -n "${SIMPLIFY_CLOCK_FILE:-}" ] && [ -r "$SIMPLIFY_CLOCK_FILE" ]; then
    IFS= read -r v < "$SIMPLIFY_CLOCK_FILE" || :
    v="$(whole_above_zero "$v" 2>/dev/null)" && skew=$v
  fi
  GATE_NOW=$(( SECONDS + skew ))
}
gate_over() {
  gate_now
  [ "$GATE_NOW" -ge "$SIMPLIFY_DEADLINE" ]
}
# Refuses the push for time, recorded as cantjudge, the message saying where the time ran out.
time_cut() {   # $1 = what the gate was doing, completing "ran out of time while"  $2 = judged, when a review was started
  {
    echo "PUSH BLOCKED: the simplification review ran out of time while $1."
    echo ""
    echo "${GATE_NOW:-$SECONDS} seconds had gone and the hook must finish inside 120, so this push was not"
    echo "reviewed. This is not a finding about the push: how long the review takes depends on how"
    echo "many files the push carries and how busy the Mac is. Send the same push again, when fewer"
    echo "test suites are running if you can."
    echo ""
    echo "OVERRIDE: to push without this review, re-run with:"
    echo "    SKIP_SIMPLIFY_CHECK=1 <your original git push command>"
    echo "BEFORE overriding you MUST explain to the user, in plain non-technical language, that the"
    echo "review ran out of time and why shipping unreviewed is the right call, so they can judge."
    echo "Never override silently."
    pc_record cantjudge "ran out of time while $1, at ${GATE_NOW:-$SECONDS} seconds" "${2:-}" \
      || echo "(This refusal could not be written to the gate's record, $(pc_ledger_path).)"
  } >&2
  exit 2
}

# What the push carries, the judge call and the record, shared with the test gate (#1076). Loaded
# first because it holds PC_PS_NEEDS, the functions of lib/push-scope.sh this gate reaches, which
# the load of that library asks for. Asked with no names, declare -F answers yes, so a copy of this
# library that holds no such list is said and let through, as with the file missing.
# shellcheck source=lib/push-changes.sh
. "$HOOK_DIR/lib/push-changes.sh" 2>/dev/null || fail_open "shared push-changes library missing"
PC_GATE=simplify
[ -n "${PC_PS_NEEDS+set}" ] || fail_open "shared push-changes library is older than this gate, or cut short, and holds no list of the push-scope functions to ask for"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F "${PC_PS_NEEDS[@]}" >/dev/null; } || {
  # Unlike the other libraries this gate loads, this one is not let through when it is gone.
  # Missing, or in place and leaving a function this gate calls undefined, it is not a push with
  # nothing to check (claude-config#4117): the gate can then not tell a push from any other
  # command, so a command naming one is refused, naming the file, and any other passes. No override
  # is read: the raw text cannot say where in the command one stands, and an override is recorded,
  # which takes this library.
  payload="$(cat)"
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  if [ ! -e "$HOOK_DIR/lib/push-scope.sh" ]; then
    echo "BLOCKED: simplify-before-push.sh has no $HOOK_DIR/lib/push-scope.sh beside it. The file is missing, and this gate reads whether a command pushes and what the push carries with it, so this command could not be judged for simplification. A library that is not there is not a push with nothing to check. Put the file back by copying payload/hooks/lib/push-scope.sh to that path from the clone claude-sync runs from (~/claude-config-sync), in a terminal of your own: from Claude, a command naming this file is refused as this one was." >&2
    exit 2
  fi
  lacks=""
  for needed in "${PC_PS_NEEDS[@]}"; do declare -F "$needed" >/dev/null || lacks="$lacks $needed"; done
  # With every name defined the load itself ended in an error, which a cut below them all does.
  if [ -n "$lacks" ]; then why="loading that file did not define$lacks, which this gate calls to read whether this command pushes and what the push carries"
  else why="loading that file ended in an error, so what it defines cannot be relied on to read whether this command pushes and what the push carries"; fi
  echo "BLOCKED: simplify-before-push.sh has $HOOK_DIR/lib/push-scope.sh beside it, and $why. The file is empty, cut short or not the one this gate reads with, so this command could not be judged for simplification. A library this gate cannot rely on is not a push with nothing to check. Put the file back by copying payload/hooks/lib/push-scope.sh over it from the clone claude-sync runs from (~/claude-config-sync), in a terminal of your own: from Claude, a command naming this file is refused as this one was. A claude-sync pull can leave the file as it is, since it takes a file changed on this Mac for an edit made here." >&2
  exit 2
}
# shellcheck source=lib/source-class.sh
. "$HOOK_DIR/lib/source-class.sh" 2>/dev/null || fail_open "shared source-class library missing"
# The one reader of a number above zero (claude-config#1948), for the suite's clock file only.
# shellcheck source=lib/whole-number.sh
. "$HOOK_DIR/lib/whole-number.sh" 2>/dev/null || true

# ---------------------------------------------------------------------------
# 1. Parse the hook payload (JSON on stdin) -> command + cwd.
# ---------------------------------------------------------------------------
payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 120
parsed="$(ps_parse_payload "$payload" segmented)" || fail_open "hook payload did not parse"
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || fail_open "hook payload carried no command"
PC_CALL_ID="$(pc_call_id "$payload")"

# ---------------------------------------------------------------------------
# 2. Act only on a `git push`, in the repository it runs in; honor the override.
# ---------------------------------------------------------------------------
ps_is_git_push "$cmd" || exit 0
# Only a push is recorded: a payload that did not parse, or any other command, is not one.
PC_PUSH=1
# Exit 2 here is ps_repo_dir refusing: the command pushes from more than one repository, or names a
# directory it could not resolve. Standing down on it says nothing to the session (stderr is shown
# only on a nonzero exit), and that is deliberate: push-scope-notice.sh refuses the same push, once,
# for every gate, with the reason and the remedy, so a second message here would only repeat it.
# test-push-scope-notice.sh drives this gate beside that hook and fails if the two stop agreeing
# (claude-config#1122).
repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0

# ---------------------------------------------------------------------------
# 3. The files the push carries, from the shared contract (lib/push-changes.sh). Nothing, with an
#    upstream, means the push adds nothing: stay quiet. Without one the gate may be blind (#736).
# ---------------------------------------------------------------------------
pc_resolve "$cmd"
resolved=$?
# An override is recorded with the tree it lets through, read after the resolve because a command
# that commits first delivers a tree no commit holds yet, so it can be matched to a block of it.
ps_has_override "$cmd" SKIP_SIMPLIFY_CHECK && allow override
case $resolved in
  1) allow empty ;;
  2) fail_open "no upstream branch: cannot tell what this push adds" ;;
  # A listing git failed is not an empty push (#2349): the files read are only part of it, if any.
  3) fail_open "could not list the files this push carries: git failed reading $PC_LIST_FAILED" ;;
esac

# ---------------------------------------------------------------------------
# 4. The SOURCE files in the push: is_source and NOT is_test (lib/source-class.sh, shared with the
#    test gate). Tests, generated code, config and docs are not judged for simplification here.
# ---------------------------------------------------------------------------
SRC_PATHSPEC=()
while IFS= read -r f; do
  [ -z "$f" ] && continue
  gate_over && time_cut "reading the files this push carries"
  is_test "$f" && continue
  is_source "$f" && SRC_PATHSPEC+=("$f")
done <<EOF
$PC_FILES
EOF

# No source touched -> nothing to judge. Silent: a correct verdict, not a fail-open.
[ "${#SRC_PATHSPEC[@]}" -gt 0 ] || allow nosource

# ---------------------------------------------------------------------------
# 5. Build the source diff and ask the model whether it carries a material simplification.
# ---------------------------------------------------------------------------
# A diff git failed is not an empty one (#2349 review): it was read as nothing to judge and allowed
# silently, exactly like a push with no change to see.
diff_all="$(pc_diff "${SRC_PATHSPEC[@]}")" \
  || { rc=$?; fail_open "could not read the diff of the source files this push carries: git failed reading $(pc_diff_failure "$rc")"; }
diff_len=${#diff_all}
diff="$(printf '%s' "$diff_all" | head -c "$DIFF_BUDGET")"
if [ "$diff_len" -gt "$DIFF_BUDGET" ]; then
  trunc_note="(The source diff is $diff_len bytes; only the first $DIFF_BUDGET are shown. Judge only what you can see, and pass if you cannot see enough to be sure.)"
else
  trunc_note=""
fi
# Nothing judgeable after excludes (e.g. the only source change was a deleted file): allow, silent.
[ -n "$(printf '%s' "$diff" | tr -d '[:space:]')" ] || allow empty

msgs="$(pc_messages)"

RUBRIC="$(cat <<'EOF'
You are a strict, conservative simplification gate for a git push. You are given the commit messages
and the diff of the SOURCE files being pushed. Your job is to catch code that should plainly be made
simpler before it ships, and NOTHING else.

Flag a change only when you are highly confident a competent reviewer would agree it should be
simplified before merging. The categories, all judged on the ADDED or CHANGED code in this diff:
  - dead-code: unreachable code, or a function / branch that nothing can call or reach.
  - unused: an imported name, variable, or parameter that is introduced and never used. The diff
    shows only the changed hunks of each file, never the whole file, so a name can be used on
    lines the diff does not show; a use you saw removed is not proof that no use is left. For
    every unused finding give "file" (the path as the diff names it) and "symbol" (the bare name).
  - commented-out: blocks of real code left commented out.
  - debug-left: stray debugging output left in (console.log, print, dbg!, fmt.Println for tracing).
  - needless-complexity: logic with an OBVIOUSLY simpler equivalent of the same behavior, e.g. a
    redundant wrapper that only forwards, a conditional that reduces to a boolean, hand-rolling
    something the language or an already-imported library does in one call.

Do NOT flag, ever:
  - Duplication or copied code. A separate gate owns that; stay off its turf.
  - Style, formatting, naming, comments, or ordering.
  - Anything needing domain knowledge, or any judgement you are not highly confident about.
  - A simplification that would change behavior, lose a case, or is merely your preference.
When in doubt, PASS. It is far worse to block correct work than to let a small imperfection through.

Output STRICT JSON on a single line, no prose and no code fence:
{"verdict":"pass"|"block","findings":[{"summary":"<what, and which file>","kind":"dead-code|unused|commented-out|debug-left|needless-complexity","file":"<path, for unused>","symbol":"<name, for unused>"}]}
Set verdict to "block" only if findings is non-empty. Keep summaries short and specific.
EOF
)"

# The note on how to read the subjects sits right under them, with the list of every path it rests
# on (lib/push-changes.sh, #3901). Where the list could not be built whole and true (pc_paths says
# when), or the library beside this gate is older than the gate and has no note, the judge is shown
# neither, and PC_NOTE_OFF says why: the record and a block carry it, and a pass says it too when it
# is a fault (PC_NOTE_FAULT).
PC_NOTE_BLOCK=""; PC_NOTE_FAULT=1
PC_NOTE_OFF="lib/push-changes.sh beside this gate is older than the gate and holds no note"
if declare -F pc_subjects_note_set >/dev/null 2>&1; then pc_subjects_note_set; fi
judge_input="$(printf 'COMMIT MESSAGES:\n%s\n%s\n%s\nSOURCE DIFF:\n%s\n' "$msgs" "$PC_NOTE_BLOCK" "$trunc_note" "$diff")"

# One isolated model call, shared with the test gate (lib/push-changes.sh). It names a judge that was
# missing, timed out, returned nothing, an error envelope or no JSON object, and this gate fails open
# on each, saying which.
gate_now
judge_left=$(( SIMPLIFY_DEADLINE - GATE_NOW ))
[ "$judge_left" -ge "$JUDGE_MIN_SECONDS" ] || time_cut "reading this push, before the review could start"
judge_t=$JUDGE_TIMEOUT; [ "$judge_left" -lt "$judge_t" ] && judge_t=$judge_left
if ! pc_judge "$JUDGE_MODEL" "$judge_t" "$RUBRIC" "$judge_input"; then
  if [ "$judge_t" -lt "$JUDGE_TIMEOUT" ]; then
    case "$PC_JUDGE_ERR" in
      "judge timed out"*) gate_now; time_cut "the review was running, given only the $judge_t seconds left before the gate's deadline" judged ;;
    esac
  fi
  fail_open "$PC_JUDGE_ERR" judged
fi

# AN UNUSED FINDING IS CHECKED AGAINST THE WHOLE FILE (claude-config#1722). The judge sees the diff's
# hunks, never the whole file, so it cannot see a use on an unchanged line far from them. On
# 2026-10-25 it blocked a bidspoke push calling GOOGLE_PRODUCTS "newly imported but no longer used"
# because the diff replaced one use, while line 91, unchanged and unshown, still used it; removing the
# import as told would have broken the build, and the push went out on the override. So an unused
# finding that names its file and symbol is WITHDRAWN when the file as pushed names that symbol, as a
# whole word, on more than one line: the one that introduces it, and a use. The file is read as the
# push delivers it (the commit, or the working tree when the command commits first), and only a file
# the push carries. A finding naming no symbol, a file the push does not carry, or any other kind is
# kept exactly as the judge gave it. A withdrawn finding is said beside a block and recorded beside a
# pass, so how often it happens is read from the record rather than guessed.
verdict="$(printf '%s' "$PC_JUDGE_OBJ" | SIMPLIFY_FILES="$(printf '%s\n' "${SRC_PATHSPEC[@]}")" SIMPLIFY_CHAIN="${PC_COMMIT_IN_CHAIN:-0}" python3 -c '
import sys, json, os, re, subprocess
sys.stdout.reconfigure(errors="replace")

files = set(os.environ.get("SIMPLIFY_FILES", "").split("\n")) - {""}
chain = os.environ.get("SIMPLIFY_CHAIN") == "1"

def pushed(path):
    try:
        if chain:
            top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, errors="replace").stdout.strip()
            with open(os.path.join(top, path), encoding="utf-8", errors="replace") as fh:
                return fh.read()
        r = subprocess.run(["git", "show", "HEAD:" + path], capture_output=True, text=True, errors="replace")
        return r.stdout if r.returncode == 0 else None
    except Exception:
        return None

def used_elsewhere(f):
    if not isinstance(f, dict) or f.get("kind") != "unused":
        return False
    sym, path = f.get("symbol"), f.get("file")
    if not isinstance(sym, str) or not isinstance(path, str) or path not in files:
        return False
    if not re.fullmatch(r"[A-Za-z_$][A-Za-z0-9_$]*", sym):
        return False
    text = pushed(path)
    if text is None:
        return False
    word = re.compile(r"(?<![A-Za-z0-9_$])" + re.escape(sym) + r"(?![A-Za-z0-9_$])")
    return sum(1 for line in text.splitlines() if word.search(line)) >= 2

def said(f):
    s = f.get("summary") if isinstance(f, dict) else str(f)
    k = f.get("kind") if isinstance(f, dict) else ""
    return (("[" + str(k) + "] ") if k else "") + str(s)

try:
    obj = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    findings = obj.get("findings") or []
    if obj.get("verdict") != "block" or not findings:
        print("PASS")
        sys.exit(0)
    kept = [f for f in findings if not used_elsewhere(f)]
    print("BLOCK" if kept else "PASS")
    for f in kept:
        print("  - " + said(f))
    for f in findings:
        if f not in kept:
            print("W\t" + said(f))
except Exception:
    print("ERR_VERDICT")
' 2>/dev/null)"
withdrawn="$(printf '%s\n' "$verdict" | sed -n $'s/^W\t//p')"

case "$verdict" in
  BLOCK*)
    {
      echo "PUSH BLOCKED: this push carries source code that should be simplified before it ships."
      echo ""
      echo "What the simplification reviewer flagged:"
      printf '%s\n' "$verdict" | sed -n '/^  - /p'
      echo ""
      if [ -n "$withdrawn" ]; then
        echo "Withdrawn, because the file as pushed still names the symbol on another line, which the"
        echo "reviewer, shown only the diff, could not see (claude-config#1722):"
        printf '%s\n' "$withdrawn" | sed 's/^/  - /'
        echo ""
      fi
      echo "Simplify these, re-run the tests (the push ships committed code, so the simplified code"
      echo "must pass its tests), recommit, and push again."
      echo ""
      echo "OVERRIDE: if the reviewer is wrong, or the change is right as written, re-run with:"
      echo "    SKIP_SIMPLIFY_CHECK=1 <your original git push command>"
      echo "BEFORE overriding you MUST explain to the user, in plain non-technical language, WHAT"
      echo "was flagged and WHY shipping it as-is is the right call, so they can judge. Never"
      echo "override silently."
      if [ -n "${PC_NOTE_OFF:-}" ]; then
        echo ""
        echo "Note: the judge was shown this push's commit subjects with no note on how to read them"
        echo "and no list of the paths changed in the range this gate judges, because $PC_NOTE_OFF."
      fi
      pc_record block "$(printf '%s\n' "$verdict" | sed -n 's/^  - //p' | paste -sd '|' -)${withdrawn:+ | withdrawn: $(printf '%s\n' "$withdrawn" | paste -sd '|' -)}" judged \
        || echo "(This block could not be written to the gate's record, $(pc_ledger_path).)"
    } >&2
    exit 2
    ;;
  PASS*)
    allow pass "${withdrawn:+withdrawn: $(printf '%s\n' "$withdrawn" | paste -sd '|' -)}" judged
    ;;
  ERR_VERDICT|"")
    # The judge answered a JSON object this gate could not read, or this parser itself threw.
    fail_open "judge verdict was not readable JSON" judged
    ;;
  *)
    fail_open "judge returned an unrecognized verdict" judged
    ;;
esac
