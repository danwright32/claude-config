#!/usr/bin/env bash
# Tests for lib/drafts_until_turn.py, the one reading of whether a repository opens its pull
# requests as drafts that the merge helper marks ready at their turn (claude-config#5018, phase 3).
# The session's opening step, the merge helper and the old pull request sorter all ask it, so a
# repository where a draft means "held" is never read as one where it means "waiting for its turn".
#
# gh is a stand in (DRAFTS_UNTIL_TURN_GH) that answers the one contents read from files in a folder
# this suite owns, so nothing here asks GitHub.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
LIB="$DIR/lib/drafts_until_turn.py"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

# The stand in gh: records each call, answers the switch from $WORKDIR/switch (404 when absent),
# and fails as GitHub does when $WORKDIR/down holds the words it prints.
cat > "$WORKDIR/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$W/calls"
as="${GH_TOKEN:-active}"
sees(){ [ ! -e "$W/sees" ] || grep -qx "$as" "$W/sees"; }
gone(){ printf '%s\n' '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
case "$*" in
  "api repos/o/r/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw")
    printf '%s\n' "$as" >> "$W/asked-as"
    [ -e "$W/hang" ] && exec /bin/sleep 50
    [ -s "$W/down" ] && { cat "$W/down" >&2; exit 1; }
    sees || gone
    [ -s "$W/noise" ] && cat "$W/noise" >&2
    [ -e "$W/switch" ] && { cat "$W/switch"; exit 0; }
    gone ;;
  "api repos/o/r --silent")
    sees || gone
    exit 0 ;;
  "auth status")
    [ -e "$W/accounts" ] || exit 0
    while IFS= read -r name; do
      printf '  Logged in to github.com account %s (keyring)\n' "$name"
      [ -e "$W/active" ] || continue
      if grep -qx "$name" "$W/active"; then echo "  - Active account: true"; else echo "  - Active account: false"; fi
      echo "  - Git operations protocol: https"
    done < "$W/accounts"
    exit 0 ;;
  "auth token -u "*)
    name="$4"
    [ -e "$W/no-token-$name" ] && exit 1
    printf 'tok-%s\n' "$name" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
EOS
chmod +x "$WORKDIR/gh"
export W="$WORKDIR"
unset GH_TOKEN GITHUB_TOKEN 2>/dev/null || true
read_it(){ DRAFTS_UNTIL_TURN_GH="$WORKDIR/gh" python3 "$LIB" read --repo o/r 2>&1; }
read_any(){ DRAFTS_UNTIL_TURN_GH="$WORKDIR/gh" python3 "$LIB" read --repo o/r --any-account 2>&1; }
reset(){ rm -f "$WORKDIR/switch" "$WORKDIR/down" "$WORKDIR/calls" "$WORKDIR/sees" "$WORKDIR/accounts" "$WORKDIR/asked-as" "$WORKDIR/active" "$WORKDIR/hang" "$WORKDIR"/no-token-*; }
read_within(){ DRAFTS_UNTIL_TURN_GH="$WORKDIR/gh" python3 "$LIB" read --repo o/r --any-account --within "$1" 2>&1; }
calls(){ cat "$WORKDIR/calls" 2>/dev/null; }
asked_as(){ tr '\n' ' ' < "$WORKDIR/asked-as" 2>/dev/null; }
CONTENTS="api repos/o/r/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw"

if [ ! -f "$LIB" ]; then
  bad "#5018 lib/drafts_until_turn.py is there"
  echo; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1
fi

# ---- read: one call to the default branch's copy of the switch, nothing else ----
reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"
out="$(read_it)"; rc=$?
check_eq "#5018 a switch saying enabled true is on" "0 on" "$rc $out"
check_eq "#5018 it is one read of the file, naming no ref, so the default branch answers" \
  "api repos/o/r/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw" "$(cat "$WORKDIR/calls")"

reset
out="$(read_it)"; rc=$?
check_eq "#5018 a repository with no switch (GitHub's 404) is off, said as no switch" "0 off no-switch" "$rc $out"

reset; printf '{"enabled": false}\n' > "$WORKDIR/switch"
out="$(read_it)"; rc=$?
check_eq "#5018 a switch saying enabled false is off, said as switched off" "0 off switched-off" "$rc $out"

# A file that is there but says neither on nor off is broken, never off: where the switch was on,
# off would stop every draft as held and send the session to mark it ready outside its turn.
broken_row(){ # <name> <file contents> <expected why>
  reset; printf '%s' "$2" > "$WORKDIR/switch"
  out="$(read_it)"; rc=$?
  check_eq "#5018 $1 exits 2" "2" "$rc"
  check_eq "#5018 $1 is broken, saying why" "broken $3" "$out"
}
broken_row "an empty file" "" "the file is empty"
broken_row "a file of only blank lines" $'\n \n' "the file is empty"
broken_row "a file that is not JSON" $'enabled: true\n' "the file is not JSON"
broken_row "JSON that is not an object" $'[{"enabled": true}]\n' "the file is not a JSON object"
broken_row "an object with no enabled" $'{}\n' "the file has no enabled set to true or false"
broken_row "enabled as the word in a string, never the JSON true" $'{"enabled": "true"}\n' "the file has no enabled set to true or false"

# A read gh made cleanly is judged by what it printed on standard output alone.
reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; echo "A new release of gh is available" > "$WORKDIR/noise"
out="$(read_it)"; rc=$?
check_eq "#5018 a clean read with words on standard error is still on" "0 on" "$rc $out"
rm -f "$WORKDIR/noise"

# ---- a read that failed is unread, never off: off would read every draft there as held ----
reset; printf 'gh: Bad credentials (HTTP 401)\n' > "$WORKDIR/down"
out="$(read_it)"; rc=$?
check_eq "#5018 a read that failed for another reason exits 2" "2" "$rc"
check_eq "#5018 and says unread with gh's own words" "unread gh exited 1: gh: Bad credentials (HTTP 401)" "$out"

reset
out="$(DRAFTS_UNTIL_TURN_GH="$WORKDIR/no-such-gh" python3 "$LIB" read --repo o/r 2>&1)"; rc=$?
check_eq "#5018 a gh that cannot be run is unread too" "2" "$rc"
check "#5018 saying it could not run gh" "unread could not run gh" "$out"

# ---- judge: the same verdict from output another caller already read (the merge helper's own gh) ----
out="$(printf '{"enabled": true}' | python3 "$LIB" judge --rc 0)"; rc=$?
check_eq "#5018 judge: on from a clean read" "0 on" "$rc $out"
out="$(printf '{"message":"Not Found","status":"404"}\ngh: Not Found (HTTP 404)\n' | python3 "$LIB" judge --rc 1)"; rc=$?
check_eq "#5018 judge: a 404 is off, no switch" "0 off no-switch" "$rc $out"
out="$(printf '' | python3 "$LIB" judge --rc 0)"; rc=$?
check_eq "#5018 judge: an empty file is broken, exit 2" "2 broken the file is empty" "$rc $out"
out="$(printf 'error connecting to api.github.com\n' | python3 "$LIB" judge --rc 1)"; rc=$?
check_eq "#5018 judge: any other failure is unread, exit 2" "2 unread gh exited 1: error connecting to api.github.com" "$rc $out"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a switch the active account reads as on is on" "0 on" "$rc $out"
check_eq "#5605 any account: in the one read of the file" "$CONTENTS" "$(calls)"

reset; printf '{"enabled": false}\n' > "$WORKDIR/switch"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a switch saying enabled false is off" "0 off switched-off" "$rc $out"
check_eq "#5605 any account: in the one read of the file" "$CONTENTS" "$(calls)"

reset
out="$(read_any)"; rc=$?
check_eq "#5605 any account: no file in a repository the active account can read is off" "0 off no-switch" "$rc $out"
check_eq "#5605 any account: once the repository itself answered that account" "$CONTENTS"$'\n'"api repos/o/r --silent" "$(calls)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; printf 'tok-other\n' > "$WORKDIR/sees"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a repository no account here can see is unread, exit 2" "2" "$rc"
check "#5605 any account: said as unread, never as off" "unread no account gh is logged in as here could read o/r" "$out"
check "#5605 any account: with gh's own words" "gh: Not Found (HTTP 404)" "$out"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; printf 'alpha\nbeta\n' > "$WORKDIR/accounts"; printf 'tok-beta\n' > "$WORKDIR/sees"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a switch only another logged in account can read is on" "0 on" "$rc $out"
check_eq "#5605 any account: asked as the active account first, then each other in turn" "active tok-alpha tok-beta " "$(asked_as)"

reset; printf 'alpha\nbeta\n' > "$WORKDIR/accounts"; printf 'tok-beta\n' > "$WORKDIR/sees"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: no file in a repository only another account can read is off" "0 off no-switch" "$rc $out"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; printf 'alpha\nbeta\n' > "$WORKDIR/accounts"; printf 'tok-beta\n' > "$WORKDIR/sees"; : > "$WORKDIR/no-token-alpha"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: an account whose token gh cannot give is passed over" "0 on|active tok-beta " "$rc $out|$(asked_as)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; printf 'alpha\n' > "$WORKDIR/accounts"; printf 'gh: Bad credentials (HTTP 401)\n' > "$WORKDIR/down"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a sign in every account is refused with is unread, exit 2" "2" "$rc"
check "#5605 any account: with gh's own words" "gh: Bad credentials (HTTP 401)" "$out"
check_eq "#5605 any account: after each account was asked" "active tok-alpha " "$(asked_as)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; printf 'alpha\n' > "$WORKDIR/accounts"; printf 'error connecting to api.github.com\n' > "$WORKDIR/down"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a read that failed for no reason of the account is unread at once" "2 unread gh exited 1: error connecting to api.github.com" "$rc $out"
check_eq "#5605 any account: and no other account is asked" "$CONTENTS" "$(calls)"

reset; printf '{}\n' > "$WORKDIR/switch"; printf 'alpha\n' > "$WORKDIR/accounts"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: a broken file is broken at once" "2 broken the file has no enabled set to true or false" "$rc $out"
check_eq "#5605 any account: and no other account is asked" "$CONTENTS" "$(calls)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; printf 'alpha\nbeta\ngamma\n' > "$WORKDIR/accounts"; printf 'alpha\n' > "$WORKDIR/active"; printf 'tok-gamma\n' > "$WORKDIR/sees"
out="$(read_any)"; rc=$?
check_eq "#5605 any account: the account gh marks active is asked once, as the active one" "0 on|active tok-beta tok-gamma " "$rc $out|$(asked_as)"
check_not_in(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not_in "#5605 any account: and its token is not asked for" "auth token -u alpha" "$(calls)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"; : > "$WORKDIR/hang"
wall_begin until-turn-hung-gh
out="$(read_within 1)"; rc=$?
wall_within 4 50; within_rc=$?
check_eq "#5605 within: a gh that does not answer in the time given is unread, exit 2" "2 unread gh did not answer in the 1 second it was given" "$rc $out"
check_eq "#5605 within: and the read ended long before the stand in's 50 second hang" "yes" "$([ "$within_rc" = 0 ] && echo yes || echo "no, $WALL_SAID")"
check_eq "#5605 within: after the one call" "$CONTENTS" "$(calls)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"
out="$(read_within 0)"; rc=$?
check_eq "#5605 within: with no time given nothing is asked and the switch is unread" "2 unread no time was left of the 0 seconds it was given to ask gh|no" "$rc $out|$([ -e "$WORKDIR/calls" ] && echo yes || echo no)"

reset; printf '{"enabled": true}\n' > "$WORKDIR/switch"
out="$(read_within 30)"; rc=$?
check_eq "#5605 within: a gh that answers in time is read as before" "0 on|$CONTENTS" "$rc $out|$(calls)"

reset
out="$(read_it)"; rc=$?
check_eq "#5605 the plain read still takes a 404 as no switch in its one call" "0 off no-switch|$CONTENTS" "$rc $out|$(calls)"

# ---- usage ----
python3 "$LIB" read >/dev/null 2>&1; rc=$?
check_eq "#5018 read with no repository is a usage error" "64" "$rc"
reset
DRAFTS_UNTIL_TURN_GH="$WORKDIR/gh" python3 "$LIB" read --repo 'not a repo' >/dev/null 2>&1; rc=$?
check_eq "#5018 a repository that is not owner/name is a usage error" "64" "$rc"
check_eq "#5018 and nothing is asked" "no" "$([ -e "$WORKDIR/calls" ] && echo yes || echo no)"
reset
DRAFTS_UNTIL_TURN_GH="$WORKDIR/gh" python3 "$LIB" read --repo o/r --some-account >/dev/null 2>&1; rc=$?
check_eq "#5605 read with a flag it does not know is a usage error" "64|no" "$rc|$([ -e "$WORKDIR/calls" ] && echo yes || echo no)"
DRAFTS_UNTIL_TURN_GH="$WORKDIR/gh" python3 "$LIB" read --repo o/r --within soon >/dev/null 2>&1; rc=$?
check_eq "#5605 a time that is not whole seconds is a usage error" "64|no" "$rc|$([ -e "$WORKDIR/calls" ] && echo yes || echo no)"
python3 "$LIB" judge < /dev/null >/dev/null 2>&1; rc=$?
check_eq "#5018 judge with no exit code is a usage error" "64" "$rc"

# ---- this repository's own switch, where the suite runs from the repository ----
# The checkout, by the one shared test (lib/checkout-root.sh); an installed copy has none.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -n "$REPO" ]; then
  out="$(python3 "$LIB" judge --rc 0 < "$REPO/.claude/drafts-until-turn.json" 2>&1)"
  check_eq "#5018 claude-config's own switch is on" "on" "$out"
  seen="$(python3 -B -c 'import importlib.util, sys
spec = importlib.util.spec_from_file_location("scan", sys.argv[1])
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)
print(" ".join(sorted(scan.py_runs(open(sys.argv[2], encoding="utf-8").read()))))' "$REPO/tools/gh-bulk-scan.py" "$LIB" 2>&1)"
  check_eq "#5605 the bulk scan sees the reader run gh, by the word of each call it writes out" "* api auth" "$seen"
else
  echo "SUITE-PART-UNMEASURED $DIR/.. is not the payload of a claude-config checkout, so claude-config's own switch was not read"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
