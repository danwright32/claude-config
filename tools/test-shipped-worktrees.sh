#!/usr/bin/env bash
#
# test-shipped-worktrees.sh: the tool that finds agent worktrees whose pull request has merged,
# and removes them only when asked and only when every proof holds.
#
# Why it exists (claude-config#448): agent worktrees under .claude/worktrees/ were never removed
# after their branch shipped. On 2026-09-18 five sat in this checkout, each backing a pull request
# merged days earlier, costing disk on a Mac that has run out before and blurring which work is
# still live. The removal is the dangerous half, so most of this file is about what it must KEEP.
#
# Everything runs against real git repositories in a temp directory. The one outside dependency,
# GitHub, is a stub `gh` first on PATH that answers from files this test writes and logs every
# call, so a case that passes because the stub was never asked is caught (L143). The in use case
# starts a real process standing in a worktree, because the check it exercises is the real lsof.

# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run
# (payload/hooks/lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/shipped-worktrees.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.shippedworktrees.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;;
esac
WORK="$(cd "$WORK" && pwd -P)"
SQUATTER=""
cleanup() {
  [ -n "$SQUATTER" ] && kill "$SQUATTER" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { echo "FAIL: $1" | sed '2,$s/^/  /'; fail=$((fail + 1)); }
says() {  # says <description> <literal needle> <text>
  case "$3" in *"$2"*) ok ;; *) bad "$1 (wanted [$2] in: ${3:0:600})" ;; esac
}
lacks() {  # lacks <description> <literal needle> <text>
  case "$3" in *"$2"*) bad "$1 (did not want [$2])" ;; *) ok ;; esac
}
row() {  # row <verdict> <worktree name> <text>: the report line judging that worktree
  grep -E "^  $1 +\.claude/worktrees/$2( |$)" <<< "$3" || true
}
exists() { [ -d "$1" ]; }
# why_rows_missing <report>: which side lost a KEEP row, read from the report alone. The tool counts
# what it kept as it decides each row, and prints that count after every row, so a count above the
# rows printed means rows it decided were lost after it decided them, and a count that agrees means
# it never decided the missing one (#1919, where only the bare count was kept).
why_rows_missing() {
  local rows said
  rows="$(grep -cE '^  KEEP ' <<< "$1" | tr -d ' ')"
  said="$(sed -nE 's/^  [0-9]+ removable, ([0-9]+) kept\.$/\1/p' <<< "$1")"
  if [ -z "$said" ]; then
    printf 'the report stopped before its count, after %s KEEP rows, so its output was cut short\n' "$rows"
  elif [ "$said" != "$rows" ]; then
    printf 'the tool counted %s kept and printed %s KEEP rows, so rows it decided were lost on the way out (its write, or this capture)\n' "$said" "$rows"
  else
    printf 'the tool counted %s kept and printed %s, so the missing worktree was never judged: the tool skipped it, or git did not list it to the tool\n' "$said" "$rows"
  fi
}

# A fixture step: quiet when it works, and recorded with git's own words when it does not, so a
# fixture that was not built is reported as that and never as the tool's verdict (#1919). It
# records to a file because `agent` runs inside $(...), where a counter would be lost, and git's
# error goes to a file rather than a capture so a background child git leaves holding stderr
# cannot make the step wait on it.
FIXTURE_ERRORS="$WORK/fixture-errors"; : > "$FIXTURE_ERRORS"
git_q() {
  git -C "$1" "${@:2}" >/dev/null 2>"$WORK/git_q.err" && return 0
  printf '    git -C %s %s: %s\n' "$1" "${*:2}" "$(tr '\n' ' ' < "$WORK/git_q.err")" >> "$FIXTURE_ERRORS"
  return 1
}
fixture_built() {  # fixture_built <what is about to be judged>: every fixture step so far worked
  if [ -s "$FIXTURE_ERRORS" ]; then
    bad "the fixture for $1 was not built, so what follows judges something else. The steps that failed:
$(cat "$FIXTURE_ERRORS")"
    : > "$FIXTURE_ERRORS"
  else ok; fi
}

# THE STUB GH. `gh pr list --head <branch> ...` prints $STUB/<branch with / as __>.json, or an
# empty list when there is none, which is what GitHub says about a branch with no pull request.
# A file called FAIL makes every call fail the way gh does offline.
STUB="$WORK/gh-answers"; mkdir -p "$STUB" "$WORK/bin"
cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls.log"
if [ -e "$STUB_DIR/FAIL" ]; then
  echo "error connecting to api.github.com" >&2
  exit 1
fi
head=""
while [ $# -gt 0 ]; do
  case "$1" in --head) head="$2"; shift ;; esac
  shift
done
f="$STUB_DIR/$(printf '%s' "$head" | sed 's#/#__#g').json"
if [ -f "$f" ]; then cat "$f"; else echo '[]'; fi
GH
chmod +x "$WORK/bin/gh"
export STUB_DIR="$STUB"
export PATH="$WORK/bin:$PATH"

answer() {  # answer <branch> <json>
  printf '%s\n' "$2" > "$STUB/$(printf '%s' "$1" | sed 's#/#__#g').json"
}
merged_at() {  # merged_at <branch> <number> <head oid>
  answer "$1" "[{\"number\":$2,\"state\":\"MERGED\",\"headRefOid\":\"$3\"}]"
}

# A repo with a bare origin, the primary checkout on main, and agent worktrees beside it where
# Claude Code puts them.
BARE="$WORK/origin.git"
git init -q --bare -b main "$BARE"
R="$WORK/primary"
git clone -q "$BARE" "$R" 2>/dev/null
git -C "$R" config user.email t@t.t
git -C "$R" config user.name t
# No git process outlives the step that started it (#1919). Every commit and fetch otherwise starts
# `git maintenance run --auto --detach`, and every push starts one in the origin through
# receive-pack: a daemon nobody waits for, standing in the worktree it was started from, still
# running when the report reads the worktree list and who is standing in each worktree. The report
# is a snapshot of both, so the fixture must be still when it is taken. Set on the primary, so the
# worktrees, which share its config, inherit it, and before the first commit, so none is ever made.
git -C "$R" config maintenance.auto false
git -C "$BARE" config maintenance.auto false
git -C "$BARE" config receive.autogc false
printf '.claude/\n' > "$R/.gitignore"
printf 'one\n' > "$R/f.txt"
git_q "$R" add f.txt .gitignore; git_q "$R" commit -qm "the first commit"
git_q "$R" push -q origin main
git_q "$R" remote set-head origin main
WT="$R/.claude/worktrees"
mkdir -p "$WT"

agent() {  # agent <name> <branch>: a worktree with one commit of its own, pushed
  git_q "$R" worktree add -q -b "$2" "$WT/$1" main
  printf '%s\n' "$1" > "$WT/$1/$1.txt"
  git_q "$WT/$1" add "$1.txt"
  git_q "$WT/$1" commit -qm "work done in $1"
  git_q "$WT/$1" push -q -u origin "$2"
  git -C "$WT/$1" rev-parse HEAD
}

# 1. MERGED AND CLEAN, remote branch still there. Removable.
tip="$(agent done-kept fix/done-kept)"; merged_at fix/done-kept 11 "$tip"

# 2. MERGED AND CLEAN, and the remote branch was deleted after the merge and pruned here, which is
# what happens to every branch this repo merges. Its commits are on neither origin/main (the squash
# rewrote them) nor any remote branch, so the proof it is safe is that its tip IS the head the
# merged pull request recorded. Removable.
tip="$(agent done-deleted fix/done-deleted)"; merged_at fix/done-deleted 12 "$tip"
git -C "$BARE" update-ref -d refs/heads/fix/done-deleted
git_q "$R" fetch -q --prune origin
if git -C "$R" rev-parse --verify --quiet refs/remotes/origin/fix/done-deleted >/dev/null; then
  bad "the fixture did not remove the remote branch for done-deleted"
else ok; fi

# 3. MERGED BUT DIRTY: an untracked file nobody committed.
tip="$(agent dirty fix/dirty)"; merged_at fix/dirty 13 "$tip"
printf 'unsaved\n' > "$WT/dirty/notes.txt"

# 4. MERGED BUT WITH A COMMIT NOBODY PUSHED, made after the pull request merged.
tip="$(agent unpushed fix/unpushed)"; merged_at fix/unpushed 14 "$tip"
printf 'more\n' >> "$WT/unpushed/unpushed.txt"
# Traced, to prove the setting above holds: a fixture commit starts no maintenance of its own.
GIT_TRACE2_EVENT="$WORK/commit.trace" git_q "$WT/unpushed" commit -qam "a commit that exists only here"
if [ ! -s "$WORK/commit.trace" ]; then
  bad "the traced fixture commit wrote no trace, so whether it started maintenance is unmeasured"
elif grep -q '"argv":\["git","maintenance"' "$WORK/commit.trace"; then
  bad "a fixture commit started git maintenance, a process nobody waits for, so the report below reads a fixture still changing"
else ok; fi

# 5. NOT MERGED: its pull request is still open. This is every running agent's worktree.
tip="$(agent open fix/open)"
answer fix/open "[{\"number\":15,\"state\":\"OPEN\",\"headRefOid\":\"$tip\"}]"

# 6. NO PULL REQUEST AT ALL: the stub answers with an empty list.
agent never fix/never >/dev/null

# 7. MERGED ONCE, AND A NEW PULL REQUEST FROM THE SAME BRANCH IS OPEN: the branch is live again.
tip="$(agent reopened fix/reopened)"
answer fix/reopened "[{\"number\":16,\"state\":\"MERGED\",\"headRefOid\":\"$tip\"},{\"number\":17,\"state\":\"OPEN\",\"headRefOid\":\"$tip\"}]"

# 8. MERGED AND CLEAN BUT LOCKED, which is how Claude Code marks the worktree of a running agent.
tip="$(agent locked fix/locked)"; merged_at fix/locked 18 "$tip"
git_q "$R" worktree lock --reason "claude agent test (pid 1)" "$WT/locked"

# 9. MERGED AND CLEAN BUT A PROCESS IS STANDING IN IT, the way another session's shell would.
tip="$(agent inuse fix/inuse)"; merged_at fix/inuse 19 "$tip"
mkdir -p "$WT/inuse/deeper"
( cd "$WT/inuse/deeper" && exec sleep 300 ) &
SQUATTER=$!
# The squatter really is standing there before anything is judged, or case 9 is about nothing
# (L159). lsof reports the resolved path, which is why WORK was resolved above.
# Waited on with the hang ceiling: it was ten looks a tenth of a second apart, a one second ceiling a
# loaded Mac can pass with nothing broken (#1679; a setting, not a measurement).
squatter_in_place(){
  # Read in full, then matched: grep -q on a pipe under pipefail kills lsof mid write (L183).
  local cwd_now
  cwd_now="$(lsof -a -p "$SQUATTER" -d cwd -Fn 2>/dev/null || true)"
  grep -qx "n$WT/inuse/deeper" <<< "$cwd_now"
}
if hang_wait squatter_in_place; then ok; else bad "the fixture process never stood in the inuse worktree"; fi

# 10. DETACHED: no branch, so no pull request can prove anything about it.
git_q "$R" worktree add -q --detach "$WT/detached" main

echo "shipped-worktrees: report mode judges every worktree and changes nothing"

# 11. VANISHED: git still records it, but its directory was deleted by hand. Built last, right
# before the report reads it, and waited on rather than assumed (#1919: one run's report had no row
# for it). The report reads who is standing in every worktree, so before it does, nobody but the
# squatter may be standing in any of them: the vanished one is removed only then, and git must be
# listing it, with its directory gone, before anything is judged. A stray process here is one of
# the fixture's own git commands outliving its step, which the maintenance setting above forbids.
agent vanished fix/vanished >/dev/null
strays=""
nobody_but_squatter(){
  # Read in full, then matched: a pipe under pipefail kills lsof mid write (L183).
  local cwds; cwds="$(lsof -a -d cwd -Fpcn 2>/dev/null || true)"
  strays="$(awk -v root="$WT/" -v sq="$SQUATTER" '
    /^p/ { pid = substr($0, 2) } /^c/ { cmd = substr($0, 2) }
    /^n/ && pid != sq && substr($0, 2, length(root)) == root { printf "pid %s (%s) in %s; ", pid, cmd, substr($0, 2) }
  ' <<< "$cwds")"
  [ -z "$strays" ]
}
if hang_wait nobody_but_squatter; then ok
else bad "a process other than the squatter was still standing in a fixture worktree, so the report would judge a fixture still changing: $strays"; fi
rm -rf "$WT/vanished"
vanished_listed(){
  # Read in full, then matched: grep -q on a pipe under pipefail kills git mid write (L183).
  local all; all="$(git -C "$R" worktree list --porcelain 2>/dev/null)"
  grep -qx "worktree $WT/vanished" <<< "$all" && [ ! -d "$WT/vanished" ]
}
if hang_wait vanished_listed; then ok; else bad "git does not list the vanished worktree with its directory gone, so the fixture was not built"; fi

# The fixture is what the verdicts below are about, so it is proved before they are read: every
# step worked, and git itself lists all eleven agent worktrees, the vanished one included. On
# 2026-10-29, under a load average of 97, one run's report had no row for the vanished worktree and
# kept only the bare count (#1919). Which side lost it is not known: that run kept no stderr, no
# git listing and not the tool's own count, and its kept output aged out of the flaky output folder
# before it was read again. Ruled out since, each by a run or by the source: git pruning the record
# (its 3 month expiry; the default maintenance runs only gc, which a fixture this small never
# needs); load alone (24 runs side by side at loads of 28 to 62, and 6 more at 149 during four full
# runs, all whole); a failed fork in the tool (bash 3.2 then exits the tool with 128 and prints no
# rows at all, not all but one); and bash 3.2 dropping the end of a write a child's exit interrupts
# (L1035), which needs a child of the WRITER running, and the tool starts none it does not wait for,
# while a child of this capturing shell exiting mid capture lost nothing in 165 runs. The count
# reads two snapshots, git's list and who stands in each worktree, and the one actor that could
# change either while it is taken, git's detached maintenance, is now off and checked above. So
# when it happens again this check, and the diagnosis after the count below, name the side that
# lost it rather than a count.
fixture_built "the report"
listed="$(git -C "$R" worktree list --porcelain 2>&1)"
n_listed="$(grep -c "^worktree $WT/" <<< "$listed" || true)"
if [ "$n_listed" = 11 ]; then ok
else
  bad "git lists $n_listed agent worktrees, not the 11 the fixture built, so the report below judges a different fixture. git worktree list --porcelain:
$listed
records in $R/.git/worktrees: $(ls -a "$R/.git/worktrees" 2>&1 | tr '\n' ' ')"
fi

# The reading of a short report, proved on reports made to be short, before it is trusted with a
# real one (L1): a tool that decided a row and lost it on the way out, one that never decided it,
# and one whose output stopped before its count.
short_kept="$(printf '  KEEP       .claude/worktrees/a   x\n  KEEP       .claude/worktrees/b   x\n\n  0 removable, 3 kept.\n')"
short_decided="$(printf '  KEEP       .claude/worktrees/a   x\n  KEEP       .claude/worktrees/b   x\n\n  0 removable, 2 kept.\n')"
short_cut="$(printf '  KEEP       .claude/worktrees/a   x\n  KEEP       .claude/worktrees/b   x\n')"
says "a report counting more rows than it printed is read as rows lost after they were decided" \
  "lost on the way out" "$(why_rows_missing "$short_kept")"
says "a report whose own count agrees is read as a worktree never judged" \
  "never judged" "$(why_rows_missing "$short_decided")"
says "a report with no count is read as output that stopped early" \
  "stopped before its count" "$(why_rows_missing "$short_cut")"

# Its stderr is kept apart from the report, so a shell error (a write bash says was interrupted, a
# fork it had to retry) is shown as that and cannot be counted as, or hidden among, the rows.
out="$(bash "$TOOL" "$R" 2>"$WORK/report.err")"; rc=$?
if [ "$rc" = 0 ]; then ok; else bad "report mode should exit 0, got $rc: ${out:0:600} stderr: $(cat "$WORK/report.err")"; fi

says "a merged clean worktree is removable" "REMOVABLE" "$(row REMOVABLE done-kept "$out")"
says "and it names the pull request that proves it" "#11" "$(row REMOVABLE done-kept "$out")"
says "a merged clean worktree whose remote branch is gone is removable too" "#12" \
  "$(row REMOVABLE done-deleted "$out")"

says "a dirty worktree is kept" "uncommitted" "$(row KEEP dirty "$out")"
says "a worktree with an unpushed commit is kept" "1 commit" "$(row KEEP unpushed "$out")"
says "a worktree whose pull request is open is kept" "no merged pull request" "$(row KEEP open "$out")"
says "a worktree with no pull request at all is kept" "no merged pull request" "$(row KEEP never "$out")"
says "a branch merged once and open again is kept" "#17 from this branch is still open" \
  "$(row KEEP reopened "$out")"
says "a locked worktree is kept and the lock is quoted" "claude agent test" "$(row KEEP locked "$out")"
says "a worktree a process is standing in is kept" "current directory of pid $SQUATTER" \
  "$(row KEEP inuse "$out")"
says "a detached worktree is kept" "no branch" "$(row KEEP detached "$out")"
says "a worktree whose directory is gone is kept, with the command that clears it" "worktree prune" \
  "$(row KEEP vanished "$out")"

# Exactly the two proven ones are removable, and every worktree got a row, or the checks above
# pass over a report that skipped some (L98).
n_removable="$(grep -cE '^  REMOVABLE ' <<< "$out" | tr -d ' ')"
n_keep="$(grep -cE '^  KEEP ' <<< "$out" | tr -d ' ')"
if [ "$n_removable" = 2 ]; then ok; else bad "expected 2 removable, got $n_removable"; fi
# A wrong count prints the report it counted, since the first failure (#1919) kept only the count,
# and a count alone cannot say which worktree went missing.
if [ "$n_keep" = 9 ]; then ok; else bad "expected 9 kept, got $n_keep. The report:
$out"; fi
# A missing row is diagnosed where it happens, since it has never been reproduced (#1919): which
# side lost it, what the tool said on stderr, whether git still lists the worktree and what its
# record holds now, and whether a second run judges it. The first failure kept only the count.
if [ "$n_keep" != 9 ] || [ -z "$(row KEEP vanished "$out")" ]; then
  again="$(bash "$TOOL" "$R" 2>&1)"
  listed_after="$(git -C "$R" worktree list --porcelain 2>&1)"
  echo "    why: $(why_rows_missing "$out")"
  if [ -s "$WORK/report.err" ]; then echo "    the tool's stderr: $(tr '\n' ' ' < "$WORK/report.err")"
  else echo "    the tool wrote nothing to stderr"; fi
  echo "    git lists $(grep -c "^worktree $WT/" <<< "$listed_after" || true) agent worktrees after the report, the vanished one $(grep -q "^worktree $WT/vanished\$" <<< "$listed_after" && echo included || echo missing)"
  echo "    its record: $(ls -la "$R/.git/worktrees/vanished" 2>&1 | tr '\n' ' ') gitdir: $(cat "$R/.git/worktrees/vanished/gitdir" 2>&1)"
  echo "    a second run's row for it: $(row KEEP vanished "$again" | grep . || echo "none, so it is lost every time, not only under load")"
fi
# The primary checkout is never a candidate.
lacks "the primary checkout is not judged" "  REMOVABLE  $R " "$out"

# GitHub was really asked about each branch, so a KEEP above is the stub's answer and not the
# stub going unasked (L143).
for b in fix/done-kept fix/open fix/never fix/inuse; do
  if grep -q -- "--head $b " "$STUB/calls.log"; then ok; else bad "gh was never asked about $b"; fi
done

# Report mode changed nothing: every worktree and every branch is where it was.
for n in done-kept done-deleted dirty unpushed open never reopened locked inuse; do
  if exists "$WT/$n"; then ok; else bad "report mode removed the worktree $n"; fi
done
if git -C "$R" rev-parse --verify --quiet refs/heads/fix/done-kept >/dev/null; then ok
else bad "report mode deleted a branch"; fi
says "report mode says how to remove" "--remove" "$out"
says "and says it changed nothing" "Nothing was changed" "$out"

echo "shipped-worktrees: gh that cannot be read is a refusal, never a verdict"

# Unreadable is neither merged nor not merged. Reading it as not merged keeps everything and says
# nothing is wrong; reading it as merged removes live work (L98, L320).
touch "$STUB/FAIL"
out_gh="$(bash "$TOOL" --remove "$R" 2>&1)"; rc_gh=$?
rm -f "$STUB/FAIL"
if [ "$rc_gh" != 0 ] && [ "$rc_gh" != 1 ]; then ok
else bad "an unreadable gh should refuse with its own exit code, got $rc_gh"; fi
says "the refusal says GitHub could not be read" "could not read" "$out_gh"
says "and passes on what gh said" "error connecting" "$out_gh"
lacks "no worktree is judged removable on an unreadable gh" "REMOVABLE" "$out_gh"
lacks "and none is removed" "REMOVED" "$out_gh"
if exists "$WT/done-kept"; then ok; else bad "an unreadable gh still removed a worktree"; fi

# gh answering with something that is not a list of pull requests is unreadable too.
answer fix/done-kept 'not json at all'
out_junk="$(bash "$TOOL" "$R" 2>&1)"; rc_junk=$?
merged_at fix/done-kept 11 "$(git -C "$WT/done-kept" rev-parse HEAD)"
if [ "$rc_junk" != 0 ]; then ok; else bad "an unparseable gh answer should be refused"; fi
says "an unparseable answer is refused the same way" "could not read" "$out_junk"

echo "shipped-worktrees: --remove removes only what is proven, and names each one"

out_rm="$(bash "$TOOL" --remove "$R" 2>&1)"; rc_rm=$?
if [ "$rc_rm" = 0 ]; then ok; else bad "--remove should exit 0, got $rc_rm: ${out_rm:0:600}"; fi
says "the removal of done-kept is named" "REMOVED" "$(row REMOVED done-kept "$out_rm")"
says "the removal of done-deleted is named" "REMOVED" "$(row REMOVED done-deleted "$out_rm")"
if exists "$WT/done-kept"; then bad "done-kept was not removed"; else ok; fi
if exists "$WT/done-deleted"; then bad "done-deleted was not removed"; else ok; fi
# Their local branches go with them, since their pull requests merged.
for b in fix/done-kept fix/done-deleted; do
  if git -C "$R" rev-parse --verify --quiet "refs/heads/$b" >/dev/null; then
    bad "the local branch $b outlived its removed worktree"
  else ok; fi
done
# Every other worktree and its branch is untouched.
for n in dirty unpushed open never reopened locked inuse; do
  if exists "$WT/$n"; then ok; else bad "--remove removed $n, which was not proven safe"; fi
  if git -C "$R" rev-parse --verify --quiet "refs/heads/fix/$n" >/dev/null; then ok
  else bad "--remove deleted the branch fix/$n"; fi
done
if exists "$WT/detached"; then ok; else bad "--remove removed the detached worktree"; fi
# The dirty worktree's unsaved file is still there.
if [ -f "$WT/dirty/notes.txt" ]; then ok; else bad "the dirty worktree lost its untracked file"; fi
# Remote branches are never touched.
if git -C "$BARE" rev-parse --verify --quiet refs/heads/fix/done-kept >/dev/null; then ok
else bad "--remove deleted a remote branch"; fi
# The primary checkout is where it was, on the branch it was on.
if [ "$(git -C "$R" rev-parse --abbrev-ref HEAD)" = "main" ]; then ok
else bad "--remove moved the primary checkout off main"; fi

# The squatter leaves; now the same worktree is removable, which proves case 9 was kept for the
# process and not for something else about it.
kill "$SQUATTER" 2>/dev/null; wait "$SQUATTER" 2>/dev/null; SQUATTER=""
out_after="$(bash "$TOOL" "$R" 2>&1)"
says "with nobody standing in it the same worktree is removable" "#19" "$(row REMOVABLE inuse "$out_after")"

echo "shipped-worktrees: what it refuses"

notrepo="$WORK/not-a-repo"; mkdir -p "$notrepo"
out_nr="$(bash "$TOOL" "$notrepo" 2>&1)"; rc_nr=$?
if [ "$rc_nr" = 2 ]; then ok; else bad "a directory that is not a checkout should exit 2, got $rc_nr"; fi
says "the refusal names what it was given" "not-a-repo" "$out_nr"

out_flag="$(bash "$TOOL" --delete-everything "$R" 2>&1)"; rc_flag=$?
if [ "$rc_flag" = 2 ]; then ok; else bad "an unknown flag should exit 2, got $rc_flag"; fi

# Run from INSIDE a worktree, it still judges the whole checkout rather than a worktree's view of
# it, and the worktree it was run from is kept because the tool itself is standing in it.
out_in="$(cd "$WT/open" && bash "$TOOL" 2>&1)"
says "run from a worktree it still finds the others" ".claude/worktrees/dirty" "$out_in"

echo "shipped-worktrees: locks left by Claude agents (claude-config#1282)"

# Claude Code locks a running agent's worktree with "claude agent <name> (pid <pid> start <time>)"
# and lifts it when the agent finishes, so an agent that never finished (the Mac going down) left a
# lock that kept a shipped worktree for ever. The lock is read by payload/hooks/lib/agent-lock.sh,
# the same reading check-stale-worktrees.sh uses, so the two cleanups agree: a lock whose pid is
# gone, or whose agent started before the last boot, keeps nothing; a live agent's, a reused pid's,
# an unreadable one and any other lock still keep the worktree. A fake ps reading a table and an
# injected boot time stand in for this machine's processes (L411).
cat > "$WORK/bin/ps" <<'PS'
#!/usr/bin/env bash
pid=""; while [ $# -gt 0 ]; do [ "$1" = -p ] && { pid="$2"; shift; }; shift; done
if [ -n "${PS_FAIL:-}" ]; then echo "ps: simulated failure" >&2; exit 2; fi
line="$(awk -F'\t' -v p="$pid" '$1 == p { print $2; exit }' "$PS_TABLE")"
[ -n "$line" ] || exit 1
printf '%s\n' "$line"
PS
chmod +x "$WORK/bin/ps"
export AGENT_LOCK_PS="$WORK/bin/ps" PS_TABLE="$WORK/ps-table.tsv"
export AGENT_LOCK_BOOT_EPOCH=1791590400   # Sat Oct 10 00:00:00 2026 UTC
printf '5002\tThu Oct 15 12:00:00 2026\n5003\tFri Oct 16 08:30:00 2026\n' > "$PS_TABLE"

# A git that, when told to, refuses one removal (so a lifted lock has to go back), and has a new
# agent take another worktree's lock part way through the run (so it must not be lifted). The
# status it watches for is asked through dc_git (#3355), which writes its settings between the
# folder and the command.
REAL_GIT="$(command -v git)"
mkdir -p "$WORK/lshim"
cat > "$WORK/lshim/git" <<SHIM
#!/usr/bin/env bash
case " \$* " in
  *" worktree remove "*lk-half*)
    if [ -n "\${SHIM_HALF:-}" ]; then rm -f "$WT/lk-half/f.txt"; echo "fatal: simulated stop part way" >&2; exit 128; fi ;;
  *" worktree remove "*lk-refused*)
    if [ -n "\${SHIM_REFUSE:-}" ]; then echo "fatal: simulated refusal" >&2; exit 128; fi ;;
  # A stop part way that also leaves the worktree with a status git cannot give (#3355).
  *" worktree remove "*lk-unread*)
    if [ -n "\${SHIM_UNREAD:-}" ]; then
      rm -f "$WT/lk-unread/f.txt"; printf 'not an index\n' > "$R/.git/worktrees/lk-unread/index"
      echo "fatal: simulated stop part way" >&2; exit 128
    fi ;;
  # A filter that cannot be turned off, appearing at the last moment before one removal: when the
  # removal asks which repository answers in that worktree, after the status it was judged by.
  *lk-125" "*" rev-parse --path-format=absolute --git-common-dir "*)
    if [ -n "\${SHIM_125:-}" ]; then "$REAL_GIT" -C "$R" config 'filter.e=q.clean' cat; fi ;;
  *lk-race" "*" status "*)
    if [ -n "\${SHIM_RACE:-}" ]; then
      "$REAL_GIT" -C "$R" worktree unlock "$WT/lk-race" 2>/dev/null
      "$REAL_GIT" -C "$R" worktree lock --reason "claude agent lk-race (pid 5010 start Sat Oct 17 09:00:00 2026)" "$WT/lk-race" 2>/dev/null
    fi ;;
esac
exec "$REAL_GIT" "\$@"
SHIM
chmod +x "$WORK/lshim/git"

lockof() {  # the lock git holds on a worktree now, or UNLOCKED
  git -C "$R" worktree list --porcelain | awk -v p="worktree $WT/$1" '
    $0 == p { f = 1; next } /^worktree / { f = 0 }
    f && /^locked/ { sub(/^locked ?/, ""); print; found = 1 }
    END { if (!found) print "UNLOCKED" }'
}
locked_agent() {  # locked_agent <name> <PR> <lock reason>: shipped, clean, and locked
  tip="$(agent "$1" "fix/$1")"; merged_at "fix/$1" "$2" "$tip"
  git_q "$R" worktree lock --reason "$3" "$WT/$1"
}
L_DEAD="claude agent lk-dead (pid 5001 start Thu Oct 15 12:00:00 2026)"
L_LIVE="claude agent lk-live (pid 5002 start Thu Oct 15 12:00:00 2026)"
L_REUSED="claude agent lk-reused (pid 5003 start Thu Oct 15 12:00:00 2026)"
L_PREBOOT="claude agent lk-preboot (pid 5004 start Mon Oct  5 12:00:00 2026)"
L_OTHER="kept on an external disk"
L_REFUSED="claude agent lk-refused (pid 5005 start Thu Oct 15 12:00:00 2026)"
L_RACE="claude agent lk-race (pid 5006 start Thu Oct 15 12:00:00 2026)"
locked_agent lk-dead 31 "$L_DEAD"
locked_agent lk-live 32 "$L_LIVE"
locked_agent lk-reused 33 "$L_REUSED"
locked_agent lk-preboot 34 "$L_PREBOOT"
locked_agent lk-other 35 "$L_OTHER"
locked_agent lk-refused 36 "$L_REFUSED"
locked_agent lk-race 37 "$L_RACE"
L_OLDDEAD="claude agent lk-olddead (pid 5008)"
L_OLDLIVE="claude agent lk-oldlive (pid 5002)"
locked_agent lk-olddead 38 "$L_OLDDEAD"
locked_agent lk-oldlive 39 "$L_OLDLIVE"
L_HALF="claude agent lk-half (pid 5007 start Thu Oct 15 12:00:00 2026)"
locked_agent lk-half 40 "$L_HALF"

fixture_built "the agent locks"
out_l="$(bash "$TOOL" "$R" 2>&1)"
says "a shipped worktree whose agent's pid is gone is removable" "#31" "$(row REMOVABLE lk-dead "$out_l")"
says "and says its lock was left by an agent that is gone" "pid 5001 is no longer running" "$(row REMOVABLE lk-dead "$out_l")"
says "one whose agent started before the last boot is removable" "before this machine last booted" "$(row REMOVABLE lk-preboot "$out_l")"
says "a live agent's lock keeps its worktree" "a Claude agent that is still running holds its lock (pid 5002" "$(row KEEP lk-live "$out_l")"
says "a reused pid's lock keeps its worktree, since a start time that does not match cannot prove the agent gone" "pid 5003" "$(row KEEP lk-reused "$out_l")"
says "any other lock keeps its worktree and is quoted" "locked: kept on an external disk" "$(row KEEP lk-other "$out_l")"
if [ "$(lockof lk-dead)" = "$L_DEAD" ]; then ok; else bad "the report lifted a lock (lk-dead is now: $(lockof lk-dead))"; fi
says "an older lock with no start time whose pid nothing has is removable" "#38" "$(row REMOVABLE lk-olddead "$out_l")"
says "an older lock whose pid is running keeps its worktree, since a reuse cannot be ruled out" "pid 5002, which is running, and records no start time" "$(row KEEP lk-oldlive "$out_l")"

out_u="$(PS_FAIL=1 bash "$TOOL" "$R" 2>&1)"
says "with ps unreadable, a lock since the boot keeps its worktree, saying why" "could not be read" "$(row KEEP lk-dead "$out_u")"
says "while one from before the boot needs no ps and is still removable" "#34" "$(row REMOVABLE lk-preboot "$out_u")"

out_r="$(PATH="$WORK/lshim:$PATH" SHIM_REFUSE=1 SHIM_RACE=1 SHIM_HALF=1 bash "$TOOL" --remove "$R" 2>&1)"
says "--remove removes the worktree whose agent's pid is gone" "#31" "$(row REMOVED lk-dead "$out_r")"
if exists "$WT/lk-dead"; then bad "lk-dead is still there after --remove"; else ok; fi
says "and the one whose agent started before the boot" "#34" "$(row REMOVED lk-preboot "$out_r")"
if exists "$WT/lk-preboot"; then bad "lk-preboot is still there after --remove"; else ok; fi
for n in lk-live lk-reused lk-other; do
  if exists "$WT/$n"; then ok; else bad "--remove removed $n, whose lock should have kept it"; fi
done
if [ "$(lockof lk-live)" = "$L_LIVE" ]; then ok; else bad "a live agent's lock was changed (now: $(lockof lk-live))"; fi
if [ "$(lockof lk-reused)" = "$L_REUSED" ]; then ok; else bad "a reused pid's lock was changed (now: $(lockof lk-reused))"; fi
if [ "$(lockof lk-other)" = "$L_OTHER" ]; then ok; else bad "a lock that is not an agent's was changed (now: $(lockof lk-other))"; fi
says "--remove removes the worktree whose older lock names a pid nothing has" "#38" "$(row REMOVED lk-olddead "$out_r")"
if exists "$WT/lk-oldlive"; then ok; else bad "--remove removed lk-oldlive, whose running pid should have kept it"; fi
if [ "$(lockof lk-oldlive)" = "$L_OLDLIVE" ]; then ok; else bad "an older lock with a running pid was changed (now: $(lockof lk-oldlive))"; fi
says "a removal git refuses after the lock is lifted is said" "simulated refusal" "$(row "NOT DONE" lk-refused "$out_r")"
if [ "$(lockof lk-refused)" = "$L_REFUSED" ]; then ok; else bad "the refused worktree's lock was not put back (now: $(lockof lk-refused))"; fi
# Git stopping part way leaves the worktree listed and part deleted. Its dead agent's lock is not put
# back, the same rule as check-stale-worktrees.sh: a person finishing it by hand with one --force
# would otherwise be refused by a lock nobody holds.
says "a removal git stops part way is said" "simulated stop part way" "$(row "NOT DONE" lk-half "$out_r")"
if [ "$(lockof lk-half)" = UNLOCKED ]; then ok; else bad "a part deleted worktree had its dead agent's lock put back (now: $(lockof lk-half))"; fi
says "and says the lock is left off" "is not put back" "$out_r"
says "a lock that changed hands during the run is not lifted" "its lock changed after it was judged" "$(row KEPT lk-race "$out_r")"
if [ "$(lockof lk-race)" = "claude agent lk-race (pid 5010 start Sat Oct 17 09:00:00 2026)" ]; then ok
else bad "the new holder's lock on lk-race was not left in place (now: $(lockof lk-race))"; fi

# Git stopping part way and leaving a status git cannot give (#3355). Whether the worktree was left
# whole or part deleted cannot be told, and until #3355 a failed status read as "no deleted files",
# so the dead agent's lock went back on a worktree that could be part deleted, where it refuses the
# one --force that finishes it. The lock stays off, and the run says the status could not be read.
L_UNREAD="claude agent lk-unread (pid 5009 start Thu Oct 15 12:00:00 2026)"
locked_agent lk-unread 41 "$L_UNREAD"
out_n="$(PATH="$WORK/lshim:$PATH" SHIM_UNREAD=1 bash "$TOOL" --remove "$R" 2>&1)"
says "a removal git stops part way, leaving a status git cannot give, is said" "simulated stop part way" "$(row "NOT DONE" lk-unread "$out_n")"
if [ "$(lockof lk-unread)" = UNLOCKED ]; then ok; else bad "a worktree whose status could not be read after a failed removal had its dead agent's lock put back (now: $(lockof lk-unread))"; fi
says "and says its status could not be read after that" "its status could not be read after that" "$out_n"
says "with the command that finishes it by hand, once a person has looked" "worktree remove --force $WT/lk-unread" "$out_n"
if exists "$WT/lk-unread"; then ok; else bad "lk-unread was removed, though git stopped part way"; fi

# A removal refused before git was asked to remove anything (exit 125), whose status cannot be asked
# for afterwards either: git deleted nothing, so the worktree is whole whatever its status would
# say, and its lock goes back as it was found.
L_125="claude agent lk-125 (pid 5011 start Thu Oct 15 12:00:00 2026)"
locked_agent lk-125 42 "$L_125"
out_t="$(PATH="$WORK/lshim:$PATH" SHIM_125=1 bash "$TOOL" --remove "$R" 2>&1)"
git -C "$R" config --unset 'filter.e=q.clean'
says "a removal refused before git was asked is said as not tried, with why" "its removal was not tried: dc_git: refused" "$(row "NOT DONE" lk-125 "$out_t")"
if [ "$(lockof lk-125)" = "$L_125" ]; then ok; else bad "a worktree git was never asked to remove did not get its lock back (now: $(lockof lk-125))"; fi
if exists "$WT/lk-125"; then ok; else bad "lk-125 was removed, though its removal was refused"; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
