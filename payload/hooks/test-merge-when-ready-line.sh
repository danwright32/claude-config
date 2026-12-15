#!/usr/bin/env bash
# Tests for lib/merge-when-ready.sh, sections 27 to 30 of what was one suite, test-merge-when-ready.sh:
# a conflict confined to README.md's mods table rows, merging as an account that can merge, what
# one look costs while it waits in line, and a waiting run leaving GitHub to the run holding it.
#
# test-merge-when-ready.sh ran past run-all-tests.sh's 1,200 second wall limit on GitHub's runners
# on 2026-11-24 (exit 124), which stopped the config sync between the two Macs: one piece held
# against a fixed deadline had grown to most of it (L315). Its sections are now seven suites, each
# dealt to a part by its own measured cost (claude-config#3572, #4519): test-merge-when-ready.sh (its
# documentation checks and sections 1 to 9b), -ci (9c to 10), -heads (11 to 21), -turn (22 to 26b),
# -line (27 to 30), -untested (31 to 33) and -bypass (the bypass merge and sleep mode). Every check is
# as it was, and each section keeps its number, so "section N" in a comment names the section of that
# number in whichever of the seven holds it.
#
# The world they run in (the fake gh, the injected clock and sleep, the stub gates and review
# checker, the checkout, the counters and the result line) is lib/merge-when-ready-harness.sh, the
# one place every one of them takes it from. Nothing reaches the network or a real pull request (L2).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build
# Section 30 waits on its simulated runs with hang_wait (lib/hang-wait.sh), as section 20 does.
. "$DIR/lib/hang-wait.sh"
# The pipes a stand in waits at so as never to answer are made by lib/fifo-gate.sh, which holds
# each open until the same ceiling: the stand in waits in its read, and never past that.
. "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/fifo-gate.sh could not be read, so this suite's pipes would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# =================================================================================================
# 27. A conflict confined to README.md's mods table rows is merged here (claude-config#1867). On
#     2026-10-28 #1819, #1835 (twice), #1850 and #1852 each stopped on GitHub's refusal to update,
#     because two pull requests had touched one mod's row, and each cost about an hour by hand. Now,
#     when GitHub refuses, the helper merges the base into the branch in a throwaway clone of its
#     own, and pushes that merge (never forced) only when README.md is the one file in conflict and
#     every conflicted line is a row of its mods table that lib/readme-rows-merge.py resolves. Any
#     other case stops exactly as before, naming the conflicted files, with the branch untouched,
#     the session's checkout untouched and nothing left behind.
#
#     Each fixture is a real bare repository standing in for acme/widget (the checkout's origin is
#     pointed at it through insteadOf), with main and feat/x each holding one edit of README.md.
#     The table is in the shape README.md has had since #2108: an HTML table whose every cell is a
#     markdown paragraph on lines of its own, so an edit changes only the lines it touches.
# =================================================================================================
RR="$(cd "$WORKDIR" && pwd -P)/rr"; mkdir -p "$RR"
RR_TMP="$RR/tmp"
RR_PY="$RR/crash-bin"; mkdir -p "$RR_PY"
printf '#!/usr/bin/env bash\necho "Traceback (most recent call last): simulated crash" >&2\nexit 1\n' > "$RR_PY/python3"; chmod +x "$RR_PY/python3"
rr_readme(){ cat <<'EOF'
# widget

Shared prose that both sides may edit.

## Mods

<table>
<thead>
<tr><th>Mod</th><th>What it does</th><th>Issue</th></tr>
</thead>
<tbody>
<tr><td>

`alpha`

</td><td>

Does the first thing.

</td><td>

#10

</td></tr>
<tr><td>

`beta`

</td><td>

Does the second thing.

</td><td>

#20

</td></tr>
<tr><td>

`gamma`

</td><td>

Does the third thing.

</td><td>

#30

</td></tr>
</tbody>
</table>

## After

More prose.
EOF
}
# rr_sub <file> <old line> <new line>: replace the line equal to <old line> (awk -v reads a \n in
# <new line> as a line break, so one line can become several).
rr_sub(){ awk -v o="$2" -v n="$3" '{ if ($0 == o) print n; else print }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"; }
# rr_cells <key>: the row of mod <key> in the README on standard input, its cells' lines joined by
# spaces and its cells by " | ". Read with awk, not the resolver's own parser (L721).
rr_cells(){ awk -v k="\`$1\`" '
  $0 == "<tr><td>" { inrow = 1; n = 0; cell = ""; next }
  inrow && ($0 == "</td><td>" || $0 == "</td></tr>") {
    c[++n] = cell; cell = ""
    if ($0 == "</td></tr>") { if (c[1] == k) { s = c[1]; for (i = 2; i <= n; i++) s = s " | " c[i]; print s }; inrow = 0 }
    next
  }
  inrow && $0 != "" { cell = (cell == "" ? $0 : cell " " $0) }'; }
A0='Does the first thing.'
B0='Does the second thing.'
C0='Does the third thing.'
# rr_fixture <name> <main's edit> <the branch's edit> [<an edit to the base>]: each edit is run in
# the work tree.
rr_fixture(){
  RB="$RR/$1.git"; RW="$RR/$1-work"; RS="$RR/$1-session"; RR_CONF="$RR/$1.gitconfig"
  git init -q --bare "$RB"
  git init -q "$RW"
  rr_readme > "$RW/README.md"; printf 'one\ntwo\n' > "$RW/other.txt"
  [ -z "${4:-}" ] || (cd "$RW" && eval "$4")
  git -C "$RW" add README.md other.txt; git -C "$RW" commit -qm base
  git -C "$RW" branch -q feat/x
  (cd "$RW" && eval "$2"); git -C "$RW" commit -qam "main's edit"
  git -C "$RW" checkout -q feat/x
  (cd "$RW" && eval "$3"); git -C "$RW" commit -qam "the branch's edit"
  git -C "$RW" push -q "$RB" main feat/x
  git clone -q "$RB" "$RS"
  git -C "$RS" remote set-url origin https://github.com/acme/widget.git
  printf '[include]\n\tpath = %s\n[url "%s"]\n\tinsteadOf = https://github.com/acme/widget.git\n' "$GIT_CONFIG_GLOBAL" "$RB" > "$RR_CONF"
  RR_HEAD="$(git -C "$RB" rev-parse feat/x)"; RR_MAIN="$(git -C "$RB" rev-parse main)"
  RR_SESSION="$(git -C "$RS" rev-parse HEAD)"
  fresh "$RR_HEAD" 1 "$GREEN"
  : > "$ST/update-fails"
  # Once a merge is pushed, GitHub shows the pushed head, green and up to date.
  local step="h=\$(git -C '$RB' rev-parse feat/x); [ \"\$h\" = \"\$(cat \"\$ST/head\")\" ] || { printf '%s' \"\$h\" > \"\$ST/head\"; printf 0 > \"\$ST/behind\"; printf '%s' '$GREEN' > \"\$ST/rollup\"; }"
  printf '%s\n' "$step" "$step" "$step" "$step" > "$ST/on-sleep"
  rm -rf "$RR_TMP"; mkdir -p "$RR_TMP"
}
rr_run(){ (cd "$RS" && TMPDIR="$RR_TMP" GIT_CONFIG_GLOBAL="$RR_CONF" CLAUDE_CODE_BRIDGE_SESSION_ID=session_rr1867 bash "$HELPER" "$@" 2>&1); }
rr_tip(){ git -C "$RB" rev-parse feat/x; }
rr_left(){ find "$RR_TMP" -mindepth 1 -maxdepth 1 -name 'mwr-readme*' | wc -l | tr -d ' '; }
rr_session_same(){ [ "$(git -C "$RS" rev-parse HEAD)" = "$RR_SESSION" ] && [ -z "$(git -C "$RS" status --porcelain)" ] && echo same || echo changed; }
rr_row(){ git -C "$RB" show "feat/x:README.md" | rr_cells "$1"; }
# The edits each case is built from.
MAIN_ROWS="rr_sub README.md '$A0' 'Does the first thing. Main sentence.'; rr_sub README.md '$C0' 'Does the third thing, from main.'"
BRANCH_ROWS="rr_sub README.md '$A0' 'Branch sentence. Does the first thing.'; rr_sub README.md '$B0' 'Does the second thing, from the branch.'"

# Both sides edited one mod's prose, and each edited a row the other left alone: resolved, pushed,
# and then waited on and merged as after any update.
rr_fixture prose "$MAIN_ROWS" "$BRANCH_ROWS"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a conflict confined to mods table rows is resolved and the pull request merges" "0" "$rc"
check "#1867 saying it merged the base into the branch here" "merged main into it here" "$out"
check_eq "#1867 the branch holds a new head" "moved" "$([ "$(rr_tip)" != "$RR_HEAD" ] && echo moved || echo same)"
check_eq "#1867 a merge of the head it judged and the base, so nothing was rewritten" "$RR_HEAD $RR_MAIN" "$(git -C "$RB" log -1 --format=%P feat/x)"
check_eq "#1867 both sentences are in the row both sides edited" '`alpha` | Branch sentence. Does the first thing. Main sentence. | #10' "$(rr_row alpha)"
check_eq "#1867 a row only the branch changed takes the branch's change" '`beta` | Does the second thing, from the branch. | #20' "$(rr_row beta)"
check_eq "#1867 a row only main changed takes main's change" '`gamma` | Does the third thing, from main. | #30' "$(rr_row gamma)"
check_eq "#2108 the merged row is written back in the table's shape" "$(rr_readme | sed -n '/^<table>$/,/^<\/table>$/p' | wc -l | tr -d ' ')" "$(git -C "$RB" show feat/x:README.md | sed -n '/^<table>$/,/^<\/table>$/p' | wc -l | tr -d ' ')"
check_eq "#1867 no conflict marker reaches the branch" "0" "$(git -C "$RB" show feat/x:README.md | grep -c -E '^(<{7}|>{7}|={7})')"
rr_msg="$(git -C "$RB" log -1 --format=%B feat/x)"
check "#1867 the merge commit says what it resolved" "README.md" "$rr_msg"
check_eq "#1867 and ends with the session line" "Claude-Session: https://claude.ai/code/session_rr1867" "$(printf '%s\n' "$rr_msg" | sed '/^$/d' | tail -1)"
check_eq "#1867 the merge is pinned to the pushed head" "1" "$(count gh-calls "pr merge 7 --repo acme/widget --squash --match-head-commit $(rr_tip)")"
check_eq "#1867 the throwaway clone is removed" "0" "$(rr_left)"
check_eq "#1867 the session's checkout is untouched" "same" "$(rr_session_same)"

# Each side added a different issue number to one row: the union.
rr_fixture union "rr_sub README.md '#10' '#10, #11'" "rr_sub README.md '#10' '#10, #12'"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 two issue numbers added to one row resolve" "0" "$rc"
check_eq "#1867 into the union of the issue list" '`alpha` | Does the first thing. | #10, #11, #12' "$(rr_row alpha)"

# The shape real rows have (L48): a description on several lines with a pipe inside a code span,
# and an Issue cell that is not a tidy list ("#607 to #609, #605" began mod-kit's on 2026-10-29).
# Main edits the first line of the description and the branch the last, which git merges by
# itself, and both add an issue number, which it cannot: the row resolves, and the description
# keeps the lines both sides wrote rather than being wrapped afresh.
RD1='Reads the first line,'; RD2='then `a | b` in the middle,'; RD3='and the last line.'
RBASE="rr_sub README.md '$A0' '$RD1\n$RD2\n$RD3'; rr_sub README.md '#10' '#5 to #7, #3, #10'"
rr_fixture real "rr_sub README.md '$RD1' 'Main reads the first line,'; rr_sub README.md '#5 to #7, #3, #10' '#5 to #7, #3, #10, #11'" "rr_sub README.md '$RD3' 'and the last line, says the branch.'; rr_sub README.md '#5 to #7, #3, #10' '#5 to #7, #3, #10, #12'" "$RBASE"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a row of the real shape resolves" "0" "$rc"
check_eq "#1867 keeping the code span's pipe, both edits and both issue numbers" '`alpha` | Main reads the first line, then `a | b` in the middle, and the last line, says the branch. | #5 to #7, #3, #10, #11, #12' "$(rr_row alpha)"
check_eq "#2108 the description keeps its three lines" "1 1 1" "$(git -C "$RB" show feat/x:README.md | grep -c -x -F 'Main reads the first line,') $(git -C "$RB" show feat/x:README.md | grep -c -x -F "$RD2") $(git -C "$RB" show feat/x:README.md | grep -c -x -F 'and the last line, says the branch.')"

# A conflict in another file as well: stops as before, naming both, with nothing pushed.
rr_fixture otherfile "$MAIN_ROWS; printf 'main\ntwo\n' > other.txt" "$BRANCH_ROWS; printf 'branch\ntwo\n' > other.txt"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a conflict in another file as well stops" "1" "$rc"
check "#1867 for a person, as before" "resolve it by hand" "$out"
check "#1867 naming the other file" "other.txt" "$out"
check "#1867 and README.md" "README.md" "$out"
check_eq "#1867 nothing was pushed" "$RR_HEAD" "$(rr_tip)"
check_eq "#1867 nothing was merged" "0" "$(count gh-calls 'pr merge')"
check_eq "#1867 the throwaway clone is removed after a stop" "0" "$(rr_left)"
check_eq "#1867 the session's checkout is untouched after a stop" "same" "$(rr_session_same)"

# A hunk in README.md outside the table: stops.
rr_fixture prosehunk "$MAIN_ROWS; rr_sub README.md 'Shared prose that both sides may edit.' 'Prose main rewrote.'" "$BRANCH_ROWS; rr_sub README.md 'Shared prose that both sides may edit.' 'Prose the branch rewrote.'"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a README.md conflict outside the mods table stops" "1" "$rc"
check "#1867 saying it is not only mods table rows" "not only rows of its mods table" "$out"
check_eq "#1867 nothing was pushed for it" "$RR_HEAD" "$(rr_tip)"

# Both sides changed the same words differently: the word merge still conflicts, so it stops.
rr_fixture words "rr_sub README.md '$A0' 'Does the main thing.'" "rr_sub README.md '$A0' 'Does the branch thing.'"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a word merge that still conflicts stops" "1" "$rc"
check "#1867 naming the row" "alpha" "$out"
check_eq "#1867 nothing was pushed for a word conflict" "$RR_HEAD" "$(rr_tip)"

# A row whose cell count one side changed: the structure check refuses it (L631).
rr_fixture cells "rr_sub README.md '#10' 'extra\n\n</td><td>\n\n#10'" "rr_sub README.md '#10' '#10, #11'"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a row whose cells changed in number stops" "1" "$rc"
check "#1867 saying its number of cells changed" "number of cells changed" "$out"
check_eq "#1867 nothing was pushed for it either" "$RR_HEAD" "$(rr_tip)"

# The resolver crashing (exit 1, as any uncaught error does) is read as unread, never as handled.
rr_fixture crash "$MAIN_ROWS" "$BRANCH_ROWS"
out="$(PATH="$RR_PY:$PATH" rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a resolver that crashes stops it" "1" "$rc"
check "#1867 saying the resolver could not read it" "could not read the conflict" "$out"
check_eq "#1867 nothing was pushed after a crash" "$RR_HEAD" "$(rr_tip)"
check_eq "#1867 and the throwaway clone is removed after a crash" "0" "$(rr_left)"

# GitHub refused, but the merge has no conflict here: GitHub's reason is something else, for a person.
rr_fixture clean "rr_sub README.md '$C0' 'Does the third thing, from main.'" "rr_sub README.md '$A0' 'Branch sentence. Does the first thing.'"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a refusal with no conflict here stops" "1" "$rc"
check "#1867 saying the merge had no conflict here" "no conflict" "$out"
check_eq "#1867 and pushes nothing" "$RR_HEAD" "$(rr_tip)"

# The branch moved past the head the helper judged: it resolves nothing it has not judged.
rr_fixture moved "$MAIN_ROWS" "$BRANCH_ROWS"
git -C "$RW" commit -q --allow-empty -m "a later push"; git -C "$RW" push -q "$RB" feat/x
rr_moved="$(rr_tip)"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a branch that moved past the judged head stops" "1" "$rc"
check "#1867 saying the branch moved" "not the head" "$out"
check_eq "#1867 and leaves the branch where it was" "$rr_moved" "$(rr_tip)"

# A fork's branch is not pushed to.
rr_fixture fork "$MAIN_ROWS" "$BRANCH_ROWS"
printf 'true' > "$ST/cross"; printf 'someone' > "$ST/fork-owner"
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 a fork's pull request stops as before" "1" "$rc"
check "#1867 saying its branch is in a fork" "fork" "$out"
check_eq "#1867 with its branch untouched" "$RR_HEAD" "$(rr_tip)"

# An origin whose address carries a credential is not the repository's plain address, so it is
# refused before any fetch, and git's errors, which repeat the address, are never printed.
rr_fixture token "$MAIN_ROWS" "$BRANCH_ROWS"
git -C "$RS" remote set-url origin https://x-access-token:s3cr3t-stand-in@github.com/acme/widget.git
out="$(rr_run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#1867 an origin carrying a credential stops as before" "1" "$rc"
check "#1867 saying the origin is not the repository" "origin is not acme/widget" "$out"
check_not "#1867 and never printing the credential" "s3cr3t-stand-in" "$out"
check_eq "#1867 nothing was pushed through it" "$RR_HEAD" "$(rr_tip)"

# The resolver's own exit codes (L1033): 0 resolved, 10 not a case it handles, 2 could not read.
RR_LIB="$DIR/lib/readme-rows-merge.py"
rr_merge_in(){ # rr_merge_in <fixture>: the fixture's branch as first pushed, with main merged into it, conflicted
  # Cloned from the work tree, whose feat/x is the branch before any merge the helper pushed.
  local d="$RR/$1-direct"; git clone -q "$RR/$1-work" "$d"; git -C "$d" checkout -q feat/x
  git -C "$d" merge -q origin/main >/dev/null 2>&1; printf '%s' "$d"
}
d="$(rr_merge_in union)"; python3 "$RR_LIB" "$d" >/dev/null 2>&1; rc=$?
check_eq "#1867 the resolver exits 0 when it resolved" "0" "$rc"
check_eq "#1867 and writes the resolved row" '`alpha` | Does the first thing. | #10, #11, #12' "$(rr_cells alpha < "$d/README.md")"
d="$(rr_merge_in words)"; before="$(cat "$d/README.md")"; python3 "$RR_LIB" "$d" >/dev/null 2>&1; rc=$?
check_eq "#1867 the resolver exits 10 for a case it does not handle" "10" "$rc"
check_eq "#1867 and writes nothing then" "$before" "$(cat "$d/README.md")"
python3 "$RR_LIB" "$RR/union-session" >/dev/null 2>&1; rc=$?
check_eq "#1867 the resolver exits 2 when README.md is not in conflict there" "2" "$rc"

# =================================================================================================
# 28. It merges as an account that can merge (claude-config#2629). On 2026-11-10 a run against a
#     repository owned by a second personal account waited 7m 30s, then stopped on GitHub's
#     "does not have the correct permissions to execute MergePullRequest": the active account could
#     read the pull request, so it was the one the merge ran as, and it could only read. The fake gh
#     answers each call as the account its token names, and refuses a merge from READ or TRIAGE.
# =================================================================================================
# Two accounts, the active one able only to read: the one with write merges, and the run says so.
fresh "$OLD" 0 "$GREEN"; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 a read only active account beside one with write still merges" "0" "$rc"
check_eq "#2629 merged as the account with write" "writer" "$(cat "$ST/merge-as" 2>/dev/null)"
check "#2629 saying which account it merges as and why" "Merging as writer: it has WRITE on acme/widget, and reader (the active account) has READ." "$out"
check "#2629 and the merge landed" "Merged #7 in acme/widget at ${OLD:0:7}" "$out"

# The same, behind its base: the update, a write too, is made as the account that can merge, and the
# permissions are read once in the run, not at every look.
fresh "$OLD" 1 "$GREEN"; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"
printf '%s\n' "$NEW" > "$ST/next-heads"; printf '%s' "$GREEN" > "$ST/rollup-after-update"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 behind its base, it updates and merges" "0" "$rc"
check_eq "#2629 each account's permission read once in the run" "reader writer" "$(paste -sd ' ' - < "$ST/perm-asked")"
check_eq "#2629 and merged as the account with write" "writer" "$(cat "$ST/merge-as" 2>/dev/null)"

# No account can merge: it stops at its first look, naming each account and its permission, before
# any update, wait or merge.
fresh "$OLD" 1 "$PENDING"; printf 'reader\ntriager\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"; printf TRIAGE > "$ST/perm-triager"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 no account able to merge stops, needing a person" "1" "$rc"
check "#2629 naming each account and its permission" "reader (the active account) has READ; triager has TRIAGE" "$out"
check "#2629 saying nothing was merged" "Stopped: no signed in gh account can merge in acme/widget" "$out"
check "#2629 and what would let it" "gh auth login" "$out"
check_eq "#2629 before any update, wait or merge" "0 0 0" "$(count gh-calls 'pr update-branch') $(count sleeps .) $(count gh-calls 'pr merge')"

# Already merged, with the branch to delete and no account able to: the branch is left, said as that
# (stop 4), never as nothing merged.
fresh "$OLD" 0 "$GREEN"; : > "$ST/merged"; printf 'reader\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"
out="$(run 7 --repo acme/widget --squash --delete-branch)"; rc=$?
check_eq "#2629 already merged, a branch no account can delete is left (stop 4)" "4" "$rc"
check "#2629 saying it is merged and the branch was left" "is already merged (head ${OLD:0:7}), and its branch was left in place." "$out"
check_not "#2629 never that nothing was merged" "Nothing was merged" "$out"
check_eq "#2629 and the branch was not deleted" "0" "$(count gh-calls 'DELETE')"
# A fork's branch is never deleted here, so a merged fork pull request needs no account that can merge.
fresh "$OLD" 0 "$GREEN"; : > "$ST/merged"; printf true > "$ST/cross"; printf 'reader\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"
out="$(run 7 --repo acme/widget --squash --delete-branch)"; rc=$?
check_eq "#2629 a merged fork pull request still finishes with a read only account" "0" "$rc"
check "#2629 saying its branch is in a fork" "is in a fork" "$out"
check_eq "#2629 with no permission read" "0" "$(count perm-asked .)"

# A permission read that fails is said as that, never as no permission, and another account that
# can merge still does.
fresh "$OLD" 0 "$GREEN"; printf 'reader\nwriter\n' > "$ST/accounts"; printf 'gh: Forbidden (HTTP 403)' > "$ST/perm-reader-down"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 a permission read that fails for the active account still merges as the other" "0" "$rc"
check_eq "#2629 as the other" "writer" "$(cat "$ST/merge-as" 2>/dev/null)"
check "#2629 saying the active account's permission could not be read" "reader (the active account): could not read its permission on acme/widget (gh: Forbidden (HTTP 403)" "$out"

# Every read failing: it stops, naming each failure, and merges nothing.
fresh "$OLD" 0 "$GREEN"; printf 'reader\nwriter\n' > "$ST/accounts"
printf 'gh: Forbidden (HTTP 403)' > "$ST/perm-reader-down"; printf 'gh: Forbidden (HTTP 403)' > "$ST/perm-writer-down"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 no permission readable stops" "1" "$rc"
check "#2629 saying it could not confirm, never that no account can merge" "Stopped: could not confirm any signed in gh account can merge in acme/widget" "$out"
check_not "#2629 so not claiming what it never read" "no signed in gh account can merge" "$out"
check "#2629 naming the first account's failed read" "reader (the active account): could not read its permission" "$out"
check "#2629 and the second's" "writer: could not read its permission" "$out"
check_eq "#2629 and nothing merged" "0" "$(count gh-calls 'pr merge')"

# A read that fails once in transit is asked again, as every read here is.
fresh "$OLD" 0 "$GREEN"; printf 'read tcp: connection reset by peer\n' > "$ST/perm-active-fails"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 a permission read that fails once in transit still merges" "0" "$rc"
check_eq "#2629 asked twice" "2" "$(count perm-asked .)"

# Control: one account, with write, merges as before, asking for its permission once and never
# listing the accounts, which costs gh a request per account.
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#2629 control: the active account with write merges" "0" "$rc"
check_eq "#2629 control: as the active account" "active" "$(cat "$ST/merge-as" 2>/dev/null)"
check_eq "#2629 control: its permission read once" "1" "$(count perm-asked .)"
check_eq "#2629 control: the accounts never listed" "0" "$(count gh-calls '^auth status')"
check "#2629 control: saying which account and why" "Merging as the active gh account: it has WRITE on acme/widget." "$out"

# =================================================================================================
# 29. What one look costs while it waits in line (claude-config#2694). On 2026-11-10 about 15 helpers
#     waited at once on the personal MacBook, each looking about once a minute, while sessions there
#     ran slow, and one look in a line of four started about 87 programs (29 sed, 16 cat, 12 jq), most
#     of them a sed per field of every ticket in the line, so the cost grew with the line. Every common
#     program is wrapped here to count what the helper itself starts; a fake's own programs are not
#     counted (the bash wrapper takes the wrappers off the path for it), the fake's start is. One look
#     is the difference between a run of 12 looks and one of 4, over 8, behind six live runs. The
#     ceiling is a setting chosen from the measure on 2026-11-10 (109 a look here on the code before,
#     about 22 after, the same behind 3 runs or 14), not a measured limit.
# =================================================================================================
PC_WRAP="$WORKDIR/pc-wrap"; PC_LOG="$WORKDIR/pc-spawns"; PC_BASH="$(command -v bash)"; mkdir -p "$PC_WRAP"
for t in jq cat sed grep egrep mkdir date mv rm head tail awk git perl python3 mktemp wc tr cut sort uniq ls find stat touch ps sysctl dirname basename seq env sleep id hostname tee cp chmod ln readlink expr pgrep shasum xargs rmdir od; do
  real="$(command -v "$t" 2>/dev/null)" || continue
  case "$real" in /*) ;; *) continue ;; esac
  printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$t" "$PC_LOG" "$real" > "$PC_WRAP/$t"
done
printf '#!/bin/bash\nprintf "bash\\n" >> "%s"\nw="%s:"; PATH="${PATH#"$w"}"\nexec "%s" "$@"\n' "$PC_LOG" "$PC_WRAP" "$(command -v bash)" > "$PC_WRAP/bash"
chmod +x "$PC_WRAP"/*
# pc_line <looks>: one run behind six live runs, who all leave after <looks> sleeps; sets out, rc,
# pc_n (the programs it started) and pc_sleeps.
pc_line(){
  local p
  fresh "$OLD" 0 "$GREEN"
  for p in 101 102 103 104 105 106; do "$BIN/take-turn" acme/widget "$p"; done
  for _ in $(seq 2 "$1"); do printf ':\n' >> "$ST/on-sleep"; done
  for p in 101 102 103 104 105 106; do leave "$p"; printf '; '; done >> "$ST/on-sleep"; printf '\n' >> "$ST/on-sleep"
  : > "$PC_LOG"
  # The helper itself is started by the real bash, so the wrappers stay on its path.
  out="$(cd "$REPO" && PATH="$PC_WRAP:$PATH" MWR_TURN_HOLD_SECONDS=100000 "$PC_BASH" "$HELPER" 7 --squash 2>&1)"; rc=$?
  pc_n="$(wc -l < "$PC_LOG" | tr -d ' ')"; pc_sleeps="$(wc -l < "$ST/sleeps" | tr -d ' ')"
}
pc_line 4; pc4="$pc_n"; sl4="$pc_sleeps"
check_eq "#2694 the run of 4 looks in line merged" "0" "$rc"
check "#2694 after waiting its 4 looks in line" "after waiting 2m 00s for it" "$out"
pc_line 12; pc12="$pc_n"; sl12="$pc_sleeps"
check_eq "#2694 the run of 12 looks in line merged" "0" "$rc"
check "#2694 after waiting its 12 looks in line" "after waiting 6m 00s for it" "$out"
check_eq "#2694 the two runs differ by 8 looks, one sleep each" "8" "$(( sl12 - sl4 ))"
check_eq "#2694 the count saw the helper start programs at all" "yes" "$( [ "${pc4:-0}" -gt 50 ] && echo yes || echo no)"
per_look=$(( (pc12 - pc4) / 8 ))
check_eq "#2694 one look in a line of seven starts at most 40 programs (it started $per_look)" "yes" "$( [ "$per_look" -le 40 ] && echo yes || echo no)"

# =================================================================================================
# 30. A run waiting for its turn leaves GitHub to the run holding it (claude-config#2715). On
#     2026-11-10 one session's 102 merge logs held 2,845 waits on the session's cap of looks a minute
#     (GH_POLL_PER_MINUTE): 2,594 by helpers waiting in line, and 251 by the helper holding the turn,
#     with a median of 8 helpers in line behind it, and the holder went a median of 120s between looks
#     across those waits. A run in line learns its turn from the queue on this Mac, so it reads GitHub
#     only every MWR_LINE_LOOK_SECONDS (600) to see its own pull request is still open, never because
#     the line moved, and each of those looks leaves one of the minute's looks free for the holder.
# =================================================================================================
# One run behind three, each leaving in turn (at 5m, 15m and 30m): it says the line as it moves,
# reads GitHub only at its first look and every ten minutes, and takes the turn the moment it is its.
fresh "$OLD" 0 "$GREEN"
for p in 9 10 11; do "$BIN/take-turn" acme/widget "$p"; done
step="c=\$(cat \"\$ST/clock\"); [ \"\$c\" -lt 1000300 ] || { $(leave 9); }; [ \"\$c\" -lt 1000900 ] || { $(leave 10); }; [ \"\$c\" -lt 1001800 ] || { $(leave 11); }"
for _ in $(seq 1 80); do printf '%s\n' "$step" >> "$ST/on-sleep"; done
out="$(MWR_POLL_SECONDS=60 MWR_POLL_MAX_SECONDS=180 MWR_LINE_SECONDS=3600 MWR_TURN_HOLD_SECONDS=100000 run 7 --squash)"; rc=$?
check_eq "#2715 a run in a moving line still merges" "0" "$rc"
check "#2715 taking the turn the moment it passes, from the queue on disk" "after waiting 30m 00s for it" "$out"
check "#2715 saying the line as it moved, without reading GitHub for it" "which #10 holds (2 ahead of it in line)" "$out"
check "#2715 and again when it moved on" "which #11 holds (1 ahead of it in line)" "$out"
check_eq "#2715 reading GitHub in line only at its first look and every ten minutes" "1000000 1000600 1001200" "$(awk '$1 < 1001800' "$ST/view-times" | tr '\n' ' ' | sed 's/ $//')"
check "#2715 and the merge landed" "Merged #7 in acme/widget at ${OLD:0:7}" "$out"

# A run not yet in line leaves the holder the last of the minute's looks too (claude-config#2749):
# with #9's live run holding the turn and three of the minute's four looks taken, its first read
# waits until a look is a minute old (#9 leaves while it waits, so it then merges).
fresh "$OLD" 0 "$GREEN"
"$BIN/take-turn" acme/widget 9
for _ in 1 2 3; do CLAUDE_CODE_SESSION_ID=mwr-suite bash -c ". '$DIR/lib/gh-poll.sh' && ghp_take 1000000" >/dev/null 2>&1; done
printf '%s\n' "$(leave 9)" > "$ST/on-sleep"
out="$(GH_POLL_PER_MINUTE=4 run 7 --squash)"; rc=$?
check_eq "#2749 a run not yet in line still merges" "0" "$rc"
check "#2749 it leaves the holder the minute's last look, naming it" "and #9 holds the turn to merge in acme/widget, so a run not yet in line behind it leaves it the last of the minute's looks" "$out"
check_eq "#2749 its first read waits until a look is a minute old" "1000060" "$(head -1 "$ST/view-times")"
# Control: a holder whose run is no longer running holds nothing back. Its place is passed over, and
# the run takes the minute's last look and the turn at once.
fresh "$OLD" 0 "$GREEN"
"$BIN/take-turn" acme/widget 9 99999999 "Thu Jan  1 00:00:00 1970"
for _ in 1 2 3; do CLAUDE_CODE_SESSION_ID=mwr-suite bash -c ". '$DIR/lib/gh-poll.sh' && ghp_take 1000000" >/dev/null 2>&1; done
out="$(GH_POLL_PER_MINUTE=4 run 7 --squash)"; rc=$?
check_eq "#2749 control: a dead holder's line still merges" "0" "$rc"
check_eq "#2749 control: its first read is not held back" "1000000" "$(head -1 "$ST/view-times")"
check_not "#2749 control: and it leaves no look to the dead run" "so a run not yet in line" "$out"
check "#2749 control: saying the dead run's place was passed over" "#9's place in line was passed over" "$out"

# Several helpers in line at once, each a real run of this helper, on one injected clock that moves
# only once every run is asleep, to the earliest time any of them wakes: a run's work between its
# sleeps takes no time on the clock, as it takes next to none on a real one. Only one run is ever
# awake at a time, and runs due at the same moment wake in the order listed (both orders, below), so
# what the runs do depends on the clock alone and never on how the machine schedules them
# (claude-config#2745, L290). #7 holds the turn, its
# checks running the whole 30 minutes, with eight runs in line behind it and the session's own cap of
# four looks a minute. The line moves twice, as the first two in line are stopped at 10 and 20
# minutes. Fixture settings, not measured, but eight, the median of the 2026-11-10 logs.
SIM_DIR="$WORKDIR/sim"; SIMBIN="$WORKDIR/simbin"; mkdir -p "$SIMBIN"
cat > "$SIMBIN/gh" <<EOS
#!/usr/bin/env bash
case "\$*" in "pr view "*) c=""; read -r c < "\$ST/clock"; printf '%s %s\n' "\$c" "\$3" >> "\$ST/sim-views" ;; esac
exec "$BIN/gh" "\$@"
EOS
chmod +x "$SIMBIN/gh"
# The sleep each run in the simulation is given: it marks when it wakes and waits, in real time, for
# the clock to reach it. A run told to quit, and every run once the simulation ends, is stopped as a
# person would stop it. Whether it was woken or stopped is read only AFTER its mark is gone
# (claude-config#2745): the simulation writes the stop before it takes the mark away, so that read
# always sees it. Read before, as it was, a run that looked for the stop just before it was written
# and for its mark just after it went took the stop for a wake, and went on at the last time on the
# clock while the others were being stopped: in CI on 2026-11-11, and in 7 of 10 copies run at once
# here, a run in line then found the holder's place gone and took the turn.
sim_sleep(){ (
  set +e +u
  { [ -e "$SIM_DIR/stop" ] || [ -e "$SIM_DIR/$SIM_ME.quit" ]; } && { kill -TERM "$$"; exit 0; }
  c=""; read -r c < "$ST/clock"
  printf '%s' "$(( c + $1 ))" > "$SIM_DIR/$SIM_ME.tmp" && mv -f "$SIM_DIR/$SIM_ME.tmp" "$SIM_DIR/$SIM_ME.wake"
  # Bounded by the hang ceiling, so a simulation that never wakes this run stops it rather than
  # leaving it waiting past the suite (claude-config#4481).
  hang_wait '[ ! -e "$SIM_DIR/$SIM_ME.wake" ]' 0.01 || { echo "run $SIM_ME was never woken from its mark" >> "$SIM_DIR/said"; kill -TERM "$$"; exit 1; }
  { [ -e "$SIM_DIR/stop" ] || [ -e "$SIM_DIR/$SIM_ME.quit" ]; } && { kill -TERM "$$"; exit 0; }
  exit 0
) }
export -f sim_sleep hang_wait
export SIM_DIR HANG_S
# Each run is given the defaults (a base look of 60s growing to 180s, four looks a minute: settings,
# not measured), and a line budget the simulation never reaches, since its line stands still between
# the two runs that leave it. The runs are this shell's children, kept in SIM_PIDS and reaped by
# sim_run's wait once it has stopped them; nothing is printed between their start and that wait, so
# whatever a run says goes to its own file, and what the simulation itself says to SIM_DIR/said.
SIM_PIDS=""
sim_start(){ # sim_start <pr>: starts a run, then waits until it first sleeps
  ( export MWR_POLL_SECONDS=60 MWR_POLL_MAX_SECONDS=180 GH_POLL_PER_MINUTE=4 MWR_LINE_SECONDS=100000
    cd "$REPO" && SIM_ME="$1" MWR_SLEEP=sim_sleep PATH="$SIMBIN:$PATH" bash "$HELPER" "$1" --squash > "$SIM_DIR/$1.out" 2>&1
    echo "$?" > "$SIM_DIR/$1.rc" ) &
  SIM_PIDS="$SIM_PIDS $!"
  hang_wait "[ -e '$SIM_DIR/$1.wake' ] || [ -e '$SIM_DIR/$1.rc' ]" 0.01 || echo "run $1 never slept" >> "$SIM_DIR/said"
}
# sim_asleep <pr>...: every run still going is asleep, and sim_min is the earliest any of them wakes
# (empty once every run has ended).
sim_asleep(){
  local m w; sim_min=""
  for m in "$@"; do
    [ -e "$SIM_DIR/$m.rc" ] && continue
    [ -e "$SIM_DIR/$m.wake" ] || return 1
    w=""; read -r w < "$SIM_DIR/$m.wake"
    { [ -z "$sim_min" ] || [ "$w" -lt "$sim_min" ]; } && sim_min="$w"
  done
  return 0
}
# sim_run <seconds> <pr>...: runs them all until the clock reaches the seconds given, then stops and
# reaps them. SIM_QUIT lists <pr>@<seconds in>: that run is stopped once the clock would pass that
# time, leaving the line.
sim_run(){
  local t0 end m w q quit p; t0="$(cat "$ST/clock")"; end=$(( t0 + $1 )); shift
  while :; do
    hang_wait "sim_asleep $*" 0.01 || { echo "the runs never all slept at $(cat "$ST/clock")" >> "$SIM_DIR/said"; break; }
    [ -n "$sim_min" ] && [ "$sim_min" -lt "$end" ] || break
    quit=""
    for q in ${SIM_QUIT:-}; do
      [ -e "$SIM_DIR/${q%@*}.quit" ] || [ "$sim_min" -lt $(( t0 + ${q#*@} )) ] || { quit="${q%@*}"; break; }
    done
    if [ -n "$quit" ]; then
      : > "$SIM_DIR/$quit.quit"; rm -f "$SIM_DIR/$quit.wake"; continue
    fi
    printf '%s' "$sim_min" > "$ST/clock"
    # The runs due now wake ONE at a time, in the order they are listed, each left to run until it
    # sleeps again or ends before the next is woken (claude-config#2745). Woken together, as they
    # were, the order they reached the session's looks and the queue was the machine's scheduling,
    # not the clock: at a minute where the holder and runs not yet in line all woke, whichever ran
    # first took the minute's looks. sim_case below runs both orders, the holder first and last.
    for m in "$@"; do
      [ -e "$SIM_DIR/$m.wake" ] || continue
      w=""; read -r w < "$SIM_DIR/$m.wake"
      [ "$w" -gt "$sim_min" ] && continue
      rm -f "$SIM_DIR/$m.wake"
      hang_wait "[ -e '$SIM_DIR/$m.wake' ] || [ -e '$SIM_DIR/$m.rc' ]" 0.01 || { echo "run $m never slept again at $sim_min" >> "$SIM_DIR/said"; break 2; }
    done
  done
  : > "$SIM_DIR/stop"; rm -f "$SIM_DIR"/*.wake
  for p in $SIM_PIDS; do wait "$p"; done
  SIM_PIDS=""
}
# sim_case <how they wake> <pr>...: one simulation, with the runs due at the same moment woken in the
# order given. It runs twice: the holder woken first, and the holder woken LAST, behind runs whose
# first look comes before they know they are in line (claude-config#2749). Woken last, the helper of
# #2740 made the holder wait on the cap once, at 60s (measured 2026-11-11): each of those first looks
# took one of the minute's four, and none was left for it.
LINE_PRS="21 22 23 24 25 26 27 28"
sim_case(){
  local how="$1" sim_out holder holder_looks holder_gaps line_looks p; shift
  fresh "$OLD" 0 "$PENDING"; rm -rf "$SIM_DIR"; mkdir -p "$SIM_DIR"
  sim_start 7
  for p in $LINE_PRS; do sim_start "$p"; done
  SIM_QUIT="21@600 22@1200" sim_run 1800 "$@"
  sim_out="$(cat "$SIM_DIR/said" 2>/dev/null)"
  holder="$(cat "$SIM_DIR/7.out")"
  holder_looks="$(awk '$2 == 7 { print $1 }' "$ST/sim-views")"
  holder_gaps="$(printf '%s\n' "$holder_looks" | awk 'NR > 1 { print $1 - p } { p = $1 }' | sort -n | tr '\n' ' ' | sed 's/ $//')"
  line_looks="$(awk '$2 != 7' "$ST/sim-views" | wc -l | tr -d ' ')"
  echo "#2715 measured, $how: the holder's gaps between looks (s): $holder_gaps; its waits on the session's cap: $(grep -c 'to look at GitHub again' <<<"$holder"); reads by the 8 in line: $line_looks"
  check_eq "#2715 $how: the simulation ran its whole 30 minutes" "" "$sim_out"
  check "#2715 $how: the holder held the turn" "Took the turn to merge in acme/widget" "$holder"
  check_eq "#2715 $how: every run in line took a place behind it" "8" "$(grep -l 'waiting for its turn to merge in acme/widget, which #7 holds' "$SIM_DIR"/2?.out | wc -l | tr -d ' ')"
  check_not "#2715 $how: the holder never waited on the session's cap with eight runs in line behind it" "to look at GitHub again" "$holder"
  check "#2749 $how: a run not yet in line waited rather than take the holder's last look of a minute" "and #7 holds the turn to merge in acme/widget, so a run not yet in line behind it leaves it the last of the minute's looks (GH_POLL_PER_MINUTE)." "$(cat "$SIM_DIR"/2?.out)"
  # Woken last, the runs in line due with the holder (three of them, at 12m) look before it and fit
  # in the three looks they may take, so none waits (measured 2026-11-11); woken first, the third
  # finds the holder's look taken and waits. Either way the runs not yet in line wait, checked above.
  [ "$how" = "holder woken last" ] || check "#2715 $how: while a run in line waited rather than take the last look of a minute" "a run waiting for its turn leaves the last of the minute's looks (GH_POLL_PER_MINUTE) to the runs holding one" "$(cat "$SIM_DIR"/2?.out)"
  check_eq "#2715 $how: the holder looked the whole 30 minutes, at least once every three minutes" "yes" "$( [ "$(printf '%s\n' "$holder_looks" | grep -c .)" -ge 10 ] && echo yes || echo no)"
  check_eq "#2715 $how: the holder looked at its own pace, never more than its 180s ceiling apart" "yes" "$( [ "$(printf '%s\n' "$holder_looks" | awk 'NR > 1 && $1 - p > 180 { bad = 1 } { p = $1 } END { print bad + 0 }')" = 0 ] && echo yes || echo no)"
  check_eq "#2715 $how: the eight in line read GitHub at most once each every ten minutes (8 x 4 looks in 30 minutes)" "yes" "$( [ "$line_looks" -le 32 ] && echo yes || echo no)"
  check_eq "#2715 $how: no run in line merged out of its turn" "0" "$(count gh-calls 'pr merge')"
  check_eq "#2715 $how: every run in line was still waiting for its turn when the simulation ended" "" "$(for p in $LINE_PRS; do grep -q "It is #$p's turn\|Took the turn" "$SIM_DIR/$p.out" && printf '%s ' "$p"; done)"
}
# shellcheck disable=SC2086
sim_case "holder woken first" 7 $LINE_PRS
# shellcheck disable=SC2086
sim_case "holder woken last" $LINE_PRS 7

# =================================================================================================
# 34. A repository the merge line is not switched on for merges exactly as it did (claude-config#4770,
#     the plan's rule R8). The line (testing a pull request ahead of its turn, lib/merge-ahead.sh) is
#     switched on per repository by a file on its default branch, and this is the recorded calls test
#     for every repository that has none: one whole merge (behind, updated, its checks and review
#     waited for, merged, its branch deleted) must ask GitHub exactly what it asked before the line
#     existed, apart from the one read of the switch.
#
#     merge-when-ready-fixtures/line-off-gh-calls.txt is that merge's gh call log in this same world
#     with no line, the read back after the merge naming mergeCommit and mergedAt as it does in every
#     repository. When a change means to alter what a merge asks GitHub, the failure below prints the
#     difference, and the fixture is edited to match it.
#
#     THE TEN WAYS THE SWITCH CALL CAN FAIL (claude-config#4839), each held against that recorded
#     merge and each named where its case is, by r8_way: GitHub has no switch file (a 404), GitHub
#     answers with a server error, GitHub never answers the read, the file is not a switch, the OFF
#     file is there, a breaker stands, and the line's script is missing, crashes, never answers or
#     answers what cannot be read. The section ends by checking that each of the ten was held and
#     merged as the recorded merge did, so a case that is dropped, or stops merging so, is named.
# =================================================================================================
R8_TODAY="$DIR/merge-when-ready-fixtures/line-off-gh-calls.txt"
SWITCH_READ='api repos/acme/widget/contents/.claude/merge-ahead.json -H Accept: application/vnd.github.raw'
SWEEP_READ='api repos/acme/widget/git/matching-refs/heads/merge-line/?per_page=100'
LINE_ON_SAID='The merge line (lib/merge-ahead.sh) is switched on for acme/widget.'
# The fixture is a whole merge, never an error state or an empty file kept as the baseline.
check_eq "#4770 R8 control: the recorded log is one whole merge, 21 calls" "21" "$(grep -c . "$R8_TODAY" 2>/dev/null)"
check_eq "#4770 R8 control: it holds the update, the merge and the branch's deletion" "1 1 1" "$(grep -c '^pr update-branch 7' "$R8_TODAY") $(grep -c '^pr merge 7 .* --match-head-commit' "$R8_TODAY") $(grep -c '^api -X DELETE repos/acme/widget/git/refs/heads/feat/x$' "$R8_TODAY")"
check_eq "#4770 R8 control: and no read of the switch or of the line's branches" "0" "$(grep -c -e 'merge-ahead.json' -e 'merge-line/' "$R8_TODAY")"
r8_world(){
  fresh "$OLD" 4 "$GREEN"
  printf '%s\n' "$NEW" > "$ST/next-heads"
  printf '%s\n%s\n' ":" "printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
  printf '3\n0\n' > "$ST/review-answers"
}
r8_run(){ out="$(run 7 --squash --delete-branch)"; rc=$?; }
# The difference between the recorded log and this run's, with every read of the switch taken out.
r8_diff(){ grep -v -x -F -- "$SWITCH_READ" "$ST/gh-calls" | diff "$R8_TODAY" - 2>&1; }
r8_reads(){ grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls"; }
r8_same(){   # r8_same <the case> <the reads of the switch it makes>
  check_eq "#4770 R8 $1: the merge lands and its branch is deleted" "0" "$rc"
  check "#4770 R8 $1: merged at the updated head" "Merged #7 in acme/widget at ${NEW:0:7}. Deleted its branch feat/x." "$out"
  check_eq "#4770 R8 $1: GitHub is asked exactly what the recorded merge asked" "" "$(r8_diff)"
  check_eq "#4770 R8 $1: with $2 read(s) of the switch" "$2" "$(r8_reads)"
  check_not "#4770 R8 $1: the line is never said to be on" "$LINE_ON_SAID" "$out"
  check_eq "#4770 R8 $1: nothing is written to the merged ledger" "no" "$([ -e "$MWR_LINE_DIR/acme/widget/merged.jsonl" ] && echo yes || echo no)"
}
R8_WAYS='switch-not-found server-error timeout malformed-file off-file open-breaker script-missing script-crashing script-hanging unparsable-answer'
r8_held=""
# r8_way <one of the ten ways> <the case> <the reads of the switch it makes>: r8_same for a case that
# is one of the ten, which is counted as held only when every check of it passed.
r8_way(){
  local failed_before="$fail"
  case " $R8_WAYS " in *" $1 "*) ;; *) bad "#4839 R8 $2: '$1' is not one of the ten ways" ;; esac
  r8_same "$2" "$3"
  [ "$fail" -ne "$failed_before" ] || r8_held="$r8_held $1"
}
# How the helper recorded the read of the switch a case made: clean, absent or failed.
r8_read_as(){ grep '^last-read ' "$MWR_LINE_DIR/acme/widget/switch" 2>/dev/null | cut -d ' ' -f 2; }
# Stand ins for the line's script, each logging the subcommand it was run for.
LS="$WORKDIR/line-scripts"; mkdir -p "$LS"
ls_make(){ printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${1:-}" >> "$ST/line-script-runs"\n%s\n' "$2" > "$LS/$1.sh"; }
ls_make crash 'echo "boom: a simulated crash" >&2; exit 7'
ls_make garbage 'echo hello'
ls_make two-lines 'echo "enabled: on switched-on read=clean calls=1"; echo "enabled: on switched-on read=clean calls=1"'
ls_make odd-verdict 'echo "enabled: perhaps later read=clean calls=1"'
# Never answers: it reads a pipe nothing writes to, which the case that runs it makes, until the
# helper's bound stops it.
ls_make hang 'read -r _ < "$ST/never-written"'
ls_make answers-then-crashes "bash '$DIR/lib/merge-ahead.sh' \"\$@\"; exit 9"
ls_make sweep-crashes "[ \"\$1\" = sweep ] && exit 3; exec bash '$DIR/lib/merge-ahead.sh' \"\$@\""
ls_make record-crashes "[ \"\$1\" = record-merge ] && exit 3; exec bash '$DIR/lib/merge-ahead.sh' \"\$@\""
ls_runs(){ grep -c . "$ST/line-script-runs" 2>/dev/null || true; }
switch_on(){ printf '{"enabled": true}\n' > "$ST/switch"; }

# No switch file, as in every repository today: GitHub answers 404.
r8_world; r8_run
r8_way switch-not-found "no switch" 1
check_not "#4770 R8 no switch: the run says nothing of the line" "merge line" "$out"
check_eq "#4839 R8 no switch: the read is recorded as a file that is not there" "absent" "$(r8_read_as)"
# The switch says off.
r8_world; printf '{"enabled": false}\n' > "$ST/switch"; r8_run
r8_same "a switch that says off" 1
# The switch cannot be read, which is off and not a fault.
r8_world; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"; r8_run
r8_way server-error "a switch GitHub will not give" 1
check_not "#4770 R8 a switch GitHub will not give: that is not a fault of the script" "faulted" "$out"
check_eq "#4839 R8 a switch GitHub will not give: the read is recorded as failed" "failed" "$(r8_read_as)"
# A file that is not a switch.
r8_world; printf 'enabled: yes\n' > "$ST/switch"; r8_run
r8_way malformed-file "a file that is not a switch" 1
check_eq "#4839 R8 a file that is not a switch: the read is recorded as failed" "failed" "$(r8_read_as)"
# GitHub never answers the read of the switch: the line's own script waits on it until the helper's
# bound stops both, which is a fault, and the run goes on. The bound is on the real clock, so the
# case is run again with a longer one until the read was in flight when the bound ran out: a bound
# that ran out before the script reached GitHub measures the script never answering, below, not this.
for r8_bound in 2 8 32; do
  r8_world; switch_on; fifo_gate_make "$ST/switch-hangs"
  out="$(MWR_LINE_TIMEOUT_SECONDS="$r8_bound" run 7 --squash --delete-branch)"; rc=$?
  [ ! -s "$ST/switch-hung-pid" ] || break
done
r8_hung="$(cat "$ST/switch-hung-pid" 2>/dev/null)"
check_eq "#4839 R8 a read of the switch GitHub never answers: the read was waiting on GitHub when the bound ran out" "yes" "$([ -n "$r8_hung" ] && echo yes || echo no)"
r8_way timeout "a read of the switch GitHub never answers" 1
check "#4839 R8 a read of the switch GitHub never answers: said as a fault, with the bound" "The merge line's script faulted (enabled did not answer within ${r8_bound}s and was stopped)" "$out"
# The read left waiting is the script's child, and is stopped with it.
if [ -n "$r8_hung" ] && hang_wait '! kill -0 "$r8_hung" 2>/dev/null'; then ok
else bad "#4839 R8 a read of the switch GitHub never answers: the read left waiting (process ${r8_hung:-not known}) was not stopped with the script"; fi
# Each case below is in a repository whose switch says on, so only the thing named turns it off.
r8_world; switch_on; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/OFF"; r8_run
r8_way off-file "the OFF file on this Mac" 0
check "#4770 R8 the OFF file on this Mac: every run it turns off says where the file is and how to end it" "The merge line (lib/merge-ahead.sh) is off on this Mac for every repository, because the file $MWR_LINE_DIR/OFF is there. Remove that file to have each repository's own switch asked again." "$out"
r8_world; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'until %s\nsince 999000\nwhy enabled exited 7\n' "$(( 1000000 + 3600 ))" > "$MWR_LINE_DIR/acme/widget/breaker"; r8_run
r8_way open-breaker "the breaker" 0
check "#4770 R8 the breaker: said at the start of the run, with when it ends in Eastern time and why" "The merge line (lib/merge-ahead.sh) is off for acme/widget on this Mac until 1970-01-12 9:46 AM ET. Its breaker file records this reason: enabled exited 7." "$out"
check_eq "#4770 R8 the breaker: said before anything else the run says" "1" "$(printf '%s\n' "$out" | grep -n 'is off for acme/widget on this Mac until' | cut -d: -f1)"
r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$WORKDIR/no-such-script.sh" run 7 --squash --delete-branch)"; rc=$?
r8_way script-missing "the line's script missing" 0
check "#4770 R8 the line's script missing: said as a fault" "The merge line's script faulted ($WORKDIR/no-such-script.sh is missing), so this run merges as it would without the line (fault 1 of 3 running in acme/widget)." "$out"
r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash --delete-branch)"; rc=$?
r8_way script-crashing "the line's script crashing" 0
check "#4770 R8 the line's script crashing: said with its exit and what it printed for a person" "The merge line's script faulted (enabled exited 7: boom: a simulated crash)" "$out"
check_eq "#4770 R8 the line's script crashing: it is not run again in that run" "1" "$(ls_runs)"
r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$LS/answers-then-crashes.sh" run 7 --squash --delete-branch)"; rc=$?
r8_same "the line's script crashing after it read the switch" 1
for bad_script in garbage two-lines odd-verdict; do
  r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$LS/$bad_script.sh" run 7 --squash --delete-branch)"; rc=$?
  r8_way unparsable-answer "an answer that cannot be read ($bad_script)" 0
  check "#4770 R8 an answer that cannot be read ($bad_script): said as a fault" "The merge line's script faulted (enabled " "$out"
done
# A script that never answers is stopped at its bound, a second here, and the run goes on.
r8_world; switch_on; fifo_gate_make "$ST/never-written"
out="$(MWR_LINE_SCRIPT="$LS/hang.sh" MWR_LINE_TIMEOUT_SECONDS=1 run 7 --squash --delete-branch)"; rc=$?
r8_way script-hanging "the line's script never answering" 0
check "#4770 R8 the line's script never answering: said as a fault, with the bound" "The merge line's script faulted (enabled did not answer within 1s and was stopped)" "$out"
# THE CONTROL: with the switch on, the same comparison fails, on the one read the line then makes.
r8_world; switch_on; r8_run
check_eq "#4770 R8 control: with the switch on the merge still lands" "0" "$rc"
check "#4770 R8 control: with the switch on the run says so" "$LINE_ON_SAID" "$out"
check_eq "#4770 R8 control: with the switch on the comparison fails, on the read of the line's branches and nothing else" "> $SWEEP_READ" "$(r8_diff | grep '^[<>]')"
check_eq "#4770 R8 control: one read of the switch" "1" "$(r8_reads)"
# Each of the ten ways was held against the recorded merge, and merged as it did.
# shellcheck disable=SC2086 # each list is words
check_eq "#4839 R8 each of the ten ways the switch call can fail merged exactly as the recorded merge" \
  "$(printf '%s\n' $R8_WAYS | sort | paste -sd ' ' -)" "$(printf '%s\n' $r8_held | sort -u | paste -sd ' ' -)"

# =================================================================================================
# 35. The switch on, the breaker and what is recorded (claude-config#4770). With the switch on the
#     run says so, lists the branches under merge-line/ once and records its merge in this Mac's
#     ledger. A fault of the line's script (a non zero exit, no answer inside its bound, or a line
#     that is not its answer) never changes what merges: the run goes on as it would without the
#     line. Three faults running of one subcommand in one repository write a breaker that keeps
#     the script from being run there for 24 hours (a setting, not measured), said at the start of every run and noted in
#     the issue spool once.
# =================================================================================================
LEDGER="$MWR_LINE_DIR/acme/widget/merged.jsonl"
BREAKER="$MWR_LINE_DIR/acme/widget/breaker"
spool(){ cat "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null; }
# A fresh pull request in the same repository on this Mac: GitHub's state and the clock start again,
# and the line's state and the spool are kept, as they are between two runs.
again(){
  local keep="$WORKDIR/keep"
  rm -rf "$keep"; mkdir -p "$keep"
  [ ! -d "$MWR_LINE_DIR" ] || mv "$MWR_LINE_DIR" "$keep/line"
  [ ! -d "$CLAUDE_ISSUE_SPOOL_DIR" ] || mv "$CLAUDE_ISSUE_SPOOL_DIR" "$keep/spool"
  fresh "$OLD" 0 "$GREEN"
  [ ! -d "$keep/line" ] || mv "$keep/line" "$MWR_LINE_DIR"
  [ ! -d "$keep/spool" ] || mv "$keep/spool" "$CLAUDE_ISSUE_SPOOL_DIR"
}
# On: said, swept, and the merge recorded with the commit GitHub gave in the read back.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(run 7 --squash)"; rc=$?
check_eq "#4770 with the switch on the merge lands" "0" "$rc"
check "#4770 with the switch on the run says so" "$LINE_ON_SAID" "$out"
check_eq "#4770 the merge is recorded in this Mac's ledger with its merge commit, from the read back" \
  "{\"v\":1,\"repo\":\"acme/widget\",\"pr\":7,\"head\":\"$OLD\",\"sha\":\"4444444444444444444444444444444444444444\",\"merged_at\":\"2026-12-09T03:15:20Z\",\"recorded\":$(cat "$ST/clock")}" "$(cat "$LEDGER" 2>/dev/null)"
check_eq "#4770 the ledger costs no read of its own: one read back after the merge" "1" "$(count gh-calls '^pr view 7 --repo acme/widget --json state,headRefOid')"
check_eq "#4770 the branches under merge-line/ are listed once" "1" "$(grep -c -x -F -- "$SWEEP_READ" "$ST/gh-calls")"
check_not "#4770 a clean sweep says nothing" "under merge-line/" "$out"
check_eq "#4770 nothing is noted in the issue spool by a run with no fault" "" "$(spool)"
# A merge commit GitHub had not given yet is recorded as none.
fresh "$OLD" 0 "$GREEN"; switch_on; printf none > "$ST/merge-commit"
out="$(run 7 --squash)"; rc=$?
check_eq "#4770 a merge whose commit GitHub did not give is recorded without one" "0|null" "$rc|$(jq -r '.sha | tojson' "$LEDGER" 2>/dev/null)"
# A branch left under merge-line/ whose commit cannot be read is said as left in place, and nothing
# is deleted (claude-config#4772: the sweep deletes another Mac's branch only by its commit's age).
fresh "$OLD" 0 "$GREEN"; switch_on; printf '[{"ref":"refs/heads/merge-line/9-on-8"}]' > "$ST/line-refs"
out="$(run 7 --squash)"; rc=$?
check "#4772 a branch under merge-line/ the sweep could not read is said as left in place" "The merge line's sweep in acme/widget could not read 1 branch or run under merge-line/, so it was left in place." "$out"
check_eq "#4770 and nothing is deleted" "0|0" "$rc|$(count gh-calls '-X DELETE')"
fresh "$OLD" 0 "$GREEN"; switch_on; printf 'gh: Server Error (HTTP 502)' > "$ST/line-refs-down"
out="$(run 7 --squash)"; rc=$?
check "#4770 a list of those branches GitHub will not give is said as not known, never as none" "The merge line could not list the branches under merge-line/ in acme/widget, so whether one was left behind is not known." "$out"
check_eq "#4770 and is no fault: the merge is still recorded" "0|1" "$rc|$(grep -c . "$LEDGER" 2>/dev/null)"
# The switch is read as the account the run merges as.
fresh "$OLD" 0 "$GREEN"; switch_on; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#4770 the switch is read as the account that merges" "0|writer" "$rc|$(cat "$ST/switch-asked" 2>/dev/null)"
# A fault after the switch read on turns the line off for the rest of the run.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/sweep-crashes.sh" run 7 --squash)"; rc=$?
check "#4770 a fault in the sweep is said" "The merge line's script faulted (sweep exited 3)" "$out"
check_eq "#4770 and the run merges without the line: nothing recorded, the script not run again" "0|no|2" "$rc|$([ -e "$LEDGER" ] && echo yes || echo no)|$(ls_runs)"
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/record-crashes.sh" run 7 --squash)"; rc=$?
check "#4770 a fault recording the merge is said" "The merge line's script faulted (record-merge exited 3)" "$out"
check "#4770 and the merge it could not record still landed, with exit 0" "Merged #7 in acme/widget at ${OLD:0:7}|0" "$(printf '%s\n' "$out" | grep -o 'Merged #7 in acme/widget at [0-9a-f]*')|$rc"

# Three faults running of one subcommand write the breaker.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
check "#4770 the first fault is counted" "(fault 1 of 3 running in acme/widget)" "$out"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
check "#4770 the second fault is counted" "(fault 2 of 3 running in acme/widget)" "$out"
check_eq "#4770 two faults write no breaker" "no" "$([ -e "$BREAKER" ] && echo yes || echo no)"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"; rc=$?
BREAKER_SAID="The merge line (lib/merge-ahead.sh) is off for acme/widget on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records this reason: enabled exited 7: boom: a simulated crash."
check "#4770 the third fault running writes the breaker and says so" "$BREAKER_SAID" "$out"
check_eq "#4770 the breaker ends 24 hours after the third fault" "until $(( 1000000 + 86400 ))" "$(grep '^until ' "$BREAKER" 2>/dev/null)"
check_eq "#4770 the run that wrote it still merged" "0" "$rc"
check "#4770 the breaker is noted in the issue spool" "turned the merge line off for acme/widget on this Mac until 1970-01-13 8:46 AM ET" "$(spool)"
check_eq "#4770 once" "1" "$(spool | grep -c 'turned the merge line off')"
# Every run in that repository says the breaker at its start, and the script is not run.
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"; rc=$?
check "#4770 a run under the breaker says it" "$BREAKER_SAID" "$out"
check_eq "#4770 a run under the breaker never runs the line's script, and merges" "0||0" "$rc|$(ls_runs)|$(grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls")"
check_eq "#4770 and notes nothing more in the issue spool" "1" "$(spool | grep -c 'turned the merge line off')"
# Once its 24 hours (a setting, not measured) are over the breaker is removed and the switch is asked again.
again; switch_on; printf '%s' "$(( 1000000 + 86400 ))" > "$ST/clock"
out="$(run 7 --squash)"; rc=$?
check "#4770 a breaker past its end is said as ended" "The merge line's breaker for acme/widget ended at 1970-01-13 8:46 AM ET, so its switch is asked again." "$out"
check "#4770 and the line is on again" "$LINE_ON_SAID" "$out"
check_eq "#4770 and the breaker is gone" "0|no" "$rc|$([ -e "$BREAKER" ] && echo yes || echo no)"
# A second before its end it still holds.
again; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'until %s\nsince 1000000\nwhy x\n' "$(( 1000000 + 86400 ))" > "$BREAKER"; printf '%s' "$(( 1000000 + 86399 ))" > "$ST/clock"
out="$(run 7 --squash)"; rc=$?
check "#4770 a breaker a second from its end still holds: the run says it, with its end and its reason" "The merge line (lib/merge-ahead.sh) is off for acme/widget on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records this reason: x." "$out"
check_eq "#4770 a breaker a second from its end still holds: the merge lands, the breaker is left as it was and the switch is not read" "0|until $(( 1000000 + 86400 ))|since 1000000|why x|0" \
  "$rc|$(paste -sd '|' "$BREAKER" 2>/dev/null)|$(grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls")"
check_not "#4770 a breaker a second from its end still holds: the line is not on" "$LINE_ON_SAID" "$out"
# A breaker written again from one that could not be read was written by no fault of the script, so
# a run under it says the reason its file records and nothing the file does not hold.
again; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'until %s\nsince 1000000\nwhy the breaker found there could not be read\n' "$(( 1000000 + 86400 ))" > "$BREAKER"; printf '%s' "$(( 1000000 + 86399 ))" > "$ST/clock"
out="$(run 7 --squash)"
check "#4839 a run under a breaker written again from an unreadable one says the reason its file records" "on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records this reason: the breaker found there could not be read. Until then" "$out"
check_not "#4839 and does not say the script faulted" "faulted" "$out"
again; switch_on; printf 'until %s\nsince 1000000\n' "$(( 1000000 + 86400 ))" > "$BREAKER"
out="$(run 7 --squash)"
check "#4839 a run under a breaker whose file holds no reason says it records none" "on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records no reason. Until then" "$out"
# A breaker that cannot be read is never read as none and never lasts for ever: it is written again.
for broken in 'garbage' 'until soon' "until $(( 1000000 + 86400 * 30 ))" ''; do
  again; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf '%s\n' "$broken" > "$BREAKER"
  out="$(run 7 --squash)"; rc=$?
  check "#4770 a breaker that cannot be believed ($broken) is written again, to end in 24 hours" "could not be read as a breaker ending within 24 hours, so it was written again and ends at 1970-01-13 8:46 AM ET" "$out"
  check_eq "#4770 a breaker that cannot be believed ($broken): the line stays off and the merge lands" "0|until $(( 1000000 + 86400 ))|0" "$rc|$(grep '^until ' "$BREAKER" 2>/dev/null)|$(grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls")"
done
# An answer between two faults ends the run of faults.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
again; switch_on
out="$(run 7 --squash)"
check "#4770 an answer after two faults: the line is on" "$LINE_ON_SAID" "$out"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
check "#4770 and the next fault is the first of a new run of them" "(fault 1 of 3 running in acme/widget)" "$out"
check_eq "#4770 so no breaker is written" "no" "$([ -e "$BREAKER" ] && echo yes || echo no)"
# A subcommand that faults on every run reaches the breaker, though the switch's own read answers in
# each of those runs. Ten runs each: the third writes the breaker, and the seven after it run nothing.
for part in sweep record; do
  case "$part" in sweep) each=2; sub=sweep ;; *) each=3; sub=record-merge ;; esac
  fresh "$OLD" 0 "$GREEN"; switch_on; trail=""; third=""
  for n in 1 2 3 4 5 6 7 8 9 10; do
    [ "$n" -eq 1 ] || { again; switch_on; }
    out="$(MWR_LINE_SCRIPT="$LS/$part-crashes.sh" run 7 --squash)"; rc=$?
    trail="$trail $rc:$(ls_runs)"
    [ "$n" -ne 3 ] || third="$out"
  done
  check_eq "#4770 a $sub that faults on every run: each of ten runs merges, and the script is not run after the third" " 0:$each 0:$each 0:$each 0: 0: 0: 0: 0: 0: 0:" "$trail"
  check "#4770 a $sub that faults on every run: the third fault is counted as the third" "The merge line's script faulted ($sub exited 3), so this run merges as it would without the line (fault 3 of 3 running in acme/widget)." "$third"
  check_eq "#4770 a $sub that faults on every run: the breaker is written, naming it" "why $sub exited 3" "$(grep '^why ' "$BREAKER" 2>/dev/null)"
  check "#4770 a $sub that faults on every run: the tenth run says the breaker" "Its breaker file records this reason: $sub exited 3." "$out"
  check_eq "#4770 a $sub that faults on every run: noted in the issue spool, once" "1" "$(spool | grep -c 'turned the merge line off')"
done

# The switch's reads are recorded: three failed reads running, in a repository whose last clean
# answer was on, are noted in the issue spool, once. A failed read is not a 404 or a clean answer.
SWITCH_REC="$MWR_LINE_DIR/acme/widget/switch"
LOST='could not read the merge line'"'"'s switch (.claude/merge-ahead.json) in acme/widget 3 times running'
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(run 7 --squash)"
check_eq "#4770 a clean read of the switch is recorded with its answer" "last-clean on|failed 0" "$(grep '^last-clean ' "$SWITCH_REC" 2>/dev/null)|$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)"
for n in 1 2; do
  again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
  out="$(run 7 --squash)"
  check "#4770 failed read $n of a switch that was on is said in the run" "The merge line's switch in acme/widget (.claude/merge-ahead.json) could not be read (unreadable), and it was on when last read, so the line is off for this run." "$out"
done
check_eq "#4770 two failed reads are counted and note nothing" "failed 2|0" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)|$(spool | grep -c "$LOST")"
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#4770 the third failed read running of a switch that was on is noted in the issue spool, and the merge lands" "0|1" "$rc|$(spool | grep -c "$LOST")"
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
out="$(run 7 --squash)"
check_eq "#4770 a fourth is not noted again" "failed 4|1" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)|$(spool | grep -c "$LOST")"
again; switch_on
out="$(run 7 --squash)"
check_eq "#4770 a clean read ends the run of failed reads" "failed 0" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)"
# A 404 is an answer: it ends a run of failed reads and is never counted as one.
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"; out="$(run 7 --squash)"
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"; out="$(run 7 --squash)"
again; out="$(run 7 --squash)"
check_eq "#4770 a 404 ends a run of failed reads, and leaves the last clean answer as it was" "last-clean on|failed 0" "$(grep '^last-clean ' "$SWITCH_REC" 2>/dev/null)|$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)"
# A repository never switched on: failed reads are counted, and nothing is said or noted.
fresh "$OLD" 0 "$GREEN"
for n in 1 2 3 4; do
  again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
  out="$(run 7 --squash)"
done
check_eq "#4770 failed reads in a repository never switched on are counted and note nothing" "failed 4|0" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)|$(spool | grep -c .)"
check_not "#4770 and the run says nothing of the line" "merge line" "$out"

# =================================================================================================
# 36. A branch under merge-line/ is never merged (claude-config#4770). The line keeps the code it
#     tests ahead of its turn on branches of that name, which hold other pull requests' code
#     combined, so a pull request from one is refused at the first look, before any gate, update or
#     wait, whether or not the line is switched on.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"; printf 'merge-line/7-on-6' > "$ST/head-ref"
out="$(run 7 --squash --delete-branch)"; rc=$?
check_eq "#4770 a pull request whose branch is under merge-line/ is refused" "1" "$rc"
check "#4770 saying which branch and why" "Stopped: #7's branch merge-line/7-on-6 is under merge-line/, where the merge line keeps the code it tests ahead of its turn, and a branch there is never merged. Nothing was merged." "$out"
check_eq "#4770 nothing is merged, updated or deleted" "0 0 0" "$(count gh-calls 'pr merge') $(count gh-calls 'pr update-branch') $(count gh-calls '-X DELETE')"
check_eq "#4770 it is refused at the first look: one read of the pull request and nothing after it" "1" "$(grep -c . "$ST/gh-calls")"
check_eq "#4770 and before any gate is asked" "" "$(cat "$ST"/*-gate-payloads 2>/dev/null)"
# A name that only holds the words is not under the prefix: the run goes on past the first look, to
# the reads every run makes (this world answers for no branch of that name, so it stops there).
fresh "$OLD" 0 "$GREEN"; printf 'feat/merge-line/x' > "$ST/head-ref"
out="$(run 7 --squash)"; rc=$?
check_not "#4770 a branch that only holds merge-line/ further in is not refused for it" "is under merge-line/" "$out"
[ "$(grep -c . "$ST/gh-calls")" -gt 1 ] && ok || bad "#4770 a branch that only holds merge-line/ further in is read past the first look ($(grep -c . "$ST/gh-calls") call(s))"

# =================================================================================================
# 37. The ahead test at depth 2, wired in (claude-config#4772). The run next behind the one holding
#     the turn asks the line's script to test its pull request on top of the holder's, while it
#     waits: at its looks at GitHub, and at once when the holder says it has brought its head up to
#     date (its hint). Once it takes the turn it asks how that test stands; once its own head's
#     runs have finished it asks whether they stood on it. Every one of those is a child process
#     call of the line's script, made only with the switch on, so these cases answer each from a
#     stand in and check what the helper does with the answer. What the script itself does is
#     test-merge-ahead-line.sh's.
# =================================================================================================
# The stand in answers a subcommand from ls-<subcommand> in the world, one line a call and its last
# line again once they run out, and runs the real script for any subcommand with no answers. Every
# call's arguments go to line-args.
cat > "$LS/answers.sh" <<EOS
#!/usr/bin/env bash
sub="\${1:-}"
printf '%s\n' "\$*" >> "\$ST/line-args"
f="\$ST/ls-\$sub"
if [ -f "\$f" ]; then
  n=\$(( \$(cat "\$f.n" 2>/dev/null || echo 0) + 1 )); printf '%s' "\$n" > "\$f.n"
  l="\$(sed -n "\${n}p" "\$f")"; [ -n "\$l" ] || l="\$(tail -n 1 "\$f")"
  printf '%s: %s\n' "\$sub" "\$l"; exit 0
fi
exec bash '$DIR/lib/merge-ahead.sh' "\$@"
EOS
AL="$LS/answers.sh"
AURL="https://github.com/acme/widget/actions/runs/501"
TIMINGS="$MWR_TIMINGS_DIR/acme/widget.jsonl"
args_of(){ grep "^$1 " "$ST/line-args" 2>/dev/null; }
line_of(){ jq -r '.line // "none"' "$TIMINGS" 2>/dev/null | tail -n 1; }
# #9's run holds the turn and #7's waits next behind it. Each sleep runs this step: the first has #9
# say its head is up to date, the second has #9 merge and leave, and once #7 is updated its new
# head's checks go green.
ahead_world(){
  fresh "$OLD" 4 "$GREEN"; switch_on
  printf '%s\n' "$NEW" > "$ST/next-heads"
  printf '3\n0\n' > "$ST/review-answers"
  "$BIN/take-turn" acme/widget 9
  local step
  step="[ -e \"\$ST/s-hint\" ] || { $(hint 9 3333333333333333333333333333333333333333); touch \"\$ST/s-hint\"; exit 0; }; [ -e \"\$ST/s-left\" ] || { $(leave 9); touch \"\$ST/s-left\"; exit 0; }; [ \"\$(cat \"\$ST/head\")\" != $NEW ] || printf '%s' '$GREEN' > \"\$ST/rollup\""
  for _ in $(seq 1 40); do printf '%s\n' "$step" >> "$ST/on-sleep"; done
}
ahead_run(){ out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?; }

# THE WHOLE PATH: built while #9 holds the turn, passed by the time #7 takes it, and #7's own run
# after its update stands on it.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" \
  "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "hit run=601 net=0 calls=4" > "$ST/ls-after-update"
# An earlier run here read that the repository's reuse was switched off, and left its mark (#5126).
REUSE_OFF_MARK="$MWR_LINE_DIR/acme/widget/reuse-off"
mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'since 999000\n' > "$REUSE_OFF_MARK"
ahead_run
check_eq "#5126 a run that stood on its ahead test removes the mark that reuse is off, since reuse is on" "no" "$([ -e "$REUSE_OFF_MARK" ] && echo yes || echo no)"
check_not "#5126 and says nothing of reuse being off" "Reuse is switched off" "$out"
check_eq "#4772 a run tested ahead of its turn merges" "0" "$rc"
check "#4772 the tree is said when it is built, naming the holder and the branch" "Testing #7 ahead of its turn, on top of #9 on top of main: built merge-line/0123456789abcdef on GitHub and started its checks there." "$out"
check_eq "#4772 the first tick is at the first look in line, the second at once when the holder says its head is up to date" "2" "$(args_of tick | grep -c .)"
check_eq "#4772 the tick names this run's pull request, the holder's, this run's own ticket and pid, and the time" \
  "tick --repo acme/widget --pr 7 --holder-pr 9 --ticket 2 --pid" "$(args_of tick | sed -n -E '1{s/ --pid .*/ --pid/;p;}')"
check_not "#4772 merging as gh's active account it names no account, so the script reads which that is" "--account" "$(args_of tick | sed -n 1p)"
check "#4772 the running test is said with its link" "#7's ahead test on top of #9 is running: $AURL." "$out"
check_eq "#4772 at-turn is asked once the turn is taken, and before the update" "at-turn --repo acme/widget --pr 7 --now" "$(args_of at-turn | sed -n -E '1{s/ [0-9]+$//;p;}')"
check "#4772 a passed test is said, and the run is updated at once" "#7's ahead test passed for the tree its update will make, and that tree's reuse record is stored, so it is updated now and its own run can stand on that one." "$out"
check_eq "#4772 after-update is asked for the head the update made" "after-update --repo acme/widget --pr 7 --head $NEW --now" "$(args_of after-update | sed -n -E '1{s/ [0-9]+$//;p;}')"
check "#4772 a hit is said" "#7's own run stood on its ahead test (run 601)" "$out"
check_eq "#4772 the timing record names what the line did, at version 2" "2|hit" "$(jq -r '.v' "$TIMINGS" 2>/dev/null | tail -n 1)|$(line_of)"
# R3: the line changes nothing about how the merge is made. It goes through the same squash merge
# as any other, matched to the head, read back as merged, with the closing keywords judged first,
# so GitHub closes the issues it names; nothing is pushed from a branch under merge-line/.
check_eq "#4772 R3 the merge is today's squash merge of the updated head" "1" "$(count gh-calls "^pr merge 7 --repo acme/widget --squash --match-head-commit $NEW")"
check "#4772 R3 and is read back merged" "Merged #7 in acme/widget at ${NEW:0:7}" "$out"
check "#4772 R3 its closing keywords were judged before the merge" "pr merge 7" "$(cat "$ST/closing-gate-payloads" 2>/dev/null)"
check_eq "#4772 R3 nothing reaches GitHub from the line but through its script, past the sweep's one read" "0" "$(grep -v -x -F -- "$SWEEP_READ" "$ST/gh-calls" | grep -c -e 'merge-line' -e 'git/refs' -e '/merges' -e '/dispatches')"
check_eq "#4772 R3 and nothing is said on the pull request" "0" "$(grep -c -e '^pr comment' -e '/comments' "$ST/gh-calls")"

# A RED AHEAD TEST: said in the status line, with the failed job and that the fault may be in either
# pull request, and noted in the issue spool, never on the pull request. #7 keeps its place, its own
# run decides, and it merges on that.
ahead_world
printf '%s\n' "failed run=501 url=$AURL calls=4 job=tests (ubuntu-latest)" > "$ST/ls-tick"
printf '%s\n' "failed run=501 url=$AURL calls=3 job=tests (ubuntu-latest)" > "$ST/ls-at-turn"
printf '%s\n' "wasted-failed run=501 net=12 calls=4" > "$ST/ls-after-update"
ahead_run
check "#4772 a red ahead test is said with its job, and that the fault may be in either pull request" "#7's ahead test on top of #9 failed: tests (ubuntu-latest) (the fault may be in either pull request): $AURL. #7 keeps its place in line, and its own checks decide." "$out"
check_eq "#4772 and is said once, however often it is asked" "1" "$(printf '%s\n' "$out" | grep -c "ahead test on top of #9 failed")"
check "#4772 and noted in the issue spool" "ahead test of acme/widget#7 on top of #9 failed: tests (ubuntu-latest)" "$(spool)"
check_eq "#4772 once" "1" "$(spool | grep -c 'on top of #9 failed')"
check_eq "#4772 never on the pull request" "0" "$(grep -c -e '^pr comment' -e '/comments' "$ST/gh-calls")"
check_eq "#4772 and the run still merges on its own checks" "0|1" "$rc|$(count gh-calls "^pr merge 7 --repo acme/widget --squash --match-head-commit $NEW")"
check_eq "#4772 the timing record says what the line spent for nothing" "wasted-failed" "$(line_of)"
# An after-update held by the GitHub allowance floor (#4841) is no fault of the line: it is said
# once and asked again at the next look, and the run merges.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=3" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "unreadable allowance-floor calls=0" > "$ST/ls-after-update"
ahead_run
check "#4841 an after-update held by the allowance floor is said as that" "The merge line did not read whether #7's own run stood on its ahead test: the GitHub allowance is under the floor kept for merges." "$out"
check_eq "#4841 once" "1" "$(printf '%s\n' "$out" | grep -c "floor kept for merges")"
check_eq "#4841 and is no fault of the line" "0" "$(find "$MWR_LINE_DIR" -name 'faults.after-update' 2>/dev/null | grep -c .)"
check_eq "#4841 and the run merges" "0|1" "$rc|$(count gh-calls "^pr merge 7 --repo acme/widget --squash --match-head-commit $NEW")"
# Any read the after-update could not make is in its contract, never a fault: said once, asked again.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=3" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "unreadable api-error runs of the head calls=1" > "$ST/ls-after-update"
ahead_run
check "#4772 an after-update GitHub would not answer is said as unreadable" "The merge line could not read whether #7's own run stood on its ahead test (unreadable api-error runs of the head), so it asks again at the next look." "$out"
check_eq "#4772 and is no fault of the line" "0" "$(find "$MWR_LINE_DIR" -name 'faults.after-update' 2>/dev/null | grep -c .)"
check_eq "#4772 and the run merges, recorded" "0|1" "$rc|$(args_of record-merge | grep -c .)"

# AN OUTSIDE MOVE OF MAIN: the tree built before it was canceled and built again, which is said.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" \
  "started branch=merge-line/fedcba9876543210 run=pending prev=outside-move:4444444444444444444444444444444444444444 calls=9" > "$ST/ls-tick"
printf '%s\n' "canceled outside-move sha=5555555555555555555555555555555555555555 calls=3" > "$ST/ls-at-turn"
ahead_run
check "#4772 a tree canceled because main moved outside the line is said, naming main's new tip" "The ahead test before it was canceled: main moved to 4444444, a merge outside the line." "$out"
check "#4772 and a test canceled at the turn is said the same way" "#7's ahead test was canceled: main moved to 5555555, a merge outside the line." "$out"
check_eq "#4772 a canceled test is never asked whether the update stood on it" "" "$(args_of after-update)"
check_eq "#4772 the timing record names the outside move, as its own tally" "canceled:outside-move|0" "$(line_of)|$rc"

# A passed test lets the update skip the settle wait only for the main it was measured on: main
# moving again later in the same run is waited out as usual.
ahead_world
printf '%s\n%s\n' "$NEW" "$NEWER" > "$ST/next-heads"
step="[ -e \"\$ST/s-hint\" ] || { $(hint 9 3333333333333333333333333333333333333333); touch \"\$ST/s-hint\"; exit 0; }; [ -e \"\$ST/s-left\" ] || { $(leave 9); printf m1 > \"\$ST/main-tip\"; touch \"\$ST/s-left\"; exit 0; }; if [ \"\$(cat \"\$ST/head\")\" = $NEW ] && [ ! -e \"\$ST/s-moved\" ]; then printf 2 > \"\$ST/behind\"; printf m2 > \"\$ST/main-tip\"; touch \"\$ST/s-moved\"; exit 0; fi; [ \"\$(cat \"\$ST/head\")\" != $NEWER ] || printf '%s' '$GREEN' > \"\$ST/rollup\""
: > "$ST/on-sleep"; for _ in $(seq 1 60); do printf '%s\n' "$step" >> "$ST/on-sleep"; done
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" \
  "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL sha=m1 record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "hit run=601 net=0 calls=4" > "$ST/ls-after-update"
out="$(MWR_LINE_SCRIPT="$AL" MWR_SETTLE_SECONDS=90 run 7 --squash)"; rc=$?
check "#4772 the passed test lets the first update go at once" "#7's ahead test passed for the tree its update will make" "$out"
check_eq "#4772 the first update is made at once though main had just moved" "1000060" "$(head -n 1 "$ST/update-times")"
check "#4772 a later move of main in the same run is waited out" "still moving" "$out"
check_eq "#4772 and the run updates twice and merges" "2|0" "$(count gh-calls 'pr update-branch 7')|$rc"

# A DECLINE: said once, the line asked nothing more in this run, and recorded as a decline.
ahead_world
printf '%s\n' "off not-own calls=3" > "$ST/ls-tick"
ahead_run
check "#4772 a decline is said with its reason" "#7 is not tested ahead of its turn on top of #9 (the merge line's reason: not-own)." "$out"
check_eq "#4772 a reason that holds for the run is asked once, and nothing after it" "1|" "$(args_of tick | grep -c .)|$(args_of at-turn)$(args_of after-update)"
check_eq "#4772 the timing record names the decline" "declined:not-own|0" "$(line_of)|$rc"
# A reason that can pass (the owner's queue busy) is asked again at the holder's hint.
ahead_world
printf '%s\n' "off ineligible queue calls=4" > "$ST/ls-tick"
ahead_run
check_eq "#4772 a reason that can pass is asked again" "2" "$(args_of tick | grep -c .)"
check_eq "#4772 and said once" "1" "$(printf '%s\n' "$out" | grep -c "is not tested ahead of its turn")"
# A dispatch the tick read as never started and sent again is said.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none resent=tests.yml calls=8" > "$ST/ls-tick"
ahead_run
check "#4772 a start recorded and never sent is said as sent again" "The merge line's start of tests.yml for #7's ahead test was recorded but never started a run, so it was sent again." "$out"
# A brake that cannot count what the line spent is said and noted in the issue spool, once.
ahead_world
printf '%s\n' "off brake-unpriced entries=2 calls=3" > "$ST/ls-tick"
ahead_run
check "#4772 a brake that cannot price the line's runs is said" "(the merge line's reason: brake-unpriced entries=2)." "$out"
check "#4772 and noted in the issue spool" "its spending brake could not count what the line has spent (brake-unpriced entries=2)" "$(spool)"
check_eq "#4772 once" "1" "$(spool | grep -c 'spending brake could not count')"

# WAITING ON A TEST STILL RUNNING when the turn comes, for no longer than a run here takes.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=100 url=$AURL calls=3" "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
ahead_run
check "#4772 a test still running at the turn is waited on, bounded" "Head ${OLD:0:7}: waiting up to " "$out"
check "#4772 saying why" "for its ahead test ($AURL) to finish and its reuse record to be stored (" "$out"
check "#4772 saying why" "), since its own run after the update can then stand on it." "$out"
check_eq "#4772 at-turn is asked again after the wait, and the run then updates and merges" "2|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=99999 took=none url=$AURL calls=3" > "$ST/ls-at-turn"
ahead_run
check "#4772 a test that has run past the bound is not waited on, the default when nothing is measured (#5083)" "#7's ahead test has run for 1666m 39s, past the 30m 00s it is waited on for (no ahead run has passed in acme/widget yet, and its check runs were not measured either, so 30m 00s), so it is updated without waiting on it." "$out"
check_eq "#4772 and the run updates at once" "1|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"

# THE WAIT IS BOUNDED BY HOW LONG AHEAD RUNS TAKE HERE, AND COVERS THE REUSE RECORD (claude-config#5083).
# An ahead run is a whole workflow run that also waits for a runner, so it can outlast every check run;
# bounded by the check runs, the update would come before its test passes and its own run would test
# every job again. RECENT_493 is a fixture of one check run, set shorter than the ahead run here.
ATREE=6666666666666666666666666666666666666666
RECENT_493='{"total_count":1,"workflow_runs":[{"head_sha":"r1","event":"pull_request","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2025-10-23T06:13:20Z","updated_at":"2025-10-23T06:21:33Z"}]}'
ahead_world; printf '%s' "$RECENT_493" > "$ST/recent-runs"
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=600 took=600 url=$AURL calls=3" "passed run=501 url=$AURL sha=m1 record=yes tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 the check runs here took 8m 13s, the bound the wait used to have" "took 8m 13s" "$out"
check_not "#5083 a test running past the slowest check run is not given up on while within how long ahead runs take" "past the" "$out"
check "#5083 the wait says what it waits for and what its bound rests on" "for its ahead test ($AURL) to finish and its reuse record to be stored (the longest of acme/widget's recent ahead runs took 10m 00s, and 5m 00s more for its reuse record)" "$out"
check "#5083 and how much of it is left" "5m 00s of that is left." "$out"
check_eq "#5083 at-turn is asked again, and the run then updates once and merges" "2|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# Past that bound it gives up, saying the bound and what it rests on.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=1000 took=600 url=$AURL calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 a test past how long ahead runs take here and the record's margin is given up on" "#7's ahead test has run for 16m 40s, past the 15m 00s it is waited on for (the longest of acme/widget's recent ahead runs took 10m 00s, and 5m 00s more for its reuse record), so it is updated without waiting on it." "$out"
check_eq "#5083 and the run updates at once" "1|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# The bound never passes its ceiling, however long ahead runs have taken.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=3700 took=5000 url=$AURL calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 the bound is held to its ceiling" "past the 60m 00s it is waited on for (the longest of acme/widget's recent ahead runs took 83m 20s, and 5m 00s more for its reuse record, held to the ceiling of 60m 00s), so it is updated without waiting on it." "$out"
# Ahead runs it could not read, or none passed yet, fall back to the check runs and the margin.
ahead_world; printf '%s' "$RECENT_493" > "$ST/recent-runs"
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=600 took=unread url=$AURL calls=3" "passed run=501 url=$AURL sha=m1 record=yes tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 ahead runs it could not read fall back to the check runs and the record's margin" "(acme/widget's recent ahead runs could not be read, so the longest of its recent check runs, 8m 13s, and 5m 00s more for its reuse record)" "$out"
check_eq "#5083 and that bound is waited on" "2|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# A PASSED TEST WHOSE TREE HAS NO REUSE RECORD YET is waited on until the record is stored, here
# after a test still running passes: each wait in turn.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=100 took=600 url=$AURL calls=3" "passed run=501 url=$AURL sha=m1 record=no tree=$ATREE calls=3" "passed run=501 url=$AURL sha=m1 record=yes tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 a passed test with no record yet is waited on, saying for what and how long is left" "Head ${OLD:0:7}: its ahead test passed ($AURL); waiting up to 5m 00s for the reuse record of the tree its update will make (green-tree-6666666), since its own run can stand on the test only once that record is stored. 5m 00s of that is left." "$out"
check "#5083 then the record is said stored and the run updated" "#7's ahead test passed for the tree its update will make, and that tree's reuse record is stored, so it is updated now and its own run can stand on that one." "$out"
check_eq "#5083 at-turn is asked at each wait, and the run then updates once and merges" "3|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# A record that never comes: given up on after the margin, said, and updated as before. Looks two
# minutes apart keep the run short.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL sha=m1 record=no tree=$ATREE calls=3" > "$ST/ls-at-turn"
out="$(MWR_POLL_SECONDS=120 MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#5083 a record never stored is given up on after the margin" "#7's ahead test passed, but the reuse record of the tree its update will make (green-tree-6666666) was still not stored after " "$out"
check "#5083 saying what that costs" ", so it is updated now, and its own run may run every job again." "$out"
check_eq "#5083 and the run updates once and merges" "1|0" "$(count gh-calls '^pr update-branch 7')|$rc"
check_eq "#5083 having asked at each look in the margin" "1" "$([ "$(args_of at-turn | grep -c .)" -ge 3 ] && echo 1)"
# A record it could not read is no reason to wait: said, and updated as before.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL sha=m1 record=unread tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 a record it could not read is said, and the run updated without waiting" "#7's ahead test passed for the tree its update will make, but whether that tree's reuse record is stored could not be read, so it is updated now without waiting for it." "$out"
check_eq "#5083 asking once" "1|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"

# A PREDICTED HIT THAT RAN IN FULL turns the line off here, at once, with the breaker, and is noted.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=4" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "full-despite-match run=601 net=24 calls=4" > "$ST/ls-after-update"
ahead_run
check "#4772 a predicted hit that ran in full is said, with the breaker" "#7's own run ran in full though its ahead test had passed the same tree, so the merge line is off for acme/widget on this Mac until 1970-01-13 " "$out"
check_eq "#4772 the breaker is written, naming why" "why full-despite-match on #7 (run 601)" "$(grep '^why ' "$BREAKER" 2>/dev/null)"
check "#4772 and noted in the issue spool" "ran in full though its ahead test had passed the same tree" "$(spool)"
check_eq "#4772 and the merge still lands" "0|full-despite-match" "$rc|$(line_of)"
check_eq "#4772 and is still recorded in the line's ledger, though no new ahead work starts" "1" "$(args_of record-merge | grep -c .)"
REUSE_OFF_SAID="Reuse is switched off in acme/widget's CI, so the merge line's ahead tests cannot save CI time there until reuse is switched on. This is said once for acme/widget on this Mac."
check_not "#5126 with nothing said of reuse being off, that is not said" "Reuse is switched off" "$out"

# AN OBSERVED MATCH (claude-config#5126): the repository's reuse is switched off, so #7's own run ran
# every check, and named the ahead test's run as the one it would have stood on. That is said in one
# line and recorded as the run's line value, and it never writes the breaker.
# ahead_observed <after-update's answer> [again]: with again, the line's folder is kept from the run
# before, as it is between two runs on this Mac.
ahead_observed(){
  local keep="$WORKDIR/keep"
  rm -rf "$keep"; mkdir -p "$keep"
  [ "${2:-}" != again ] || [ ! -d "$MWR_LINE_DIR" ] || mv "$MWR_LINE_DIR" "$keep/line"
  ahead_world
  [ ! -d "$keep/line" ] || { rm -rf "$MWR_LINE_DIR"; mv "$keep/line" "$MWR_LINE_DIR"; }
  printf '%s\n' "passed run=501 url=$AURL calls=4" > "$ST/ls-tick"
  printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
  printf '%s\n' "$1" > "$ST/ls-after-update"
  ahead_run
}
ahead_observed "observed-match run=501 net=24 reuse=off calls=4"
check "#5126 an observed match is said in one plain line" "#7's ahead test passed the same tree, and its own run would have stood on it with reuse on; reuse is off in acme/widget, so every check ran." "$out"
check_eq "#5126 it writes no breaker" "no" "$([ -e "$BREAKER" ] && echo yes || echo no)"
check_not "#5126 and the line is not said to be off" "the merge line is off for acme/widget" "$out"
check_eq "#5126 the merge lands, and its timing record says observed-match" "0|observed-match" "$rc|$(line_of)"
check_eq "#5126 it is no fault of the line" "0" "$(find "$MWR_LINE_DIR" -name 'faults.after-update' 2>/dev/null | grep -c .)"
check_eq "#5126 and nothing is noted in the issue spool for it" "" "$(spool)"
check "#5126 the first run to read that reuse is off in a repository says so" "$REUSE_OFF_SAID" "$out"
check_eq "#5126 and marks it in the line's folder for that repository" "yes" "$([ -e "$REUSE_OFF_MARK" ] && echo yes || echo no)"
# The next run in that repository on this Mac: the match is said again, the notice is not.
ahead_observed "observed-match run=501 net=24 reuse=off calls=4" again
check "#5126 a later observed match there is still said" "its own run would have stood on it with reuse on; reuse is off in acme/widget, so every check ran." "$out"
check_not "#5126 and that reuse is off there is said once only" "$REUSE_OFF_SAID" "$out"
check_eq "#5126 still with no breaker" "no|0|observed-match" "$([ -e "$BREAKER" ] && echo yes || echo no)|$rc|$(line_of)"
# A run in full whose log names another run, or none, as the one it would have stood on keeps the
# breaker, and still says that reuse is off there.
ahead_observed "full-despite-match run=501 net=24 reuse=off calls=4"
check "#5126 a run in full despite the match with reuse off still trips the breaker" "#7's own run ran in full though its ahead test had passed the same tree, so the merge line is off for acme/widget on this Mac until 1970-01-13 " "$out"
check_eq "#5126 the breaker is written, naming why" "why full-despite-match on #7 (run 501)" "$(grep '^why ' "$BREAKER" 2>/dev/null)"
check "#5126 and the run says that reuse is off there" "$REUSE_OFF_SAID" "$out"
# A fault later in the run stops new ahead work, never the record of the merge it makes.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=4" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "no-such-answer calls=1" > "$ST/ls-after-update"
ahead_run
check "#4772 an after-update outside the contract is a fault" "The merge line's script faulted (after-update answered 'no-such-answer calls=1'" "$out"
check_eq "#4772 and the merge it makes is still recorded" "0|1" "$rc|$(args_of record-merge | grep -c .)"

# THE HOLDER'S HINT: a run holding the turn with the line on says the head it has brought up to
# date, so the run behind it can build at once. With the line off it says nothing.
fresh "$OLD" 0 "$PENDING"; switch_on
printf '%s\n' "cp \"\$MWR_TURN_DIR\"/acme/widget/1.updated \"\$ST/hint-seen\" 2>/dev/null; printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '0\n' > "$ST/review-answers"
out="$(run 7 --squash)"; rc=$?
check_eq "#4772 the holder says its up to date head" "0|$OLD" "$rc|$(cat "$ST/hint-seen" 2>/dev/null)"
check_eq "#4772 and the hint goes with its ticket" "no" "$(ls "$MWR_TURN_DIR"/acme/widget/*.updated >/dev/null 2>&1 && echo yes || echo no)"
fresh "$OLD" 0 "$PENDING"
printf '%s\n' "cp \"\$MWR_TURN_DIR\"/acme/widget/1.updated \"\$ST/hint-seen\" 2>/dev/null; printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '0\n' > "$ST/review-answers"
out="$(run 7 --squash)"; rc=$?
check_eq "#4772 control: with the line off the holder says nothing" "0|" "$rc|$(cat "$ST/hint-seen" 2>/dev/null)"

# THE SWITCH OFF while waiting behind a holder: the line's script is run once, for the switch, and
# never for the ahead test, so GitHub is asked nothing more than it was.
ahead_world; rm -f "$ST/switch"
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" > "$ST/ls-tick"
ahead_run
check_eq "#4772 R8 with no switch the line's script is asked only whether it is on" "enabled" "$(cut -d ' ' -f 1 "$ST/line-args" 2>/dev/null | sort -u | paste -sd ' ' -)"
check_eq "#4772 R8 and the timing record says the line was off" "off|0" "$(line_of)|$rc"
# Switched on but the test ahead not built for this run (it was never next behind a holder).
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check_eq "#4772 a run never next behind a holder asks no ahead test" "|not-next" "$(args_of tick)$(args_of at-turn)$(args_of after-update)|$(line_of)"

# THE SWEEP is given the time, the folder of turns, and how long a branch it has no record of may
# still be in use: a run's time in line, its deadline and the longest a turn is held, with an hour
# more, so another Mac's branch is never deleted while a run could still be using it.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$AL" MWR_LINE_SECONDS=100 MWR_DEADLINE_SECONDS=200 MWR_TURN_HOLD_SECONDS=300 run 7 --squash)"; rc=$?
check_eq "#4772 the sweep is given the now, the folder of turns, the age past which a branch it has no record of is gone, and how long a consumed tree is kept" \
  "sweep --repo acme/widget --now 1000000 --turn-dir $MWR_TURN_DIR/acme/widget --orphan-age 4200 --retention 86400" "$(args_of sweep)"
printf '%s\n' "done deleted=2 canceled=1 kept=1 orphans=1 unread=0 calls=9" > "$ST/ls-sweep"
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "done deleted=2 canceled=1 kept=1 orphans=1 unread=0 calls=9" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#4772 what the sweep deleted and canceled is said" "The merge line's sweep in acme/widget deleted 3 branches under merge-line/ and canceled 1 run left behind; 1 kept for a run that may still read it." "$out"
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "done deleted=0 canceled=0 kept=2 orphans=0 unread=0 calls=3" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check_not "#4772 a sweep that only kept what is in use says nothing" "sweep in acme/widget" "$out"
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "done deleted=0 canceled=0 kept=0 orphans=0 unread=0 uncanceled=2 calls=5" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#4772 runs the sweep could not cancel are said, with their branches left for the next sweep" "The merge line's sweep in acme/widget could not cancel 2 runs under merge-line/, so they may still be running and their branches were left for the next sweep." "$out"
check "#4772 and noted in the issue spool" "could not cancel 2 runs under merge-line/" "$(spool)"
# A sweep stopped at the GitHub allowance floor (#4841) says so, never that it could not list the
# branches, and the merge goes on.
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "unreadable allowance-floor calls=1" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#4841 a sweep held by the allowance floor is said as that" "The merge line's sweep in acme/widget stopped at the GitHub allowance floor kept for merges, so what it would clean up is left for a later sweep." "$out"
check_not "#4841 never as a list it could not read" "could not list the branches" "$out"
check_eq "#4841 and the run still merges" "0|1" "$rc|$(count gh-calls "^pr merge 7 --repo acme/widget --squash")"

# THE MISSED RUN DETECTOR, after the sweep: this Mac's merges the line should have tested ahead and
# did not, three running, are said and noted once, with every merge's tally.
fresh "$OLD" 0 "$GREEN"; switch_on
mkdir -p "$MWR_LINE_DIR/acme/widget" "$MWR_TIMINGS_DIR/acme"
for p in 3 4 5 6; do
  printf '{"v":1,"repo":"acme/widget","pr":%s,"head":"%s","sha":null,"merged_at":null,"recorded":999000}\n' "$p" "$OLD" >> "$MWR_LINE_DIR/acme/widget/merged.jsonl"
done
printf '{"v":2,"pr":3,"head":"%s","line":"hit"}\n' "$OLD" > "$TIMINGS"
for p in 4 5 6; do printf '{"v":2,"pr":%s,"head":"%s","line":"unhandled"}\n' "$p" "$OLD" >> "$TIMINGS"; done
out="$(run 7 --squash)"; rc=$?
check "#4772 three misses running are said, with the tally" "The merge line did not test ahead the last 3 merges this Mac made in acme/widget that it should have (hit=1,unhandled=3)." "$out"
check "#4772 and noted in the issue spool" "did not test ahead the last 3 merges this Mac made in acme/widget" "$(spool)"
check_eq "#4772 and the run merges" "0" "$rc"
# A ledger it cannot read is said and noted as not known, never as no misses.
fresh "$OLD" 0 "$GREEN"; switch_on
mkdir -p "$MWR_LINE_DIR/acme/widget"; printf '{"v":1,"pr":3}\n' > "$MWR_LINE_DIR/acme/widget/merged.jsonl"; chmod 000 "$MWR_LINE_DIR/acme/widget/merged.jsonl"
out="$(run 7 --squash)"; rc=$?; chmod 644 "$MWR_LINE_DIR/acme/widget/merged.jsonl"
check "#4772 a merge ledger the detector cannot read is said as not known" "The merge line's missed run detector could not read this Mac's merge ledger for acme/widget, so whether the line missed merges it should have tested ahead is not known." "$out"
check "#4772 and noted in the issue spool" "missed run detector could not read this Mac's merge ledger" "$(spool)"
check_eq "#4772 and the run still merges" "0" "$rc"

echo
mwr_harness_result
