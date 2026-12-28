#!/usr/bin/env bash
# Tests for check-bundle-budget.sh and its measurer lib/bundle-budget.py (claude-config#432).
#
# Drives the REAL hook with a payload on stdin against fixture repositories built here, each with a
# fake build tree of chunks whose sizes are known. Chunk bytes come from os.urandom so gzip cannot
# shrink them and a planted chunk weighs what it says. The record is pointed at this run's own
# scratch directory through BUNDLE_BUDGET_STATE_DIR, so nothing is ever written under the real home.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-bundle-budget.sh"
MEASURER="$DIR/lib/bundle-budget.py"

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.bundlebudget.XXXXXXXX")" || WORKDIR=""
case "${WORKDIR%/}" in
  ''|/|"${HOME%/}") echo "$(basename "${BASH_SOURCE[0]}"): refusing to run: throwaway directory came back as '$WORKDIR'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORKDIR"' EXIT

[ -f "$MEASURER" ] || { echo "FAIL: measurer missing at $MEASURER"; exit 1; }

pass=0
fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }

# --- fixtures -----------------------------------------------------------------------------------

# A repository with an origin remote and one commit, at $1.
mk_repo(){
  local root="$1"
  mkdir -p "$root"
  git init -q --bare "$root/origin.git"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    echo baseline > README.md
    git -c user.name=t -c user.email=t@t add README.md
    git -c user.name=t -c user.email=t@t commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin main
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}

# Write a chunk of $3 incompressible bytes at $1/$2, with its mtime set $4 ahead of (or, when
# negative, behind) HEAD's commit time, in whole seconds, so freshness never depends on how fast this suite runs.
chunk(){  # repo relpath bytes offset
  local repo="$1" rel="$2" bytes="$3" offset="$4" head_time
  head_time="$(git -C "$repo" log -1 --format=%ct)"
  mkdir -p "$repo/$(dirname "$rel")"
  BB_PATH="$repo/$rel" BB_BYTES="$bytes" BB_T="$((head_time + offset))" python3 -c '
import os
p = os.environ["BB_PATH"]
with open(p, "wb") as fh:
    fh.write(os.urandom(int(os.environ["BB_BYTES"])))
t = int(os.environ["BB_T"])
os.utime(p, (t, t))
'
}

STATE="$WORKDIR/state"
OUT=""; ERR=""; RC=0
run_hook(){  # cwd command
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  OUT="$(printf '%s' "$p" | BUNDLE_BUDGET_STATE_DIR="$STATE" bash "$HOOK" 2>"$WORKDIR/err")"; RC=$?
  ERR="$(cat "$WORKDIR/err")"
}
want_rc(){ if [ "$RC" = "$1" ]; then ok; else bad "$2: expected exit $1, got $RC (stdout: $OUT) (stderr: $ERR)"; fi
  # Whatever an allowed push says goes out as one JSON systemMessage. The hooks documentation says a
  # PreToolUse hook's plain stdout on exit 0 goes to the debug log, never the transcript, so every
  # line this guard printed plain, the skips and the verdicts alike, was read by nobody (#1906).
  if [ "$1" = 0 ] && [ -n "$OUT" ]; then
    local why; why="$(hook_notice_verdict "$OUT" '.')"
    if [ -z "$why" ]; then ok; else bad "#1906 $2: what it said is not one systemMessage: $why"; fi
  fi
}
. "$DIR/lib/hook-notice.sh"
says(){ case "$OUT$ERR" in *"$1"*) return 0 ;; *) return 1 ;; esac; }
want_says(){ if says "$1"; then ok; else bad "$2: did not say [$1]; stdout: $OUT; stderr: $ERR"; fi }
want_silent_on(){ if says "$1"; then bad "$2: wrongly said [$1]"; else ok; fi }

# The one record a repository has, read the way the measurer writes it.
record_total(){  # repo -> the total: line's number, or empty
  local remote f
  remote="$(git -C "$1" remote get-url origin)"
  f="$STATE/$(BB_R="$remote" python3 -c 'import hashlib,os; print(hashlib.sha256(os.environ["BB_R"].encode()).hexdigest())').txt"
  [ -f "$f" ] && sed -n 's/^total: *//p' "$f"
}
records(){ find "$STATE" -name '*.txt' 2>/dev/null | wc -l | tr -d ' '; }

# --- no build output: one skip line, nothing recorded -------------------------------------------
W="$(mk_repo "$WORKDIR/none")"
run_hook "$W" "git push"
want_rc 0 "no build output lets the push through"
want_says "no client build output" "no build output says what it could not measure"
want_says "Run the build before pushing" "and says the build has to have run"
[ "$(records)" = "0" ] && ok || bad "no build output must record nothing"
# And it says how many repositories this guard has EVER weighed, because a guard that has never
# once reached a verdict is measuring nothing while reading as installed (claude-config#526, L557).
# For three days after it shipped the state directory did not exist on this Mac at all, and every
# push printed a skip line that nobody reads twice.
want_says "never weighed any repository" "a skip line says the guard has never weighed anything"

# --- an unrecognised shape is refused by name, not guessed at -----------------------------------
W="$(mk_repo "$WORKDIR/cra")"
chunk "$W" "build/static/js/main.js" 40000 60
run_hook "$W" "git push"
want_rc 0 "an unknown build shape lets the push through"
want_says "build/ (Create React App" "the unknown shape is named"
want_says "not a build shape this guard reads" "and refused rather than measured"
want_silent_on "first measurement" "an unknown shape is never recorded as a budget"

W="$(mk_repo "$WORKDIR/dist-bare")"
chunk "$W" "dist/index.js" 40000 60
run_hook "$W" "git push"
want_rc 0 "a dist/ that is not a Vite build lets the push through"
want_says "dist/ with no assets/*.js" "a bare dist/ is named as not the Vite shape"

# --- first measurement records and passes, saying so --------------------------------------------
W="$(mk_repo "$WORKDIR/next")"
chunk "$W" ".next/static/chunks/main-abc.js" 120000 60
chunk "$W" ".next/static/chunks/app/page-def.js" 60000 60
chunk "$W" ".next/static/chunks/styles.css" 50000 60     # not a chunk this measures
run_hook "$W" "git push"
want_rc 0 "the first measurement passes"
want_says "first measurement" "the first measurement says it is one"
want_says ".next/static/chunks" "and names the shape it read"
want_says "2 chunks" "and counts only the js chunks, not the css beside them"
first="$(record_total "$W")"
[ -n "$first" ] && ok || bad "the first measurement must write a total: line"
# Incompressible bytes gzip to a little MORE than raw, so the total sits just above 180,000.
if [ -n "$first" ] && [ "$first" -ge 180000 ] && [ "$first" -le 181000 ]; then ok; else bad "recorded total should be about 180,000 for two incompressible chunks, got '$first'"; fi

# --- growth inside the margin passes and MOVES the record to it (claude-config#586) -------------
# It used to leave the record where it was, so every change inside the margin left the next push
# holding the bill: in Slate the record sat 11 KB behind main and a branch that changed no client
# code read +2.7% against it. That decision is reversed, so the check asserting it is inverted.
chunk "$W" ".next/static/chunks/small-ghi.js" 3000 60     # +1.7%, under 10 KB
run_hook "$W" "git push"
want_rc 0 "growth inside the margin passes"
want_says "inside the margin" "and says the growth was inside the margin"
moved="$(record_total "$W")"
if [ -n "$moved" ] && [ "$moved" -gt "$first" ]; then ok; else bad "growth inside the margin must move the record to the new total (was $first, now '$moved')"; fi
want_says "record moves to" "and says the record moved"
# The next push with no client change reads as unchanged, not as the growth an earlier push made.
run_hook "$W" "git push"
want_says "unchanged" "a push after growth inside the margin reads as unchanged, not as that growth again"

# --- the POSITIVE CONTROL: a planted dependency past both margins fails and names the culprits --
chunk "$W" ".next/static/chunks/luxon-jkl.js" 24000 60    # about Luxon's gzipped weight
run_hook "$W" "git push"
want_rc 2 "growth past both margins blocks the push"
want_says "PUSH BLOCKED" "the refusal is a refusal"
want_says "luxon-jkl.js" "the refusal names the planted chunk"
want_says "main-abc.js" "and the largest existing chunk"
want_says "five largest" "as the five largest"
want_says "ACCEPT_BUNDLE_GROWTH=1" "and offers the acceptance hatch"
want_says "explain to the user" "and tells the reader to explain before overriding"
want_says "$(printf '%s' "$moved" | sed 's/\([0-9]\)\([0-9]\{3\}\)$/\1,\2/')" "and names the recorded total it grew from"
[ "$(record_total "$W")" = "$moved" ] && ok || bad "a refused push must not move the record"

# Both margins must be exceeded, not one: a large bundle growing by a lot of bytes but a small
# share passes, and a tiny bundle growing by a large share but few bytes passes.
W2="$(mk_repo "$WORKDIR/big")"
chunk "$W2" ".next/static/chunks/big.js" 900000 60
run_hook "$W2" "git push"
chunk "$W2" ".next/static/chunks/added.js" 15000 60       # 15 KB but +1.7%
run_hook "$W2" "git push"
want_rc 0 "over the absolute margin but under the percentage passes"
W3="$(mk_repo "$WORKDIR/tiny")"
chunk "$W3" ".next/static/chunks/tiny.js" 20000 60
run_hook "$W3" "git push"
chunk "$W3" ".next/static/chunks/added.js" 5000 60        # +25% but 5 KB
run_hook "$W3" "git push"
want_rc 0 "over the percentage but under the absolute margin passes"

# --- the acceptance hatch records the new total and says so ------------------------------------
run_hook "$W" "ACCEPT_BUNDLE_GROWTH=1 git push"
want_rc 0 "accepted growth passes"
want_says "accepted growth" "and says it was accepted"
accepted="$(record_total "$W")"
if [ -n "$accepted" ] && [ "$accepted" -gt "$moved" ]; then ok; else bad "acceptance must raise the record (was $moved, now '$accepted')"; fi
run_hook "$W" "git push"
want_rc 0 "the same bundle passes against the accepted record"
want_says "unchanged" "and reads as unchanged"

# --- the skip hatch judges nothing and records nothing ------------------------------------------
chunk "$W" ".next/static/chunks/more-mno.js" 30000 60
run_hook "$W" "SKIP_BUNDLE_BUDGET_CHECK=1 git push"
want_rc 0 "the skip hatch lets the push through"
[ -z "$OUT$ERR" ] && ok || bad "the skip hatch says nothing: $OUT $ERR"
[ "$(record_total "$W")" = "$accepted" ] && ok || bad "the skip hatch must not move the record"
run_hook "$W" "git push"
want_rc 2 "the growth the skip let past is still there for the next push"

# --- a shrink lowers the record -----------------------------------------------------------------
rm "$W/.next/static/chunks/more-mno.js" "$W/.next/static/chunks/luxon-jkl.js"
run_hook "$W" "git push"
want_rc 0 "a smaller bundle passes"
want_says "shrank" "and says it shrank"
lowered="$(record_total "$W")"
if [ -n "$lowered" ] && [ "$lowered" -lt "$accepted" ]; then ok; else bad "a shrink must lower the record (was $accepted, now '$lowered')"; fi

# --- the lifetime count, once there is something to count (claude-config#526) --------------------
# A repository with no build, checked while another repository already has a record: the skip line
# has to say one has been weighed, not none, or the count would say the same thing for ever and a
# reader could not tell a guard that works from one that never has.
W="$(mk_repo "$WORKDIR/counted-a")"
chunk "$W" .next/static/chunks/a.js 40000 60
run_hook "$W" "git push"
want_rc 0 "a repository with a fresh build records"
_bb_n="$(records)"
[ "${_bb_n:-0}" -ge 1 ] && ok || bad "the state directory should hold records by now, it holds $_bb_n"
W="$(mk_repo "$WORKDIR/counted-b")"
run_hook "$W" "git push"
want_says "weighed $_bb_n repositor" "a skip line counts the repositories weighed so far"
want_silent_on "never weighed any" "and does not still say none have been weighed"
W="$(mk_repo "$WORKDIR/counted-c")"
chunk "$W" .next/static/chunks/c.js 40000 60
run_hook "$W" "git push"
want_silent_on "This guard has weighed" "a line that DID weigh the bundle does not repeat the lifetime count"

# --- a stale build is reported and not judged ---------------------------------------------------
W="$(mk_repo "$WORKDIR/stale")"
chunk "$W" ".next/static/chunks/main.js" 100000 60
run_hook "$W" "git push"                                   # records 100 KB
chunk "$W" ".next/static/chunks/main.js" 300000 -60        # tripled, but older than HEAD
run_hook "$W" "git push"
want_rc 0 "a stale build does not block"
want_says "is stale" "a stale build is called stale"
want_says "nothing was judged" "and says nothing was judged"
want_silent_on "PUSH BLOCKED" "a stale build is never judged as growth"
if [ "$(record_total "$W")" -lt 110000 ]; then ok; else bad "a stale build must not move the record"; fi
# The control for the stale case: the SAME tripled chunk, fresh, is caught.
chunk "$W" ".next/static/chunks/main.js" 300000 60
run_hook "$W" "git push"
want_rc 2 "the same growth on a fresh build is caught"

# --- the OpenNext copy is the Next shape, and two copies are never summed -------------------------
W="$(mk_repo "$WORKDIR/opennext")"
chunk "$W" ".open-next/assets/_next/static/chunks/main.js" 100000 60
run_hook "$W" "git push"
want_rc 0 "the OpenNext output is read"
want_says ".open-next/assets/_next/static/chunks" "and named as the source"
on_total="$(record_total "$W")"
W="$(mk_repo "$WORKDIR/both")"
chunk "$W" ".next/static/chunks/main.js" 100000 60
chunk "$W" ".open-next/assets/_next/static/chunks/main.js" 100000 120
run_hook "$W" "git push"
both_total="$(record_total "$W")"
[ "$both_total" = "$on_total" ] && ok || bad "two copies of one bundle must weigh as one (one copy $on_total, both present $both_total)"
want_says ".open-next/" "the newer of the two copies is the one read"

# --- Vite -------------------------------------------------------------------------------------------
W="$(mk_repo "$WORKDIR/vite")"
chunk "$W" "dist/assets/index-a1b2.js" 80000 60
chunk "$W" "dist/assets/index-a1b2.css" 9000 60
run_hook "$W" "git push"
want_rc 0 "a Vite build records"
want_says "dist/assets" "and names the Vite shape"
want_says "1 chunks" "counting the js only"
chunk "$W" "dist/assets/vendor-c3d4.js" 30000 60
run_hook "$W" "git push"
want_rc 2 "a planted Vite dependency past both margins blocks"
want_says "vendor-c3d4.js" "and is named"

# --- the hook finds the repo the way its siblings do ----------------------------------------------
E2E="$WORKDIR/elsewhere"; mkdir -p "$E2E"
W="$(mk_repo "$WORKDIR/cd")"
chunk "$W" ".next/static/chunks/main.js" 100000 60
run_hook "$E2E" "cd $W && git push"
want_rc 0 "cd-then-push from another cwd is measured"
want_says "first measurement" "and records"
run_hook "$E2E" "git status"
[ -z "$OUT$ERR" ] && ok || bad "a command that is not a push says nothing: $OUT $ERR"

# --- no origin remote: say so, judge nothing ----------------------------------------------------
W="$WORKDIR/noremote/work"; mkdir -p "$W"
( cd "$W" && git init -q -b main && echo x > a && git -c user.name=t -c user.email=t@t add a && git -c user.name=t -c user.email=t@t commit -qm init ) >/dev/null 2>&1
chunk "$W" ".next/static/chunks/main.js" 100000 60
run_hook "$W" "git push"
want_rc 0 "no origin remote lets the push through"
want_says "no origin remote" "and says the budget has nothing to be keyed on"
# The count of repositories ever weighed rides on every push it does not weigh (#526), this one too:
# the function giving it was defined below the line calling it, so the count was silently dropped.
want_says "This guard has" "and carries how many repositories this guard has ever weighed"

# --- an unreadable record is named, not read as zero --------------------------------------------
W="$(mk_repo "$WORKDIR/corrupt")"
chunk "$W" ".next/static/chunks/main.js" 100000 60
run_hook "$W" "git push"
remote="$(git -C "$W" remote get-url origin)"
f="$STATE/$(BB_R="$remote" python3 -c 'import hashlib,os; print(hashlib.sha256(os.environ["BB_R"].encode()).hexdigest())').txt"
printf 'total: not-a-number\n' > "$f"
run_hook "$W" "git push"
want_rc 0 "an unreadable record does not block"
want_says "could not be read" "an unreadable record is reported"
want_says "$f" "by path"
want_silent_on "first measurement" "and is not silently replaced"

# --- the measurer's own reader (claude-config#486) -----------------------------
#
# lib/bundle-budget.py runs under python3 and nothing asked whether python3 was installed. Without
# it the call failed with the shell's own "command not found", which landed in the catch all
# branch: one line on stdout and exit 0, so the bundle was never weighed and nothing recorded, on
# every push, on that machine (L490, L42, L98).
. "$DIR/lib/no-python-path.sh"
NOPY_ROOT="$WORKDIR/nopy"
NOPY="$NOPY_ROOT/bin"
# jq linked in: the payload stays legible, so the only thing missing is the measurer's interpreter.
npp_build_bin "$NOPY" jq
if npp_reaches_python3 "$NOPY"; then
  bad "the bare directory really reaches no python3: it found one, so nothing below measures its absence"
else ok; fi

run_hook_nopy(){  # cwd command
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  OUT="$(printf '%s' "$p" | ( cd "$1" && env BUNDLE_BUDGET_STATE_DIR="$STATE" PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>"$WORKDIR/err" ))"; RC=$?
  ERR="$(cat "$WORKDIR/err")"
}

# A repository whose bundle is WELL under any budget, on purpose: with no measurer nothing can
# tell a bundle that grew from one that did not, so the refusal comes from the absence rather
# than from a measurement (L11).
W="$(mk_repo "$WORKDIR/nopy-repo")"
chunk "$W" ".next/static/chunks/main.js" 1000 60
run_hook_nopy "$W" "git push"
want_rc 2 "with no python3 the push is refused rather than passed with the bundle never weighed"
want_says "python3" "and the refusal names the measurer's reader that is missing"

# A command the missing measurer takes nothing from is not refused (L54, L324).
run_hook_nopy "$W" "git status"
want_rc 0 "a command that is not a push is not refused over a reader it never needed"

# The documented override still clears it (L109).
run_hook_nopy "$W" "SKIP_BUNDLE_BUDGET_CHECK=1 git push"
want_rc 0 "the visible override still clears the missing measurer refusal"

# The control, the same push with python3 present: allowed, and it records a first measurement. So
# the refusal above is the reader's absence and not a fixture that refuses everything (L159).
run_hook "$W" "git push"
want_rc 0 "the control still allows the same push with python3 present"

# --- a repository that COMMITS its own bundle budget record judges itself (claude-config#586) ----
# Slate keeps its record at .githooks/bundle-budget.txt and judges growth against the copy at the
# merge base (slate PR #2834). A second, global record beside it would be a second answer
# to one question, and the drifting one, so this guard stands down there and says why. Proved
# against the same fixture that blocks without the file: growth past both margins.
W="$(mk_repo "$WORKDIR/own-record")"
chunk "$W" ".next/static/chunks/main.js" 100000 60
run_hook "$W" "git push"
chunk "$W" ".next/static/chunks/big-dep.js" 40000 60
run_hook "$W" "git push"
want_rc 2 "the control: without a committed record, growth past both margins blocks"
mkdir -p "$W/.githooks"
printf '140000\n' > "$W/.githooks/bundle-budget.txt"
git -C "$W" -c user.name=t -c user.email=t@t add .githooks/bundle-budget.txt >/dev/null 2>&1
git -C "$W" -c user.name=t -c user.email=t@t commit -qm record >/dev/null 2>&1
chunk "$W" ".next/static/chunks/big-dep.js" 40000 60      # fresher than the new commit
# A record file that NOTHING in the repository reads judges nothing, so it is not a reason to stand
# down, and the guard must not claim a hook is doing the judging (lessons review of PR #782, L11).
run_hook "$W" "git push"
want_rc 2 "a committed record that nothing reads does not stand the guard down"
want_says "nothing in this repository reads it" "and the guard says why it did not stand down"
# A document that merely MENTIONS the record is not something that reads it: a README or a
# changelog naming bundle-budget.txt must not switch the guard off (lessons review of PR #782).
printf 'The budget lives in .githooks/bundle-budget.txt.\n' > "$W/README.md"
git -C "$W" -c user.name=t -c user.email=t@t add README.md >/dev/null 2>&1
git -C "$W" -c user.name=t -c user.email=t@t commit -qm docs >/dev/null 2>&1
chunk "$W" ".next/static/chunks/big-dep.js" 40000 60      # fresher than the new commit
run_hook "$W" "git push"
want_rc 2 "a document mentioning the record does not stand the guard down"
want_silent_on "read by README.md" "and a document is never named as the record's reader"
# Nor does a document INSIDE a hooks directory: notes beside the hooks are still notes.
printf 'See bundle-budget.txt.\n' > "$W/.githooks/NOTES.md"
git -C "$W" -c user.name=t -c user.email=t@t add .githooks/NOTES.md >/dev/null 2>&1
git -C "$W" -c user.name=t -c user.email=t@t commit -qm notes >/dev/null 2>&1
chunk "$W" ".next/static/chunks/big-dep.js" 40000 60      # fresher than the new commit
run_hook "$W" "git push"
want_rc 2 "a document in a hooks directory mentioning the record does not stand the guard down"
want_silent_on "read by .githooks/NOTES.md" "and notes beside the hooks are never named as the reader"
# Nor a note with NO extension: git hooks have none either, so the name alone cannot tell them
# apart, and only a #! line or the executable mode makes it something that runs (review of #807).
printf 'The record is bundle-budget.txt.\n' > "$W/.githooks/NOTES"
git -C "$W" -c user.name=t -c user.email=t@t add .githooks/NOTES >/dev/null 2>&1
git -C "$W" -c user.name=t -c user.email=t@t commit -qm notes2 >/dev/null 2>&1
chunk "$W" ".next/static/chunks/big-dep.js" 40000 60      # fresher than the new commit
run_hook "$W" "git push"
want_rc 2 "an extensionless note in a hooks directory does not stand the guard down"
want_silent_on "read by .githooks/NOTES" "and that note is never named as the reader"
# Now a tracked hook that reads the record, which is the shape Slate has.
printf '#!/usr/bin/env bash\nrecord=.githooks/bundle-budget.txt\n' > "$W/.githooks/pre-push"
git -C "$W" -c user.name=t -c user.email=t@t add .githooks/pre-push >/dev/null 2>&1
git -C "$W" -c user.name=t -c user.email=t@t commit -qm hook >/dev/null 2>&1
chunk "$W" ".next/static/chunks/big-dep.js" 40000 60      # fresher than the new commit
before_rec="$(record_total "$W")"
run_hook "$W" "git push"
want_rc 0 "a repository committing its own record and a hook reading it is not judged here"
want_says ".githooks/bundle-budget.txt" "and the stand down names the record"
want_says ".githooks/pre-push" "and names the file that reads it"
[ "$(record_total "$W")" = "$before_rec" ] && ok || bad "standing down must not touch the global record"
# The same push typed from a subfolder stands down too (claude-config#4050): the record and its
# reader are looked for from the top of the repository, where a search from the folder the command
# runs in found neither and this guard judged a repository that judges itself.
mkdir -p "$W/pkg"
run_hook "$W/pkg" "git push"
want_rc 0 "#4050 a push typed from a subfolder of a repository with its own record is not judged here"
want_says ".githooks/bundle-budget.txt" "#4050 and the stand down names the record from the top of the repository"
want_says ".githooks/pre-push" "#4050 and names the file that reads it"

# --- a push typed in a subfolder is weighed at the top and in that folder (claude-config#4050) ----
# The record a folder below the top keeps for itself, read the way the measurer names it.
part_total(){  # repo, the folder as git names it from the top -> that folder's total, or empty
  local remote f
  remote="$(git -C "$1" remote get-url origin)"
  f="$STATE/$(BB_R="$remote" BB_P="$2" python3 -c 'import hashlib,os
h = lambda s: hashlib.sha256(s.encode()).hexdigest()
print(h(os.environ["BB_R"]) + ".part-" + h(os.environ["BB_P"])[:16])').txt"
  [ -f "$f" ] && sed -n 's/^total: *//p' "$f"
}
# An app at the top, the push typed in docs/: the top's build is weighed. Handed the typed folder
# alone, the measurer found no build there and nothing was judged.
W="$(mk_repo "$WORKDIR/subdocs")"
mkdir -p "$W/docs"
chunk "$W" ".next/static/chunks/main.js" 120000 60
run_hook "$W/docs" "git push"
want_rc 0 "#4050 an app at the top is weighed when the push is typed in docs/"
want_says "first measurement" "#4050 and its first measurement is recorded"
want_says "At the top of the repository" "#4050 and the line says which folder was weighed"
[ -n "$(record_total "$W")" ] && ok || bad "#4050 the top's build must be recorded in the repository's record"
chunk "$W" ".next/static/chunks/luxon.js" 24000 60
run_hook "$W/docs" "git push"
want_rc 2 "#4050 growth past both margins at the top blocks a push typed in docs/"
want_says "PUSH BLOCKED" "#4050 and the refusal is a refusal"
want_says "luxon.js" "#4050 and names the planted chunk"

# An app in a package, with the record a push typed there wrote before each folder kept its own:
# the repository's one. Growth there was refused from the package, and still is.
W="$(mk_repo "$WORKDIR/subpkg")"
chunk "$W" "pkg/.next/static/chunks/main.js" 120000 60
python3 "$DIR/lib/bundle-budget.py" --repo "$W/pkg" --head-time "$(git -C "$W" log -1 --format=%ct)" \
  --remote "$(git -C "$W" remote get-url origin)" --state-dir "$STATE" >/dev/null 2>&1
whole_before="$(record_total "$W")"
[ -n "$whole_before" ] && ok || bad "#4050 the fixture needs the repository's one record written first"
chunk "$W" "pkg/.next/static/chunks/luxon.js" 24000 60
run_hook "$W/pkg" "git push"
want_rc 2 "#4050 control: growth in a package still blocks a push typed there, against the record it had"
want_says "each path below is written from pkg/" "#4050 and says which folder its paths are written from"
[ -z "$(part_total "$W" pkg/)" ] && ok || bad "#4050 a refused push must not start the package's own record"
run_hook "$W/pkg" "ACCEPT_BUNDLE_GROWTH=1 git push"
want_rc 0 "#4050 accepting the growth lets the push through"
[ -n "$(part_total "$W" pkg/)" ] && ok || bad "#4050 and records the package's total in a record of its own"
[ "$(record_total "$W")" = "$whole_before" ] && ok || bad "#4050 and leaves the repository's record where it was"

# A build at the top and one in a package: each is judged against its own total, never the other's.
W="$(mk_repo "$WORKDIR/subtwo")"
chunk "$W" ".next/static/chunks/top.js" 200000 60
chunk "$W" "pkg/.next/static/chunks/pkg.js" 60000 60
run_hook "$W/pkg" "git push"
want_rc 0 "#4050 two builds, typed in the package: each gets a first measurement"
want_silent_on "shrank" "#4050 and the package is not read as the top's build shrinking"
run_hook "$W/pkg" "git push"
want_rc 0 "#4050 the next push from the package passes"
want_silent_on "shrank" "#4050 with neither build judged against the other's total"
_bb_top="$(record_total "$W")"; _bb_pkg="$(part_total "$W" pkg/)"
if [ -n "$_bb_top" ] && [ -n "$_bb_pkg" ] && [ "$_bb_top" -gt "$_bb_pkg" ]; then ok; else bad "#4050 the top's record ('$_bb_top') and the package's ('$_bb_pkg') must each hold its own build's total"; fi
run_hook "$W" "git push"
want_says "unchanged" "#4050 and a push typed at the top reads the top's record as it left it"

# A folder's own record is not another repository in the lifetime count.
_bb_files="$(records)"
_bb_repos="$(find "$STATE" -name '*.txt' 2>/dev/null | sed 's|.*/||; s|\..*||' | sort -u | wc -l | tr -d ' ')"
[ "$_bb_files" -gt "$_bb_repos" ] && ok || bad "#4050 this row needs a folder's own record on disk to tell records from repositories ($_bb_files records, $_bb_repos repositories)"
W="$(mk_repo "$WORKDIR/subcount")"
run_hook "$W" "git push"
want_says "weighed $_bb_repos repositor" "#4050 a folder's own record does not count as another repository"

# The folder the push was typed in cannot be entered when the hook goes back for its name, so a
# build there was never looked for. That is refused: read as a push typed at the top, the top alone
# was weighed and nothing was said about the folder. The stand in for git takes the folder away
# once the hook has asked for the top.
. "$DIR/lib/test_push_hook_git.sh" || bad "#4050 lib/test_push_hook_git.sh is missing"
W="$(mk_repo "$WORKDIR/subgone")"
mkdir -p "$W/docs"
chunk "$W" ".next/static/chunks/main.js" 120000 60
vanishing_folder_git "$WORKDIR/vanish-git" "$W/docs" || bad "#4050 the stand in for git could not be written"
PATH="$WORKDIR/vanish-git:$PATH" run_hook "$W/docs" "git push"
want_rc 2 "#4050 a typed folder that cannot be entered again refuses the push"
want_says "/docs, the folder this push was typed in" "#4050 and the refusal names the folder"
want_says "SKIP_BUNDLE_BUDGET_CHECK=1" "#4050 and gives the override"
[ -z "$(record_total "$W")" ] && ok || bad "#4050 a push that was not weighed must record nothing"
if [ -d "$W/docs.gone" ]; then ok; else bad "#4050 the stand in never took the folder away, so the rows above measured nothing"; fi

# Git cannot name the top of the work tree the push is in, so no build can be read from it. The push
# is allowed with a line, as it is for every build this guard could not weigh, and nothing is
# recorded: a pass with nothing said reads as a bundle that was weighed.
topless_git "$WORKDIR/topless-git" || bad "#4050 the stand in for git could not be written"
W="$(mk_repo "$WORKDIR/topless")"
chunk "$W" ".next/static/chunks/main.js" 120000 60
PATH="$WORKDIR/topless-git:$PATH" run_hook "$W" "git push"
want_rc 0 "#4050 a work tree whose top git cannot name lets the push through"
want_says "git could not name the top of the repository" "#4050 and says the bundle was not weighed, and why"
[ -z "$(record_total "$W")" ] && ok || bad "#4050 a push that was not weighed must record nothing"

# --- #2600: the measurer leaves no bytecode in lib -------------------------------------------------
# check-bundle-budget.sh runs it as plain python3, and its ratchet import left
# lib/__pycache__/ratchet.cpython-*.pyc, which failed test-work-names.sh's #2444 check beside this
# suite in CI. Run in a private copy of lib, never the shared one, with the environment's bytecode
# switches cleared so only the measurer's own setting is measured (L322, L411).
PYC="$WORKDIR/pyc2600"; mkdir -p "$PYC/lib" "$PYC/repo" "$PYC/state"
python3 -B "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$PYC/lib" bundle-budget.py ratchet.py \
  || bad "#2600 the measurer and ratchet.py install into $PYC/lib"
out="$(env -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX python3 "$PYC/lib/bundle-budget.py" --repo "$PYC/repo" \
  --head-time 1 --remote r --state-dir "$PYC/state" 2>&1)"; rc=$?
pyc="$(find "$PYC/lib" -name '*.pyc' 2>/dev/null | sed 's#.*/##' | tr '\n' ' ')"
if [ "$rc" -ne 4 ]; then bad "#2600 control: the copied measurer ran and found no build (exit $rc: $out), so its bytecode was not measured"
elif [ -n "$pyc" ]; then bad "#2600 the measurer leaves no bytecode in lib (it wrote [$pyc])"
else ok; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
