#!/usr/bin/env bash
# Tests for make-switcher.py, the tool that builds a design round's switcher page.
#
# Everything here runs against real files in a temp directory. The generator
# touches no network and starts no browser, so there is nothing to stub and no
# clock or sleep to inject.
#
# The regression these tests exist for is real and dated. On 2026-09-07 a
# hand written switcher (round13-dismiss.html) drew a keyboard badge on every
# tab and had no keydown listener at all, so it showed three shortcuts that did
# nothing, and the round before it had working ones. Badges and handler are
# emitted from ONE list here, and a key that cannot be wired is refused rather
# than drawn.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679), handed to the stand ins this suite writes as FAKE_HANG_S, since they run as
# processes of their own.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../../hooks/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/../../hooks/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SCRIPT="$DIR/make-switcher.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
# What the last real Chrome run did, kept by headless_dom below, said under every failed check: most
# of this suite's checks read a page Chrome drew, and a miss there otherwise reads only NO-PROBE
# (claude-config#2260). Said for every failure, labelled as the last run, since a check cannot know
# whether its value came from Chrome; the reader can.
chrome_said() {
  [ -s "$TMP/chrome-last.said" ] && echo "  the last Chrome run before this check: $(cat "$TMP/chrome-last.said")"
  return 0
}
check() { # check <description> <expected-substring> <actual>
  if [[ "$3" == *"$2"* ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1"
    echo "  expected to contain: $2"
    echo "  actual (first 400 chars): ${3:0:400}"
    chrome_said
  fi
}
check_eq() { # check_eq <description> <expected> <actual>
  if [[ "$3" == "$2" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 (expected '$2', got '$3')"
    chrome_said
  fi
}
check_not() { # check_not <description> <forbidden-substring> <actual>
  if [[ "$3" != *"$2"* ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 (output should not contain '$2')"
    chrome_said
  fi
}

# --- fixtures ---

printf 'function buildScreen(variant) { var d = document.createElement("div"); d.className = "screen " + variant; return d; }\n' > "$TMP/builder.js"
printf '.screen { color: #111; }\n' > "$TMP/screen.css"

# spec <file> <variants-json> [extra-top-level-json]
spec() {
  local out="$1" variants="$2" extra="${3:-}"
  python3 - "$out" "$variants" "$extra" <<'PY'
import json, sys
out, variants, extra = sys.argv[1], sys.argv[2], sys.argv[3]
s = {
  "title": "Ovation, the rail",
  "round": "Which colour carries the rail",
  "asks": "The rail is twenty times the area of the bands.",
  "measurement": "72 contrast checks, worst 4.83.",
  "builder": "builder.js",
  "styles": "screen.css",
  "variants": json.loads(variants),
}
s["screen"] = "terminal"
if extra:
  more = json.loads(extra)
  if "chrome" in more:
    s.pop("screen")
  s.update(more)
open(out, "w").write(json.dumps(s))
PY
}

TWO='[{"key":"1","name":"Espresso","why":"The warm one you settled on, at twenty times the area.","measured":"Worst contrast 5.65."},
      {"key":"2","name":"Ink","why":"Near black, no hue, so this asks whether the panel or the colour was doing the work."}]'

run() { python3 "$SCRIPT" "$@" 2>&1; }

# A captured chrome beside every spec this suite writes into $TMP, for the rounds that test a round
# drawn in a product rather than the terminal (claude-config#1364).
cat > "$TMP/chrome.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>header { height: 40px; }</style></head>
<body><header>Demo</header><main id="main"></main></body></html>
HTML
IN_CHROME='{"chrome": {"captured": "chrome.html", "from": "the suite demo page", "slot": "#main", "width": 640}}'

# --- 1. a good spec produces a page carrying every option and its reason ---

spec "$TMP/spec.json" "$TWO"
out="$(run "$TMP/spec.json" "$TMP/out.html")"; rc=$?
check_eq "a good spec exits 0" "0" "$rc"
page="$(cat "$TMP/out.html" 2>/dev/null)"
check "the round title is on the page" "Which colour carries the rail" "$page"
check "what the round asks is on the page" "twenty times the area of the bands" "$page"
check "the round's measurement is on the page" "72 contrast checks" "$page"
check "the first option is named" "Espresso" "$page"
check "the second option is named" "Ink" "$page"
check "the first option's reason is carried" "The warm one you settled on" "$page"
check "the second option's reason is carried" "whether the panel or the colour" "$page"
check "an option's own measurement is carried" "Worst contrast 5.65." "$page"
check "the builder is inlined" "function buildScreen" "$page"
check "the styles are inlined" ".screen { color: #111; }" "$page"

# --- 2. every key badge drawn is a key that actually works ---

check "the page listens for keys" "keydown" "$page"
check "left arrow steps back" "ArrowLeft" "$page"
check "right arrow steps on" "ArrowRight" "$page"
check "the first key is in the data the handler reads" '"key": "1"' "$page"
check "the second key is in the data the handler reads" '"key": "2"' "$page"
check_eq "the page declares its options exactly once" "1" "$(grep -c 'var VARIANTS =' "$TMP/out.html")"
check_eq "the page wires keys exactly once" "1" "$(grep -c 'addEventListener("keydown"' "$TMP/out.html")"

# --- 3. the page needs nothing from the network ---

check_not "no external script" "<script src=" "$page"
check_not "no external stylesheet" "<link" "$page"
check_not "no http reference" "http://" "$page"
check_not "no https reference" "https://" "$page"

# --- 4. a key that cannot be wired is refused, not drawn ---

BAD_KEY='[{"key":"Esc","name":"A","why":"first reason"},{"key":"2","name":"B","why":"second reason"}]'
spec "$TMP/badkey.json" "$BAD_KEY"
out="$(run "$TMP/badkey.json" "$TMP/badkey.html")"; rc=$?
check_eq "a multi character key exits 2" "2" "$rc"
check "the refusal names the variant" "A" "$out"
check "the refusal says what is wrong with the key" "Esc" "$out"
check_eq "nothing is written when a key is refused" "0" "$([ -e "$TMP/badkey.html" ] && echo 1 || echo 0)"

# --- 5. an option with no reason is refused ---

NO_WHY='[{"key":"1","name":"A","why":"first reason"},{"key":"2","name":"B","why":"   "}]'
spec "$TMP/nowhy.json" "$NO_WHY"
out="$(run "$TMP/nowhy.json" "$TMP/nowhy.html")"; rc=$?
check_eq "an option with no reason exits 2" "2" "$rc"
check "the refusal names the option with no reason" "B" "$out"
check_eq "nothing is written when a reason is missing" "0" "$([ -e "$TMP/nowhy.html" ] && echo 1 || echo 0)"

# --- 6. a missing builder is a loud failure, not a page with a dead stage ---

spec "$TMP/nobuilder.json" "$TWO" '{"builder":"absent.js"}'
out="$(run "$TMP/nobuilder.json" "$TMP/nobuilder.html")"; rc=$?
check_eq "a missing builder exits 2" "2" "$rc"
check "the refusal names the missing file" "absent.js" "$out"
check_eq "no page is written for a missing builder" "0" "$([ -e "$TMP/nobuilder.html" ] && echo 1 || echo 0)"

# --- 7. a switcher with nothing to compare is refused ---

ONE='[{"key":"1","name":"Only","why":"the only one"}]'
spec "$TMP/one.json" "$ONE"
out="$(run "$TMP/one.json" "$TMP/one.html")"; rc=$?
check_eq "one option exits 2" "2" "$rc"
check "the refusal says a switcher needs two" "two" "$out"

# --- 8. two options sharing a key are refused ---

DUP='[{"key":"1","name":"A","why":"first reason"},{"key":"1","name":"B","why":"second reason"}]'
spec "$TMP/dup.json" "$DUP"
out="$(run "$TMP/dup.json" "$TMP/dup.html")"; rc=$?
check_eq "a repeated key exits 2" "2" "$rc"
check "the refusal names the repeated key" "1" "$out"

# --- 9. an unreadable spec says so rather than crashing ---

printf '{ not json\n' > "$TMP/broken.json"
out="$(run "$TMP/broken.json" "$TMP/broken.html")"; rc=$?
check_eq "a broken spec exits 2" "2" "$rc"
check "a broken spec is reported as unreadable" "read" "$out"
check_not "a broken spec does not print a traceback" "Traceback" "$out"

out="$(run "$TMP/absent-spec.json" "$TMP/x.html")"; rc=$?
check_eq "a missing spec exits 2" "2" "$rc"
check "a missing spec names the file" "absent-spec.json" "$out"

# --- 10. usage ---

out="$(run)"; rc=$?
check_eq "no arguments exits 2" "2" "$rc"
check "no arguments prints usage" "Usage:" "$out"

# --- 11. the keys actually work, proved in a browser engine ---
#
# The checks above read the emitted source, and source cannot tell a wired key from a
# drawn one: that is exactly the regression this tool exists to stop. So the page is
# loaded in real Chrome, keys are dispatched, and the rendered result is read back.
# When Chrome is not on this machine the section reports UNMEASURED rather than passing,
# because a check that silently skips is indistinguishable from one that succeeded.

# Every Chrome run goes through headless-dom.sh (#801): Chrome prints the page at once and then
# sits in its own teardown, 10 s a run plain and indefinitely with its own profile (measured
# 2026-10-05), which held this suite to its whole 1,200 s wall clock. The wrapper hands back the
# page as soon as it is complete, ends Chrome, and fails by name past its deadline (L110). Proved
# first on stand in Chromes, so the deadline is seen to fire (L1) without a real browser.
HEADLESS_DOM="$DIR/headless-dom.sh"
FAKE_CHROME="$TMP/fake-chrome"
cat > "$FAKE_CHROME" <<'FAKE'
#!/bin/bash
# A stand in for Chrome: prints a page (or nothing) and then never exits, as Chrome's teardown does.
echo "$*" > "$FAKE_ARGS"
# A Chrome that copies itself on launch into the per user code sign clone folder, as Chrome 154
# does, and holds the copy open while it runs (#988).
if [ -n "${FAKE_CLONE_MADE:-}" ]; then
  clone="$(mktemp -d "$HEADLESS_DOM_CLONE_DIR/code_sign_clone.XXXXXX")"
  : > "$clone/Google Chrome"
  exec 7< "$clone/Google Chrome"
  echo "$clone" > "$FAKE_CLONE_MADE"
  # Another Chrome's copy, made while this one runs and held by nothing in this run.
  [ -n "${FAKE_FOREIGN_MADE:-}" ] && mktemp -d "$HEADLESS_DOM_CLONE_DIR/code_sign_clone.XXXXXX" > "$FAKE_FOREIGN_MADE"
  # Waits, bounded, for a process outside this run to open the copy as well.
  if [ -n "${FAKE_WAIT_HELD:-}" ]; then
    t0=$SECONDS; while [ ! -e "$FAKE_WAIT_HELD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do sleep 0.05; done
  fi
fi
# A Chrome that gives up at once: half a page, a clean exit, nothing left running.
[ "${FAKE_QUIT:-no}" = yes ] && { printf '<html><head></head><body><p>half'; exit 0; }
# Its helper starts, and is recorded, before the page is printed: the wrapper may stop it the
# moment the page is complete, so nothing after the page is sure to run.
sleep 300 &
echo $! > "$FAKE_CHILD"
[ "${FAKE_PAGE:-yes}" = yes ] && printf '<html><head></head><body><p>made</p></body></html>\n'
wait
FAKE
chmod +x "$FAKE_CHROME"
export FAKE_ARGS="$TMP/fake-args" FAKE_CHILD="$TMP/fake-child"
# The stand ins copy themselves into a folder of this suite's own, never the real per user one.
CLONES="$TMP/clones"
mkdir -p "$CLONES"
export HEADLESS_DOM_CLONE_DIR="$CLONES"
child_state(){ local c; c="$(cat "$FAKE_CHILD" 2>/dev/null)"; [ -n "$c" ] || { echo "never started"; return; }; kill -0 "$c" 2>/dev/null && echo alive || echo gone; }
wall_begin chrome-never-exits
dom="$(HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>/dev/null)"; rc=$?
wall_within 10 30; took_rc=$?
check_eq "the page a Chrome printed is handed back though Chrome never exits" "0 <p>made</p>" "$rc $(printf '%s' "$dom" | grep -o '<p>made</p>')"
check_eq "and at once, not after the deadline" "1" "$([ "$took_rc" = 0 ] && echo 1 || echo "0 ($WALL_SAID)")"
check_eq "and Chrome and what it started are ended" "gone" "$(child_state)"
check "Chrome is run with a profile of its own" "--user-data-dir=" "$(cat "$FAKE_ARGS")"
check "and with the caller's arguments" "--dump-dom file:///x.html" "$(cat "$FAKE_ARGS")"
rm -f "$FAKE_CHILD"
wall_begin chrome-no-page
dom="$(FAKE_PAGE=no HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=2 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/late.err")"; rc=$?
wall_within 5; took_rc=$?
check_eq "a Chrome that never gives a page fails at the deadline with 124" "124" "$rc"
check_eq "within a few seconds of a quiet Mac's work of it" "1" "$([ "$took_rc" = 0 ] && echo 1 || echo "0 ($WALL_SAID)")"
check "and says why, naming the deadline" "no complete page within 2s (HEADLESS_DOM_DEADLINE)" "$(cat "$TMP/late.err")"
check_eq "and nothing is printed as though it were a page" "" "$dom"
check_eq "and is ended too" "gone" "$(child_state)"
# A Chrome that EXITS 0 without a complete page is a failure too: handing back half a page with a
# clean status read as success to every caller (claude-config#677).
dom="$(FAKE_QUIT=yes HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/quit.err")"; rc=$?
check_eq "a Chrome that exits 0 with no complete page fails" "1" "$([ "$rc" -ne 0 ] && echo 1 || echo "0 (exit $rc)")"
check "and says why" "ended without a complete page" "$(cat "$TMP/quit.err")"
check_eq "and prints nothing as though it were a page" "" "$dom"

# --- the copy of itself Chrome makes on each launch is not left behind (#988) ---
#
# Chrome copies its app bundle into a per user code sign clone folder on every launch and removes
# the copy only on a normal quit, which a headless dump never reaches, so every run left one: 114
# of them on 2026-10-08. Chrome is told not to make the copy, and should one appear anyway, the copy
# THIS run's Chrome held is removed after the kill, and nothing else in that folder ever is.
check "Chrome is told not to copy itself" "--disable-features=MacAppCodeSignClone" "$(cat "$FAKE_ARGS")"
HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --disable-features=Translate --dump-dom --disable-features=Foo file:///x.html >/dev/null 2>&1
check "and every one of a caller's own disabled features is kept beside it" "--disable-features=Translate,Foo,MacAppCodeSignClone" "$(cat "$FAKE_ARGS")"
check_eq "in the one switch Chrome reads, never a second that would replace the first" "1" "$(grep -o -e '--disable-features=' "$FAKE_ARGS" | wc -l | tr -d ' ')"
check "and the caller's other arguments are kept in their order" "--headless --dump-dom file:///x.html" "$(cat "$FAKE_ARGS")"

clone_state(){ # clone_state <file naming a clone> -> there, gone, or never made
  local c; c="$(cat "$1" 2>/dev/null)"
  [ -n "$c" ] || { echo "never made"; return; }
  [ -e "$c" ] && echo there || echo gone
}
# Removal is only ever armed inside this user's own per user temp folder (the parent of getconf
# DARWIN_USER_TEMP_DIR, by real path), so this suite's folder must sit there for it to be tested.
user_root="$(t="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)" && [ -n "$t" ] && cd "${t%/}/.." 2>/dev/null && pwd -P)"
clones_real="$(cd "$CLONES" && pwd -P)"
if ! command -v lsof >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED no lsof here, so removing a killed Chrome's own copy was not tested"
elif [ -z "$user_root" ] || [ "${clones_real#"$user_root"/}" = "$clones_real" ]; then
  echo "SUITE-PART-UNMEASURED this suite's temp folder $clones_real is not inside a per user temp folder (${user_root:-none found}), so removing a killed Chrome's own copy was not tested"
else
  mkdir "$CLONES/code_sign_clone.before"
  : > "$CLONES/code_sign_clone.before/Google Chrome"
  dom="$(FAKE_CLONE_MADE="$TMP/clone-made" FAKE_FOREIGN_MADE="$TMP/foreign-made" HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/clone.err")"; rc=$?
  check_eq "a Chrome that copied itself still hands back its page" "0 <p>made</p>" "$rc $(printf '%s' "$dom" | grep -o '<p>made</p>')"
  check_eq "and its own copy is removed once it is killed" "gone" "$(clone_state "$TMP/clone-made")"
  check_eq "a copy another Chrome made during the run is left alone" "there" "$(clone_state "$TMP/foreign-made")"
  check_eq "and so is one that was there before the run, with what is in it" "1" "$([ -e "$CLONES/code_sign_clone.before/Google Chrome" ] && echo 1 || echo 0)"
  check_eq "and nothing else in the folder was touched" "2" "$(ls -1 "$CLONES" | wc -l | tr -d ' ')"

  # Past the deadline it is killed the same way, and its copy goes the same way.
  dom="$(FAKE_PAGE=no FAKE_CLONE_MADE="$TMP/late-clone-made" HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=2 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>/dev/null)"; rc=$?
  check_eq "a Chrome killed at the deadline fails with 124" "124" "$rc"
  check_eq "and its own copy is removed too" "gone" "$(clone_state "$TMP/late-clone-made")"

  # A copy something outside this run still has open is in use, so it stays though this run's
  # Chrome made it.
  holder(){ # holder <file naming the clone> <ready file>: opens that clone and keeps it open
    hang_wait "[ -s '$1' ]" 0.05 || exit 1
    exec 7< "$(cat "$1")/Google Chrome"
    : > "$2"
    exec sleep 60
  }
  holder "$TMP/shared-made" "$TMP/held" &
  hpid=$!
  dom="$(FAKE_CLONE_MADE="$TMP/shared-made" FAKE_WAIT_HELD="$TMP/held" HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/shared.err")"; rc=$?
  check_eq "the copy was open outside the run while Chrome ran" "1" "$([ -e "$TMP/held" ] && echo 1 || echo 0)"
  check_eq "a copy still open elsewhere is left alone" "there" "$(clone_state "$TMP/shared-made")"
  check "and that is said" "still in use" "$(cat "$TMP/shared.err")"
  kill "$hpid" 2>/dev/null; wait "$hpid" 2>/dev/null

  # Without lsof nothing can be shown to be this run's own, so nothing is removed, and it says so.
  dom="$(HEADLESS_DOM_LSOF=no-such-lsof FAKE_CLONE_MADE="$TMP/blind-made" HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/blind.err")"; rc=$?
  check_eq "with no lsof a copy is left in place" "there" "$(clone_state "$TMP/blind-made")"
  check "and that is said, naming what is missing" "no-such-lsof" "$(cat "$TMP/blind.err")"
fi

# Nothing is ever removed outside this user's own per user temp folder (L5, L211): not from a
# folder elsewhere, and not when that per user folder cannot be found at all, where a failed
# lookup must not leave a path built on nothing (it once made /X/... at the disk root).
outside="$(mktemp -d /tmp/headless-dom-988-outside.XXXXXX)"
dom="$(HEADLESS_DOM_CLONE_DIR="$outside" FAKE_CLONE_MADE="$TMP/outside-made" HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/outside.err")"; rc=$?
check_eq "a copy in a folder outside the per user temp folder is left in place" "there" "$(clone_state "$TMP/outside-made")"
check "and that is said" "not inside this user's own temp folder" "$(cat "$TMP/outside.err")"
rm -rf "$outside"
mkdir -p "$TMP/fakebin"
printf '#!/bin/bash\necho /nonexistent-988/T/\n' > "$TMP/fakebin/getconf"
chmod +x "$TMP/fakebin/getconf"
dom="$(PATH="$TMP/fakebin:$PATH" FAKE_CLONE_MADE="$TMP/rootless-made" HEADLESS_DOM_CHROME="$FAKE_CHROME" HEADLESS_DOM_DEADLINE=30 bash "$HEADLESS_DOM" --headless --dump-dom file:///x.html 2>"$TMP/rootless.err")"; rc=$?
check_eq "with no per user temp folder to be found the page still comes back" "0 <p>made</p>" "$rc $(printf '%s' "$dom" | grep -o '<p>made</p>')"
check_eq "and a copy is left in place" "there" "$(clone_state "$TMP/rootless-made")"
check "and that is said" "none found" "$(cat "$TMP/rootless.err")"
unset HEADLESS_DOM_CLONE_DIR

# The separate build every hidden Chrome runs, from the one lookup (claude-config#2191), never the
# Google Chrome Dan uses: its hidden copies, started back to back here, took his click on Chrome in
# the Dock. With none, every section below that needs it says so as unmeasured, with why.
REAL_CHROME="$(python3 "$DIR/score/headless_chrome.py" 2> "$TMP/lookup.err")" || REAL_CHROME=""
[ -n "$REAL_CHROME" ] || echo "SUITE-PART-UNMEASURED no hidden Chrome here: $(head -c 300 "$TMP/lookup.err")"
CHROME="$REAL_CHROME"
# Every real Chrome run below is this, so each one names headless-dom.sh where it runs and
# check-chrome-launches.py can tell it from a Chrome started around it (claude-config#1537).
#
# Its deadline is the suite's hang ceiling (lib/hang-wait.sh), never headless-dom.sh's fixed 60 s
# (not measured: the default headless-dom.sh sets): these checks ask what a page draws, not how fast Chrome starts on a loaded Mac (L290, #2260). And
# each run's account (how it ended, what it handed back, its last words) is kept for check, check_eq
# and check_not to print when they fail, so a missed page names its cause (L177).
headless_dom(){
  local rc
  : > "$TMP/chrome-last.chrome-err"
  HEADLESS_DOM_DEADLINE="$HANG_S" HEADLESS_DOM_CHROME_ERR="$TMP/chrome-last.chrome-err" HEADLESS_DOM_CHROME="$REAL_CHROME" \
    bash "$HEADLESS_DOM" "$@" > "$TMP/chrome-last.out" 2> "$TMP/chrome-last.err"
  rc=$?
  printf 'exit %s, %s bytes back, starting %s; headless-dom.sh said: %s; Chrome last said: %s' "$rc" \
    "$(wc -c < "$TMP/chrome-last.out" | tr -d ' ')" "$(head -c 120 "$TMP/chrome-last.out" | tr '\n' ' ' | sed 's/ *$//')" \
    "$(tail -n 3 "$TMP/chrome-last.err" | tr '\n' ' ' | sed 's/ *$//')" \
    "$(tail -n 3 "$TMP/chrome-last.chrome-err" | tr '\n' ' ' | sed 's/ *$//')" > "$TMP/chrome-last.said"
  cat "$TMP/chrome-last.out"
  cat "$TMP/chrome-last.err" >&2
  return "$rc"
}

# claude-config#2260: in full runs on 2026-11-04 and 2026-11-05, at a load of 23 to 83 on 12 cores,
# this suite twice lost one page
# check of its 320, a different one each time, as NO-STAGE and then NO-PROBE, and passed on rerun.
# NO-STAGE came from a page whose stage is in its static HTML, so Chrome handed back no page at all,
# and the run said nothing more, because every real Chrome run's last words go to /dev/null. Proved
# here on stand in Chromes, so neither depends on the machine.
# First: a page check that misses says what the last Chrome run handed back, and its last words (L177).
printf '#!/bin/bash\nprintf "<html><head></head><body></body></html>\\n"\necho "stand in: nothing was loaded" >&2\n' > "$TMP/blank-chrome"
chmod +x "$TMP/blank-chrome"
missed="$(REAL_CHROME="$TMP/blank-chrome" headless_dom --headless --dump-dom "file://$TMP/none.html" 2>/dev/null \
  | python3 -c 'import sys,re; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-PROBE")')"
said="$(pass=0; fail=0; check_eq "a stand in page check" "drawn:A" "$missed")"
check "a page check that misses says how the last Chrome run ended and what it handed back (#2260)" \
  "exit 0, 40 bytes back, starting <html><head></head><body></body></html>" "$said"
check "and that run's last words" "stand in: nothing was loaded" "$said"
said="$(pass=0; fail=0; check "a stand in page check" "drawn:A" "$missed")"
check "and so does a contains check that misses" "exit 0, 40 bytes back" "$said"
# Second: these checks ask what a page draws, never how fast Chrome starts, so a real Chrome run here
# is bounded by the suite's hang ceiling and not headless-dom.sh's fixed 60 s, which a loaded Mac may
# reach (L290). That deadline itself is tested above on stand in Chromes, at 2 s (both not measured:
# values the code sets).
printf '#!/bin/bash\nprintf "<html><body>deadline %%s</body></html>\\n" "${HEADLESS_DOM_DEADLINE:-none}"\n' > "$TMP/deadline-chrome"
chmod +x "$TMP/deadline-chrome"
check_eq "a real Chrome run in this suite is bounded by its hang ceiling, never a fixed deadline (#2260)" \
  "<html><body>deadline $HANG_S</body></html>" "$(REAL_CHROME="$TMP/deadline-chrome" headless_dom --headless 2>/dev/null)"
# The stand ins' accounts are not the real Chrome's, so no later failure is told of them.
rm -f "$TMP/chrome-last.said"

if [[ -x "$REAL_CHROME" ]]; then

  # And once on the real hidden Chrome: a run leaves the real per user clone folder as it found it
  # (#988). The separate build has no bundle and never writes to Google Chrome's clone folder
  # (#2191), so this can no longer fail on a fault in headless-dom.sh's removal of a copy, which the
  # stand in Chromes above hold by planting copies. It still fails if the hidden Chrome is Google
  # Chrome again by a route the lookup missed.
  # The folder is found here from TMPDIR, and in headless-dom.sh from getconf, so the two do not
  # share one lookup (L70). Other sessions' Chromes add copies to that folder at any moment, and
  # can only ever ADD them, so a run that shows nothing new proves this run made none, while a
  # run that leaves its copy shows one on every attempt: three attempts tell the two apart.
  real_tmp="${TMPDIR:-$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)}"
  real_clones="$(cd "${real_tmp%/}/.." 2>/dev/null && pwd -P)/X/com.google.Chrome.code_sign_clone"
  # A TMPDIR moved elsewhere names no such folder, so getconf is tried next.
  if [ ! -d "$real_clones" ]; then
    real_tmp="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)"
    real_clones="$(cd "${real_tmp%/}/.." 2>/dev/null && pwd -P)/X/com.google.Chrome.code_sign_clone"
  fi
  real_clones="${SWITCHER_TEST_CLONE_DIR:-$real_clones}"
  # With no such folder there is nothing to look in, and an empty look would pass whether or not
  # the folder was found in the right place, so that is said instead of passed.
  if [ ! -d "$real_clones" ]; then
    echo "SUITE-PART-UNMEASURED no clone folder at $real_clones, so whether a real Chrome run leaves its copy behind was not measured"
  else
    printf '<!doctype html><html><body><p>own copy</p></body></html>\n' > "$TMP/clone-probe.html"
    left="not run"; page=""
    for attempt in 1 2 3; do
      ls -1 "$real_clones" 2>/dev/null | LC_ALL=C sort > "$TMP/real-clones.before"
      page="$(headless_dom --headless --disable-gpu --no-sandbox --dump-dom "file://$TMP/clone-probe.html" 2>/dev/null)"
      ls -1 "$real_clones" 2>/dev/null | LC_ALL=C sort > "$TMP/real-clones.after"
      left="$(LC_ALL=C comm -13 "$TMP/real-clones.before" "$TMP/real-clones.after" | tr '\n' ' ')"
      [ -z "$left" ] && break
    done
    check "a real Chrome run hands back its page" "<p>own copy</p>" "$page"
    check_eq "and puts nothing new in Google Chrome's clone folder $real_clones, so it was not Google Chrome" "" "${left% }"
  fi
fi

probe() { # probe <page> -> the readout heading at the start and after each key
  python3 - "$1" <<'PROBEPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
function heading() { return document.querySelector(".dr-readout h2").textContent; }
var log = [heading()];
["ArrowRight", "1", "2", "ArrowLeft"].forEach(function (k) {
  document.dispatchEvent(new KeyboardEvent("keydown", {key: k, bubbles: true}));
  log.push(heading());
});
var out = document.createElement("pre"); out.id = "PROBE"; out.textContent = log.join(",");
document.body.append(out);
</script>
"""
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page + harness)
PROBEPY
  headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
    --dump-dom "file://$1.probe.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-PROBE")'
}

if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so the keyboard wiring was not tested. Install one with score/install-playwright.sh, or set DESIGN_ROUNDS_CHROME."
else
  keys="$(probe "$TMP/out.html")"
  check_eq "arrows and jump keys move between the options" "Espresso,Ink,Espresso,Ink,Espresso" "$keys"

  # The mutant: the same page with its key handler removed, which is exactly what a hand
  # written switcher did on 2026-09-07 while still drawing the badges on every tab.
  python3 - "$TMP/out.html" "$TMP/mutant.html" <<'MUTPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
start = page.index('document.addEventListener("keydown"')
end = page.index("show(0);", start)
open(sys.argv[2], "w", encoding="utf-8").write(page[:start] + page[end:])
MUTPY
  mutant="$(probe "$TMP/mutant.html")"
  check_eq "a page whose keys are not wired is caught" "Espresso,Espresso,Espresso,Espresso,Espresso" "$mutant"
fi


# --- 11b. switching keeps the scroll position, and tells the builder which option is shown ---
# claude-config#1206, from Dan's Bidspoke partners rounds on 2026-10-14: "the page jumps to the top
# after I scroll down if I go to another option. makes it really hard to compare." The stage swaps
# built elements in and out, and a browser resets the scroll of an element taken out of the
# document. Measured there: scrolled to 600, switched, read back 0.
SCR="$TMP/scroll"; mkdir -p "$SCR"
cat > "$SCR/builder.js" <<'BUILDER'
var SHOWN_LOG = [];
function buildScreen(variant) {
  var outer = document.createElement("div");
  outer.className = "screen";
  var list = document.createElement("div");
  list.className = "scroller";
  list.style.cssText = "height:100px;overflow:auto";
  var tall = document.createElement("div");
  tall.style.cssText = "height:2000px";
  tall.textContent = variant.name;
  list.appendChild(tall);
  outer.appendChild(list);
  return outer;
}
// On the stage, not necessarily its child: since #1499 each screen sits in a holder the page fits.
function screenShown(variant, element) {
  var on = element && element.closest && element.closest("#dr-stage");
  SHOWN_LOG.push(variant.name + ":" + (on && !element.closest("[hidden]") ? on.id : ""));
}
BUILDER
printf '.screen { color: #111; }\n' > "$SCR/screen.css"
spec "$SCR/spec.json" "$TWO"
run "$SCR/spec.json" "$SCR/out.html" >/dev/null
scroll_probe() { # scroll_probe <page> -> the shown list's scroll after switching, then the hook's log
  python3 - "$1" <<'SCROLLPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
function shownList() { return document.querySelector("#dr-stage .scroller"); }
shownList().scrollTop = 600;
document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
var afterOne = shownList().scrollTop;
shownList().scrollTop = 250;
document.dispatchEvent(new KeyboardEvent("keydown", {key: "1", bubbles: true}));
var afterTwo = shownList().scrollTop;
var out = document.createElement("pre"); out.id = "PROBE";
out.textContent = afterOne + "," + afterTwo + "|" + (typeof SHOWN_LOG === "undefined" ? "NO-LOG" : SHOWN_LOG.join(","));
document.body.append(out);
</script>
"""
open(sys.argv[1] + ".scroll.html", "w", encoding="utf-8").write(page + harness)
SCROLLPY
  headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
    --dump-dom "file://$1.scroll.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-PROBE")'
}
if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so keeping the scroll position across a switch was not tested. Install one with score/install-playwright.sh, or set DESIGN_ROUNDS_CHROME."
else
  got="$(scroll_probe "$SCR/out.html")"
  check_eq "a switch keeps how far a scrolling region inside the screen was scrolled, both ways" "600,250" "${got%%|*}"
  # The hook is called after every swap, the first one included, with the option and the element on
  # the stage, so a builder can redraw the screen that is showing rather than the last one built.
  check_eq "the builder is told which option is on the stage after every switch" \
    "Espresso:dr-stage,Ink:dr-stage,Espresso:dr-stage" "${got#*|}"
fi

# Lessons review of #1206: regions are matched by where they sit in the screen, not by their order
# among the ones that overflow, since an option whose first list is short has one fewer overflowing
# region and every later one would shift onto the wrong partner.
SC2="$TMP/scroll-two"; mkdir -p "$SC2"
cat > "$SC2/builder.js" <<'BUILDER'
function region(cls, px) {
  var r = document.createElement("div");
  r.className = cls;
  r.style.cssText = "height:100px;overflow:auto";
  var inner = document.createElement("div");
  inner.style.cssText = "height:" + px + "px";
  // Text inside, since headless Chrome scrolls no region whose only content is an empty block.
  inner.textContent = cls;
  r.appendChild(inner);
  return r;
}
function buildScreen(variant) {
  var outer = document.createElement("div");
  outer.className = "screen";
  outer.appendChild(region("first", variant.key === "1" ? 2000 : 50));
  outer.appendChild(region("second", 2000));
  return outer;
}
BUILDER
printf '.screen { color: #111; }\n' > "$SC2/screen.css"
spec "$SC2/spec.json" "$TWO"
run "$SC2/spec.json" "$SC2/out.html" >/dev/null
if [[ -x "$CHROME" ]]; then
  python3 - "$SC2/out.html" <<'TWOPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
function q(c) { return document.querySelector("#dr-stage ." + c); }
q("first").scrollTop = 400;
q("second").scrollTop = 300;
document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
var out = document.createElement("pre"); out.id = "PROBE"; out.textContent = String(q("second").scrollTop);
document.body.append(out);
</script>
"""
open(sys.argv[1] + ".two.html", "w", encoding="utf-8").write(page + harness)
TWOPY
  got2="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 --dump-dom "file://$SC2/out.html.two.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-PROBE")')"
  check_eq "a region keeps its own scroll when an earlier region of the other option does not overflow" "300" "$got2"
fi

# Lessons review of #1206: a screenShown that throws leaves the screen on the stage looking finished
# while the redraw it asked for never happened, so it is said on the page, as a throwing builder is.
SC3="$TMP/scroll-throw"; mkdir -p "$SC3"
cat > "$SC3/builder.js" <<'BUILDER'
function buildScreen(variant) { var d = document.createElement("div"); d.className = "screen"; d.textContent = variant.name; return d; }
function screenShown(variant) { throw new Error("no partner list for " + variant.name); }
BUILDER
printf '.screen { color: #111; }\n' > "$SC3/screen.css"
spec "$SC3/spec.json" "$TWO"
run "$SC3/spec.json" "$SC3/out.html" >/dev/null
if [[ -x "$CHROME" ]]; then
  strip3="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 --dump-dom "file://$SC3/out.html" 2>/dev/null \
    | python3 -c 'import sys,re
m = re.search(r"<p class=\"dr-sameness\">(.*?)</p>", sys.stdin.read(), re.S)
print(re.sub(r"\s+", " ", m.group(1)).strip() if m else "NO-STRIP")')"
  check "a screenShown that throws is said on the page" "screenShown threw" "$strip3"
  check "and the strip quotes what it said" "no partner list for Espresso" "$strip3"
fi

# --- 12. the committed example is what the tool produces today ---
#
# example/switcher.html is generated and committed beside its own source, so it goes
# stale silently the first time the generator changes. This regenerates it into a temp
# file and compares, so a drifted example is a failure rather than a surprise later.

python3 "$SCRIPT" "$DIR/example/spec.json" "$TMP/example-now.html" >/dev/null 2>&1
check_eq "the committed example matches what the tool produces now" \
  "$(shasum "$DIR/example/switcher.html" | cut -d' ' -f1)" \
  "$(shasum "$TMP/example-now.html" | cut -d' ' -f1)"

# --- 13. the page fills the window, and a tall screen is never clipped ---
#
# Dan opened the first page this tool produced and said "there's weird dead grey space
# at the bottom". Measured at 1440x900 it was 261px of empty background under the last
# element, because the shell sat at its natural height at the top of the window. The
# stage now takes the space that is left, which raises the opposite risk: a screen
# taller than the window, centred with align-items, has its top cut off and unreachable.
# Both are measured here in a real browser, at a viewport this test sets itself.

geometry() { # geometry <page> <viewport-height> -> one line per measurement
  python3 - "$1" <<'GEOMPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
function box(sel) {
  var e = document.querySelector(sel);
  if (!e) return sel + " missing";
  var r = e.getBoundingClientRect();
  return sel + " top=" + Math.round(r.top) + " bottom=" + Math.round(r.bottom) +
         " centre=" + Math.round(r.x + r.width / 2);
}
var last = document.querySelector(".dr-hint").getBoundingClientRect().bottom;
var screenTop = document.querySelector(".dr-stage > *").getBoundingClientRect().top;
var lines = [
  "viewport-centre " + window.innerWidth / 2,
  "dead-space-below " + Math.round(window.innerHeight - last),
  "screen-top " + Math.round(screenTop),
  box(".dr-stage")
];
var out = document.createElement("pre"); out.id = "G"; out.textContent = lines.join("\\n");
document.body.append(out);
</script>
"""
open(sys.argv[1] + ".geom.html", "w", encoding="utf-8").write(page + harness)
GEOMPY
  headless_dom --headless --disable-gpu --no-sandbox --window-size=1440,"$2" \
    --virtual-time-budget=2000 --dump-dom "file://$1.geom.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"G\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-GEOM")'
}

if [[ -x "$CHROME" ]]; then
  g="$(geometry "$TMP/out.html" 900)"
  dead="$(echo "$g" | awk '/dead-space-below/ {print $2}')"
  check_eq "the page leaves no dead space under a short screen" "1" \
    "$([ -n "$dead" ] && [ "$dead" -le 48 ] && echo 1 || echo "0 (measured ${dead:-none}px)")"
  check "the stage is centred on the window" "centre 720" \
    "$(echo "$g" | awk '/viewport-centre/ {print "centre", $2}')"
  check_eq "the stage sits on the window centre line" "720" \
    "$(echo "$g" | awk '/^.dr-stage/ {for(i=1;i<=NF;i++) if ($i ~ /^centre=/) {sub("centre=","",$i); print $i}}')"

  # A screen taller than the window must not have its top cut off, which is what
  # centring an overflowing flex item does.
  python3 - "$TMP/tallspec.json" <<'TALLPY'
import json, sys
spec = json.load(open(sys.argv[1].replace("tallspec.json", "spec.json")))
open(sys.argv[1], "w").write(json.dumps(spec))
TALLPY
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.className = "screen"; d.style.height = "2000px"; d.style.width = "400px"; d.style.background = "#DDD"; return d; }\n' > "$TMP/tall-builder.js"
  python3 - "$TMP/tallspec.json" "$TMP/tall.json" <<'TALLSPEC'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "tall-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
TALLSPEC
  python3 "$SCRIPT" "$TMP/tall.json" "$TMP/tall.html" >/dev/null 2>&1
  gt="$(geometry "$TMP/tall.html" 900)"
  top="$(echo "$gt" | awk '/screen-top/ {print $2}')"
  stagetop="$(echo "$gt" | awk '/^.dr-stage/ {for(i=1;i<=NF;i++) if ($i ~ /^top=/) {sub("top=","",$i); print $i}}')"
  check_eq "a screen taller than the window keeps its top reachable" "1" \
    "$([ -n "$top" ] && [ -n "$stagetop" ] && [ "$top" -ge "$stagetop" ] && echo 1 || echo "0 (screen top ${top:-none} is above stage top ${stagetop:-none})")"
fi


# --- 14. the picker's options are emitted from the spec, not retyped ---
#
# The round closes with an AskUserQuestion picker carrying one option per tab, each
# labelled as the tab is and described by what that option is testing. Those are the
# same two facts the switcher already draws, so retyping them by hand is a second
# derivation that drifts: the picker ends up naming an option differently from the tab
# on screen, or giving a different reason for it, and the person comparing has to
# reconcile the two. The tool writes them beside the page instead.

spec "$TMP/spec.json" "$TWO"
out="$(run "$TMP/spec.json" "$TMP/out.html")"; rc=$?
check_eq "a good spec still exits 0" "0" "$rc"
check_eq "the picker options are written beside the page" "1" \
  "$([ -e "$TMP/out.picker.json" ] && echo 1 || echo 0)"
check "the run says where the picker options went" "out.picker.json" "$out"

picker="$(cat "$TMP/out.picker.json" 2>/dev/null)"
check_eq "there is one option per switcher tab and no extra escape option" "2" \
  "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["options"]))' "$TMP/out.picker.json" 2>/dev/null)"
check_eq "the first option is labelled as its tab is" "Espresso" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["options"][0]["label"])' "$TMP/out.picker.json" 2>/dev/null)"
check_eq "the options are in the switcher's own order" "Ink" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["options"][1]["label"])' "$TMP/out.picker.json" 2>/dev/null)"
check "an option is described by what it is testing" "asks whether the panel or the colour" "$picker"
check "an option's measured number rides with its description" "Worst contrast 5.65." "$picker"
check "the picker asks the round's own question" "Which colour carries the rail" "$picker"
check_not "no none of these option is offered" "one of these" "$picker"

# The refusals must not leave a picker list behind either: a stale options file beside a
# page that was never written is a list of options nobody can look at.
rm -f "$TMP/nowhy.html" "$TMP/nowhy.picker.json"
spec "$TMP/nowhy.json" "$NO_WHY"
run "$TMP/nowhy.json" "$TMP/nowhy.html" >/dev/null 2>&1
check_eq "a refused round writes no picker options" "0" \
  "$([ -e "$TMP/nowhy.picker.json" ] && echo 1 || echo 0)"

# The committed example carries its picker list too, guarded the same way the page is.
python3 "$SCRIPT" "$DIR/example/spec.json" "$TMP/example-now.html" >/dev/null 2>&1
# Both sides are asserted PRESENT first: shasum of a missing file is empty, so a bare
# hash comparison passes when neither exists and measures nothing at all.
check_eq "the example ships a committed picker list" "1" \
  "$([ -s "$DIR/example/switcher.picker.json" ] && echo 1 || echo 0)"
check_eq "regenerating the example produces a picker list" "1" \
  "$([ -s "$TMP/example-now.picker.json" ] && echo 1 || echo 0)"
check_eq "the committed example's picker options match what the tool produces now" \
  "$(shasum "$DIR/example/switcher.picker.json" 2>/dev/null | cut -d' ' -f1)x" \
  "$(shasum "$TMP/example-now.picker.json" 2>/dev/null | cut -d' ' -f1)x"

# --- the chrome must not collide with the project's own class names ---
#
# Dated regression, 2026-09-08, PaperBoi round 63. The chrome styled a class it
# called `frame` with `max-width: 1180px`. A project builder that also called its
# element `frame` inherited that ceiling, so three options declaring 1100, 1440 and
# 1720 all rendered at 1180: identical pictures under three different labels, with
# the readout confidently naming three widths. Nothing refused, because the page was
# structurally fine. It was caught by a person noticing the pictures matched.
#
# The fix is a namespace the project cannot reach by accident, so this asserts the
# namespace itself rather than the one name that happened to collide.

chrome_classes() { # chrome_classes <page> -> one class selector per line, chrome block only
  python3 - "$1" <<'CHROMEPY'
import re, sys
page = open(sys.argv[1], encoding="utf-8").read()
blocks = re.findall(r"<style>(.*?)</style>", page, re.S)
if len(blocks) < 1:
    print("NO-STYLE-BLOCK")
    raise SystemExit
# The FIRST block is the tool's own chrome; the second is the project's stylesheet.
for name in sorted(set(re.findall(r"\.([A-Za-z][\w-]*)", blocks[0]))):
    print(name)
CHROMEPY
}

# Its own spec and its own output file: a test that reads a path an earlier test
# wrote is judging that test's output, not its own.
spec "$TMP/ns.json" '[{"key":"1","name":"A","why":"first"},{"key":"2","name":"B","why":"second"}]'
python3 "$SCRIPT" "$TMP/ns.json" "$TMP/ns.html" || fail=$((fail + 1))
bare="$(chrome_classes "$TMP/ns.html" | grep -v '^dr-' | tr '\n' ' ')"
check_eq "every class the chrome styles is namespaced, so a project cannot collide with one" "" "${bare% }"

# The project's own stylesheet is left alone: namespacing the chrome must not rewrite
# the project's classes, or every existing round's builder stops being styled.
check "the project's own class is untouched in its own block" ".screen { color: #111; }" \
  "$(cat "$TMP/ns.html")"

if [[ -x "$CHROME" ]]; then
  # End to end, the exact failure: a builder whose element is called `frame` and asks
  # for 1400px must be 1400px on the page, not clamped to the chrome's ceiling.
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.className = "frame"; d.style.width = "1400px"; d.style.height = "200px"; return d; }\n' > "$TMP/collide-builder.js"
  python3 - "$TMP/ns.json" "$TMP/collide.json" <<'COLLIDE'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "collide-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
COLLIDE
  python3 "$SCRIPT" "$TMP/collide.json" "$TMP/collide.html" || fail=$((fail + 1))
  width="$(python3 - "$TMP/collide.html" <<'WIDTHPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
var e = document.querySelector(".dr-stage > *");
var out = document.createElement("pre"); out.id = "W";
out.textContent = e ? String(Math.round(e.getBoundingClientRect().width)) : "missing";
document.body.append(out);
</script>
"""
open(sys.argv[1] + ".w.html", "w", encoding="utf-8").write(page + harness)
WIDTHPY
  headless_dom --headless --disable-gpu --no-sandbox --window-size=1900,900 \
    --virtual-time-budget=2000 --dump-dom "file://$TMP/collide.html.w.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"W\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1).strip() if m else "NO-WIDTH")')"
  check_eq "a project element named like the chrome keeps its own width" "1400" "$width"
fi


# --- the chrome's JAVASCRIPT must not collide with the project's own either ---
#
# claude-config#355, 2026-09-10. The chrome kept its state in top level globals: tabs,
# stage, readout, current, show and el. The builder is a second top level script in the
# same page, so a project that declares any of those names wins or loses by script order,
# silently. Ovation's clients.html declares var stage and var tabs, and both design files
# declare function el.
#
# The symptom is the same one the CSS collision above produced: EVERY OPTION DRAWS THE
# IDENTICAL SCREEN, which is exactly what a round whose options do not differ looks like,
# so the tool reports nothing and the round reads as a real finding about the design.
#
# Same remedy as the CSS: a namespace the project cannot reach by accident. For script
# that means a scope, so the assertion is on the SCOPE rather than on the six names that
# happened to collide.

chrome_globals() { # chrome_globals <page> -> one top level declaration per line, chrome block only
  python3 - "$1" <<'GLOBPY'
import re, sys
page = open(sys.argv[1], encoding="utf-8").read()
blocks = re.findall(r"<script>(.*?)</script>", page, re.S)
if len(blocks) < 2:
    print("NO-CHROME-SCRIPT")
    raise SystemExit
# The FIRST script block is the project's builder; the SECOND is the tool's own chrome.
for line in blocks[1].split("\n"):
    m = re.match(r"^(?:var|let|const|function)\s+([A-Za-z_$][\w$]*)", line)
    if m:
        print(m.group(1))
GLOBPY
}

spec "$TMP/js.json" '[{"key":"1","name":"A","why":"first"},{"key":"2","name":"B","why":"second"}]'
python3 "$SCRIPT" "$TMP/js.json" "$TMP/js.html" || fail=$((fail + 1))
leaked="$(chrome_globals "$TMP/js.html" | tr '\n' ' ')"
check_eq "the chrome's script declares nothing at the page's top level" "" "${leaked% }"
# And the block is really there, so the check above is not passing because the extractor
# found no script at all and printed nothing (L98).
check "the chrome's script block was found to look at" "VARIANTS" "$(cat "$TMP/js.html")"

# The page says so when two options draw the same thing, rather than looking finished. The
# tool cannot know this at build time, because the drawing happens in the browser, so the
# refusal lives where the information is.
check "the page checks its options actually differ" "draw the same" "$(cat "$TMP/js.html")"

if [[ -x "$CHROME" ]]; then
  render() { # render <page> -> the stage's markup after load
    headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
      --dump-dom "file://$1" 2>/dev/null \
      | python3 -c 'import sys,re; m=re.search(r"<div class=\"dr-stage\"[^>]*>(.*?)</div>\s*<p class=\"dr-hint\"", sys.stdin.read(), re.S); print((m.group(1).strip() if m else "NO-STAGE")[:200])'
  }

  # The exact failure: a builder holding the same names AND reassigning them while it
  # draws, which is what makes the page's own tabs and stage stop being the page's.
  cat > "$TMP/collide-js-builder.js" <<'JSB'
var tabs = null;
var stage = null;
function el(tag) { return document.createElement(tag); }
function buildScreen(variant) {
  tabs = { children: [] };
  stage = document.createElement("div");
  var d = el("div");
  d.className = "screen";
  d.textContent = "drawn:" + variant.name;
  return d;
}
JSB
  python3 - "$TMP/js.json" "$TMP/collide-js.json" <<'CJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "collide-js-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
CJ
  python3 "$SCRIPT" "$TMP/collide-js.json" "$TMP/collide-js.html" || fail=$((fail + 1))
  first="$(render "$TMP/collide-js.html")"
  check "a builder holding the chrome's own names still draws its option" "drawn:A" "$first"

  # And the option really CHANGES, which is the half the symptom hides: a page stuck on
  # option one looks exactly like a page whose options are identical.
  # show() is deliberately NOT reachable from outside the scope any more, so the page is
  # driven by the key the badge advertises instead, which is what a person actually presses.
  python3 - "$TMP/collide-js.html" "$TMP/collide-js-key.html" <<'KEYED'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
</script>
"""
open(sys.argv[2], "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
KEYED
  second="$(render "$TMP/collide-js-key.html")"
  check "pressing the second option's key draws the second option" "drawn:B" "$second"

  # A builder that ignores its argument draws one picture under every label. The tool
  # cannot see that at build time, so the page has to say it (L98, L11).
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = "always the same"; return d; }\n' \
    > "$TMP/same-builder.js"
  python3 - "$TMP/js.json" "$TMP/same.json" <<'SAME'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "same-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
SAME
  python3 "$SCRIPT" "$TMP/same.json" "$TMP/same.html" || fail=$((fail + 1))
  same_dom="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
    --dump-dom "file://$TMP/same.html" 2>/dev/null)"
  # Matched on the RENDERED attribute, not the bare class name: the script that can build
  # the strip names it too, and a check the source satisfies would pass on every page.
  check "a page whose options draw the same thing says so" 'class="dr-sameness"' "$same_dom"
  check "and it names which options matched" "A and B" "$same_dom"

  # The control: options that genuinely differ must NOT carry the warning, or the notice
  # is on every page and means nothing (L36, L159).
  differ_dom="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
    --dump-dom "file://$TMP/collide-js.html" 2>/dev/null)"
  check_not "a page whose options differ carries no warning" 'class="dr-sameness"' "$differ_dom"
else
  echo "SUITE-PART-UNMEASURED no headless Chrome, so the script collision was checked in the source only"
fi


# --- and the last two surfaces the chrome shares with the project (claude-config#356) ---
#
# Third instance of one pattern. The style names were namespaced after PaperBoi round 63,
# the script moved into its own scope after claude-config#355, and the same two words were
# still sitting on the elements as bare ids, with a keydown listener on the whole document
# beside them. Each namespace left open fails the identical silent way, and the remedy
# keeps being scoped to whichever one the last incident named (L452).
#
# So this asserts the NAMESPACE, derived from the chrome's own markup, rather than the
# three ids that happen to be there today.

chrome_ids() { # chrome_ids <page> -> one id per line, from the chrome's own markup only
  python3 - "$1" <<'IDPY'
import re, sys
page = open(sys.argv[1], encoding="utf-8").read()
body = page.split("<body>", 1)[-1].split("<script>", 1)[0]
found = re.findall(r'\bid="([^"]+)"', body)
if not found:
    print("NO-IDS-FOUND")
for name in sorted(set(found)):
    print(name)
IDPY
}

bare_ids="$(chrome_ids "$TMP/js.html" | grep -v '^dr-' | tr '\n' ' ')"
check_eq "every id the chrome puts on the page is namespaced" "" "${bare_ids% }"
# The extractor really found the markup, so the check above is not passing on an empty read.
check_not "the id extractor read the chrome's markup" "NO-IDS-FOUND" "$(chrome_ids "$TMP/js.html")"

# The keydown listener is the other shared surface, and it cannot simply move: the page has
# nothing focusable, so scoping it to the frame would stop the arrow keys working at all.
# It YIELDS instead. A project that claims a key gets it, because the project's screen is
# the thing being judged, and a key typed into the design is the design's, not a shortcut.
check "the chrome stands down on a key the project claimed" "defaultPrevented" "$(cat "$TMP/js.html")"
check "the chrome stands down inside a field" "isContentEditable" "$(cat "$TMP/js.html")"

if [[ -x "$CHROME" ]]; then
  # A builder that binds its own arrow and digit keys. Both listeners are on the document
  # and the builder's is registered first, so it runs first: if it claims the key, the tab
  # strip must not also move.
  cat > "$TMP/keys-builder.js" <<'KB'
document.addEventListener("keydown", function (event) {
  if (event.key === "2") { event.preventDefault(); }
});
function buildScreen(variant) {
  var d = document.createElement("div");
  d.textContent = "drawn:" + variant.name;
  return d;
}
KB
  python3 - "$TMP/js.json" "$TMP/keys.json" <<'KJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "keys-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
KJ
  python3 "$SCRIPT" "$TMP/keys.json" "$TMP/keys.html" || fail=$((fail + 1))

  press() { # press <page> <key> <out> -> renders after that key is pressed
    python3 - "$1" "$2" "$3" <<'PRESS'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = '<script>document.dispatchEvent(new KeyboardEvent("keydown", {key: "%s", bubbles: true, cancelable: true}));</script>' % sys.argv[2]
open(sys.argv[3], "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
PRESS
    render "$3"
  }

  check "a key the project claimed does not also move the tabs" "drawn:A" \
    "$(press "$TMP/keys.html" 2 "$TMP/keys-2.html")"
  # The control: a key the project did NOT claim still works, or the yield has simply
  # turned the shortcuts off (L159). Its own builder, because the shared fixture writes the
  # option into a class and leaves the element empty, so a check for the name would be
  # looking for text that is never drawn whatever the keys do.
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = "drawn:" + variant.name; return d; }\n' \
    > "$TMP/plain-builder.js"
  python3 - "$TMP/js.json" "$TMP/plain.json" <<'PJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "plain-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
PJ
  python3 "$SCRIPT" "$TMP/plain.json" "$TMP/plain.html" || fail=$((fail + 1))
  check "the option drawn before any key is the first one" "drawn:A" "$(render "$TMP/plain.html")"
  check "a key the project left alone still works" "drawn:B" \
    "$(press "$TMP/plain.html" 2 "$TMP/plain-2.html")"
  check "the arrow keys still step through the options" "drawn:B" \
    "$(press "$TMP/plain.html" ArrowRight "$TMP/plain-right.html")"

  # A design carrying a text field: typing its own key into it must not jump tabs.
  cat > "$TMP/field-builder.js" <<'FB'
function buildScreen(variant) {
  var d = document.createElement("div");
  d.textContent = "drawn:" + variant.name;
  var input = document.createElement("input");
  input.id = "typed";
  d.appendChild(input);
  return d;
}
FB
  python3 - "$TMP/js.json" "$TMP/field.json" <<'FJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "field-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
FJ
  python3 "$SCRIPT" "$TMP/field.json" "$TMP/field.html" || fail=$((fail + 1))
  python3 - "$TMP/field.html" "$TMP/field-typed.html" <<'TYPED'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
var box = document.getElementById("typed");
box.focus();
box.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true, cancelable: true}));
</script>
"""
open(sys.argv[2], "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
TYPED
  check "a key typed into the design's own field does not jump tabs" "drawn:A" \
    "$(render "$TMP/field-typed.html")"
else
  echo "SUITE-PART-UNMEASURED no headless Chrome, so the key yielding was checked in the source only"
fi

# A builder that THROWS is the third answer the page can give about sameness, and it needs
# a case that produces it: an outcome a contract enumerates and no test reaches is a branch
# nobody has run (L151). It must not read as "the options are fine", and it must say what
# it could not do rather than what it found.
if [[ -x "$CHROME" ]]; then
  printf 'function buildScreen(variant) { throw new Error("no canvas here"); }\n' > "$TMP/throw-builder.js"
  python3 - "$TMP/js.json" "$TMP/throw.json" <<'TJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "throw-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
TJ
  python3 "$SCRIPT" "$TMP/throw.json" "$TMP/throw.html" || fail=$((fail + 1))
  # Read the STRIP's own text, not the whole document: the script that can build either
  # sentence carries both of them, so a check against the raw dump passes on every page.
  strip_text() { # strip_text <page> -> what the warning strip actually says, or NO-STRIP
    headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
      --dump-dom "file://$1" 2>/dev/null \
      | python3 -c 'import sys,re
m = re.search(r"<p class=\"dr-sameness\">(.*?)</p>", sys.stdin.read(), re.S)
print(re.sub(r"\s+", " ", m.group(1)).strip() if m else "NO-STRIP")'
  }
  throw_strip="$(strip_text "$TMP/throw.html")"
  check "a builder that throws is reported as unchecked" "could not be checked" "$throw_strip"
  check "and the strip quotes what the builder actually said" "no canvas here" "$throw_strip"
  # It must not make the CLASH CLAIM, which is a different thing from not using the clash
  # sentence's words: this strip says "whether these options draw the same picture could
  # not be checked", which contains those words while asserting the opposite. The claim is
  # NAMING a pair, so that is what is checked (L347).
  check_not "it does not also name a pair as matching" "A and B" "$throw_strip"
fi

# --- the names that refusal protects come FROM the template, not from a list beside it ---
#
# The refusal below shipped holding its own tuple of the three names, two hundred lines from
# the markup that defines them. Add a fourth element with an id and the refusal would not
# know, silently, which is the same fault as the two lists of merge tools and the namespaces
# that were each closed one incident at a time this session (L41, L452). Derived, so the
# fourth element is protected by the code that already exists.

ids_from() { # ids_from <page text> -> the names the tool derives from it
  python3 -B - "$DIR" "$1" <<'IDSPY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("ms", sys.argv[1] + "/make-switcher.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print(",".join(mod.chrome_ids(sys.argv[2])))
IDSPY
}

check_eq "the names are read out of the real template" "readout,stage,tabs" \
  "$(ids_from "$(python3 -B -c "
import importlib.util
spec = importlib.util.spec_from_file_location('ms', '$DIR/make-switcher.py')
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
print(mod.PAGE)")")"

# The one that proves it is DERIVED rather than a tuple that happens to agree: a page
# carrying a fourth element is protected without anybody editing the refusal.
check_eq "a fourth element in the template is protected too" "notes,readout,stage,tabs" \
  "$(ids_from '<div id="dr-stage"></div><div id="dr-tabs"></div><div id="dr-readout"></div><div id="dr-notes"></div>')"

# A page it can read nothing out of would leave the refusal protecting nothing while still
# reporting a clean build, which is the one outcome a derived list can fail into (L98).
check_eq "a template with no namespaced ids derives nothing" "" "$(ids_from '<div id="stage"></div>')"

# And the list the tool ACTUALLY uses is not empty, because a derived list that came back
# with nothing would leave the refusal protecting nothing while every case above still
# passed (L98). Read from the constant the refusal reads, not from a fresh derivation, so
# this is about what ships rather than about the function in isolation.
live_ids="$(python3 -B -c "
import importlib.util
spec = importlib.util.spec_from_file_location('ms', '$DIR/make-switcher.py')
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
print(len(mod.CHROME_IDS))")"
check_eq "the refusal ships with the template's three names" "3" "$live_ids"

# --- a builder that reaches for the page's own element is refused, not left to throw ---
#
# Found by looking at the real design files after namespacing the ids (claude-config#356).
# Four of Ovation's carry a standalone bootstrap line, document.getElementById("stage")
# .replaceChildren(...), because each is a page in its own right with its own stage. Lift
# the script out as a builder and that line used to find the CHROME's stage and write into
# it, which show() then replaced: wasteful and silent, but it survived. With the ids
# namespaced it finds nothing and throws part way through the builder, so whatever the file
# declares below that line never runs.
#
# The namespace is still right, and the answer is not to give the id back. It is to say so
# at build time, in the tool that already refuses a missing buildScreen and an unwirable
# key, rather than let the page throw at load where the cause is nowhere near the symptom.

reaches_builder() { # reaches_builder <file> <expression>
  printf 'function buildScreen(variant) { %s; return document.createElement("div"); }\n' "$2" > "$1"
}

for reach in 'document.getElementById("stage")' \
             'document.getElementById("tabs")' \
             'document.getElementById("readout")' \
             'document.querySelector("#stage")'; do
  reaches_builder "$TMP/reach-builder.js" "$reach"
  python3 - "$TMP/js.json" "$TMP/reach.json" <<'RJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "reach-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
RJ
  out="$(run "$TMP/reach.json" "$TMP/reach.html")"; rc=$?
  # 2 is this tool's refusal code, the same one every other refusal here exits with.
  check_eq "a builder reaching for the page's own element is refused: $reach" "2" "$rc"
  check "the refusal names what the builder reached for: $reach" "stage" "$out$reach"
  check "the refusal says to return the element instead: $reach" "return" "$out"
done
# It must name the file, because the person is looking at a spec and a builder and needs to
# know which one to open (L80).
check "the refusal names the builder file" "reach-builder.js" "$out"
# A text match knows the spellings it was given and no others, and a builder that computes
# the name simply finds nothing at load. The message says so rather than implying the check
# is exhaustive, because a refusal that overstates what it measured is the reason somebody
# trusts it the next time it stays quiet (L11, L440).
check "the refusal says its matching is a text scan" "text match" "$out"

# The control: an ordinary builder is untouched, or this refusal has simply stopped the
# tool working (L159). Its own spec, so it is not reading a file another case wrote.
printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }\n' \
  > "$TMP/fine-builder.js"
python3 - "$TMP/js.json" "$TMP/fine.json" <<'FJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "fine-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
FJ
run "$TMP/fine.json" "$TMP/fine.html" >/dev/null; check_eq "an ordinary builder still builds" "0" "$?"

# And a builder that names the chrome's NAMESPACED element is left alone: that is a
# deliberate reach at something that exists, not a name it expected to be its own.
reaches_builder "$TMP/ns-reach-builder.js" 'document.getElementById("dr-stage")'
python3 - "$TMP/js.json" "$TMP/ns-reach.json" <<'NJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "ns-reach-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
NJ
run "$TMP/ns-reach.json" "$TMP/ns-reach.html" >/dev/null
check_eq "reaching for the namespaced element is not refused" "0" "$?"

# --- how many times the builder is asked to draw (claude-config#357) ---
#
# The sameness check draws every option once at load. Left beside a show() that redraws on
# every press, that is one MORE call per option than before, and for a builder that does
# anything besides return a picture (touches the page itself, starts a fetch, keeps state
# between calls) the extra call happens far away from anything that would explain it.
#
# The answer is to draw each option ONCE and keep it, which is what the sameness check
# already has to do anyway. That is strictly fewer calls than before the check existed,
# where every press rebuilt, so the cost question closes rather than being traded.

if [[ -x "$CHROME" ]]; then
  cat > "$TMP/counting-builder.js" <<'CB'
var calls = 0;
function buildScreen(variant) {
  calls = calls + 1;
  var d = document.createElement("div");
  d.textContent = "drawn:" + variant.name + " calls:" + calls;
  return d;
}
CB
  python3 - "$TMP/js.json" "$TMP/counting.json" <<'CJ'
import json, sys
spec = json.load(open(sys.argv[1]))
spec["builder"] = "counting-builder.js"
json.dump(spec, open(sys.argv[2], "w"))
CJ
  python3 "$SCRIPT" "$TMP/counting.json" "$TMP/counting.html" || fail=$((fail + 1))

  # Two options, so two calls, ever. The first option shows the first of them.
  check "each option is drawn once at load" "drawn:A calls:1" "$(render "$TMP/counting.html")"

  # Walking away and back must not draw it again. Three presses, and the number the second
  # option carries is the one it was given at load.
  python3 - "$TMP/counting.html" "$TMP/counting-walk.html" <<'WALK'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
function press(k) {
  document.dispatchEvent(new KeyboardEvent("keydown", {key: k, bubbles: true, cancelable: true}));
}
press("2"); press("1"); press("2");
</script>
"""
open(sys.argv[2], "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
WALK
  check "revisiting an option does not draw it again" "drawn:B calls:2" \
    "$(render "$TMP/counting-walk.html")"
else
  echo "SUITE-PART-UNMEASURED no headless Chrome, so how often the builder is called was not counted"
fi

# --- the shared terminal screen (claude-config#651) ---
#
# Every Claude Code mod round on 2026-10-04 drew the same fake terminal by hand: title bar,
# transcript, the band above the prompt, the prompt box and the grey status line, each round
# with its own copy of el(), span(), line() and a stylesheet of the same twenty rules. Copies
# drift, so two rounds judged one after the other could disagree about what the terminal
# looks like, which is a second variable nobody chose. The terminal now ships with this tool
# and a spec asks for it by name, so a round's builder states only what varies.

TERM_JS="$DIR/screens/terminal.js"
TERM_CSS="$DIR/screens/terminal.css"

cat > "$TMP/term-builder.js" <<'TB'
function buildScreen(variant) {
  var T = Terminal;
  return T.screen({
    title: "claude-config, weekly limit at 91%",
    transcript: [T.user("keep going on the batch"), "Merging #653 once its checks pass."],
    band: [
      [T.amber("PR #657 checks running")],
      T.card(variant.card, [
        [T.amber("Work has more room"), "  ", T.button("Switch"), " ", T.button("Dismiss")],
        ["5h 12%, resets 6:40 PM"],
        [T.dim("Use in claude.ai is not counted.")]
      ]),
      T.divider(),
      [T.red("redrun"), " ", T.violet("violetrun"), " ", T.grey("greyrun"), " ", T.run("heavyrun", "amber", "bold")]
    ],
    prompt: "typed words"
  });
}
TB
TERM_TWO='[{"key":"1","name":"Boxed","why":"The card drawn as a rounded box.","card":"box"},
           {"key":"2","name":"Ruled","why":"The card drawn with a rule down its left edge.","card":"rule"}]'
spec "$TMP/term.json" "$TERM_TWO" '{"builder":"term-builder.js","screen":"terminal"}'
python3 - "$TMP/term.json" <<'NOSTYLES'
import json, sys
s = json.load(open(sys.argv[1])); s.pop("styles", None); json.dump(s, open(sys.argv[1], "w"))
NOSTYLES
out="$(run "$TMP/term.json" "$TMP/term.html")"; rc=$?
check_eq "a spec naming the terminal screen builds" "0" "$rc"
term_page="$(cat "$TMP/term.html" 2>/dev/null)"

# The screen's own files are the source, and they really are there: a check that the page
# carries "Terminal" passes on the builder's own call to it, so the LIBRARY's text is what
# is looked for, read out of the shipped file.
check_eq "the terminal script ships beside the tool" "1" "$([ -s "$TERM_JS" ] && echo 1 || echo 0)"
check_eq "the terminal stylesheet ships beside the tool" "1" "$([ -s "$TERM_CSS" ] && echo 1 || echo 0)"
lib_line="$(grep -m1 '^var ' "$TERM_JS" 2>/dev/null)"
css_line="$(grep -m1 '^\.term-' "$TERM_CSS" 2>/dev/null)"
check_eq "the terminal script has a declaration to look for" "1" "$([ -n "$lib_line" ] && echo 1 || echo 0)"
check "the page carries the terminal script" "${lib_line:-NO-LIB-LINE}" "$term_page"
check "the page carries the terminal stylesheet" "${css_line:-NO-CSS-LINE}" "$term_page"

# Ahead of the round's own code, so the builder can call it at load and the round's own
# stylesheet can override a rule when the terminal's look IS the round's variable.
IFS= read -r -d '' order_prog <<'ORDERPY' || true
import sys
page = open(sys.argv[1], encoding="utf-8").read()
# The builder's own text, not "function buildScreen": the library's header carries a worked
# example that says that too, which would find the library and call it the builder.
lib = page.find(sys.argv[2]); own = page.find("T.card(variant.card")
print("before" if 0 <= lib < own else "lib=%d builder=%d" % (lib, own))
ORDERPY
order="$(python3 -c "$order_prog" "$TMP/term.html" "${lib_line:-NO-LIB-LINE}" </dev/null)"
check_eq "the terminal script comes before the round's builder" "before" "$order"

# A round that does not ask for it gets none of it, so a round drawn in captured chrome carries none.
spec "$TMP/plain.json" "$TWO" "$IN_CHROME"
run "$TMP/plain.json" "$TMP/plain.html" >/dev/null
check "control: the round in captured chrome was written" "function buildScreen" "$(cat "$TMP/plain.html" 2>/dev/null)"
check_not "a round that names no screen carries no terminal" "${lib_line:-NO-LIB-LINE}" "$(cat "$TMP/plain.html" 2>/dev/null)"

# --- the terminal's own namespace ---
#
# Every hand written round declared function el, span and line at the top level. If the
# library declared those too, a builder's own el would silently replace it, both being
# function declarations in one page, and the terminal would draw whatever that el returns.
# So the library owns ONE top level name, read out of the file, and every class it styles
# carries one prefix.

term_globals="$(python3 -B - "$DIR" <<'TGPY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("ms", sys.argv[1] + "/make-switcher.py")
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
src = open(sys.argv[1] + "/screens/terminal.js", encoding="utf-8").read()
print(",".join(mod.top_level_names(src)))
TGPY
)"
check_eq "the terminal script declares exactly one top level name" "Terminal" "$term_globals"
IFS= read -r -d '' bare_term_prog <<'TCPY' || true
import re, sys
try:
    css = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    print("NO-CSS"); raise SystemExit
# Comments are not rules, and this file's header names the hand written rounds' classes.
css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
names =sorted(set(re.findall(r"\.([A-Za-z][\w-]*)", css)))
if not names:
    print("NO-CLASSES")
print(" ".join(n for n in names if not n.startswith("term-")))
TCPY
bare_term="$(python3 -c "$bare_term_prog" "$TERM_CSS" </dev/null)"
check_eq "every class the terminal styles carries the term- prefix" "" "$bare_term"

# Dark only. Dan does not use a light terminal, so a light variant would be a second look
# to keep in step for nobody, and a media query would draw it on a machine set to light.
check_not "the terminal has no light variant" "prefers-color-scheme" "$(cat "$TERM_CSS" 2>/dev/null)"

# --- refusals, each with the case that produces it (L151) ---

# A screen the tool does not ship is refused by name, listing the ones it does, and nothing
# is written: a page whose builder calls a library that is not on it throws at load.
spec "$TMP/noscreen.json" "$TERM_TWO" '{"builder":"term-builder.js","screen":"teletype"}'
out="$(run "$TMP/noscreen.json" "$TMP/noscreen.html")"; rc=$?
check_eq "a screen the tool does not ship exits 2" "2" "$rc"
check "the refusal names the screen asked for" "teletype" "$out"
check "the refusal lists the screens that exist" "terminal" "$out"
check_eq "nothing is written for an unknown screen" "0" "$([ -e "$TMP/noscreen.html" ] && echo 1 || echo 0)"

# A builder that declares the terminal's own name would replace it for the whole page.
printf 'var Terminal = {};\nfunction buildScreen(variant) { return document.createElement("div"); }\n' > "$TMP/shadow-builder.js"
spec "$TMP/shadow.json" "$TERM_TWO" '{"builder":"shadow-builder.js","screen":"terminal"}'
out="$(run "$TMP/shadow.json" "$TMP/shadow.html")"; rc=$?
check_eq "a builder declaring the terminal's own name exits 2" "2" "$rc"
check "that refusal names the clashing name" "Terminal" "$out"
check "that refusal names the builder" "shadow-builder.js" "$out"
check_eq "nothing is written for a clashing builder" "0" "$([ -e "$TMP/shadow.html" ] && echo 1 || echo 0)"

# A builder calling the terminal from a spec that never asked for it would throw at load,
# where the strip can say only that the builder threw. Said here instead, naming the field.
spec "$TMP/unasked.json" "$TERM_TWO" '{"builder":"term-builder.js","chrome":{"captured":"chrome.html","from":"the demo page","slot":"#main","width":640}}'
out="$(run "$TMP/unasked.json" "$TMP/unasked.html")"; rc=$?
check_eq "a builder calling the terminal without asking for it exits 2" "2" "$rc"
check "that refusal names the field to add" '"screen": "terminal"' "$out"
check_eq "nothing is written when the screen was not asked for" "0" "$([ -e "$TMP/unasked.html" ] && echo 1 || echo 0)"

# Its own control: copy that merely SAYS the word is not a call, so a round about a mod
# that mentions Terminal.app in a string or a comment still builds without the screen.
printf '// opens Terminal.app\nfunction buildScreen(variant) { var d = document.createElement("div"); d.textContent = "Open Terminal." + variant.name; return d; }\n' > "$TMP/says-builder.js"
spec "$TMP/says.json" "$TERM_TWO" '{"builder":"says-builder.js","chrome":{"captured":"chrome.html","from":"the demo page","slot":"#main","width":640}}'
run "$TMP/says.json" "$TMP/says.html" >/dev/null; check_eq "a builder that only mentions the word in copy still builds" "0" "$?"

# The control for all three: an ordinary builder with no screen still builds (L159), drawn in
# captured chrome, since a round with neither is refused (claude-config#1364).
run "$TMP/plain.json" "$TMP/fine-again.html" >/dev/null; check_eq "a round with no screen still builds" "0" "$?"

# --- what the terminal actually draws, measured in a browser ---

if [[ -x "$CHROME" ]]; then
  term_report() { # term_report <page> <key-to-press-or-none> -> one fact per line
    python3 - "$1" "$2" <<'TRPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
key = sys.argv[2]
harness = """
<script>
(function () {
  var KEY = %s;
  if (KEY) document.dispatchEvent(new KeyboardEvent("keydown", {key: KEY, bubbles: true, cancelable: true}));
  var stage = document.querySelector(".dr-stage");
  var lines = [];
  function find(text) {
    var all = stage.querySelectorAll("*");
    for (var i = all.length - 1; i >= 0; i--) if (all[i].textContent === text) return all[i];
    return null;
  }
  function colour(text) { var e = find(text); return e ? getComputedStyle(e).color : "missing"; }
  function weight(text) { var e = find(text); return e ? getComputedStyle(e).fontWeight : "missing"; }
  function top(e) { return e ? Math.round(e.getBoundingClientRect().top) : -1; }
  var win = stage.querySelector(".term-window");
  lines.push("window " + (win ? "yes" : "no"));
  if (win) {
    var bg = getComputedStyle(win).backgroundColor.match(/\\d+/g).map(Number);
    lines.push("background-dark " + (bg[0] + bg[1] + bg[2] < 120 ? "yes" : "no " + bg.join(",")));
    lines.push("width " + Math.round(win.getBoundingClientRect().width));
  }
  lines.push("title " + (stage.textContent.indexOf("claude-config, weekly limit at 91%%") >= 0 ? "yes" : "no"));
  lines.push("user " + (stage.textContent.indexOf("> keep going on the batch") >= 0 ? "yes" : "no"));
  lines.push("amber " + colour("PR #657 checks running"));
  lines.push("red " + colour("redrun"));
  lines.push("violet " + colour("violetrun"));
  lines.push("grey " + colour("greyrun"));
  lines.push("dim " + colour("Use in claude.ai is not counted."));
  lines.push("plain " + colour("5h 12%%, resets 6:40 PM"));
  lines.push("heavy " + colour("heavyrun") + " " + weight("heavyrun"));
  lines.push("button " + (find("[ Switch ]") ? "yes " + weight("[ Switch ]") : "no"));
  var card = stage.querySelector(".term-card");
  if (card) {
    var cs = getComputedStyle(card);
    lines.push("card top=" + cs.borderTopWidth + " left=" + cs.borderLeftWidth);
  } else lines.push("card missing");
  var div = stage.querySelector(".term-divider");
  lines.push("divider " + (div ? getComputedStyle(div).borderTopWidth : "missing"));
  var band = stage.querySelector(".term-band"), prompt = stage.querySelector(".term-prompt"),
      status = stage.querySelector(".term-status"), said = find("Merging #653 once its checks pass.");
  lines.push("prompt " + (prompt ? prompt.textContent : "missing"));
  lines.push("status " + (status ? status.textContent : "missing"));
  var inks = {};
  if (status) {
    inks[getComputedStyle(status).color] = 1;
    status.querySelectorAll("*").forEach(function (e) { inks[getComputedStyle(e).color] = 1; });
  }
  lines.push("status-colours " + Object.keys(inks).sort().join(" / "));
  lines.push("order " + (top(said) < top(band) && top(band) < top(prompt) && top(prompt) < top(status)
    ? "transcript,band,prompt,status" : [top(said), top(band), top(prompt), top(status)].join(",")));
  var strip = document.querySelector(".dr-sameness");
  lines.push("strip " + (strip ? strip.textContent : "none"));
  var out = document.createElement("pre"); out.id = "TR"; out.textContent = lines.join("\\n");
  document.body.append(out);
})();
</script>
""" % ('"%s"' % key if key != "none" else "null")
open(sys.argv[1] + ".tr.html", "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
TRPY
    headless_dom --headless --disable-gpu --no-sandbox --window-size=1440,900 --virtual-time-budget=2000 \
      --dump-dom "file://$1.tr.html" 2>/dev/null \
      | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"TR\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-REPORT")'
  }
  fact() { echo "$1" | awk -v k="$2" '$1 == k { $1 = ""; sub(/^ /, ""); print }'; }

  r="$(term_report "$TMP/term.html" none)"
  check_eq "the terminal draws a window" "yes" "$(fact "$r" window)"
  check_eq "the window is dark" "yes" "$(fact "$r" background-dark)"
  check_eq "the window has its default laptop width" "820" "$(fact "$r" width)"
  check_eq "the title bar carries the title" "yes" "$(fact "$r" title)"
  check_eq "a user line is drawn with its prompt mark" "yes" "$(fact "$r" user)"
  check_eq "an amber run is amber" "rgb(229, 168, 59)" "$(fact "$r" amber)"
  check_eq "a red run is red" "rgb(240, 113, 103)" "$(fact "$r" red)"
  check_eq "a violet run is violet" "rgb(169, 156, 240)" "$(fact "$r" violet)"
  check_eq "a grey run is grey" "rgb(154, 154, 154)" "$(fact "$r" grey)"
  check_eq "a dim run is dimmer than grey" "rgb(122, 122, 122)" "$(fact "$r" dim)"
  check_eq "plain text is the terminal's own colour" "rgb(230, 230, 230)" "$(fact "$r" plain)"
  check_eq "styles combine on one run" "rgb(229, 168, 59) 700" "$(fact "$r" heavy)"
  check_eq "a button is drawn in brackets and bold" "yes 700" "$(fact "$r" button)"
  check_eq "a boxed card has a border all round" "top=1px left=1px" "$(fact "$r" card)"
  check_eq "a divider is a rule" "1px" "$(fact "$r" divider)"
  check_eq "the prompt carries what is typed" "> typed words" "$(fact "$r" prompt)"
  # The status line a round draws when it names none is the built one (#699, docs/mods-design.md
  # "Status bar (#610)"): every always-shown fact, divided by | and all in the status line's grey,
  # as statusline.sh prints it, so a round never shows Dan a status line his terminal does not have.
  BUILT_STATUS="claude-config | 5h 68% (1h 52m) | week 91% (4d 14h) | cache 41m | Opus 5.5 (high) | Dan, Personal"
  check_eq "the default status line is the built one, divided by |" "$BUILT_STATUS" "$(fact "$r" status)"
  check_eq "and all of it is the status line's one grey" "rgb(154, 154, 154)" "$(fact "$r" status-colours)"
  # The line it copies is the one the design record quotes, read from there, so the two cannot
  # drift. Only a checkout has that record; an installed copy says so rather than passing (L411).
  # The checkout is the one this copy's payload belongs to, asked of lib/checkout-root.sh (#1567),
  # never counted folders up from here (#2623).
  DESIGN_CHECKOUT="$(bash "$DIR/../../hooks/lib/checkout-root.sh" "$DIR/../.." 2>/dev/null || true)"
  DESIGN_DOC="${DESIGN_CHECKOUT:+$DESIGN_CHECKOUT/docs/mods-design.md}"
  if [[ -n "$DESIGN_DOC" && -f "$DESIGN_DOC" ]]; then
    # The record wraps the line across two lines of text, so the file is read as one line first,
    # and the line is cut out of that by the shell rather than a pipe a short read could kill.
    flat="$(tr '\n' ' ' < "$DESIGN_DOC" | sed -E 's/ +/ /g')"
    case "$flat" in
      *'The status line reads `'*) recorded="${flat#*The status line reads \`}"; recorded="${recorded%%\`*}" ;;
      *) recorded="(no status line quoted in docs/mods-design.md)" ;;
    esac
    check_eq "and it is the line docs/mods-design.md records" "$recorded" "$BUILT_STATUS"
  else
    echo "SUITE-PART-UNMEASURED this skill is in no claude-config checkout holding docs/mods-design.md, so the default status line was not compared with the design record"
  fi
  check_eq "transcript, band, prompt and status stack in that order" "transcript,band,prompt,status" "$(fact "$r" order)"
  check_eq "two options differing in one field are not reported as the same" "none" "$(fact "$r" strip)"

  r2="$(term_report "$TMP/term.html" 2)"
  check_eq "a ruled card has only its left edge" "top=0px left=2px" "$(fact "$r2" card)"

  # A typo in the builder is loud, not a quietly missing colour: an unknown style, card kind
  # or option throws, and the page's own strip quotes it (L11, fail loud).
  # A coloured segment on the status line is refused too: the settled line is all grey, and a scope
  # mode leads the band, never the status line (#699).
  for pair in 'T.run("x", "amberr")|amberr' 'T.card("boxed", [])|boxed' 'T.screen({trascript: []})|trascript' \
              'T.screen({status: ["claude-config", T.amber("NO BUILD")]})|all grey'; do
    bad="${pair%|*}"; named="${pair##*|}"
    printf 'function buildScreen(variant) { var T = Terminal; %s; return T.screen({}); }\n' "$bad" > "$TMP/typo-builder.js"
    spec "$TMP/typo.json" "$TERM_TWO" '{"builder":"typo-builder.js","screen":"terminal"}'
    python3 "$SCRIPT" "$TMP/typo.json" "$TMP/typo.html" >/dev/null 2>&1 || fail=$((fail + 1))
    typo_strip="$(fact "$(term_report "$TMP/typo.html" none)" strip)"
    check "a builder typo is reported on the page: $bad" "could not be checked" "$typo_strip"
    check "and the report names the typo: $bad" "$named" "$typo_strip"
  done
else
  echo "SUITE-PART-UNMEASURED no headless Chrome, so what the terminal draws was not measured"
fi

# --- no stand ins: a round draws in the product's captured chrome (claude-config#1364) ---
# Dan, 2026-10-19: "No stand ins." A round naming no captured chrome, and asking for no shared screen,
# is refused, writing nothing; one naming a captured page draws every option inside it, in an iframe
# of its own at the width it was captured at, the round's builder drawing into its slot.
NS="$TMP/nostand"; mkdir -p "$NS"
printf 'function buildScreen(variant) { var d = document.createElement("div"); d.className = "screen"; d.textContent = variant.name; return d; }\n' > "$NS/builder.js"
printf '.screen { color: #111; }\n' > "$NS/screen.css"
python3 - "$NS/bare.json" "$TWO" <<'PY'
import json, sys
json.dump({"title": "Demo", "round": "Which", "builder": "builder.js", "styles": "screen.css", "variants": json.loads(sys.argv[2])}, open(sys.argv[1], "w"))
PY
out="$(run "$NS/bare.json" "$NS/bare.html")"; rc=$?
check_eq "a round naming no captured chrome is refused (exit 2)" "2" "$rc"
check "and says why, in Dan's words" "No stand ins" "$out"
check_eq "and writes no page" "0" "$([ -e "$NS/bare.html" ] && echo 1 || echo 0)"
cat > "$NS/chrome.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>header { height: 40px; background: #14213d; color: #fff; }</style></head>
<body><header>Ovation</header><main id="main">the old screen</main></body></html>
HTML
CHROME_SPEC='{"chrome": {"captured": "chrome.html", "from": "Ovation at localhost, 2026-10-19", "slot": "#main", "width": 640}}'
spec "$NS/both.json" "$TWO" '{"screen": "terminal", "chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
python3 - "$NS/both.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1])); s["screen"] = "terminal"; json.dump(s, open(sys.argv[1], "w"))
PY
out="$(run "$NS/both.json" "$NS/both.html")"; rc=$?
check_eq "a round naming both a shared screen and a captured chrome is refused" "2" "$rc"
check "and asks for one" "keep one" "$out"
spec "$NS/gone.json" "$TWO" '{"chrome": {"captured": "nothing.html", "from": "x", "slot": "#main", "width": 640}}'
out="$(run "$NS/gone.json" "$NS/gone.html")"; rc=$?
check_eq "a captured chrome that is not there is refused" "2" "$rc"
spec "$NS/spec.json" "$TWO" "$CHROME_SPEC"
out="$(run "$NS/spec.json" "$NS/out.html")"; rc=$?
check_eq "a round in captured chrome builds" "0" "$rc"
cpage="$(cat "$NS/out.html" 2>/dev/null)"
check "each option is the captured page" "<header>Ovation<" "$cpage"
check "with the round's builder running inside it" "function buildScreen" "$cpage"
check "and the closing picker still written beside it" "Espresso" "$(cat "$NS/out.picker.json" 2>/dev/null)"
chrome_probe() { # chrome_probe <page> -> readout before and after a key pressed INSIDE the option, the slots, the strips
  python3 - "$1" <<'PROBEPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
setTimeout(function () {
  var heads = [document.querySelector(".dr-readout h2").textContent];
  var frames = document.querySelectorAll("#dr-stage iframe");
  var firstHeight = frames[0].getBoundingClientRect().height;
  var slots = Array.prototype.map.call(frames, function (f) {
    var slot = f.contentDocument && f.contentDocument.getElementById("main");
    return (getComputedStyle(f).display === "none" ? "hidden:" : "shown:") + (slot ? slot.textContent : "none");
  });
  frames[0].contentDocument.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  setTimeout(function () {
    heads.push(document.querySelector(".dr-readout h2").textContent);
    heads.push(frames[1].getBoundingClientRect().height > 20 ? "tall" : "flat:" + frames[1].style.height);
    heads.push(firstHeight > 20 && firstHeight < 300 ? "fitted" : "unfitted:" + firstHeight);
    var strips = Array.prototype.map.call(document.querySelectorAll(".dr-sameness"), function (p) { return p.textContent; });
    var out = document.createElement("pre"); out.id = "PROBE";
    out.textContent = heads.join(",") + "|" + slots.join(",") + "|" + strips.join(" / ");
    document.body.append(out);
  }, 300);
}, 800);
</script>
"""
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
PROBEPY
  headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=5000 \
    --dump-dom "file://$1.probe.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-PROBE")'
}
if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so a round in captured chrome was not drawn"
else
  got="$(chrome_probe "$NS/out.html")"
  check_eq "every option is drawn into the captured page's slot, one shown, and a key pressed inside it switches" \
    "Espresso,Ink,tall,fitted|shown:Espresso,hidden:Ink|" "$got"
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = "same"; return d; }\n' > "$NS/builder.js"
  run "$NS/spec.json" "$NS/same.html" >/dev/null
  got="$(chrome_probe "$NS/same.html")"
  check "two options drawing the same thing inside the chrome are said" "draw the same picture" "$got"
  printf 'function buildScreen(variant) { throw new Error("no rows yet"); }\n' > "$NS/builder.js"
  run "$NS/spec.json" "$NS/throw.html" >/dev/null
  got="$(chrome_probe "$NS/throw.html")"
  check "a builder throwing inside the chrome is said, with its message" "threw when it drew Espresso: no rows yet" "$got"
  # A slot the text names but the page does not hold (its id only in a comment) is said as itself.
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }\n' > "$NS/builder.js"
  printf '<!doctype html><html><head><meta charset="utf-8"></head><body><header>Ovation</header><!-- <main id="main"> --><div id="content"></div></body></html>\n' > "$NS/chrome.html"
  run "$NS/spec.json" "$NS/noslot.html" >/dev/null
  got="$(chrome_probe "$NS/noslot.html")"
  check "a captured page without its slot is said as that, never as a builder that threw" "has nowhere to draw" "$got"
  check_not "and never blamed on the builder" "threw" "$got"
  # The round's fixture reaches each option as window.DESIGN_FIXTURE, the same data the settled design
  # and the build draw.
  cat > "$NS/chrome.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"></head><body><header>Ovation</header><main id="main"></main></body></html>
HTML
  printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name + " " + window.DESIGN_FIXTURE.open; return d; }\n' > "$NS/builder.js"
  printf '{"open": 42}\n' > "$NS/fixture.json"
  spec "$NS/fixture-spec.json" "$TWO" '{"fixture": "fixture.json", "chrome": {"captured": "chrome.html", "from": "Ovation at localhost, 2026-10-19", "slot": "#main", "width": 640}}'
  run "$NS/fixture-spec.json" "$NS/fixture.html" >/dev/null
  got="$(chrome_probe "$NS/fixture.html")"
  check "the round's fixture is each option's DESIGN_FIXTURE" "shown:Espresso 42,hidden:Ink 42" "$got"
fi

printf '{ not json\n' > "$NS/bad-fixture.json"
spec "$NS/bad-fixture-spec.json" "$TWO" '{"fixture": "bad-fixture.json", "chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
out="$(run "$NS/bad-fixture-spec.json" "$NS/bad-fixture.html")"; rc=$?
check_eq "a round fixture that is not JSON is refused" "2" "$rc"
check "and named" "bad-fixture.json is not JSON" "$out"

# The committed example draws in its product's captured chrome: the header is the product's, and the
# rows come from the example's fixture (claude-config#1364).
check "the example names a captured chrome" '"captured": "chrome.html"' "$(cat "$DIR/example/spec.json")"
if [[ -x "$CHROME" ]]; then
  python3 - "$DIR/example/switcher.html" "$TMP/example-probe.html" <<'PY'
import sys
page = open(sys.argv[1]).read()
probe = """<script>setTimeout(function () {
  var out = Array.prototype.map.call(document.querySelectorAll("#dr-stage iframe"), function (f) {
    var d = f.contentDocument; return d.querySelector("header").textContent + ":" + d.querySelectorAll("#main .row").length;
  });
  var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.join(","); document.body.append(pre);
}, 800);</script>"""
open(sys.argv[2], "w").write(page.replace("</body>", probe + "</body>"))
PY
  ex="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=5000 --dump-dom "file://$TMP/example-probe.html" 2>/dev/null \
    | python3 -c 'import sys,re; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(m.group(1) if m else "NO-PROBE")')"
  check_eq "the committed example draws its fixture's four rows inside the captured header, in both options" "Invoices:4,Invoices:4" "$ex"
fi

# --- an option's frame follows its page's height after a click (claude-config#1795) ---
# A frame was sized from its page only when the option was shown, so a round whose page grew after a
# click (a step revealing, a list opening) stayed clipped and scrolled inside it; and a captured page
# whose root is h-full (Slate's) reports the frame's own height, so it never grew at all. Slate's
# coordinator rounds (Slate #4205) worked around both by hand. The switcher now watches each option's
# page and sizes the frame from it, with the root's h-full height blanked, and never feeds its own
# resize back into a page whose height depends on the frame's (a min-height: 100vh area).
FG="$TMP/framegrow"; mkdir -p "$FG"
# A step that reveals 600px of content on a click and takes it away on the next.
printf '%s\n' 'function buildScreen(variant) {' \
  '  var d = document.createElement("div");' \
  '  var b = document.createElement("button"); b.textContent = "More"; b.style.cssText = "display:block;height:30px;margin:0";' \
  '  var extra = document.createElement("div"); extra.style.cssText = "height:600px;background:#eee"; extra.hidden = true;' \
  '  b.addEventListener("click", function () { extra.hidden = !extra.hidden; });' \
  '  d.append(b, extra); return d;' \
  '}' > "$FG/builder.js"
printf 'button { font: inherit; }\n' > "$FG/screen.css"
cat > "$FG/grow.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>body { margin: 0; } header { height: 40px; }</style></head>
<body><header>Slate</header><main id="main"></main></body></html>
HTML
cat > "$FG/hfull.html" <<'HTML'
<!doctype html><html class="h-full"><head><meta charset="utf-8"><style>.h-full { height: 100%; } .min-h-screen { min-height: 100vh; } body { margin: 0; } header { height: 40px; }</style></head>
<body class="h-full min-h-screen"><header>Slate</header><main id="main"></main></body></html>
HTML
cat > "$FG/loop.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>body { margin: 0; } header { height: 60px; } main { min-height: 100vh; }</style></head>
<body><header>Slate</header><main id="main"></main></body></html>
HTML
for page in grow hfull loop; do
  spec "$FG/$page.json" "$TWO" '{"chrome": {"captured": "'"$page"'.html", "from": "the suite, a page that grows", "slot": "#main", "width": 640}}'
  out="$(run "$FG/$page.json" "$FG/$page-round.html")"; rc=$?
  check_eq "a round on the $page page builds ($out)" "0" "$rc"
done
# Driven in a real Chrome through Playwright, never a --dump-dom run: headless Chrome under a virtual
# time budget draws a new frame only now and then, never because a page asks for one, so a click
# inside the frame was followed by no frame at all and no ResizeObserver was ever told (measured
# 2026-10-27, Chrome 154: three animation frames in the first 1.4 seconds, none after the click, even
# with the switcher page itself changing every 50ms). Playwright's Chrome draws frames as a window
# does, and clicks as a person does. Each wait is a count of drawn frames, never a time (L290).
cat > "$FG/probe.mjs" <<'JS'
import { pathToFileURL } from "node:url";
const [capture, ...asks] = process.argv.slice(2);
const { findPlaywright, launchChrome, loadPlaywright } = await import(pathToFileURL(capture).href);
let pw;
try { pw = loadPlaywright(findPlaywright({ repo: process.cwd() })); } catch (e) { console.log("NO-PLAYWRIGHT " + String(e.message || e).split("\n")[0]); process.exit(0); }
const browser = await launchChrome(pw, "chrome", ["--disable-gpu"]);
try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
  const drawn = (n) => page.evaluate((n) => new Promise((done) => { let k = 0; (function tick() { if (++k >= n) done(); else requestAnimationFrame(tick); })(); }), n);
  const height = () => page.evaluate(() => String(parseFloat(document.querySelector("#dr-stage iframe").style.height)));
  for (const ask of asks) {
    const [how, file] = ask.split("=");
    await page.goto(pathToFileURL(file).href);
    await page.waitForFunction(() => { const f = document.querySelector("#dr-stage iframe"); return !!(f && f.contentWindow && f.contentWindow.DR_FRAME); }, null, { timeout: 15000 });
    await drawn(20);
    const out = [await height()];
    if (how === "click") {
      const button = page.frameLocator("#dr-stage iframe").first().locator("#main button");
      await button.click();
      await drawn(20);
      out.push(await height());
      out.push(await page.evaluate(() => { const f = document.querySelector("#dr-stage iframe"), d = f.contentDocument; return d.documentElement.scrollHeight <= f.clientHeight ? "fits" : "scrolls:" + d.documentElement.scrollHeight + ">" + f.clientHeight; }));
      await button.click();
      await drawn(20);
      out.push(await height());
    } else {
      await drawn(60);
      out.push(await height());
    }
    console.log("FRAMEGROW " + file.split("/").pop() + " " + out.join(","));
  }
} finally {
  await browser.close();
}
JS
if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so a frame following its page's height after a click was not measured"
elif ! command -v node >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED node is not on PATH, so a frame following its page's height after a click was not measured"
else
  grown="$( (cd "$FG" && exec node "$FG/probe.mjs" "$DIR/score/capture-web.mjs" "click=$FG/grow-round.html" "click=$FG/hfull-round.html" "settle=$FG/loop-round.html") 2>&1)"
  case "$grown" in
    NO-PLAYWRIGHT*)
      echo "SUITE-PART-UNMEASURED no Playwright to drive Chrome with here (${grown:0:200}), so a frame following its page's height after a click was not measured" ;;
    *)
      said(){ printf '%s\n' "$grown" | sed -n "s/^FRAMEGROW $1 //p"; }
      # 40px of header and a 30px button, then 600px more, then back.
      check_eq "a page that grows after a click gets a taller frame, holding all of it, and a page that shrinks a shorter one (${grown:0:300})" \
        "70,670,fits,70" "$(said grow-round.html)"
      check_eq "a captured root and body of h-full height (and a min-h-screen body) report their content, so its frame grows and shrinks with it" \
        "70,670,fits,70" "$(said hfull-round.html)"
      # The 480px frame the page starts in and its 60px header, measured once, and then never again:
      # a frame that grew on each of its own resizes reads 60px taller on every frame drawn.
      settled="$(said loop-round.html)"
      check_eq "a page whose height follows its frame's (min-height: 100vh under a header) settles, never growing on its own resize" \
        "540,540" "$settled" ;;
  esac
fi

# --- a round whose options belong to different captured pages (claude-config#1536) ---
# A settled design names several captured pages in "chromes", each frame naming its own (#1474), and a
# round took one "chrome", so a round whose options belong to different pages (a panel in edit mode, a
# card in view mode) had to be split or drawn outside its real page. A round's spec now lists them in
# "chromes", each option naming its own in "chrome", read by the same load_chromes and refused the same.
MC="$TMP/multichrome"; mkdir -p "$MC"
printf 'function buildScreen(variant) { var d = document.createElement("div"); d.className = "screen"; d.textContent = variant.name; return d; }\n' > "$MC/builder.js"
cat > "$MC/edit.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>header { height: 40px; }</style></head>
<body><header>Ovation edit</header><main id="main">the edit panel</main></body></html>
HTML
cat > "$MC/view.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>header { height: 64px; }</style></head>
<body><header>Ovation view</header><section id="card">the view card</section></body></html>
HTML
# mspec <file> <python expression changing s, the spec> : a round of two options, Espresso in edit and
# Ink in view, unless the expression changes it.
mspec() {
  python3 - "$1" "$2" <<'PY'
import json, sys
s = {"title": "Ovation, leads", "round": "Which colour carries the card", "builder": "builder.js",
     "chromes": [{"name": "edit", "captured": "edit.html", "from": "Ovation, a lead in edit mode, 2026-10-23", "slot": "#main", "width": 640},
                 {"name": "view", "captured": "view.html", "from": "Ovation, a lead in view mode, 2026-10-23", "slot": "#card", "width": 480}],
     "variants": [{"key": "1", "name": "Espresso", "why": "The warm one, on the panel.", "chrome": "edit"},
                  {"key": "2", "name": "Ink", "why": "Near black, on the card.", "chrome": "view"}]}
exec(sys.argv[2])
open(sys.argv[1], "w").write(json.dumps(s))
PY
}
mspec "$MC/spec.json" "pass"
out="$(run "$MC/spec.json" "$MC/out.html")"; rc=$?
check_eq "a round whose options name their own captured pages builds" "0" "$rc"
mpage="$(cat "$MC/out.html" 2>/dev/null)"
check "both captured pages are carried" "the edit panel" "$mpage"
check "the second one too" "the view card" "$mpage"
check_eq "each captured page is carried once, however many options share it" "1" "$(grep -o 'the view card' "$MC/out.html" 2>/dev/null | wc -l | tr -d ' ')"
mrefused() { # mrefused <label> <python change> <needle>
  mspec "$MC/bad.json" "$2"
  rm -f "$MC/bad.html"
  local out rc
  out="$(run "$MC/bad.json" "$MC/bad.html")"; rc=$?
  check_eq "$1 is refused (exit 2)" "2" "$rc"
  check "and says so" "$3" "$out"
  check_eq "and writes no page" "0" "$([ -e "$MC/bad.html" ] && echo 1 || echo 0)"
}
mrefused "an option naming a captured page the round does not hold" 's["variants"][1]["chrome"] = "viw"' 'option "Ink" names the chrome "viw", and the round'"'"'s chromes are edit, view'
mrefused "an option naming no page in a round of several" 'del s["variants"][1]["chrome"]' 'option "Ink" names no chrome'
mrefused "a captured page no option is drawn in" 's["variants"][1]["chrome"] = "edit"' "the chrome view is drawn by no option"
mrefused "two captured pages sharing a name" 's["chromes"][1]["name"] = "edit"' "two chromes share the name edit"
mrefused "a captured page with no name" 'del s["chromes"][1]["name"]' "chrome 2 has no name"
mrefused "an empty list of captured pages" 's["chromes"] = []' '"chromes"'
mrefused "a named page whose own capture is wrong" 's["chromes"][1]["slot"] = "#gone"' "chrome view: "
mrefused "one captured page and several at once" 's["chrome"] = dict(s["chromes"][0]); del s["chrome"]["name"]' "keep one"
mrefused "several captured pages beside the shared terminal" 's["screen"] = "terminal"' "keep one"
mrefused "several captured pages beside a kind with no product page" 's["screen"] = "email"; s["width"] = 600' "keep one"
mrefused "an option naming a page in a round of one" 's["chrome"] = dict(s.pop("chromes")[0]); del s["chrome"]["name"]' 'option "Espresso" names the chrome "edit", and the spec names one captured page'
# Options are told apart by their keys, never their names, so two options sharing a name on different
# pages are two pages in use, not one page left out (lessons review of #1536).
mspec "$MC/same-name.json" 's["variants"][1]["name"] = "Espresso"'
out="$(run "$MC/same-name.json" "$MC/same-name.html")"; rc=$?
check_eq "two options sharing a name, each on its own page, still build" "0" "$rc"
check_not "and neither page is said to be drawn by no option" "drawn by no option" "$out"
# One page is the round it always was: the same page, byte for byte, the committed example included
# (section 12), and nothing of the several pages' wiring in it.
check_not "a round of one captured page carries none of the several pages' wiring" "DR_PAGE_OF" "$(cat "$NS/out.html" 2>/dev/null)"
if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so a round of several captured pages was not drawn"
else
  python3 - "$MC/out.html" <<'PY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
probe = """<script>setTimeout(function () {
  var frames = document.querySelectorAll("#dr-stage iframe");
  var read = function () { return Array.prototype.map.call(frames, function (f) {
    var d = f.contentDocument, slot = d && (d.getElementById("main") || d.getElementById("card"));
    return [d && d.querySelector("header") ? d.querySelector("header").textContent : "noheader",
            slot ? slot.id + "=" + slot.textContent : "noslot", f.style.width].join("|");
  }).join(";"); };
  var out = [read()];
  frames[0].contentDocument.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  setTimeout(function () {
    out.push(document.querySelector(".dr-readout h2").textContent, frames[1].getBoundingClientRect().height > 20 ? "tall" : "flat");
    out.push(Array.prototype.map.call(document.querySelectorAll(".dr-sameness"), function (p) { return p.textContent; }).join(" / "));
    var pre = document.createElement("pre"); pre.id = "PROBE"; pre.textContent = out.join(","); document.body.append(pre);
  }, 300);
}, 800);</script>"""
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page.replace("</body>", probe + "</body>"))
PY
  got="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=5000 --dump-dom "file://$MC/out.html.probe.html" 2>/dev/null \
    | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-PROBE")')"
  check_eq "each option is drawn in the page it names, into that page's own slot, at that page's width, and a key switches" \
    "Ovation edit|main=Espresso|640px;Ovation view|card=Ink|480px,Ink,tall," "$got"
fi

# --- a screen with no product page around it: the three named kinds (claude-config#1393) ---
# Dan, 2026-10-20, on #1393: "allow named kinds". A round may declare itself an email, a document or a
# new product in "screen", where the terminal is declared; it is then drawn at its own size with no
# page around it, and the switcher says so in one plain line. Every other round still needs the
# captured page.
NP="$TMP/nopage"; mkdir -p "$NP"
printf 'function buildScreen(variant) { var d = document.createElement("div"); d.className = "mail"; d.textContent = variant.name; return d; }\n' > "$NP/builder.js"
printf '.mail { width: 600px; height: 120px; background: #fff; }\n' > "$NP/screen.css"
for kind in email document new-product; do
  case "$kind" in
    email) line="An email, with no product page around it." ;;
    document) line="A document, with no product page around it." ;;
    new-product) line="A new product, whose page does not exist yet." ;;
  esac
  spec "$NP/$kind.json" "$TWO" "{\"screen\": \"$kind\", \"width\": 600}"
  out="$(run "$NP/$kind.json" "$NP/$kind.html")"; rc=$?
  check_eq "a round declaring itself $kind builds with no captured page" "0" "$rc"
  check "and the switcher says so in one plain line ($kind)" "<p class=\"dr-kind\">$line</p>" "$(cat "$NP/$kind.html" 2>/dev/null)"
  check_eq "that line is on the page once ($kind)" "1" "$(grep -c 'class="dr-kind"' "$NP/$kind.html" 2>/dev/null)"
done
check_not "a round in captured chrome carries no such line" 'class="dr-kind"' "$(cat "$NS/out.html" 2>/dev/null)"
check_not "nor does a round in the terminal" 'class="dr-kind"' "$(cat "$TMP/term.html" 2>/dev/null)"

spec "$NP/postcard.json" "$TWO" '{"screen": "postcard", "width": 600}'
out="$(run "$NP/postcard.json" "$NP/postcard.html")"; rc=$?
check_eq "an unknown kind is refused (exit 2)" "2" "$rc"
check "and the refusal names the kind asked for" "postcard" "$out"
check "and lists the email kind" "email" "$out"
check "and the document kind" "document" "$out"
check "and the new product kind" "new-product" "$out"
check "and still the shared screens" "terminal" "$out"
check_eq "and writes no page" "0" "$([ -e "$NP/postcard.html" ] && echo 1 || echo 0)"

out="$(run "$NS/bare.json" "$NS/bare-again.html")"; rc=$?
check_eq "a round with no kind and no captured page is still refused" "2" "$rc"
check "and the refusal names the kinds that need no page" "email, document, new-product" "$out"

spec "$NP/both.json" "$TWO" '{"screen": "email", "width": 600, "chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
python3 - "$NP/both.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1])); s["screen"] = "email"; json.dump(s, open(sys.argv[1], "w"))
PY
cp "$NS/chrome.html" "$NP/chrome.html"
out="$(run "$NP/both.json" "$NP/both.html")"; rc=$?
check_eq "a round naming a kind and a captured page is refused" "2" "$rc"
check "and asks for one" "keep one" "$out"
check_eq "and writes no page" "0" "$([ -e "$NP/both.html" ] && echo 1 || echo 0)"

spec "$NP/nowidth.json" "$TWO" '{"screen": "email"}'
out="$(run "$NP/nowidth.json" "$NP/nowidth.html")"; rc=$?
check_eq "a kind with no width is refused, since no page gives it one" "2" "$rc"
check "and names the width" '"width"' "$out"
spec "$NP/chromewidth.json" "$TWO" '{"width": 600, "chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
out="$(run "$NP/chromewidth.json" "$NP/chromewidth.html")"; rc=$?
check_eq "a round width beside a captured page is refused, since the page's own width is the one drawn" "2" "$rc"

nopage_probe() { # nopage_probe <page> -> the line, each frame's width, state and drawing, then the readout after a key inside
  python3 - "$1" <<'PROBEPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
setTimeout(function () {
  var line = document.querySelector(".dr-kind");
  var frames = document.querySelectorAll("#dr-stage iframe");
  var drawn = Array.prototype.map.call(frames, function (f) {
    var d = f.contentDocument, slot = d && d.getElementById("dr-slot");
    var bare = d && d.body.firstElementChild === slot ? "bare" : "around";
    return (f.hidden ? "hidden:" : "shown:") + Math.round(f.getBoundingClientRect().width || parseInt(f.style.width, 10)) + ":" + bare + ":" + (slot ? slot.textContent : "none");
  });
  var tall = frames[0].getBoundingClientRect().height;
  frames[0].contentDocument.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  setTimeout(function () {
    var out = document.createElement("pre"); out.id = "PROBE";
    out.textContent = (line ? line.textContent : "no line") + "|" + drawn.join(",") + "|" + (tall >= 119 && tall < 200 ? "fitted" : "unfitted:" + tall)
      + "|" + document.querySelector(".dr-readout h2").textContent + "|" + document.querySelectorAll(".dr-sameness").length;
    document.body.append(out);
  }, 300);
}, 800);
</script>
"""
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
PROBEPY
  headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=5000 \
    --dump-dom "file://$1.probe.html" 2>/dev/null \
    | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-PROBE")'
}
if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so a round with no product page was not drawn"
else
  got="$(nopage_probe "$NP/email.html")"
  check_eq "an email round draws each option at its own width with nothing around it, one shown, fitted to its height, and a key inside switches" \
    "An email, with no product page around it.|shown:600:bare:Espresso,hidden:600:bare:Ink|fitted|Ink|0" "$got"
  got="$(nopage_probe "$NP/new-product.html")"
  check "a new product round says its page does not exist yet, on the page" "A new product, whose page does not exist yet.|shown:600:bare:Espresso" "$got"
fi

# --- three faults in a round drawn in captured chrome, each from a real round ---
#
# frame_probe <page> <window width> <javascript run once every frame has loaded, which sets `said`>
# -> what `said` held, then every strip on the page. The script runs in the switcher's own page.
frame_probe() {
  python3 - "$1" "$3" <<'PROBEPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
setTimeout(function () {
  var said = "";
  %s
  setTimeout(function () {
    var strips = Array.prototype.map.call(document.querySelectorAll(".dr-sameness"), function (p) { return p.textContent; });
    var out = document.createElement("pre"); out.id = "PROBE";
    out.textContent = said + "|" + strips.join(" / ");
    document.body.append(out);
  }, 400);
}, 1200);
</script>
""" % sys.argv[2]
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
PROBEPY
  headless_dom --headless --disable-gpu --no-sandbox --window-size="$2",900 --virtual-time-budget=6000 \
    --dump-dom "file://$1.probe.html" 2>/dev/null \
    | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-PROBE")'
}
CF="$TMP/chrome-faults"; mkdir -p "$CF"
cat > "$CF/chrome.html" <<'HTML'
<!doctype html><html><head><meta charset="utf-8"><style>header { height: 40px; } [data-theme="dark"] body { background: #111; color: #eee; }</style></head>
<body><header>Ovation</header><main id="main"></main></body></html>
HTML
printf 'function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }\n' > "$CF/builder.js"
printf '.screen { color: #111; }\n' > "$CF/screen.css"

# claude-config#1499: the stage was drawn at 1132px even in a 1900px window, so an option captured at
# 1280 was cut off at the right, where PET #1876's three rounds held the very control being judged.
# Whole in a window it fits, and scaled with its true width and percentage said where it does not;
# never cut off, and its own document still 1280 wide, so its media queries answer to its real width.
spec "$CF/wide.json" "$TWO" '{"chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 1280}}'
run "$CF/wide.json" "$CF/wide.html" >/dev/null
FIT_JS='var f = document.querySelector("#dr-stage iframe"), st = document.getElementById("dr-stage");
  var r = f.getBoundingClientRect(), s = st.getBoundingClientRect();
  var m = /(\d+)% of its true 1280px width/.exec(document.querySelector(".dr-frame").innerText);
  said = [r.width >= 1279 ? "whole" : (r.width < 1279 && r.width > 600 ? "smaller" : "drawn " + r.width),
    r.left >= s.left - 1 && r.right <= s.right + 1 ? "inside" : "cut off at " + Math.round(s.right) + " of " + Math.round(r.right),
    st.scrollWidth > st.clientWidth + 1 ? "scrolls sideways" : "no sideways scroll",
    "viewport " + f.contentWindow.innerWidth,
    m ? (Math.abs(parseInt(m[1], 10) - Math.floor(r.width / 12.8)) <= 1 ? "captioned true to the drawing" : "captioned " + m[1] + "% but drawn " + r.width) : "no caption"].join(",");'
if [[ -x "$CHROME" ]]; then
  got="$(frame_probe "$CF/wide.html" 1900 "$FIT_JS")"
  check_eq "a 1280 option in a 1900px window is shown whole, uncaptioned (#1499)" \
    "whole,inside,no sideways scroll,viewport 1280,no caption|" "$got"
  got="$(frame_probe "$CF/wide.html" 1280 "$FIT_JS")"
  check_eq "a 1280 option in a 1280px window is scaled to fit and captioned with its true width and percentage (#1499)" \
    "smaller,inside,no sideways scroll,viewport 1280,captioned true to the drawing|" "$got"
  # And the option switched to, whose frame loaded while hidden and is sized only once shown.
  got="$(frame_probe "$CF/wide.html" 1280 'document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  var g = document.querySelectorAll("#dr-stage iframe")[1].getBoundingClientRect(), st = document.getElementById("dr-stage").getBoundingClientRect();
  said = (g.width < 1279 && g.height > 20 ? "scaled" : "drawn " + g.width + "x" + g.height) + "," + (g.right <= st.right + 1 ? "inside" : "cut off");')"
  check_eq "the option switched to is scaled and whole too (#1499)" "scaled,inside|" "$got"
else
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so whether a wide option is cut off was not measured"
fi

# claude-config#1512: Slate's #4101 rounds set the spacing, and the theme, on the page root, so their
# slots held the same markup while the pictures differed, and the page said they drew the same picture.
cat > "$CF/root-builder.js" <<'BUILDER'
function buildScreen(variant) {
  document.documentElement.setAttribute("data-theme", variant.key === "1" ? "light" : "dark");
  var d = document.createElement("div"); d.textContent = "same words"; return d;
}
BUILDER
cat > "$CF/sheet-builder.js" <<'BUILDER'
function buildScreen(variant) {
  var rule = document.createElement("style");
  rule.textContent = "#main { padding: " + (variant.key === "1" ? 8 : 24) + "px; }";
  document.head.append(rule);
  var d = document.createElement("div"); d.textContent = "same words"; return d;
}
BUILDER
cat > "$CF/same-root-builder.js" <<'BUILDER'
function buildScreen(variant) {
  document.documentElement.setAttribute("data-theme", "dark");
  var d = document.createElement("div"); d.textContent = "same words"; return d;
}
BUILDER
for b in root sheet same-root; do
  spec "$CF/$b.json" "$TWO" '{"builder": "'"$b"'-builder.js", "chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
  run "$CF/$b.json" "$CF/$b.html" >/dev/null
done
if [[ -x "$CHROME" ]]; then
  got="$(frame_probe "$CF/root.html" 1440 'said = "probed";')"
  check_eq "options differing only by the theme on the page root are not called the same picture (#1512)" "probed|" "$got"
  got="$(frame_probe "$CF/sheet.html" 1440 'said = "probed";')"
  check_eq "options differing only by a stylesheet the builder adds are not called the same picture (#1512)" "probed|" "$got"
  got="$(frame_probe "$CF/same-root.html" 1440 'said = "probed";')"
  check "options setting the same root and drawing the same slot are still said to draw the same picture (#1512)" \
    "Espresso and Ink draw the same picture" "$got"
else
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so what counts as the same picture was not measured"
fi

# claude-config#1467: a Bidspoke round switched to an option whose 1.2 MB frame was still loading, and
# the page said the builder's screenShown threw, when the throw was this page's own sizing reading a
# document with no root yet. A document emptied by open() has no root, as one still loading does.
spec "$CF/load.json" "$TWO" '{"chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
run "$CF/load.json" "$CF/load.html" >/dev/null
if [[ -x "$CHROME" ]]; then
  got="$(frame_probe "$CF/load.html" 1440 'var f = document.querySelectorAll("#dr-stage iframe")[1];
  f.contentDocument.open();
  said = f.contentDocument.documentElement === null ? "no root" : "has a root";
  document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  said += "," + document.querySelector(".dr-readout h2").textContent;')"
  check_eq "switching to an option whose frame has no document yet switches quietly (#1467)" "no root,Ink|" "$got"
else
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so switching to a frame still loading was not tried"
fi

# claude-config#1522: in a round drawn in captured chrome the builder's own screenShown ran once in each
# option's frame as it loaded, hidden ones included, its throw kept where nothing read it, and was never
# called on a switch, so the builder was not told which option was showing, as SKILL.md promises (#1206).
# Each frame's builder writes to the switcher's own log: the option it was told of, the text of the element
# it was handed, and the id of what holds that element (the captured page's slot).
cat > "$CF/told-builder.js" <<'BUILDER'
function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }
function screenShown(variant, element) {
  var log = window.top.DR_TOLD = window.top.DR_TOLD || [];
  log.push(variant.name + ":" + (element ? element.textContent + "@" + element.parentNode.id : "nothing"));
}
BUILDER
cat > "$CF/told-throw-builder.js" <<'BUILDER'
function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }
function screenShown(variant) { if (variant.key === "2") throw new Error("no partner list for " + variant.name); }
BUILDER
cat > "$CF/told-first-throw-builder.js" <<'BUILDER'
function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }
function screenShown(variant) { throw new Error("no partner list for " + variant.name); }
BUILDER
cat > "$CF/grow-builder.js" <<'BUILDER'
function buildScreen(variant) { var d = document.createElement("div"); d.textContent = variant.name; return d; }
function screenShown(variant, element) {
  if (element.querySelector(".grown")) return;
  var g = document.createElement("div"); g.className = "grown"; g.style.height = "300px"; element.append(g);
}
BUILDER
for b in told told-throw told-first-throw grow; do
  spec "$CF/$b.json" "$TWO" '{"builder": "'"$b"'-builder.js", "chrome": {"captured": "chrome.html", "from": "x", "slot": "#main", "width": 640}}'
  run "$CF/$b.json" "$CF/$b.html" >/dev/null
done
if [[ -x "$CHROME" ]]; then
  got="$(frame_probe "$CF/told.html" 1440 'said = (window.DR_TOLD || []).join(",") + ";";
  document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  document.dispatchEvent(new KeyboardEvent("keydown", {key: "1", bubbles: true}));
  document.dispatchEvent(new KeyboardEvent("keydown", {key: "ArrowRight", bubbles: true}));
  said += (window.DR_TOLD || []).join(",");')"
  check_eq "a captured page round's builder is told of the option shown at load, and of each option switched to, inside its frame (#1522)" \
    "Espresso:Espresso@main;Espresso:Espresso@main,Ink:Ink@main,Espresso:Espresso@main,Ink:Ink@main|" "$got"
  got="$(frame_probe "$CF/told-throw.html" 1440 'document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  said = document.querySelector(".dr-readout h2").textContent;')"
  check_eq "a captured page builder's screenShown throwing on a switch is said in the banner a plain round uses (#1522)" \
    "Ink|The builder's screenShown threw when Ink was shown: no partner list for Ink. Whatever it redraws after a switch did not happen, so the screen showing may not be this option's." "$got"
  got="$(frame_probe "$CF/told-first-throw.html" 1440 'said = "loaded";')"
  check_eq "and throwing for the option shown as its frame loads is said too, once (#1522)" \
    "loaded|The builder's screenShown threw when Espresso was shown: no partner list for Espresso. Whatever it redraws after a switch did not happen, so the screen showing may not be this option's." "$got"
  # A frame still loading has nothing to tell yet: the switch is quiet, and the frame's own load tells
  # the builder, once, while that option is still the one showing.
  got="$(frame_probe "$CF/told.html" 1440 'var f = document.querySelectorAll("#dr-stage iframe")[1];
  window.DR_TOLD = [];
  f.contentDocument.open();
  document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  said = document.querySelector(".dr-readout h2").textContent + ";" + window.DR_TOLD.join(",");
  f.srcdoc = f.srcdoc;
  setTimeout(function () { said += ";" + window.DR_TOLD.join(","); }, 300);')"
  check_eq "switching to a captured page option still loading tells its builder once it loads, and says nothing (#1522)" \
    "Ink;;Ink:Ink@main|" "$got"
  # And a frame loading while another option shows is not told it is showing.
  got="$(frame_probe "$CF/told.html" 1440 'var f = document.querySelectorAll("#dr-stage iframe")[1];
  window.DR_TOLD = [];
  f.srcdoc = f.srcdoc;
  setTimeout(function () { said = "reloaded hidden;" + window.DR_TOLD.join(","); }, 300);')"
  check_eq "a captured page option loading while hidden does not tell its builder it is shown (#1522)" \
    "reloaded hidden;|" "$got"
  # What the builder draws when it is told is inside the frame: the frame is sized after the call.
  got="$(frame_probe "$CF/grow.html" 1440 'function fits(f) {
    var h = f.getBoundingClientRect().height, p = Math.ceil(f.contentDocument.documentElement.getBoundingClientRect().height);
    return Math.abs(h - p) <= 1 ? "fits" : "frame " + h + " page " + p;
  }
  var all = document.querySelectorAll("#dr-stage iframe");
  said = fits(all[0]);
  document.dispatchEvent(new KeyboardEvent("keydown", {key: "2", bubbles: true}));
  said += "," + fits(all[1]);')"
  check_eq "a captured page option is sized after its builder is told, so what it draws then is not cut off (#1522)" \
    "fits,fits|" "$got"
else
  echo "SUITE-PART-UNMEASURED no browser at $CHROME, so telling a captured page round's builder which option shows was not tried"
fi

# --- the committed terminal example is what the tool produces today ---

TEX="$DIR/example-terminal"
python3 "$SCRIPT" "$TEX/spec.json" "$TMP/term-example-now.html" >/dev/null 2>&1
check_eq "the terminal example ships a committed page" "1" "$([ -s "$TEX/switcher.html" ] && echo 1 || echo 0)"
check_eq "regenerating the terminal example produces a page" "1" "$([ -s "$TMP/term-example-now.html" ] && echo 1 || echo 0)"
check_eq "the committed terminal example matches what the tool produces now" \
  "$(shasum "$TEX/switcher.html" 2>/dev/null | cut -d' ' -f1)x" \
  "$(shasum "$TMP/term-example-now.html" 2>/dev/null | cut -d' ' -f1)x"
check_eq "the committed terminal example's picker matches too" \
  "$(shasum "$TEX/switcher.picker.json" 2>/dev/null | cut -d' ' -f1)x" \
  "$(shasum "$TMP/term-example-now.picker.json" 2>/dev/null | cut -d' ' -f1)x"
check "the terminal example really asks for the terminal" '"screen": "terminal"' "$(cat "$TEX/spec.json" 2>/dev/null)"
if [[ -x "$CHROME" && -s "$TEX/switcher.html" ]]; then
  ex_dom="$(headless_dom --headless --disable-gpu --no-sandbox --virtual-time-budget=2000 \
    --dump-dom "file://$TEX/switcher.html" 2>/dev/null)"
  check "the terminal example draws a terminal" 'class="term-window' "$ex_dom"
  check_not "the terminal example's options differ and nothing threw" 'class="dr-sameness"' "$ex_dom"
fi

echo
echo "passed: $pass, failed: $fail"
# The runner parses this exact shape, so nothing else goes on this line.
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
