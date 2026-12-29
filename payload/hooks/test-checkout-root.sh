#!/usr/bin/env bash
# Tests for lib/checkout-root.sh (claude-config#1567): the one test of whether a folder is the payload
# of a claude-config checkout, which every whole tree scan suite asks before it lists the files the
# repository ships. A git repository above the copy is not enough: a copy sitting inside some other
# repository (a home folder kept in git) would otherwise scan that repository instead.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/lib/checkout-root.sh"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/checkout-root.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT

pass=0
fail=0
check_eq() { if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '$3')" | sed '2,$s/^/  /'; fi; }
real() { (cd "$1" 2>/dev/null && pwd -P); }
not_run() { case "$1" in "SUITE-NOT-RUN "*|*$'\n'"SUITE-NOT-RUN "*) echo yes ;; *) echo no ;; esac; }

# ---- the helper itself ----
# This suite's own payload, when it sits in a checkout, is one; the top level is printed. The answer
# is judged by what must be true of it (git's own top level for that folder, holding claude-sync,
# whose payload/ is this folder), never against a lookup of this suite's own, which the scan below
# refuses in every suite (claude-config#3221). CI always runs in a checkout, so a refusal there is a
# failure; anywhere else it is an installed copy with nothing to measure.
SELF_TOP="$(bash "$HELPER" "$DIR/.." 2>/dev/null)"; self_rc=$?
if [ "$self_rc" -eq 0 ]; then
  self_git="$(git -C "$SELF_TOP" rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -n "$self_git" ] && [ "$(real "$self_git")" = "$(real "$SELF_TOP")" ] && [ -f "$SELF_TOP/claude-sync" ] \
     && [ "$(real "$SELF_TOP/payload")" = "$(real "$DIR/..")" ]; then facts=yes; else facts="no ($SELF_TOP)"; fi
  check_eq "this checkout's payload is a checkout, and its top level is printed" "0 yes" "$self_rc $facts"
elif [ "${CI:-}" = true ]; then
  check_eq "this checkout's payload is a checkout, and its top level is printed (CI runs from a checkout)" "0" "$self_rc"
  SELF_TOP=""
else
  SELF_TOP=""
  echo "SUITE-PART-UNMEASURED this copy is not in a claude-config checkout, so the real checkout case was not measured here"
fi

# A fixture checkout: claude-sync and payload/ at the top of a repository.
mkdir -p "$TMPROOT/checkout/payload/hooks" "$TMPROOT/checkout/other/payload"
: > "$TMPROOT/checkout/claude-sync"
git init -q "$TMPROOT/checkout" 2>/dev/null
out="$(bash "$HELPER" "$TMPROOT/checkout/payload" 2>/dev/null)"; rc=$?
check_eq "a checkout's payload is one" "0 $(real "$TMPROOT/checkout")" "$rc $(real "$out")"
out="$(bash "$HELPER" "$TMPROOT/checkout/other/payload" 2>&1)"; rc=$?
check_eq "a folder named payload elsewhere in that checkout is not its payload" "1" "$rc"
out="$(bash "$HELPER" "$TMPROOT/checkout/payload/hooks" 2>&1)"; rc=$?
check_eq "nor is a folder inside the payload" "1" "$rc"

# A copy inside an unrelated repository: a repository, but not this one.
mkdir -p "$TMPROOT/dotfiles/.claude/hooks"
git init -q "$TMPROOT/dotfiles" 2>/dev/null
out="$(bash "$HELPER" "$TMPROOT/dotfiles/.claude" 2>&1)"; rc=$?
check_eq "a copy inside an unrelated repository is no checkout" "1" "$rc"
case "$out" in *"$TMPROOT/dotfiles/.claude"*) said=yes ;; *) said=no ;; esac
check_eq "and the refusal names the folder" "yes" "$said"

# An unrelated repository that happens to hold a claude-sync and a payload/, the copy elsewhere in it.
mkdir -p "$TMPROOT/lookalike/payload" "$TMPROOT/lookalike/.claude"
: > "$TMPROOT/lookalike/claude-sync"
git init -q "$TMPROOT/lookalike" 2>/dev/null
out="$(bash "$HELPER" "$TMPROOT/lookalike/.claude" 2>&1)"; rc=$?
check_eq "a copy beside a lookalike checkout's payload is not that payload" "1" "$rc"

# No repository at all, and a folder that does not exist.
mkdir -p "$TMPROOT/installed/.claude"
out="$(bash "$HELPER" "$TMPROOT/installed/.claude" 2>&1)"; rc=$?
check_eq "an installed copy with no repository is no checkout" "1" "$rc"
out="$(bash "$HELPER" "$TMPROOT/no-such-folder" 2>&1)"; rc=$?
check_eq "a folder that does not exist is no checkout" "1" "$rc"
out="$(bash "$HELPER" 2>&1)"; rc=$?
check_eq "no folder given is a usage error" "2" "$rc"

. "$DIR/lib/checkout-of.sh" || check_eq "#4850 lib/checkout-of.sh is there" yes no
checkout_of "$TMPROOT/checkout/payload"
check_eq "#4850 checkout-of.sh reads a checkout's payload as found, and names the checkout" "found $(real "$TMPROOT/checkout")" "$checkout_is $(real "$checkout_said")"
for folder in installed/.claude dotfiles/.claude no-such-folder; do
  checkout_of "$TMPROOT/$folder"
  case "$checkout_is|$(checkout_unmeasured "a part")" in
    "elsewhere|SUITE-PART-UNMEASURED a part, because checkout-root: $TMPROOT/$folder is "*) said=yes ;;
    *) said="no: $checkout_is, $(checkout_unmeasured "a part")" ;;
  esac
  check_eq "#4850 checkout-of.sh reads $folder as elsewhere, an unmeasured part with checkout-root.sh's own reason" "yes" "$said"
done
answered="$(bash() { echo "bash: checkout-root.sh: No such file or directory" >&2; return 127; }; checkout_of "$TMPROOT/installed/.claude"; printf '%s, %s' "$checkout_is" "$(checkout_unread)")"
check_eq "#4850 a missing checkout-root.sh is not read as no checkout, and what was said is shown" \
  "unknown, lib/checkout-root.sh did not say whether this is a checkout, exit 127: bash: checkout-root.sh: No such file or directory" "$answered"
answered="$(bash() { echo "something broke" >&2; return 1; }; checkout_of "$TMPROOT/installed/.claude"; printf '%s' "$checkout_is")"
check_eq "#4850 a checkout-root.sh that fails for another reason is not read as no checkout" "unknown" "$answered"
answered="$(bash() { return 0; }; checkout_of "$TMPROOT/installed/.claude"; printf '%s' "$checkout_is")"
check_eq "#4850 a checkout-root.sh that succeeds and names no folder is not read as found" "unknown" "$answered"

# ---- the whole tree scan suites, each copied into an unrelated repository ----
# Before #1567 three of them took any git repository above them for this one and scanned it. Each
# copy here sits in a home folder kept in git, holding the hooks and nothing of this repository's,
# so each must say it cannot run rather than judge somebody else's files. Nothing in the copies is
# committed, so each is a file the unrelated repository would list.
HOME_REPO="$TMPROOT/home"
mkdir -p "$HOME_REPO/.claude"
cp -RL "$DIR" "$HOME_REPO/.claude/hooks"
git init -q "$HOME_REPO" 2>/dev/null
for suite in test-two-file-awk.sh test-pipefail-shortcircuit.sh test-lib-self-locate.sh test-branch-issue-reader.sh; do
  [ -f "$HOME_REPO/.claude/hooks/$suite" ] || { check_eq "$suite is there to copy" yes no; continue; }
  out="$(env -u TWO_FILE_AWK_ROOT -u SHORTCIRCUIT_ROOT -u LIB_SELF_LOCATE_ROOT -u SHORTCIRCUIT_NESTED \
    BRANCH_READER_SCAN_ONLY=1 bash "$HOME_REPO/.claude/hooks/$suite" 2>&1)"; rc=$?
  check_eq "$suite, copied into an unrelated repository, says it cannot run there" "2 yes" "$rc $(not_run "$out")"
done

# ---- one test, in one place ----
# Every one of the four finds its checkout through the helper, and none keeps a hand written
# `rev-parse --show-toplevel` of its own to find the root it scans (L613).
for suite in test-two-file-awk.sh test-pipefail-shortcircuit.sh test-lib-self-locate.sh test-branch-issue-reader.sh; do
  body="$(cat "$DIR/$suite" 2>/dev/null)"
  case "$body" in *'lib/checkout-root.sh'*) uses=yes ;; *) uses=no ;; esac
  case "$body" in *'rev-parse --show-toplevel'*) own=yes ;; *) own=no ;; esac
  check_eq "$suite finds its checkout through lib/checkout-root.sh, with no test of its own" "yes no" "$uses $own"
done

# ---- and no suite anywhere hand rolls the lookup (claude-config#1663) ----
# The list above is the suites that scan the whole tree. Any other suite that needs the checkout
# counts folders up to it just the same, and the lookup it hand rolls is exactly what this helper
# replaced, so the scan reads every suite in the repository rather than a list of names (L96, L613).
SCAN="$DIR/lib/hand-rolled-checkout.py"
mkdir -p "$TMPROOT/scan/payload/hooks"
_UP='/..''/..'
_TOP='--show''-toplevel'
_CDUP='--show''-cdup'
_PREFIX='--show''-prefix'
{
  printf '#!/usr/bin/env bash\n'
  printf 'REPO="$(cd "$DIR%s" && pwd)"\n' "$_UP"
  printf 'REPO="$(cd "$DIR%s/.." && pwd -P)"\n' "$_UP"
  printf 'ROOT="$(cd "$(dirname "$0")%s"; pwd)"\n' "$_UP"
  printf 'HOOKS="$(cd "$DIR%s/hooks" && pwd)"\n' "$_UP"
  printf '# REPO="$(cd "$DIR%s" && pwd)" is what this used to say\n' "$_UP"
  printf "mk test-careless.sh '#!/usr/bin/env bash\nROOT=\"\$(cd \"\$DIR%s\" && pwd)\"'\n" "$_UP"
  printf 'REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"\n'
  # Asking git for the top level from the suite's own folder is the same lookup by another route
  # (claude-config#3221): it takes any repository above a copy for this one, which is what the
  # helper exists to refuse. A git question about a fixture's repository, or any other question
  # about this one, is not a lookup of the checkout.
  printf 'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\n'
  printf 'ROOT="$(git -C "$DIR" rev-parse %s 2>/dev/null || true)"\n' "$_TOP"
  printf 'up="$(cd "$DIR/.." && git rev-parse %s)"\n' "$_CDUP"
  printf 'T="$(git -C "$(dirname "$0")" rev-parse %s)"\n' "$_TOP"
  printf 'F="$(git -C "$FIXTURE" rev-parse %s)"\n' "$_TOP"
  printf '# ROOT="$(git -C "$DIR" rev-parse %s)" is what this used to say\n' "$_TOP"
  printf 'B="$(git -C "$DIR" rev-parse --abbrev-ref HEAD)"\n'
  printf 'HERE=$(dirname "$0")\n'
  printf 'W="$(git -C "${HERE}/.." rev-parse %s)"\n' "$_PREFIX"
} > "$TMPROOT/scan/payload/hooks/test-probe.sh"
cp "$TMPROOT/scan/payload/hooks/test-probe.sh" "$TMPROOT/scan/payload/hooks/probe-helper.sh"
probe="$(printf 'payload/hooks/test-probe.sh\npayload/hooks/probe-helper.sh\n' | python3 "$SCAN" --root "$TMPROOT/scan")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
check_eq "#1663 #3221 the scan sees every upward lookup and every git lookup of the top level from the suite's own folder, and not a comment, a fixture, another git question or the helper" \
  "1 2 3 4 5 11 12 13 18 " "$probe_rc $probe_lines"

# ---- nor reads a FILE above its own payload (claude-config#2623) ----
# A file path counted up the same way is the same lookup without the cd: `"$DIR/../../README.md"`
# is the checkout's README from payload/hooks and ~/README.md from the installed copy, which is how
# #2620 failed every pull on the personal MacBook for two days. Where a path lands depends on how
# deep the suite sits, so the scan resolves each one from the suite's own folder: refused when it
# climbs out of the payload (out of the repository, for a suite outside the payload), and left alone
# when it climbs only to a sibling inside it, which an installed copy holds just the same. Each
# fixture line is assembled, never written out, or this suite would report itself (L245).
mkdir -p "$TMPROOT/scan/payload/skills/probe" "$TMPROOT/scan/tests"
{
  printf '#!/usr/bin/env bash\n'
  printf 'README_FILE="$DIR%s/README.md"\n' "$_UP"
  printf 'for f in "$d"/test-*.sh "$d"%s/tests/test-*.sh; do :; done\n' "$_UP"
  printf 'DOC="$DIR%s/../docs/mods-design.md"\n' "$_UP"
  printf 'here="$(cd "$1%s" 2>/dev/null && pwd)" || here=""\n' "$_UP"
  printf 'SYNC="${DIR}%s/claude-sync"\n' "$_UP"
  printf 'LIB="$DIR/../skills/x/run.sh"\n'
  printf 'CHECKOUT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"; README="$CHECKOUT/README.md"\n'
  printf '# README_FILE="$DIR%s/README.md" is what this used to say\n' "$_UP"
} > "$TMPROOT/scan/payload/hooks/test-filepath.sh"
{
  printf '#!/usr/bin/env bash\n'
  printf 'HOOKS="$(cd "$DIR%s/hooks" && pwd)"\n' "$_UP"
  printf '. "$DIR%s/hooks/lib/suite-deadline.sh"\n' "$_UP"
  printf 'REPO="$(bash "$DIR%s/hooks/lib/checkout-root.sh" "$DIR%s" 2>/dev/null || true)"\n' "$_UP" "$_UP"
  printf 'DESIGN_DOC="$DIR%s/../docs/mods-design.md"\n' "$_UP"
} > "$TMPROOT/scan/payload/skills/probe/test-skill-probe.sh"
{
  printf '#!/usr/bin/env bash\n'
  printf 'SYNC="$DIR/../claude-sync"\n'
  printf 'ELSEWHERE="$DIR%s/elsewhere"\n' "$_UP"
} > "$TMPROOT/scan/tests/test-outside.sh"
fp="$(printf 'payload/hooks/test-filepath.sh\npayload/skills/probe/test-skill-probe.sh\ntests/test-outside.sh\n' \
  | python3 "$SCAN" --root "$TMPROOT/scan")"; fp_rc=$?
fp_lines="$(printf '%s\n' "$fp" | awk -F: 'NF { printf "%s:%s ", $1, $2 }')"
check_eq "#2623 the scan sees a file, a glob and a cd climbing out of the payload, and not a sibling inside it, the helper or a comment" \
  "1 payload/hooks/test-filepath.sh:2 payload/hooks/test-filepath.sh:3 payload/hooks/test-filepath.sh:4 payload/hooks/test-filepath.sh:5 payload/hooks/test-filepath.sh:6 payload/skills/probe/test-skill-probe.sh:5 tests/test-outside.sh:3 " \
  "$fp_rc $fp_lines"
FILES="$(bash "$DIR/lib/repo-files.sh" "$SELF_TOP" 2>/dev/null || true)"
if [ -n "$SELF_TOP" ] && [ -f "$SELF_TOP/claude-sync" ] && [ -n "$FILES" ]; then
  found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$SELF_TOP")"; found_rc=$?
  check_eq "#1663 #3221 no suite finds the repository by counting folders up or by asking git from its own folder; each asks lib/checkout-root.sh" \
    "0" "$found_rc${found:+
$found}"
else
  echo "SUITE-PART-UNMEASURED this copy is not in a claude-config checkout, so its suites were not scanned for a hand rolled lookup"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
