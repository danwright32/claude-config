#!/usr/bin/env bash
# Tests for tools/check-step-owner.py (#4593): every surface that asks a session to put a step on the
# manual steps card reads mod-kit's stepowner helper, the one reader of which open session's card
# holds each step, so no session is asked to pin a step another session's card holds.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

TOOL="$ROOT/tools/check-step-owner.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '  output: %s\n' "$2"; return 0; }

# 1. The real tree: every surface asking for a card reads the helper, and the scan says how many it
# found, so a scan that matched nothing never reads as a pass (L98).
out="$(python3 "$TOOL" "$ROOT/payload" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "every surface in the real tree that asks for a card reads the helper (rc $rc)" "$out"
grep -Eq '[1-9][0-9]* (surface|surfaces) ask' <<< "$out" && ok || bad "and it names how many surfaces ask, more than none" "$out"

# A payload with one mod whose hooks hold `body`, and the helper's file when `helper` is set.
mk() {
  local d="$TMP/$1" body="$2" helper="${3:-}"
  mkdir -p "$d/mods/asker/hooks/mod-kit" "$d/hooks"
  printf '%s\n' "$body" > "$d/mods/asker/hooks/register.ts"
  [ -z "$helper" ] || printf 'export const holderOf = () => undefined\n' > "$d/mods/asker/hooks/mod-kit/stepowner.ts"
  printf '%s' "$d"
}
ASK="const ask = 'Put it on the card with the mcp__manual-steps__steps tool.'"

# 2. A mod asking for a card without the helper is refused, by name and line (the scan seen to fail, L1).
D="$(mk bare "$ASK")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'mods/asker/hooks/register.ts:1' <<< "$out" && grep -q 'stepowner' <<< "$out" && ok \
  || bad "a mod asking for a card with no helper is refused, naming the file, the line and the helper (rc $rc)" "$out"

# 3. The same mod importing the helper and calling it passes.
D="$(mk withhelper "import { holderOf } from './mod-kit/stepowner.ts'
const held = holderOf([], step)
$ASK" yes)"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "a mod asking for a card that imports the helper passes (rc $rc)" "$out"

# 4. A copy of the helper kept but never imported reads nothing, so it does not pass.
D="$(mk unused "$ASK" yes)"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "a helper copy no hooks file imports does not count (rc $rc)" "$out"

# 5. Words naming the tool only in a comment ask nothing.
D="$(mk commented "// Claude pins it with the mcp__manual-steps__steps tool.
/* the steps tool */
 * the manual steps tool")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "a comment naming the tool asks nothing (rc $rc)" "$out"

# 6. A shell hook asking for a card cannot read the record at all, so it is refused.
D="$(mk shell "const x = 1")"
printf '#!/bin/bash\n# a comment naming the steps tool asks nothing\necho "Pin it with the steps tool."\n' > "$D/hooks/asker.sh"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'hooks/asker.sh:3' <<< "$out" && ok || bad "a shell hook asking for a card is refused at its line, and its comment is not (rc $rc)" "$out"

# 8. A type alone imported reads nothing, and with no helper file there is nothing to read.
D="$(mk typeonly "import type { Holder } from './mod-kit/stepowner.ts'
$ASK")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "a type alone imported from the helper, with no helper file, does not count (rc $rc)" "$out"

# 9. The helper imported but never called reads nothing either.
D="$(mk uncalled "import { holderOf } from './mod-kit/stepowner.ts'
$ASK" yes)"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "the helper imported and never called does not count (rc $rc)" "$out"

# 10. Called, but with no copy of the helper beside it, the import cannot load, so it does not count.
D="$(mk nofile "import { holderOf } from './mod-kit/stepowner.ts'
const held = holderOf([], step)
$ASK")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "a call of the helper with no helper file does not count (rc $rc)" "$out"

# 11. A mod naming the tool through a constant asks too: the constant's own line names it in full.
D="$(mk byconst "const STEPS = 'mcp__manual-steps__steps'
const ask = \`Put it on the card with the \${STEPS} tool.\`")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'register.ts:1' <<< "$out" && ok || bad "a mod naming the tool through a constant is judged asking (rc $rc)" "$out"

# 12. A hooks file that cannot be read is a scan that could not run, never a surface found asking:
# its own code, 2, naming the file.
D="$(mk unreadable "$ASK")"
chmod 000 "$D/mods/asker/hooks/register.ts"
if [ -r "$D/mods/asker/hooks/register.ts" ]; then
  # Root reads a file whatever its mode, so the unreadable case cannot be set up here.
  chmod 644 "$D/mods/asker/hooks/register.ts"
  echo "SUITE-PART-UNMEASURED an unreadable hooks file, because this user can read a mode 000 file (as root can)"
else
  out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
  chmod 644 "$D/mods/asker/hooks/register.ts"
  [ "$rc" -eq 2 ] && grep -q 'mods/asker/hooks/register.ts' <<< "$out" && grep -q 'could not be read' <<< "$out" && ok \
    || bad "a hooks file that cannot be read exits 2, naming it and saying it could not be read (rc $rc)" "$out"
fi

# 13. A hooks folder that cannot be listed is a scan that could not run too, never a pass over less.
D="$(mk unlistable "$ASK")"
mkdir -p "$D/mods/asker/hooks/deeper"
chmod 000 "$D/mods/asker/hooks/deeper"
if ls "$D/mods/asker/hooks/deeper" >/dev/null 2>&1; then
  chmod 755 "$D/mods/asker/hooks/deeper"
  echo "SUITE-PART-UNMEASURED an unlistable hooks folder, because this user can list a mode 000 folder (as root can)"
else
  out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
  chmod 755 "$D/mods/asker/hooks/deeper"
  [ "$rc" -eq 2 ] && grep -q 'mods/asker/hooks/deeper' <<< "$out" && grep -q 'could not be listed' <<< "$out" && ok \
    || bad "a hooks folder that cannot be listed exits 2, naming it and saying it could not be listed (rc $rc)" "$out"
fi

# 14. The same for a folder under the payload's own shell and python hooks.
D="$(mk unlistable-shell "$ASK" helper)"
mkdir -p "$D/hooks/deeper"
chmod 000 "$D/hooks/deeper"
if ls "$D/hooks/deeper" >/dev/null 2>&1; then
  chmod 755 "$D/hooks/deeper"
  echo "SUITE-PART-UNMEASURED an unlistable shell hooks folder, because this user can list a mode 000 folder (as root can)"
else
  out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
  chmod 755 "$D/hooks/deeper"
  [ "$rc" -eq 2 ] && grep -q 'hooks/deeper' <<< "$out" && grep -q 'could not be listed' <<< "$out" && ok \
    || bad "a shell hooks folder that cannot be listed exits 2, naming it (rc $rc)" "$out"
fi

# 7. A payload with no mods folder is a refusal, never a pass over nothing read.
out="$(python3 "$TOOL" "$TMP/nothing-here" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && ok || bad "a payload that is not there is refused with its own code (rc $rc)" "$out"

echo "check-step-owner: $pass passed, $fail failed"
printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
