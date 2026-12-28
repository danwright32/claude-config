#!/usr/bin/env bash
# test-score-adapters.sh: the design match score's three platform adapters (claude-config#1364, #1414).
#
#   capture-web.mjs                      the web adapter: a Playwright screenshot of each frame of the
#                                        settled design and of the build's fixture route, plus checks
#   swiftui/DesignScoreTests/DesignScoreCapture.swift
#                                        the SwiftUI adapter: a snapshot test drawing the real view
#   capture-terminal.mjs                 the terminal adapter: a mod's own band, from its fixture, drawn
#                                        through the shared terminal in the design's window (section 3f)
#
# The web and terminal adapters' logic runs against a stand in browser wherever node does, CI included.
# The real runs need what only a Mac set up for the apps has (a Playwright package, Chrome, a Swift
# toolchain that can build XCTest, which the command line tools alone cannot, #1400), so each says
# so by name where that is missing, never a pass, on a SUITE-PART-UNMEASURED line the runner counts
# on the suite's line and names in its summary (L411, #1444): a fixture
# design and a fixture build drawn for real, scored at 100%, and then changed on purpose and scored
# below it (the negative control, L1).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# Where inline python imports a module of this folder (pngio, design_score), the folder is spelt
# from BASH_SOURCE at that step, never "$HERE": the waits sourced above run their condition in this
# shell, where it can set any name, so past that line the Slack drafts gate is sure of no variable.
# It could not find pngio through $HERE and refused the whole suite when a session ran it
# (claude-config#2668). test-slack-drafts-only-gate-scripts.sh judges this suite, so handing python
# "$HERE" for an import fails there.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL="$(cd "$HERE/.." && pwd)"
SCORE="$HERE/design_score.py"
ADAPTER="$HERE/capture-web.mjs"
SWIFT_HELPER="$HERE/swiftui/DesignScoreTests/DesignScoreCapture.swift"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed -n '1,30p' | sed 's/^/    /'; }
said() { grep -q -- "$1" "$2"; }
# A part this machine cannot measure: said on the one line the runner reads, which it counts on the
# suite's ok line, prints under it and names in its summary, so a run that measured less never reads
# as one that passed more (L411, L98, #1444). unmeasured_part <the sentence saying what, and why>
unmeasured_part() {
  echo "SUITE-PART-UNMEASURED $1"
}
. "$HERE/swift-xctest.sh"

# --- 1. the web adapter's logic, against a stand in browser -----------------------------------------
if command -v node >/dev/null 2>&1; then
  # The TAP reporter by name: node's default reporter differs by version and by whether the output is
  # a terminal (CI's node printed no "# pass" line at all), and its counts are what is read here. The
  # exit code is read as well, never the counts alone (L184).
  node --test --test-reporter=tap "$SKILL/score/tests/capture_web.test.mjs" "$SKILL/score/tests/capture_terminal.test.mjs" > "$T/node.out" 2>&1
  node_rc=$?
  n_pass="$(sed -n 's/^# pass \([0-9]*\)$/\1/p' "$T/node.out")"
  n_fail="$(sed -n 's/^# fail \([0-9]*\)$/\1/p' "$T/node.out")"
  if [ "$node_rc" -eq 0 ] && [ -n "$n_pass" ] && [ "${n_fail:-1}" = 0 ] && [ "$n_pass" -gt 0 ]; then
    pass=$((pass + n_pass))
  else
    bad "the web and terminal adapters' node tests (node $(node --version) exited $node_rc, passed ${n_pass:-none}, failed ${n_fail:-unknown})" "$(tail -n 30 "$T/node.out")"
  fi
else
  unmeasured_part "node is not on PATH, so the web and terminal adapters' logic was not tested"
fi

# --- 2. the frames both adapters draw come from the score's own reader --------------------------------
cat > "$T/design.html" <<'HTML'
<!doctype html>
<html><head><meta charset="utf-8"><title>Fixture design</title>
<style>
  html, body { margin: 0; background: #fff; font: 16px/1.4 Helvetica, Arial, sans-serif; }
  .band { height: 60px; background: #3c98da; }
  .card { margin: 12px; padding: 12px; background: #f6efe3; color: #1b1613; }
</style></head>
<body>
<script type="application/json" id="decision-map">{"decisions": [
  {"id": "D1", "decision": "The heading reads Team capacity", "requirement": "1"},
  {"id": "D2", "decision": "The band is sky", "requirement": "2", "verify": "picture"}]}</script>
<script type="application/json" id="design-frames">{"frames": [
  {"id": "f1", "title": "Wide", "width": 640, "height": 240},
  {"id": "f2", "title": "Narrow", "width": 320}]}</script>
<script>
  // The settled file's contract: designFrameDocument(id) gives a frame's whole document.
  // The build's contract: the page itself, opened with ?frame=<id>, draws that frame from the fixture.
  var STYLE = document.querySelector("style").outerHTML;
  function frameBody(id) {
    return '<div class="band"></div><div class="card"><h1>Team capacity</h1><p>' + id + '</p></div>';
  }
  function designFrameDocument(id) {
    return '<!doctype html><html><head><meta charset="utf-8">' + STYLE + '</head><body>' + frameBody(id) + '</body></html>';
  }
  var frame = new URLSearchParams(location.search).get("frame");
  if (frame) document.body.innerHTML = frameBody(frame);
</script>
</body></html>
HTML
printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function (doc) { var h = doc.querySelector('h1'); return h && h.textContent === 'Team capacity' ? {ok: true, detail: ''} : {ok: false, detail: 'the heading reads ' + (h ? h.textContent : 'nothing')}; }}];" > "$T/design.checks.js"
python3 "$SCORE" frames "$T/design.html" > "$T/frames.json" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && python3 -c 'import json,sys; f=json.load(open(sys.argv[1]))["frames"]; sys.exit(0 if [(x["id"], x["width"], x.get("height")) for x in f] == [("f1", 640, 240), ("f2", 320, None)] else 1)' "$T/frames.json"; then ok; else bad "design_score.py frames prints the design's frames as the score reads them (rc=$rc)" "$(cat "$T/frames.json")"; fi
printf '<!doctype html><p>no blocks</p>\n' > "$T/blockless.html"
python3 "$SCORE" frames "$T/blockless.html" > "$T/frames-none.out" 2>&1; rc=$?
if [ "$rc" -eq 2 ] && said "design-frames" "$T/frames-none.out"; then ok; else bad "frames of a design with no frames block is exit 2, naming the block (rc=$rc)" "$(cat "$T/frames-none.out")"; fi

# --- 3. the web adapter for real: a fixture design and build in Chrome, through Playwright ------------
PW="${DESIGN_SCORE_PLAYWRIGHT:-}"
if [ -z "$PW" ]; then
  # The shared install install-playwright.sh makes (claude-config#1385), where this Mac has one.
  shared="$HOME/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["root"])' "$HERE/shared-playwright.json")/node_modules/playwright"
  [ -f "$shared/package.json" ] && PW="$shared"
fi
if [ -z "$PW" ]; then
  # The Playwright the browser tools install with npx, where this Mac has one.
  for cand in "$HOME"/.npm/_npx/*/node_modules/playwright; do
    [ -f "$cand/package.json" ] && { PW="$cand"; break; }
  done
fi
# The Chrome the "chrome" channel draws in: the separate build every hidden Chrome runs, from the one
# lookup (claude-config#2191), never the Google Chrome Dan uses. Empty when there is none, which every
# section below says as unmeasured.
CHROME_APP="$(python3 "$HERE/headless_chrome.py" 2>/dev/null)" || CHROME_APP=""
APP="$T/app"
mkdir -p "$APP"
git init -q "$APP"
cp "$T/design.html" "$APP/built.html"
git -C "$APP" add built.html
git -C "$APP" -c user.name=t -c user.email=t@t commit -q -m fixture
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package (set DESIGN_SCORE_PLAYWRIGHT), node or Chrome here, so the web adapter was not run in a real browser"
else
  run_web() {  # run_web <out> <extra args...>
    local out="$1"; shift
    DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$T/design.html" --build "file://$APP/built.html" \
      --out "$out" --channel chrome --repo "$APP" "$@" > "$out.log" 2>&1
  }
  run_web "$T/web-match"; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$T/web-match.log"; then ok; else bad "a build drawing what the design draws scores 100% on both halves through the web adapter (rc=$rc)" "$(cat "$T/web-match.log")"; fi
  if python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); sys.exit(0 if c["platform"] == "web" and c["dirty"] is False and len(c["commit"]) == 40 and c["frames"][0]["designChecks"][0]["ok"] else 1)' "$T/web-match/capture.json" 2>/dev/null; then ok; else bad "its capture names the platform, the build's commit, a clean checkout and the design's own checks passing" "$(cat "$T/web-match/capture.json" 2>/dev/null)"; fi
  if python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import pngio; w,h,_=pngio.read_png(sys.argv[2]); sys.exit(0 if (w,h)==(640,240) else 1)' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$T/web-match/f1-design.png"; then ok; else bad "a frame declaring 640 by 240 is drawn at exactly that size"; fi
  # The card's blue channel 19 levels off (227 to 208), past the tolerance of 8.
  run_web "$T/web-off" --perturb ".card { background: #f6efd0 }"; rc=$?
  if [ "$rc" -eq 1 ] && said "not matched yet" "$T/web-off.log" && said "see f1-diff.png" "$T/web-off.log"; then ok; else bad "the same build with its card drawn 19 levels off scores below 100%, naming the frame (rc=$rc)" "$(cat "$T/web-off.log")"; fi
  run_web "$T/web-gone" --build "http://127.0.0.1:9/nothing"; rc=$?
  if [ "$rc" -eq 2 ] && said "could not be drawn" "$T/web-gone.log"; then ok; else bad "a build that cannot be loaded is no score, exit 2 (rc=$rc)" "$(cat "$T/web-gone.log")"; fi
  # A check that answers nothing measured nothing: no score, saying so, never a malformed entry.
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function () {}}];" > "$T/silent.checks.js"
  run_web "$T/web-silent" --checks "$T/silent.checks.js"; rc=$?
  if [ "$rc" -eq 2 ] && said "answered no {ok, detail}" "$T/web-silent.log"; then ok; else bad "a check that answers nothing is no score, said as such (rc=$rc)" "$(cat "$T/web-silent.log")"; fi
fi

# --- 3b. the whole chain: a settled file make-settled.py wrote, and an app drawing the same fixture ----
# The design side is make-settled.py's own output, drawn inside a captured chrome; the build is the same
# chrome page running the same builder from the same fixture, as an app's fixture preview would, picking
# its frame from ?frame=<id>. Scored at 100%, then with the build's heading changed (the decision fails).
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a settled file was not scored end to end"
else
  CH="$T/chain"
  mkdir -p "$CH"
  cat > "$CH/chrome.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>App</title>
<style>html, body { margin: 0; font: 16px/1.4 Helvetica, Arial, sans-serif; } header { height: 40px; background: #14213d; color: #fff; padding: 8px; } main { padding: 12px; }</style>
</head><body><header>App</header><main id="main"></main></body></html>
HTML
  cat > "$CH/builder.js" <<'JS'
function buildScreen(variant) {
  var box = document.createElement("div");
  var h = document.createElement("h1");
  h.textContent = window.HEADING || "Team capacity";
  var p = document.createElement("p");
  p.textContent = variant.day + ": " + window.DESIGN_FIXTURE.open[variant.day] + " calls open";
  box.append(h, p);
  return box;
}
JS
  printf '{"open": {"Tue": 42, "Wed": 17}}\n' > "$CH/fixture.json"
  cat > "$CH/settled.json" <<'JSON'
{"title": "Chain", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json",
 "chrome": {"captured": "chrome.html", "from": "the fixture app, 2026-10-19", "slot": "#main", "width": 600},
 "frames": [{"id": "f1", "title": "Tuesday", "width": 600, "height": 200, "variant": {"day": "Tue"}},
            {"id": "f2", "title": "Wednesday", "width": 600, "height": 200, "variant": {"day": "Wed"}}],
 "decisions": [{"id": "D1", "decision": "The heading reads Team capacity", "requirement": "1",
                "frames": ["f1", "f2"], "check": "the h1 reads Team capacity"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function (doc) { var h = doc.querySelector('h1'); return {ok: !!h && h.textContent === 'Team capacity', detail: h ? h.textContent : 'no heading'}; }}];" > "$CH/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$CH/settled.json" "$CH/settled.html" > "$CH/make.log" 2>&1 \
    || bad "make-settled.py writes the chain's settled design" "$(cat "$CH/make.log")"
  # The app: the same chrome, the same builder and fixture, the frame chosen by ?frame=<id>.
  build_app() {  # build_app <heading>
    python3 - "$CH" "$1" <<'PY'
import json, sys
ch, heading = sys.argv[1], sys.argv[2]
page = open(ch + "/chrome.html").read()
script = ("<script>window.DESIGN_FIXTURE = %s; window.HEADING = %s;</script><script>%s</script>"
          "<script>var V = {f1: {day: 'Tue'}, f2: {day: 'Wed'}}[new URLSearchParams(location.search).get('frame')];"
          "document.getElementById('main').replaceChildren(buildScreen(V));</script>"
          % (open(ch + "/fixture.json").read(), json.dumps(heading), open(ch + "/builder.js").read()))
open(ch + "/app/index.html", "w").write(page.replace("</body>", script + "</body>"))
PY
  }
  mkdir -p "$CH/app"
  build_app "Team capacity"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$CH/settled.html" --build "file://$CH/app/index.html" \
    --fixture "$CH/fixture.json" --out "$CH/match" --channel chrome --repo "$APP" > "$CH/match.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$CH/match.log"; then ok; else bad "a settled file make-settled.py wrote, against an app drawing the same fixture, scores 100% on both halves (rc=$rc)" "$(cat "$CH/match.log")"; fi
  build_app "Capacity"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$CH/settled.html" --build "file://$CH/app/index.html" \
    --fixture "$CH/fixture.json" --out "$CH/off" --channel chrome --repo "$APP" > "$CH/off.log" 2>&1; rc=$?
  if [ "$rc" -eq 1 ] && said "UNMET D1" "$CH/off.log" && said "Capacity" "$CH/off.log"; then ok; else bad "the same app with its heading changed fails the decision, naming what it found (rc=$rc)" "$(cat "$CH/off.log")"; fi
  # The same design written from a builder whose screenShown throws on f2 (claude-config#1539): its f2 is
  # drawn without whatever screenShown draws, so it is not the design, and the score says so by frame in
  # the builder's own words, as no score, though the app draws exactly the same pictures.
  { cat "$CH/builder.js"; printf '%s\n' 'function screenShown(variant) { if (variant.day === "Wed") throw new Error("no partner list for Wed"); }'; } > "$CH/builder-shown.js"
  sed 's/"builder.js"/"builder-shown.js"/' "$CH/settled.json" > "$CH/settled-shown.json"
  cp "$CH/settled.checks.js" "$CH/settled-shown.checks.js"
  python3 "$SKILL/make-settled.py" "$CH/settled-shown.json" "$CH/settled-shown.html" > "$CH/make-shown.log" 2>&1 \
    || bad "make-settled.py writes the design whose screenShown throws on f2" "$(cat "$CH/make-shown.log")"
  build_app "Team capacity"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$CH/settled-shown.html" --build "file://$CH/app/index.html" \
    --fixture "$CH/fixture.json" --out "$CH/shown" --channel chrome --repo "$APP" > "$CH/shown.log" 2>&1; rc=$?
  if [ "$rc" -eq 2 ] && said "frame f2" "$CH/shown.log" && said "screenShown threw (no partner list for Wed)" "$CH/shown.log" && ! said "frame f1:" "$CH/shown.log"; then ok; else bad "a settled frame whose builder's screenShown throws is no score, naming that frame and the builder's words (rc=$rc)" "$(cat "$CH/shown.log")"; fi
fi

# --- 3g. the chain for a design whose frames were captured from different pages (claude-config#1474) ----
# One settled file, its f1 drawn in a page captured in edit mode and its f2 in one captured in view mode,
# as Bidspoke's lead validation design was (bidspoke#2590). The app draws each frame in the
# matching mode and scores 100% on both halves; drawing f2 in edit mode instead takes f2's picture below
# 100% and leaves f1's whole, so each frame is scored against its own page and no other.
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a settled file of several captured pages was not scored end to end"
else
  MC="$T/multi"
  mkdir -p "$MC/app"
  cat > "$MC/edit.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>App</title>
<style>html, body { margin: 0; font: 16px/1.4 Helvetica, Arial, sans-serif; } header { height: 40px; background: #14213d; color: #fff; padding: 8px; } main { padding: 12px; }</style>
</head><body><header>Editing lead 7</header><main id="main"></main></body></html>
HTML
  cat > "$MC/view.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>App</title>
<style>html, body { margin: 0; font: 16px/1.4 Helvetica, Arial, sans-serif; } header { height: 64px; background: #2d6a4f; color: #fff; padding: 8px; } .card { margin: 24px; padding: 12px; background: #f6efe3; }</style>
</head><body><header>Lead 7</header><section class="card" id="card"></section></body></html>
HTML
  cat > "$MC/builder.js" <<'JS'
function buildScreen(variant) {
  var box = document.createElement("div");
  var h = document.createElement("h1");
  h.textContent = "Team capacity";
  var p = document.createElement("p");
  p.textContent = variant.day + ": " + window.DESIGN_FIXTURE.open[variant.day] + " calls open";
  box.append(h, p);
  return box;
}
JS
  printf '{"open": {"Tue": 42, "Wed": 17}}\n' > "$MC/fixture.json"
  cat > "$MC/settled.json" <<'JSON'
{"title": "Lead validation", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json",
 "chromes": [{"name": "edit", "captured": "edit.html", "from": "the fixture app, edit mode, 2026-10-22", "slot": "#main", "width": 600},
             {"name": "view", "captured": "view.html", "from": "the fixture app, view mode, 2026-10-22", "slot": "#card", "width": 600}],
 "frames": [{"id": "f1", "title": "The panel, editing", "chrome": "edit", "width": 600, "height": 200, "variant": {"day": "Tue"}},
            {"id": "f2", "title": "The card", "chrome": "view", "width": 600, "height": 240, "variant": {"day": "Wed"}}],
 "decisions": [{"id": "D1", "decision": "The heading reads Team capacity", "requirement": "1",
                "frames": ["f1", "f2"], "check": "the h1 reads Team capacity"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function (doc) { var h = doc.querySelector('h1'); return {ok: !!h && h.textContent === 'Team capacity', detail: h ? h.textContent : 'no heading'}; }}];" > "$MC/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$MC/settled.json" "$MC/settled.html" > "$MC/make.log" 2>&1 \
    || bad "make-settled.py writes a settled design of several captured pages" "$(cat "$MC/make.log")"
  # The app's fixture route: the frame picked by ?frame=<id> is drawn in the page its mode shows, f1 in
  # edit mode and f2 in view mode, or, given edit, f2 in edit mode too.
  multi_app() {  # multi_app <f2's mode: view or edit>
    python3 - "$MC" "$1" <<'PY'
import json, sys
mc, f2 = sys.argv[1], sys.argv[2]
pages = {"edit": [open(mc + "/edit.html").read(), "main"], "view": [open(mc + "/view.html").read(), "card"]}
safe = lambda v: json.dumps(v).replace("</", "<\\/")
page = ("<!doctype html><html><head><meta charset=\"utf-8\"></head><body>"
        "<script>window.DESIGN_FIXTURE = %s;</script><script>%s</script><script>"
        "var frame = new URLSearchParams(location.search).get('frame');"
        "var mode = {f1: 'edit', f2: %s}[frame], day = {f1: 'Tue', f2: 'Wed'}[frame], P = %s[mode];"
        "var doc = new DOMParser().parseFromString(P[0], 'text/html');"
        "document.head.replaceWith(document.importNode(doc.head, true));"
        "document.body.replaceWith(document.importNode(doc.body, true));"
        "document.getElementById(P[1]).replaceChildren(buildScreen({day: day}));"
        "</script></body></html>"
        % (open(mc + "/fixture.json").read(), open(mc + "/builder.js").read(), safe(f2), safe(pages)))
open(mc + "/app/index.html", "w").write(page)
PY
  }
  multi_app view
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$MC/settled.html" --build "file://$MC/app/index.html" \
    --fixture "$MC/fixture.json" --out "$MC/match" --channel chrome --repo "$APP" > "$MC/match.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$MC/match.log" && said "f1 .* wide in edit" "$MC/match.log" && said "f2 .* wide in view" "$MC/match.log"; then ok; else bad "a settled file of several captured pages, against an app drawing each frame in its own mode, scores 100% on both halves and names each frame's page (rc=$rc)" "$(cat "$MC/match.log")"; fi
  multi_app edit
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$MC/settled.html" --build "file://$MC/app/index.html" \
    --fixture "$MC/fixture.json" --out "$MC/off" --channel chrome --repo "$APP" > "$MC/off.log" 2>&1; rc=$?
  if [ "$rc" -eq 1 ] && python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); f={x["id"]: x for x in s["pictures"]["frames"]}; sys.exit(0 if f["f1"]["matched"] == f["f1"]["compared"] and f["f2"]["matched"] < f["f2"]["compared"] and f["f2"]["chrome"] == "view" else 1)' "$MC/off/score.json" 2>/dev/null; then ok; else bad "the same app drawing f2 in edit mode takes f2's picture below 100% and leaves f1's whole (rc=$rc)" "$(cat "$MC/off.log")"; fi
fi

# --- 3c. the same chain for a design with no product page around it (claude-config#1393) ---------------
# An email: make-settled.py draws each frame at its own width with nothing around it, the app's fixture
# route draws the email alone, and the score is 100% on both halves, the close gate's own reader of a
# score file holds it, and a changed heading fails the decision. Nothing reads the missing page as a
# stand in.
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a settled email was not scored end to end"
else
  EM="$T/email"
  mkdir -p "$EM/app"
  cat > "$EM/builder.js" <<'JS'
function buildScreen(variant) {
  var box = document.createElement("div");
  box.style.cssText = "width: 600px; padding: 16px; box-sizing: border-box; background: #f6efe3; font: 16px/1.4 Helvetica, Arial, sans-serif";
  var h = document.createElement("h1");
  h.textContent = window.HEADING || "Your invoice";
  var p = document.createElement("p");
  p.textContent = variant.who + " owes " + window.DESIGN_FIXTURE.owed[variant.who];
  box.append(h, p);
  return box;
}
JS
  printf '{"owed": {"Sam": "$120", "Ana": "$45"}}\n' > "$EM/fixture.json"
  cat > "$EM/settled.json" <<'JSON'
{"title": "Invoice email", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json", "screen": "email",
 "frames": [{"id": "f1", "title": "Sam", "width": 600, "height": 200, "variant": {"who": "Sam"}},
            {"id": "f2", "title": "Ana", "width": 600, "variant": {"who": "Ana"}}],
 "decisions": [{"id": "D1", "decision": "The heading reads Your invoice", "requirement": "1",
                "frames": ["f1", "f2"], "check": "the h1 reads Your invoice"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function (doc) { var h = doc.querySelector('h1'); return {ok: !!h && h.textContent === 'Your invoice', detail: h ? h.textContent : 'no heading'}; }}];" > "$EM/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$EM/settled.json" "$EM/settled.html" > "$EM/make.log" 2>&1 \
    || bad "make-settled.py writes a settled email" "$(cat "$EM/make.log")"
  # The app's fixture route: the email alone, as the app sends it, the frame chosen by ?frame=<id>.
  email_app() {  # email_app <heading>
    python3 - "$EM" "$1" <<'PY'
import json, sys
em, heading = sys.argv[1], sys.argv[2]
page = ("<!doctype html><html><head><meta charset=\"utf-8\"><style>html, body { margin: 0; }</style></head><body>"
        "<script>window.DESIGN_FIXTURE = %s; window.HEADING = %s;</script><script>%s</script>"
        "<script>var V = {f1: {who: 'Sam'}, f2: {who: 'Ana'}}[new URLSearchParams(location.search).get('frame')];"
        "document.body.append(buildScreen(V));</script></body></html>"
        % (open(em + "/fixture.json").read(), json.dumps(heading), open(em + "/builder.js").read()))
open(em + "/app/index.html", "w").write(page)
PY
  }
  email_app "Your invoice"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$EM/settled.html" --build "file://$EM/app/index.html" \
    --fixture "$EM/fixture.json" --out "$EM/match" --channel chrome --repo "$APP" > "$EM/match.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$EM/match.log" && said "an email, with no product page around it" "$EM/match.log"; then ok; else bad "a settled email, against an app drawing the same email alone, scores 100% on both halves and says it is an email (rc=$rc)" "$(cat "$EM/match.log")"; fi
  if python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import pngio; w,h,_=pngio.read_png(sys.argv[2]); sys.exit(0 if (w,h)==(600,200) else 1)' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$EM/match/f1-design.png" 2>/dev/null; then ok; else bad "an email frame declaring 600 by 200 is drawn at exactly that size"; fi
  python3 "$SCORE" show "$EM/match/score.json" > "$EM/show.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && python3 -B -c 'import json,sys; sys.path.insert(0, sys.argv[1]); import design_score; s=json.load(open(sys.argv[2])); v,p=design_score.verify_score(s); sys.exit(0 if v == "matched" and not p and s.get("kind") == "email" else 1)' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$EM/match/score.json"; then ok; else bad "the close gate's reader of a score file holds the email's score as matched (rc=$rc)" "$(cat "$EM/show.log")"; fi
  email_app "Invoice"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$EM/settled.html" --build "file://$EM/app/index.html" \
    --fixture "$EM/fixture.json" --out "$EM/off" --channel chrome --repo "$APP" > "$EM/off.log" 2>&1; rc=$?
  if [ "$rc" -eq 1 ] && said "UNMET D1" "$EM/off.log" && said "Invoice" "$EM/off.log"; then ok; else bad "the same email with its heading changed fails the decision, naming what it found (rc=$rc)" "$(cat "$EM/off.log")"; fi
fi

# --- 3d. a design drawn in the shared terminal, a Claude Code mod's screen (claude-config#1413) ---------
# make-settled.py draws each frame as the switcher draws the terminal, the web adapter draws the design's
# side at the frame's width and runs its checks on it, and the build's checks are filled in as a mod's own
# test would fill them. A capture made this way holds no picture of the build in the terminal's form
# (only capture-terminal.mjs makes one, section 3f), so the score is the decision half and a picture half
# said to be unmeasured: no score, which the close gate's reader holds as unmeasured, never as matched.
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a settled terminal design was not scored end to end"
else
  TM="$T/terminal"
  mkdir -p "$TM"
  cat > "$TM/builder.js" <<'JS'
function buildScreen(variant) {
  var T = Terminal;
  return T.screen({ title: "claude-config", width: variant.width, transcript: [T.user("keep going")],
                    band: [[T.amber("Work has more room"), "  ", window.DESIGN_FIXTURE.room]] });
}
JS
  printf '{"room": "5h 12%%, week 30%%"}\n' > "$TM/fixture.json"
  cat > "$TM/settled.json" <<'JSON'
{"title": "Account room band", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json", "screen": "terminal",
 "frames": [{"id": "t1", "title": "Laptop", "width": 640, "variant": {"width": 640}}],
 "decisions": [{"id": "D1", "decision": "The band leads with Work has more room", "requirement": "1",
                "frames": ["t1"], "check": "the band reads Work has more room"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['t1'], check: function (doc) { var b = doc.querySelector('.term-band'); return {ok: !!b && b.textContent.indexOf('Work has more room') === 0, detail: b ? b.textContent : 'no band'}; }}];" > "$TM/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$TM/settled.json" "$TM/settled.html" > "$TM/make.log" 2>&1 \
    || bad "make-settled.py writes a settled terminal design" "$(cat "$TM/make.log")"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$TM/settled.html" --out "$TM/cap" --design-only \
    --fixture "$TM/fixture.json" --channel chrome --repo "$APP" > "$TM/design.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && python3 -B -c 'import json,sys; sys.path.insert(0, sys.argv[1]); import pngio; w,_,_=pngio.read_png(sys.argv[2] + "/t1-design.png"); c=json.load(open(sys.argv[2] + "/capture.json")); sys.exit(0 if w == 640 and [(r["id"], r["ok"]) for r in c["frames"][0]["designChecks"]] == [("D1", True)] else 1)' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$TM/cap" 2>/dev/null; then ok; else bad "the web adapter draws a terminal frame at its own width and its check passes on the design (rc=$rc)" "$(cat "$TM/design.log"; cat "$TM/cap/capture.json" 2>/dev/null)"; fi
  # The build's side as a mod's own test would fill it: its checks, and no picture, since none can be taken.
  python3 -c 'import json,sys; p=sys.argv[1] + "/capture.json"; c=json.load(open(p)); [f.update(checks=[{"id": "D1", "ok": True, "detail": ""}]) for f in c["frames"]]; c["build"]="the account room mod"; json.dump(c, open(p, "w"))' "$TM/cap"
  python3 "$SCORE" score "$TM/cap" > "$TM/score.log" 2>&1; rc=$?
  if [ "$rc" -eq 2 ] && said "decisions  1 of 1 met (100%)" "$TM/score.log" && said "the picture half of a terminal design is unmeasured" "$TM/score.log" && said "the Claude Code terminal" "$TM/score.log"; then ok; else bad "a terminal design scores its decision half and says its picture half is unmeasured, no score (rc=$rc)" "$(cat "$TM/score.log")"; fi
  if python3 -B -c 'import json,sys; sys.path.insert(0, sys.argv[1]); import design_score; s=json.load(open(sys.argv[2])); v,p=design_score.verify_score(s); sys.exit(0 if v == "unmeasured" and not p and s.get("kind") == "terminal" else 1)' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$TM/cap/score.json"; then ok; else bad "the close gate's reader of a score file holds the terminal design's score as unmeasured" "$(cat "$TM/score.log")"; fi
fi

# --- 3f. the terminal adapter for real: a mod's own band against a settled terminal design (#1414) -----
# The design draws the status bar's band by hand in the shared terminal; the build is the status bar's
# own rows, recorded from its test harness (payload/mods/status-bar/tests/register.test.tsx, a failing
# PR, two unpushed commits and context at 74%, 2026-10-21), drawn by capture-terminal.mjs through mod-kit's
# composer and the same terminal. Matching, both halves are 100%; one character of the band changed is
# below 100% on the picture; a colour the terminal cannot draw is no score; and a check about the
# design's transcript, which is not the mod's, is never met on the build's behalf.
TERMINAL_ADAPTER="$HERE/capture-terminal.mjs"
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a mod's band was not scored against a terminal design"
else
  TB="$T/terminal-built"
  mkdir -p "$TB"
  cat > "$TB/builder.js" <<'JS'
function buildScreen(variant) {
  var T = Terminal;
  return T.screen({ title: "claude-config", width: variant.width,
                    transcript: [T.user("keep going"), "Merging #653 once its checks pass."],
                    band: [[T.amber("PR #636 checks failing"), T.dim(" | "), T.amber("2 unpushed commits")],
                           [T.amber("ctx 74% "), T.button("Compact")]] });
}
JS
  printf '{}\n' > "$TB/fixture.json"
  cat > "$TB/settled.json" <<'JSON'
{"title": "Status bar band", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json", "screen": "terminal",
 "frames": [{"id": "t1", "title": "Laptop", "width": 640, "variant": {"width": 640}}],
 "decisions": [{"id": "D1", "decision": "The band leads with the failing PR", "requirement": "1",
                "frames": ["t1"], "check": "the band's first line reads PR #636 checks failing | 2 unpushed commits"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['t1'], check: function (doc) { var l = doc.querySelector('.term-band .term-line'); return {ok: !!l && l.textContent === 'PR #636 checks failing | 2 unpushed commits', detail: l ? l.textContent : 'no band'}; }}];" > "$TB/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$TB/settled.json" "$TB/settled.html" > "$TB/make.log" 2>&1 \
    || bad "make-settled.py writes the status bar's settled terminal design" "$(cat "$TB/make.log")"
  # The mod's fixture: its rows exactly as recorded, and a copy with one character, or one colour, changed.
  mod_screen() {  # mod_screen <file> <unpushed count> <colour of the PR item>
    printf '{"format": "mod-screen", "version": 1, "mod": "status-bar", "provenBy": "payload/mods/status-bar/tests/register.test.tsx", "frames": [{"id": "t1", "band": [{"mod":"status-bar","id":"look","slot":"needs-a-look","lines":[[{"text":"PR #636 checks failing","color":"%s"},{"text":" | ","dim":true},{"text":"%s unpushed commits","color":"warning"}]]},{"mod":"status-bar","id":"compact","slot":"compact","lines":[[{"text":"ctx 74%% ","color":"warning"},{"button":"compact","label":"Compact","instead":[{"text":"type: ","dim":true},{"text":"/compact"}]}]]}]}]}\n' "$3" "$2" > "$1"
  }
  mod_screen "$TB/match.json" 2 warning
  mod_screen "$TB/off.json" 3 warning
  mod_screen "$TB/green.json" 2 success
  run_terminal() {  # run_terminal <out> <mod fixture> <extra args...>
    local out="$1" mod="$2"; shift 2
    DESIGN_SCORE_PLAYWRIGHT="$PW" node "$TERMINAL_ADAPTER" --design "$TB/settled.html" --mod "$mod" --out "$out" \
      --fixture "$TB/fixture.json" --channel chrome --repo "$APP" "$@" > "$out.log" 2>&1
  }
  run_terminal "$TB/match" "$TB/match.json"; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$TB/match.log" && said "pictures   100% of pixels match over 1 frame" "$TB/match.log" && said "only the band is the build's" "$TB/match.log"; then ok; else bad "the status bar's own band, drawn by the terminal adapter, scores 100% on both halves against the design drawing the same band (rc=$rc)" "$(cat "$TB/match.log")"; fi
  if python3 -B -c 'import json,sys; sys.path.insert(0, sys.argv[1]); import pngio; c=json.load(open(sys.argv[2] + "/capture.json")); w,_,_=pngio.read_png(sys.argv[2] + "/t1-built.png"); sys.exit(0 if c["platform"] == "terminal" and w == 640 and c["frames"][0]["checks"] == [{"id": "D1", "ok": True, "detail": "PR #636 checks failing | 2 unpushed commits"}] else 1)' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$TB/match" 2>/dev/null; then ok; else bad "its capture is the terminal's, the build pictured at the frame's 640, and the build's check read the mod's band" "$(cat "$TB/match/capture.json" 2>/dev/null)"; fi
  run_terminal "$TB/off" "$TB/off.json"; rc=$?
  if [ "$rc" -eq 1 ] && said "not matched yet" "$TB/off.log" && said "see t1-diff.png" "$TB/off.log" && ! grep -q "pictures   100%" "$TB/off.log"; then ok; else bad "the same band with one character changed (3 unpushed commits) scores below 100% on the picture, naming the frame (rc=$rc)" "$(cat "$TB/off.log")"; fi
  run_terminal "$TB/green" "$TB/green.json"; rc=$?
  if [ "$rc" -eq 2 ] && said "could not be drawn in the shared terminal" "$TB/green.log" && said '"success"' "$TB/green.log"; then ok; else bad "a band in a colour the shared terminal cannot draw is no score, naming the colour (rc=$rc)" "$(cat "$TB/green.log")"; fi
  # The built side's frame report is read through the settled file's designFrameTrouble, as the design
  # side and the settled page read it (claude-config#1581): before, its own reader worded a builder throw
  # differently and never read a screenShown throw, which was scored as a whole frame. This design draws
  # whole with its own band and throws only once the mod's band is in it: its builder on 3 unpushed
  # commits, its screenShown on 4.
  mkdir -p "$TB/thrown"
  sed '$d' "$TB/builder.js" | sed 's/  return T.screen(/  var n = T.screen(/' > "$TB/thrown/builder.js"
  cat >> "$TB/thrown/builder.js" <<'JS'
  if (n.textContent.indexOf("3 unpushed commits") >= 0) throw new Error("no room for 3 unpushed commits");
  return n;
}
function screenShown(variant, el) {
  if (el && el.textContent.indexOf("4 unpushed commits") >= 0) throw new Error("no room for 4 unpushed commits");
}
JS
  cp "$TB/fixture.json" "$TB/settled.json" "$TB/thrown/"
  cp "$TB/settled.checks.js" "$TB/thrown/settled.checks.js"
  mod_screen "$TB/four.json" 4 warning
  if python3 "$SKILL/make-settled.py" "$TB/thrown/settled.json" "$TB/thrown/settled.html" > "$TB/thrown/make.log" 2>&1; then
    for case in off:"its builder threw (no room for 3 unpushed commits), so nothing of the round is drawn in it" \
                four:"its builder's screenShown threw (no room for 4 unpushed commits), so whatever that draws once the frame is shown is missing from it"; do
      name="${case%%:*}" words="${case#*:}"
      DESIGN_SCORE_PLAYWRIGHT="$PW" node "$TERMINAL_ADAPTER" --design "$TB/thrown/settled.html" --mod "$TB/$name.json" \
        --out "$TB/thrown/$name" --fixture "$TB/fixture.json" --channel chrome --repo "$APP" > "$TB/thrown/$name.log" 2>&1; rc=$?
      if [ "$rc" -eq 2 ] && python3 -c 'import json,sys; f=json.load(open(sys.argv[1] + "/capture.json"))["frames"][0]; sys.exit(0 if f.get("builtError") == "the design'"'"'s frame with the mod'"'"'s band put in it is not drawn whole: " + sys.argv[2] and not f.get("designError") else 1)' "$TB/thrown/$name" "$words"; then ok; else bad "a built side ($name.json) whose band makes the design's code throw is no score, in the settled page's own words (rc=$rc)" "$(cat "$TB/thrown/$name.log"; cat "$TB/thrown/$name/capture.json" 2>/dev/null)"; fi
    done
  else
    bad "make-settled.py writes a terminal design that throws only on the mod's band" "$(cat "$TB/thrown/make.log")"
  fi
  # A check about the transcript, which is the design's and not the mod's, passes on the design and is
  # never met on the build: the build's checks read the band alone.
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['t1'], check: function (doc) { var b = doc.querySelector('.term-body'); var ok = !!b && b.textContent.indexOf('Merging #653') >= 0; return {ok: ok, detail: ok ? 'the transcript is there' : 'no transcript'}; }}];" > "$TB/transcript.checks.js"
  run_terminal "$TB/transcript" "$TB/match.json" --checks "$TB/transcript.checks.js"; rc=$?
  if [ "$rc" -eq 1 ] && said "UNMET D1" "$TB/transcript.log" && said "no transcript" "$TB/transcript.log"; then ok; else bad "a check reading the design's transcript is unmet on the build, which draws the band alone (rc=$rc)" "$(cat "$TB/transcript.log")"; fi
fi

# --- 3e. a built page whose content security policy refuses inline scripts (claude-config#1411) --------
# PET's built pages are served with script-src 'self', which refused the checks when they were added as
# an inline script tag: every check threw and the score was no score. The same build is served here by a
# small local server three ways: the policy as a header, the policy as a meta tag, and a stricter policy
# (style-src 'self' too) under which the page carries an inline style the policy refuses. The first two
# must score 100%. The third must ALSO score 100%, because a real browser never draws that refused style:
# the scoring browser keeps the page's own policy rather than switching it off, so it draws what ships.
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a build under a content security policy was not scored"
else
  CS="$T/csp"
  mkdir -p "$CS/site/header" "$CS/site/meta" "$CS/site/strict"
  # The design's own style, as a file the strict policy allows, and inline for the other two.
  sed -n '/<style>/,/<\/style>/p' "$T/design.html" | sed '1d;$d' > "$CS/site/strict/style.css"
  STYLE_BLOCK="$(sed -n '/<style>/,/<\/style>/p' "$T/design.html")"
  # The frame drawn from ?frame=<id> by a script from the page's own origin, which script-src 'self' allows.
  cat > "$CS/site/draw.js" <<'JS'
var frame = new URLSearchParams(location.search).get("frame");
var red = document.documentElement.hasAttribute("data-refused-style") ? ' style="color: #ff0000"' : "";
document.body.innerHTML = '<div class="band"></div><div class="card"><h1' + red + '>Team capacity</h1><p>' + frame + '</p></div>';
JS
  printf '<!doctype html>\n<html><head><meta charset="utf-8">%s</head><body><script src="/draw.js"></script></body></html>\n' "$STYLE_BLOCK" > "$CS/site/header/built.html"
  printf '<!doctype html>\n<html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="script-src '"'"'self'"'"'">%s</head><body><script src="/draw.js"></script></body></html>\n' "$STYLE_BLOCK" > "$CS/site/meta/built.html"
  printf '<!doctype html>\n<html data-refused-style><head><meta charset="utf-8"><link rel="stylesheet" href="/strict/style.css"></head><body><script src="/draw.js"></script></body></html>\n' > "$CS/site/strict/built.html"
  cat > "$CS/serve.py" <<'PY'
import http.server, os, sys
root, port_file = sys.argv[1], sys.argv[2]
POLICY = {"/header/": "script-src 'self'", "/strict/": "script-src 'self'; style-src 'self'"}
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=root, **k)
    def end_headers(self):
        for prefix, policy in POLICY.items():
            if self.path.startswith(prefix): self.send_header("Content-Security-Policy", policy)
        super().end_headers()
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(port_file + ".tmp", "w") as f: f.write(str(s.server_address[1]))
os.rename(port_file + ".tmp", port_file)
s.serve_forever()
PY
  python3 "$CS/serve.py" "$CS/site" "$CS/port" > "$CS/serve.log" 2>&1 &
  CSP_SERVER=$!
  trap 'kill "$CSP_SERVER" 2>/dev/null; rm -rf "$T"' EXIT
  # Waited on as a condition, the port file appearing, bounded by the hang ceiling (L290, #1679).
  hang_wait '[ -s "$CS/port" ] || ! kill -0 "$CSP_SERVER" 2>/dev/null' 0.05
  if [ ! -s "$CS/port" ]; then
    bad "the local server for the content security policy builds starts" "$(cat "$CS/serve.log")"
  else
    BASE="http://127.0.0.1:$(cat "$CS/port")"
    curl -s -D - -o /dev/null "$BASE/header/built.html" > "$CS/header.headers" 2>&1
    if grep -qi "^content-security-policy: script-src 'self'" "$CS/header.headers"; then ok; else bad "the server sends the build its script-src 'self' policy, or nothing below measures it" "$(cat "$CS/header.headers")"; fi
    for how in header meta strict; do
      DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$T/design.html" --build "$BASE/$how/built.html" \
        --out "$CS/$how" --channel chrome --repo "$APP" > "$CS/$how.log" 2>&1; rc=$?
      case "$how" in
        header) what="a build served with a script-src 'self' header, which refuses inline scripts, has its checks run and scores 100%" ;;
        meta) what="a build carrying script-src 'self' in a meta tag has its checks run and scores 100%" ;;
        strict) what="a build whose policy refuses its own inline red heading is drawn as a browser draws it, without the red, and scores 100%" ;;
      esac
      if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$CS/$how.log"; then ok; else bad "$what (rc=$rc)" "$(cat "$CS/$how.log")"; fi
    done
  fi
  kill "$CSP_SERVER" 2>/dev/null
  wait "$CSP_SERVER" 2>/dev/null
fi

# --- 4. the SwiftUI adapter for real: the real view drawn by a snapshot test ---------------------------
# Each cause stands down with its own sentence (L11). Whether the toolchain can build XCTest is not
# guessed here: the swift test below is the probe, and swift_xctest_run says unmeasured only when
# that attempt showed the XCTest module missing (claude-config#1400).
if [ "$(uname -s)" != Darwin ]; then
  unmeasured_part "SwiftUI is only on macOS and this is $(uname -s), so the SwiftUI adapter was not run"
elif ! command -v swift >/dev/null 2>&1; then
  unmeasured_part "no Swift toolchain on PATH, so the SwiftUI adapter was not run"
elif [ -z "$PW" ] || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package or Chrome here to draw the design's side, so the SwiftUI adapter was not run"
else
  PKG="$T/swift"
  mkdir -p "$PKG/Sources/DesignScore" "$PKG/Tests/DesignScoreTests"
  cp "$SWIFT_HELPER" "$PKG/Sources/DesignScore/"
  cat > "$PKG/Package.swift" <<'SWIFT'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "DesignScoreProof", platforms: [.macOS(.v14)],
  targets: [.target(name: "DesignScore"), .testTarget(name: "DesignScoreTests", dependencies: ["DesignScore"])])
SWIFT
  # The snapshot tests. Two fill a capture each: the view as designed, and one drawn 15 levels off.
  # One pictures a card with a shadow over the controls AppKit draws, through the shared capture and
  # in a window of the test's own, for the comparison below, and one pictures flat colors whose
  # values the comparison below holds as numbers (claude-config#5278). The rest judge their own
  # pictures, each against the case its name gives.
  cat > "$PKG/Tests/DesignScoreTests/ProofTests.swift" <<'SWIFT'
import AppKit
@testable import DesignScore
import SwiftUI
import XCTest

/// A card with a shadow, holding the controls AppKit draws for SwiftUI: a typed field, a switch, a
/// slider and the default button. The foot of its frame is left bare.
struct PanelView: View {
    @State private var name = "Avery Quinn"
    @State private var keep = true
    @State private var level = 0.4
    var body: some View {
        ZStack {
            Color(.sRGB, red: 0.94, green: 0.91, blue: 0.89).padding(.bottom, 24)
            VStack(alignment: .leading, spacing: 10) {
                Text("Delete this draft").font(.headline)
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                Toggle("Keep a copy", isOn: $keep).toggleStyle(.switch)
                Slider(value: $level)
                HStack {
                    Spacer()
                    Button("Cancel") {}
                    Button("Delete") {}.buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(width: 260)
            .background(Color(.sRGB, red: 0.98, green: 0.96, blue: 0.94))
            .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
        }
    }
}

@MainActor final class Ticker: ObservableObject {
    @Published var ticks = 0
}

/// The count of ticks, so no two ticks draw the same picture.
struct CountingView: View {
    @ObservedObject var ticker: Ticker
    var body: some View {
        Text(String(ticker.ticks)).font(.system(size: 20))
    }
}

/// The color every view below ends on. A display shows it as set, which it does not every pure primary.
let settled = Color(.sRGB, red: 0.2, green: 0.5, blue: 0.9)
let settledLevels = [51, 128, 230, 255]

/// Another color at each of its first ten ticks, and from the tenth the color it ends on.
struct SettlingView: View {
    @ObservedObject var ticker: Ticker
    var body: some View {
        ticker.ticks < 10 ? Color(.sRGB, red: Double(ticker.ticks) / 10, green: 0, blue: 0) : settled
    }
}

/// Three views that reach their look by an animation started as they appear.
struct FadeIn: View {
    let animation: Animation
    @State private var on = false
    var body: some View {
        settled.opacity(on ? 1 : 0).onAppear { withAnimation(animation) { on = true } }
    }
}

struct SpringIn: View {
    @State private var on = false
    var body: some View {
        settled.offset(y: on ? 0 : 40).onAppear { withAnimation(.spring()) { on = true } }
    }
}

struct ScaleIn: View {
    @State private var on = false
    var body: some View {
        settled.scaleEffect(on ? 1 : 0.2).animation(.easeOut(duration: 0.25), value: on).onAppear { on = true }
    }
}

/// A head, a body and a foot, each its own flat color, as tall as it is told to be.
struct TallView: View {
    let height: CGFloat
    static let head = [230, 26, 26, 255], middle = [26, 153, 51, 255], foot = [26, 51, 230, 255]
    var body: some View {
        VStack(spacing: 0) {
            Color(.sRGB, red: 230 / 255, green: 26 / 255, blue: 26 / 255).frame(height: 100)
            Color(.sRGB, red: 26 / 255, green: 153 / 255, blue: 51 / 255).frame(height: height - 200)
            Color(.sRGB, red: 26 / 255, green: 51 / 255, blue: 230 / 255).frame(height: 100)
        }
    }
}

/// Three flat colors at places a reader can name: a block in the top left corner over two halves.
struct KnownView: View {
    var body: some View {
        HStack(spacing: 0) {
            Color(.sRGB, red: 51 / 255, green: 128 / 255, blue: 230 / 255)
            Color(.sRGB, red: 230 / 255, green: 204 / 255, blue: 51 / 255)
        }
        .overlay(alignment: .topLeading) {
            Color(.sRGB, red: 102 / 255, green: 51 / 255, blue: 153 / 255).frame(width: 10, height: 10)
        }
    }
}

/// A picture the capture wrote, read back.
struct Pictured {
    let width: Int, height: Int, bytes: [UInt8]
    /// The levels of the pixel `x` across and `y` down from the top left.
    subscript(x: Int, y: Int) -> [Int] {
        let at = (y * width + x) * 4
        return bytes[at..<(at + 4)].map { Int($0) }
    }
}

/// `view` as the shared capture pictures it at `width` by `height`.
@MainActor func pictured(_ view: some View, width: Int, height: Int) throws -> Pictured {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("design-score-proof-\(UUID().uuidString).png")
    defer { if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: file) } }
    try measured { try DesignScoreCapture.render(AnyView(view), width: width, height: height, to: file) }
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let data = context.data else {
        throw CocoaError(.fileReadCorruptFile)
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let count = image.width * image.height * 4
    return Pictured(width: image.width, height: image.height,
                    bytes: Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: count)))
}

/// Whether two pixels are the same to within `levels`: by default the rounding of a color's trip
/// through the display's colors and back.
func near(_ a: [Int], _ b: [Int], within levels: Int = 2) -> Bool {
    zip(a, b).allSatisfy { abs($0 - $1) <= levels }
}

/// Fails unless `pixel` is the color the views above end on.
func assertSettled(_ pixel: [Int], _ what: String = "the pixel", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(near(pixel, settledLevels), "\(what) is pictured \(pixel), and the view ends on \(settledLevels)", file: file, line: line)
}

/// What this Mac's display shows of an sRGB color, as sRGB: the color taken to the display's own
/// colors at eight bits a channel, as a window holds it, and back. Nil where the Mac has no display.
@MainActor func asTheDisplayShows(_ levels: [UInt8]) -> [Int]? {
    func onePixel(in space: CGColorSpace, holding image: CGImage?, or fill: [UInt8]) -> CGContext? {
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        if let image {
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        } else {
            for channel in 0..<4 { data[channel] = fill[channel] }
        }
        return context
    }
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let display = NSScreen.screens.first?.colorSpace?.cgColorSpace,
          let set = onePixel(in: srgb, holding: nil, or: levels + [255])?.makeImage(),
          let shown = onePixel(in: display, holding: set, or: [])?.makeImage(),
          let back = onePixel(in: srgb, holding: shown, or: []),
          let data = back.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    return (0..<4).map { Int(data[$0]) }
}

/// The reference's window. AppKit draws a window's controls as the front window of the app in use
/// when the window answers yes to these two, which no header declares.
final class FrontReference: NSWindow {
    @objc(hasKeyAppearance) func looksKey() -> Bool { true }
    @objc(hasMainAppearance) func looksMain() -> Bool { true }
}

/// The window server's picture of `view` in a clear window of this test's own making, at the scale
/// the window is drawn at: what a screenshot of the window holds. It shares no code with the
/// capture and asks the window server the same way, so it holds the capture's own steps (its
/// pieces, its scaling, its colors, its file) to the window, and cannot see a fault of the asking.
/// Nil where the window server hands this process no picture, or this macOS has no call to ask it with.
@MainActor func windowPicture(of view: some View, width: Int, height: Int, front: Bool) -> CGImage? {
    let rect = NSRect(x: 0, y: 0, width: width, height: height)
    let window: NSWindow = front
        ? FrontReference(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        : NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = NSHostingView(rootView: view.frame(width: CGFloat(width), height: CGFloat(height)))
    window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
    window.orderBack(nil)
    defer { window.close() }
    // By name, so this compiles whatever macOS the package is built for.
    typealias Picture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
    let picture = unsafeBitCast(symbol, to: Picture.self)
    let options = CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue
    var last: (image: CGImage, bytes: Data)?
    for _ in 0..<120 {
        window.displayIfNeeded()
        CATransaction.flush()
        guard let image = picture(.null, CGWindowListOption.optionIncludingWindow.rawValue,
                                  CGWindowID(window.windowNumber), options)?.takeRetainedValue(),
              let bytes = image.dataProvider?.data as Data? else { return nil }
        if bytes == last?.bytes { return image }
        last = (image, bytes)
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 60))
    }
    return last?.image
}

/// Writes a picture as it is, pixel for pixel, in sRGB.
func writeInSRGB(_ image: CGImage, to url: URL) throws {
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let out = context.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(dest, out, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

enum PlainPicture: String {
    case whole, broken

    var image: CGImage {
        let (wide, high) = self == .whole ? (200, 120) : (182, 110)
        return CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }
}

@MainActor func giveNoWholeMultiple(plain: PlainPicture) {
    DesignScoreCapture.plainHandedBack = { _ in plain.image }
    DesignScoreCapture.handedBack = { $0.cropping(to: CGRect(x: 0, y: 0, width: $0.width - 1, height: $0.height - 1))! }
}

@MainActor func puttingBackWhatIsReplaced<T>(_ work: () throws -> T) rethrows -> T {
    let (plain, handedBack) = (DesignScoreCapture.plainHandedBack, DesignScoreCapture.handedBack)
    defer { (DesignScoreCapture.plainHandedBack, DesignScoreCapture.handedBack) = (plain, handedBack) }
    return try work()
}

@MainActor func standDown(_ why: String) throws -> Never {
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_WINDOW"] {
        try why.write(toFile: folder + "/display.txt", atomically: true, encoding: .utf8)
    }
    throw XCTSkip(why)
}

@MainActor func measured<T>(_ work: () throws -> T) throws -> T {
    do {
        return try work()
    } catch DesignScoreCaptureError.displayScale(let why) {
        try standDown(why)
    }
}

final class ProofTests: XCTestCase {
    override func setUp() {
        guard let plain = ProcessInfo.processInfo.environment["PROOF_PLAIN_WINDOW"].flatMap(PlainPicture.init) else { return }
        MainActor.assumeIsolated { giveNoWholeMultiple(plain: plain) }
    }

    /// Where the window server hands this process no picture of its own window, the capture has
    /// nothing to draw with. That is the machine's state and no fault of the adapter, so the test
    /// stands down and says what it saw in the folder the suite reads. A macOS with no call to ask
    /// the window server with is the adapter's to answer for, so there the test fails.
    @MainActor func needWindowPictures() throws {
        guard dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") != nil else {
            throw DesignScoreCaptureError.render("this macOS has no CGWindowListCreateImage, the call the capture pictures a window with")
        }
        if windowPicture(of: Color.white, width: 8, height: 8, front: false) != nil { return }
        let why = "macOS has the call that pictures a window, and the window server handed the test no picture of its own window. Why was not measured: a test run outside a logged in session is one cause to rule out"
        if let folder = ProcessInfo.processInfo.environment["CAPTURE_WINDOW"] {
            try why.write(toFile: folder + "/unmeasured.txt", atomically: true, encoding: .utf8)
        }
        throw XCTSkip(why)
    }

    @MainActor func draw(_ folder: String, sky: Double) throws {
        try needWindowPictures()
        try measured {
            try DesignScoreCapture.capture(
                folder: URL(fileURLWithPath: ProcessInfo.processInfo.environment[folder]!),
                build: "BandsView", commit: String(repeating: "c", count: 40), dirty: false,
                view: { _ in AnyView(VStack(spacing: 0) {
                    Color(.sRGB, red: sky / 255, green: 152 / 255, blue: 218 / 255).frame(height: 40)
                    Color(.sRGB, red: 246 / 255, green: 239 / 255, blue: 227 / 255).frame(height: 40)
                }) },
                checks: { _ in [DesignScoreCheck("D1", ok: true)] })
        }
    }
    @MainActor func testAsDesigned() throws { try draw("CAPTURE_MATCH", sky: 60) }
    @MainActor func testOffByFifteen() throws { try draw("CAPTURE_OFF", sky: 75) }

    @MainActor func testTheCaptureAndAWindowOfTheSameView() throws {
        try needWindowPictures()
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CAPTURE_WINDOW"]!)
        // The one frame of this capture. Its design picture only says what size to draw at.
        let (width, height) = (360, 260)
        let blank = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        try writeInSRGB(try XCTUnwrap(blank?.makeImage()), to: folder.appendingPathComponent("panel-design.png"))
        try Data(#"{"format": "design-capture", "version": 1, "frames": [{"id": "panel", "designImage": "panel-design.png"}]}"#.utf8)
            .write(to: folder.appendingPathComponent("capture.json"))
        try measured {
            try DesignScoreCapture.capture(
                folder: folder, build: "PanelView", commit: String(repeating: "c", count: 40), dirty: false,
                view: { _ in AnyView(PanelView()) }, checks: { _ in [] })
        }
        let window = try XCTUnwrap(windowPicture(of: PanelView(), width: width, height: height, front: true))
        try writeInSRGB(window, to: folder.appendingPathComponent("panel-window.png"))
        let dimmed = try XCTUnwrap(windowPicture(of: PanelView(), width: width, height: height, front: false))
        try writeInSRGB(dimmed, to: folder.appendingPathComponent("panel-dimmed.png"))
    }

    @MainActor func testAViewThatNeverStopsChangingIsPicturedWhenTheWaitRunsOut() throws {
        try needWindowPictures()
        let ticker = Ticker()
        let timer = Timer(timeInterval: 0.002, repeats: true) { _ in MainActor.assumeIsolated { ticker.ticks += 1 } }
        RunLoop.current.add(timer, forMode: .default)
        defer { timer.invalidate() }
        let ceiling = DesignScoreCapture.settleCeiling
        DesignScoreCapture.settleCeiling = 0.25
        defer { DesignScoreCapture.settleCeiling = ceiling }
        let started = ProcessInfo.processInfo.systemUptime
        let picture = try pictured(CountingView(ticker: ticker), width: 60, height: 40)
        let waited = ProcessInfo.processInfo.systemUptime - started
        XCTAssertGreaterThanOrEqual(waited, 0.25, "pictured before the wait ran out, so two readings of a changing view were taken for the same")
        XCTAssertLessThan(waited, ceiling, "the wait set here is the one that ran out")
        XCTAssertEqual([picture.width, picture.height], [60, 40])
    }

    @MainActor func testKnownColorsLandWhereTheViewPutsThem() throws {
        try needWindowPictures()
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CAPTURE_WINDOW"]!)
        try measured { try DesignScoreCapture.render(AnyView(KnownView()), width: 40, height: 30, to: folder.appendingPathComponent("known-built.png")) }
    }

    @MainActor func refusal(plain: PlainPicture) throws -> Error? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("design-score-refused-\(UUID().uuidString).png")
        var thrown: Error?
        do {
            try puttingBackWhatIsReplaced {
                giveNoWholeMultiple(plain: plain)
                try DesignScoreCapture.render(AnyView(settled), width: 40, height: 30, to: file)
            }
        } catch {
            thrown = error
        }
        if FileManager.default.fileExists(atPath: file.path) {
            XCTFail("a picture of no whole multiple was written")
            try FileManager.default.removeItem(at: file)
        }
        return thrown
    }

    @MainActor func testADisplayThatPicturesAPlainWindowAtNoWholeMultipleIsTheReasonGiven() throws {
        try needWindowPictures()
        let refused = try refusal(plain: .broken)
        guard case DesignScoreCaptureError.displayScale(let why)? = refused else {
            return XCTFail("a picture of no whole multiple beside a plain window of none threw \(String(describing: refused))")
        }
        XCTAssertTrue(why.contains("no whole multiple of the 40 by 30 points it shows"), why)
        XCTAssertTrue(why.hasSuffix("a plain window of 100 by 60 points pictured 182 by 110 pixels"), why)
    }

    @MainActor func testTheSamePictureBesideAPlainWindowOfAWholeMultipleIsTheCapturesFault() throws {
        try needWindowPictures()
        let refused = try refusal(plain: .whole)
        guard case DesignScoreCaptureError.render(let why)? = refused else {
            return XCTFail("a picture of no whole multiple beside a plain window of one threw \(String(describing: refused))")
        }
        XCTAssertTrue(why.contains("no whole multiple of the 40 by 30 points it shows"), why)
        XCTAssertTrue(why.hasSuffix("a plain window of 100 by 60 points pictured 200 by 120 pixels"), why)
    }

    @MainActor func testTheRealPlainWindowIsPicturedAtAWholeMultiple() throws {
        try needWindowPictures()
        let before = NSApplication.shared.windows.filter(\.isVisible).count
        let plain = try puttingBackWhatIsReplaced {
            DesignScoreCapture.plainHandedBack = { $0 }
            return try DesignScoreCapture.plainWindow()
        }
        XCTAssertLessThanOrEqual(NSApplication.shared.windows.filter(\.isVisible).count, before, "the plain window is left open")
        if plain.isWholeMultiple { return }
        let own = try XCTUnwrap(windowPicture(of: Color.white, width: 100, height: 60, front: false))
        if own.width % 100 == 0, own.height * 100 == own.width * 60 {
            return XCTFail("\(plain.words), and this test's own window of 100 by 60 points \(own.width) by \(own.height)")
        }
        try standDown("\(plain.words), with \(DesignScoreDisplay.words(DesignScoreDisplay.attached()))")
    }

    @MainActor func testAFadeStartedAsTheViewAppearsIsPicturedAtItsEnd() throws {
        try needWindowPictures()
        let picture = try pictured(FadeIn(animation: .linear(duration: 0.3)), width: 60, height: 40)
        assertSettled(picture[30, 20])
    }

    @MainActor func testAFadeThatWaitsBeforeItStartsIsPicturedAtItsEnd() throws {
        try needWindowPictures()
        let picture = try pictured(FadeIn(animation: .easeIn(duration: 3).delay(0.5)), width: 60, height: 40)
        assertSettled(picture[30, 20])
    }

    @MainActor func testASpringStartedAsTheViewAppearsIsPicturedAtItsEnd() throws {
        try needWindowPictures()
        let picture = try pictured(SpringIn(), width: 60, height: 40)
        assertSettled(picture[30, 1], "the top row, which the view covers only once it has come to rest,")
        assertSettled(picture[30, 38])
    }

    @MainActor func testAScaleStartedAsTheViewAppearsIsPicturedAtItsEnd() throws {
        try needWindowPictures()
        let picture = try pictured(ScaleIn(), width: 60, height: 40)
        assertSettled(picture[1, 1], "a corner, which the view covers only at its full size,")
        assertSettled(picture[30, 20])
    }

    @MainActor func testAViewThatChangesAndThenStopsIsPicturedOnceItHasStopped() throws {
        try needWindowPictures()
        let ticker = Ticker()
        let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
            MainActor.assumeIsolated {
                ticker.ticks += 1
                if ticker.ticks == 10 { timer.invalidate() }
            }
        }
        RunLoop.current.add(timer, forMode: .default)
        defer { timer.invalidate() }
        let picture = try pictured(SettlingView(ticker: ticker), width: 60, height: 40)
        XCTAssertEqual(ticker.ticks, 10)
        assertSettled(picture[30, 20])
    }

    @MainActor func testAFrameLongerThanOnePictureOfAWindowIsDrawnWhole() throws {
        try needWindowPictures()
        let picture = try pictured(TallView(height: 9000), width: 400, height: 9000)
        XCTAssertEqual([picture.width, picture.height], [400, 9000])
        XCTAssertTrue(near(picture[200, 50], TallView.head), "the head is pictured \(picture[200, 50])")
        XCTAssertTrue(near(picture[200, 4500], TallView.middle), "the middle is pictured \(picture[200, 4500])")
        XCTAssertTrue(near(picture[200, 8950], TallView.foot), "the foot is pictured \(picture[200, 8950])")
    }

    @MainActor func testAViewPicturedInPiecesIsTheViewPicturedWhole() throws {
        try needWindowPictures()
        let whole = try pictured(PanelView(), width: 360, height: 260)
        let (side, margin) = (DesignScoreCapture.pictureSide, DesignScoreCapture.pieceMargin)
        // Pieces of 300 pixels: 150 points a side where the display draws two pixels a point. The
        // margin is past the reach of the card's shadow.
        DesignScoreCapture.pictureSide = 300
        DesignScoreCapture.pieceMargin = 40
        defer { (DesignScoreCapture.pictureSide, DesignScoreCapture.pieceMargin) = (side, margin) }
        let pieces = try pictured(PanelView(), width: 360, height: 260)
        XCTAssertEqual([pieces.width, pieces.height], [whole.width, whole.height])
        // A shadow is drawn with a grain that falls its own way in each window, a few levels deep,
        // so the pieces are held to what the score takes for the same and not to the last level.
        let worst = zip(whole.bytes, pieces.bytes).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 8, "levels between the panel pictured whole and in pieces")
    }

    @MainActor func testAPurePrimaryIsPicturedAsTheDisplayShowsIt() throws {
        try needWindowPictures()
        for levels in [[255, 0, 0], [0, 255, 0], [0, 0, 255]] as [[UInt8]] {
            let shown = try XCTUnwrap(asTheDisplayShows(levels), "this Mac has no display to say what it shows")
            let color = Color(.sRGB, red: Double(levels[0]) / 255, green: Double(levels[1]) / 255, blue: Double(levels[2]) / 255)
            let picture = try pictured(color, width: 20, height: 20)
            // The window server and this test each make the trip their own way: measured at most
            // three levels apart over a grid of 216 colors.
            XCTAssertTrue(near(picture[10, 10], shown, within: 4), "\(levels) is pictured \(picture[10, 10]) and the display shows \(shown)")
        }
    }
}
SWIFT
  mkdir -p "$T/swift-window"
  cat > "$T/bands.html" <<'HTML'
<!doctype html>
<html><head><meta charset="utf-8"><style>html, body { margin: 0; } .a, .b { width: 120px; height: 40px; } .a { background: #3c98da; } .b { background: #f6efe3; }</style></head>
<body><div class="a"></div><div class="b"></div>
<script>function designFrameDocument(id) { return document.documentElement.outerHTML.replace(/<script[\s\S]*$/, "</body></html>"); }</script>
<script type="application/json" id="decision-map">{"decisions": [{"id": "D1", "decision": "Sky above beige", "requirement": "1"}]}</script>
<script type="application/json" id="design-frames">{"frames": [{"id": "f1", "title": "The two bands", "width": 120, "height": 80}]}</script>
</body></html>
HTML
  for name in match off; do
    DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$T/bands.html" --out "$T/swift-$name" --design-only --channel chrome --repo "$APP" > "$T/swift-$name.design.log" 2>&1 \
      || bad "the design side of the SwiftUI capture is drawn by the web adapter (--design-only)" "$(cat "$T/swift-$name.design.log")"
  done
  cp -R "$T/swift-match" "$T/swift-forced"
  cp "$T/swift-forced/capture.json" "$T/swift-forced.before"
  mkdir -p "$T/forced-broken" "$T/forced-whole"
  snapshot_tests=16
  display_unmeasured() {
    [ -s "$1/display.txt" ] && printf "the SwiftUI adapter's snapshot tests, not measured on this display: %s\n" "$(cat "$1/display.txt")"
  }
  forced_plain() {
    PROOF_PLAIN_WINDOW="$1" CAPTURE_MATCH="$T/swift-forced" CAPTURE_WINDOW="$T/forced-$1" \
      swift_xctest_run "$PKG" "$T/forced-$1.log" --skip-build --filter 'testAsDesigned|testAViewThatChangesAndThenStops'
  }
  verdict="$(CAPTURE_MATCH="$T/swift-match" CAPTURE_OFF="$T/swift-off" CAPTURE_WINDOW="$T/swift-window" swift_xctest_run "$PKG" "$T/swift.log")"
  if [ "${verdict%% *}" != unmeasured ] && [ ! -s "$T/swift-window/unmeasured.txt" ]; then
    forced="$(forced_plain broken)"
    display_unmeasured "$T/forced-broken" > "$T/forced-broken.txt"
    if [ "$forced" = ran ] && said "Executed 2 tests, with 2 tests skipped and 0 failures" "$T/forced-broken.log" \
      && said "no whole multiple of the .* with [0-9]* display.* points in .* pixels at scale .* a plain window of 100 by 60 points pictured 182 by 110 pixels$" "$T/forced-broken.txt"; then ok; else bad "a display that pictures a plain window at no whole multiple either is not measured, with its state said, and fails no snapshot test ($forced)" "$(grep -E 'error:|Executed' "$T/forced-broken.log")"; fi
    python3 "$SCORE" score "$T/swift-forced" > "$T/swift-forced.score" 2>&1; rc=$?
    if [ "$rc" -eq 2 ] && [ ! -e "$T/swift-forced/f1-built.png" ] && cmp -s "$T/swift-forced/capture.json" "$T/swift-forced.before"; then ok; else bad "a picture of no whole multiple gives no design score and leaves the capture as it was (rc=$rc)" "$(cat "$T/swift-forced.score")"; fi
    forced="$(forced_plain whole)"
    if [ "$forced" = failed ] && said "Executed 2 tests, with 2 failures" "$T/forced-whole.log" && ! display_unmeasured "$T/forced-whole"; then ok; else bad "the same picture beside a plain window of a whole multiple fails the snapshot tests ($forced)" "$(grep -E 'error:|Executed' "$T/forced-whole.log")"; fi
    if [ "$(grep 'error: .*no whole multiple' "$T/forced-whole.log" | grep -c 'a plain window of 100 by 60 points pictured 200 by 120 pixels')" -eq 2 ] && ! said "be removed" "$T/forced-whole.log"; then ok; else bad "each failure names both pictures' sizes, never the test's own cleanup" "$(grep 'error:' "$T/forced-whole.log")"; fi
  fi
  if [ "${verdict%% *}" = unmeasured ]; then
    unmeasured_part "the SwiftUI adapter's snapshot tests were not run: ${verdict#unmeasured }"
  elif [ "$verdict" != ran ]; then
    bad "the SwiftUI snapshot tests run ($verdict)" "$(tail -30 "$T/swift.log")"
  elif [ -s "$T/swift-window/unmeasured.txt" ]; then
    unmeasured_part "the SwiftUI adapter's snapshot tests drew nothing: $(cat "$T/swift-window/unmeasured.txt")"
  elif display_unmeasured "$T/swift-window" > "$T/display.txt"; then
    if said "Executed $snapshot_tests tests, with [0-9]* tests* skipped and 0 failures" "$T/swift.log"; then ok; else bad "all $snapshot_tests snapshot tests ran, some not measured on this display and none failed" "$(grep -E 'error:|Executed' "$T/swift.log")"; fi
    unmeasured_part "$(cat "$T/display.txt")"
  else
    # A test that was skipped or never ran would leave the assertions below reading an old folder (L288).
    # The tests that judge their own pictures have no other line here, so this one is also their
    # verdict.
    if said "Executed $snapshot_tests tests, with 0 failures" "$T/swift.log"; then ok; else bad "all $snapshot_tests snapshot tests ran, none skipped and none failed" "$(grep -E 'error:|Executed' "$T/swift.log")"; fi
    # The shared capture's picture against a window screenshot of the same view (claude-config#5278).
    # The screenshot is at the scale the window is drawn at, so it is brought to one pixel a point
    # here, by the mean of each square of pixels, and compared by the score's own rule. Both are
    # compared as a window holds its pixels, each color scaled by its alpha: a clear pixel has no
    # color to average, and the color a PNG keeps for a nearly clear one is mostly rounding.
    python3 -B - "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" "$T/swift-window" > "$T/swift-window.txt" 2>&1 <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import design_score
import pngio

folder = sys.argv[2]


def scaled_by_alpha(path):
    wide, high, pixels = pngio.read_png(path)
    out = bytearray(pixels)
    for i in range(0, len(out), 4):
        alpha = out[i + 3]
        if alpha != 255:
            out[i:i + 3] = bytes((c * alpha + 127) // 255 for c in out[i:i + 3])
    return wide, high, bytes(out)


built = scaled_by_alpha(folder + "/panel-built.png")
window = scaled_by_alpha(folder + "/panel-window.png")
dimmed = scaled_by_alpha(folder + "/panel-dimmed.png")


def at_one_pixel_a_point(picture, width, height):
    wide, high, pixels = picture
    scale = wide // width
    if scale < 1 or (wide, high) != (width * scale, height * scale):
        return None
    out = bytearray(width * height * 4)
    area = scale * scale
    for y in range(height):
        rows = [(y * scale + dy) * wide * 4 for dy in range(scale)]
        for x in range(width):
            for channel in range(4):
                total = sum(pixels[row + (x * scale + dx) * 4 + channel] for row in rows for dx in range(scale))
                out[(y * width + x) * 4 + channel] = (total + area // 2) // area
    return width, height, bytes(out)


print("size %d by %d" % built[:2])
screenshot = at_one_pixel_a_point(window, built[0], built[1])
if screenshot is None:
    print("the window screenshot is %d by %d, no whole multiple of the capture" % window[:2])
else:
    matched, compared, _ = design_score.compare(screenshot, built, [])
    print("same %d of %d" % (matched, compared))
# The mark ImageRenderer leaves where AppKit draws a control: a block of flat yellow.
pixels = built[2]
print("placeholder %d" % sum(1 for i in range(0, len(pixels), 4)
                             if pixels[i] >= 240 and 180 <= pixels[i + 1] <= 220 and pixels[i + 2] <= 40))
print("bare %d" % pixels[3::4].count(0))
matched, compared, _ = design_score.compare(window, dimmed, [])
print("front %d" % (compared - matched))
# The window screenshot above is asked of the window server the way the capture asks, so it cannot
# say the asking is right. These can: three flat colors the view sets as numbers, read here at the
# places the view puts them, counting across and down from the top left.
wide, high, known = pngio.read_png(folder + "/known-built.png")
placed = [((2, 2), (102, 51, 153)), ((7, 7), (102, 51, 153)), ((2, 27), (51, 128, 230)),
          ((12, 2), (51, 128, 230)), ((37, 2), (230, 204, 51)), ((37, 27), (230, 204, 51))]
right = 0
for (x, y), color in placed:
    at = (y * wide + x) * 4
    if known[at + 3] == 255 and all(abs(known[at + c] - color[c]) <= 2 for c in range(3)):
        right += 1
    else:
        print("at %d, %d the capture holds %s and the view put %s" % (x, y, tuple(known[at:at + 4]), color))
print("known %d of %d in %d by %d" % (right, len(placed), wide, high))
PY
    if said "^size 360 by 260$" "$T/swift-window.txt" && said "^same 93600 of 93600$" "$T/swift-window.txt"; then ok; else bad "the shared capture's picture of a card with a shadow over a typed field, a switch, a slider and buttons is a window screenshot of the same view, at every pixel" "$(cat "$T/swift-window.txt")"; fi
    if said "^placeholder 0$" "$T/swift-window.txt"; then ok; else bad "the capture holds no placeholder where AppKit draws a control" "$(cat "$T/swift-window.txt")"; fi
    if said "^bare [1-9]" "$T/swift-window.txt"; then ok; else bad "the capture is transparent where the view leaves its frame bare" "$(cat "$T/swift-window.txt")"; fi
    # The screenshot is of a window drawn as the app's front window, which is how the app is seen in
    # use: a window left in the background dims its switch and its default button.
    if said "^front [1-9]" "$T/swift-window.txt"; then ok; else bad "the window the capture is compared with draws its controls as the front window does, not dimmed" "$(cat "$T/swift-window.txt")"; fi
    if said "^known 6 of 6 in 40 by 30$" "$T/swift-window.txt"; then ok; else bad "three flat colors are pictured as the numbers the view set, at the places the view put them" "$(cat "$T/swift-window.txt")"; fi
    python3 "$SCORE" score "$T/swift-match" > "$T/swift-match.score" 2>&1; rc=$?
    if [ "$rc" -eq 0 ] && said "MATCHED" "$T/swift-match.score" && said ", swiftui," "$T/swift-match.score"; then ok; else bad "the real SwiftUI view, drawn at the frame's size in sRGB, matches the browser's drawing of the design at 100% (rc=$rc)" "$(cat "$T/swift-match.score")"; fi
    python3 "$SCORE" score "$T/swift-off" > "$T/swift-off.score" 2>&1; rc=$?
    if [ "$rc" -eq 1 ] && said "not matched yet" "$T/swift-off.score"; then ok; else bad "the same view drawn 15 levels off scores below 100% (rc=$rc)" "$(cat "$T/swift-off.score")"; fi
    if said "no positive control" "$T/swift-match.score"; then ok; else bad "and says its Swift checks have no positive control on the HTML design"; fi
  fi
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
