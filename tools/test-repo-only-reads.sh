#!/usr/bin/env bash
# Tests for tools/repo-only-reads.py, and the scan itself over every code file under payload/: no
# hook, test or mod reads a file that only a checkout has, by reaching up from its own folder or
# into ~/.claude for a file the sync does not install (claude-config#4827). The first fixture is the
# real case: test-rtk-rewrite.sh read the rtk exclude list from "$DIR/../rtk-exclude-commands.txt",
# which a pull never installs, so the suite failed wherever it ran installed.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/repo-only-reads.py"
# The checkout, found by the one shared test (lib/checkout-root.sh).
REPO="$(bash "$DIR/../payload/hooks/lib/checkout-root.sh" "$DIR/../payload" 2>/dev/null || true)"
if [ -z "$REPO" ]; then
  echo "SUITE-NOT-RUN $DIR/../payload is not the payload of a claude-config checkout, so there is no tree to scan."
  exit 0
fi
. "$DIR/../payload/hooks/lib/synced-trees.sh" || {
  echo "FAIL: lib/synced-trees.sh could not be loaded, so the trees a pull installs are unknown."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WORK="$(mktemp -d "${TMPDIR:-/tmp}/repo-only-reads.XXXXXXXX")" || WORK=""
case "${WORK%/}" in ''|/) echo "FAIL: no throwaway folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1 ;; esac
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; [ -z "${2:-}" ] || echo "  ${2:0:3000}"; }
has(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1" "expected to contain [$2], got: $3"; fi; }
lacks(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1" "expected NOT to contain [$2], got: $3"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then ok; else bad "$1" "exit $3, expected $2: $4"; fi; }

# ---- what a pull installs at the top level, by the sync's own top_files_in ----
TOP="$WORK/top-files"
bash "$DIR/../claude-sync" top-files "$REPO/payload" > "$TOP" 2>"$WORK/top.err"; rc=$?
exits "claude-sync top-files answers" 0 "$rc" "$(cat "$WORK/top.err")"
tops="$(cat "$TOP")"
has "a pull installs CLAUDE.md" $'\nCLAUDE.md\n' $'\n'"$tops"$'\n'
has "and RTK.md, which CLAUDE.md imports" $'\nRTK.md\n' $'\n'"$tops"$'\n'
has "and the lessons library, imported or not" "LESSONS-INDEX-proof-over-green.md" "$tops"
# The rtk list's one home is the repository: every pull writes it into rtk's own config instead.
lacks "a pull never installs the rtk exclude list into ~/.claude" "rtk-exclude-commands.txt" "$tops"
lacks "nor settings.hooks.json under its own name" "settings.hooks.json" "$tops"
# The control: were CLAUDE.md to import the list, top-files would name it, so the check above can fail.
mkdir -p "$WORK/tp"; printf '@RTK.md\n@rtk-exclude-commands.txt\n' > "$WORK/tp/CLAUDE.md"
: > "$WORK/tp/RTK.md"; printf 'grep\n' > "$WORK/tp/rtk-exclude-commands.txt"
ctl="$(bash "$DIR/../claude-sync" top-files "$WORK/tp" 2>&1)"
has "the control: a payload whose CLAUDE.md imports the list has it installed" $'\nrtk-exclude-commands.txt\n' $'\n'"$ctl"$'\n'

# ---- fixtures ----
FX="$WORK/fx"
mkdir -p "$FX/payload/hooks/lib" "$FX/payload/mods/m" "$FX/tests"
printf 'grep\nrg\n' > "$FX/payload/rtk-exclude-commands.txt"
: > "$FX/payload/CLAUDE.md"; : > "$FX/claude-sync"; : > "$FX/tests/helper.sh"; : > "$FX/payload/hooks/lib/x.sh"
printf 'CLAUDE.md\n' > "$WORK/fx-top"
# The real case, its lines as test-rtk-rewrite.sh had them before the fix.
cat > "$FX/payload/hooks/test-unfixed.sh" <<'SH'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
installed_list_config() { # the config rtk prints once a pull has written the shared list into it
  { printf 'Config: /stub/config.toml\n\n[hooks]\nexclude_commands = [\n'
    grep -vE '^[[:space:]]*(#|$)' "$DIR/../rtk-exclude-commands.txt" | sed 's/.*/    "&",/'
    printf ']\n'; } > "$TMPROOT/config"
}
SH
# The fix: the checkout found by lib/checkout-root.sh, and nothing read from above its own folder.
cat > "$FX/payload/hooks/test-fixed.sh" <<'SH'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
PAYLOAD="$REPO/payload"
grep -vE '^[[:space:]]*(#|$)' "$PAYLOAD/rtk-exclude-commands.txt"
# a comment naming "$DIR/../rtk-exclude-commands.txt" is not a read
. "$DIR/lib/x.sh"
cat "$DIR/../CLAUDE.md" "$DIR/../settings.json"
SH
# A fixture climbing two folders is written with @UP2@ and assembled here, so this file holds no
# such climb of its own for test-checkout-root.sh's scan to report.
UP1=/..
fixture(){ sed "s#@UP2@#/..${UP1}#g" > "$1"; }
# A read the file guards with an existence test is not a finding, here or in a for list.
fixture "$FX/payload/hooks/test-guarded.sh" <<'SH'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ ! -f "$DIR@UP2@/claude-sync" ]; then echo "SUITE-NOT-RUN no checkout"; exit 2; fi
SYNC="$DIR@UP2@/claude-sync"
bash "$SYNC" status
for f in "$DIR@UP2@/tests/helper.sh" "$DIR/lib/x.sh"; do
  [ -f "$f" ] && wc -l "$f"
done
SH
cat > "$FX/payload/hooks/home-read.sh" <<'SH'
#!/usr/bin/env bash
cat ~/.claude/rtk-exclude-commands.txt
SH
fixture "$FX/payload/hooks/inline.sh" <<'SH'
#!/bin/sh
. "$(dirname "$0")@UP2@/tests/helper.sh"
SH
# A shell case arm starts with `*`, and is code, not a comment.
cat > "$FX/payload/hooks/case-arm.sh" <<'SH'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$1" in
  */*) LIST="$DIR/../rtk-exclude-commands.txt" ;;
esac
SH
# A module URL one folder up, with no other mark the cheap filter looks for.
cat > "$FX/payload/hooks/url.mjs" <<'JS'
const list = new URL("../rtk-exclude-commands.txt", import.meta.url);
JS
cat > "$FX/payload/hooks/chained.sh" <<'SH'
#!/usr/bin/env bash
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
TOP_DIR="$(cd "$HOOK_DIR/.." && pwd)"
wc -l "$TOP_DIR/rtk-exclude-commands.txt"
SH
cat > "$FX/payload/hooks/reader.py" <<'PY'
import os
HERE = os.path.dirname(os.path.abspath(__file__))
LIST = os.path.join(HERE, "..", "rtk-exclude-commands.txt")
PY
cat > "$FX/payload/mods/m/index.mjs" <<'JS'
import { join } from "node:path";
const list = join(__dirname, "..", "..", "rtk-exclude-commands.txt");
JS
fx_list(){ (cd "$FX" && find payload -type f | sort); }
out="$(fx_list | python3 -I -B "$TOOL" --root "$FX" --trees "${SYNCED_TREES[*]}" --top-files "$WORK/fx-top" 2>&1)"; rc=$?
exits "the scan fails on the fixtures that read repository files" 1 "$rc" "$out"
has "the real case: the unfixed rtk suite reading the list from above its own folder" \
  "payload/hooks/test-unfixed.sh:5: payload/rtk-exclude-commands.txt, reached from its own folder, is in payload/ but a pull does not install it" "$out"
has "a read of ~/.claude/<a file the sync does not install>" \
  "payload/hooks/home-read.sh:2: payload/rtk-exclude-commands.txt, reached from its installed config" "$out"
has "a folder outside payload/ reached through dirname \$0" "payload/hooks/inline.sh:2: tests/helper.sh, reached from its own folder, is outside payload/" "$out"
has "a folder named from another named folder" "payload/hooks/chained.sh:4: payload/rtk-exclude-commands.txt" "$out"
has "python's os.path.join from __file__" "payload/hooks/reader.py:3: payload/rtk-exclude-commands.txt" "$out"
has "javascript's join from __dirname" "payload/mods/m/index.mjs:2: payload/rtk-exclude-commands.txt" "$out"
has "a shell case arm starting with * is read as code" "payload/hooks/case-arm.sh:4: payload/rtk-exclude-commands.txt" "$out"
has "a new URL one folder up from import.meta.url" "payload/hooks/url.mjs:1: payload/rtk-exclude-commands.txt" "$out"
lacks "the fixed suite, reading through lib/checkout-root.sh, is not a finding" "test-fixed.sh" "$out"
lacks "a read the file guards with an existence test is not a finding" "test-guarded.sh" "$out"

# The control: the same scan over only the clean file passes, so a green above is the scan's own.
out="$(printf 'payload/hooks/test-fixed.sh\n' | python3 -I -B "$TOOL" --root "$FX" --trees "${SYNCED_TREES[*]}" --top-files "$WORK/fx-top" 2>&1)"; rc=$?
exits "the scan passes a file that reads only what a pull installs" 0 "$rc" "$out"
# What a pull installs decides it: with the list among the top files, the unfixed read is not one.
printf 'CLAUDE.md\nrtk-exclude-commands.txt\n' > "$WORK/fx-top2"
out="$(printf 'payload/hooks/test-unfixed.sh\n' | python3 -I -B "$TOOL" --root "$FX" --trees "${SYNCED_TREES[*]}" --top-files "$WORK/fx-top2" 2>&1)"; rc=$?
exits "a read of a top level file the sync installs is not a finding" 0 "$rc" "$out"
# It cannot judge with nothing to judge against, and says so rather than passing.
: > "$WORK/empty"
out="$(fx_list | python3 -I -B "$TOOL" --root "$FX" --trees "${SYNCED_TREES[*]}" --top-files "$WORK/empty" 2>&1)"; rc=$?
exits "an empty top files list stops the scan" 2 "$rc" "$out"
out="$(printf 'README.md\n' | python3 -I -B "$TOOL" --root "$FX" --trees "${SYNCED_TREES[*]}" --top-files "$WORK/fx-top" 2>&1)"; rc=$?
exits "a list holding no code file under payload/ stops the scan" 2 "$rc" "$out"

# ---- the real tree ----
files="$(bash "$DIR/../payload/hooks/lib/repo-files.sh" "$REPO" payload 2>"$WORK/files.err")"; rc=$?
if [ "$rc" -ne 0 ] || [ -z "$files" ]; then
  bad "the files under payload/ could not be listed" "exit $rc: $(cat "$WORK/files.err")"
else
  out="$(printf '%s\n' "$files" | python3 -I -B "$TOOL" --root "$REPO" --trees "${SYNCED_TREES[*]}" --top-files "$TOP" 2>&1)"; rc=$?
  exits "no hook, test or mod under payload/ reads a file only a checkout has (read it through lib/checkout-root.sh instead)" 0 "$rc" "$out"
fi

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
