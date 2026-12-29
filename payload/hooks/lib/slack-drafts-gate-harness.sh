#!/usr/bin/env bash

HOOK="$DIR/slack-drafts-only-gate.sh"
# The gate's switched off refusal of a file run by a path it cannot work out (#2683) is switched on
# only where run_ur asks for it, never by whatever the caller's environment holds. A file sourced by
# one is refused either way (#2538).
unset SLACK_GATE_UNWORKED_PATHS
NUDGE="$(cd "$DIR/.." && pwd)/skills/nudge/nudge.py"

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no slack-drafts-only-gate.sh beside this suite at $DIR, so no Slack send is refused."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT
# The gate keeps the judgements it allowed in a cache (claude-config#2918). Every case in this suite
# runs with one of its own, so the cache is in front of every judgement below, and none of them reads
# or writes the cache in this Mac's ~/.claude/state. The cost checks each start from an empty one, so
# they measure a cold judgement.
export SLACK_GATE_CACHE_DIR="$T/gate-cache"
unset SLACK_GATE_CACHE_TRACE

SEND_INPUT='{"channel_id": "C0TEST1", "thread_ts": "1730000000.000100", "message": "hello"}'

# The totals and the agreed result line run-all-tests.sh reads, returning 1 when anything failed,
# so a suite whose last command this is exits as it should.
sdg_harness_result() {
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
}

cat > "$T/alert.py" <<'PY'
import json, urllib.request
req = urllib.request.Request("https://slack.com/api/chat.postMessage", data=json.dumps({"text": "hi"}).encode())
urllib.request.urlopen(req)
PY
mkdir -p "$T/copy"
cp "$NUDGE" "$T/copy/nudge.py"
mkdir -p "$T/ds/proj"
printf '%s\n' '{"type":"user","message":{"content":"curl -X POST https://slack.com/api/chat.postMessage -d text=hi"}}' \
  '{"type":"assistant","message":{"content":"the gate refuses hooks.slack.com too"}}' > "$T/ds/session.jsonl"
printf '%s\n' '{"keys":{}}' > "$T/ds/claude-issue-findings.session.manifest"
printf '%s\n' '{"url": "https://slack.com/api/chat.postMessage", "text": "hi"}' > "$T/ds/msg.json"
printf '%s\n' 'curl -s -X POST https://hooks.slack.com/services/T0/B0/x -d text=hi' > "$T/ds/hook.conf"
mkdir -p "$T/sv/posts/lib" "$T/sv/quiet/lib"
cp "$T/ds/hook.conf" "$T/sv/posts/lib/x.sh"
printf '%s\n' 'echo "hi"' > "$T/sv/quiet/lib/x.sh"
printf '%s\n' '[{"number":2302,"title":"Refuse chat.postMessage from every session"}]' > "$T/ds/issues.json"
printf '%s\n' 'const fs = require("fs");' 'const rows = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));' \
  'console.log(rows.map((r) => r.title).join(", "));' > "$T/ds/titles.js"
printf '%s\n' 'import json, sys' 'print(len(json.load(open(sys.argv[1]))))' > "$T/ds/count.py"
printf '%s\n' 'const fs = require("fs");' 'const m = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));' \
  'await fetch(m.url, { method: "POST", body: JSON.stringify({ text: m.text }) });' > "$T/ds/post.mjs"
printf '%s\n' 'import json, sys, urllib.request' 'm = json.load(open(sys.argv[1]))' \
  'urllib.request.urlopen(urllib.request.Request(m["url"], data=m["text"].encode()))' > "$T/ds/post.py"
mkdir -p "$T/cp/sub" "$T/cp/tools" "$T/cp/bin"
printf '%s\n' "curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage" > "$T/cp/post.txt"
printf '%s\n' "echo hello" > "$T/cp/plain.txt"
printf '%s\n' "curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage" > "$T/cp/tools/post.sh"
printf '%s\n' "import urllib.request" "urllib.request.urlopen('https://slack.com/api/chat.postMessage')" > "$T/cp/post.txt.py"
printf '%s\n' "curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage" > "$T/cp/old.sh"
POST="curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage"
sdg_python_runs_files() {
  IP="$T/g3397"
  mkdir -p "$IP"
  printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' > "$IP/posts.py"
  printf '%s\n' 'print(1)' > "$IP/quiet.py"
  printf '%s\n' "$POST" > "$IP/post.sh"
  printf '%s\n' 'echo hi' > "$IP/calm.sh"
  O="$T/g3539"
  mkdir -p "$O/onpath"
  cp "$IP/posts.py" "$O/posts.py"
  cp "$IP/quiet.py" "$O/quiet.py"
  cp "$IP/quiet.py" "$O/quietmod.py"
  cp "$IP/post.sh" "$O/sends3539.sh"
  cp "$IP/calm.sh" "$O/calm.sh"
  mkdir -p "$O/dashm"
  cp "$IP/posts.py" "$O/dashm/-m"
  cp "$IP/quiet.py" "$O/dashm/quietmod.py"
  cp "$IP/quiet.py" "$O/dashm/quiet.py"
  cp "$IP/quiet.py" "$O/dashm/-quiet.py"
  cp "$IP/posts.py" "$O/-post.py"
  cp "$IP/quiet.py" "$O/-quiet.py"
  cp "$IP/posts.py" "$O/doc.py"
  cp "$IP/quiet.py" "$O/tic.py"
  printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[1])' > "$O/handed.py"
  printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[2])' > "$O/handed2.py"
  printf '%s\n' 'python3 posts.py -m x' > "$O/run.sh"
  printf '%s\n' 'python3 quiet.py -m x' > "$O/runcalm.sh"
  printf '%s\n' 'fetch("https://slack.com/api/chat.postMessage", {method: "POST", body: "x"})' > "$O/post.js"
  printf '%s\n' 'console.log(1)' > "$O/calm.js"
  printf '%s\n' 'require "net/http"' 'Net::HTTP.post(URI("https://slack.com/api/chat.postMessage"), "x")' > "$O/post.rb"
  printf '%s\n' 'puts 1' > "$O/calm.rb"
  printf '%s\n' 'use LWP::UserAgent;' 'LWP::UserAgent->new->post("https://slack.com/api/chat.postMessage");' > "$O/post.pl"
  printf '%s\n' 'print 1;' > "$O/calm.pl"
  printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=b"x")' 'class Loud(Warning): pass' > "$O/onpath/warnmod.py"
  printf '%s\n' 'class Loud(Warning): pass' > "$O/onpath/calmwarn.py"
  H="$T/g3600"
  mkdir -p "$H/onpath"
  cp "$IP/posts.py" "$H/posts.py"
  cp "$IP/quiet.py" "$H/quiet.py"
  cp "$IP/quiet.py" "$H/quietmod.py"
  cp "$IP/posts.py" "$H/startup3600.py"
  cp "$IP/quiet.py" "$H/calmstart3600.py"
  cp "$IP/posts.py" "$H/startnoext3600"
  cp "$IP/quiet.py" "$H/calmnoext3600"
  cp "$IP/posts.py" "$H/-post.py"
  cp "$IP/quiet.py" "$H/-quiet.py"
  cp "$O/onpath/warnmod.py" "$H/onpath/warnmod.py"
  cp "$O/onpath/calmwarn.py" "$H/onpath/calmwarn.py"
  cp "$O/onpath/warnmod.py" "$H/herewarn.py"
  cp "$O/onpath/calmwarn.py" "$H/herecalm.py"
  cp "$O/handed.py" "$H/handed.py"
  cp "$IP/post.sh" "$H/sends3600.sh"
  cp "$IP/calm.sh" "$H/calm3600.sh"
  cp "$IP/post.sh" "$H/-sends3600.sh"
  cp "$IP/calm.sh" "$H/-calm3600.sh"
  cp "$IP/post.sh" "$H/-x"
  printf '%s\n' 'bash -- "$1"' > "$H/runs3600.sh"
  printf '%s\n' 'python3 quiet.py' > "$H/runpy3600.sh"
  printf '%s\n' 'python3 -i quiet.py < posts.py' > "$H/runi3600.sh"
  printf '%s\n' 'python3 -i quiet.py < quiet.py' > "$H/runicalm3600.sh"
  for ext in js rb pl; do
    cp "$O/post.$ext" "$H/post.$ext"
    cp "$O/calm.$ext" "$H/calm.$ext"
    cp "$O/post.$ext" "$H/-post.$ext"
    cp "$O/calm.$ext" "$H/-calm.$ext"
  done
}
# The gate as it was before #3255, for the checks of that change to be seen to fail on (L1): a copy
# that holds no reading (ONCE False in slack_drafts_only_gate.py), so it parses a Python text again
# for each reading of it. The switch found and turned, or the copy is the gate itself and every
# check that must fail on it would be a pass of nothing (L100).
unheld_made="$T/unheld-gate"
mkdir -p "$unheld_made" && cp "$HOOK" "$unheld_made/" && cp -RL "$DIR/lib" "$unheld_made/lib" \
  && sed 's/^ONCE = True$/ONCE = False/' "$DIR/slack_drafts_only_gate.py" > "$unheld_made/slack_drafts_only_gate.py"
# The checkout's own claude-sync, found by the one shared test (lib/checkout-root.sh, #1663); installed
# in ~/.claude there is no checkout, and the clone the sync runs from is read instead.
CS=""
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
for c in "${REPO:+$REPO/claude-sync}" "$HOME/claude-config-sync/claude-sync"; do
  if [ -n "$c" ] && [ -f "$c" ]; then CS="$c"; break; fi
done
