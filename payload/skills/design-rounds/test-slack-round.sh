#!/usr/bin/env bash
# Tests for the Slack kind of design round (claude-config#3971, #4343): screens/slack.js and
# slack.css, the one drawing of a Slack message every project's round uses, the "slack" kind
# make-switcher.py and make-settled.py know, and the sender read from the project's own CLAUDE.md.
#
# Every message, app and project here is invented. Nothing reads Slack and nothing is posted.
# The tool's refusals run against real files in a temp directory; what the drawing looks like is
# measured in the hidden Chrome every suite here uses, in two runs, and reported as unmeasured
# where there is none.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SWITCHER="$DIR/make-switcher.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
check() { # check <description> <expected-substring> <actual>
  if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual (first 400 chars): ${3:0:400}"
  fi
}
check_eq() { # check_eq <description> <expected> <actual>
  if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '${3:0:300}')"
  fi
}
check_not() { # check_not <description> <forbidden-substring> <actual>
  if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (output should not contain '$2')"
  fi
}
there() { [ -e "$1" ] && echo there || echo absent; }

# --- fixtures: an invented project with its app recorded, and a round of three wordings ---

P="$TMP/project"; mkdir -p "$P/docs"
printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 36 36"><rect width="36" height="36" fill="#2b6cb0"/></svg>\n' > "$P/docs/harbor-alerts.svg"
cat > "$P/CLAUDE.md" <<'MD'
# Harbor

An invented project for this suite.

## Slack apps

The app that posts this project's alerts.

- Harbor Alerts: `docs/harbor-alerts.svg`

## Something else

- Not an app: `docs/harbor-alerts.svg`
MD

R="$TMP/round"; mkdir -p "$R"
cat > "$R/builder.js" <<'JS'
function buildScreen(variant) {
  return SlackMock.channel({ channel: "ops-alerts", messages: [variant.message] });
}
JS

# round <file> [python statements changing the spec s]
round() {
  python3 - "$1" "$P" "${2:-}" <<'PY'
import json, sys
out, project, change = sys.argv[1], sys.argv[2], sys.argv[3]
s = {
  "title": "Harbor, the export alert",
  "round": "Which wording says what to do",
  "builder": "builder.js",
  "screen": "slack",
  "width": 1000,
  "project": project,
  "variants": [
    {"key": "1", "name": "Names the step", "why": "Leads with the step that failed.",
     "message": {"text": "*Nightly export failed* at the copy step.\n• 3 files were not written"}},
    {"key": "2", "name": "Names the fix", "why": "Leads with what to run.",
     "message": {"text": "Run `retry.sh`: the nightly export stopped at the copy step."}},
    {"key": "3", "name": "With a button", "why": "Offers the retry in the message.",
     "message": {"text": "Nightly export failed", "blocks": [
       {"type": "section", "text": {"type": "mrkdwn", "text": "*Nightly export failed* at the copy step."}},
       {"type": "actions", "elements": [{"type": "button", "text": {"type": "plain_text", "text": "Retry the export"}, "style": "primary"}]}]}},
  ],
}
exec(change)
json.dump(s, open(out, "w"))
PY
}
run() { python3 "$SWITCHER" "$@" 2>&1; }

# --- 1. a Slack round builds: the fourth named kind, one tab per wording, its picker file ---

round "$R/spec.json"
out="$(run "$R/spec.json" "$R/out.html")"; rc=$?
check_eq "a round naming the slack kind builds with no captured page" "0" "$rc"
page="$(cat "$R/out.html" 2>/dev/null)"
check "the switcher says the kind in one plain line, and who the message is sent as" \
  "<p class=\"dr-kind\">A Slack message, with no product page around it. Sent as Harbor Alerts, the app this project's CLAUDE.md records.</p>" "$page"
check_eq "that line is on the page once" "1" "$(grep -c 'class="dr-kind"' "$R/out.html" 2>/dev/null)"
check "the tool reports one tab per wording" "options=3 keys=1,2,3" "$out"
check_eq "the picker file holds one option per wording, labeled as its tab is" \
  "Names the step|Names the fix|With a button" \
  "$(python3 -c 'import json,sys; print("|".join(o["label"] for o in json.load(open(sys.argv[1]))["options"]))' "$R/out.picker.json" 2>&1)"
check "the shared drawing is on the page, not a copy in the round" "var SlackMock = " "$page"
check "and its stylesheet" ".slack-pane" "$page"
check "the recorded picture is carried in the page, needing nothing from the network" "data:image/svg+xml;base64," "$page"
check_not "the page fetches nothing" "https://fonts" "$page"

# --- 2. the sender: read from the project's own CLAUDE.md, a stand in said as one where it is not there ---

mkdir -p "$TMP/bare"; printf '# Bare\n\nNo apps here.\n' > "$TMP/bare/CLAUDE.md"
round "$R/standin.json" "s['project'] = '$TMP/bare'"
out="$(run "$R/standin.json" "$R/standin.html")"; rc=$?
check_eq "a project that records no app still builds" "0" "$rc"
check "and the page says the sender is a stand in" \
  "The sender's name and picture are a stand in: this project's CLAUDE.md records no Slack app." "$(cat "$R/standin.html" 2>/dev/null)"
check_not "and names no app as recorded" "Sent as" "$(cat "$R/standin.html" 2>/dev/null)"

mkdir -p "$TMP/agents"; printf '# Agents\n\n## Slack apps\n\n- Pier Bot\n' > "$TMP/agents/AGENTS.md"
round "$R/agents.json" "s['project'] = '$TMP/agents'"
out="$(run "$R/agents.json" "$R/agents.html")"; rc=$?
check_eq "a project with an AGENTS.md and no CLAUDE.md is read from that file" "0" "$rc"
check "an app recorded with no picture is named, and its picture said to be a stand in" \
  "Sent as Pier Bot, the app this project's AGENTS.md records, with a stand in for its picture, which is not recorded there." "$(cat "$R/agents.html" 2>/dev/null)"

mkdir -p "$TMP/two/docs"; cp "$P/docs/harbor-alerts.svg" "$TMP/two/docs/a.svg"
printf '# Two\n\n## Slack apps\n\n- Harbor Alerts: `docs/a.svg`\n- Harbor Digest\n' > "$TMP/two/CLAUDE.md"
round "$R/two.json" "s['project'] = '$TMP/two'"
out="$(run "$R/two.json" "$R/two.html")"; rc=$?
check_eq "a project recording two apps, with none named by the round, is refused" "2" "$rc"
check "and the refusal names both, and the field to name one in" 'Harbor Alerts, Harbor Digest' "$out"
check "and the field" '"app"' "$out"
check_eq "and writes no page" "absent" "$(there "$R/two.html")"
round "$R/two-named.json" "s['project'] = '$TMP/two'; s['app'] = 'Harbor Digest'"
out="$(run "$R/two-named.json" "$R/two-named.html")"; rc=$?
check_eq "naming one of them builds" "0" "$rc"
check "as that app" "Sent as Harbor Digest," "$(cat "$R/two-named.html" 2>/dev/null)"
round "$R/two-wrong.json" "s['project'] = '$TMP/two'; s['app'] = 'Harbor Mail'"
out="$(run "$R/two-wrong.json" "$R/two-wrong.html")"; rc=$?
check_eq "naming an app the project does not record is refused" "2" "$rc"
check "naming the one asked for and the ones recorded" 'Harbor Mail' "$out"
check "and the recorded ones" 'Harbor Alerts, Harbor Digest' "$out"

refused() { # refused <label> <spec change> <needle> [second needle]
  round "$R/refused.json" "$2"
  rm -f "$R/refused.html" "$R/refused.picker.json"
  local out rc
  out="$(run "$R/refused.json" "$R/refused.html")"; rc=$?
  check_eq "$1 is refused (exit 2)" "2" "$rc"
  check "$1: the refusal says why" "$3" "$out"
  [ -z "${4:-}" ] || check "$1: and names what to change" "$4" "$out"
  check_eq "$1: no page is written" "absent" "$(there "$R/refused.html")"
  check_eq "$1: and no picker file" "absent" "$(there "$R/refused.picker.json")"
}
refused "a Slack round naming no project" "s.pop('project')" '"project"' "CLAUDE.md"
refused "a project folder that is not there" "s['project'] = '$TMP/nowhere'" "$TMP/nowhere" "no such folder"
mkdir -p "$TMP/empty"
refused "a project holding neither CLAUDE.md nor AGENTS.md" "s['project'] = '$TMP/empty'" "CLAUDE.md" "AGENTS.md"
mkdir -p "$TMP/nopic"; printf '## Slack apps\n\n- Harbor Alerts: `docs/gone.png`\n' > "$TMP/nopic/CLAUDE.md"
refused "a recorded picture that is not there" "s['project'] = '$TMP/nopic'" "docs/gone.png" "Harbor Alerts"
mkdir -p "$TMP/outside"; printf '## Slack apps\n\n- Harbor Alerts: `../project/docs/harbor-alerts.svg`\n' > "$TMP/outside/CLAUDE.md"
refused "a recorded picture outside the project" "s['project'] = '$TMP/outside'" "outside the project"
mkdir -p "$TMP/kind"; printf 'not a picture\n' > "$TMP/kind/app.txt"; printf '## Slack apps\n\n- Harbor Alerts: `app.txt`\n' > "$TMP/kind/CLAUDE.md"
refused "a recorded picture that is no picture" "s['project'] = '$TMP/kind'" "app.txt" "png"
mkdir -p "$TMP/big"; python3 -c 'import sys; open(sys.argv[1], "wb").write(b"\x89PNG" + b"0" * 600000)' "$TMP/big/app.png"
printf '## Slack apps\n\n- Harbor Alerts: `app.png`\n' > "$TMP/big/CLAUDE.md"
refused "a recorded picture too large to carry in the page" "s['project'] = '$TMP/big'" "app.png" "KB"
refused "a Slack round with no width" "s.pop('width')" '"width"'
refused "a Slack round beside a captured page" "s['chrome'] = {'captured': 'chrome.html', 'from': 'x', 'slot': '#main', 'width': 640}" "keep one"

# --- 3. the drawing is the tool's: a round cannot bring its own, or use it unasked ---

mkdir -p "$TMP/unasked"
cp "$R/builder.js" "$TMP/unasked/builder.js"
printf '<!doctype html><html><head><meta charset="utf-8"></head><body><main id="main"></main></body></html>\n' > "$TMP/unasked/chrome.html"
python3 - "$TMP/unasked/spec.json" <<'PY'
import json, sys
json.dump({"title": "t", "round": "r", "builder": "builder.js",
           "chrome": {"captured": "chrome.html", "from": "the suite demo page", "slot": "#main", "width": 640},
           "variants": [{"key": "1", "name": "A", "why": "a"}, {"key": "2", "name": "B", "why": "b"}]}, open(sys.argv[1], "w"))
PY
out="$(run "$TMP/unasked/spec.json" "$TMP/unasked/out.html")"; rc=$?
check_eq "a builder calling the Slack drawing from a round that did not ask for it is refused" "2" "$rc"
check "and the refusal says how to ask" '"screen": "slack"' "$out"

printf 'var SlackMock = {};\nfunction buildScreen(variant) { return document.createElement("div"); }\n' > "$R/own.js"
refused "a builder declaring the drawing's own name" "s['builder'] = 'own.js'" "SlackMock" "another name"

python3 - "$TMP/unasked/spec.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1])); s.pop("chrome"); s["screen"] = "postcard"; s["width"] = 600
json.dump(s, open(sys.argv[1], "w"))
PY
out="$(run "$TMP/unasked/spec.json" "$TMP/unasked/postcard.html")"; rc=$?
check_eq "an unknown kind is still refused" "2" "$rc"
check "and the refusal now lists slack among the kinds" "email, document, new-product, slack" "$out"

# --- 4. the committed example is what the tool produces today ---

EX="$DIR/example-slack"
python3 "$SWITCHER" "$EX/spec.json" "$TMP/example-now.html" >/dev/null 2>&1
check_eq "the Slack example ships a committed page" "1" "$([ -s "$EX/switcher.html" ] && echo 1 || echo 0)"
check_eq "regenerating the Slack example produces a page" "1" "$([ -s "$TMP/example-now.html" ] && echo 1 || echo 0)"
check_eq "the committed Slack example matches what the tool produces now" \
  "$(shasum "$EX/switcher.html" 2>/dev/null | cut -d' ' -f1)x" "$(shasum "$TMP/example-now.html" 2>/dev/null | cut -d' ' -f1)x"
check_eq "the committed Slack example's picker matches too" \
  "$(shasum "$EX/switcher.picker.json" 2>/dev/null | cut -d' ' -f1)x" "$(shasum "$TMP/example-now.picker.json" 2>/dev/null | cut -d' ' -f1)x"
check "the Slack example really asks for the kind" '"screen": "slack"' "$(cat "$EX/spec.json" 2>/dev/null)"

# --- 5. what the drawing shows, measured in a browser ---
# One page holding the stylesheet, the drawing and tests/slack_probe.js, which draws each case and
# leaves one line per measurement. Chrome is the separate build every hidden run here uses, started
# through headless-dom.sh, and never the Google Chrome on the Dock.

CHROME="$(python3 "$DIR/score/headless_chrome.py" 2> "$TMP/lookup.err")" || CHROME=""
dump() { # dump <page file> -> the page's DOM once its scripts ran
  HEADLESS_DOM_DEADLINE="$HANG_S" HEADLESS_DOM_CHROME="$CHROME" bash "$DIR/headless-dom.sh" \
    --headless --disable-gpu --no-sandbox --virtual-time-budget=5000 --dump-dom "file://$1" 2> "$TMP/dump.err"
}
PROBE=""
val() { sed -n "/^$1=/{s///p;q;}" <<< "$PROBE"; } # the first line measuring <name>, read with no pipe
is() { check_eq "$1" "$3" "$(val "$2")"; } # is <description> <measurement> <expected>

if [[ ! -x "$CHROME" ]]; then
  echo "SUITE-PART-UNMEASURED no hidden Chrome here ($(head -c 200 "$TMP/lookup.err")), so what the Slack drawing shows was not measured. Install one with score/install-playwright.sh, or set DESIGN_ROUNDS_CHROME."
elif [[ ! -s "$DIR/screens/slack.js" || ! -s "$DIR/screens/slack.css" ]]; then
  fail=$((fail + 1)); echo "FAIL: screens/slack.js and screens/slack.css are not both there, so there is no Slack drawing to measure"
else
  {
    printf '<!doctype html><html><head><meta charset="utf-8"><style>html, body { margin: 0; }\n'
    cat "$DIR/screens/slack.css"
    printf '</style></head><body><script>\n'
    cat "$DIR/screens/slack.js"
    printf '</script><script>\n'
    cat "$DIR/tests/slack_probe.js"
    printf '</script></body></html>\n'
  } > "$TMP/probe.html"
  PROBE="$(dump "$TMP/probe.html" | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-PROBE")')"
  if [[ "$PROBE" == "NO-PROBE" || -z "$PROBE" ]]; then
    fail=$((fail + 1)); echo "FAIL: the probe page left no measurements; headless-dom.sh said: $(tail -n 3 "$TMP/dump.err" | tr '\n' ' ')"
  else
    check_not "no case of the probe threw" ".threw=" "$PROBE"

    # A text message, from the text Slack receives.
    is "a message is drawn on both themes" text.panes "2"
    is "the light theme is Slack's white" text.light.background "rgb(255, 255, 255)"
    is "the dark theme is Slack's near black" text.dark.background "rgb(26, 29, 33)"
    is "text on the light theme is Slack's near black" text.light.color "rgb(29, 28, 29)"
    is "text on the dark theme is Slack's pale gray" text.dark.color "rgb(209, 210, 211)"
    is "light is drawn above dark" text.light.before.dark "true"
    is "the channel is named" text.channel "ops-alerts"
    is "with its hash" text.hash "#"
    is "the sender is a stand in when no app was given" text.sender "Slack app"
    is "and its picture is the stand in tile" text.standin "1"
    is "the sender carries the APP mark" text.badge "APP"
    is "the time is shown, the same in every round that names none" text.time "9:41 AM"
    is "bold text is bold, and an unclosed or spaced star is not" text.bold "Nightly export failed"
    is "a link shows its label and keeps its address" text.link "run 41 -> https://example.com/runs/41"
    is "a code block keeps its lines and its indent" text.codeblock 'exit 2: disk full\n  at step copy'
    is "inline code is code" text.code "retry.sh"
    is "italic text is italic" text.italic "runbook"
    is "struck text is struck" text.strike "soon"
    is "list lines are kept as the lines they were sent as" text.list.lines "true"
    is "each on a line of its own" text.list.onownlines "true"
    is "Slack's three escapes are read back as the characters they stand for" text.entities "true"
    is "the dark theme draws the same message" text.same.in.dark "true"
    is "a message that is all drawn carries no not drawn strip" text.notes "0"
    is "the text is Slack's size and line height" text.font "15/22"

    # The app the tool hands the drawing.
    is "a given app is the sender of every message" app.sender "Harbor Alerts|Harbor Alerts"
    is "its picture is drawn from the page itself" app.picture "data:image/svg+xml;base64,"
    is "at Slack's 36 pixel square" app.picture.size "36x36"
    is "with no stand in tile" app.standin "0"
    is "a named time is shown" app.time "4:05 PM|4:05 PM"
    is "every message of the option is drawn" app.messages "2"

    # Blocks, each type the two counts show in use.
    is "blocks are drawn in place of the fallback text" blocks.fallback.drawn "false"
    is "a header block" blocks.header "Nightly export failed"
    is "is larger than a section's text" blocks.header.larger "true"
    is "and heavy" blocks.header.weight "900"
    is "a section's text is read as Slack's markup: bold" blocks.section.bold "3 files"
    is "and links" blocks.section.link "the bucket"
    is "a section's fields are all drawn" blocks.fields "4"
    is "in two columns, filled across then down" blocks.fields.twocolumns "true"
    is "a plain text field is not read as markup" blocks.fields.plain "Exit *2*/0"
    is "a divider" blocks.divider "1"
    is "rich text: bold" blocks.rich.bold "in order"
    is "rich text: a link" blocks.rich.link "the runbook"
    is "rich text: a bulleted list" blocks.rich.bullets "Free space on the volume|Run retry.sh"
    is "rich text: a numbered list" blocks.rich.ordered "Confirm the count"
    is "rich text: code inside a list line" blocks.rich.code "retry.sh"
    is "rich text: a code block" blocks.rich.pre "df -h /data"
    is "rich text: a quote" blocks.rich.quote "No space left on device"
    is "a table, every row and column" blocks.table "3 rows, 3 columns"
    is "its first row is the heading row" blocks.table.head "TH:700"
    is "a column set to the right is drawn to the right" blocks.table.align "right"
    is "a rich text cell is drawn as rich text" blocks.table.rich "partial"
    is "every button of an actions block, in order" blocks.buttons "Retry the export|Pause the queue|Snooze|Open the run"
    is "a primary button is Slack's green with white text" blocks.button.primary "rgb(0, 122, 90) rgb(255, 255, 255)"
    is "a danger button's text is Slack's red" blocks.button.danger "rgb(224, 30, 90)"
    is "a plain button is outlined on the pane's own background" blocks.button.plain "rgb(255, 255, 255) solid"
    is "and on the dark theme's" blocks.button.dark "rgb(26, 29, 33)"
    is "a button is the drawing's own, never the browser's default" blocks.button.native "none 4 700"
    is "and submits nothing" blocks.button.inert "true"
    is "a context line draws each of its pieces" blocks.context "Posted by the export watcher|Checked every 5 minutes"
    is "smaller than a section's text" blocks.context.smaller "true"
    is "with its markup read" blocks.context.bold "export watcher"
    is "blocks are drawn in the order they were sent" blocks.order "header,section,section,divider,rich,table,actions,context"
    is "a message whose blocks are all drawn carries no not drawn strip" blocks.notes "0"

    # What is not drawn is said, once per option, and the rest is still drawn.
    is "what is not drawn is said in one strip, not one per theme" notdrawn.strips "1"
    is "one line for each thing left out" notdrawn.count "10"
    for word in image_block accessory static_select confirmation input_block attachments username icon_emoji thread image_in_a_context; do
      is "the strip names: ${word//_/ }" "notdrawn.names.$word" "true"
    done
    is "everything beside it is still drawn" notdrawn.rest.drawn "Pick one|Delete the export|kept"
    is "and the sender stays the app" notdrawn.sender "Slack app"

    # Mentions, emoji and bare links inside text.
    is "mentions are drawn as mentions" inline.mentions "@here|@U012AB3CD|#deploys|@oncall"
    is "a known emoji code is drawn as its emoji" inline.emoji "1"
    is "an unknown one stays as typed" inline.unknown.kept "true"
    is "a time of day is not taken for an emoji code" inline.time.kept "true"
    is "a bare link shows its address" inline.barelink "https://example.com/a"
    is "what the drawing cannot show as Slack does is said" inline.notes "2"
    is "naming the emoji code and the person, and no time of day" inline.notes.name "true/true/false"

    # Text is text: nothing sent to Slack becomes markup of the page.
    is "markup in a message is drawn as text and runs nothing" markup.injected "0/inert"
    is "stray stars and underscores inside words stay as typed" markup.stray "0/0"
    is "a message sent with markup off is drawn as typed" markup.plain "*plain*/0"

    # A long message.
    is "a long message stays inside its pane, with no sideways scroll" long.fits "true"
    is "is drawn whole" long.whole "true"
    is "and is never cut off at the bottom" long.unclipped "true"

    # A builder's mistake is a sentence, never a blank pane.
    for c in no_messages no_channel an_unknown_option an_empty_message blocks_that_are_no_list a_block_with_no_type a_section_with_nothing_in_it; do
      is "the drawing refuses ${c//_/ }, naming it" "refused.$c" "refused"
    done
    is "the drawing puts one name on the page" globals "SlackMock"
  fi

  # The round itself: each wording in a frame of its own, sent as the recorded app.
  if [[ -s "$R/out.html" ]]; then
    python3 - "$R/out.html" <<'PROBEPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
setTimeout(function () {
  var frames = document.querySelectorAll("#dr-stage iframe");
  var drawn = Array.prototype.map.call(frames, function (f) {
    var d = f.contentDocument;
    var sender = d && d.querySelector(".slack-light .slack-sender");
    var picture = d && d.querySelector(".slack-light img.slack-avatar");
    return (f.hidden ? "hidden:" : "shown:") + parseInt(f.style.width, 10) + ":" + (d ? d.querySelectorAll(".slack-pane").length : -1) +
      ":" + (sender ? sender.textContent : "none") + ":" + (picture ? picture.getAttribute("src").slice(0, 14) : "none") +
      ":" + (d ? d.querySelectorAll(".slack-light button.slack-button").length : -1);
  });
  frames[0].contentDocument.dispatchEvent(new KeyboardEvent("keydown", {key: "3", bubbles: true}));
  setTimeout(function () {
    var out = document.createElement("pre"); out.id = "PROBE";
    out.textContent = drawn.join(",") + "|" + document.querySelector(".dr-readout h2").textContent + "|" + document.querySelectorAll(".dr-sameness").length;
    document.body.append(out);
  }, 300);
}, 800);
</script>
"""
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
PROBEPY
    got="$(dump "$R/out.html.probe.html" | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-PROBE")')"
    check_eq "a Slack round draws each wording in a frame of its own at the round's width, on both themes, sent as the recorded app with its picture, and a key inside switches" \
      "shown:1000:2:Harbor Alerts:data:image/svg:0,hidden:1000:2:Harbor Alerts:data:image/svg:0,hidden:1000:2:Harbor Alerts:data:image/svg:1|With a button|0" "$got"
  else
    fail=$((fail + 1)); echo "FAIL: the Slack round was not built, so it could not be drawn"
  fi
fi

echo
echo "passed: $pass, failed: $fail"
# The runner parses this exact shape, so nothing else goes on this line.
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
