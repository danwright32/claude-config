#!/usr/bin/env bash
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
mwr_other_mac "$WORKDIR/offline/acme/widget.git"

ELSE="$(cd "$WORKDIR" && pwd -P)/elsewhere"
git init -q "$ELSE"
ALIAS_CONF="$WORKDIR/alias.gitconfig"
printf '[include]\n\tpath = %s\n[url "https://github.com/"]\n\tinsteadOf = gh:\n' "$GIT_CONFIG_GLOBAL" > "$ALIAS_CONF"
STAND_IN="s3cr3t-stand-in"

origin(){ git -C "$ELSE" remote remove origin 2>/dev/null; [ -z "$1" ] || git -C "$ELSE" remote add origin "$1"; }
world(){ fresh "$OLD" 0 "${1:-$GREEN}"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"; }
from_else(){ (cd "$ELSE" && mwr_helper "$@" 2>&1); }
gh_calls(){ cat "$ST/gh-calls" 2>/dev/null; }
tickets(){ find "$MWR_TURN_DIR" -type f 2>/dev/null | wc -l | tr -d ' '; }
turn_made(){ if [ -e "$MWR_TURN_DIR" ]; then echo yes; else echo no; fi; }
shared_made(){ if [ -e "$MWR_SHARED_TURN_DIR" ]; then echo yes; else echo no; fi; }
stopped_at_once(){
  check_eq "#5822 $1: it is refused, exit 64" "64" "$rc"
  check_eq "#5822 $1: before any call to GitHub" "" "$(gh_calls)"
  check_eq "#5822 $1: with no ticket in this Mac's turn, whose folder was never made" "0 no" "$(tickets) $(turn_made)"
  check_eq "#5822 $1: and none in the turn both Macs share, whose folder was never made and whose lease is untaken" "no " "$(shared_made) $(lease_tip)"
  check "#5822 $1: saying it stopped before taking a place in line" "It stopped before taking a place in line to merge, and nothing was merged." "$out"
  check "#5822 $1: and to run it from a checkout of the repository asked for" "Run it again from a checkout of acme/widget." "$out"
  check_not "#5822 $1: never printing a credential an origin carries" "$STAND_IN" "$out"
}

world "$PENDING"; origin https://github.com/acme/widget.git
on_sleep "find \"$MWR_TURN_DIR\" -type f | wc -l | tr -d ' ' > \"\$ST/tickets-during\"; git -C '$LEASE_REPO' rev-parse -q --verify refs/merge-turn/lease > \"\$ST/lease-during\""
out="$(MWR_MAX_POLLS=2 from_else 7 --repo acme/widget --squash)"; rc=$?
check_eq "#5822 (control) a run from a checkout of the repository asked for, still waiting, runs out of looks" "3" "$rc"
check_eq "#5822 (control) and the probes see the ticket it held in this Mac's turn while it waited, and the folders it made" "yes yes yes" "$([ "$(cat "$ST/tickets-during" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no) $(turn_made) $(shared_made)"

world; origin https://github.com/acme/widget.git
out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
check "#5822 (control) a merge from a checkout of the repository asked for takes the turn both Macs share" "Took the turn both Macs share to merge in acme/widget" "$out"
check_eq "#5822 (control) and merges" "0 1" "$rc $(count gh-calls 'pr merge')"

world; origin https://github.com/acme/gadget.git
out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
stopped_at_once "another repository's folder"
check "#5822 another repository's folder: it names the folder's repository and the one asked for" "this folder ($ELSE) is a checkout of acme/gadget, not of acme/widget, the repository --repo names" "$out"
check "#5822 another repository's folder: and says what to do for a repository that was renamed or moved" "Only if acme/gadget and acme/widget are one repository, renamed or moved, which this helper cannot tell, set this checkout's origin to the address of acme/widget" "$out"
check_not "#5822 another repository's folder: it took no turn" "Took the turn" "$out"
check_eq "#5822 another repository's folder: nothing was merged" "0" "$(count gh-calls 'pr merge')"

world; origin https://github.com/acme/gadget.git
LOG="$WORKDIR/folder.log"; rm -f "$LOG"
out="$(from_else 7 --repo acme/widget --squash --log="$LOG")"; rc=$?
check "#5822 a log of such a run ends with what the exit means, the folder named as a cause" "exit 64: refused before it began, for its arguments or the folder it was run from; nothing was merged." "$(tail -1 "$LOG" 2>/dev/null)"

while IFS='|' read -r what url named; do
  [ -n "$what" ] || continue
  world; origin "$url"
  out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
  stopped_at_once "$what"
  check "#5822 $what: it names the folder's repository and the one asked for" "is a checkout of $named, not of acme/widget" "$out"
done <<EOF
another repository's folder, its origin an ssh address|git@github.com:acme/gadget.git|acme/gadget
another repository's folder, its origin an ssh:// address|ssh://git@github.com/acme/gadget.git|acme/gadget
another repository's folder, its origin carrying a credential|https://x-access-token:$STAND_IN@github.com/acme/gadget.git|acme/gadget
a repository whose name only starts as the one asked for|https://github.com/acme/widget-two.git|acme/widget-two
a repository of the same name under another owner|https://github.com/other/widget.git|other/widget
EOF

world; origin gh:acme/gadget
out="$(GIT_CONFIG_GLOBAL="$ALIAS_CONF" from_else 7 --repo acme/widget --squash)"; rc=$?
stopped_at_once "another repository's folder, its origin a short name git expands"
check "#5822 another repository's folder, its origin a short name git expands: it names the folder's repository" "is a checkout of acme/gadget, not of acme/widget" "$out"

while IFS='|' read -r what url; do
  [ -n "$what" ] || continue
  world; origin "$url"
  out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
  stopped_at_once "$what"
  check "#5822 $what: in its own words" "the origin of this folder ($ELSE) does not read as the address of a GitHub repository" "$out"
  check_not "#5822 $what: not as another repository's checkout" "is a checkout of" "$out"
done <<EOF
an origin on another host|https://gitlab.example/acme/widget.git
an origin on a host that only starts as GitHub's|https://github.com.example/acme/widget.git
an origin on a host that only ends as GitHub's|https://notgithub.com/acme/widget.git
an origin on another host, carrying a credential|https://x-access-token:$STAND_IN@gitlab.example/acme/widget.git
an origin that is a folder on this Mac|$WORKDIR/offline/acme/widget.git
EOF

world; origin ""
out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
stopped_at_once "a checkout with no origin"
check "#5822 a checkout with no origin: in its own words" "this folder ($ELSE) is a checkout with no origin" "$out"
check_not "#5822 a checkout with no origin: not as an origin that does not read" "does not read as" "$out"

world
out="$(cd "$WORKDIR" && mwr_helper 7 --repo acme/widget --squash 2>&1)"; rc=$?
check_eq "#5822 a folder that is no checkout: it is refused, exit 64, before any call to GitHub" "64 " "$rc $(gh_calls)"
check "#5822 a folder that is no checkout: in its own words" "run it from a checkout of the repository" "$out"
check_not "#5822 a folder that is no checkout: not as a checkout with no origin" "with no origin" "$out"
check_not "#5822 a folder that is no checkout: nor as another repository's" "is a checkout of" "$out"

check_eq "#5822 (fixture) git reads the harness checkout's origin, written as GitHub's address, as a folder on this Mac" "$WORKDIR/offline/acme/widget.git" "$(git -C "$REPO" remote get-url origin)"
world
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#5822 a right folder whose GitHub address git sends elsewhere goes on and merges" "0 1" "$rc $(count gh-calls 'pr merge')"

while IFS='|' read -r what url; do
  [ -n "$what" ] || continue
  world; origin "$url"
  out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
  check_eq "#5822 a right folder goes on and merges, its origin $what ($url)" "0 1" "$rc $(count gh-calls 'pr merge')"
  world; origin "$url"
  printf 'Refusing to merge: no lessons review of this head.' > "$ST/review-gate-refuse"
  out="$(from_else 7 --repo acme/widget --squash)"; rc=$?
  check_eq "#5822 and a head with no lessons review is still never merged from it, its origin $what" "1 0" "$rc $(count gh-calls 'pr merge')"
  check "#5822 stopped in the review gate's words, its origin $what" "no lessons review of this head" "$out"
done <<EOF
an https address|https://github.com/acme/widget.git
an https address with no .git|https://github.com/acme/widget
an https address ending in a slash|https://github.com/acme/widget/
an https address in another case|https://github.com/Acme/Widget.git
an https address with the host in another case|https://GitHub.com/acme/widget.git
an https address with a user name|https://someone@github.com/acme/widget.git
an ssh address|git@github.com:acme/widget.git
an ssh address with no .git|git@github.com:acme/widget
an ssh:// address|ssh://git@github.com/acme/widget.git
an ssh:// address on the https port|ssh://git@ssh.github.com:443/acme/widget.git
an ssh address on the https port's host|git@ssh.github.com:acme/widget.git
an ssh address with a slash before the owner|git@github.com:/acme/widget.git
a git:// address|git://github.com/acme/widget.git
an https address on GitHub's www host|https://www.github.com/acme/widget.git
EOF

world; origin gh:acme/widget
out="$(GIT_CONFIG_GLOBAL="$ALIAS_CONF" from_else 7 --repo acme/widget --squash)"; rc=$?
check_eq "#5822 (fixture) git expands the short name to GitHub's address" "https://github.com/acme/widget" "$(GIT_CONFIG_GLOBAL="$ALIAS_CONF" git -C "$ELSE" remote get-url origin)"
check_eq "#5822 a right folder goes on and merges, its origin a short name git expands" "0 1" "$rc $(count gh-calls 'pr merge')"

world; origin https://github.com/acme/gadget.git
out="$(from_else 7 --squash)"; rc=$?
check_not "#5822 with no --repo the folder's own repository is the one merged in, so no folder is refused" "is a checkout of" "$out"
check "#5822 and GitHub is asked about the folder's repository" "--repo acme/gadget" "$(gh_calls)"

echo; mwr_harness_result
