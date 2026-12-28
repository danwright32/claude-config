#!/usr/bin/env bash
# tools/ci-commit-credit.sh fails a pull request whose commits credit Claude as an author, wherever
# the commits were made (claude-config#4173). Driven here against throwaway repositories whose
# commits carry each form of credit, each ordinary line that must pass beside it, and each way the
# range can be unreadable.
#
# The credit lines are assembled from pieces, so this file holds none of them whole.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/ci-commit-credit.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.credit.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-commit-credit: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

WHO="Clau""de"
WHO_L="clau""de"
HOUSE="anthro""pic.com"
TRAILER="Co-authored""-by"
TRAILER_U="CO-AUTHORED""-BY"
MADE="Generated wi""th"
SESSION="$WHO-Session: https://example.invalid/code/session_0123"

# Fixture commits are made with no configuration of the Mac's or the runner's: no hook, no signing
# program and no identity but the one each case names.
fx_git(){ GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git "$@"; }
new_repo(){ # new_repo <name> -> its path, holding one ordinary commit
  local r="$TMPROOT/$1"
  mkdir -p "$r" && fx_git -C "$r" init -q
  commit "$r" "Start" > /dev/null
  printf '%s' "$r"
}
commit(){ # commit <repo> <message> [author name] [author email] [committer name] [committer email] -> its sha
  (
    export GIT_AUTHOR_NAME="${3:-Dan}" GIT_AUTHOR_EMAIL="${4:-dan@example.invalid}"
    export GIT_COMMITTER_NAME="${5:-Dan}" GIT_COMMITTER_EMAIL="${6:-dan@example.invalid}"
    fx_git -C "$1" commit -q --allow-empty -m "$2" && fx_git -C "$1" rev-parse HEAD
  )
}
judge(){ # judge <repo> <base> <head> [GITHUB_ACTIONS value] -> sets out and rc
  out="$(cd "$1" && GITHUB_ACTIONS="${4:-}" bash "$TOOL" "$2" "$3" 2>&1)"; rc=$?
}
# expect_red <check name> <sha that must be named> <text its line must hold>
expect_red(){
  if [ "$rc" -ne 1 ]; then check "$1" "exit $rc, wanted 1: $out"; return; fi
  grep -qF "commit ${2:0:12} " <<< "$out" || { check "$1" "the commit ${2:0:12} is not named: $out"; return; }
  grep -qF -- "$3" <<< "$out" || { check "$1" "the line is not quoted: $out"; return; }
  check "$1" ok
}

if [ ! -f "$TOOL" ]; then
  check "#4173 tools/ci-commit-credit.sh exists, so a pull request's commits are read for credit to $WHO" "no file at $TOOL"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 1
fi

# --- ordinary commits pass, and the count read is said ---------------------------------------------
R="$(new_repo plain)"; base="$(fx_git -C "$R" rev-parse HEAD)"
commit "$R" "Fix the sync"$'\n\n'"$SESSION" > /dev/null
commit "$R" "Say what $WHO read"$'\n\n'"The rule against a $TRAILER line naming $WHO is described here, mid sentence."$'\n'"Regenerated with tools/kit-table.py."$'\n'"$TRAILER: ${WHO_L}-config-sync <sync@localhost>" > /dev/null
head="$(commit "$R" "A sync commit" "${WHO_L}-config-sync" "sync@localhost" "GitHub" "noreply@github.com")"
judge "$R" "$base" "$head"
[ "$rc" -eq 0 ] && grep -q '3 commit(s)' <<< "$out" \
  && check "#4173 commits with a session line, prose about the rule and the sync's own name pass, and the count read is said" ok \
  || check "#4173 commits with a session line, prose about the rule and the sync's own name pass, and the count read is said" "exit $rc: $out"

# --- each form of credit is red, naming the commit and the line -------------------------------------
R="$(new_repo trailer)"; base="$(fx_git -C "$R" rev-parse HEAD)"
line="$TRAILER: $WHO <noreply@$HOUSE>"
bad="$(commit "$R" "Add a thing"$'\n\n'"Body."$'\n\n'"$line"$'\n'"$SESSION")"
judge "$R" "$base" "$bad"
expect_red "#4173 a co-author line naming $WHO is red, naming the commit and the line" "$bad" "$line"
grep -q 'message line 5' <<< "$out" \
  && check "#4173 the line is named by its place in the message" ok \
  || check "#4173 the line is named by its place in the message" "$out"

R="$(new_repo trailer-case)"; base="$(fx_git -C "$R" rev-parse HEAD)"
line="  ${TRAILER_U} : ${WHO_L} opus 5 <x@example.invalid>"
bad="$(commit "$R" "Add a thing"$'\n\n'"$line")"
judge "$R" "$base" "$bad"
expect_red "#4173 the co-author line is read whatever its case and spacing" "$bad" "${TRAILER_U} : ${WHO_L} opus 5"

R="$(new_repo trailer-house)"; base="$(fx_git -C "$R" rev-parse HEAD)"
line="$TRAILER: An Assistant <noreply@$HOUSE>"
bad="$(commit "$R" "Add a thing"$'\n\n'"$line")"
judge "$R" "$base" "$bad"
expect_red "#4173 a co-author line naming only the maker's address is red" "$bad" "$line"

R="$(new_repo made-with)"; base="$(fx_git -C "$R" rev-parse HEAD)"
line="$(printf '\xF0\x9F\xA4\x96') $MADE [$WHO Code](https://example.invalid/code)"
bad="$(commit "$R" "Add a thing"$'\n\n'"$line")"
judge "$R" "$base" "$bad"
expect_red "#4173 the harness's made with line is red, behind its mark and bracket" "$bad" "$MADE [$WHO Code]"

R="$(new_repo author)"; base="$(fx_git -C "$R" rev-parse HEAD)"
bad="$(commit "$R" "Add a thing" "$WHO" "noreply@$HOUSE")"
judge "$R" "$base" "$bad"
expect_red "#4173 a commit authored under $WHO's name is red, since a squash copies it onto main as a co-author" "$bad" "author: $WHO <noreply@$HOUSE>"

R="$(new_repo committer)"; base="$(fx_git -C "$R" rev-parse HEAD)"
bad="$(commit "$R" "Add a thing" "Dan" "dan@example.invalid" "${WHO_L}[bot]" "1+bot@users.noreply.github.com")"
judge "$R" "$base" "$bad"
expect_red "#4173 a commit committed under $WHO's name is red" "$bad" "committer: ${WHO_L}[bot] <1+bot@users.noreply.github.com>"

# --- every credited commit is named, and only those ------------------------------------------------
R="$(new_repo several)"; base="$(fx_git -C "$R" rev-parse HEAD)"
one="$(commit "$R" "First"$'\n\n'"$TRAILER: $WHO <a@example.invalid>")"
good="$(commit "$R" "Second"$'\n\n'"$SESSION")"
two="$(commit "$R" "Third" "$WHO Code" "c@example.invalid")"
head="$(commit "$R" "Fourth")"
judge "$R" "$base" "$head"
if [ "$rc" -eq 1 ] && grep -qF "commit ${one:0:12} " <<< "$out" && grep -qF "commit ${two:0:12} " <<< "$out" \
  && ! grep -qF "${good:0:12}" <<< "$out" && ! grep -qF "${head:0:12} \"" <<< "$out" && grep -q '2 of 4 commit(s)' <<< "$out"; then
  check "#4173 two credited commits of four are both named, the clean two are not, and the count says 2 of 4" ok
else
  check "#4173 two credited commits of four are both named, the clean two are not, and the count says 2 of 4" "exit $rc: $out"
fi
grep -qF "$WHO-Session" <<< "$out" \
  && check "#4173 the red message says a session line is not credit" ok \
  || check "#4173 the red message says a session line is not credit" "$out"

# --- only the commits the pull request adds are judged ---------------------------------------------
R="$(new_repo base-holds-one)"
commit "$R" "Old, already on main"$'\n\n'"$TRAILER: $WHO <a@example.invalid>" > /dev/null
base="$(fx_git -C "$R" rev-parse HEAD)"
head="$(commit "$R" "New and clean")"
judge "$R" "$base" "$head"
[ "$rc" -eq 0 ] && grep -q '1 commit(s)' <<< "$out" \
  && check "#4173 a credited commit already under the base is not this pull request's, so it passes" ok \
  || check "#4173 a credited commit already under the base is not this pull request's, so it passes" "exit $rc: $out"

# --- a range that cannot be read is red in its own words, never green -------------------------------
judge "$R" "$head" "$head"
[ "$rc" -eq 2 ] && grep -qi 'no commit' <<< "$out" \
  && check "#4173 a range holding no commit is not a pass: exit 2, saying nothing was checked" ok \
  || check "#4173 a range holding no commit is not a pass: exit 2, saying nothing was checked" "exit $rc: $out"
judge "$R" "$base" "0123456789012345678901234567890123456789"
[ "$rc" -eq 2 ] && grep -q '0123456789012345678901234567890123456789' <<< "$out" \
  && check "#4173 a head this checkout does not hold is exit 2, naming it" ok \
  || check "#4173 a head this checkout does not hold is exit 2, naming it" "exit $rc: $out"
out="$(cd "$R" && bash "$TOOL" "$base" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] \
  && check "#4173 one argument where two are needed is exit 2" ok \
  || check "#4173 one argument where two are needed is exit 2" "exit $rc: $out"
mkdir -p "$TMPROOT/no-repo"
out="$(cd "$TMPROOT/no-repo" && GIT_CEILING_DIRECTORIES="$TMPROOT" bash "$TOOL" "$base" "$head" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] \
  && check "#4173 run outside any repository it is exit 2" ok \
  || check "#4173 run outside any repository it is exit 2" "exit $rc: $out"

# --- nothing a commit says can be read by the runner as a command ------------------------------------
R="$(new_repo commands)"; base="$(fx_git -C "$R" rev-parse HEAD)"
bad="$(commit "$R" "::error title=forged::a subject shaped like a command"$'\n\n'"::notice::a body line shaped like one"$'\n'"$TRAILER: $WHO <a@example.invalid> ::warning::x")"
judge "$R" "$base" "$bad"
[ "$rc" -eq 1 ] && ! grep -qE '^[[:space:]]*::' <<< "$out" \
  && check "#4173 off the runner no output line opens with a workflow command, whatever the commit says" ok \
  || check "#4173 off the runner no output line opens with a workflow command, whatever the commit says" "exit $rc: $out"
judge "$R" "$base" "$bad" true
cmds="$(grep -E '^[[:space:]]*::' <<< "$out")"
if [ "$rc" -eq 1 ] && [ "$(grep -c . <<< "$cmds")" -eq 1 ] && grep -qE "^::error title=[A-Za-z ]+::[^:]*${bad:0:12}[^:]*$" <<< "$cmds" && ! grep -q forged <<< "$cmds"; then
  check "#4173 on the runner the one command is the tool's own error, holding the commit's id and none of its words" ok
else
  check "#4173 on the runner the one command is the tool's own error, holding the commit's id and none of its words" "exit $rc: $cmds"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
