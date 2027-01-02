#!/usr/bin/env bash
# Tests for the Slack kind of design round (claude-config#3971): screens/slack.js and
# slack.css, the one drawing of a Slack message every project's round uses, the "slack" kind
# make-switcher.py and make-settled.py know, the sender read from the project's own CLAUDE.md, and
# the tool's refusal to draw a message that fails the slack-alerts checker (claude-config#5091).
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
# The slack-alerts skill sits beside this one, in the repository and once installed alike.
CHECKER="$DIR/../slack-alerts/check_alert.py"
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
    {"key": "1", "name": "Names the step", "why": "Leads with the step that failed.", "kind": "alert", "urgent": False,
     "message": {"text": "*The nightly export stopped at the copy step and 3 files were not written*\n• orders.csv\n• refunds.csv\n<https://example.com/runs/41|View run 41>"}},
    {"key": "2", "name": "Names the fix", "why": "Adds what to do next.", "kind": "alert", "urgent": False,
     "message": {"text": "*The nightly export stopped at the copy step and 3 files were not written*\nThe export volume is full, so free space on it and retry the run.\n<https://example.com/runs/41|View run 41>"}},
    {"key": "3", "name": "With a button", "why": "Offers the retry in the message.", "kind": "alert", "urgent": False,
     "message": {"text": "*The nightly export stopped at the copy step*\n<https://example.com/runs/41|View run 41>", "blocks": [
       {"type": "section", "text": {"type": "mrkdwn", "text": "*The nightly export stopped at the copy step*"}},
       {"type": "actions", "elements": [
         {"type": "button", "text": {"type": "plain_text", "text": "View run 41"}, "url": "https://example.com/runs/41"},
         {"type": "button", "text": {"type": "plain_text", "text": "Retry the export"}, "style": "primary"}]}]}},
  ],
}
exec(change)
json.dump(s, open(out, "w"))
PY
}
run() { python3 "$SWITCHER" "$@" 2>&1; }

# --- 1. a Slack round builds: a named kind, one tab per wording, its picker file ---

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
check_eq "the shared drawing is on the page whole, not a copy in the round" "whole" \
  "$(python3 -c 'import json, sys; print("whole" if json.dumps(open(sys.argv[1]).read())[1:-1].replace("</", "<\\/") in open(sys.argv[2]).read() else "missing")' "$DIR/screens/slack.js" "$R/out.html" 2>&1)"
check "and its stylesheet" ".slack-pane" "$page"
check "the recorded picture is carried in the page, needing nothing from the network" "data:image/svg+xml;base64," "$page"
check_not "the page fetches no font" "https://fonts" "$page"
check_not "the page loads no script or picture from the network" 'src="http' "$page"
check_not "the page imports no stylesheet from the network" "@import" "$page"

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
  REFUSED_OUT="$out"
}
REFUSED_OUT=""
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

# A copy of the tool whose Slack drawing is missing refuses a Slack round and names the file.
cp -RL "$DIR" "$TMP/nodrawing"
rm -f "$TMP/nodrawing/screens/slack.css"
out="$(python3 "$TMP/nodrawing/make-switcher.py" "$R/spec.json" "$TMP/nodrawing-out.html" 2>&1)"; rc=$?
check_eq "a Slack round whose drawing is missing is refused" "2" "$rc"
check "and the refusal names the drawing's files" "screens/slack.css" "$out"

# --- 3b. the wording: every tab says its kind and passes the slack-alerts checker (claude-config#5091) ---
# The tool runs check_alert.py, from the slack-alerts skill beside this one, on the text of each tab's
# message, and writes nothing when a tab fails a rule, does not say what it is, or cannot be judged.

built() { # built <label> <spec change>
  round "$R/built.json" "$2"
  rm -f "$R/built.html" "$R/built.picker.json"
  local out rc
  out="$(run "$R/built.json" "$R/built.html")"; rc=$?
  check_eq "$1 builds (exit 0)" "0" "$rc"
  [ "$rc" = 0 ] || echo "  the tool said: ${out:0:500}"
  check_eq "$1: the page is written" "there" "$(there "$R/built.html")"
}

FAILING="s['variants'][1]['message'] = {'text': 'Run the retry: the nightly export stopped at the copy step.'}"
refused "a tab whose message fails the checker" "$FAILING" 'tab "Names the fix"' "first-line-bold"
check "it names every rule that tab fails" "link-missing" "$REFUSED_OUT"
check "and what the checker measured" "the first line is not one bold sentence" "$REFUSED_OUT"
check_not "a tab that passes is not named" 'tab "Names the step"' "$REFUSED_OUT"
check "it counts the tabs that were refused" "1 of the round's 3 Slack messages" "$REFUSED_OUT"
check "and points at the standard" "slack-alerts" "$REFUSED_OUT"
refused "two tabs that fail" "$FAILING; s['variants'][2]['message']['text'] = 'Nightly export failed'" \
  'tab "Names the fix"' 'tab "With a button"'
check "counted as two" "2 of the round's 3 Slack messages" "$REFUSED_OUT"

refused "a tab that names no kind" "s['variants'][0].pop('kind')" 'tab "Names the step"' '"kind"'
# The kinds as the checker's own file lists them, so the tool's list cannot drift from it unseen.
KINDS="$(sed -n 's/^KINDS = (\(.*\))$/\1/p' "$CHECKER" | tr -d '"')"
check_eq "the checker's own list of kinds was read from its file" "1" "$([ -n "$KINDS" ] && echo 1 || echo 0)"
check "the refusal lists the kinds as the checker's own file does" "${KINDS:-the checker lists no kinds}" "$REFUSED_OUT"
refused "a tab naming a kind the checker does not know" "s['variants'][0]['kind'] = 'warning'" 'tab "Names the step"' '"warning"'
refused "an alert that does not say whether it is urgent" "s['variants'][0].pop('urgent')" 'tab "Names the step"' '"urgent"'
refused "an urgent that is neither true nor false" "s['variants'][0]['urgent'] = 'yes'" '"urgent"' "true or false"
refused "an urgent alert with no mention" "s['variants'][0]['urgent'] = True" 'tab "Names the step"' "mention"
built "an urgent alert that opens with its mention" \
  "s['variants'][0]['urgent'] = True; s['variants'][0]['message']['text'] = '<!here> ' + s['variants'][0]['message']['text']"
RECOVERED="s['variants'][1]['message'] = {'text': '*Recovered: the nightly export wrote all 40 files*'}"
built "a recovery, which says nothing of urgency and needs no link" \
  "$RECOVERED; s['variants'][1]['kind'] = 'recovery'; s['variants'][1].pop('urgent')"
refused "the same text named an alert" "$RECOVERED" 'tab "Names the fix"' "link-missing"
refused "a message opening with the name of the app that posts it" \
  "s['variants'][0]['message']['text'] = '*Harbor Alerts saw the nightly export stop at the copy step*\n<https://example.com/runs/41|View run 41>'" \
  "app-name" "Harbor Alerts"
built "a project recording no app is not held to the stand in's name" \
  "s['project'] = '$TMP/bare'; s['variants'][0]['message']['text'] = '*Slack app tokens for 3 workspaces were not renewed*\n<https://example.com/runs/41|View run 41>'"
refused "a tab carrying no message" "s['variants'][0].pop('message')" 'tab "Names the step"' '"message"'
refused "a message sent as blocks alone" "s['variants'][2]['message'].pop('text')" 'tab "With a button"' "blocks"

# The words Slack shows in the channel are judged as well as the text: blocks, which Slack shows in
# place of the text, and attachments, which it shows under the message.
refused "a passing text beside blocks that fail" \
  "s['variants'][2]['message']['blocks'][0]['text']['text'] = '*Nightly export failed* at the copy step.'" \
  'tab "With a button"' "first-line-bold"
check "it says the rule is broken in the blocks" "in its blocks" "$REFUSED_OUT"
check_not "the text, which passes, is not named as failing" "in its text" "$REFUSED_OUT"
refused "blocks that carry no link" "s['variants'][2]['message']['blocks'][1]['elements'].pop(0)" 'tab "With a button"' "link-missing"
refused "passing blocks beside a text that fails" "s['variants'][2]['message']['text'] = 'Nightly export failed'" \
  'tab "With a button"' "in its text"
refused "a block of a type the tool does not read" \
  "s['variants'][2]['message']['blocks'].append({'type': 'video', 'title': {'type': 'plain_text', 'text': 'The run'}})" \
  'tab "With a button"' '"video"'
RICH="{'type': 'rich_text', 'elements': [{'type': 'rich_text_section', 'elements': [{'type': 'text', 'text': 'The nightly export stopped at the copy step', 'style': {'bold': BOLD}}, {'type': 'text', 'text': '\n'}, {'type': 'link', 'url': 'https://example.com/runs/41', 'text': 'View run 41'}]}]}"
built "a message sent as a rich text block that passes" "BOLD = True; s['variants'][2]['message']['blocks'] = [$RICH]"
refused "the same rich text block with its first line not bold" "BOLD = False; s['variants'][2]['message']['blocks'] = [$RICH]" \
  'tab "With a button"' "first-line-bold"
refused "a passing text beside an attachment that fails" \
  "s['variants'][0]['message']['attachments'] = [{'text': 'Ask <https://example.com/help|the team> about it.'}]" \
  'tab "Names the step"' "with its attachments"
built "a message whose link is its attachment's title" \
  "s['variants'][0]['message'] = {'text': '*The nightly export stopped at the copy step and 3 files were not written*', 'attachments': [{'title': 'View run 41', 'title_link': 'https://example.com/runs/41'}]}"
refused "an attachment the tool cannot read" "s['variants'][0]['message']['attachments'] = ['see the run']" \
  'tab "Names the step"' "attachment"
# Every part of an attachment that Slack shows is judged, and a part the tool does not know is
# refused, never passed over.
refused "a passing text beside an attachment whose author line fails" \
  "s['variants'][0]['message']['attachments'] = [{'author_name': 'Sent by the nightly export job. ' * 9}]" \
  'tab "Names the step"' "with its attachments"
refused "an attachment carrying a part the tool does not know" \
  "s['variants'][0]['message']['attachments'] = [{'author_subname': 'the nightly job'}]" \
  'tab "Names the step"' '"author_subname"'
refused "an attachment field whose title is no text" \
  "s['variants'][0]['message']['attachments'] = [{'fields': [{'title': ['Step'], 'value': 'copy'}]}]" \
  'tab "Names the step"' '"title"'
refused "an attachment field whose value is a number" \
  "s['variants'][0]['message']['attachments'] = [{'fields': [{'title': 'Files', 'value': 3}]}]" \
  'tab "Names the step"' '"value"'
# The label of a button that acts is shown too, so it counts toward the wording, by the checker's own
# count and limit.
ACTS="{'type': 'button', 'text': {'type': 'plain_text', 'text': 'Retry the nightly export from the copy step on the standby volume now %d' % n}}"
refused "ten buttons that act, whose labels run past the wording's limit" \
  "s['variants'][2]['message']['blocks'][1]['elements'] += [$ACTS for n in range(10)]" \
  'tab "With a button"' "wording-length"
check "it says the labels are what ran past it" "labels of its buttons" "$REFUSED_OUT"
check "and says so of the blocks" "in its blocks" "$REFUSED_OUT"
REQUEST="'<@U012AB3CD> *Dana asks you to approve the refund for order 4410*'"
ASKED="'\"The customer was charged twice.\" The refund is 42 dollars.'"
built "a request of two sentences with its two buttons, whose labels fit" \
  "s['variants'][2].update(kind='request'); s['variants'][2].pop('urgent'); s['variants'][2]['message'] = {'text': $REQUEST + '\n' + $ASKED + '\n<https://example.com/orders/4410|View order 4410>', 'blocks': [{'type': 'section', 'text': {'type': 'mrkdwn', 'text': $REQUEST}}, {'type': 'section', 'text': {'type': 'mrkdwn', 'text': $ASKED}}, {'type': 'actions', 'elements': [{'type': 'button', 'text': {'type': 'plain_text', 'text': 'Approve'}}, {'type': 'button', 'text': {'type': 'plain_text', 'text': 'Decline'}}, {'type': 'button', 'text': {'type': 'plain_text', 'text': 'View order 4410'}, 'url': 'https://example.com/orders/4410'}]}]}"
# What the tool reads out of each type of block and of an attachment, held word for word: this is the
# wording the checker is handed in place of what Slack draws.
python3 - "$DIR" > "$TMP/shown.txt" 2>&1 <<'PY'
import sys
sys.dont_write_bytecode = True  # the module is carried by the sync: leave no cache beside it
sys.path.insert(0, sys.argv[1])
import chrome_frame

def text(kind, words):
    return {"type": kind, "text": words}

def button(label, url=None):
    made = {"type": "button", "text": text("plain_text", label)}
    if url:
        made["url"] = url
    return made

BLOCKS = [
    {"type": "header", "text": text("plain_text", "The nightly export stopped at the copy step")},
    {"type": "divider"},
    {"type": "section", "text": text("mrkdwn", "The export volume is full."),
     "fields": [text("mrkdwn", "*Run*"), text("plain_text", "41")],
     "accessory": button("Open the volume", "https://example.com/volume")},
    {"type": "context", "elements": [{"type": "image", "image_url": "https://example.com/i.png", "alt_text": "i"},
                                     text("mrkdwn", "Checked at 3:05 AM ET"), text("plain_text", "by the nightly job")]},
    {"type": "image", "image_url": "https://example.com/c.png", "alt_text": "c", "title": text("plain_text", "Free space, last 7 days")},
    {"type": "image", "image_url": "https://example.com/c.png", "alt_text": "c"},
    {"type": "rich_text", "elements": [
        {"type": "rich_text_section", "elements": [
            {"type": "text", "text": "Files not written: ", "style": {"bold": True}}, {"type": "emoji", "name": "warning"},
            {"type": "user", "user_id": "U012AB3CD"}, {"type": "broadcast", "range": "here"}, {"type": "text", "text": "\n"}]},
        {"type": "rich_text_list", "style": "bullet", "elements": [
            {"type": "rich_text_section", "elements": [{"type": "text", "text": "orders.csv"}]},
            {"type": "rich_text_section", "elements": [{"type": "text", "text": "refunds.csv", "style": {"code": True}}]}]},
        {"type": "rich_text_preformatted", "elements": [{"type": "text", "text": "exit 2: no space left", "style": {"bold": True}}]},
        {"type": "rich_text_quote", "elements": [{"type": "text", "text": "disk full\nretry later"}]}]},
    {"type": "actions", "elements": [button("Retry the export"), button("View run 41", "https://example.com/runs/41")]},
]
SHOWN = "\n".join([
    "*The nightly export stopped at the copy step*", "The export volume is full.", "*Run*", "41",
    "<https://example.com/volume|Open the volume>", "Checked at 3:05 AM ET by the nightly job", "Free space, last 7 days",
    "*Files not written:* :warning:<@U012AB3CD><!here>", "• orders.csv", "• `refunds.csv`",
    "```exit 2: no space left```", "> disk full", "> retry later", "<https://example.com/runs/41|View run 41>"])
# The first attachment holds every part known to carry no words, beside every part Slack shows.
ATTACHMENTS = [
    {"color": "#36a64f", "fallback": "never shown", "pretext": "Before the bar", "author_name": "The nightly job",
     "author_link": "https://example.com/jobs/nightly", "author_icon": "https://example.com/job.png", "title": "Run 41",
     "title_link": "https://example.com/runs/41", "text": "The body",
     "fields": [{"title": "Step", "value": "copy", "short": True}], "image_url": "https://example.com/c.png",
     "thumb_url": "https://example.com/t.png", "footer": "Harbor", "footer_icon": "https://example.com/h.png",
     "ts": 1796689928, "mrkdwn_in": ["text"]},
    {"title": "No link here"},
    {"blocks": [{"type": "section", "text": text("mrkdwn", "Inside an attachment")},
                {"type": "actions", "elements": [button("Hold the queue")]}]},
]
UNDER = "\n".join(["Before the bar", "The nightly job", "<https://example.com/runs/41|Run 41>", "The body", "*Step*", "copy",
                   "Harbor", "*No link here*", "Inside an attachment"])

def said(name, expected, read, *given):
    try:
        got = read(*given)
    except chrome_frame._Unread as err:
        got = "UNREAD %s" % err
    except Exception as err:  # a reader that cannot be called as asked is a failed case, not a lost run
        got = "ERROR %r" % err
    unread = isinstance(expected, str) and expected.startswith("UNREAD ")
    print("%s=%s" % (name, "ok" if (got.startswith("UNREAD ") and expected[7:] in got if unread else got == expected)
                     else "got %r" % (got,)))

def labels_of(read, *given):
    """The labels of the buttons that act, which a reader leaves in the list it is handed."""
    labels = []
    read(*given, labels)
    return labels

said("blocks", SHOWN, chrome_frame._slack_blocks_text, BLOCKS, "its message")
said("attachments", UNDER, chrome_frame._slack_attachments_text, ATTACHMENTS)
said("labels.blocks", ["Retry the export"], labels_of, chrome_frame._slack_blocks_text, BLOCKS, "its message")
said("labels.attachments", ["Hold the queue"], labels_of, chrome_frame._slack_attachments_text, ATTACHMENTS)
for name, blocks, needle in [
        ("input", [{"type": "input"}], '"input"'),
        ("emptysection", [{"type": "section"}], "neither"),
        ("plainmarkup", [{"type": "section", "text": text("plain_text", "*bold* here")}], "plain_text holding markup"),
        ("select", [{"type": "actions", "elements": [{"type": "static_select"}]}], '"static_select"'),
        ("noelements", [{"type": "context", "elements": "x"}], '"elements"'),
        ("richdate", [{"type": "rich_text", "elements": [{"type": "rich_text_section", "elements": [{"type": "date", "timestamp": 1}]}]}], "date"),
        ("nolist", "none", "no list"),
        ("barelabel", [{"type": "header", "text": "x"}], "no text object")]:
    said("unread." + name, "UNREAD " + needle, chrome_frame._slack_blocks_text, blocks, "its message")
for name, attachments, needle in [
        ("oldbuttons", [{"actions": [{"type": "button", "text": "Go"}]}], '"actions"'),
        ("numbertext", [{"text": 3}], '"text"'),
        ("nolist", "none", "no list"),
        ("fields", [{"fields": "x"}], '"fields"'),
        ("unknownpart", [{"author_subname": "the nightly job"}], '"author_subname"'),
        ("authornumber", [{"author_name": 3}], '"author_name"'),
        ("fieldtitlelist", [{"fields": [{"title": ["Step"], "value": "copy"}]}], '"title"'),
        ("fieldvaluenumber", [{"fields": [{"title": "Files", "value": 3}]}], '"value"'),
        ("fieldunknownpart", [{"fields": [{"title": "Step", "value": "copy", "note": "x"}]}], '"note"'),
        ("linknotext", [{"title": "Run 41", "title_link": 41}], '"title_link"')]:
    said("unread.attachment." + name, "UNREAD " + needle, chrome_frame._slack_attachments_text, attachments)
PY
shown() { sed -n "/^$1=/{s///p;q;}" "$TMP/shown.txt"; } # shown <name> -> what the reader said of that case
check_eq "each type of block is read as Slack shows it: a header bold, fields and context as lines, a link button as its link, rich text with its marks" \
  "ok" "$(shown blocks)"
check_eq "an attachment's older fields and its blocks are read in the order Slack lays them out, its author line among them, and the parts that carry no words add none" \
  "ok" "$(shown attachments)"
check_eq "the label of a button that acts is kept, to be counted toward the wording" "ok" "$(shown labels.blocks)"
check_eq "and so is one inside an attachment's blocks" "ok" "$(shown labels.attachments)"
for c in input emptysection plainmarkup select noelements richdate nolist barelabel attachment.oldbuttons attachment.numbertext attachment.nolist attachment.fields \
    attachment.unknownpart attachment.authornumber attachment.fieldtitlelist attachment.fieldvaluenumber attachment.fieldunknownpart attachment.linknotext; do
  check_eq "a part the tool cannot read is said, never skipped: $c" "ok" "$(shown "unread.$c")"
done
# Slack shows a text sent with its markup off as typed, asterisks and all, so its first line is never bold.
refused "a message sent with its markup off" "s['variants'][0]['message']['mrkdwn'] = False" 'tab "Names the step"' '"mrkdwn"'

# A tab carries one message, the one the tool judges. Another beside it (a reply, a recovery, a list)
# would be drawn unjudged, so the tab is refused whether or not that one would pass.
refused "a tab carrying a reply that fails beside a message that passes" \
  "s['variants'][0]['reply'] = {'text': 'Run the retry: the nightly export stopped at the copy step.'}" \
  'tab "Names the step"' '"reply"'
check "it says where the second message goes" "a tab of its own" "$REFUSED_OUT"
refused "a tab carrying a list of messages" "s['variants'][0]['messages'] = [dict(s['variants'][1]['message'])]" \
  'tab "Names the step"' '"messages"'
refused "a second message deeper in the tab" "s['variants'][1]['thread'] = {'replies': [{'blocks': []}]}" \
  'tab "Names the fix"' '"thread"'
refused "a tab carrying text beside its message" "s['variants'][1]['text'] = 'Nightly export failed'" 'tab "Names the fix"' '"text"'
# The page hands the drawing the texts that were judged, and no other.
built "a round of three messages that pass" ""
python3 - "$R/built.html" "$R/built.json" > "$TMP/handed.txt" 2>&1 <<'PY'
import json, re, sys
page = open(sys.argv[1], encoding="utf-8").read()
texts = [v["message"]["text"] for v in json.load(open(sys.argv[2], encoding="utf-8"))["variants"]]
# Each option's document is carried in the page as a JSON string, so the line is read through one.
found = re.search(r'SlackMock\.checked = (\[.*?\]);\\n', page)
if not found:
    print("no SlackMock.checked line on the page")
else:
    handed = json.loads(json.loads('"%s"' % found.group(1)))
    print("handed" if handed == texts else "handed %r" % handed)
PY
check_eq "the page hands the drawing each judged text, and only those" "handed" "$(cat "$TMP/handed.txt")"

# The project's record of what one alert may do beyond the standard, each entry with Dan's date.
printf '# date      alert key       what it allows\n2026-11-18  export-late  own-zone\n' > "$P/slack-alerts-record.txt"
OWN="s['variants'][0]['message']['text'] = '*The nightly export has not run since 3:05 AM MT*\n<https://example.com/runs/41|View run 41>'"
RECORD="s['record'] = 'slack-alerts-record.txt'; s['alertKeys'] = ['export-stopped', 'export-late']; [v.update(alert='export-stopped') for v in s['variants']]"
refused "a time in a zone other than ET, with no record" "$OWN" 'tab "Names the step"' "time-format"
built "the same message as the alert the project's record allows its own zone" "$OWN; $RECORD; s['variants'][0]['alert'] = 'export-late'"
refused "the same message as an alert the record allows nothing" "$OWN; $RECORD" 'tab "Names the step"' "time-format"
refused "a tab naming no alert where the spec names a record" "$RECORD; s['variants'][1].pop('alert')" 'tab "Names the fix"' '"alert"'
refused "a tab naming an alert that is not among the spec's alert keys" "$RECORD; s['variants'][1]['alert'] = 'export-gone'" \
  '"export-gone"' "export-stopped, export-late"
refused "a record with no alert keys" "$RECORD; s.pop('alertKeys')" '"alertKeys"'
refused "a tab naming an alert where the spec names no record" "s['variants'][0]['alert'] = 'export-stopped'" '"record"'
refused "a record that is not there" "$RECORD; s['record'] = 'gone.txt'" "gone.txt"
refused "a record outside the project" "$RECORD; s['record'] = '../round/builder.js'" "outside the project"
printf '2026-11-18  export-late  own-zone\nexport-stopped  own-zone\n' > "$P/bad-record.txt"
refused "a record the checker cannot read as written" "$RECORD; s['record'] = 'bad-record.txt'" "bad-record.txt" "line 2"

STEPS="['Reconcile each signature with its row & mark it \$(touch $TMP/ran) \`touch $TMP/ran\`', 'Check the \"seal\", then sign the card and send it to the front desk by noon', 'Compare every scanned page against the signed copy\nthat is kept on file']"
ESCAPED="[' '.join(n.split()).replace('&', '&amp;') for n in $STEPS]"
LISTED="s['variants'][0]['message']['text'] = '\n'.join(['*Order 4410 is waiting on 3 steps nobody has started*'] + ['• ' + n for n in $ESCAPED] + ['<https://example.com/orders/4410|View order 4410>'])"
NAMES="s['variants'][0]['names'] = $STEPS"
refused "a list of long names the tab does not list" "$LISTED" 'tab "Names the step"' "wording-length"
built "the same list with its names beside the message" "$LISTED; $NAMES"
check_eq "and a name that reads as a command is run by nothing" "absent" "$(there "$TMP/ran")"
refused "a list of long names under a field the tool does not know" "$LISTED; s['variants'][0]['listedNames'] = $STEPS" \
  'tab "Names the step"' "wording-length"
refused "a listed name the message does not hold" "$LISTED; $NAMES + ['Reconcile each signature twice']" \
  'tab "Names the step"' '"Reconcile each signature twice"'
refused "a name listed beside a sentence on its line" \
  "$LISTED; $NAMES; s['variants'][0]['message']['text'] = s['variants'][0]['message']['text'].replace('front desk by noon', 'front desk by noon. Nobody has started it, and nobody has said why it is still waiting after two days of asking')" \
  'tab "Names the step"' "wording-length"
for shape in "'Reconcile each signature'" "[4]" "['']" "None" "{'step': 'Reconcile each signature'}"; do
  refused "names that are no list of texts: $shape" "s['variants'][0]['names'] = $shape" 'tab "Names the step"' '"names"'
done
IN_BLOCKS="$LISTED; $NAMES; s['variants'][0]['message']['blocks'] = [{'type': 'section', 'text': {'type': 'mrkdwn', 'text': s['variants'][0]['message']['text']}}]; s['variants'][0]['message']['text'] = '*Order 4410 is waiting on 3 steps nobody has started*\n<https://example.com/orders/4410|View order 4410>'"
built "names that stand in the blocks and not in the text beside them" "$IN_BLOCKS"
refused "a listed name that stands in neither the text nor the blocks" "$IN_BLOCKS; s['variants'][0]['names'].append('Reconcile each signature twice')" \
  'tab "Names the step"' 'Reconcile each signature twice'
round "$R/unwritten.json" "$LISTED; $NAMES"
python3 - "$DIR" "$R/unwritten.json" "$TMP/no-such-folder" > "$TMP/unwritten.txt" 2>&1 <<'PY'
import json, os, sys, tempfile
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import chrome_frame
spec = json.load(open(sys.argv[2], encoding="utf-8"))
tempfile.tempdir = sys.argv[3]
try:
    chrome_frame.slack_wording(spec, os.path.dirname(sys.argv[2]), [("tab %s" % v["name"], v) for v in spec["variants"]], "round")
    print("DREW")
except chrome_frame.ChromeError as err:
    print("REFUSED: %s" % err)
PY
out="$(cat "$TMP/unwritten.txt")"
check "names that cannot be written to a file refuse the round, saying so" "REFUSED: the names of tab Names the step could not be written to a file for the slack-alerts checker" "$out"
check_not "and the checker is not blamed" "could not be started" "$out"
check "the switcher's own help says where a tab lists its names" '"names":' "$(sed -n '1,/^import /p' "$SWITCHER")"

# A copy of the tool with no slack-alerts skill beside it cannot judge a message, so it draws none.
mkdir -p "$TMP/nochecker"
cp -RL "$DIR" "$TMP/nochecker/design-rounds"
round "$R/failing.json" "$FAILING"
lone() { python3 "$TMP/nochecker/design-rounds/make-switcher.py" "$1" "$TMP/nochecker/out.html" 2>&1; } # lone <spec>
out="$(lone "$R/spec.json")"; rc=$?
check_eq "a Slack round is refused where the checker is not there" "2" "$rc"
check "naming the file it looked for" "slack-alerts/check_alert.py" "$out"
check "and how to put it back" "claude-sync pull" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
mkdir -p "$TMP/nochecker/slack-alerts"
printf 'import sys\nsys.stderr.write("the stand in checker broke\\n")\nsys.exit(3)\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/spec.json")"; rc=$?
check_eq "a checker that ends as neither a pass nor a fail refuses the round" "2" "$rc"
check "saying how it ended" "exit 3" "$out"
check "and what it said" "the stand in checker broke" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
printf 'import sys\nsys.exit(1)\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/spec.json")"; rc=$?
check_eq "a checker that fails a message and names no rule refuses the round" "2" "$rc"
check "saying it named none" "named no rule" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
printf 'raise ValueError("the stand in checker crashed")\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/spec.json")"; rc=$?
check_eq "a checker that crashes refuses the round" "2" "$rc"
check "and the refusal keeps what it said" "the stand in checker crashed" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
# A pass is the checker's own OK line with exit 0, never exit 0 alone: an emptied checker file exits 0
# having read nothing.
: > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/failing.json")"; rc=$?
check_eq "an empty checker file, which exits 0 and says nothing, refuses the round" "2" "$rc"
check "saying the checker gave no OK line" 'no "OK:" line' "$out"
check "and that it said nothing" "It said: nothing" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
out="$(lone "$R/spec.json")"; rc=$?
check_eq "and it refuses a round whose messages would pass, since none was judged" "2" "$rc"
printf 'print("FAIL first-line-bold: said by a checker that exits 0")\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/failing.json")"; rc=$?
check_eq "a checker that exits 0 and prints a failure refuses the round" "2" "$rc"
check "naming what the checker said" "said by a checker that exits 0" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
printf 'print("FAIL first-line-bold: a failure before the pass")\nprint("OK: wording 1 of 200 characters")\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/failing.json")"; rc=$?
check_eq "a checker that prints a failure and then its OK line refuses the round" "2" "$rc"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
printf 'print("OK: wording 1 of 200 characters")\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/failing.json")"; rc=$?
check_eq "the checker that is run is the one beside the tool: a stand in passing everything, in the checker's own words, lets a failing message through" "0" "$rc"
rm -f "$TMP/nochecker/out.html" "$TMP/nochecker/out.picker.json"
# The labels of buttons that act are counted from the checker's own OK line, so a pass worded any
# other way, on a message with such a button, cannot be counted and is refused.
printf 'print("OK: passed")\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(lone "$R/spec.json")"; rc=$?
check_eq "a pass that gives no count refuses a round holding a button that acts" "2" "$rc"
check "saying the labels could not be counted" "could not be counted toward the wording" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
# A checker that never ends is stopped, and the round is refused. The wait is set short here.
printf 'import time\ntime.sleep(30)\n' > "$TMP/nochecker/slack-alerts/check_alert.py"
out="$(DESIGN_ROUNDS_SLACK_CHECK_SECONDS=1 python3 "$TMP/nochecker/design-rounds/make-switcher.py" "$R/spec.json" "$TMP/nochecker/out.html" 2>&1)"; rc=$?
check_eq "a checker that does not end refuses the round" "2" "$rc"
check "saying how long it was given" "did not end within 1 second" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/nochecker/out.html")"
out="$(DESIGN_ROUNDS_SLACK_CHECK_SECONDS=soon python3 "$SWITCHER" "$R/spec.json" "$TMP/soon.html" 2>&1)"; rc=$?
check_eq "a wait that is not a number of seconds refuses the round" "2" "$rc"
check "naming the setting" "DESIGN_ROUNDS_SLACK_CHECK_SECONDS" "$out"
check_eq "and no page is written" "absent" "$(there "$TMP/soon.html")"
# A checker that cannot be started at all: the tool's own reader is handed a Python that is not there.
python3 - "$DIR" "$R/spec.json" "$TMP/no-python-here" > "$TMP/unstarted.txt" 2>&1 <<'PY'
import json, os, sys
sys.dont_write_bytecode = True  # the module is carried by the sync: leave no cache beside it
sys.path.insert(0, sys.argv[1])
import chrome_frame
spec = json.load(open(sys.argv[2], encoding="utf-8"))
sys.executable = sys.argv[3]
try:
    chrome_frame.slack_wording(spec, os.path.dirname(sys.argv[2]), [("tab %s" % v["name"], v) for v in spec["variants"]], "round")
    print("DREW")
except chrome_frame.ChromeError as err:
    print("REFUSED: %s" % err)
PY
out="$(cat "$TMP/unstarted.txt")"
check "a checker that cannot be started refuses the round" "REFUSED: the slack-alerts checker could not be started" "$out"
check "naming the checker's file" "slack-alerts/check_alert.py" "$out"

# --- 4. the committed example is what the tool produces today, and each of its wordings passes ---

EX="$DIR/example-slack"
out="$(run "$EX/spec.json" "$TMP/example-now.html")"; rc=$?
check_eq "the Slack example builds" "0" "$rc"
check "with its three wordings" "options=3 keys=1,2,3" "$out"
# Each wording is also handed to the checker by itself, as the kind its tab names, so the example is
# held by the checker's own verdict and not only by the tool's reading of it.
python3 - "$EX/spec.json" "$TMP" <<'PY'
import json, sys
for n, v in enumerate(json.load(open(sys.argv[1], encoding="utf-8"))["variants"], 1):
    open("%s/example-%d.txt" % (sys.argv[2], n), "w", encoding="utf-8").write(v["message"]["text"])
    open("%s/example-%d.kind" % (sys.argv[2], n), "w", encoding="utf-8").write(str(v.get("kind", "")))
PY
for n in 1 2 3; do
  out="$(python3 "$CHECKER" --kind "$(cat "$TMP/example-$n.kind" 2>/dev/null)" --app "Harbor Alerts" "$TMP/example-$n.txt" 2>&1)"; rc=$?
  check_eq "wording $n of the Slack example passes the checker as the kind its tab names" "0" "$rc"
  [ "$rc" = 0 ] || echo "  the checker said: ${out:0:400}"
done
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

    # A message sent with blocks: none is drawn yet, and the message says so where they would be.
    is "no block is drawn, and none of a block's words" blocks.drawn "0/false"
    is "the message's text is drawn, read as Slack's markup" blocks.text "Nightly export failed"
    is "a line in the message, on both themes, counts the blocks and names their types once each" blocks.line \
      "4 blocks are not drawn yet: header, section, actions.|4 blocks are not drawn yet: header, section, actions."
    is "the line sits under the text" blocks.line.under.text "true"
    is "the line is the drawing's own on both themes, never either theme of Slack" blocks.line.own "true"
    is "and is outlined with dashes, as nothing in Slack is" blocks.line.dashed "dashed"
    is "the strip says Slack shows the blocks in place of the text drawn" blocks.notes \
      "Message 1 is sent with blocks, which Slack shows in place of its text. Blocks are not drawn yet, so the text drawn is the one Slack shows in a notification."
    is "a message beside it that has no blocks carries no such line" blocksonly.first "0/one"
    is "a message of blocks with no text draws the line alone" blocksonly.line "1 block is not drawn yet: section."
    is "and the strip says none of its words are drawn" blocksonly.notes \
      "Message 2 is sent with blocks and no text. Blocks are not drawn yet, so none of its words are drawn."

    # What else is not drawn is said, once per option, and the rest is still drawn.
    is "what is not drawn is said in one strip, not one per theme" notdrawn.strips "1"
    is "one line for each thing left out" notdrawn.count "4"
    for word in attachments username icon_emoji thread; do
      is "the strip names: $word" "notdrawn.names.$word" "true"
    done
    is "the text beside it is still drawn" notdrawn.rest.drawn "kept"
    is "and the sender stays the app" notdrawn.sender "Slack app"

    # Mentions, emoji and bare links inside text.
    is "mentions are drawn as mentions" inline.mentions "@here|@U012AB3CD|#deploys|@oncall"
    is "a known emoji code, :+1: included, is drawn as its emoji" inline.emoji "2"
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
    for c in no_messages no_channel an_unknown_option an_empty_message blocks_that_are_no_list a_block_with_no_type; do
      is "the drawing refuses ${c//_/ }, naming it" "refused.$c" "refused"
    done
    is "the drawing puts one name on the page" globals "SlackMock"

    # Only a text the round tool judged is drawn (claude-config#5091).
    is "a text the tool handed over is drawn" checked.judged "drawn"
    check "a second message whose text was not handed over is refused, by its place" "SlackMock: message 2" "$(val checked.reply)"
    check "saying the checker never judged it" "never judged" "$(val checked.reply)"
    check "and quoting the text" "A reply nobody judged" "$(val checked.reply)"
    check "a judged text with words added is refused" "never judged" "$(val checked.changed)"
    check "an empty list draws no text" "never judged" "$(val checked.emptylist)"
    check "a drawing handed no list draws no text" "SlackMock.checked" "$(val checked.nolist)"
    check "nor one handed null for it" "SlackMock.checked" "$(val checked.nulllist)"
    check "a text is not taken for the list, where a part of it would be found" "SlackMock.checked" "$(val checked.textforlist)"
    is "a message of blocks alone, none of whose words are drawn, is still counted" checked.blocksalone "drawn"
  fi

  # A builder that draws a text its tab does not carry: the tool judged the tabs' messages, hands the
  # drawing those texts and no way to add one, and the frame draws nothing.
  cat > "$R/stray.js" <<'JS'
function buildScreen(variant) {
  var messages = [variant.message];
  if (variant.key === "2") messages.push({ text: "A reply the tool was never handed" });
  if (variant.key === "3") { SlackMock.checked = ["Words the builder judged for itself"]; messages = [{ text: "Words the builder judged for itself" }]; }
  return SlackMock.channel({ channel: "ops-alerts", messages: messages });
}
JS
  round "$R/stray.json" "s['builder'] = 'stray.js'"
  out="$(run "$R/stray.json" "$R/stray.html")"; rc=$?
  if [[ "$rc" = 0 && -s "$R/stray.html" ]]; then
    python3 - "$R/stray.html" <<'PROBEPY'
import sys
page = open(sys.argv[1], encoding="utf-8").read()
harness = """
<script>
setTimeout(function () {
  var frames = document.querySelectorAll("#dr-stage iframe");
  var drawn = Array.prototype.map.call(frames, function (f) {
    var d = f.contentDocument, w = f.contentWindow, said = w && w.DR_FRAME;
    return (said && said.built ? "built" : "threw") + ":" + (d ? d.querySelectorAll(".slack-pane").length : -1) +
      ":" + (w && w.SlackMock && Array.isArray(w.SlackMock.checked) ? w.SlackMock.checked.length : "none") +
      ":" + (said && !said.built ? said.why : "");
  });
  var out = document.createElement("pre"); out.id = "PROBE";
  out.textContent = drawn.join("|");
  document.body.append(out);
}, 800);
</script>
"""
open(sys.argv[1] + ".probe.html", "w", encoding="utf-8").write(page.replace("</body>", harness + "</body>"))
PROBEPY
    got="$(dump "$R/stray.html.probe.html" | python3 -c 'import sys,re,html; m=re.search(r"<pre id=\"PROBE\">(.*?)</pre>", sys.stdin.read(), re.S); print(html.unescape(m.group(1)) if m else "NO-PROBE")')"
    IFS='|' read -r one two three <<< "$got"
    check_eq "in a built round, a tab drawing only its own message is drawn, from the three texts the tool handed over" "built:2:3:" "$one"
    check "a tab whose builder adds a reply the tool was not handed draws nothing" "threw:0:3:SlackMock: message 2" "$two"
    check "and its frame says the reply was never judged" "A reply the tool was never handed" "$two"
    check "a builder cannot hand the drawing a text of its own" "threw:0:3:" "$three"
  else
    fail=$((fail + 1)); echo "FAIL: the round whose builder draws an unjudged text was not built, so it could not be measured: ${out:0:300}"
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
      ":" + (d ? d.querySelectorAll(".slack-light .slack-undrawn").length : -1);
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
