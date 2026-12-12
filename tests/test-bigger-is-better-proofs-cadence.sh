#!/usr/bin/env bash
# When the bigger is better guard's proofs run (claude-config#4185). They are real headless
# sessions, about 73 seconds of them, and Dan's answer of 2026-12-12 was to run them "Only when a
# change touches the guard files (saves the usage and time on every other push)".
#
# tests/bigger-is-better-proofs-touched.sh decides, from the files that differ between the
# checkout as it stands and where it left origin/main, and tests/test-bigger-is-better-proofs.sh
# asks it before starting anything. This suite holds both, in throwaway repositories with real
# git and no session:
#   - what counts as touching: each path the proofs exercise, committed, staged, unstaged, new and
#     not yet tracked, deleted, or renamed away, and no path that only looks like one;
#   - what the change is: the branch's own files against its merge base with origin/main, so what
#     main gained meanwhile is not the branch's, and on main itself the head commit;
#   - what it does when it cannot tell (no checkout, no origin/main, no parent): it runs;
#   - that the caller's git variables, which a push hook exports, do not move the question to
#     another repository;
#   - that the proofs suite says SUITE-PART-UNMEASURED with the reason and counts no pass when it
#     does not run, and goes on to run when the change touches the guard or the run was asked for
#     by name;
#   - that the list of what the proofs exercise holds every file and mod the proofs suite and its
#     script name, so a file added to them cannot be left off it.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

LIB="$DIR/bigger-is-better-proofs-touched.sh"
SUITE="$DIR/test-bigger-is-better-proofs.sh"
SCRIPT="$DIR/bigger-is-better-proofs.py"
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok: $1"; }
bad() { fail=$((fail + 1)); echo "FAIL: $1 ($2)"; }
finish() { printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; exit $?; }

command -v git >/dev/null 2>&1 || { echo "SUITE-PART-UNMEASURED when the bigger is better guard's proofs run: there is no git to build a repository with"; finish; }
[ -f "$LIB" ] || { bad "the rule for when the proofs run is in tests/bigger-is-better-proofs-touched.sh" "no such file"; finish; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-proofs-cadence.XXXXXX")" || { bad "a throwaway folder could be made" "mktemp failed"; finish; }
case "${WORK%/}" in ''|/|"${HOME%/}") bad "a throwaway folder could be made" "it came back as '$WORK'"; finish ;; esac
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home"

# Real git, with none of this run's own settings or variables.
g() { local repo="$1"; shift; env -i HOME="$WORK/home" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 git -C "$repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c init.defaultBranch=main "$@"; }
put() { mkdir -p "$(dirname "$1/$2")" && printf '%s\n' "${3:-x}" >"$1/$2"; }

# A repository with main pushed to an origin beside it. Main holds a file in the guard's folder, a
# file of the proofs and a file that is neither.
make() {
  local repo="$WORK/$1"
  mkdir -p "$repo" "$WORK/$1.origin"
  {
    g "$WORK/$1.origin" init -q --bare -b main &&
      g "$repo" init -q -b main &&
      put "$repo" README.md &&
      put "$repo" payload/mods/bigger-is-better/hooks/watcher.ts &&
      put "$repo" tests/bigger-is-better-proofs.py &&
      put "$repo" .gitignore 'ignored/' &&
      g "$repo" add . && g "$repo" commit -q -m start &&
      put "$repo" docs/notes.md && g "$repo" add . && g "$repo" commit -q -m notes &&
      g "$repo" remote add origin "$WORK/$1.origin" && g "$repo" push -q -u origin main
  } >"$WORK/make.err" 2>&1 || { bad "the fixture repository $1 could be made" "$(tr '\n' ' ' <"$WORK/make.err" | cut -c1-300)"; finish; }
}

# What the rule says of a checkout: "<status>|<why>". Run with the caller's variables as given.
decide() { ( . "$LIB"; proofs_touched "$1"; printf '%s|%s' "$?" "$PROOFS_TOUCHED_WHY" ); }
expect() {   # $1 = name  $2 = checkout  $3 = the status expected  $4 = text the why must hold
  local got; got="$(decide "$2" 2>&1)"
  if [ "${got%%|*}" = "$3" ] && [[ "${got#*|}" == *"$4"* ]] && [ -n "${got#*|}" ]; then ok "$1"; else bad "$1" "expected $3 with '$4', got '$got'"; fi
}
TOUCHED=0
UNTOUCHED=1
CANNOT_TELL=2

make repo
R="$WORK/repo"
fresh() { { g "$R" reset -q --hard && g "$R" clean -q -fdx && g "$R" checkout -q -B "$1" main; } >/dev/null 2>&1 || { bad "the fixture repository could be put back on main for $1" "git failed"; finish; }; }
commit() { g "$R" add -A . >/dev/null 2>&1 && g "$R" commit -q -m "$1" >/dev/null 2>&1; }

# ---- What counts as touching ----

fresh readme-only; put "$R" README.md changed; commit readme
expect "a branch whose only change is a file the proofs do not exercise does not touch the guard, and the reason counts the files and names origin/main" "$R" "$UNTOUCHED" "none of the 1 file that differs from origin/main"

exercised="$( . "$LIB"; proofs_exercised_paths )"
[ -n "$exercised" ] || bad "the rule lists the paths the proofs exercise" "the list is empty"
while IFS= read -r path; do
  [ -n "$path" ] || continue
  case "$path" in */) file="${path}deep/inside/new-file.ts" ;; *) file="$path" ;; esac
  fresh one-path; put "$R" "$file" changed; commit "touch $file"
  expect "a branch that changes $file touches the guard, and the reason names the file" "$R" "$TOUCHED" "$file"
done <<EOF
$exercised
EOF

for near in payload/mods/bigger-is-better-notes/x.ts payload/mods/goal-box/hooks/x.ts tests/test-bigger-is-better-skill.sh tests/bigger-is-better-proofs.py.orig \
  payload/skills/bigger-is-better/SKILL.md docs/payload/mods/bigger-is-better/x.md payload/hooks/lib/hang-wait.sh.orig payload/mods/mod-kit.md; do
  fresh near-miss; put "$R" "$near" changed; commit "near $near"
  expect "a branch that changes only $near, which looks like a path the proofs exercise and is not one, does not touch the guard" "$R" "$UNTOUCHED" "none of the 1 file"
done

fresh unstaged; put "$R" README.md changed; commit readme; put "$R" payload/mods/bigger-is-better/hooks/watcher.ts edited
expect "an edit to a guard file that is not yet staged touches the guard" "$R" "$TOUCHED" "payload/mods/bigger-is-better/hooks/watcher.ts"
g "$R" add payload/mods/bigger-is-better/hooks/watcher.ts
expect "an edit to a guard file that is staged and not committed touches the guard" "$R" "$TOUCHED" "payload/mods/bigger-is-better/hooks/watcher.ts"

fresh untracked; put "$R" README.md changed; commit readme; put "$R" payload/mods/bigger-is-better/hooks/brand-new.ts
expect "a new guard file git does not track yet touches the guard" "$R" "$TOUCHED" "payload/mods/bigger-is-better/hooks/brand-new.ts"

fresh ignored; put "$R" README.md changed; commit readme; put "$R" payload/mods/bigger-is-better/ignored/types.d.ts
expect "a file under the guard's folder that git ignores, as the engine's own types are, does not touch the guard" "$R" "$UNTOUCHED" "none of the 1 file"

fresh deleted; g "$R" rm -q payload/mods/bigger-is-better/hooks/watcher.ts; commit delete
expect "a branch that deletes a guard file touches the guard" "$R" "$TOUCHED" "payload/mods/bigger-is-better/hooks/watcher.ts"

fresh renamed; mkdir -p "$R/docs"; g "$R" mv payload/mods/bigger-is-better/hooks/watcher.ts docs/watcher.ts; commit rename
expect "a branch that renames a guard file out of the guard's folder touches the guard, by the path it left" "$R" "$TOUCHED" "payload/mods/bigger-is-better/hooks/watcher.ts"

fresh odd-name; put "$R" 'payload/mods/bigger-is-better/hooks/a "quoted" name.ts'; commit odd
expect "a guard file whose name git prints in quotes still touches the guard" "$R" "$TOUCHED" "payload/mods/bigger-is-better/hooks/a"

# ---- What the change is ----

# Main gains a guard change after the branch was cut. That is main's change, not the branch's.
make moved
M="$WORK/moved"
{ g "$M" checkout -q -b feature && put "$M" README.md changed && g "$M" add -A . && g "$M" commit -q -m readme &&
  g "$M" checkout -q main && put "$M" payload/mods/bigger-is-better/hooks/watcher.ts main-moved && g "$M" add -A . && g "$M" commit -q -m guard &&
  g "$M" push -q origin main && g "$M" checkout -q feature; } >/dev/null 2>&1
expect "a guard change main gained after the branch was cut is not the branch's: the branch does not touch the guard" "$M" "$UNTOUCHED" "none of the 1 file that differs from origin/main"
g "$M" checkout -q main >/dev/null 2>&1
expect "on main itself, level with origin/main, the change is the head commit: one that changed a guard file touches the guard" "$M" "$TOUCHED" "payload/mods/bigger-is-better/hooks/watcher.ts differs from the commit before the head commit"
{ put "$M" README.md again && g "$M" add -A . && g "$M" commit -q -m readme-on-main && g "$M" push -q origin main; } >/dev/null 2>&1
expect "on main itself a head commit that changed no guard file does not touch the guard, and the reason says it read the head commit" "$M" "$UNTOUCHED" "none of the 1 file that differs from the commit before the head commit"
put "$M" tests/bigger-is-better-proofs.py edited-on-main
expect "on main itself an edit to a proofs file that is not committed touches the guard" "$M" "$TOUCHED" "tests/bigger-is-better-proofs.py"
g "$M" checkout -q -- tests/bigger-is-better-proofs.py >/dev/null 2>&1
g "$M" checkout -q -b just-cut >/dev/null 2>&1
expect "a branch just cut from main with nothing of its own is read as main is, by the head commit" "$M" "$UNTOUCHED" "the commit before the head commit"

# ---- When it cannot tell, it runs ----

mkdir -p "$WORK/plain/tests"
expect "a folder that is no git checkout cannot be told, which runs the proofs" "$WORK/plain" "$CANNOT_TELL" "not a git checkout"

mkdir -p "$WORK/no-origin"
{ g "$WORK/no-origin" init -q -b main && put "$WORK/no-origin" README.md && g "$WORK/no-origin" add . && g "$WORK/no-origin" commit -q -m start; } >/dev/null 2>&1
expect "a checkout that knows no origin/main cannot be told, which runs the proofs" "$WORK/no-origin" "$CANNOT_TELL" "origin/main is not known"

fresh nested-root; mkdir -p "$R/nested/tests"
expect "a folder inside another checkout is not that checkout's root, so it cannot be told, which runs the proofs" "$R/nested" "$CANNOT_TELL" "not the root of a git checkout"

make root-only
O="$WORK/root-only"
{ g "$O" checkout -q --orphan lone && g "$O" commit -q -m lone && g "$O" branch -q -f main lone && g "$O" checkout -q main && g "$O" push -q -f origin main; } >/dev/null 2>&1
expect "on main with a head commit that has no parent it cannot be told, which runs the proofs" "$O" "$CANNOT_TELL" "no parent"

make unrelated
U="$WORK/unrelated"
{ g "$U" checkout -q --orphan apart && put "$U" README.md apart && g "$U" add -A . && g "$U" commit -q -m apart; } >/dev/null 2>&1
expect "a branch that shares no commit with origin/main cannot be told, which runs the proofs" "$U" "$CANNOT_TELL" "share no commit"

# ---- The caller's git variables ----

# A push hook exports GIT_DIR and GIT_INDEX_FILE to what it starts. The question stays with the
# checkout the suite is in, whichever way the other repository would have answered.
fresh readme-only-again; put "$R" README.md changed; commit readme
put "$M" payload/mods/bigger-is-better/hooks/watcher.ts not-committed
expect "control: the other repository's own change touches the guard" "$M" "$TOUCHED" "payload/mods/bigger-is-better/hooks/watcher.ts"
got="$(GIT_DIR="$M/.git" GIT_WORK_TREE="$M" GIT_INDEX_FILE="$M/.git/index" decide "$R" 2>&1)"
if [ "${got%%|*}" = "$UNTOUCHED" ]; then ok "the caller's git variables naming a repository whose change touches the guard do not make this checkout's change touch it"; else bad "the caller's git variables naming a repository whose change touches the guard do not make this checkout's change touch it" "$got"; fi
fresh guard-again; put "$R" payload/mods/bigger-is-better/hooks/watcher.ts changed; commit guard
got="$(GIT_DIR="$WORK/no-origin/.git" GIT_WORK_TREE="$WORK/no-origin" decide "$R" 2>&1)"
if [ "${got%%|*}" = "$TOUCHED" ]; then ok "the caller's git variables naming a repository with nothing to tell do not hide this checkout's guard change"; else bad "the caller's git variables naming a repository with nothing to tell do not hide this checkout's guard change" "$got"; fi

# ---- The proofs suite asks before it starts anything ----

# A copy of the proofs suite, the rule and the libraries they load, in a checkout of its own. It is
# handed a claude that is not there, so a run that goes on past the question fails at once, by
# name, and starts no session.
make wired
W="$WORK/wired"
mkdir -p "$W/tests" "$W/payload/hooks"
cp "$SUITE" "$LIB" "$W/tests/" && cp -R "$ROOT/payload/hooks/lib" "$W/payload/hooks/lib" || { bad "the proofs suite could be copied into a fixture checkout" "cp failed"; finish; }
{ g "$W" add -A . && g "$W" commit -q -m suite && g "$W" push -q origin main && g "$W" checkout -q -b feature && put "$W" README.md changed && g "$W" add -A . && g "$W" commit -q -m readme; } >/dev/null 2>&1
run_suite() { ( cd "$W" && env -u BIB_PROOFS_ALWAYS -u BIB_PROOFS_MOD -u BIB_PROOFS_REAL_ENGINE -u MODS_CLAUDE "$@" BIB_PROOFS_CLAUDE="$WORK/no-claude-here" bash "$W/tests/test-bigger-is-better-proofs.sh" ${ARGS:-} 2>&1 ); }
ARGS=""
out="$(run_suite)"; rc=$?
name="a change that touches nothing the proofs exercise: the suite starts nothing, says SUITE-PART-UNMEASURED with the reason, counts no pass and no failure, and exits 0"
if [ "$rc" -eq 0 ] && [ "$(grep -c '^SUITE-PART-UNMEASURED ' <<<"$out")" = 1 ] && grep -q '^SUITE-PART-UNMEASURED .*not run.*none of the 1 file that differs from origin/main' <<<"$out" \
  && grep -qx 'SUITE-RESULT passed=0 failed=0' <<<"$out" && ! grep -qE '^(ok|FAIL)' <<<"$out" && ! grep -q 'Proving on' <<<"$out"; then ok "$name"; else bad "$name" "exit $rc: $(tr '\n' ' ' <<<"$out" | cut -c1-500)"; fi
name="the line that says the proofs were not run says how to run them anyway"
if grep -q '^SUITE-PART-UNMEASURED .*BIB_PROOFS_ALWAYS=1' <<<"$out"; then ok "$name"; else bad "$name" "$(tr '\n' ' ' <<<"$out" | cut -c1-400)"; fi

went_on() {   # $1 = name: the run went past the question, to the claude it was handed, which is not there
  if [ "$rc" -ne 0 ] && grep -q '^FAIL: the claude this run was given' <<<"$out" && ! grep -q '^SUITE-PART-UNMEASURED ' <<<"$out"; then ok "$1"; else bad "$1" "exit $rc: $(tr '\n' ' ' <<<"$out" | cut -c1-500)"; fi
}
out="$(run_suite BIB_PROOFS_ALWAYS=1)"; rc=$?
went_on "BIB_PROOFS_ALWAYS=1 runs the proofs whatever the change touches"
ARGS="baseline"; out="$(run_suite)"; rc=$?; ARGS=""
went_on "a run that names a proof was asked for, and runs whatever the change touches"
out="$(run_suite BIB_PROOFS_MOD="$WORK/another-guard")"; rc=$?
went_on "a run handed another copy of the guard to prove was asked for, and runs whatever the change touches"
put "$W" payload/mods/bigger-is-better/hooks/watcher.ts edited
out="$(run_suite)"; rc=$?
went_on "a change that touches a guard file: the suite goes on to run the proofs"
name="a run that goes on says which file sent it"
if grep -q 'payload/mods/bigger-is-better/hooks/watcher.ts' <<<"$out"; then ok "$name"; else bad "$name" "$(tr '\n' ' ' <<<"$out" | cut -c1-400)"; fi
g "$W" checkout -q -- payload/mods/bigger-is-better/hooks/watcher.ts >/dev/null 2>&1
rm -rf "$W/.git"
out="$(run_suite)"; rc=$?
went_on "a tree that is no git checkout cannot be told, and the suite goes on to run the proofs"

# ---- The list holds what the proofs suite and its script name ----

listed() { grep -qxF -- "$1" <<<"$exercised"; }
missing=""
for lib in $(grep -oE 'payload/hooks/lib/[a-z0-9-]+\.sh' "$SUITE" | sort -u); do listed "$lib" || missing="$missing $lib"; done
for named in $(grep -oE '\$DIR/[A-Za-z0-9._-]+' "$SUITE" | sed 's|^\$DIR/|tests/|' | sort -u); do [ -f "$ROOT/$named" ] && { listed "$named" || missing="$missing $named"; }; done
listed "tests/$(basename "$SUITE")" || missing="$missing tests/$(basename "$SUITE")"
for lib in suite-isolation.sh kill-tree.sh pid-lock.sh recorded-pid.sh; do
  grep -q -- "$lib" "$ROOT/payload/hooks/lib/suite-deadline.sh" && { listed "payload/hooks/lib/$lib" || missing="$missing payload/hooks/lib/$lib"; }
done
name="every library and file the proofs suite names is on the list of what the proofs exercise"
if [ -z "$missing" ] && grep -q 'payload/hooks/lib/suite-deadline.sh' "$SUITE"; then ok "$name"; else bad "$name" "not listed:$missing"; fi

missing=""
seen=0
for mod in "$ROOT"/payload/mods/*/; do
  mod="$(basename "$mod")"
  grep -q -- "'$mod'" "$SCRIPT" || continue
  seen=$((seen + 1))
  listed "payload/mods/$mod/" || missing="$missing $mod"
done
name="every mod the proofs script loads is on the list of what the proofs exercise"
if [ -z "$missing" ] && [ "$seen" -ge 2 ]; then ok "$name"; else bad "$name" "it names $seen mods; not listed:$missing"; fi
name="the proofs suite copies the mods the list names, from the list itself"
if grep -q 'for m in \$PROOFS_MODS' "$SUITE" && ! grep -qE 'for m in mod-kit ' "$SUITE"; then ok "$name"; else bad "$name" "the suite does not loop over PROOFS_MODS"; fi
missing=""
while IFS= read -r path; do [ -e "$ROOT/$path" ] || missing="$missing $path"; done <<EOF
$exercised
EOF
name="every path on the list is in this checkout"
if [ -z "$missing" ]; then ok "$name"; else bad "$name" "not here:$missing"; fi

finish
