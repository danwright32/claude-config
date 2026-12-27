#!/usr/bin/env bash
# Tests for the account limits board helper, payload/mods/account-room/bin/board.ts, run as the app
# runs it: under node, against a fake gh on PATH and a home folder of invented accounts. Its core is
# tested with fakes in the mod's own tests (tests/board-helper.test.ts); this suite is everything that
# needs a real process: node's own refusal, the real readAccount, the disk, the exit codes, and the
# repository guards (R10, R13, R20), the board fixtures and the mod's erasableSyntaxOnly.
# Every account here is invented, and nothing reaches GitHub.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite has no ceiling for its one wait. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOD="$ROOT/payload/mods/account-room"
ENTRY="$MOD/bin/board.ts"
TOOL="$ROOT/tools/account-limits-board.ts"
FIXTURES="$ROOT/tests/fixtures/account-limits-board"
INVENTED="$ROOT/tests/account-limits-invented.tsv"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
absent(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected NOT to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }
same(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: ${2:0:1500}"; echo "  actual:   ${3:0:1500}"; fi; }

# The helper is TypeScript run by node itself, so a node that cannot strip types cannot run any of
# what follows; that is not a pass and not a failure of the helper (L411).
if [ "$(node -p 'Boolean(process.features && process.features.typescript)' 2>/dev/null)" != true ]; then
  echo "SUITE-UNMEASURED node $(node --version 2>/dev/null || echo 'not found') cannot run TypeScript, so the board helper cannot be run here"
  exit 0
fi

# --- A fake gh: the readings folder is $WORK/repo, each file's sha is git's blob hash of it, and the
# listing's ETag the hash of the listing, so a 304 comes back exactly when nothing changed. Every call
# is logged; $WORK/gh-mode makes every call fail as GitHub unreachable, gh logged out, or hang.
mkdir -p "$WORK/bin" "$WORK/repo" "$WORK/home/.claude/mods" "$WORK/out"
cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
case "$(cat "$FAKE_GH_MODE" 2>/dev/null)" in
  offline) printf 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' >&2; exit 1 ;;
  loggedout) printf 'To get started with GitHub CLI, please run:  gh auth login\n' >&2; exit 4 ;;
  hang) printf '%s\n' "$$" > "$FAKE_GH_MODE.pid"; exec sleep 60 ;;
  leak) printf 'gh: could not use the token %s\nfor this call (HTTP 401)\n' "$FAKE_GH_LEAK" >&2; exit 1 ;;
esac
[ "${1:-}" = api ] || { echo "fake gh: not an api call: $*" >&2; exit 2; }
put=0
if [ "$2" = -X ] && [ "$3" = PUT ]; then put=1; path="$4"; shift 4; else path="$2"; shift 2; fi
include=0; match=""
while [ $# -gt 0 ]; do
  case "$1" in --include) include=1 ;; -H) match="${2#If-None-Match: }"; shift ;; esac
  shift
done
prefix="repos/test-owner/readings/contents/readings"
if [ "$path" = "$prefix" ]; then
  listing="["; sep=""
  for f in "$FAKE_GH_ROOT"/*.json "$FAKE_GH_ROOT"/.*.json; do
    [ -e "$f" ] || continue
    listing="$listing$sep{\"name\":\"$(basename "$f")\",\"type\":\"file\",\"sha\":\"$(git hash-object "$f")\"}"; sep=","
  done
  listing="$listing]"
  etag="\"$(printf '%s' "$listing" | git hash-object --stdin)\""
  if [ -n "$match" ] && [ "$match" = "$etag" ]; then printf 'HTTP/2.0 304 Not Modified\nEtag: %s\r\n\r\n' "$etag"; echo 'gh: HTTP 304' >&2; exit 1; fi
  [ "$include" = 1 ] && printf 'HTTP/2.0 200 OK\nEtag: %s\r\n\r\n' "$etag"
  printf '%s' "$listing"
  exit 0
fi
name="${path#"$prefix"/}"
f="$FAKE_GH_ROOT/$name"
if [ "$put" = 1 ]; then
  body="$(cat)"
  held=""; [ -f "$f" ] && held="$(git hash-object "$f")"
  if [ "$(printf '%s' "$body" | jq -r '.sha // ""')" != "$held" ]; then echo "gh: $name does not match (HTTP 409)" >&2; exit 1; fi
  printf '%s' "$body" | jq -r '.content' | tr -d '\n' | base64 -d > "$f"
  printf '{"content":{"sha":"%s"}}' "$(git hash-object "$f")"
  exit 0
fi
if [ ! -f "$f" ]; then echo '{"message":"Not Found"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1; fi
printf '{"type":"file","name":"%s","path":"readings/%s","encoding":"base64","content":"%s","sha":"%s"}' "$name" "$name" "$(base64 < "$f" | tr -d '\n')" "$(git hash-object "$f")"
GH
chmod +x "$WORK/bin/gh"
export FAKE_GH_LOG="$WORK/gh.log" FAKE_GH_ROOT="$WORK/repo" FAKE_GH_MODE="$WORK/gh-mode"
: > "$FAKE_GH_LOG"

# An account's key, computed here apart from the code under test: the first 16 hex digits of SHA-256
# over "<account id>:<org id>".
key(){ node -e 'console.log(require("node:crypto").createHash("sha256").update(process.argv[1]).digest("hex").slice(0, 16))' "$1"; }
KA="$(key uuid-a:org-uuid-a)"; KB="$(key uuid-b:org-uuid-b)"; KC="$(key uuid-c:)"
NOW_MS="$(node -p 'Date.now()')"
TAKEN=$((NOW_MS - 300000)); FIVE_RESET=$((NOW_MS + 3 * 3600000)); WEEK_RESET=$((NOW_MS + 4 * 86400000)); FABLE_RESET=$((NOW_MS + 5 * 86400000))
reading(){ printf '{"takenAt":%s,"five":{"used":%s,"resetsAt":%s},"week":{"used":%s,"resetsAt":%s},"fable":{"used":25,"resetsAt":%s}}' "$TAKEN" "$1" "$FIVE_RESET" "$2" "$WEEK_RESET" "$FABLE_RESET"; }
printf '{"v":2,"mac":"mac-one","accounts":{"%s":{"email":"user1@example.com","org":"Org A","seenAt":%s,"reading":%s}}}\n' "$KA" "$NOW_MS" "$(reading 20 40)" > "$WORK/repo/mac-one.json"
printf '{"v":2,"mac":"mac-two","accounts":{"%s":{"email":"user2@example.com","org":"Org B","seenAt":%s,"reading":%s},"%s":{"email":"user3@example.com","org":"","seenAt":%s}}}\n' "$KB" "$NOW_MS" "$(reading 10 30)" "$KC" "$NOW_MS" > "$WORK/repo/mac-two.json"
# The login file holds the account in use, and a token-shaped field the helper must never carry.
TOKEN="sk-""ant-oat01-$(printf 'Q%.0s' $(seq 1 40))"
LOGIN_FILE='{"oauthAccount":{"accountUuid":"uuid-a","organizationUuid":"org-uuid-a","emailAddress":"user1@example.com","organizationName":"Org A","accessToken":"'"$TOKEN"'"}}'
printf '%s\n' "$LOGIN_FILE" > "$WORK/home/.claude.json"
printf '{"v":2,"names":{"%s":{"name":"account B","at":%s}}}\n' "$KB" "$NOW_MS" > "$WORK/home/.claude/mods/account-room-nicknames.json"

OUT="$WORK/out/board.json"
helper(){ HOME="$WORK/home" PATH="$WORK/bin:$PATH" node "$ENTRY" "$@" 2>&1; }
figures(){ helper --out "$OUT" --board-version 1 --repo test-owner/readings; }
board(){ jq -c "$1" "$OUT" 2>&1; }

# 1. A node too old to run TypeScript is refused by name before anything is read. node with type
#    stripping turned off is such a node: it reads the entry point as plain JavaScript.
if node --no-experimental-strip-types -e 0 >/dev/null 2>&1; then
  out="$(HOME="$WORK/home" PATH="$WORK/bin:$PATH" node --no-experimental-strip-types "$ENTRY" --out "$OUT" --board-version 1 --repo test-owner/readings 2>&1)"; rc=$?
  exits "a node that cannot run TypeScript is refused with its own exit code" 4 "$rc" "$out"
  check "and the refusal names the node and what it needs" "cannot run TypeScript, which this helper is written in; it needs node 22.18 or newer" "$out"
  same "and nothing was read or written" "0 no" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ') $([ -e "$OUT" ] && echo yes || echo no)"
else
  echo "SUITE-PART-UNMEASURED the refusal of a node too old: this node has no --no-experimental-strip-types to stand in for one"
fi

# 2. Under a test runner it refuses to start, and loaded by another module it throws on loading.
out="$(NODE_TEST_CONTEXT=child figures)"; rc=$?
exits "started under node's test runner it refuses with its own exit code" 5 "$rc" "$out"
check "and says why" "started under a test runner (NODE_TEST_CONTEXT is set)" "$out"
out="$(HOME="$WORK/home" PATH="$WORK/bin:$PATH" node -e 'import(process.argv[1]).then(() => console.log("LOADED"), e => console.log("REFUSED " + e.message))' "$ENTRY" 2>&1)"
check "imported by another module it throws on loading" "REFUSED board helper: it was loaded by another module rather than run" "$out"
same "and nothing was read or written by either" "0 no" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ') $([ -e "$OUT" ] && echo yes || echo no)"

# 3. R17, R23: from the readings to board.json in one run, every account the readings hold on it, the
#    account in use first, named by its nickname where it has one.
start="$(node -p 'Date.now()')"
out="$(figures)"; rc=$?
took=$(( $(node -p 'Date.now()') - start ))
exits "a first run writes the board" 0 "$rc" "$out"
same "every account the readings hold is a row, the one in use first" "[\"$KA\",\"$KB\",\"$KC\"]" "$(board '[.entries[0].rows[].key]')"
same "each row shows its figures as percent used, and an account never read shows none" '[[20,40,25],[10,30,25],[null,null,null]]' "$(board '[.entries[0].rows[] | [.cells[].used]]')"
same "the rows are named as the account room names them" '["user1@example.com (Org A)","account B","user3@example.com"]' "$(board '[.entries[0].rows[].name]')"
same "the board says when it was built and that its figures were read, and has no problem" 'true true []' "$(jq -r '[(.builtAt >= '"$start"'), (.lastGoodReadAt == .builtAt), .problems] | map(tojson) | join(" ")' "$OUT" 2>&1)"
same "the account in use is read from the login file through mod-kit" "\"$KA\"" "$(board '.inUse')"
same "a run reads the listing and each Mac file once" "3" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ')"
if [ "$took" -lt 60000 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: a run must end inside the 60 second cadence for a figure to reach the menu bar within 2 minutes (R17); it took $took ms"; fi

# R10: nothing from the login file but the account it names reaches the board, and no sign in shape.
text="$(cat "$OUT")"
absent "the token beside the account in the login file never reaches the board" "$TOKEN" "$text"
absent "no token field is written" "accessToken" "$text"

# 4. Unchanged readings: one conditional listing, no file read, figures vouched for anew.
: > "$FAKE_GH_LOG"
built_before="$(board '.builtAt')"
out="$(figures)"; rc=$?
exits "a run over unchanged readings writes the board" 0 "$rc" "$out"
same "and asks GitHub once, with the ETag it was given" "1" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ')"
check "the one call carries If-None-Match" "If-None-Match:" "$(cat "$FAKE_GH_LOG")"
same "the figures are kept" '[[20,40,25],[10,30,25],[null,null,null]]' "$(board '[.entries[0].rows[] | [.cells[].used]]')"

# 5. R17: a reading written to one Mac file is on the board after the next run, and only it is read.
: > "$FAKE_GH_LOG"
printf '{"v":2,"mac":"mac-two","accounts":{"%s":{"email":"user2@example.com","org":"Org B","seenAt":%s,"reading":%s},"%s":{"email":"user3@example.com","org":"","seenAt":%s,"reading":%s}}}\n' "$KB" "$NOW_MS" "$(reading 10 30)" "$KC" "$NOW_MS" "$(reading 55 66)" > "$WORK/repo/mac-two.json"
out="$(figures)"; rc=$?
exits "a run after a new reading writes the board" 0 "$rc" "$out"
same "the new reading is on the board" '[55,66,25]' "$(board "[.entries[0].rows[] | select(.key == \"$KC\") | .cells[].used]")"
same "only the changed file was read" "2 api repos/test-owner/readings/contents/readings/mac-two.json" "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ') $(sed -n 2p "$FAKE_GH_LOG")"
good_at="$(board '.lastGoodReadAt')"

# 6. R2: each failure keeps every row with its figures and the time they were read, says what failed,
#    and does not move lastGoodReadAt. The board is still written, exit 3 saying it holds problems.
fails_keeping(){   # $1 = gh mode or "" ; $2 = problem kind ; $3 = what failed
  local out rc
  out="$(figures)"; rc=$?
  exits "R2: $3 writes the board with the problem recorded" 3 "$rc" "$out"
  same "R2: $3 keeps every row and its figures" '[[20,40,25],[10,30,25],[55,66,25]]' "$(board '[.entries[0].rows[] | [.cells[].used]]')"
  same "R2: $3 is recorded by kind, and the figures are not vouched for" "[\"$2\"] $good_at" "$(board '[.problems[].kind]') $(board '.lastGoodReadAt')"
  check "R2: $3 is said on stderr for the app's record" "board helper: $2" "$out"
}
echo offline > "$FAKE_GH_MODE"
fails_keeping offline unreachable "GitHub unreachable"
echo loggedout > "$FAKE_GH_MODE"
fails_keeping loggedout not-logged-in "gh not logged in"
: > "$FAKE_GH_MODE"
cp "$WORK/repo/mac-one.json" "$WORK/mac-one.good"
printf '{ not json' > "$WORK/repo/mac-one.json"
out="$(figures)"; rc=$?
exits "R2: a Mac file that does not parse writes the board with the problem recorded" 3 "$rc" "$out"
same "R2: its last good figures stay on the board" '[20,40,25]' "$(board "[.entries[0].rows[] | select(.key == \"$KA\") | .cells[].used]")"
same "R2: the problem names the Mac" '[{"kind":"unparseable","mac":"mac-one"}]' "$(board '[.problems[] | {kind, mac}]')"
cp "$WORK/mac-one.good" "$WORK/repo/mac-one.json"
out="$(figures)"; rc=$?
exits "once the file is mended the next run is clean" 0 "$rc" "$out"
printf '{ half a login file' > "$WORK/home/.claude.json"
out="$(figures)"; rc=$?
exits "R2: a login file that cannot be read writes the board with the problem recorded" 3 "$rc" "$out"
same "R2: the account last known in use stays first" "\"$KA\" [\"login-unreadable\"]" "$(board '.inUse') $(board '[.problems[].kind]')"
printf '%s\n' "$LOGIN_FILE" > "$WORK/home/.claude.json"

# 7. A run killed while it reads leaves the last board whole, and the half copy a write cut off would
#    leave is cleared by the next run. A write cut off part way is driven in the mod's own tests,
#    where the fake disk can stop it half written.
before="$(cat "$OUT")"
echo hang > "$FAKE_GH_MODE"
HOME="$WORK/home" PATH="$WORK/bin:$PATH" node "$ENTRY" --out "$OUT" --board-version 1 --repo test-owner/readings >/dev/null 2>&1 &
victim=$!
hang_wait '[ -s "$FAKE_GH_MODE.pid" ]' || { fail=$((fail + 1)); echo "FAIL: the helper never reached gh, so the kill below proves nothing"; }
kill -9 "$victim" 2>/dev/null; wait "$victim" 2>/dev/null
[ -s "$FAKE_GH_MODE.pid" ] && kill -9 "$(cat "$FAKE_GH_MODE.pid")" 2>/dev/null
rm -f "$FAKE_GH_MODE.pid"
same "a run killed while it read leaves the board as it was, byte for byte" "$before" "$(cat "$OUT")"
: > "$FAKE_GH_MODE"
printf '%s' "${before:0:40}" > "$OUT.99999999.writing"
out="$(figures)"; rc=$?
exits "the next run writes the board" 0 "$rc" "$out"
same "and clears the half copy a killed run left" "" "$(ls "$WORK/out" | grep writing || true)"
same "the board is whole JSON" "1" "$(board '.v')"

# 8. The board version the app asks for: one this helper does not write is refused, nothing written.
before="$(cat "$OUT")"
out="$(helper --out "$OUT" --board-version 2 --repo test-owner/readings)"; rc=$?
exits "a board version this helper does not write is refused" 2 "$rc" "$out"
check "by name" "board version 2 was asked for, and this helper writes only version 1" "$out"
same "and the board there is left as it was" "$before" "$(cat "$OUT")"
out="$(helper --out relative.json --board-version 1 --repo test-owner/readings)"; rc=$?
exits "an output path that is not absolute is refused" 2 "$rc" "$out"

cat > "$WORK/bin/scutil" <<'SCUTIL'
#!/usr/bin/env bash
[ "$*" = "--get LocalHostName" ] && echo mac-one
SCUTIL
chmod +x "$WORK/bin/scutil"
NAMES="$WORK/home/.claude/mods/account-room-nicknames.json"
edit(){ helper --out "$OUT" --board-version 1 --repo test-owner/readings "$@"; }
unchanged(){ same "$1 changes no name, note or board" "$kept" "$(cat "$NAMES" "$OUT"; ls -A "$WORK/repo")"; }
keep(){ kept="$(cat "$NAMES" "$OUT"; ls -A "$WORK/repo")"; }
out="$(edit --rename "$KB" --name "Side project")"; rc=$?
exits "R84: a rename is saved" 0 "$rc" "$out"
same "R84: the shared names file holds the new name" "Side project" "$(jq -r ".names[\"$KB\"].name" "$NAMES")"
same "R84: and so does the board the same run wrote" "Side project" "$(jq -r ".entries[0].rows[] | select(.key == \"$KB\") | .name" "$OUT")"
same "a rename leaves no lock behind" "no" "$([ -e "$WORK/home/.claude/state/account-room/write.lock" ] && echo yes || echo no)"
keep
out="$(edit --rename "$KB" --name "user2@example.com")"; rc=$?
exits "R85: an email address is refused as a name, with its own exit code" 7 "$rc" "$out"
unchanged "R85: a refused name"
out="$(edit --delete "$KA")"; rc=$?
exits "R82: the account in use here is not deleted" 6 "$rc" "$out"
unchanged "R82: a refused delete"
echo offline > "$FAKE_GH_MODE"
out="$(edit --delete "$KB")"; rc=$?
exits "R86: a delete that cannot reach GitHub says it was not saved" 6 "$rc" "$out"
unchanged "R86: a delete that was not saved"
: > "$FAKE_GH_MODE"
for bad in "--rename $KB" "--name Lonely" "--delete $KB --rename $KB --name Both" "--delete not-a-key"; do
  read -r -a words <<< "$bad"
  out="$(edit "${words[@]}")"; rc=$?
  exits "a change asked for as \"${bad//$KB/<key>}\" is refused" 2 "$rc" "$out"
done
unchanged "a change asked for wrongly"
out="$(edit --delete "$KB")"; rc=$?
exits "R80: a delete is saved" 0 "$rc" "$out"
same "R80: the note of it is in the shared repository, under this Mac's name" "[\"$KB\"]" "$(jq -c '.deleted | keys' "$WORK/repo/.deleted-mac-one.json")"
same "R80: the account is off the board the same run wrote" "[\"$KA\",\"$KC\"]" "$(board '[.entries[0].rows[].key]')"
out="$(figures)"; rc=$?
exits "R80: the next run is clean" 0 "$rc" "$out"
same "R80: and still leaves it off" "[\"$KA\",\"$KC\"]" "$(board '[.entries[0].rows[].key]')"
if [ "$(id -u)" -eq 0 ]; then
  echo "SUITE-PART-UNMEASURED a saved change whose board could not be written, since root writes into a folder that refuses writes"
else
  chmod a-w "$WORK/out"
  out="$(edit --rename "$KC" --name "Third")"; rc=$?
  chmod u+w "$WORK/out"
  exits "a change that was saved while the board could not be written has its own exit code" 8 "$rc" "$out"
  same "and the change is there" "Third" "$(jq -r ".names[\"$KC\"].name" "$NAMES")"
fi

# 9. R10: no board this suite saw carries a sign in.
absent "R10: the last board carries no Anthropic token shape" "sk-ant-" "$(cat "$OUT")"

# 9b. R10: the helper's own error output is kept by the app in a log, so a line that would carry a
#     sign in is withheld and said to be, whoever handed it over: an argument echoed back, or gh.
out="$(helper --out "$OUT" --board-version 1 --repo "$TOKEN")"; rc=$?
exits "R10: a repository argument that is a token is refused" 2 "$rc" "$out"
absent "R10: a token given as an argument is not echoed to the error output" "$TOKEN" "$out"
check "R10: the line that held it says it was withheld, and what it held" "board helper: a line was withheld because it held a sign in (an Anthropic key or token)" "$out"
out="$(helper --out "$OUT" --board-version 1 --repo test-owner/readings --token "$TOKEN")"; rc=$?
exits "R10: arguments that cannot be used are refused" 2 "$rc" "$out"
absent "R10: and are not echoed when one of them is a token" "$TOKEN" "$out"
check "R10: that line too says it was withheld" "a line was withheld because it held a sign in" "$out"
out="$(helper --out "$OUT" --board-version 1 --repo test-owner/readings --extra value)"; rc=$?
check "arguments that hold no sign in are still echoed, so the refusal can be acted on" '--extra' "$out"
out="$(helper --out "$OUT" --board-version 1 --repo "not a repository
$TOKEN")"; rc=$?
absent "R10: a token on one line of what is said is not echoed" "$TOKEN" "$out"
check "R10: the line it was on says it was withheld" "a line was withheld because it held a sign in" "$out"
check "R10: and the line beside it, which held none, is still said" 'board helper: the readingsRepo setting "not a repository' "$out"
# The check for a sign in is the core's own, so the core is loaded before anything is echoed. A
# helper whose core cannot be loaded (here a copy of the entry point with no core beside it) reads
# nothing, echoes none of its arguments, and exits 1.
mkdir -p "$WORK/lone/bin"
cp "$ENTRY" "$WORK/lone/bin/board.ts"
out="$(HOME="$WORK/home" PATH="$WORK/bin:$PATH" node "$WORK/lone/bin/board.ts" --out "$WORK/lone/board.json" --board-version 1 --repo "$TOKEN" 2>&1)"; rc=$?
exits "a helper whose own code cannot be loaded exits 1" 1 "$rc" "$out"
check "and says so, with the error's code" "board helper: its own code could not be loaded (ERR_MODULE_NOT_FOUND), so nothing was read" "$out"
absent "R10: and echoes no argument, the check for a sign in not being loaded" "$TOKEN" "$out"
if [ ! -e "$WORK/lone/board.json" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: a helper whose own code cannot be loaded writes no board"; fi
# gh echoing a token in its own error: the failure becomes a problem, and a problem is written to
# board.json as well as said, so its text is recorded without the token.
echo leak > "$FAKE_GH_MODE"
out="$(FAKE_GH_LEAK="$TOKEN" figures)"; rc=$?
absent "R10: a token gh printed never reaches the error output" "$TOKEN" "$out"
absent "R10: a token gh printed never reaches the board, in a problem's own text or anywhere else" "$TOKEN" "$(cat "$OUT")"
exits "R10: the board is still written, with gh's failure as a problem on it" 3 "$rc" "$out"
check "R10: the problem gh's token was in says its reason was withheld, and what it held" "the reason was withheld because it held a sign in (an Anthropic key or token)" "$out"
check "R10: and the board says the same of it" "the reason was withheld because it held a sign in (an Anthropic key or token)" "$(cat "$OUT")"
: > "$FAKE_GH_MODE"
out="$(figures)"; rc=$?
exits "once gh answers again the next run is clean" 0 "$rc" "$out"

# 9c. R14, R3: one reading of each limit shows as the same percent used on every surface this
#     repository computes: the board's cells (which the tile, the menu bar item and the full list
#     draw from), the account room card and the status line, which shows no Fable week. The figures
#     are ones a second way of rounding would split (a half goes to the even percent), and the same
#     reading is shown again once its resets have passed. The card's line for the settled design's
#     own figures is compared with the design's fixture. While an account's week shows 100, until
#     the week resets, the board shows its five hour and Fable limits full, the status line shows
#     its five hour limit full, and the card reads the same function but draws figures only for an
#     account with room. A limit with no reading stays without a figure.
STATUSLINE="$ROOT/payload/mods/status-bar/statusline.sh"
DESIGN_FIXTURE="$ROOT/docs/design/3979-account-room-card-used.fixture.json"
SURFACES_NOW=2000000000
surfaces(){   # $1 $2 $3 = 5 hour, week and Fable week used  $4 = the resets, in seconds from now  [$5 = read this many seconds ago]
  node --input-type=module -e '
    const [mod, five, week, fable, resetIn, nowS, readAgo] = process.argv.slice(1)
    const now = Number(nowS) * 1000
    const resetsAt = now + Number(resetIn) * 1000
    const { board } = await import(mod + "/hooks/board.ts")
    const { card, verdict } = await import(mod + "/hooks/room.ts")
    const limit = used => ({ used: Number(used), resetsAt })
    const side = { id: "side", email: "user2@example.com", org: "Org B", nickname: "Side", reading: { takenAt: now - Number(readAgo) * 1000, five: limit(five), week: limit(week), fable: limit(fable) } }
    const here = { id: "here", email: "user1@example.com", org: "Org A", nickname: null, reading: { takenAt: now, five: { used: 10, resetsAt: now + 3600000 }, week: { used: 99.9, resetsAt: now + 86400000 } } }
    const row = board({ accounts: new Map([[side.id, side]]), nicknames: { names: {} }, inUse: null, offset: 0 }, now).rows[0]
    console.log("board " + row.cells.map(c => c.window + "=" + c.used).join(" "))
    const drawn = card({ verdict: verdict(here, [side], now), phase: { kind: "idle" }, now, offset: 0, unavailable: [] })
    const line = (drawn.lines[1] ?? []).map(p => p.text ?? "").join("")
    const figures = [...line.matchAll(/(\d+)% of (5 hour|week|Fable week) used/g)].map(m => ({ "5 hour": "five", week: "week", "Fable week": "fable" })[m[2]] + "=" + m[1])
    console.log("card " + figures.join(" "))
    console.log("line " + line)
  ' "$MOD" "$1" "$2" "$3" "$4" "$SURFACES_NOW" "${5:-60}" 2>&1
}
statusline(){   # $1 $2 = 5 hour and week used  $3 = the resets, in seconds from now
  printf '{"session_id":"s1","workspace":{"current_dir":"%s"},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}}}' "$WORK" "$1" "$((SURFACES_NOW + $3))" "$2" "$((SURFACES_NOW + $3))" \
    | HOME="$WORK/home" STATUSLINE_NOW="$SURFACES_NOW" bash "$STATUSLINE" 2>&1 | sed $'s/\033\\[[0-9;]*m//g' | sed -n 's/.*5h \([0-9]*\)%.*week \([0-9]*\)%.*/five=\1 week=\2/p'
}
full_week(){   # $1 $2 $3 = 5 hour, week and Fable used, "-" for never read  $4 $5 $6 = their resets, in seconds from now
  node --input-type=module -e '
    const [mod, five, week, fable, fiveIn, weekIn, fableIn, nowS] = process.argv.slice(1)
    const now = Number(nowS) * 1000
    const { board } = await import(mod + "/hooks/board.ts")
    const { card, verdict } = await import(mod + "/hooks/room.ts")
    const limits = Object.fromEntries([["five", five, fiveIn], ["week", week, weekIn], ["fable", fable, fableIn]]
      .filter(([, used]) => used !== "-").map(([w, used, at]) => [w, { used: Number(used), resetsAt: now + Number(at) * 1000 }]))
    const side = { id: "side", email: "user2@example.com", org: "Org B", nickname: "Side", reading: { takenAt: now - 60000, ...limits } }
    const here = { id: "here", email: "user1@example.com", org: "Org A", nickname: null, reading: { takenAt: now, five: { used: 10, resetsAt: now + 3600000 }, week: { used: 99.9, resetsAt: now + 86400000 } } }
    const row = board({ accounts: new Map([[side.id, side]]), nicknames: { names: {} }, inUse: null, offset: 0 }, now).rows[0]
    console.log("board " + row.cells.map(c => c.window + "=" + c.used).join(" "))
    const drawn = card({ verdict: verdict(here, [side], now), phase: { kind: "idle" }, now, offset: 0, unavailable: [] })
    const line = (drawn.lines[1] ?? []).map(p => p.text ?? "").join("")
    const figures = [...line.matchAll(/(\d+)% of (5 hour|week|Fable week) used/g)].map(m => ({ "5 hour": "five", week: "week", "Fable week": "fable" })[m[2]] + "=" + m[1])
    console.log("card " + figures.join(" "))
  ' "$MOD" "$1" "$2" "$3" "$4" "$5" "$6" "$SURFACES_NOW" 2>&1
}
statusline_each(){   # $1 $2 = 5 hour and week used, "-" for none  $3 $4 = their resets, in seconds from now
  local five='' week=''
  [ "$1" = - ] || five="\"five_hour\":{\"used_percentage\":$1,\"resets_at\":$((SURFACES_NOW + $3))},"
  [ "$2" = - ] || week="\"seven_day\":{\"used_percentage\":$2,\"resets_at\":$((SURFACES_NOW + $4))},"
  printf '{"session_id":"s1","workspace":{"current_dir":"%s"},"rate_limits":{%s"x":0}}' "$WORK" "$five$week" \
    | HOME="$WORK/home" STATUSLINE_NOW="$SURFACES_NOW" bash "$STATUSLINE" 2>&1 | sed $'s/\033\\[[0-9;]*m//g' \
    | sed -n -e 's/.*5h \([0-9]*\)%.*week \([0-9]*\)%.*/five=\1 week=\2/p' -e t -e 's/.*week \([0-9]*\)%.*/week=\1/p'
}
if command -v jq >/dev/null 2>&1; then
  out="$(surfaces 67.5 82.5 20.4 3600)"
  same "R14: the board's cells show 67.5, 82.5 and 20.4 as 68, 82 and 20" "board five=68 week=82 fable=20" "$(printf '%s\n' "$out" | sed -n 1p)"
  same "R14: the account room card shows the same percents" "card five=68 week=82 fable=20" "$(printf '%s\n' "$out" | sed -n 2p)"
  same "R14: the status line shows the same percents for the limits it has" "five=68 week=82" "$(statusline 67.5 82.5 3600)"
  out="$(surfaces 67.5 82.5 20.4 -1)"
  same "R3: once its reset has passed a limit is 0% on the board" "board five=0 week=0 fable=0" "$(printf '%s\n' "$out" | sed -n 1p)"
  same "R3: and on the account room card" "card five=0 week=0 fable=0" "$(printf '%s\n' "$out" | sed -n 2p)"
  same "R3: and on the status line" "five=0 week=0" "$(statusline 67.5 82.5 -1)"
  same "R3: a reset this very second has passed on every surface" "board five=0 week=0 fable=0 / card five=0 week=0 fable=0 / five=0 week=0" "$(surfaces 67.5 82.5 20.4 0 | sed -n '1,2p' | paste -sd/ - | sed 's|/| / |g') / $(statusline 67.5 82.5 0)"
  # R14, R25: while an account's week shows 100 the board shows its five hour and Fable limits full
  # and the status line, which has no Fable limit, its five hour limit, one table of cases run
  # through the board, the card and the status line. The card draws figures only for an account
  # with room, so a full week leaves its line empty. "-" is a limit never read.
  # Columns: five hour, week, Fable, their resets in seconds from now | board | card | status line.
  while IFS='|' read -r case_in want_board want_card want_line; do
    read -r c_five c_week c_fable c_five_in c_week_in c_fable_in <<< "$case_in"
    got="$(full_week "$c_five" "$c_week" "$c_fable" "$c_five_in" "$c_week_in" "$c_fable_in")"
    same "R14 table, $case_in: the board" "board $want_board" "$(printf '%s\n' "$got" | sed -n 1p)"
    same "R14 table, $case_in: the account room card" "card $want_card" "$(printf '%s\n' "$got" | sed -n 2p)"
    same "R14 table, $case_in: the status line" "$want_line" "$(statusline_each "$c_five" "$c_week" "$c_five_in" "$c_week_in")"
  done <<'TABLE'
30 100 40 10800 3600 432000|five=100 week=100 fable=100||five=100 week=100
30 99.5 40 10800 3600 432000|five=100 week=100 fable=100||five=100 week=100
30 99.4 40 10800 3600 432000|five=30 week=99 fable=40|five=30 week=99 fable=40|five=30 week=99
30 100 40 10800 -1 432000|five=30 week=0 fable=40|five=30 week=0 fable=40|five=30 week=0
- 100 40 10800 3600 432000|five=null week=100 fable=100||week=100
30 100 - 10800 3600 432000|five=100 week=100 fable=null||five=100 week=100
100 100 40 10800 3600 432000|five=100 week=100 fable=100||five=100 week=100
30 60 100 10800 86400 432000|five=30 week=60 fable=100||five=30 week=60
TABLE
  # Requirement 2.1: the settled design's figures, read at 3:09 PM and drawn at 5:00 PM the same day.
  out="$(SURFACES_NOW=1791133200 surfaces 12 35 20 86400 6660)"
  same "the card's figures line is the settled design's, character for character" "line $(jq -r '.figures' "$DESIGN_FIXTURE")" "$(printf '%s\n' "$out" | sed -n 3p)"
else
  echo "SUITE-PART-UNMEASURED R14 over every surface: jq is not installed, and the status line and the design fixture are read with it"
fi

# 10. R13 (and R10's reading half): every file the helper loads names no Anthropic address and reads
#     no sign in. The scan is seen to fail on a planted copy each run, so a scan that finds nothing is
#     a scan that can find something.
out="$(node "$TOOL" scan-source "$ENTRY" "$MOD/bin/usage-report.ts" 2>&1)"; rc=$?
exits "R13: the helper's own code names no Anthropic address and reads no sign in" 0 "$rc" "$out"
check "and the scan followed the helper into what it loads" "files the helper loads were read" "$out"
loaded="$(printf '%s\n' "$out" | sed -n 's/^scan-source: \([0-9]*\) files.*/\1/p')"
if [ "${loaded:-0}" -ge 8 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: the scan read only ${loaded:-0} files, fewer than the helper loads: $out"; fi
mkdir -p "$WORK/planted/mods"
cp -R "$ROOT/payload/mods/account-room" "$ROOT/payload/mods/mod-kit" "$WORK/planted/mods/"
printf "const usage = 'https://api.anthropic.com/api/oauth/usage'\nconst cred = 'security find-generic-password -s \"Claude Code-credentials\" -w'\n" >> "$WORK/planted/mods/account-room/bin/board-core.ts"
out="$(node "$TOOL" scan-source "$WORK/planted/mods/account-room/bin/board.ts" 2>&1)"; rc=$?
exits "R13: an Anthropic address planted in a file the helper loads fails the scan" 1 "$rc" "$out"
check "and it is named" "names an Anthropic address" "$out"
check "and a sign in read planted beside it is named too" "reads a sign in" "$out"
rm "$WORK/planted/mods/mod-kit/hooks/login.ts"
out="$(node "$TOOL" scan-source "$WORK/planted/mods/account-room/bin/board.ts" 2>&1)"; rc=$?
exits "a file the helper loads that is missing is a scan that cannot vouch, never a pass" 2 "$rc" "$out"

# 11. R20: every email and organisation in the committed fixtures and test data is invented.
data=("$FIXTURES"/*.json "$MOD/tests/board-helper.test.ts" "$MOD/tests/board-fakes.ts" "$MOD/tests/edits.test.ts" "$MOD/tests/delete-note.test.ts" "$MOD/tests/usage-report.test.ts" "$TOOL" "$ROOT/tests/test-account-limits-board.sh")
out="$(node "$TOOL" invented "$INVENTED" "${data[@]}" 2>&1)"; rc=$?
exits "R20: the fixtures and test data hold only invented accounts" 0 "$rc" "$out"
checked="$(printf '%s\n' "$out" | sed -n 's/.* \([0-9]*\) emails and organisations checked.*/\1/p')"
if [ "${checked:-0}" -ge 20 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: R20 checked only ${checked:-0} emails and organisations, so it read less than the fixtures hold: $out"; fi
# Put together here, so this file itself holds no address the scan above would refuse.
REAL_EMAIL="someone@realcorp."io
printf '{"email":"%s","%s":"%s"}\n' "$REAL_EMAIL" org "Real Corp" > "$WORK/real.json"
out="$(node "$TOOL" invented "$INVENTED" "$WORK/real.json" 2>&1)"; rc=$?
exits "R20: a real looking email and organisation fail the scan" 1 "$rc" "$out"
check "the email is named" "the email $REAL_EMAIL is not on the invented list" "$out"
check "the organisation is named" 'the organisation "Real Corp" is not on the invented list' "$out"

# 12. The committed board fixtures are exactly what the helper writes for each state.
out="$(node "$TOOL" fixtures "$WORK/fixtures" 2>&1)"; rc=$?
exits "the fixtures are generated" 0 "$rc" "$out"
diffs="$(diff -r "$FIXTURES" "$WORK/fixtures" 2>&1)"
same "every committed fixture is what the helper writes now (regenerate with: node tools/account-limits-board.ts fixtures tests/fixtures/account-limits-board)" "" "$diffs"
same "every state the design rounds list has a fixture or a reason" "18" "$(jq 'length' "$FIXTURES/states.json" 2>&1)"

# 12a. Which accounts a Mac shows is judged in two places, the helper's shownOn and the app's own in
#      Swift, and one committed file of cases holds them to each other: the mod's tests and the
#      app's tests both read it. It is exactly what shownOn answers now, so a change to the helper's
#      answer fails here until the file is written again, and then fails the app's tests.
SHOWN_CASES="$ROOT/payload/mods/account-room/tests/shown-cases.ts"
out="$(node "$TOOL" shown-cases "$WORK/shown-cases.ts" 2>&1)"; rc=$?
exits "the shown cases are generated" 0 "$rc" "$out"
diff "$SHOWN_CASES" "$WORK/shown-cases.ts" > "$WORK/shown-cases.diff" 2>&1
diffs="$(head -20 "$WORK/shown-cases.diff")"
same "the committed shown cases are what the helper answers now (regenerate with: node tools/account-limits-board.ts shown-cases payload/mods/account-room/tests/shown-cases.ts)" "" "$diffs"
cases="$(sed '1,/^export default/d' "$SHOWN_CASES" | sed '1s/^/{/' | jq '.cases | length' 2>&1)"
if [ "${cases:-0}" -ge 100 ] 2>/dev/null; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: the shown cases file holds ${cases:-no} cases, fewer than the 100 it is written with"; fi

# 12b. The board a figures run writes carries the accounts at a limit in the order they are back, so
#      the list and every tile read one answer, the first: of three accounts at a limit, the one
#      whose 5 hr limit resets soonest, and once that has passed the one whose full week holds
#      it until the day after next. The rest of the order is what a reader whose board has stopped
#      being rewritten falls back on. Read from the boards just written, one list per entry, as the
#      account's name, the limit and the time after the build.
named(){ jq -c '.builtAt as $built | [.entries[] | . as $e | [.resetOrder[] | . as $held | [($e.rows[] | select(.key == $held.key) | .name), .window, (.at - $built)]]]' "$WORK/fixtures/$1.json" 2>&1; }
same "three at a limit: each board carries the accounts in the order they are back, and drops one once its time has passed" \
  '[[["user2@example.com","five",1200000],["user3@example.com (Org A)","week",208020000],["user1@example.com (Org B)","week",259200000]],[["user3@example.com (Org A)","week",208020000],["user1@example.com (Org B)","week",259200000]],[["user3@example.com (Org A)","week",208020000],["user1@example.com (Org B)","week",259200000]]]' "$(named three-at-a-limit)"
same "no account at a limit: the board carries no reset time" '[[],[]]' "$(named fresh-figures)"
same "a full week: the week's reset comes first, then the reset of the limit that itself read full" \
  '[[["user1@example.com (Org B)","week",1200000],["user3@example.com (Org A)","five",10800000]],[["user3@example.com (Org A)","five",10800000]],[["user3@example.com (Org A)","five",10800000]]]' "$(named week-full)"

# 12c. A pull installs this helper before anybody rebuilds the app, so the app as it was built
#      before the board carried reset times must still read every board written now: the version it
#      asks for, and every field its decoder requires, present and of the kind it reads. The fields
#      are listed here as that decoder required them, so a field renamed, removed or retyped fails
#      here by name.
older_app_reads(){ jq -r '
  def kind($k; $t): if has($k) | not then "\($k) is missing" elif (.[$k] | type) as $x | ($t | index($x)) == null then "\($k) is \(.[$k] | type)" else empty end;
  [ (if .v != 1 then "v is \(.v)" else empty end),
    kind("builtAt"; ["number"]), kind("lastGoodReadAt"; ["number", "null"]), kind("inUse"; ["string", "null"]),
    kind("problems"; ["array"]), kind("entries"; ["array"]),
    (.problems[]? | kind("kind"; ["string"]), kind("why"; ["string"])),
    (if (.entries | length) == 0 then "entries is empty" else empty end),
    (.entries[]? | kind("at"; ["number"]), kind("notUpdating"; ["boolean"]), kind("rows"; ["array"]),
      (.rows[]? | kind("key"; ["string"]), kind("name"; ["string"]), kind("room"; ["number", "null"]), kind("inUse"; ["boolean"]),
        kind("useFirst"; ["boolean"]), kind("atLimit"; ["boolean"]), kind("neverRead"; ["boolean"]), kind("stale"; ["boolean"]),
        kind("notReadSince"; ["number", "null"]), kind("cells"; ["array"]),
        (.cells[]? | kind("window"; ["string"]), kind("used"; ["number", "null"]), kind("resetsAt"; ["number", "null"]), kind("readAt"; ["number", "null"]))))
  ] | unique | join("; ")' "$1" 2>&1; }
older=""
for f in "$WORK/fixtures"/*.json; do
  case "$(basename "$f")" in states.json) continue ;; esac
  why="$(older_app_reads "$f")"
  [ -z "$why" ] || older="$older$(basename "$f"): $why
"
done
same "every board written now holds what the app built before reset times requires" "" "$older"
same "the older app's check is seen to refuse: a board with a row's name removed and its version raised" "name is missing; v is 2" \
  "$(jq '.v = 2 | del(.entries[0].rows[0].name)' "$WORK/fixtures/three-at-a-limit.json" > "$WORK/older-broken.json"; older_app_reads "$WORK/older-broken.json")"

# 13. The mod turns on erasableSyntaxOnly: TypeScript the stripping node cannot run fails its type check.
. "$ROOT/tools/lib/pinned-compiler.sh" 2>/dev/null && pinned_compiler_ensure "$ROOT/tools/typescript" >/dev/null 2>&1
TSC="$ROOT/tools/typescript/node_modules/.bin/tsc"
if [ -x "$TSC" ]; then
  P="$WORK/erasable"
  mkdir -p "$P/.claude-plugin/types" "$P/hooks"
  cp "$MOD/tsconfig.json" "$P/tsconfig.json"
  printf '{"compilerOptions":{"strict":true,"noEmit":true,"target":"es2023","module":"esnext","moduleResolution":"bundler","types":[]},"include":["../../hooks"]}\n' > "$P/.claude-plugin/types/tsconfig.json"
  printf 'export enum Window { Five, Week }\n' > "$P/hooks/probe.ts"
  out="$("$TSC" -p "$P" --noEmit 2>&1)"
  check "the mod's own tsconfig refuses syntax node cannot strip (an enum)" "TS1294" "$out"
else
  echo "SUITE-PART-UNMEASURED the erasableSyntaxOnly check: the pinned TypeScript compiler could not be installed here"
fi

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
