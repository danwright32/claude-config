#!/usr/bin/env bash
# The design match score of the account limits Mac app against its settled design
# (docs/design/3978-account-limits-widget.html), end to end:
#
#   1. capture-web.mjs --design-only draws the design's side of every frame;
#   2. the app's adapter test (AccountLimitsCoreTests/DesignScoreAdapterTests) draws each frame that
#      is built through the shared DesignScoreCapture helper, writes each frame's decision checks, and
#      records each frame that is not built as not built, naming the issue that builds it. A frame
#      whose picture an exception in the design file skips gets neither;
#   3. design_score.py scores the capture, and both halves are printed.
#
#   bash tests/test-account-limits-design-score.sh [<folder>]
#
# Everything this script writes goes under <folder>: the capture in <folder>/capture, the build in
# <folder>/derived-data, the run's logs in <folder>/run. With no folder it uses one in the temporary
# directory, one per checkout, so an unchanged project builds incrementally. It never posts a score.
#
# What it holds is that the measurement is honest: the helper has one home, the design file is as
# make-settled.py sealed it, every frame declares the height of its own document, every frame is
# drawn, recorded as not built or skipped by an exception the design file holds, a frame that is not
# built is no score and never a match, and the verdict printed is the scorer's own. Whether the
# build matches the design is that verdict, printed on the DESIGN SCORE line, and this suite does
# not fail on a build that does not match yet.
#
# Where node, the shared Playwright or Xcode is missing the score cannot be measured, and it says so
# on a SUITE-PART-UNMEASURED line, never counting it as passed (L411).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCORE="$ROOT/payload/skills/design-rounds/score"
HELPER="payload/skills/design-rounds/score/swiftui/DesignScoreTests/DesignScoreCapture.swift"
DESIGN="$ROOT/docs/design/3978-account-limits-widget.html"
PROJECT="$ROOT/apps/account-limits/AccountLimits.xcodeproj"
# The tests the adapter's suite holds when the one that fills the capture runs; fewer means a test was
# lost or that one was skipped, not passed (L288).
MIN_TESTS=14

pass=0; fail=0
same(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: ${2:0:1500}"; echo "  actual:   ${3:0:1500}"; fi; }
finish(){ printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; exit; }
unmeasured(){ echo "DESIGN SCORE: UNMEASURED ($1)"; echo "SUITE-PART-UNMEASURED the account limits design score: $1"; finish; }

# --- Read from the repository's files, so these hold on any machine.
same "the project compiles the shared helper from its one home" "1" \
  "$(grep -c "path = \"../../$HELPER\"; sourceTree = SOURCE_ROOT" "$PROJECT/project.pbxproj")"
same "the shared helper is where the project says it is" "yes" "$([ -f "$ROOT/$HELPER" ] && echo yes || echo no)"
same "the app holds no copy of the shared helper" "" \
  "$(grep -rl --include='*.swift' 'enum DesignScoreCapture' "$ROOT/apps" 2>/dev/null | sed "s|^$ROOT/||")"
same "this script never posts a score" "0" "$(grep -cE 'design_score\.py"? +post' "${BASH_SOURCE[0]}")"

# --- What the measurement needs.
[ "$(uname -s)" = Darwin ] || unmeasured "the app's side is drawn by Xcode on macOS, and this is $(uname -s)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if ! version="$(xcodebuild -version 2>/dev/null)" || [ -z "$version" ]; then
  unmeasured "there is no working Xcode at $DEVELOPER_DIR"
fi
command -v node >/dev/null 2>&1 || unmeasured "node is not on PATH, and the design's side is drawn with it"
command -v python3 >/dev/null 2>&1 || unmeasured "python3 is not on PATH, and the score is computed with it"
if ! playwright="$(bash "$SCORE/install-playwright.sh" --check 2>&1)"; then
  unmeasured "the shared Playwright is not usable: $(printf '%s' "$playwright" | sed -n 1p)"
fi

# --- The folder everything goes under.
OUT="${1:-${TMPDIR:-/tmp}/account-limits-design-score-$(printf '%s' "$ROOT" | cksum | cut -d' ' -f1)}"
mkdir -p "$OUT" || { fail=$((fail + 1)); echo "FAIL: the folder $OUT could not be made"; finish; }
OUT="$(cd "$OUT" && pwd)"
CAP="$OUT/capture"
RUN="$OUT/run"
# A capture folder from an earlier run is replaced; a folder holding anything else is not this
# script's to empty.
for mine in "$CAP" "$RUN"; do
  if [ -d "$mine" ] && [ -n "$(ls -A "$mine")" ] && [ ! -f "$mine/.account-limits-design-score" ]; then
    fail=$((fail + 1)); echo "FAIL: $mine holds files this script did not write; name another folder"; finish
  fi
  rm -rf "$mine"
  mkdir -p "$mine" && : > "$mine/.account-limits-design-score"
done

# --- 1. The design's side.
( cd "$ROOT" && node "$SCORE/capture-web.mjs" --design "$DESIGN" --out "$CAP" --design-only ) > "$RUN/design.log" 2>&1
same "the design's side is drawn" "0" "$?"
frames(){ python3 - "$CAP/capture.json" "$1" <<'PY'
import json, sys
try:
    capture = json.load(open(sys.argv[1]))
except (OSError, ValueError) as err:
    print("unreadable: %s" % err); sys.exit(0)
frames = capture.get("frames") or []
what = sys.argv[2]
if what == "count": print(len(frames))
elif what == "platform": print(capture.get("platform"))
elif what == "not-built": print(" ".join(f["id"] for f in frames if f.get("builtError")))
elif what == "neither": print(" ".join(f["id"] for f in frames if not f.get("builtError") and not f.get("builtImage")))
PY
}
declared="$(python3 "$SCORE/design_score.py" frames "$DESIGN" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["frames"]))' 2>/dev/null)"
same "every frame the design declares has its design picture" "$declared" "$(frames count)"
if [ "$fail" -ne 0 ]; then sed -n 1,20p "$RUN/design.log"; finish; fi
# A hand edit breaks the seal, so what is scored is what make-settled.py wrote from the round's spec.
same "the design file is exactly as make-settled.py sealed it" "sealed" \
  "$(python3 "$SCORE/../design_file.py" --sealed < "$DESIGN" 2>&1)"
# A frame is pictured at the height it declares and no further, so that height is held to the
# frame's own document: shorter cuts the frame, taller adds blank page neither side designed.
( cd "$ROOT" && node "$ROOT/tests/design-frame-heights.mjs" "$DESIGN" ) > "$RUN/heights.txt" 2> "$RUN/heights.log"
same "the frames' heights are read" "0" "$?"
same "every frame declares a height, and it is the height of its own document" "$declared same" \
  "$(grep -c ' same$' "$RUN/heights.txt") same$(grep -v ' same$' "$RUN/heights.txt" | sed 's/^/; /' | tr -d '\n')"
# The frames an exception in the design file skips whole, read by the score's own reader of it.
excepted="$(python3 -B - "$SCORE" "$DESIGN" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import design_score
try:
    _raw, _decisions, frames, exceptions, _kind = design_score.read_design(sys.argv[2])
except design_score.Unreadable as err:
    print("unreadable: %s" % err); sys.exit(0)
whole = {x.get("frame") for x in exceptions if isinstance(x, dict) and "frame" in x and "region" not in x}
print(" ".join(f["id"] for f in frames if f["id"] in whole))
PY
)"

# --- 2. The app's side.
adapter_run(){
  local action="$1" tests="$2" capture="$3" at="$4" plain="$5" summary
  TEST_RUNNER_DESIGN_SCORE_CAPTURE="$capture" TEST_RUNNER_DESIGN_SCORE_DISPLAY="$at/display.txt" TEST_RUNNER_DESIGN_SCORE_PROOF_PLAIN_WINDOW="$plain" \
    xcodebuild "$action" -project "$PROJECT" -scheme AccountLimits -destination platform=macOS -only-testing:"AccountLimitsCoreTests/DesignScoreAdapterTests$tests" \
    -derivedDataPath "$OUT/derived-data" -resultBundlePath "$at/tests.xcresult" CODE_SIGNING_ALLOWED=NO > "$at/xcodebuild.log" 2>&1
  rc=$?
  summary="$(xcrun xcresulttool get test-results summary --path "$at/tests.xcresult" --compact 2>/dev/null)"
  passed="$(printf '%s' "$summary" | sed -n 's/.*"passedTests":\([0-9][0-9]*\),"result".*/\1/p')"
  failed="$(printf '%s' "$summary" | sed -n 's/.*"failedTests":\([0-9][0-9]*\),"finishTime".*/\1/p')"
  undrawn="$(printf '%s' "$summary" | sed -n 's/.*"expectedFailures":\([0-9][0-9]*\),"failedTests":[0-9][0-9]*,"finishTime".*/\1/p')"
}
for plain in broken whole; do
  mkdir -p "$RUN/plain-$plain"
  cp -R "$CAP" "$RUN/plain-$plain/capture"
done
adapter_run test "" "$CAP" "$RUN" "${DESIGN_SCORE_PROOF_PLAIN_WINDOW:-}"
main_rc=$rc main_passed=$passed main_failed=$failed main_undrawn=${undrawn:-0}
if [ -n "$passed" ] && [ -n "$failed" ]; then
  at="$RUN/plain-broken"
  adapter_run test-without-building "/theCaptureFolderTheRunnerNamesIsFilledIn()" "$at/capture" "$at" broken
  same "a display that pictures a plain window at no whole multiple either is not measured, neither a pass nor a failure" "exit 0, 0 passed, 0 failed, 1 not drawn" \
    "exit $rc, $passed passed, $failed failed, $undrawn not drawn"
  same "what is said of it names both pictures' sizes and the display's state" "1" \
    "$(grep -c 'no whole multiple of the .* with [0-9]* display.* points in .* pixels at scale .* a plain window of 100 by 60 points pictured 182 by 110 pixels$' "$at/display.txt" 2>/dev/null)"
  python3 "$SCORE/design_score.py" score "$at/capture" > "$at/score.txt" 2>&1
  same "no frame is scored from a picture of no whole multiple" "exit 2, web, 0 pictures of the build" \
    "exit $?, $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["platform"])' "$at/capture/capture.json"), $(find "$at/capture" -name '*-built.png' | wc -l | tr -d ' ') pictures of the build"
  at="$RUN/plain-whole"
  adapter_run test-without-building "/theCaptureFolderTheRunnerNamesIsFilledIn()" "$at/capture" "$at" whole
  same "the same picture beside a plain window of a whole multiple fails" "exit 65, 0 passed, 1 failed, 0 not drawn, nothing said to be the display's" \
    "exit $rc, $passed passed, $failed failed, $undrawn not drawn, $([ -e "$at/display.txt" ] && echo "said to be the display's" || echo "nothing said to be the display's")"
fi
rc=$main_rc passed=$main_passed failed=$main_failed undrawn=$main_undrawn
if [ -z "$passed" ] || [ -z "$failed" ]; then
  fail=$((fail + 1))
  echo "FAIL: the result bundle gave no test counts (xcodebuild exit $rc); the build's errors:"
  grep -E 'error:' "$RUN/xcodebuild.log" | sort -u | sed -n 1,20p
  tail -20 "$RUN/xcodebuild.log"
  finish
fi
same "xcodebuild test exits 0" "0" "$rc"
same "no adapter test failed" "0" "$failed"
[ $((passed + failed + undrawn)) -ge "$MIN_TESTS" ] && pass=$((pass + 1)) \
  || { fail=$((fail + 1)); echo "FAIL: only $((passed + failed + undrawn)) adapter tests ran, fewer than $MIN_TESTS"; }
echo "Adapter tests: $passed passed, $failed failed, $undrawn not measured"
if [ "$failed" != 0 ]; then grep -E 'recorded an issue' "$RUN/xcodebuild.log" | cut -c1-600 | sed -n 1,60p; fi
if [ "$undrawn" != 0 ]; then unmeasured "$undrawn of its adapter's tests could not be measured on this display: $(cat "$RUN/display.txt")"; fi
# Only the helper marks a capture swiftui, so this is the adapter having filled this folder, where a
# test that was skipped leaves the design side's own mark.
same "the adapter filled this capture" "swiftui" "$(frames platform)"
same "every frame is still in the capture" "$declared" "$(frames count)"
same "the frames with neither a picture of the build nor a record that they are not built are the ones an exception in the design file skips whole" \
  "$excepted" "$(frames neither)"
not_built="$(frames not-built)"

# --- 3. The score.
python3 "$SCORE/design_score.py" score "$CAP" > "$RUN/score.txt" 2>&1
score_rc=$?
cat "$RUN/score.txt"
verdict="$(python3 - "$CAP/score.json" "$score_rc" "$not_built" "$excepted" <<'PY'
import json, sys
try:
    s = json.load(open(sys.argv[1]))
except (OSError, ValueError) as err:
    print("PROBLEM the score file could not be read: %s" % err); sys.exit(0)
rc, not_built, excepted = int(sys.argv[2]), sys.argv[3].split(), sys.argv[4].split()
verdict = s.get("verdict")
frames = s["pictures"]["frames"]
measured = [f for f in frames if f["status"] == "measured"]
skipped = [f for f in frames if f["status"] == "excepted"]
if [f["id"] for f in skipped] != excepted:
    print("PROBLEM the score skips the pictures of %s, and the exceptions in the design file skip %s"
          % (" ".join(f["id"] for f in skipped) or "no frame", " ".join(excepted) or "no frame"))
want = {"matched": 0, "not-matched": 1, "unmeasured": 2}.get(verdict)
if want != rc:
    print("PROBLEM the scorer exited %d and its verdict is %s" % (rc, verdict))
for fid in not_built:
    frame = next((f for f in frames if f["id"] == fid), None)
    said = [u for u in s.get("unmeasured", []) if u.startswith("frame %s: the build could not be drawn (not built yet: " % fid)]
    if frame is None or frame["status"] == "measured":
        print("PROBLEM the frame %s is not built and was scored" % fid)
    if not said:
        print("PROBLEM the score does not say the frame %s is not built" % fid)
if not_built and verdict != "unmeasured":
    print("PROBLEM %d frames are not built and the verdict is %s" % (len(not_built), verdict))
if len(measured) + len(not_built) + len(skipped) != len(frames):
    print("PROBLEM %d frames are measured, %d not built and %d skipped by an exception, of %d"
          % (len(measured), len(not_built), len(skipped), len(frames)))
d = s["decisions"]
print("DECISIONS %d of %d met" % (d["met"], d["of"]))
for row in d["rows"]:
    if row["status"] != "picture":
        print("  %s %s%s" % (row["id"], row["status"], ": " + row["detail"] if row.get("detail") else ""))
average = sum(f["score"] for f in measured) / len(measured) if measured else 0
# Cut to a tenth and never rounded up, as the scorer prints a percent, so the two never differ.
cut = lambda share: "%.1f%%" % (int(share * 1000) / 10)
print("PICTURES %s over the %d frames that are built, %d of %d frames not built, %d skipped by an exception"
      % (cut(average), len(measured), len(not_built), len(frames), len(skipped)))
for f in frames:
    print("  %s %s" % (f["id"], cut(f["score"]) if f["status"] == "measured"
                       else "skipped by %s" % f.get("detail", "an exception") if f["status"] == "excepted" else "not built"))
print("VERDICT %s" % verdict)
PY
)"
echo "--- the two halves, from $CAP/score.json"
printf '%s\n' "$verdict" | grep -v '^VERDICT '
same "the score is the scorer's own and counts no frame that is not built" "" "$(printf '%s\n' "$verdict" | grep '^PROBLEM ')"
same "the score has both halves" "2" "$(printf '%s\n' "$verdict" | grep -cE '^(DECISIONS|PICTURES) ')"
echo "DESIGN SCORE: $(printf '%s\n' "$verdict" | sed -n 's/^VERDICT //p') ($(printf '%s\n' "$verdict" | grep -E '^(DECISIONS|PICTURES) ' | tr '\n' ';' | sed 's/;$//; s/;/; /'))"

finish
