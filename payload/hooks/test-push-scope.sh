#!/usr/bin/env bash
# Tests for how a hook payload's command is read, and therefore for whether a
# push is seen as a push at all (claude-config#97).
#
# A newline is a command separator in shell, exactly like a semicolon. Every
# parse_payload flattened it to a SPACE, and ps_is_git_push then split the
# command on && || ; and | and asked whether each segment STARTS with git push.
# A push written on its own line was glued onto the previous segment, so it
# started with whatever that segment started with, and the gate exited 0 without
# looking at anything. Not refused, not warned: unseen, which is indistinguishable
# from a push that was judged and allowed (L98, L184).
#
# That is the shape a heredoc commit message forces, because the heredoc has to
# close before the next command can start, so it is the commonest shape here
# rather than an exotic one.
#
# The functions under test are taken out of the real files rather than restated,
# so this cannot pass against a copy that has drifted.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
LIB="$DIR/lib/push-scope.sh"
GATE="$DIR/require-tests-before-push.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

# shellcheck source=lib/push-scope.sh
. "$LIB" || { echo "FAIL: cannot source $LIB"; exit 1; }
# The exit the five questions push-scope-notice.sh asks answer no with (claude-config#3120), compared
# as text, so a library without it fails each case rather than stopping the suite under set -u.
NO="${PS_NO:-unset}"

# The whole chain a hook runs: a JSON payload in, a verdict on whether this is a
# push out. Asked this way rather than of ps_is_git_push alone, because the
# defect lived in the step BEFORE it and a test of the splitter on its own would
# have passed throughout (L3).
payload_for() { # payload_for <command text> [cwd]
  python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))' \
    "$1" "${2:-}"
}

seen_as_push() { # seen_as_push <command text>
  local parsed cmd
  parsed="$(ps_parse_payload "$(payload_for "$1")" segmented)" || return 2
  cmd="${parsed%%$'\x1f'*}"
  ps_is_git_push "$cmd"
}

want_push()    { if seen_as_push "$1"; then check "$2" ok; else check "$2" "not seen as a push"; fi; }
want_notpush() { if seen_as_push "$1"; then check "$2" "seen as a push"; else check "$2" ok; fi; }

# The shape that was invisible: a heredoc commit message, then the push on the
# next line, because the heredoc cannot be followed by && on the same line.
want_push "$(printf 'git add -A && git commit -q -F - <<%sMSG%s\nsome message\nMSG\ngit push -u origin branch' "'" "'")" \
  "#97 a push on the line after a heredoc commit is seen"
want_push "$(printf 'git add -A && git commit -q -m "x"\ngit push')" \
  "#97 a push on its own line after a commit is seen"
want_push "$(printf 'echo one\necho two\ngit push --force-with-lease')" \
  "#97 a push on the last of several lines is seen"

# The shapes that already worked must keep working.
want_push 'git push' \
  "#97 a bare push is still seen"
want_push 'git add -A && git commit -m "x" && git push' \
  "#97 a push joined with && is still seen"
want_push 'cd /tmp/x; git push origin main' \
  "#97 a push after a semicolon is still seen"

# And it must not start seeing pushes that are not there, or every gate fires on
# every command and they all get switched off (L36).
want_notpush 'git status' \
  "#97 an unrelated command is not a push"
want_notpush "$(printf 'git add -A\ngit commit -m "mentions git push in the message"')" \
  "#97 a push named inside an argument is not a push"
want_notpush "$(printf 'echo one\necho two')" \
  "#97 several lines with no push in them are not a push"

# A heredoc BODY line that begins with the words is NOT a push (claude-config#532). It used to be
# accepted as one, on the reasoning that the splitter could not tell a body from a command and a
# gate running needlessly is the safer error. It was not safe: an issue whose body quoted a push was
# refused by a push gate, which then judged the wrong repository. The body is now read as the text
# it is, and the push that FOLLOWS a heredoc is still seen (the #97 case above, and the apostrophe
# case below, which is the one a plain quote tracker gets wrong).
want_notpush "$(printf 'git commit -F - <<%sMSG%s\ngit push is what this message talks about\nMSG' "'" "'")" \
  "#532 a heredoc body line that reads like a push is not a push"
want_push "$(printf 'git commit -F - <<%sMSG%s\nit isn%st balanced\nMSG\ngit push' "'" "'" "'")" \
  "#532 a push after a heredoc whose body has an apostrophe is still seen"
want_push "$(printf 'git commit -F - <<-MSG\n\tindented body\n\tMSG\ngit push' )" \
  "#532 a push after a tab stripped heredoc is still seen"
# A heredoc that never closes is not skipped: skipping to the end would hide a push that follows,
# and hiding a push is the direction that ships unjudged work.
want_push "$(printf 'cat <<MSG\nno closing line here\ngit push')" \
  "#532 an unclosed heredoc hides nothing after it"

# A push written INSIDE a quoted argument is not a push: filing this very issue was refused because
# its body quoted the reproduction (claude-config#532, L673).
want_notpush 'gh issue create --title x --body "repro: cd ~/a && git push origin main"' \
  "#532 a push quoted inside a double quoted argument is not a push"
want_notpush "gh issue create --body 'first; git push; last'" \
  "#532 a push quoted inside a single quoted argument is not a push"
want_notpush 'echo "say \"hi\" && git push"' \
  "#532 an escaped quote does not end the quoted argument early"
want_push "git commit -m 'msg with && inside' && git push" \
  "#532 a quoted separator does not hide the real push after it"
want_push 'git commit -m "it'"'"'s done" && git push' \
  "#532 an apostrophe inside double quotes does not open a quote"
# A quote that never closes is not trusted to hide anything: the crude split runs instead, and the
# gate fires on a push it cannot read cleanly, which is the direction #97 settled.
want_push 'git add "app/copy.ts && git commit -qm copy && git push' \
  "#532 an unclosed quote falls back to the split that sees the push"

# ---------------------------------------------------------------------------
# One definition, two modes (claude-config#102). Six hooks each had their own copy
# of this, three flattening a newline and three not, which is how the defect above
# came to live in exactly the three that guard a push.
# ---------------------------------------------------------------------------
two_line="$(printf 'echo one\necho two')"
seg="$(ps_parse_payload "$(payload_for "$two_line" /tmp/somewhere)" segmented)"
raw="$(ps_parse_payload "$(payload_for "$two_line" /tmp/somewhere)" raw)"
seg_cmd="${seg%%$'\x1f'*}"; seg_cwd="${seg#*$'\x1f'}"
raw_cmd="${raw%%$'\x1f'*}"; raw_cwd="${raw#*$'\x1f'}"
[ "$seg_cmd" = "echo one; echo two" ] \
  && check "segmented mode turns a newline into a separator" ok \
  || check "segmented mode turns a newline into a separator" "got [$seg_cmd]"
[ "$raw_cmd" = "$two_line" ] \
  && check "raw mode leaves the command exactly as typed" ok \
  || check "raw mode leaves the command exactly as typed" "got [$raw_cmd]"
# Both modes carry the working directory, so every caller reads one shape. Losing it
# is not visible in the command half, and the gate uses it to find the repository at
# all: without it the whole hook exits silently.
[ "$seg_cwd" = "/tmp/somewhere" ] && [ "$raw_cwd" = "/tmp/somewhere" ] \
  && check "both modes carry the working directory" ok \
  || check "both modes carry the working directory" "segmented=[$seg_cwd] raw=[$raw_cwd]"
ps_parse_payload "$(payload_for "echo hi")" sideways >/dev/null 2>&1
[ "$?" -eq 2 ] \
  && check "an unknown mode is refused rather than guessed at" ok \
  || check "an unknown mode is refused rather than guessed at" "it answered anyway"
bad_json="$(ps_parse_payload 'not json at all' segmented 2>/dev/null)"; bad_rc=$?
[ "$bad_rc" -ne 0 ] || [ -z "$bad_json" ] \
  && check "a payload that does not parse does not answer with a command" ok \
  || check "a payload that does not parse does not answer with a command" "rc=$bad_rc out=[$bad_json]"

# ---------------------------------------------------------------------------
# A lone surrogate escape (claude-config#1944). jq 1.7.1 rejects a WHOLE payload holding one, such
# as \ud800 with no low half after it, so every gate reading the payload with jq read nothing and
# six merge gates let gh pr merge through. The reader swaps each lone one for \ufffd before anything
# parses the text, the rule #1900 applied to a byte that is not UTF-8. The payloads are written as
# literal JSON text here, since that is the only place the escape exists.
# ---------------------------------------------------------------------------
lone='{"tool_name":"Bash","tool_input":{"command":"gh pr merge 5 --squash","description":"cut \ud800 here"},"cwd":"/tmp/x"}'
# Measured first, so a red below is about the reader and not about this machine's jq (L411).
if printf '%s' "$lone" | jq -e . >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED #1944 this machine's jq reads a lone surrogate escape, so the fault the reader exists for is not shown here"
else
  check "this machine's jq rejects a lone surrogate escape (the fault #1944 is about)" ok
fi
declare -F ps_clean_payload >/dev/null && declare -F ps_read_payload >/dev/null \
  && check "#1944 the library defines ps_clean_payload and ps_read_payload" ok \
  || check "#1944 the library defines ps_clean_payload and ps_read_payload" "missing"
lone_parsed="$(ps_parse_payload "$lone" raw 2>/dev/null)"; lone_rc=$?
[ "$lone_rc" -eq 0 ] && [ "${lone_parsed%%$'\x1f'*}" = "gh pr merge 5 --squash" ] \
  && check "#1944 ps_parse_payload reads a payload holding a lone surrogate escape" ok \
  || check "#1944 ps_parse_payload reads a payload holding a lone surrogate escape" "rc=$lone_rc out=[$lone_parsed]"
read_back="$(printf '%s' "$lone" | ps_read_payload 2>/dev/null)"
printf '%s' "$read_back" | jq -e . >/dev/null 2>&1 \
  && check "#1944 ps_read_payload hands back a payload jq parses" ok \
  || check "#1944 ps_read_payload hands back a payload jq parses" "got [$read_back]"
[ "$(printf '%s' "$read_back" | jq -r '.tool_input.description' 2>/dev/null)" = "cut $(printf '\xef\xbf\xbd') here" ] \
  && check "#1944 the lone escape becomes U+FFFD and nothing else moves" ok \
  || check "#1944 the lone escape becomes U+FFFD and nothing else moves" "got [$read_back]"

# clean_case <description> <input> <expected output>: ps_clean_payload with whichever readers PATH
# holds, so each case is run under both halves of the reader below.
clean_case() {
  local got; got="$(ps_clean_payload "$2" 2>/dev/null)"
  [ "$got" = "$3" ] && check "$1" ok || check "$1" "got [$got] want [$3]"
}
clean_cases() { # clean_cases <which reader>
  clean_case "#1944 ($1) a lone high half becomes \\ufffd" 'a\ud800b' 'a\ufffdb'
  clean_case "#1944 ($1) a lone low half becomes \\ufffd" 'a\udc00b' 'a\ufffdb'
  clean_case "#1944 ($1) a high half followed by a non low escape becomes \\ufffd, and the escape after it stays" 'a\uD83D\u0041' 'a\ufffd\u0041'
  clean_case "#1944 ($1) a whole pair stays a pair" 'a\ud83d\ude00b' 'a\ud83d\ude00b'
  clean_case "#1944 ($1) a pair in capitals stays a pair" 'a\uD83D\uDE00b' 'a\uD83D\uDE00b'
  clean_case "#1944 ($1) an escaped backslash before ud800 is text, not an escape" 'a\\ud800b' 'a\\ud800b'
  clean_case "#1944 ($1) three backslashes are an escaped one and then an escape" 'a\\\ud800b' 'a\\\ufffdb'
  clean_case "#1944 ($1) a low half after an escaped high half's text is still lone" 'a\\ud800\udc00' 'a\\ud800\ufffd'
  clean_case "#1944 ($1) two lone halves in a row are two replacements" '\udc00\ud800' '\ufffd\ufffd'
  clean_case "#1944 ($1) text with no escape at all is handed back untouched" '{"a":"b \\ c"}' '{"a":"b \\ c"}'
  # A byte that is not UTF-8 beside the escape: python3 leaves it as it was, for the next reader to
  # replace as #1900 settled, and jq reading the text raw replaces it with U+FFFD itself, which is
  # what jq parsing it would have done. Either way it is never dropped and never refused.
  local bytes want="$2"; bytes="$(printf 'x\xff\\ud800')"
  [ "$(ps_clean_payload "$bytes" | od -An -tx1 | tr -d ' \n')" = "$want" ] \
    && check "#1944 ($1) a byte that is not UTF-8 beside the escape is kept or made U+FFFD" ok \
    || check "#1944 ($1) a byte that is not UTF-8 beside the escape is kept or made U+FFFD" "got $(ps_clean_payload "$bytes" | od -An -tx1 | tr -d ' \n') want $want"
}
clean_cases "default PATH" 78ff5c7566666664
# Each reader on its own: a machine holding only jq, and one holding only python3, both still read
# the payload, so neither half may depend on the other (ps_reader_missing jq python3).
SCOPE_TOOLS="$(mktemp -d "${TMPDIR:-/tmp}/psclean.XXXXXXXX")"
mkdir -p "$SCOPE_TOOLS/jq-only" "$SCOPE_TOOLS/py-only"
for t in cat od tr; do
  ln -s "$(command -v "$t")" "$SCOPE_TOOLS/jq-only/$t"
  ln -s "$(command -v "$t")" "$SCOPE_TOOLS/py-only/$t"
done
ln -s "$(command -v jq)" "$SCOPE_TOOLS/jq-only/jq"
ln -s "$(command -v python3)" "$SCOPE_TOOLS/py-only/python3"
PATH="$SCOPE_TOOLS/jq-only" clean_cases "jq alone" 78efbfbd5c7566666664
PATH="$SCOPE_TOOLS/py-only" clean_cases "python3 alone" 78ff5c7566666664
only_jq="$(PATH="$SCOPE_TOOLS/jq-only" ps_parse_payload "$lone" raw 2>/dev/null)"
[ "${only_jq%%$'\x1f'*}" = "gh pr merge 5 --squash" ] \
  && check "#1944 with jq alone the payload holding the escape is read" ok \
  || check "#1944 with jq alone the payload holding the escape is read" "got [$only_jq]"
# A payload nothing can parse for any other reason (claude-config#1922): the gate refuses it when the
# raw text names what it judges, and lets anything else through, which is #1900's rule for a library
# that would not load. The override, read from the raw text the same way, still passes it.
unparsed(){ # unparsed <payload> -> RC and OUT, from a subshell, since the helper exits
  OUT="$( ps_unparsed_refuse "$1" demo-gate.sh SKIP_DEMO_CHECK "a push" '*push*' 2>&1 )"; RC=$?
}
unparsed '{"tool_name":"Bash","tool_input":{"command":"git push origin x"'
[ "$RC" -eq 2 ] && check "#1922 an unparseable payload naming a push is refused" ok || check "#1922 an unparseable payload naming a push is refused" "rc=$RC out=[$OUT]"
case "$OUT" in *demo-gate.sh*payload*SKIP_DEMO_CHECK=1*) check "#1922 the refusal names the gate, the payload and the override" ok ;; *) check "#1922 the refusal names the gate, the payload and the override" "out=[$OUT]" ;; esac
unparsed '{"tool_name":"Bash","tool_input":{"command":"ls -la"'
[ "$RC" -eq 0 ] && [ -z "$OUT" ] && check "#1922 an unparseable payload naming nothing judged passes" ok || check "#1922 an unparseable payload naming nothing judged passes" "rc=$RC out=[$OUT]"
unparsed '{"tool_name":"Bash","tool_input":{"command":"SKIP_DEMO_CHECK=1 git push origin x"'
[ "$RC" -eq 0 ] && check "#1922 the override still passes an unparseable payload" ok || check "#1922 the override still passes an unparseable payload" "rc=$RC out=[$OUT]"
OUT="$( ps_unparsed_refuse '{"x"' demo-gate.sh - "a merge" '*merge*' '*Merge*' 2>&1 )"; RC=$?
[ "$RC" -eq 0 ] && check "#1922 with no override and no judged word it passes" ok || check "#1922 with no override and no judged word it passes" "rc=$RC"
OUT="$( ps_unparsed_refuse '{"gh pr Merge"' demo-gate.sh - "a merge" '*merge*' '*Merge*' 2>&1 )"; RC=$?
[ "$RC" -eq 2 ] && case "$OUT" in *OVERRIDE*|*=1*) false ;; *) true ;; esac \
  && check "#1922 any one of the words is enough, and a gate with no override offers none" ok \
  || check "#1922 any one of the words is enough, and a gate with no override offers none" "rc=$RC out=[$OUT]"

# JSON that parses but is not shaped like a call (claude-config#2057). ps_payload_unread gives one
# answer whichever reader it has: unreadable for a payload that is not an object, an input that is
# not an object, or the judged field there and not text; readable for text, an absent field, or no
# input at all. ps_payload_text joins a list of words into the command they make, and decodes an
# input sent as one JSON string, so the refusal finds a push in either.
for u in '[{"tool_input":{"command":"ls"}}]|0' '{"tool_input":"{\"command\": \"ls\"}"}|0' \
         '{"tool_input":{"command":["ls","-la"]}}|0' '{"tool_input":{"command":{"a":1}}}|0' \
         '{"tool_input":{"command":"ls"}}|1' '{"tool_input":{}}|1' '{"tool_name":"Bash"}|1' \
         '{"tool_input":{"message":["a"]}}|1' 'not json|0'; do
  for up in "$SCOPE_TOOLS/jq-only" "$SCOPE_TOOLS/py-only"; do
    PATH="$up" ps_payload_unread "${u%|*}" command; urc=$?
    [ "$urc" = "${u##*|}" ] && check "#2057 ps_payload_unread on ${u%|*} with ${up##*/}" ok \
      || check "#2057 ps_payload_unread on ${u%|*} with ${up##*/}" "got $urc, want ${u##*|}"
  done
done
PATH="$SCOPE_TOOLS/py-only" ps_payload_unread '{"tool_input":{"message":["a"]}}' message
[ "$?" -eq 0 ] && check "#2057 ps_payload_unread judges the field it is given" ok || check "#2057 ps_payload_unread judges the field it is given" "message as a list read as text"
for tp in "$SCOPE_TOOLS/jq-only" "$SCOPE_TOOLS/py-only"; do
  unparsed_text="$(PATH="$tp" ps_payload_text '{"tool_input":{"command":["git","push","origin","x"]}}')"
  case "$unparsed_text" in *"git push origin x"*) check "#2057 a list of words reads as the command they make with ${tp##*/}" ok ;; *) check "#2057 a list of words reads as the command they make with ${tp##*/}" "got [$unparsed_text]" ;; esac
  unparsed_text="$(PATH="$tp" ps_payload_text '{"tool_input":"{\"command\": \"git push origin x\"}"}')"
  case "$unparsed_text" in *$'\n'"git push origin x"*) check "#2057 an input sent as one JSON string is decoded with ${tp##*/}" ok ;; *) check "#2057 an input sent as one JSON string is decoded with ${tp##*/}" "got [$unparsed_text]" ;; esac
done
OUT="$( ps_unparsed_refuse '{"tool_input":{"command":["git","push","origin","x"]}}' demo-gate.sh - "a push" '*git push*' 2>&1 )"; RC=$?
[ "$RC" -eq 2 ] && check "#2057 a push sent as a list of words is refused by the shared refusal" ok || check "#2057 a push sent as a list of words is refused by the shared refusal" "rc=$RC out=[$OUT]"
OUT="$( ps_unparsed_refuse '' demo-gate.sh - "a push" '*git push*' 2>&1 )"; RC=$?
[ "$RC" -eq 0 ] && check "#2057 an empty payload names nothing and passes (#1922)" ok || check "#2057 an empty payload names nothing and passes (#1922)" "rc=$RC out=[$OUT]"

# A big payload carrying many escaped backslashes and many lone escapes is read quickly by either
# half: the cleaning runs only when the text could hold one, and then once over the whole text.
big="$(python3 -c 'import json; print(json.dumps({"tool_input": {"command": "echo x", "content": "a\\\\b \ud800 " * 20000}}))')"
for big_path in "$PATH" "$SCOPE_TOOLS/jq-only" "$SCOPE_TOOLS/py-only"; do
  wall_begin "big-payload-${big_path##*/}"
  big_out="$(PATH="$big_path" ps_parse_payload "$big" raw 2>/dev/null)"
  wall_within 5; big_rc=$?
  [ "${big_out%%$'\x1f'*}" = "echo x" ] && [ "$big_rc" = 0 ] \
    && check "#1944 ($big_path) a payload of 20,000 escaped backslashes and 20,000 lone escapes is read within 5 seconds of a quiet Mac's work" ok \
    || check "#1944 ($big_path) a payload of 20,000 escaped backslashes and 20,000 lone escapes is read within 5 seconds of a quiet Mac's work" "$WALL_SAID, got [${big_out:0:80}]"
done
rm -rf "$SCOPE_TOOLS"

# And nothing may keep a private copy. Derived from the files rather than from a list
# of the hooks somebody remembered, because a copy added later is exempt from exactly
# the check meant to catch it (L96).
own_copies="$(grep -l '^parse_payload() {' "$DIR"/*.sh 2>/dev/null | tr '\n' ' ')"
case "$own_copies" in *[![:space:]]*) own_copies_found=1 ;; *) own_copies_found=0 ;; esac
[ "$own_copies_found" -eq 0 ] \
  && check "no hook keeps its own copy of the payload reader" ok \
  || check "no hook keeps its own copy of the payload reader" "still defined in: $own_copies"
users="$(grep -l 'ps_parse_payload' "$DIR"/*.sh 2>/dev/null | grep -c . || true)"
[ "${users:-0}" -ge 6 ] \
  && check "and the hooks that read one go through the library" ok \
  || check "and the hooks that read one go through the library" "only $users use it"

# ---------------------------------------------------------------------------
# End to end, through the whole hook against a real repository, because
# classifying the command correctly is only half of it: the verdict is what
# ships (L3). Two payloads carrying the SAME work, one joined with && and one
# split across lines, must reach the same verdict. Measured on the old code the
# first exits 2 and the second exits 0, which is the defect.
# ---------------------------------------------------------------------------
E2E="$(mktemp -d)"
trap 'rm -rf "$E2E"' EXIT
# The gate records every push it reaches (claude-config#1075); these are not real pushes.
export PUSH_GATE_LEDGER_DIR="$E2E/ledger"
(
  cd "$E2E" || exit 1
  git init -q .
  git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  mkdir -p src
  printf 'print("one")\n' > src/thing.py
  git add -A
  git -c user.email=t@t -c user.name=t commit -q -m seed
  git init -q --bare "$E2E/remote.git"
  git remote add origin "$E2E/remote.git"
  git push -q -u origin HEAD 2>/dev/null
  printf 'print("two")\n' >> src/thing.py
) >/dev/null 2>&1

e2e_verdict() { # e2e_verdict <command text> -> prints the hook's exit code
  local rc=0
  python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))'     "$1" "$E2E" | bash "$GATE" >/dev/null 2>&1 || rc=$?
  printf '%s' "$rc"
}

_p="git push"
e2e_amp="$(e2e_verdict "git add -A && git commit -q -m x && $_p origin HEAD")"
e2e_nl="$(e2e_verdict "$(printf 'git add -A && git commit -q -m x\n%s origin HEAD' "$_p")")"
[ "$e2e_amp" = "2" ] \
  && check "#97 the gate refuses an untested change written on one line" ok \
  || check "#97 the gate refuses an untested change written on one line" "exit=$e2e_amp"
[ "$e2e_nl" = "2" ] \
  && check "#97 and refuses the same change with the push on its own line" ok \
  || check "#97 and refuses the same change with the push on its own line" "exit=$e2e_nl"
# The shell runs the substitutions in the body of a heredoc whose end marker is unquoted, so a push
# there is judged (claude-config#2053); a quoted marker keeps the body text, which pushes nothing.
e2e_hd="$(e2e_verdict $'git add -A && git commit -q -m x\ncat <<EOF\n$('"$_p"$' origin HEAD)\nEOF')"
[ "$e2e_hd" = "2" ] \
  && check "#2053 the gate refuses the same change pushed in an unquoted heredoc body's substitution" ok \
  || check "#2053 the gate refuses the same change pushed in an unquoted heredoc body's substitution" "exit=$e2e_hd"
e2e_hdq="$(e2e_verdict $'cat <<\'EOF\'\n$('"$_p"$' origin HEAD)\nEOF')"
[ "$e2e_hdq" = "0" ] \
  && check "#2053 control: the same in a quoted heredoc body is text, and passes" ok \
  || check "#2053 control: the same in a quoted heredoc body is text, and passes" "exit=$e2e_hdq"

# --- ps_base_ref (claude-config#339): the ref a push is judged AGAINST. Three push gates need the
#     same answer and it used to be written out inside one of them, so a second gate would have
#     been a second copy, and two answers to "what is this push compared with" drift invisibly.
BR="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-baseref.XXXXXXXX")"
case "${BR%/}" in ''|/|"${HOME%/}") echo "refusing: throwaway came back as '$BR'" >&2; exit 2 ;; esac
trap 'rm -rf "$BR"' EXIT
git init -q "$BR/r" 2>/dev/null
( cd "$BR/r" && printf 'x\n' > f && git add f && git -c user.email=p@l -c user.name=p commit -qm seed ) >/dev/null 2>&1

# With no upstream and no remote at all, it falls through to the local names it knows.
got="$( cd "$BR/r" && ps_base_ref || true )"
[ "$got" = "main" ] || [ "$got" = "master" ] \
  && check "ps_base_ref falls back to the local default branch" ok \
  || check "ps_base_ref falls back to the local default branch" "got=$got"

# And it prefers what the remote itself says over guessing from a list of names.
( cd "$BR/r" && git branch -f origin/zeta HEAD && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/zeta ) >/dev/null 2>&1
got2="$( cd "$BR/r" && ps_base_ref || true )"
[ "$got2" = "origin/zeta" ] \
  && check "ps_base_ref prefers the remote's own default branch" ok \
  || check "ps_base_ref prefers the remote's own default branch" "got=$got2"

# Nothing at all to compare with is a refusal, never a guess: "judge against HEAD~1" and "judge
# nothing" are different decisions and the gates do not make them the same way.
git init -q "$BR/empty" 2>/dev/null
( cd "$BR/empty" && ps_base_ref ) >/dev/null 2>&1 \
  && check "ps_base_ref refuses when there is nothing to compare with" "it returned 0" \
  || check "ps_base_ref refuses when there is nothing to compare with" ok

# A LONG COMMAND, read under pipefail (claude-config#403). The four questions below piped the
# command into a quiet grep, which leaves on its first match. With the match near the start of a
# command longer than a pipe buffer, the writer was killed holding the rest, and under the pipefail
# every hook sourcing this library sets, the pipeline reported that death: the override or the
# commit it had just found read as absent (L183). A heredoc commit message is exactly this shape.
# This suite runs under pipefail itself, so it asks in the same conditions the hooks do.
#
# The CONTROL is the same command short: every answer must be yes there too, so a failure below is
# the size and not a pattern that never matched (L159).
# shellcheck source=lib/bounded-run.sh
. "$DIR/lib/bounded-run.sh" || { echo "FAIL: cannot source $DIR/lib/bounded-run.sh"; exit 1; }
LONG_BOUND=60
LONG_BOUND_ADDS=240
LONG_BOUND_READ_ADDS=15
LONG_CLOCK="$(wall_deadline 300)"
long_bounded() {
  local limit="$1"; shift
  rm -f "$BR/long-cpu"
  bounded_run "$LONG_CLOCK" perl -e '
    my ($limit, $into) = splice(@ARGV, 0, 2);
    my $status = system("bash", "-c", "ulimit -t $limit; exec \"\$@\"", "limited", @ARGV);
    my (undef, undef, $user, $system) = times;
    open(my $file, ">", $into) or exit 126;
    printf {$file} "%d", 1000 * ($user + $system);
    close($file) or exit 126;
    exit($status & 127 ? 128 + ($status & 127) : $status >> 8);' "$limit" "$BR/long-cpu" "$@"
  LONG_CPU="$(cat "$BR/long-cpu" 2>/dev/null)"
  if [ "$BOUNDED_RC" = 124 ]; then
    LONG_SAID="still running after ${LONG_CLOCK}s by the clock"
  elif [ -z "$LONG_CPU" ]; then
    LONG_SAID="exit $BOUNDED_RC, and its processor time could not be read"
    BOUNDED_RC=126
  else
    LONG_SAID="exit $BOUNDED_RC after ${LONG_CPU}ms of processor time, against a limit of ${limit}s"
    [ "$LONG_CPU" -le $((limit * 1000)) ] || BOUNDED_RC=152
  fi
}
# shellcheck disable=SC2016  # the child shell expands these, not this one
LONG_ASK='set -uo pipefail; . "$1" || exit 9; cmd="$(cat "$2")"; "$3" "$cmd" "$4" | tr "\n" "|"'
long_bounded 1 bash -c 'sleep 3; echo waited'
[ "$BOUNDED_RC" = 0 ] && [ "$BOUNDED_OUT" = waited ] \
  && check "#5738 a reading that waits longer than its limit on a busy machine is not failed for the wait" ok \
  || check "#5738 a reading that waits longer than its limit on a busy machine is not failed for the wait" "$LONG_SAID"
long_bounded 1 bash -c 'while :; do :; done'
[ "$BOUNDED_RC" != 0 ] && case "$LONG_SAID" in *"of processor time, against a limit of 1s"*) true ;; *) false ;; esac \
  && check "#5738 one process that works past its limit is failed, for the work it did" ok \
  || check "#5738 one process that works past its limit is failed, for the work it did" "$LONG_SAID"
long_bounded 1 bash -c 'for n in 1 2 3 4; do perl -e "1 while (times)[0] < 0.6"; done'
[ "$BOUNDED_RC" != 0 ] && case "$LONG_SAID" in *"of processor time, against a limit of 1s"*) true ;; *) false ;; esac \
  && check "#5738 several processes each inside the limit are failed when their work adds up past it" ok \
  || check "#5738 several processes each inside the limit are failed when their work adds up past it" "$LONG_SAID"
LONG_CLOCK=2 long_bounded 60 sleep 30
[ "$BOUNDED_RC" = 124 ] && [ "$LONG_SAID" = "still running after 2s by the clock" ] \
  && check "#5738 a reading that never returns is still ended by the clock" ok \
  || check "#5738 a reading that never returns is still ended by the clock" "exit $BOUNDED_RC, $LONG_SAID"
long_within() {
  printf '%s' "$3" > "$BR/long-cmd.txt"
  long_bounded "$1" bash -c "$LONG_ASK" long "$LIB" "$BR/long-cmd.txt" "$2" "$BR/r"
  if [ "$BOUNDED_RC" = 0 ] && [ "${BOUNDED_OUT%|}" = "$4" ]; then check "$5" ok
  else check "$5" "$LONG_SAID, over ${#3} bytes, answer [${BOUNDED_OUT:0:60}]"; fi
}
LONG_TAIL="$(awk 'BEGIN{for(i=0;i<40000;i++) print "filler line of a long heredoc body " i}')"
for size in short long; do
  body=""; [ "$size" = long ] && body="$LONG_TAIL"
  long_cmd="SKIP_TEST_CHECK=1 git add a.txt && git commit -a -m \"\$(cat <<'EOF'
subject
$body
EOF
)\" && git push"
  ps_has_override "$long_cmd" SKIP_TEST_CHECK \
    && check "a $size command still carries its override" ok \
    || check "a $size command still carries its override" "read as absent over ${#long_cmd} bytes"
  ps_commit_in_chain "$long_cmd" \
    && check "a $size command still has its commit seen" ok \
    || check "a $size command still has its commit seen" "read as absent over ${#long_cmd} bytes"
  long_within "$LONG_BOUND_ADDS" ps_add_scope "$long_cmd" "TRACKED|a.txt" \
    "a $size command still has its add and its -a seen, inside the bound (#403, #3111)"
  printf '%s' "$long_cmd" > "$BR/long-cmd.txt"
  # shellcheck disable=SC2016  # the child shell expands these, not this one
  long_bounded "$LONG_BOUND_READ_ADDS" bash -c 'set -uo pipefail; . "$1" || exit 9; ps__read_adds "$(cat "$2")" scope | tr "\n" "|"' \
    long "$LIB" "$BR/long-cmd.txt"
  if [ "$BOUNDED_RC" = 0 ] && [ "${BOUNDED_OUT%|}" = "PATHS|a.txt" ]; then
    check "#3125 a $size command's adds are read inside ${LONG_BOUND_READ_ADDS}s of processor time" ok
  else
    check "#3125 a $size command's adds are read inside ${LONG_BOUND_READ_ADDS}s of processor time" "$LONG_SAID, over ${#long_cmd} bytes, answer [${BOUNDED_OUT:0:60}]"
  fi
  # What a push gate asks of a commit and a push in one command (claude-config#3111, #3112, #3113),
  # each with something to say, so a question that came back early with nothing does not pass.
  long_msg="\$(cat <<'EOF'
subject
$body
EOF
)"
  # TRACKED, not PATHS: an option holding an a is read as commit -a, which reads more (see
  # ps__commit_stages_all).
  long_within "$LONG_BOUND_ADDS" ps_add_scope "git commit --message=\"$long_msg\" a.txt && git push" "TRACKED|a.txt" \
    "#3111 a $size message glued to its option is no path, and the path after it is read inside the bound"
  long_within "$LONG_BOUND" ps_unread_write "cp b.txt a.txt && git add a.txt && git commit -m \"$long_msg\" && git push" "cp" \
    "#3113 a $size command is asked what it writes before it stages inside the bound"
  long_within "$LONG_BOUND" ps_unread_push_source "git commit -m \"$long_msg\" && git push origin nosuch" "unresolved nosuch" \
    "#3112 a $size command is asked what its push sends inside the bound"
done

# The trim itself: what closes a subshell or ends the command comes off the end of a word, the same
# answer as the pattern removal it stands in for, at any length.
for w in 'a.txt' 'a.txt)' 'a.txt;' 'a.txt}' ')' 'a}b)c' '' 'a b)c' '(a)'; do
  PS__WORD="not set"
  if declare -F ps__word_end >/dev/null; then ps__word_end "$w"; fi
  [ "$PS__WORD" = "${w%%[)\};]*}" ] \
    && check "#3111 the trim of [$w] is the pattern removal's answer" ok \
    || check "#3111 the trim of [$w] is the pattern removal's answer" "got [$PS__WORD]"
done
# shellcheck disable=SC2016  # the child shell expands these, not this one
LONG_TRIM='. "$1" || exit 9; w="$(cat "$2")"
ps__word_end "$w)"; printf "%s|" "${#PS__WORD}"
ps__word_end "$w;tail)"; printf "%s|" "${#PS__WORD}"
ps__word_end ");$w"; printf "%s|" "${#PS__WORD}"
ps__word_end "$w"; printf "%s" "${#PS__WORD}"'
printf '%s' "$LONG_TAIL" > "$BR/long-word.txt"
long_bounded "$LONG_BOUND" bash -c "$LONG_TRIM" long "$LIB" "$BR/long-word.txt"
[ "$BOUNDED_RC" = 0 ] && [ "$BOUNDED_OUT" = "${#LONG_TAIL}|${#LONG_TAIL}|0|${#LONG_TAIL}" ] \
  && check "#3111 a word of ${#LONG_TAIL} bytes is trimmed at its first closing mark inside the bound" ok \
  || check "#3111 a word of ${#LONG_TAIL} bytes is trimmed at its first closing mark inside the bound" "$LONG_SAID, lengths [${BOUNDED_OUT:0:60}]"

# ---------------------------------------------------------------------------
# Every ps_ function is defined exactly once (claude-config#440). ps_base_ref was written twice and
# bash kept the second, so the first and its comment read as live while nothing ran them, and the
# next edit to one would not have reached the other (L29, L30). Derived from the file, so a
# function added later is covered without anybody listing it (L96).
# ---------------------------------------------------------------------------
dup_defs="$(grep -Eo '^ps_[A-Za-z0-9_]+\(\)' "$LIB" | sort | uniq -d | tr '\n' ' ')"
def_count="$(grep -Ec '^ps_[A-Za-z0-9_]+\(\)' "$LIB")"
[ "${def_count:-0}" -ge 8 ] \
  && check "the define once check can see the library's functions" ok \
  || check "the define once check can see the library's functions" "found only $def_count definitions"
case "$dup_defs" in
  *[![:space:]]*) check "#440 every ps_ function is defined exactly once" "defined more than once: $dup_defs" ;;
  *) check "#440 every ps_ function is defined exactly once" ok ;;
esac

# ---------------------------------------------------------------------------
# ps_repo_dir reads a cd written inside a subshell or a group (claude-config#439). Its pattern
# wanted whitespace or a separator before the cd, so `(cd repo && git push)` fell through to the
# SESSION's directory and the gate judged, and refused, a repository the command never touched
# (L11). Each case sets the session directory to a DIFFERENT real repository, so a fall through is
# visible as the wrong answer rather than as no answer.
# ---------------------------------------------------------------------------
RD="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-repodir.XXXXXXXX")"
case "${RD%/}" in ''|/|"${HOME%/}") echo "refusing: throwaway came back as '$RD'" >&2; exit 2 ;; esac
git init -q "$RD/target" 2>/dev/null
git init -q "$RD/session" 2>/dev/null
mkdir -p "$RD/with space"
git init -q "$RD/with space/repo" 2>/dev/null
T="$RD/target"; S="$RD/session"

want_repo() { # want_repo <command> <expected dir> <description>
  local got
  got="$(ps_repo_dir "$1" "$S" || true)"
  [ "$got" = "$2" ] && check "$3" ok || check "$3" "resolved to [$got]"
}
want_repo "cd $T && git push" "$T" \
  "#439 control: a plain cd before the push is still read"
want_repo "(cd $T && git push)" "$T" \
  "#439 a cd inside a subshell names the repo"
want_repo "( cd $T && git push )" "$T" \
  "#439 a subshell with spaces inside its parentheses names the repo"
want_repo "{ cd $T; git push; }" "$T" \
  "#439 a cd inside a brace group names the repo"
want_repo "out=\$(cd $T && git push 2>&1); echo \"\$out\"" "$T" \
  "#439 a cd inside a command substitution names the repo"
want_repo "echo \"(cd $T && git push)\" && git push" "$S" \
  "#439 a subshell cd written inside a quoted string is not a cd"
want_repo "git commit -m 'then cd $T' && git push" "$S" \
  "#439 a cd written inside a single quoted message is not a cd"
want_repo "cd \"$RD/with space/repo\" && git push" "$RD/with space/repo" \
  "#439 a quoted path with a space in it is read whole"
# The commonest shape of all: a heredoc commit message whose body has an apostrophe in it, which
# leaves an unbalanced quote for any tokenizer that reads to the end (segmented, as a hook sees it).
want_repo "cd $T && git commit -q -F - <<'MSG'; it isn't balanced; MSG; git push" "$T" \
  "#439 a cd before a heredoc body with an apostrophe is still read"
want_repo "git push" "$S" \
  "#439 with no cd at all the session directory is used"

# A cd that IS named but cannot be read must refuse, never become the session directory
# (claude-config#532). The tokenizer does not expand a tilde, so `cd ~/repo` came back as the
# literal `~/repo`, failed the directory test, and the gate judged the SESSION's repository with
# full confidence: it quoted another project's docs back at a push that carried none of them.
# HOME is swapped and restored in THIS shell, not a subshell, which would discard the count.
REAL_HOME="$HOME"; HOME="$RD"
want_repo "cd ~/target && git push" "$T" \
  "#532 a tilde path is expanded against HOME"
HOME="$REAL_HOME"
got="$(ps_cd_target "cd ~/target && git push")"
[ "$got" = "$HOME/target" ] && check "#532 ps_cd_target expands a leading tilde" ok \
  || check "#532 ps_cd_target expands a leading tilde" "got [$got]"
me="$(id -un)"; my_home="$(python3 -c 'import pwd,os; print(pwd.getpwuid(os.getuid()).pw_dir)')"
got="$(ps_cd_target "cd ~$me/nowhere && git push")"
[ "$got" = "$my_home/nowhere" ] && check "#532 ps_cd_target expands a ~user tilde" ok \
  || check "#532 ps_cd_target expands a ~user tilde" "got [$got]"
got="$(ps_cd_target "cd a~b && git push")"
[ "$got" = "a~b" ] && check "#532 a tilde that does not lead the path is left alone" ok \
  || check "#532 a tilde that does not lead the path is left alone" "got [$got]"

refuses() { # refuses <command> <description>
  local got rc
  got="$(ps_repo_dir "$1" "$S" 2>"$RD/refuse.err")"; rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$got" ] && grep -q 'could not' "$RD/refuse.err"; then check "$2" ok
  else check "$2" "rc=$rc resolved to [$got], said [$(cat "$RD/refuse.err")]"; fi
}
refuses "cd $RD/no-such-dir && git push" \
  "#532 a cd to a missing directory refuses rather than judging the session repo"
refuses "cd \$SOMEWHERE && git push" \
  "#532 a cd to an unexpanded variable refuses rather than judging the session repo"
mkdir -p "$RD/plain-dir"
refuses "cd $RD/plain-dir && git push" \
  "#532 a cd to a directory that is not a repository refuses"
refuses "git -C $RD/no-such-dir push" \
  "#532 a git -C naming a missing directory refuses"
# A RELATIVE cd is relative to the session directory, not to wherever the hook runs, so refusing
# unreadable targets must not start refusing the ordinary relative form.
got="$(ps_repo_dir "cd target && git push" "$RD" 2>/dev/null)"
[ "$got" = "$RD/target" ] && check "#532 a relative cd resolves against the session directory" ok \
  || check "#532 a relative cd resolves against the session directory" "got [$got]"
got="$(ps_repo_dir "git -C target push" "$RD" 2>/dev/null)"
[ "$got" = "$RD/target" ] && check "#532 a relative git -C resolves against the session directory" ok \
  || check "#532 a relative git -C resolves against the session directory" "got [$got]"

# A QUOTED -C path, and one holding spaces, is read the way the shell reads it (claude-config#589).
# On 2026-09-29 an Ovation subagent pushed with `git -C "<worktree path>" push`; the pattern took the
# opening quote as part of the path, nothing resolved, and every global push gate stood down.
SP="$RD/with space/wt"
mkdir -p "$RD/with space"
git init -q "$SP" 2>/dev/null
for c in "git -C \"$SP\" push" \
         "git -C '$SP' push origin HEAD" \
         "rtk git -C \"$SP\" push" \
         "git -c core.quotepath=false -C \"$SP\" push" \
         "GIT_TRACE=0 git -C \"$SP\" push -u origin feat"; do
  got="$(ps_repo_dir "$c" "$S" 2>"$RD/quoted.err")"; rc=$?
  [ "$rc" -eq 0 ] && [ "$got" = "$SP" ] && check "#589 a quoted -C path with a space resolves: $c" ok \
    || check "#589 a quoted -C path with a space resolves: $c" "rc=$rc got [$got] said [$(cat "$RD/quoted.err")]"
done
# ...and before any of that, the push has to be SEEN as a push. The segment reader split on
# whitespace, so the skip after -C landed on the second half of the quoted path, read it as the
# subcommand, and every gate stood down at its first question (found by the lessons review of #778).
want_push "git -C \"$SP\" push" "#589 a push with a quoted -C path holding a space is seen"
want_push "git -C '$SP' push origin HEAD" "#589 a push with a single quoted -C path holding a space is seen"
want_push "git -c core.quotepath=false -C \"$SP\" push" "#589 a push with an option before a quoted -C path is seen"
want_push "rtk git -C \"$SP\" push" "#589 an rtk push with a quoted -C path is seen"
# The same word reader answers the pull request question, so a quoted assignment holding a space
# in front of `gh pr create` is still a creation (found by the lessons review of #778).
if ps_is_gh_pr_create 'GH_TOKEN="a b" gh pr create --fill'; then check "#589 a pr create after a quoted assignment with a space is seen" ok
else check "#589 a pr create after a quoted assignment with a space is seen" "not seen"; fi
if ps_is_gh_pr_create 'echo "gh pr create --fill"'; then check "#589 a pr create inside a quoted argument is still not a creation" "seen"
else check "#589 a pr create inside a quoted argument is still not a creation" ok; fi
# gh takes the subcommand's flags in front of it, and env or sudo can stand in front of gh or git
# (claude-config#1188): each is the same creation, push or commit.
for c in 'gh -R o/x pr create --fill' 'gh pr -R o/x create --fill' 'gh --repo=o/x pr create' \
         'rtk gh -R o/x pr create' 'env GH_TOKEN=x gh pr --repo o/x create' 'sudo -u dan gh -Ro/x pr create'; do
  if ps_is_gh_pr_create "$c"; then check "#1188 a pr create is seen: $c" ok; else check "#1188 a pr create is seen: $c" "not seen"; fi
done
# gh pr new is gh's other name for gh pr create (claude-config#2411): read by the one reading of gh's
# words (lib/shell-words.py gh_path), never by looking for the text create first.
for c in 'gh pr new --fill' 'gh -R o/x pr new --fill' 'rtk gh pr new --title t --body b' "sh -c 'gh pr new --fill'"; do
  if ps_is_gh_pr_create "$c"; then check "#2411 a pr new is seen as the creation it is: $c" ok; else check "#2411 a pr new is seen as the creation it is: $c" "not seen"; fi
done
if ps_is_gh_pr_create 'echo "gh pr new --fill"'; then check "#2411 a pr new inside a quoted argument is not a creation" "seen"
else check "#2411 a pr new inside a quoted argument is not a creation" ok; fi
if ps_is_gh_pr_create 'gh --fill pr create'; then check "#1188 a flag in front that takes pr, as gh reads it, is no pr create" "seen"
else check "#1188 a flag in front that takes pr, as gh reads it, is no pr create" ok; fi
for c in "env A=1 git push" "sudo git push origin main" "env -u X sudo -E git -C \"$SP\" push"; do
  if ps_is_git_push "$c"; then check "#1188 a push behind env or sudo is seen: $c" ok; else check "#1188 a push behind env or sudo is seen: $c" "not seen"; fi
done
if ps_is_git_commit "env A=1 git commit -m x"; then check "#1188 a commit behind env is seen" ok; else check "#1188 a commit behind env is seen" "not seen"; fi
got="$(ps_git_c_target "env A=1 git -C \"$SP\" push")"
[ "$got" = "$SP" ] && check "#1188 the -C directory of a push behind env is read" ok || check "#1188 the -C directory of a push behind env is read" "got [$got]"
got="$(ps_repo_dir "git -C \"$RD/target\" push" "$S" 2>/dev/null)"
[ "$got" = "$RD/target" ] && check "#589 a quoted -C path without a space resolves" ok \
  || check "#589 a quoted -C path without a space resolves" "got [$got]"
# A -C that is only MENTIONED (in an echo, or after the subcommand) is not where the push runs.
got="$(ps_repo_dir "echo \"git -C $RD/no-such-dir push\" && git push" "$RD/target" 2>/dev/null)"
[ "$got" = "$RD/target" ] && check "#589 a -C inside a quoted argument is not read as the push's directory" ok \
  || check "#589 a -C inside a quoted argument is not read as the push's directory" "got [$got]"
refuses "git -C \"$RD/no such dir\" push" \
  "#589 a quoted -C naming a missing directory refuses"
refuses "git -C \"\$WT\" push" \
  "#589 a quoted -C naming a variable refuses rather than judging the session repo"

# Finding the repo is only half of it: the same subshell has to be seen as a push at all, or every
# gate exits before it asks which repo. Its segment ends `git push)`, whose subcommand read as
# `push)`, so the push was invisible, which is indistinguishable from a push judged clean (L98).
want_push "(cd /tmp/x && git push)" \
  "#439 a push inside a subshell is seen"
want_push "( cd /tmp/x && git push )" \
  "#439 a push inside a spaced subshell is seen"
want_push "{ cd /tmp/x; git push; }" \
  "#439 a push inside a brace group is seen"
want_push "(git push origin main)" \
  "#439 a subshell that is only a push is seen"
want_push "(SKIP_X=1 git push)" \
  "#439 a subshell push with an inline variable is seen"
want_notpush "git commit -m \"(git push later)\"" \
  "#439 a parenthesised push inside a message is still not a push"
want_notpush "(cd /tmp/x && git status)" \
  "#439 a subshell with no push in it is not a push"

# ---------------------------------------------------------------------------
# The cd that governs a push is the LAST one the shell runs before it, in the same shell, on ANY
# line (claude-config#1017). ps_cd_target read only the first cd it met and stopped at the first
# thing its tokenizer could not read, so a cd after a heredoc whose body held an apostrophe was
# never seen, a cd written inside a heredoc body was taken for one, a first cd beat a later one, and
# a cd inside a subshell that had already closed still counted. Each answer fell back to, or
# landed in, a repository the push never touched, and on 2026-10-09 the push gate refused a push
# from one worktree twice with another repository's findings. Every case is asked twice, as the
# command was typed (real newlines, how the merge hooks read it) and as the push hooks read it
# (each newline flattened to "; "), and the session directory is a DIFFERENT repository, so a fall
# through shows as the wrong answer rather than no answer.
# ---------------------------------------------------------------------------
O="$RD/other"; git init -q "$O" 2>/dev/null
want_repo_both() { # want_repo_both <command as typed> <expected dir> <description>
  want_repo "$1" "$2" "$3 (as typed)"
  want_repo "${1//$'\n'/; }" "$2" "$3 (as a push hook reads it)"
}
want_repo_both $'echo hi\ncd '"$T"' && git push' "$T" \
  "#1017 the issue's reproduction: a cd on the line after another command is read"
want_repo_both $'cat > /dev/null <<\'EOF\'\nit\'s a note\nEOF\ncd '"$T"' && git push' "$T" \
  "#1017 a cd after a heredoc whose body has an apostrophe is read"
want_repo_both $'cat > /dev/null <<\'EOF\'\ncd '"$O"$'\nEOF\ngit push' "$S" \
  "#1017 a cd written inside a heredoc body is not a cd"
want_repo_both $'echo a\necho b\ncd '"$T"$'\ngit push' "$T" \
  "#1017 a cd on line 3 is read"
want_repo_both $'cd '"$O"$' && git status\ncd '"$T"' && git push' "$T" \
  "#1017 of two cds before the push, the last one wins"
want_repo_both "cd $T && git push && cd $O" "$T" \
  "#1017 a cd after the push does not govern it"
want_repo_both $'(cd '"$O"$' && git status)\ngit push' "$S" \
  "#1017 a cd inside a subshell that closed before the push does not govern it"
want_repo_both "(cd $O && git status) && (cd $T && git push)" "$T" \
  "#1017 a cd inside the push's own subshell governs it, a closed sibling's does not"
want_repo_both "top=\$(cd $O && pwd); git push" "$S" \
  "#1017 a cd inside a command substitution does not govern the push after it"
want_repo_both "cd $RD && cd target && git push" "$T" \
  "#1017 a relative cd is taken from the cd before it"
want_repo_both "cd $T && cd $O && cd - && git push" "$T" \
  "#1017 cd - returns to the directory the cd before it left"
want_repo_both $'# don\'t cd '"$O"$' here\ncd '"$T"$'\ngit push' "$T" \
  "#1017 a cd named inside a comment is not a cd"
want_repo_both $'git commit -m "$(cat <<\'EOF\'\nfix: cd '"$O"$' && git push "now"\nEOF\n)"\ncd '"$T"' && git push' "$T" \
  "#1017 a cd inside a heredoc body inside a command substitution is not a cd"
want_repo_both "echo 'cd $O' && git push" "$S" \
  "#1017 control: a cd inside a quoted string is still not a cd"

# The cd is the one in force for the action the CALLER asks about, so a hook judging a commit or a
# merge passes its own question and gets the directory that one runs in.
got="$(ps_cd_target "cd $T && git commit -m x; cd $O && git push" ps_is_git_commit)"
[ "$got" = "$T" ] && check "#1017 the cd for a commit is the one before the commit" ok \
  || check "#1017 the cd for a commit is the one before the commit" "got [$got]"
got="$(ps_cd_target "cd $T && git commit -m x; cd $O && git push")"
[ "$got" = "$O" ] && check "#1017 asked about nothing in particular, the cd is the push's" ok \
  || check "#1017 asked about nothing in particular, the cd is the push's" "got [$got]"
got="$(ps_cd_target "cd $T && git status")"
[ -z "$got" ] && check "#1017 a command with no push names no directory for one" ok \
  || check "#1017 a command with no push names no directory for one" "got [$got]"
got="$(ps_repo_dir "cd $T && git add -A; cd $O && git push" "$S" ps_is_git_add)"
[ "$got" = "$T" ] && check "#1017 ps_repo_dir asked about an add reads the add's cd" ok \
  || check "#1017 ps_repo_dir asked about an add reads the add's cd" "got [$got]"
# A `git -C` counts only on the action's own command, and is taken from the cd in force for it
# (lessons review of #1017). ps_repo_dir used to take the push's -C or else the FIRST git -C anywhere
# in the command, and ask it before any cd, so an unrelated `git -C <other> status` decided which
# repository a later push was judged in.
want_repo_both "git -C $O status; cd $T && git push" "$T" \
  "#1017 a git -C on another command does not decide the push's repository"
want_repo_both "cd $RD && git -C target push" "$T" \
  "#1017 a relative git -C on the push is taken from the cd in force for it"
want_repo_both "cd $O && git -C $T push" "$T" \
  "#1017 an absolute git -C on the push wins over the cd before it"
got="$(ps_repo_dir "git -C $O commit -m x && git push" "$S" ps_is_git_commit)"
[ "$got" = "$O" ] && check "#1017 asked about a commit, the commit's own -C decides" ok \
  || check "#1017 asked about a commit, the commit's own -C decides" "got [$got]"
want_repo "git -C $O commit -m x && git push" "$S" \
  "#1017 asked about the push, a commit's -C beside it decides nothing"
want_repo_both $'cat > /dev/null <<\'EOF\'\nit\'s a note\nEOF\ngit -C '"$T"' push' "$T" \
  "#1017 a git -C push after a heredoc whose body has an apostrophe is read"

# A push written after a reserved word is a push (#1017, folded in with Dan's approval): the walker
# took `then` or `do` for the command, so `if x; then git push; fi` and a push in a loop were seen
# by no push gate at all. The words looked past are lib/shell-words.py's own RESERVED list.
want_push 'if true; then git push; fi' \
  "#1017 a push after then is seen"
want_push $'while false; do\n  git push origin feat\ndone' \
  "#1017 a push after do, on its own line in a loop, is seen"
want_push 'if [ -n x ]; then :; else git push; fi' \
  "#1017 a push after else is seen"
want_push 'if git push; then echo ok; fi' \
  "#1017 a push that is an if's condition is seen"
want_push 'if false; then :; elif git push --dry-run; then :; fi' \
  "#1017 a push that is an elif's condition is seen"
want_push '! git push' \
  "#1017 a negated push is seen"
want_notpush 'if true; then echo "git push"; fi' \
  "#1017 a push quoted after then is still not a push"
if ps_is_gh_pr_create 'if true; then gh pr create --fill; fi'; then check "#1017 a pr create after then is seen" ok
else check "#1017 a pr create after then is seen" "not seen"; fi
if ps_is_git_commit $'for f in a b; do\n  git commit -m "$f"\ndone'; then check "#1017 a commit inside a loop is seen" ok
else check "#1017 a commit inside a loop is seen" "not seen"; fi
# A command after a heredoc opener on the same line, in text that holds real newlines (how the merge
# hooks read it): the "; " there is a separator, never the line break that starts the body (lessons
# review of #1017). The flattened text the push hooks read cannot tell the two apart.
if ps_is_git_push $'cat > /dev/null <<EOF; git push\nbody line\nEOF'; then
  check "#1017 a push after a heredoc opener and ; on the same line is seen" ok
else check "#1017 a push after a heredoc opener and ; on the same line is seen" "not seen"; fi
want_repo $'cat > /dev/null <<EOF; cd '"$T"$' && git push\nbody line\nEOF' "$T" \
  "#1017 the cd after a heredoc opener and ; on the same line governs the push"
if ps_is_git_push $'cat > /dev/null <<EOF; echo hi\ngit push is only body text\nEOF'; then
  check "#1017 and the body after it is still not a push" "seen as a push"
else check "#1017 and the body after it is still not a push" ok; fi
want_repo "for r in a; do git -C $T push; done" "$T" \
  "#1017 a git -C push right after do names its -C repository"
want_repo "git -C $RD -C target push" "$T" \
  "#1017 several -C compose the way git composes them"
want_repo_both $'cd '"$T"$'\nif true; then\n  git push\nfi' "$T" \
  "#1017 the cd before an if governs the push inside it"

# ---------------------------------------------------------------------------
# EVERY action in a command is judged, not only the first (claude-config#1062). ps__action_record
# returned the first command performing the action, so in `cd A && git push; cd B && git push` the
# second push, in another repository, was judged by no gate at all. Every gate judges one repository
# per command, so ps_repo_dir now refuses a command whose actions run in more than one, by name and
# with exit 2, the answer every gate already treats as "nothing judged here", and ps_repo_dirs lists
# each distinct one for a caller that can act on several.
# ---------------------------------------------------------------------------
spans() { # spans <command> <description> [predicate]
  local got rc
  got="$(ps_repo_dir "$1" "$S" ${3:+"$3"} 2>"$RD/span.err")"; rc=$?
  if [ "$rc" -eq 2 ] && [ -z "$got" ] && grep -q 'more than one repository' "$RD/span.err" \
    && grep -qF "$T" "$RD/span.err"; then check "$2" ok
  else check "$2" "rc=$rc resolved to [$got], said [$(cat "$RD/span.err")]"; fi
}
# The exact sentence, so the list of repositories is seen whole: it was joined with a trailing
# separator, "(A, B, )" (merge time lessons review of #1072).
ps_repo_dir "cd $T && git push; cd $O && git push" "$S" >/dev/null 2>"$RD/span.err"
want_sentence="push-scope: this command runs a git push in more than one repository ($T, $O), and every gate judges one repository per command, so judging only the first would let the rest through unjudged. Nothing was judged rather than judging one of them (claude-config#1062). Run each repository's git push as a command of its own."
[ "$(cat "$RD/span.err")" = "$want_sentence" ] && check "#1062 the refusal is exactly this sentence, its list with no trailing separator" ok \
  || check "#1062 the refusal is exactly this sentence, its list with no trailing separator" "said [$(cat "$RD/span.err")]"
spans "cd $T && git push; cd $O && git push" \
  "#1062 two pushes into two repositories in one command are refused, not judged by the first"
spans "cd $T && git push && (cd $O && git push origin main)" \
  "#1062 a second push in a subshell in another repository is refused too"
spans "out=\$(cd $T && git push 2>&1); cd $O && git push" \
  "#1062 a push inside a substitution and a push in another repository are refused"
want_repo "out=\$(cd $T && git push 2>&1); echo \"\$out\"; x=\$(git -C $T push)" "$T" \
  "#1062 control: an assignment holding a push is not a second push in the session repository"
# A push whose ARGUMENT is a substitution is still a push, wherever its text turns up again: only a
# command that is no longer the action once its substitutions are taken out is a container (lessons
# review of #1062, which found the first rule dropping this push because its text held "git push").
spans "cd $T && git push origin \"\$(git branch --show-current)\"; cd $O && git push" \
  "#1062 a push with a substitution argument is still judged beside a push elsewhere"
spans "cd $O && git push origin \`git branch --show-current\`; cd $T && git push" \
  "#1062 and so is one with a backquoted argument"
spans $'cd '"$T"$' && git commit -m "$(cat <<\'EOF\'\nit\'s a message\nEOF\n)"\ncd '"$O"' && git commit -m y' \
  "#1062 a commit whose message is a heredoc substitution is still judged beside a commit elsewhere" ps_is_git_commit
want_repo "cd $T && git push origin \"\$(git branch --show-current)\"" "$T" \
  "#1062 control: one push with a substitution argument resolves to its repository"
want_repo "cd $T && git push \"\$(echo origin)\" \"\$(cd $O && git rev-parse --abbrev-ref HEAD)\"" "$T" \
  "#1062 control: a cd inside the argument's substitution does not move the push"
spans "git -C $T push; git -C $O push" \
  "#1062 two pushes naming two repositories with git -C are refused"
spans "git -C $T push; git push" \
  "#1062 a push in a named repository and one in the session repository are refused"
spans "cd $T && git commit -m x; cd $O && git commit -m y" \
  "#1062 two commits in two repositories are refused when the commit is asked about" ps_is_git_commit
spans "cd $T && git add -A; cd $O && git add -A" \
  "#1062 two adds in two repositories are refused when the add is asked about" ps_is_git_add
spans "cd $T && gh pr create --fill; cd $O && gh pr create --fill" \
  "#1062 two pull request creations in two repositories are refused" ps_is_gh_pr_create
# A second push whose directory cannot be resolved is refused too: before, the first answered.
got="$(ps_repo_dir "cd $T && git push; cd $RD/no-such-dir && git push" "$S" 2>"$RD/span.err")"; rc=$?
if [ "$rc" -eq 2 ] && [ -z "$got" ] && grep -qF "$RD/no-such-dir" "$RD/span.err"; then
  check "#1062 a second push naming a directory that cannot be resolved is refused, not passed over" ok
else check "#1062 a second push naming a directory that cannot be resolved is refused, not passed over" "rc=$rc got [$got] said [$(cat "$RD/span.err")]"; fi
# Several actions in ONE repository are still that repository: the refusal is about repositories,
# not about how many times the action appears.
want_repo "cd $T && git push; cd $T && git push origin HEAD:other" "$T" \
  "#1062 control: two pushes in the same repository resolve to it"
mkdir -p "$T/sub"
want_repo "cd $T && git push; cd $T/sub && git push" "$T" \
  "#1062 control: a second push from a subdirectory of the same repository resolves to the first"
want_repo "git push -d origin old; git push origin feat" "$S" \
  "#1062 control: two pushes in the session repository resolve to it"
got="$(ps_repo_dir "cd $T && git add a; cd $O && git push" "$S" ps_is_git_add 2>/dev/null)"
[ "$got" = "$T" ] && check "#1062 control: one add and a push elsewhere still answer for the add" ok \
  || check "#1062 control: one add and a push elsewhere still answer for the add" "got [$got]"
# The list, for a caller that can act on every repository: each distinct one, in command order.
got="$(ps_repo_dirs "cd $T && git push; cd $O && git push; cd $T && git push" "$S")"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = "$T"$'\n'"$O" ] && check "#1062 ps_repo_dirs lists each distinct repository once, in order" ok \
  || check "#1062 ps_repo_dirs lists each distinct repository once, in order" "rc=$rc got [$got]"
got="$(ps_repo_dirs "cd $T && git push" "$S")"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = "$T" ] && check "#1062 ps_repo_dirs of one push is that repository" ok \
  || check "#1062 ps_repo_dirs of one push is that repository" "rc=$rc got [$got]"
got="$(ps_repo_dirs "cd $T && git push; cd $RD/no-such-dir && git push" "$S" 2>/dev/null)"; rc=$?
[ "$rc" -eq 2 ] && [ -z "$got" ] && check "#1062 ps_repo_dirs refuses when any one directory cannot be resolved" ok \
  || check "#1062 ps_repo_dirs refuses when any one directory cannot be resolved" "rc=$rc got [$got]"
# A command typed with a pair of braces and the command the shells make of it are one push, in
# the repository the command made names (claude-config#5178): both shells run git -C <O> push.
want_repo "git -C $O push" "$O" \
  "#5178 control: a push naming a repository with git -C resolves to it"
want_repo "git {-C,$O} push" "$O" \
  "#5178 a push whose git -C a pair of braces makes resolves to the repository the shells push from"
want_repo "git {-C,$O} push; git -C $O push" "$O" \
  "#5178 and beside a second push in that repository it is still that one"
want_repo "cd $T && git {-C,$O} push" "$O" \
  "#5178 and behind a cd it is the repository the pair names, as for the plain push"
want_repo "cd $T && git -C $O push" "$O" \
  "#5178 control: a plain git -C push behind a cd resolves to the repository it names"
want_repo "git -C $T {-C,$O} push" "$O" \
  "#5178 and a second git -C a pair makes composes with the first as git composes them"
spans "git {-C,$O} push; cd $T && git push" \
  "#5178 two pushes in two repositories are still refused where one holds a pair that makes its git -C"
spans "cd $T && git push origin fe{at,at}; cd $O && git push" \
  "#5178 and where one holds a pair among its other words"
# ps__fold_built takes a typed command out only for the command its own braces make, which stands
# after it in its reading. A substitution's command stands before it and is another command.
hits=("$S"$'\x1f''gh pr merge 7 --squash --subject "{a,b} $(gh pr merge 8 --squash)"' "$S"$'\x1f''gh pr merge 8 --squash')
ps__fold_built
[ "${#hits[@]}" -eq 2 ] && check "#5178 a later command that a typed one's substitution also runs is not what its braces make" ok \
  || check "#5178 a later command that a typed one's substitution also runs is not what its braces make" "kept ${#hits[@]} of 2"
hits=("$S"$'\x1f''gh pr mer{ge,ge} 7 --squash' "$S"$'\x1f''gh pr merge merge 7 --squash')
ps__fold_built
[ "${#hits[@]}" -eq 1 ] && [ "${hits[0]#*$'\x1f'}" = 'gh pr merge merge 7 --squash' ] \
  && check "#5178 control: a typed command and the command its braces make are counted once, as the one made" ok \
  || check "#5178 control: a typed command and the command its braces make are counted once, as the one made" "kept ${#hits[@]}: [${hits[0]#*$'\x1f'}]"
hits=("$S"$'\x1f''gh pr mer{ge,ge} 7 --squash' "$T"$'\x1f''gh pr merge merge 7 --squash')
ps__fold_built
[ "${#hits[@]}" -eq 2 ] && check "#5178 control: the same two commands in two directories stay two" ok \
  || check "#5178 control: the same two commands in two directories stay two" "kept ${#hits[@]} of 2"
unset hits

# With lib/shell-words.py missing, a command that names a directory is REFUSED by name, never judged
# in the session directory (lessons review of #1017, L490): a reader that cannot run reads no cd,
# and no cd is exactly what sends a push to the wrong repository. A command naming no directory is
# still the session's.
LONE="$RD/lone-lib"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LONE" push-scope.sh >/dev/null \
  || check "#2204 push-scope.sh could be installed with what it sources" "the install refused"
# A copy made at run time is driven by a script written beside it and run as its own process, never
# sourced by its path: a path made at run time and sourced is one the Slack drafts gate cannot work
# out, and refuses (claude-config#2538).
printf '%s\n' '. "${BASH_SOURCE[0]%/*}/push-scope.sh" || exit 1' '"$@"' > "$LONE/drive.sh"
lone() { bash "$LONE/drive.sh" "$@"; }
got="$(lone ps_repo_dir "cd $T && git push" "$S" 2>"$RD/lone.err")"; rc=$?
if [ "$rc" -eq 2 ] && [ -z "$got" ] && grep -q "shell-words.py" "$RD/lone.err"; then
  check "#1017 with no reader beside it, a cd is refused by name rather than judged in the session" ok
else check "#1017 with no reader beside it, a cd is refused by name rather than judged in the session" "rc=$rc got [$got] said [$(cat "$RD/lone.err")]"; fi
got="$(lone ps_repo_dir "git -C $T push" "$S" 2>/dev/null)"; rc=$?
[ "$rc" -eq 2 ] && check "#1017 and so is a git -C" ok || check "#1017 and so is a git -C" "rc=$rc got [$got]"
got="$(lone ps_repo_dir "git push" "$S" 2>/dev/null)"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = "$S" ] && check "#1017 a push naming no directory is still the session's" ok \
  || check "#1017 a push naming no directory is still the session's" "rc=$rc got [$got]"

# A caller asking about an action no command in the line performs, while the line names a directory,
# is refused by name rather than handed the session directory (lessons review of #1017): a hook that
# forgets to name its action would otherwise judge `cd <repo> && git commit` in the session.
got="$(ps_repo_dir "cd $T && git commit -m x" "$S" 2>"$RD/noaction.err")"; rc=$?
if [ "$rc" -eq 2 ] && [ -z "$got" ] && grep -q "none of its commands" "$RD/noaction.err"; then
  check "#1017 a cd before a command that is not the action asked about is refused, not the session's" ok
else check "#1017 a cd before a command that is not the action asked about is refused, not the session's" "rc=$rc got [$got] said [$(cat "$RD/noaction.err")]"; fi
got="$(ps_repo_dir "git status" "$S" 2>/dev/null)"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = "$S" ] && check "#1017 a line naming no directory is still the session's" ok \
  || check "#1017 a line naming no directory is still the session's" "rc=$rc got [$got]"
# The add reader loads shell-words.py's list without leaving a bytecode cache beside it (#1017).
# Measured in a copy of the two files whose __pycache__ does not exist yet, never in the hooks' own
# lib/ (#2103, L411): any other importer of shell-words.py can leave a .pyc there, which this test
# cannot clear, and it decides the reading either way. A current one is read by python in place of
# writing, so a reader that lost its -B wrote nothing and passed; any one at all failed a reader
# that wrote nothing. In the copy, every file after the call is one the reader wrote.
# PYTHONDONTWRITEBYTECODE and PYTHONPYCACHEPREFIX are cleared for the call, so what is measured is
# the reader's own -B and not this shell's environment (L322). The answer is checked too: a reader
# that never loaded shell-words.py writes no bytecode either, and would pass unmeasured (L98).
PYC_LIB="$RD/pyc-lib"; mkdir -p "$PYC_LIB"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$PYC_LIB" push-scope.sh shell-words.py \
  || check "#2147 the hook helpers install into $PYC_LIB" "the install refused"
# Driven by a script beside the copy, as the lone copy above is (claude-config#2538).
printf '%s\n' '. "${BASH_SOURCE[0]%/*}/push-scope.sh" || exit 1' '"$@"' > "$PYC_LIB/drive.sh"
pyc_got="$(env -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX bash "$PYC_LIB/drive.sh" ps_add_scope "bash -c 'git add a.txt b.txt && git commit -m x' && git push" | tr '\n' ' ')"
pyc_left="$(ls -A "$PYC_LIB/__pycache__" 2>/dev/null | tr '\n' ' ')"
if [ "$pyc_got" != "PATHS a.txt b.txt " ]; then
  check "#1017 reading an add leaves no shell-words bytecode beside it" "the copy's reader answered [$pyc_got], not the paths shell-words.py reads, so whether it writes bytecode was not measured"
elif [ -n "$pyc_left" ]; then
  check "#1017 reading an add leaves no shell-words bytecode beside it" "it wrote [$pyc_left]"
else check "#1017 reading an add leaves no shell-words bytecode beside it" ok; fi

# The review runner is loaded by path from three places, and each used to leave
# lib/__pycache__/ai-review-run.cpython-*.pyc in the installed, synced lib (#2353, the #1017 class):
# ai-review-placement.py's runner(), and the loader snippets in the two ai-review suites. Only the
# loaders run, never the suites (those take minutes), in a private copy of lib, never the shared one
# other suites write into (#2103, L411), with the environment's bytecode switches cleared so only the
# loader's own setting is measured (L322). The copy holds no bytecode before a run, so anything
# there afterwards was written by it.
PYC2353="$RD/pyc2353"; mkdir -p "$PYC2353/snippets"
cp -RL "$DIR/lib" "$PYC2353/lib" && find "$PYC2353/lib" -name __pycache__ -type d -prune -exec rm -rf {} +
pyc2353_run() { env -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX -- "$@"; }
# Only the runner's own bytecode counts: the probe below loads ai-review-placement.py itself.
pyc2353_left() { find "$PYC2353/lib" -name 'ai-review-run*.pyc' -print | tr '\n' ' '; }
# The probe loads the placement with bytecode off, then turns it back on, so what is measured is
# runner()'s own setting alone (#2600 requires every lib loader to start with it off).
pyc2353_ans="$(pyc2353_run python3 -c 'import importlib.util,sys
sys.dont_write_bytecode=True
s=importlib.util.spec_from_file_location("p",sys.argv[1]); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
sys.dont_write_bytecode=False
print(hasattr(m.runner(),"framework_line"))' "$PYC2353/lib/ai-review-placement.py" 2>&1)"
pyc2353_got="$(pyc2353_left)"
if [ "$pyc2353_ans" != "True" ]; then
  check "#2353 ai-review-placement.py's runner() leaves no bytecode in lib" "runner() did not load the review runner ([$pyc2353_ans]), so whether it writes bytecode was not measured"
elif [ -n "$pyc2353_got" ]; then
  check "#2353 ai-review-placement.py's runner() leaves no bytecode in lib" "it wrote [$pyc2353_got]"
else check "#2353 ai-review-placement.py's runner() leaves no bytecode in lib" ok; fi
rm -rf "$PYC2353/lib/__pycache__"
# Each suite's python heredoc that loads ai-review-run.py, cut off after its exec_module line, so only
# the loader runs. The count is checked against the loader lines in the suite, so a heredoc this
# extraction misses is reported rather than skipped (L98).
for pyc2353_suite in test-ai-review-start-order.sh test-ai-review-on-push.sh; do
  rm -f "$PYC2353"/snippets/*
  awk -v out="$PYC2353/snippets" '
    /<<.EOF.( \|\| true)?$/ { inb = 1; body = ""; done = 0; next }
    inb && /^EOF$/ { if (body ~ /spec_from_file_location\("ai_review_run"/) { n++; f = out "/" n ".py"; printf "%s", body > f; close(f) } inb = 0; next }
    inb && !done { body = body $0 "\n"; if ($0 ~ /exec_module\(m\)/) done = 1 }
  ' "$DIR/$pyc2353_suite"
  pyc2353_want="$(grep -c 'spec_from_file_location("ai_review_run"' "$DIR/$pyc2353_suite")"
  pyc2353_have="$(ls "$PYC2353/snippets" | wc -l | tr -d ' ')"
  if [ "$pyc2353_have" != "$pyc2353_want" ] || [ "$pyc2353_have" = 0 ]; then
    check "#2353 $pyc2353_suite's runner loaders leave no bytecode in lib" "extracted $pyc2353_have loader snippet(s) against $pyc2353_want loader line(s), so it was not measured"
    continue
  fi
  pyc2353_bad=""
  for pyc2353_snip in "$PYC2353"/snippets/*.py; do
    pyc2353_err="$(pyc2353_run python3 - "$PYC2353/lib/ai-review-run.py" < "$pyc2353_snip" 2>&1)" \
      || pyc2353_bad="$pyc2353_bad [$(basename "$pyc2353_snip") did not run: $pyc2353_err]"
  done
  pyc2353_got="$(pyc2353_left)"
  if [ -n "$pyc2353_bad" ]; then check "#2353 $pyc2353_suite's runner loaders leave no bytecode in lib" "not measured:$pyc2353_bad"
  elif [ -n "$pyc2353_got" ]; then check "#2353 $pyc2353_suite's runner loaders leave no bytecode in lib" "it wrote [$pyc2353_got]"
  else check "#2353 $pyc2353_suite's runner loaders leave no bytecode in lib" ok; fi
  rm -rf "$PYC2353/lib/__pycache__"
done

# The reader's edges, each one a way a plausible scanner gets the directory wrong.
want_repo "cd $T &>/dev/null && git push" "$T" \
  "#1017 &> is a redirect, not a cd sent to the background"
want_repo "cd $T 2>&1 && git push 2>&1 | tee /dev/null" "$T" \
  "#1017 2>&1 is a redirect, and a push piped onward keeps its cd"
want_repo "cd $O | cat; git push" "$S" \
  "#1017 a cd in a pipeline runs in a shell of its own and governs nothing after it"
want_repo "f() { echo hi; }; (( n = 1 + 2 )); cd $T && git push" "$T" \
  "#1017 a function's and an arithmetic command's parentheses are not subshells"
want_notpush 'words=(git push origin); echo "${words[@]}"' \
  "#1017 an array's parentheses hold words, not a subshell running them"
refuses "cd - && git push" \
  "#1017 cd - with no earlier cd names a directory nobody can know, so it refuses"
recs="$(ps__shell_commands $'cd '"$T"$' && git add "x\ngit push')"; rc=$?
[ "$rc" -eq 3 ] && check "#1017 a quote never closed says the reading could not be trusted" ok \
  || check "#1017 a quote never closed says the reading could not be trusted" "exit $rc"
got="$(ps_cd_target $'cd '"$T"$' && git add "x\ngit push')"
[ "$got" = "$T" ] && check "#1017 and the crude reading still finds the cd before the push" ok \
  || check "#1017 and the crude reading still finds the cd before the push" "got [$got]"
if ps_is_git_add 'git add -A' && ps_is_git_add '(cd x && rtk git add a.ts)' \
  && ! ps_is_git_add 'echo "git add -A"' && ! ps_is_git_add 'git commit -m "git add"'; then
  check "#1017 ps_is_git_add sees an add in command position and only there" ok
else check "#1017 ps_is_git_add sees an add in command position and only there" "misread"; fi

# And the second half of #1017: a push verb that sits only inside text is not a push. The quote
# reader opened a quote at an apostrophe in a comment and at the escaped quote of a $'...' string,
# never closed it, and fell back to the crude split, which reads quoted text as commands; and it
# did not know that quotes open afresh inside "$( )", so a double quote in a commit message's
# heredoc body ended the message and what followed read as a command (L673).
want_notpush $'# don\'t run this: cd /x && git push origin main\nbash t.sh' \
  "#1017 a push named in a comment with an apostrophe is not a push"
want_notpush $'printf $\'it\\\'s\\n\'; echo \'x && git push origin\'' \
  "#1017 a push inside quotes after a \$'...' string with an escaped quote is not a push"
want_notpush $'git commit -m "$(cat <<\'EOF\'\nfix: the gate read "cd /x; git push origin " as a push\nEOF\n)"' \
  "#1017 a push in double quotes inside a heredoc message inside \"\$( )\" is not a push"
want_notpush $'bash test.sh \'cd ~/a && git push origin main\' "git push -u origin feat"' \
  "#1017 push verbs inside quoted test strings are not a push"
# The pushes the shell really runs are still seen, including the forms the old reader missed.
want_push 'out=$(git push 2>&1); echo "$out"' \
  "#1017 a push inside a command substitution is seen"
want_push $'# a comment\ngit push' \
  "#1017 a push on the line after a comment is seen"
want_push 'make & git push' \
  "#1017 a push after a backgrounded command is seen"

# ---------------------------------------------------------------------------
# Where a push's range starts, in the three situations a push hook meets (claude-config#441).
# ps_merge_base alone dropped to HEAD~1 whenever the merge base was HEAD, which is right for a plain
# push with no upstream and wrong for the other two, and two hooks had each worked around it
# privately. Each situation is built for real below and asked of the helper written for it.
# ---------------------------------------------------------------------------
MB="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-mergebase.XXXXXXXX")"
case "${MB%/}" in ''|/|"${HOME%/}") echo "refusing: throwaway came back as '$MB'" >&2; exit 2 ;; esac
gc() { git -c user.email=p@l -c user.name=p "$@"; }
mb_commit() { # mb_commit <repo> <message>
  ( cd "$1" && printf '%s\n' "$2" >> f && git add f && gc commit -qm "$2" ) >/dev/null 2>&1
}
sha_of() { git -C "$1" rev-parse --verify --quiet "$2" 2>/dev/null; }

# 1. A PLAIN push with no upstream: the base falls to the local branch, which IS HEAD, so the
#    committed range is the most recent change (the case the HEAD~1 fallback was written for).
git init -q -b main "$MB/plain" 2>/dev/null
mb_commit "$MB/plain" one; mb_commit "$MB/plain" two
got="$( cd "$MB/plain" && ps_merge_base "$(ps_base_ref)" )"
[ "$got" = "$(sha_of "$MB/plain" HEAD~1)" ] \
  && check "#441 a plain push with no upstream is measured from HEAD~1" ok \
  || check "#441 a plain push with no upstream is measured from HEAD~1" "got=$got"

# 2. A command that COMMITS before it pushes, on a branch whose upstream is already HEAD. The
#    pending commit is the change, so the base is HEAD; HEAD~1 would blame this push for the last
#    commit already on the remote.
git init -q --bare "$MB/remote.git" 2>/dev/null
git init -q -b main "$MB/pend" 2>/dev/null
mb_commit "$MB/pend" one; mb_commit "$MB/pend" two
( cd "$MB/pend" && git remote add origin "$MB/remote.git" && git push -q -u origin main ) >/dev/null 2>&1
got="$( cd "$MB/pend" && ps_pending_base "$(ps_base_ref)" )"
[ -n "$got" ] && [ "$got" = "$(sha_of "$MB/pend" HEAD)" ] \
  && check "#441 a commit then push on a pushed branch is measured from HEAD" ok \
  || check "#441 a commit then push on a pushed branch is measured from HEAD" "got=$got"
# The same helper on unpushed commits still returns the fork point, not HEAD.
mb_commit "$MB/pend" three
got="$( cd "$MB/pend" && ps_pending_base "$(ps_base_ref)" )"
[ -n "$got" ] && [ "$got" = "$(sha_of "$MB/pend" HEAD~1)" ] \
  && check "#441 a commit then push with unpushed work is measured from the upstream" ok \
  || check "#441 a commit then push with unpushed work is measured from the upstream" "got=$got"

# A ONE commit repository, pushed: HEAD~1 does not exist, so the old fallback returned nothing and
# the gate skipped the very commit this command was about to make.
git init -q --bare "$MB/one.git" 2>/dev/null
git init -q -b main "$MB/one" 2>/dev/null
mb_commit "$MB/one" only
( cd "$MB/one" && git remote add origin "$MB/one.git" && git push -q -u origin main ) >/dev/null 2>&1
got="$( cd "$MB/one" && ps_pending_base "$(ps_base_ref)" )"
[ -n "$got" ] && [ "$got" = "$(sha_of "$MB/one" HEAD)" ] \
  && check "#441 a commit then push in a one commit repo is measured from HEAD" ok \
  || check "#441 a commit then push in a one commit repo is measured from HEAD" "got=[$got]"

# But when the base is only a LOCAL branch name, a merge base at HEAD says nothing about what the
# remote holds, so the pending helper keeps the plain push answer and reads the last commit too.
# Reading one commit more is the safe side for a gate; reading one fewer ships it unjudged (L93).
got="$( cd "$MB/plain" && ps_pending_base "$(ps_base_ref)" )"
[ "$got" = "$(sha_of "$MB/plain" HEAD~1)" ] \
  && check "#441 a commit then push against a local base keeps the plain push answer" ok \
  || check "#441 a commit then push against a local base keeps the plain push answer" "got=$got"

# 3. AFTER the push (a PostToolUse hook). The upstream is now HEAD, so the merge base is HEAD and
#    the old fallback reviewed one commit however many the push carried.
git init -q --bare "$MB/post.git" 2>/dev/null
git init -q -b main "$MB/post" 2>/dev/null
mb_commit "$MB/post" one
( cd "$MB/post" && git remote add origin "$MB/post.git" && git push -q -u origin main ) >/dev/null 2>&1
before="$(sha_of "$MB/post" HEAD)"
mb_commit "$MB/post" two; mb_commit "$MB/post" three; mb_commit "$MB/post" four
( cd "$MB/post" && git push -q ) >/dev/null 2>&1
got="$( cd "$MB/post" && ps_pushed_base )"
[ -n "$got" ] && [ "$got" = "$before" ] \
  && check "#441 after a three commit push the range starts at the upstream's previous tip" ok \
  || check "#441 after a three commit push the range starts at the upstream's previous tip" "got=$got want=$before"
# The control: this is exactly the situation where the plain push answer is one commit short.
got_plain="$( cd "$MB/post" && ps_merge_base "$(ps_base_ref)" )"
[ "$got_plain" != "$before" ] \
  && check "#441 control: the plain push answer really is short after a push" ok \
  || check "#441 control: the plain push answer really is short after a push" "it already matched"

# A FIRST push of a feature branch has no previous upstream tip, so the whole branch is measured
# against the remote's default branch.
( cd "$MB/post" && git checkout -q -b feat && printf 'x\n' > g && git add g && gc commit -qm g1 \
    && printf 'y\n' >> g && git add g && gc commit -qm g2 && git push -q -u origin feat ) >/dev/null 2>&1
got="$( cd "$MB/post" && ps_pushed_base )"
[ -n "$got" ] && [ "$got" = "$(sha_of "$MB/post" main)" ] \
  && check "#441 after a first push of a branch the range starts where it left main" ok \
  || check "#441 after a first push of a branch the range starts where it left main" "got=$got"

# And no hook keeps its own copy of the post push rule. ai-review-on-push.sh wrote the three steps
# out itself because the library had no entry point for them; a second copy of "what did this push
# add" drifts invisibly (L613). The reflog selector is what every copy has to read, so it is the
# needle, assembled here so this line does not match itself (L245).
reflog_sel='@{u}'; reflog_sel="${reflog_sel}@{1}"
own_pushed="$(grep -lF "$reflog_sel" "$DIR"/*.sh 2>/dev/null | grep -v '/test-' | tr '\n' ' ')"
case "$own_pushed" in
  *[![:space:]]*) check "#441 no hook keeps its own post push range" "still in: $own_pushed" ;;
  *) check "#441 no hook keeps its own post push range" ok ;;
esac

# ---------------------------------------------------------------------------
# A branch REBASED onto a newer main and force pushed (claude-config#456). Its upstream still names
# the pre rebase tip, which is no longer an ancestor of HEAD, so the merge base with it is the OLD
# fork point and every commit main gained since was judged as part of this push: the deferral gate
# refused a force push over lines another pull request had already merged (L11). When the upstream
# tip is not an ancestor of HEAD, the range starts where the branch now leaves the default branch.
# ---------------------------------------------------------------------------
git init -q --bare "$MB/rb.git" 2>/dev/null
git init -q -b main "$MB/rb" 2>/dev/null
mb_commit "$MB/rb" base
( cd "$MB/rb" && git remote add origin "$MB/rb.git" && git push -q -u origin main \
    && git checkout -q -b feat && printf 'f\n' > g && git add g && gc commit -qm feat1 \
    && git push -q -u origin feat \
    && git checkout -q main ) >/dev/null 2>&1
mb_commit "$MB/rb" main2; mb_commit "$MB/rb" main3
# The rebase commits, so it needs an identity: a runner with none stops it halfway, HEAD detached
# at main, and the cases below would measure that instead.
( cd "$MB/rb" && git push -q origin main && git checkout -q feat && gc rebase -q main ) >/dev/null 2>&1
new_main="$(sha_of "$MB/rb" main)"
old_fork="$(sha_of "$MB/rb" main~2)"
[ "$(sha_of "$MB/rb" HEAD~1)" = "$new_main" ] && [ "$(git -C "$MB/rb" symbolic-ref --quiet --short HEAD 2>/dev/null)" = "feat" ] \
  && check "#456 fixture: the branch really was rebased onto the new main" ok \
  || check "#456 fixture: the branch really was rebased onto the new main" "HEAD~1=$(sha_of "$MB/rb" HEAD~1) new main=$new_main"
# The fixture is what it claims: the upstream is behind a rewrite, not simply behind (L159).
if git -C "$MB/rb" merge-base --is-ancestor origin/feat HEAD 2>/dev/null; then
  check "#456 fixture: the upstream tip is no longer an ancestor of HEAD" "it still is"
else
  check "#456 fixture: the upstream tip is no longer an ancestor of HEAD" ok
fi
got="$( cd "$MB/rb" && ps_merge_base "$(ps_base_ref)" )"
[ -n "$got" ] && [ "$got" = "$new_main" ] \
  && check "#456 a rebased branch's plain push is measured from the new main, not the old fork" ok \
  || check "#456 a rebased branch's plain push is measured from the new main, not the old fork" "got=$got want=$new_main (old fork $old_fork)"
got="$( cd "$MB/rb" && ps_pending_base "$(ps_base_ref)" )"
[ -n "$got" ] && [ "$got" = "$new_main" ] \
  && check "#456 a rebased branch's commit then push is measured from the new main" ok \
  || check "#456 a rebased branch's commit then push is measured from the new main" "got=$got want=$new_main"
# After the force push itself, the post push helper reads the whole branch against the new main.
( cd "$MB/rb" && git push -q --force origin feat ) >/dev/null 2>&1
got="$( cd "$MB/rb" && ps_pushed_base )"
[ -n "$got" ] && [ "$got" = "$new_main" ] \
  && check "#456 after the force push the range starts at the new main" ok \
  || check "#456 after the force push the range starts at the new main" "got=$got want=$new_main"

# The control that keeps the fix narrow: a branch that DIVERGED from its upstream without being
# rebased (someone else pushed to it) is not a rewrite onto main. The newer of the two merge bases
# wins, so the range stays on the branch rather than widening back to where it left main.
git init -q --bare "$MB/dv.git" 2>/dev/null
git init -q -b main "$MB/dv" 2>/dev/null
mb_commit "$MB/dv" base
( cd "$MB/dv" && git remote add origin "$MB/dv.git" && git push -q -u origin main \
    && git checkout -q -b feat && printf 'a\n' > g && git add g && gc commit -qm f1 \
    && git push -q -u origin feat \
    && git clone -q "$MB/dv.git" "$MB/dv2" && cd "$MB/dv2" && git checkout -q feat \
    && printf 'other\n' > h && git add h && gc commit -qm theirs && git push -q origin feat \
    && cd "$MB/dv" && git fetch -q origin \
    && printf 'b\n' >> g && git add g && gc commit -qm mine ) >/dev/null 2>&1
shared="$(sha_of "$MB/dv" HEAD~1)"
got="$( cd "$MB/dv" && ps_merge_base "$(ps_base_ref)" )"
[ -n "$got" ] && [ "$got" = "$shared" ] \
  && check "#456 control: a diverged but unrebased branch keeps the upstream merge base" ok \
  || check "#456 control: a diverged but unrebased branch keeps the upstream merge base" "got=$got want=$shared"

# A repository with no commits has no range at all: every entry point answers nothing and says so
# with its status, rather than printing something a caller would diff against.
git init -q "$MB/none" 2>/dev/null
for fn in ps_merge_base ps_pending_base ps_pushed_base; do
  out="$( cd "$MB/none" && "$fn" "" 2>/dev/null )"; rc=$?
  [ -z "$out" ] && [ "$rc" -ne 0 ] \
    && check "#441 $fn refuses in a repository with no commits" ok \
    || check "#441 $fn refuses in a repository with no commits" "rc=$rc out=[$out]"
done

# ---------------------------------------------------------------------------
# ps_add_scope: what the commit in a chained command will take beyond the index
# (claude-config#442). It lived as inline python in two hooks; the cases are the ones
# test-check-style-guide.sh drives end to end, asked here of the one parser directly.
# ---------------------------------------------------------------------------
want_scope() { # want_scope <command> <expected output, lines joined by |> <description>
  local got
  got="$(ps_add_scope "$1" | tr '\n' '|' | sed 's/|$//')"
  [ "$got" = "$2" ] && check "$3" ok || check "$3" "got [$got]"
}
want_scope "git add app/copy.ts && git commit -qm copy && git push" "PATHS|app/copy.ts" \
  "#442 an add naming one file takes that path"
want_scope "git add a.ts b/c.ts && git commit -qm x && git push" "PATHS|a.ts|b/c.ts" \
  "#442 an add naming several files takes each"
want_scope "git add -A && git commit -qm copy && git push" "ALL" \
  "#442 git add -A takes everything"
want_scope "git add . && git commit -qm copy && git push" "ALL" \
  "#442 git add . takes everything"
want_scope "git add -u && git commit -qm copy && git push" "TRACKED" \
  "#442 git add -u takes tracked changes"
want_scope "git commit -qam copy && git push" "TRACKED" \
  "#442 commit -a with no add takes tracked changes"
want_scope "git commit -qm copy && git push" "INDEX" \
  "#442 a bare commit takes only the index"
want_scope "git add does-not-exist.txt && git commit -qm copy && git push" "PATHS|does-not-exist.txt" \
  "#442 a named path is reported as named, for the caller to resolve"
want_scope "git add \"app/copy.ts && git commit -qm copy && git push" "UNKNOWN" \
  "#442 a command that cannot be tokenised is UNKNOWN, never narrowed to nothing"
want_scope "git add --verbose && git commit -qm x && git push" "UNKNOWN" \
  "#442 an add that names nothing is UNKNOWN"
want_scope "rtk git -C /tmp/x add app/copy.ts && git commit -qm x && git push" "PATHS|app/copy.ts" \
  "#442 an rtk rewritten add with -C is still read"
want_scope "git add a.py > add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 control: the file an add's output goes to is no path it stages"
want_scope "git add a.py &> add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 nor is the file both of its outputs go to, or the operator before it"
want_scope "git add a.py &>> add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same where both outputs are appended"
want_scope "git add a.py &>add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same with the file glued to the operator"
want_scope "git add a.py >| add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 a forced overwrite is a redirection, and its file is no path"
want_scope "git add a.py >|add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same with the file glued to the operator"
want_scope "git add a.py 2>| add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same for a numbered output"
want_scope "git add a.py >>| add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same for a forced append"
want_scope "git add a.py >&| add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same for both outputs, the mark after the operator"
want_scope "git add a.py &>| add.log && git commit -qm x && git push" "PATHS|a.py" \
  "#5460 the same for both outputs, the mark before the operator"
want_scope "git add a.py >! add.log && git commit -qm x && git push" "PATHS|a.py|add.log" \
  "#5460 control: bash writes to a file named ! there and stages the next word, so it stays a path"
want_scope "git add a.py &>! add.log && git commit -qm x && git push" "PATHS|a.py|add.log" \
  "#5460 control: the same for both outputs, where the operator is no path either"
# An add naming paths AND a commit that stages for itself with -a (claude-config#457 item 4). The
# commit takes every tracked change as well as the named paths, and reporting only the paths left
# a tracked edit nobody named unread by every gate. TRACKED, with the named paths after it, because
# a named path may be untracked and -a alone never takes one.
want_scope "git add new.ts && git commit -qam x && git push" "TRACKED|new.ts" \
  "#457 an add naming a path beside commit -a takes tracked changes AND the path"
want_scope "git add a.ts b.ts && git commit -a -m x && git push" "TRACKED|a.ts|b.ts" \
  "#457 the same with a separate -a flag and several paths"
want_scope "git add -u sub && git commit -qm x && git push" "TRACKED" \
  "#457 control: an add -u with a path and no commit -a names no untracked path"
want_scope "git add -A && git commit -qam x && git push" "ALL" \
  "#457 control: an add taking everything stays ALL beside commit -a"
# An add naming paths AND another add with -u (claude-config#3879). The commit takes every tracked
# change and the named paths, and a named path may be untracked, which -u never takes. So the paths
# follow TRACKED, as they do beside a commit -a. Only the paths of an add that does not carry -u
# itself: `git add -u sub` takes no untracked file under sub.
want_scope "git add new.ts && git add -u && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 an add naming a path beside an add -u takes tracked changes AND the path"
want_scope "git add -u && git add new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 the same with the add -u first"
want_scope "git add a.ts; git add --update; git add b/c.ts; git commit -qm x; git push" "TRACKED|a.ts|b/c.ts" \
  "#3879 the same with --update between two adds naming paths"
want_scope "git add -u sub && git add new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 the path of the add that carries -u itself is not named beside the other add's"
want_scope "git add sub -u && git add new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 nor when its -u comes after its path"
want_scope "git add -- -u new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 after a double dash a -u is a file's name, so the paths beside it are still named"
want_scope "git add new.ts && git add -u && git commit -qam x && git push" "TRACKED|new.ts" \
  "#3879 an add -u, an add naming a path and a commit -a name the path once"
want_scope "git add --update sub && git add new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 the path of the add that carries --update itself is not named either"
# The paths of an add with -u are left out only when its other words are all paths. Another flag
# can take the -u back: git stages the new file named after `-u --no-update`, and takes any short
# form of that flag. So any other flag keeps the paths, whatever git does with it.
want_scope "git add -u --no-update new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 an add whose -u is taken back by --no-update still names its path"
want_scope "git add --update --no-upd sub && git commit -qm x && git push" "TRACKED|sub" \
  "#3879 the same with --update and a short form of the flag"
want_scope "git add --no-update -u new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 the same with the other flag before the -u"
want_scope "git add -u -v sub && git commit -qm x && git push" "TRACKED|sub" \
  "#3879 any other flag beside the -u keeps the path, whatever git does with it"
want_scope "git add -u -- sub && git commit -qm x && git push" "TRACKED|sub" \
  "#3879 a double dash after the -u keeps the path too"
# A quoted word of plain characters is the word itself, so it answers as the unquoted one does. A
# quote holding anything else, a backtick or a variable, and the paths are kept.
want_scope "git add -u \"sub\" && git commit -qm x && git push" "TRACKED" \
  "#3879 a folder in double quotes after -u answers as the unquoted folder does"
want_scope "git add -u 'sub' && git commit -qm x && git push" "TRACKED" \
  "#3879 and so does one in single quotes"
want_scope "git add -u \"sub dir\" && git add new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 and one holding a space, beside another add naming a path"
want_scope "git add -u \"--no-update\" new.ts && git commit -qm x && git push" "TRACKED|new.ts" \
  "#3879 a flag in quotes is still a flag, so the path beside it is named"
want_scope "git add -u '*.ts' && git commit -qm x && git push" "TRACKED|*.ts" \
  "#3879 a glob in quotes is not a plain word, so it is kept"
want_scope "git add -u \"\$D\" && git commit -qm x && git push" "TRACKED|\$D" \
  "#3879 a variable in quotes is not a plain word, so it is kept"
want_scope "git add -u \$D && git commit -qm x && git push" "TRACKED|\$D" \
  "#3879 nor is a bare variable"
want_scope "git add -u \`echo sub\` && git commit -qm x && git push" "TRACKED|\`echo|sub\`" \
  "#3879 a backtick in the segment keeps its words"
want_scope "git add -u \"a'b\" && git commit -qm x && git push" "TRACKED|a'b" \
  "#3879 one kind of quote inside the other is not a plain word, so it is kept"

# The commonest commit there is: a heredoc message whose body has an apostrophe. The whole command
# was tokenised at once, the unbalanced quote failed it, and the add's scope came back UNKNOWN, so
# every gate widened to the whole working tree on exactly this shape (claude-config#457). Each
# segment is tokenised on its own now, and a body line that is not a git add is not read as one.
want_scope "git add a.ts && git commit -q -F - <<'MSG'; it isn't balanced; MSG; git push" "PATHS|a.ts" \
  "#457 an add before a heredoc body with an apostrophe still names its path"
want_scope "git add \"a b.ts\" && git commit -qm x && git push" "PATHS|a b.ts" \
  "#457 a quoted path with a space is still one path"
want_scope "echo git add -A && git commit -qm x && git push" "INDEX" \
  "#457 an add named only as an argument is not an add"
want_scope "git commit -qm \"fix git add handling\" && git push" "INDEX" \
  "#457 an add named inside a commit message is not an add"

# ---------------------------------------------------------------------------
# ps_add_takes_all: does a git add in this command take more than the paths it names (claude-config
# #457 item 6)? check-add-scope.sh answered it with its own detector beside the shared parser; it is
# a different question from ps_add_scope's (a commit -a is not an add), so it is its own entry point
# over the same parser rather than a second parser (L342).
# ---------------------------------------------------------------------------
want_takes() { # want_takes <command> <yes|no> <description>
  local got=no
  ps_add_takes_all "$1" && got=yes
  [ "$got" = "$2" ] && check "$3" ok || check "$3" "answered $got"
}
want_takes "git add -A" yes "#457 git add -A takes everything"
want_takes "git add ." yes "#457 git add . takes everything"
want_takes "git add --all" yes "#457 git add --all takes everything"
want_takes "git add -u" yes "#457 git add -u takes every tracked change"
want_takes "git add :/" yes "#457 git add :/ takes everything"
want_takes "FOO=1 git add ." yes "#457 an inline variable before the add is skipped"
want_takes "(cd /tmp/x && git add -A)" yes "#457 an add inside a subshell is read"
want_takes "rtk git -C /tmp/x add -A" yes "#457 an rtk rewritten add with -C is read"
want_takes "git add -A && git commit -q -F - <<'MSG'; it isn't balanced; MSG" yes \
  "#457 an add taking everything before a heredoc with an apostrophe is still seen"
want_takes "git add mine.txt" no "#457 an add naming a file is scoped"
want_takes "git add -- mine.txt other.txt" no "#457 an add naming files after -- is scoped"
want_takes "git add --help" no "#457 an add naming nothing stages nothing"
want_takes "echo 'remember to git add -A next time'" no "#457 an add inside an echo is not an add"
want_takes "git commit -m 'git add -A was wrong here'" no "#457 an add inside a message is not an add"
want_takes "git commit -qam x" no "#457 a commit -a is not an add"
want_takes "git status" no "#457 an unrelated command is not an add"

# ---------------------------------------------------------------------------
# ps_pending_files: the working tree files a commit in this command takes BEYOND the index, as one
# list the hooks read rather than each turning ps_add_scope into files its own way (claude-config
# #457 items 1, 3, 5). First line EXACT, or WIDENED when the add could not be accounted for and the
# whole working tree was listed instead, which the caller must say (L98).
# ---------------------------------------------------------------------------
PF="$MB/pf"
git init -q -b main "$PF" 2>/dev/null
( cd "$PF" && printf 'a\n' > tracked.txt && mkdir -p sub && printf 's\n' > sub/t.txt \
    && git add tracked.txt sub/t.txt && gc commit -qm seed \
    && printf 'changed\n' >> tracked.txt && printf 'new\n' > named.txt && printf 'stranger\n' > stranger.txt \
    && printf 'n\n' > sub/new.txt ) >/dev/null 2>&1
want_pending() { # want_pending <command> <expected, sorted, | joined> <description>
  local got
  got="$( cd "$PF" && ps_pending_files "$1" | { IFS= read -r v; printf '%s\n' "$v"; sort; } | tr '\n' '|' | sed 's/|$//' )"
  [ "$got" = "$2" ] && check "$3" ok || check "$3" "got [$got]"
}
want_pending "git commit -qm x && git push" "EXACT" \
  "#457 a bare commit takes nothing beyond the index"
want_pending "git add named.txt && git commit -qm x && git push" "EXACT|named.txt" \
  "#457 an add naming an untracked file takes that file only"
want_pending "git add tracked.txt && git commit -qm x && git push" "EXACT|tracked.txt" \
  "#457 an add naming a tracked file takes that file only"
want_pending "git add sub && git commit -qm x && git push" "EXACT|sub/new.txt" \
  "#457 an add naming a directory takes what changed under it"
want_pending "git commit -qam x && git push" "EXACT|tracked.txt" \
  "#457 a commit -a takes tracked changes and no untracked file"
want_pending "git add named.txt && git commit -qam x && git push" "EXACT|named.txt|tracked.txt" \
  "#457 an add beside commit -a takes the named file and the tracked changes"
want_pending "git add -A && git commit -qm x && git push" "EXACT|named.txt|stranger.txt|sub/new.txt|tracked.txt" \
  "#457 git add -A takes every change"
want_pending "git add \"named.txt && git commit -qm x && git push" "WIDENED|named.txt|stranger.txt|sub/new.txt|tracked.txt" \
  "#457 an add nobody can read widens to the whole tree and says so"
want_pending "git add gone.txt && git commit -qm x && git push" "WIDENED|named.txt|stranger.txt|sub/new.txt|tracked.txt" \
  "#457 an add naming a path that is not there widens and says so"
# A new file added by name beside an add with -u (claude-config#3879): the tracked changes AND the
# named file, which is untracked and so is in no reading of the tracked changes.
want_pending "git add named.txt && git add -u && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 an add naming an untracked file beside an add -u takes that file and the tracked changes"
want_pending "git add -u && git add named.txt && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 the same with the add -u first"
want_pending "git add named.txt; git add --update; git commit -qm x; git push" "EXACT|named.txt|tracked.txt" \
  "#3879 the same with --update and semicolons"
want_pending "git add sub && git add -u && git commit -qm x && git push" "EXACT|sub/new.txt|tracked.txt" \
  "#3879 a directory named beside an add -u takes the untracked files under it"
want_pending "git add -u sub && git add named.txt && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 the directory an add -u names itself gives up no untracked file, the other add's file is read"
want_pending "git add -u && git commit -qm x && git push" "EXACT|tracked.txt" \
  "#3879 control: an add -u alone takes tracked changes and no untracked file"
want_pending "git add -u sub && git commit -qm x && git push" "EXACT|tracked.txt" \
  "#3879 control: an add -u naming a directory takes no untracked file under it"
want_pending "git add -u \"sub\" && git commit -qm x && git push" "EXACT|tracked.txt" \
  "#3879 control: nor does one naming the directory in double quotes, the same answer as unquoted"
want_pending "git add -u 'sub' && git add named.txt && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 control: nor one naming it in single quotes, the other add's file is read"
# An add whose -u is taken back by --no-update stages the new file it names, so that file is read.
want_pending "git add -u --no-update named.txt && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 a new file named by an add whose -u is taken back by --no-update is read"
want_pending "git add --update --no-u sub && git commit -qm x && git push" "EXACT|sub/new.txt|tracked.txt" \
  "#3879 the same with --update, a short form of the flag and a directory"
want_pending "git add -u \"--no-update\" 'named.txt' && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 the same with the flag and the file in quotes"
# The pretend add: a command the reader gives up on (a quote left open on a later line) has the
# words inside its quotes listed too, so an add -u written inside a commit message is counted as
# one. Whatever else that reading lists, the file the real add names must be in it.
pending_lists() { # pending_lists <command> <file> <description>: the file is listed, whatever else is
  local got
  got="$( cd "$PF" && ps_pending_files "$1" | tr '\n' '|' )"
  case "|$got" in *"|$2|"*) check "$3" ok ;; *) check "$3" "got [$got]" ;; esac
}
pending_lists "git add named.txt && git commit -qm 'a \$(git add -u) b' && git push"$'\n''echo "never closed' named.txt \
  "#3879 an add -u only named inside a message, in a command nobody can read, still leaves the named file read"
# The paths of an add that carries -u are left out only where its segment is surely that one add.
# A second command in the segment, or a double dash before the -u, and they are read.
pending_lists "git add named.txt & git add -u && git commit -qm x && git push" named.txt \
  "#3879 a file named before a single ampersand and an add -u is read"
pending_lists "git add named.txt & git add -u && git commit -qm x && git push"$'\n''echo "never closed' named.txt \
  "#3879 a file named before a single ampersand and an add -u is read in a command nobody can read"
pending_lists "git add named.txt \$(git add -u) && git commit -qm x && git push" named.txt \
  "#3879 a file named beside an add -u inside a substitution is read"
pending_lists "git add -- -u named.txt && git commit -qm x && git push" named.txt \
  "#3879 a file named after a double dash and a -u is read"
# A named path that is not there beside the tracked reading (claude-config#3879), pinned as it
# answers: EXACT with the tracked changes, where the same add beside a plain commit widens. Listing
# the whole working tree here would count any untracked test file in it as this push's test, and
# the test gate then asks its judge about a push it refuses outright. A change of these answers is
# a decision about that gate, never a tidy up.
want_pending "git add gone.txt && git commit -qam x && git push" "EXACT|tracked.txt" \
  "#3879 pinned: an add naming a path that is not there beside commit -a keeps the tracked reading and does not widen"
want_pending "git add gone.txt && git add -u && git commit -qm x && git push" "EXACT|tracked.txt" \
  "#3879 pinned: an add naming a path that is not there beside an add -u keeps the tracked reading and does not widen"
want_pending "git add -u && git commit gone.txt -qm x && git push" "EXACT|tracked.txt" \
  "#3879 pinned: a commit naming a path that is not there beside an add -u keeps the tracked reading and does not widen"
want_pending "git add named.txt gone.txt && git add -u && git commit -qm x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 pinned: a path that is there named beside one that is not, and an add -u: the one that is there is still read"
want_pending "git add named.txt && git commit -qam x && git push" "EXACT|named.txt|tracked.txt" \
  "#3879 control: a named path that is there beside commit -a keeps the reading exact"
want_pending "git add -u gone && git commit -qm x && git push" "EXACT|tracked.txt" \
  "#3879 control: a path that is not there named by the add -u itself widens nothing, no new file can come from it"
# Under PATHS every named path is checked for being there, not only the first.
want_pending "git add named.txt gone.txt && git commit -qm x && git push" "WIDENED|named.txt|stranger.txt|sub/new.txt|tracked.txt" \
  "#3879 a path that is not there named after one that is still widens and says so"
want_pending "git add gone.txt named.txt && git commit -qm x && git push" "WIDENED|named.txt|stranger.txt|sub/new.txt|tracked.txt" \
  "#3879 control: the same with the path that is not there named first"
got="$( cd "$PF" && ps_pending_files "git add named.txt && git commit -qm 'a \$(git add -u) b' && git push" | tr '\n' '|' )"
[ "$got" = "EXACT|named.txt|" ] \
  && check "#3879 control: the same message in a command that can be read is no add, so the named file alone" ok \
  || check "#3879 control: the same message in a command that can be read is no add, so the named file alone" "got [$got]"
# Paths come back relative to the repository root wherever the command runs, so a hook that went
# into a subdirectory reads the same list.
got="$( cd "$PF/sub" && ps_pending_files "git add new.txt && git commit -qm x" | tr '\n' '|' | sed 's/|$//' )"
[ "$got" = "EXACT|sub/new.txt" ] \
  && check "#457 a pending file named from a subdirectory comes back relative to the root" ok \
  || check "#457 a pending file named from a subdirectory comes back relative to the root" "got [$got]"
# A hook that stands at the top of the repository asks for the list in the folder the command runs
# in, through ps_pending_files_in (claude-config#4050). It is the same list. A folder that cannot be
# entered gives no line at all and a failure: ps_pending_files always prints its verdict, so the
# empty answer cannot be taken for a commit that carries nothing beyond the index.
got="$( cd "$PF" && ps_pending_files_in "$PF/sub" "git add new.txt && git commit -qm x" 2>&1 | tr '\n' '|' | sed 's/|$//' )"
[ "$got" = "EXACT|sub/new.txt" ] \
  && check "#4050 ps_pending_files_in reads the add's paths in the folder it is handed" ok \
  || check "#4050 ps_pending_files_in reads the add's paths in the folder it is handed" "got [$got]"
got="$( cd "$PF" && ps_pending_files_in "$PF/no-such-folder" "git add new.txt && git commit -qm x" 2>/dev/null; printf 'rc=%s' "$?" )"
case "$got" in
  rc=0|rc=127) check "#4050 ps_pending_files_in fails, printing nothing, for a folder that cannot be entered" "got [$got]" ;;
  rc=*) check "#4050 ps_pending_files_in fails, printing nothing, for a folder that cannot be entered" ok ;;
  *) check "#4050 ps_pending_files_in fails, printing nothing, for a folder that cannot be entered" "got [$got]" ;;
esac
# The same hook names the folder the command runs in as git names it from the top, through
# ps_folder_from_top: nothing at the top, a path ending in a slash below it, and a failure for a
# folder that cannot be entered, since nothing printed is also the answer for the top.
got="$( cd "$PF" && { out="$(ps_folder_from_top "$PF/sub" 2>&1)"; printf '%s|rc=%s' "$out" "$?"; } )"
[ "$got" = "sub/|rc=0" ] \
  && check "#4050 ps_folder_from_top names a folder from the top, ending in a slash" ok \
  || check "#4050 ps_folder_from_top names a folder from the top, ending in a slash" "got [$got]"
got="$( cd "$PF/sub" && { out="$(ps_folder_from_top "$PF" 2>&1)"; printf '%s|rc=%s' "$out" "$?"; } )"
[ "$got" = "|rc=0" ] \
  && check "#4050 ps_folder_from_top prints nothing for the top and succeeds" ok \
  || check "#4050 ps_folder_from_top prints nothing for the top and succeeds" "got [$got]"
got="$( cd "$PF" && { out="$(ps_folder_from_top "$PF/no-such-folder" 2>/dev/null)"; printf '%s|rc=%s' "$out" "$?"; } )"
case "$got" in
  "|rc=0"|"|rc=127") check "#4050 ps_folder_from_top fails, printing nothing, for a folder that cannot be entered" "got [$got]" ;;
  "|rc="*) check "#4050 ps_folder_from_top fails, printing nothing, for a folder that cannot be entered" ok ;;
  *) check "#4050 ps_folder_from_top fails, printing nothing, for a folder that cannot be entered" "got [$got]" ;;
esac

# And no hook keeps its own copy of the parser. Derived from the hooks on disk, not from a list of
# the two that had one, so a third copy is caught the day it is written (L96, L613).
# The pattern is written with its brackets escaped, so the line holding it does not match itself
# (L245): the text on disk here is not the text the pattern finds.
own_add_parsers="$(grep -l 'toks\[j\] != "add"' "$DIR"/*.sh 2>/dev/null | tr '\n' ' ')"
case "$own_add_parsers" in
  *[![:space:]]*) check "#442 no hook keeps its own git add scope parser" "still in: $own_add_parsers" ;;
  *) check "#442 no hook keeps its own git add scope parser" ok ;;
esac
# The other shape a private add reader takes is a regular expression for the add itself (the test
# gate's sed parser, check-add-scope.sh's detector). The needle is assembled so this line does not
# match itself (L245); the library is the one file allowed to hold it.
add_re=':space:]]'; add_re="${add_re}+add"
own_add_res="$(grep -lF "$add_re" "$DIR"/*.sh 2>/dev/null | grep -v '/test-' | tr '\n' ' ')"
case "$own_add_res" in
  *[![:space:]]*) check "#457 no hook keeps its own git add pattern" "still in: $own_add_res" ;;
  *) check "#457 no hook keeps its own git add pattern" ok ;;
esac

# No hook works out a push's range itself (claude-config#457): a merge base computed outside the
# library misses every correction made inside it, the rebase one (#456) included (L613).
mb_cmd='git merge'; mb_cmd="${mb_cmd}-base"
own_mbs="$(grep -lE "^[^#]*${mb_cmd}" "$DIR"/*.sh 2>/dev/null | grep -v '/test-' | tr '\n' ' ')"
case "$own_mbs" in
  *[![:space:]]*) check "#457 no hook computes its own merge base" "still in: $own_mbs" ;;
  *) check "#457 no hook computes its own merge base" ok ;;
esac
# And none asks for a range with no base at all, which always lands on HEAD~1 (item 2).
no_base="$(grep -lE '^[^#]*ps_(merge|pending)_base[[:space:]]*\)' "$DIR"/*.sh 2>/dev/null | grep -v '/test-' | tr '\n' ' ')"
case "$no_base" in
  *[![:space:]]*) check "#457 no hook asks for a range without a base" "still in: $no_base" ;;
  *) check "#457 no hook asks for a range without a base" ok ;;
esac

echo "push-scope: one reading of a command, whatever is asked of it (claude-config#1040)"
# ps_is_git_push asked python for the words of EVERY command in the line, so the commonest push here,
# a heredoc commit then a push, started one python per line: 44 for a commit, forty short commands
# and a push, in each of the push hooks (measured 2026-10-12, 3.7 s in ps_is_git_push alone on
# 2026-10-09). The cost is counted in python3 starts, not seconds, so the machine's load cannot move
# it (L224): a python3 on PATH that notes each start, then runs the real one.
CNT="$(mktemp -d "${TMPDIR:-/tmp}/ps-count.XXXXXXXX")"
mkdir -p "$CNT/bin"
printf '#!/bin/bash\nprintf "start\\n" >> "%s/log"\nexec "%s" "$@"\n' "$CNT" "$(command -v python3)" > "$CNT/bin/python3"
chmod +x "$CNT/bin/python3"
starts() { if [ -f "$CNT/log" ]; then wc -l < "$CNT/log" | tr -d ' '; else printf '0'; fi; }
counted() {  # counted <function> <args...>: runs it in a fresh shell, its answers on stdout
  rm -f "$CNT/log"
  PATH="$CNT/bin:$PATH" bash -c '. "$1"; shift; "$@"' _ "$LIB" "$@"
}
asks_all() {  # the questions a push hook asks of one command, in one shell, as one line of answers
  local c="$1" a="" d
  ps_is_git_push "$c" && a+="push "
  ps_is_git_commit "$c" && a+="commit "
  ps_is_git_add "$c" && a+="add "
  d="$(ps_repo_dir "$c" "$2")" && a+="dir=$d"
  printf '%s' "$a"
}
export -f asks_all
msg=""; for i in $(seq 1 400); do msg+="line $i of the message, which says don't push yet"$'\n'; done
big="git add a.txt && git commit -F - <<'EOF'"$'\n'"$msg"'EOF'
for i in $(seq 1 40); do big+=$'\n'"echo step $i"; done
big+=$'\n'"git push origin HEAD"
flat="${big//$'\n'/; }"
for form in raw flat; do
  [ "$form" = raw ] && c="$big" || c="$flat"
  got="$(counted asks_all "$c" "$T")"
  [ "$got" = "push commit add dir=$T" ] && check "#1040 the $form heredoc commit then push is still read right" ok \
    || check "#1040 the $form heredoc commit then push is still read right" "answered [$got]"
  n="$(starts)"
  [ "$n" -le 1 ] && check "#1040 four questions of the $form command start python once" ok \
    || check "#1040 four questions of the $form command start python once" "$n starts"
done
# The control on the instrument: a question that has to read starts the counted python, so a count
# of zero above cannot come from a shim nothing ran (L1).
counted ps_is_git_push "git push" >/dev/null
n="$(starts)"
[ "$n" -ge 1 ] && check "#1040 the counter sees a reading" ok || check "#1040 the counter sees a reading" "$n starts"
# The reading is kept for the command it was made from and no other: a second command one word
# different is read again and answered for itself.
got="$(PATH="$CNT/bin:$PATH" bash -c '. "$1"; ps_is_git_push "git push" && printf y; ps_is_git_push "git pull" || printf n; ps_is_git_push "git push" && printf y' _ "$LIB")"
[ "$got" = "yny" ] && check "#1040 a kept reading answers only for its own command" ok \
  || check "#1040 a kept reading answers only for its own command" "answered [$got]"
# A reader swapped underneath the shell (a test seam, a reinstall) is not answered from the old one.
got="$(bash -c '. "$1"; ps_is_git_push "cd $2 && git push" >/dev/null; PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_repo_dir "cd $2 && git push" "$3"' _ "$LIB" "$T" "$S" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && check "#1040 a reading is not reused once the reader it came from is gone" ok \
  || check "#1040 a reading is not reused once the reader it came from is gone" "rc=$rc said [$got]"
# A pair of braces the shells expand makes the subcommand in a command whose text holds none
# (claude-config#5178). bash and zsh make of each braced command below the plain one beside it,
# and the question that says yes to the plain one must say yes to the braced one.
BUILT=(
  'ps_is_git_push|push|git push push origin x|git pu{sh,sh} origin x'
  'ps_is_git_push|push|git -cx.y=push push origin x|git {-cx.y=pu,pu}sh origin x'
  'ps_is_git_commit|commit|git -cx.y=commit commit -m x|git {-cx.y=comm,comm}it -m x'
  'ps_is_git_add|add|git -cx.y=add add -A|git {-cx.y=a,a}dd -A'
)
for row in "${BUILT[@]}"; do
  IFS='|' read -r pred sub plain braced <<ROW
$row
ROW
  case "$braced" in
    *"$sub"*) check "#5178 control: [$braced] holds no $sub" "it holds the word, so it does not test a pair that makes it" ;;
    *) check "#5178 control: [$braced] holds no $sub" ok ;;
  esac
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    made="$("$sh" -c "echo $braced")"
    [ "$made" = "$plain" ] && check "#5178 control: $sh makes [$plain] of [$braced]" ok \
      || check "#5178 control: $sh makes [$plain] of [$braced]" "it makes [$made]"
  done
  if counted "$pred" "$plain"; then check "#5178 control: $pred sees the plain $plain" ok; else check "#5178 control: $pred sees the plain $plain" "not seen"; fi
  if counted "$pred" "$braced"; then check "#5178 $pred sees the $sub a pair of braces makes: $braced" ok
  else check "#5178 $pred sees the $sub a pair of braces makes: $braced" "not seen"; fi
  n="$(starts)"
  [ "$n" -eq 1 ] && check "#5178 and reads it in one start: $braced" ok || check "#5178 and reads it in one start: $braced" "$n starts"
done
if counted ps_is_git_push 'ls a/{b,c} && git pu{sh,sh} origin x'; then check "#5178 ps_is_git_push sees the push a pair makes behind another command" ok
else check "#5178 ps_is_git_push sees the push a pair makes behind another command" "not seen"; fi
for row in "ps_is_git_push|ls src/{a,b}" "ps_is_git_commit|ls src/{a,b}" "ps_is_git_add|ls src/{a,b}" \
           "ps_is_git_push|git {status,-s}" "ps_is_git_push|git pu{ll,ll} origin main" "ps_is_git_push|echo git pu{sh,sh} origin x" \
           "ps_is_git_push|git commit -m '{pu,pu}sh'" "ps_is_git_commit|git log --grep={comm,comm}it" \
           "ps_is_git_add|git commit -m x src/{a,a}dd.txt"; do
  pred="${row%%|*}"; c="${row#*|}"
  if counted "$pred" "$c"; then check "#5178 control: $pred says no to braces that make none: $c" "it said yes"
  else check "#5178 control: $pred says no to braces that make none: $c" ok; fi
done
# A brace that is no pair the shells expand starts nothing, as a command with no brace does.
for c in "ls -la" "awk '{print \$1, \$2}' notes.txt" "git stash show stash@{0}" "echo {1 .. 3}"; do
  counted ps_is_git_push "$c"
  n="$(starts)"
  [ "$n" -eq 0 ] && check "#5178 control: no reader starts for a command with no pair and no push: $c" ok \
    || check "#5178 control: no reader starts for a command with no pair and no push: $c" "$n starts"
done
# A range makes a word as a list does (`git pus{h..h}`, claude-config#5456), so it is read, in one
# start, and one that makes only arguments is still no push.
if counted ps_is_git_push "echo {1..3}"; then check "#5456 a range that makes only arguments is no push: echo {1..3}" "it said yes"
else check "#5456 a range that makes only arguments is no push: echo {1..3}" ok; fi
n="$(starts)"
[ "$n" -eq 1 ] && check "#5456 a command with a range is read in one start: echo {1..3}" ok \
  || check "#5456 a command with a range is read in one start: echo {1..3}" "$n starts"
# With no reader the crude cut reads a command where every character of it is plain, and answers
# yes for any other that can run git: one that holds the word git, cut by quotes or not, or a $, a
# backtick or a brace (claude-config#5347). Each row: the answer with no reader, the answer with
# one, the question, the command. A command that holds neither the subcommand nor a pair never
# reaches a reader, and is answered no either way.
noreader() {  # noreader <predicate> <command> ; y or n, asked with no reader to load
  ( PS_SHELL_WORDS=/nonexistent/shell-words.py; "$1" "$2" && printf y || printf n )
}
while IFS='|' read -r want with pred c; do
  [ -n "$pred" ] || continue
  got="$(noreader "$pred" "$c")"
  [ "$got" = "$want" ] && check "#5347 with no reader $pred answers $want: $c" ok \
    || check "#5347 with no reader $pred answers $want: $c" "answered [$got]"
  got="$("$pred" "$c" && printf y || printf n)"
  [ "$got" = "$with" ] && check "#5347 control: with a reader $pred answers $with: $c" ok \
    || check "#5347 control: with a reader $pred answers $with: $c" "answered [$got]"
done <<'ROWS'
y|y|ps_is_git_push|git push origin x
y|y|ps_is_git_push|cd w && git -C . push origin x
n|n|ps_is_git_push|git status; ls push
n|n|ps_is_git_push|git fetch origin
y|y|ps_is_git_push|git pu{sh,sh} origin x
y|y|ps_is_git_push|git pu"s"h origin x
y|y|ps_is_git_push|g"i"t push origin x
y|y|ps_is_git_push|git pu\sh origin x
y|y|ps_is_git_push|git push>/dev/null origin x
y|y|ps_is_git_push|git>/dev/null push origin x
y|y|ps_is_git_push|git -c x="a|b" push origin x
y|y|ps_is_git_push|git -c {a.b=c,push} origin x
y|y|ps_is_git_push|(git push origin x)
y|y|ps_is_git_push|git push origin x &
y|y|ps_is_git_commit|git commit -m "x"
y|y|ps_is_git_commit|git comm"i"t -m x
y|y|ps_is_git_add|git a"d"d .
y|y|ps_is_git_add|git add . > /dev/null
y|n|ps_is_git_push|git commit -m "say push"
y|n|ps_is_git_push|echo $HOME push
y|n|ps_is_git_push|git {status,-s}
y|n|ps_is_git_commit|echo `date` commit
y|n|ps_is_git_add|ls src/{a,b}
n|n|ps_is_git_push|echo "we push"
n|n|ps_is_git_push|cat .gitignore > x.txt; echo push
n|n|ps_is_git_push|curl -s "https://github.com/o/r" | grep push
n|n|ps_is_git_push|echo $HOME
n|n|ps_is_git_commit|git log --format="%h"
ROWS
# The other questions that look for a word in a command's text before they read it, each asked of
# a command in which a pair of braces makes that word and of the plain command the shells make of
# it: the two answers must be the same one, and the plain one's must be a yes, so the row cannot
# pass on two noes. Each row is the question, the word, what stands in front, the plain command,
# the braced one, what stands behind, and the question's second argument. Only the braced command
# alone is handed to a shell, behind echo, and never one that holds a separator: a row's whole
# line is text for the question and is run by nothing.
answer() {  # answer <question> <command> [<argument>]: its exit code and what it printed, in a fresh shell
  local out rc
  if [ -n "${3:-}" ]; then out="$(bash -c '. "$1"; shift; "$@"' _ "$LIB" "$1" "$2" "$3" 2>&1)"; rc=$?
  else out="$(bash -c '. "$1"; shift; "$@"' _ "$LIB" "$1" "$2" 2>&1)"; rc=$?; fi
  printf '%s [%s]' "$rc" "$out"
}
TWINS=(
  'ps_commit_in_chain|commit||git -cx.y=commit commit -m x|git {-cx.y=comm,comm}it -m x| && git push|'
  'ps_commit_in_chain|merge||git -cx.y=merge merge --continue|git {-cx.y=mer,mer}ge --continue||'
  'ps_add_takes_all|add||git add add -A|git a{dd,dd} -A||'
  'ps_add_takes_all|add||git -cx.y=add add -A|git {-cx.y=a,a}dd -A||'
  'ps_add_scope|add||git -cx.y=add add -A|git {-cx.y=a,a}dd -A| && git commit -m x|'
  'ps_add_scope| -a||git commit -a -m x|git commit -{a,m} x||'
  'ps_add_scope|commit||git -cx.y=commit commit a.txt -m x|git {-cx.y=comm,comm}it a.txt -m x||'
  'ps_is_gh_pr_create|pr||gh --repo=o/xr pr create|gh {--repo=o/x,p}r create||'
  'ps_unread_commit_route|push|git rebase main && |git -cx.y=push push|git {-cx.y=pu,pu}sh||'
  'ps_unread_commit_route|rebase||git -cx.y=rebase rebase main|git {-cx.y=reba,reba}se main| && git push|'
  'ps_unread_move_or_stage|push|git checkout other && |git -cx.y=push push|git {-cx.y=pu,pu}sh||'
  'ps_unread_move_or_stage|checkout||git -cx.y=checkout checkout other|git {-cx.y=check,check}out other| && git push|'
  'ps_unread_write|push|cp a b && git add b && git commit -m x && |git -cx.y=push push|git {-cx.y=pu,pu}sh||'
  'ps_unread_write|commit|cp a b && git add b && |git -cx.y=commit commit -m x|git {-cx.y=comm,comm}it -m x| && git push|'
  "ps_unread_push_source|push||git -cx.y=push push origin no-such-5178|git {-cx.y=pu,pu}sh origin no-such-5178||$CNT/repo"
)
# A push's source is judged only in a repository that holds a commit.
git init -q "$CNT/repo" 2>/dev/null
git -C "$CNT/repo" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false commit -q --allow-empty -m one >/dev/null 2>&1
for row in "${TWINS[@]}"; do
  IFS='|' read -r pred word lead plain braced tail arg <<ROW
$row
ROW
  case "$braced" in
    *[\;\&\|\<\>\$\`\(\)]*) check "#5178 control: [$braced] is one command with nothing a shell runs beside it" "it holds a separator or a substitution"; continue ;;
  esac
  case "$lead$braced$tail" in
    *"$word"*) check "#5178 control: [$lead$braced$tail] holds no [$word]" "it holds the word, so it does not test a pair that makes it" ;;
    *) check "#5178 control: [$lead$braced$tail] holds no [$word]" ok ;;
  esac
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    made="$("$sh" -c "echo $braced")"
    [ "$made" = "$plain" ] && check "#5178 control: $sh makes [$plain] of [$braced]" ok \
      || check "#5178 control: $sh makes [$plain] of [$braced]" "it makes [$made]"
  done
  want="$(answer "$pred" "$lead$plain$tail" "$arg")"
  case "$want" in
    "0 [INDEX]"|[!0]*) check "#5178 control: $pred answers yes for the plain $lead$plain$tail" "it answered $want" ;;
    *) check "#5178 control: $pred answers yes for the plain $lead$plain$tail" ok ;;
  esac
  got="$(answer "$pred" "$lead$braced$tail" "$arg")"
  [ "$got" = "$want" ] && check "#5178 $pred answers for the $word a pair of braces makes as for the plain one: $lead$braced$tail" ok \
    || check "#5178 $pred answers for the $word a pair of braces makes as for the plain one: $lead$braced$tail" "it answered $got, and $want for the plain one"
done
# Braces that make none of it change no answer: each question says of them what it says of the
# same command with the braces written out by hand.
for row in 'ls src/{a,b}|ls src/a src/b' 'echo git a{dd,dd} -A|echo git add add -A' \
           'echo git {-cx.y=pu,pu}sh && git status|echo git -cx.y=push push && git status' \
           "git commit -m '{a,a}dd -A' && git push|git commit -m 'add -A' && git push" \
           'git log --grep={comm,comm}it|git log --grep=commit --grep=commit'; do
  braced="${row%%|*}"; plain="${row#*|}"
  for pred in ps_commit_in_chain ps_add_takes_all ps_add_scope ps_is_gh_pr_create ps_unread_commit_route ps_unread_move_or_stage ps_unread_write ps_add_scope_unreadable; do
    want="$(answer "$pred" "$plain")"; got="$(answer "$pred" "$braced")"
    [ "$got" = "$want" ] && check "#5178 control: $pred answers for braces that make none of it as for the plain one: $braced" ok \
      || check "#5178 control: $pred answers for braces that make none of it as for the plain one: $braced" "it answered $got, and $want for [$plain]"
  done
done
rm -rf "$CNT"

rm -rf "$RD" "$MB"

echo "push-scope: the reader a gate cannot work without (claude-config#480)"

# A gate handed a payload nothing on the machine can read is handed an EMPTY command, and every
# question it then asks of an empty command answers that there is nothing here to refuse. So it
# exits 0 on exactly the command it exists to stop, with nothing said, which is the one failure
# indistinguishable from a clean run (L490, L42, L98).
#
# The question and the sentence live here, once, so no gate writes a second wording of either
# (L613). lib/merge-target.sh's mt_reader_missing is this predicate with python3 filled in.

# ANY ONE of the named tools is enough, because ps_parse_payload reads the payload with jq OR with
# python3: a machine holding either can still read a payload, and a gate that refused on jq alone
# would refuse on every Mac in this house.
if ps_reader_missing claude-config-no-such-tool-4d1; then check "a tool that is not installed reads as missing" ok
else check "a tool that is not installed reads as missing" "ps_reader_missing said it was there"; fi
if ps_reader_missing bash; then check "a tool that IS installed does not read as missing" "ps_reader_missing said bash was absent"
else check "a tool that IS installed does not read as missing" ok; fi
if ps_reader_missing claude-config-no-such-tool-4d1 bash; then
  check "one reader present is enough for both" "ps_reader_missing refused a pair holding bash"
else check "one reader present is enough for both" ok; fi

# The sentence has to NAME the reader and name a remedy that changes the state somebody is stuck
# in (L111), or it is the silence this issue exists to replace.
why="$(ps_reader_absent_why "jq is not on PATH" "this gate reads the command out of the payload with it." "jq")"
case "$why" in *jq*) check "the shared sentence names the reader" ok ;;
  *) check "the shared sentence names the reader" "said: $why" ;; esac
case "$why" in *"Install jq"*) check "the shared sentence names the remedy" ok ;;
  *) check "the shared sentence names the remedy" "said: $why" ;; esac
case "$why" in *"nothing to refuse"*) check "the shared sentence says what the silence looks like" ok ;;
  *) check "the shared sentence says what the silence looks like" "said: $why" ;; esac

# The DETECTOR's sentence (claude-config#486): the payload was legible and what could not run is
# the gate's own rule. A separate sentence rather than a reworded copy, because the two describe
# different failures and a message may claim only what its check measured (L11).
dwhy="$(ps_detector_absent_why "python3 is not on PATH" "this gate scans the diff with it." "python3")"
case "$dwhy" in *python3*) check "the detector sentence names the reader" ok ;;
  *) check "the detector sentence names the reader" "said: $dwhy" ;; esac
case "$dwhy" in *"Install python3"*) check "the detector sentence names the remedy" ok ;;
  *) check "the detector sentence names the remedy" "said: $dwhy" ;; esac
case "$dwhy" in *"finding nothing"*) check "the detector sentence says what the silence looks like" ok ;;
  *) check "the detector sentence says what the silence looks like" "said: $dwhy" ;; esac
# And it does NOT say the payload was empty, which is the other sentence's claim and would send a
# reader to look at the wrong thing (L11, L440).
case "$dwhy" in *"empty payload"*) check "the detector sentence does not claim the payload was empty" "said: $dwhy" ;;
  *) check "the detector sentence does not claim the payload was empty" ok ;; esac

# ps__read_adds is python3 only, and ps_add_takes_all compares its answer against "yes", so a
# missing interpreter answered NO: check-add-scope.sh then allowed every unscoped add on the
# machine. The library has to be able to tell the gate that the reading did not happen, which is a
# different answer from "this add names its paths".
NOPY_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-nopy.XXXXXXXX")"
NOPY="$NOPY_ROOT/bin"; mkdir -p "$NOPY"
for t in bash sh git grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm shasum wc tail printf; do
  p="$(command -v "$t" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$NOPY/$t" 2>/dev/null
done
# The fixture's own premise, asserted rather than assumed: a bare directory that still reaches a
# python3 would make every case below pass for the wrong reason (L159).
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  check "the bare directory really reaches no python3" "it found one, so nothing below measures its absence"
else check "the bare directory really reaches no python3" ok; fi

nopy_lib() {  # nopy_lib <function> <args...> ; the library function with no python3 on PATH
  PATH="$NOPY" "$NOPY/bash" -c '. "$1"; shift; "$@"' _ "$LIB" "$@" 2>&1
}

if nopy_lib ps_add_scope_unreadable "git add -A && git commit -m x && git push" >/dev/null 2>&1; then
  check "an add nothing can read is reported as unread" ok
else check "an add nothing can read is reported as unread" "the library said the add had been read"; fi
# The control on the same question with python3 present: the reading happens, so there is nothing
# to report and the gate goes on to judge the add itself (L159).
if ps_add_scope_unreadable "git add -A && git commit -m x && git push"; then
  check "with python3 present the add is read" "the library still said it could not read the add"
else check "with python3 present the add is read" ok; fi
# And a command with no add at all is not something an absent reader takes anything away from, so
# it is not reported however bare the PATH is (L54, L324).
if nopy_lib ps_add_scope_unreadable "git push" >/dev/null 2>&1; then
  check "a command with no add is not blamed on the missing reader" "it was reported anyway"
else check "a command with no add is not blamed on the missing reader" ok; fi
# Nor is a command whose braces nothing here can write out: with no reader a pair makes no add, as
# it makes no push, so a path in braces is not refused as an add nothing could read (#5178).
for c in 'ls src/{a,b}' 'cp notes/{a,b}.txt out/'; do
  if nopy_lib ps_add_scope_unreadable "$c" >/dev/null 2>&1; then
    check "#5178 control: braces that make no add are not blamed on the missing reader: $c" "it was reported"
  else check "#5178 control: braces that make no add are not blamed on the missing reader: $c" ok; fi
done

rm -rf "$NOPY_ROOT"

# ---------------------------------------------------------------------------
# A command another program runs is judged as the same command written bare (claude-config#1478).
# Every question here read only commands in command position, so `bash -c 'git push --force'`,
# `eval`, `xargs git push`, `nohup git push` and `rtk proxy git push` were no push, commit or add to
# any gate. Each wrapper is asked about each action, and the bare form is asked beside it, so a
# wrapper that is seen only because the bare form is not seen either cannot pass (L1).
# ---------------------------------------------------------------------------
WR="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-wrapped.XXXXXXXX")"
case "${WR%/}" in ''|/|"${HOME%/}") echo "refusing: throwaway came back as '$WR'" >&2; exit 2 ;; esac
git init -q "$WR/target" 2>/dev/null
git init -q "$WR/session" 2>/dev/null
WT="$WR/target"; WS="$WR/session"
# Each wrapper with a %s where the command goes. The string wrappers hand it over single quoted.
WRAPPERS=("bash -c '%s'" "sh -c '%s'" "zsh -c '%s'" "bash -lc '%s'" "bash -e -o pipefail -c '%s'"
          "/bin/bash -c '%s'" "eval '%s'" "eval %s" "env -S '%s'" "xargs %s" "xargs -n 1 -I{} %s"
          "nohup %s" "time %s" "time -p %s" "nice -n 5 %s" "timeout 30 %s" "caffeinate -i %s"
          "env A=1 %s" "command %s" "sudo %s" "rtk proxy %s" "sudo -u dan bash -c '%s'"
          "nohup bash -c \"%s\"" "find . -maxdepth 0 -exec %s \\;" "find . -maxdepth 0 -ok %s \;" "watch -n 5 '%s'"
          "watch -x %s" "script -q /dev/null %s" "script -q -c '%s' /dev/null" "parallel %s ::: x" "parallel ::: '%s'")
wrap() { printf "$1" "$2"; }   # wrap <wrapper> <command>
asked() { if "$1" "$2"; then echo yes; else echo no; fi; }   # asked <predicate> <command>
for pair in "ps_is_git_push|git push --force origin main" "ps_is_git_commit|git commit -m x" \
            "ps_is_git_add|git add -A" "ps_is_gh_pr_create|gh pr create --fill"; do
  pred="${pair%%|*}"; bare="${pair#*|}"
  [ "$(asked "$pred" "$bare")" = yes ] && check "#1478 control: $pred sees the bare $bare" ok \
    || check "#1478 control: $pred sees the bare $bare" "the bare form was not seen"
  for w in "${WRAPPERS[@]}"; do
    c="$(wrap "$w" "$bare")"
    [ "$(asked "$pred" "$c")" = yes ] && check "#1478 $pred sees: $c" ok || check "#1478 $pred sees: $c" "not seen"
  done
done
# Where it runs: the cd in force for the wrapper, and a cd inside the string.
for w in "${WRAPPERS[@]}"; do
  c="cd $WT && $(wrap "$w" "git push")"
  got="$(ps_repo_dir "$c" "$WS" 2>/dev/null)"
  [ "$got" = "$WT" ] && check "#1478 the cd before the wrapper names the repo: $c" ok \
    || check "#1478 the cd before the wrapper names the repo: $c" "resolved to [$got]"
done
for w in "bash -c '%s'" "sh -c '%s'" "eval '%s'" "env -S '%s'" "nohup bash -c \"%s\""; do
  c="$(wrap "$w" "cd $WT && git push")"
  got="$(ps_repo_dir "$c" "$WS" 2>/dev/null)"
  [ "$got" = "$WT" ] && check "#1478 a cd inside the string names the repo: $c" ok \
    || check "#1478 a cd inside the string names the repo: $c" "resolved to [$got]"
done
got="$(ps_repo_dir "bash -c 'cd $WT' && git push" "$WS" 2>/dev/null)"
[ "$got" = "$WS" ] && check "#1478 a cd inside bash -c does not move a push after it" ok \
  || check "#1478 a cd inside bash -c does not move a push after it" "resolved to [$got]"
# The commit chained before a push, and what its adds take.
for w in "${WRAPPERS[@]}"; do
  c="$(wrap "$w" "git commit -m x") && git push"
  ps_commit_in_chain "$c" && check "#1478 a commit in the chain is seen: $c" ok \
    || check "#1478 a commit in the chain is seen: $c" "not seen"
  c="$(wrap "$w" "git add -A") && git commit -m x && git push"
  got="$(ps_add_scope "$c" | awk 'NR == 1')"
  [ "$got" = ALL ] && check "#1478 an add of everything is read: $c" ok || check "#1478 an add of everything is read: $c" "scope [$got]"
  ps_add_takes_all "$(wrap "$w" "git add -A")" && check "#1478 ps_add_takes_all: $w" ok || check "#1478 ps_add_takes_all: $w" "not seen"
done
got="$(ps_add_scope "bash -c 'git add a.txt b.txt && git commit -m x' && git push" | tr '\n' ' ')"
[ "$got" = "PATHS a.txt b.txt " ] && check "#1478 the paths an add in a string names are read" ok \
  || check "#1478 the paths an add in a string names are read" "scope [$got]"
# A wrapper whose string cannot be read is never read as no add: the gates widen and say so (L98).
got="$(ps_add_scope "CMD='git add -A'; bash -c \"\$CMD\" && git commit -m x && git push" | awk 'NR == 1')"
[ "$got" = UNKNOWN ] && check "#1478 an add in a string that cannot be read is UNKNOWN" ok \
  || check "#1478 an add in a string that cannot be read is UNKNOWN" "scope [$got]"
ps_add_takes_all "CMD='git add -A'; eval \"\$CMD\"" && check "#1478 and an unread add is taken to take everything" ok \
  || check "#1478 and an unread add is taken to take everything" "read as scoped"
# What only mentions a wrapper is still text.
for c in "echo \"bash -c 'git push'\"" "git commit -m \"eval git push\"" "grep -n 'xargs git push' notes.md" \
         "$(printf "cat <<'EOF'\nbash -c 'git push'\nEOF")"; do
  [ "$(asked ps_is_git_push "$c")" = no ] && check "#1478 control: no push in: $c" ok || check "#1478 control: no push in: $c" "seen as a push"
done
got="$(ps_add_scope "echo \"bash -c 'git add -A'\" && git commit -m x && git push" | awk 'NR == 1')"
[ "$got" = INDEX ] && check "#1478 control: an add only echoed takes nothing" ok || check "#1478 control: an add only echoed takes nothing" "scope [$got]"
# A script run by its path or sourced is unreadable (claude-config#1623), but unlike a wrapper it
# holds no records of its own: it is the command itself. So a gate whose action is that script, a
# repo's merge tool run as `./scripts/merge-when-green.sh 7`, still finds it, as it did before the
# script was reported unreadable; a wrapper around it is still a container and not a second action.
is_merge_tool() { case "$1" in *merge-when-green.sh*) return 0 ;; esac; return 1; }
for c in "./scripts/merge-when-green.sh 7" "cd $WT && scripts/merge-when-green.sh 7" "~/bin/merge-when-green.sh 7"; do
  n="$(ps__action_records "$c" is_merge_tool | tr -cd '\036' | wc -c | tr -d ' ')"
  [ "$n" = 1 ] && check "#1623 a merge tool run by its path is still one action: $c" ok \
    || check "#1623 a merge tool run by its path is still one action: $c" "found $n"
done
n="$(ps__action_records "bash -c './scripts/merge-when-green.sh 7'" is_merge_tool | tr -cd '\036' | wc -c | tr -d ' ')"
[ "$n" = 1 ] && check "#1623 inside bash -c it is one action, the wrapper none" ok \
  || check "#1623 inside bash -c it is one action, the wrapper none" "found $n"
ps_unreadable "./build.sh && git push" && [ "$PS_UNREAD_WRAPPER" = direct ] \
  && check "#1623 a script run by its path is unreadable, as a direct run" ok \
  || check "#1623 a script run by its path is unreadable, as a direct run" "wrapper [$PS_UNREAD_WRAPPER]"
ps_unreadable ". ./env.sh && git push" && [ "$PS_UNREAD_WRAPPER" = source ] \
  && check "#1623 a sourced file is unreadable, as a source" ok \
  || check "#1623 a sourced file is unreadable, as a source" "wrapper [$PS_UNREAD_WRAPPER]"
ps_unreadable "/usr/bin/git push && /opt/homebrew/bin/gh pr list" \
  && check "#1623 control: git and gh by their paths are read, not scripts" "wrapper [$PS_UNREAD_WRAPPER]" \
  || check "#1623 control: git and gh by their paths are read, not scripts" ok
[ "$(asked ps_is_git_push "/opt/homebrew/bin/git push")" = yes ] && check "#1623 control: a push by git's path is a push" ok \
  || check "#1623 control: a push by git's path is a push" "not seen"
rm -rf "$WR"

# A field ending in a separator drops the empty last argument the here string's newline made, by a
# slice rather than unset "PS_RUN_ARGS[$_last]", whose subscript the Slack drafts gate cannot follow
# (#2465). Two arguments either way, the second without the newline, and no empty third.
for f in "$(printf 'git\035push\035\035a b\037c\037')" "$(printf 'git\035push\035\035a b\037c')"; do
  # The tool and its subcommand are handed in: written out in the string, they are git's own
  # words handed to a function no gate reads, and a run of this file by its path is refused.
  r="$(bash -c '. "$1"; ps__tool_field "$2" "$3" "$4" ""; printf "%s|%s|%s" "${#PS_RUN_ARGS[@]}" "${PS_RUN_ARGS[0]}" "${PS_RUN_ARGS[1]}"' _ "$LIB" "$f" git push)"
  check "#2465 a field's arguments are read whole, with no empty last one (a field of ${#f} bytes)" \
    "$([ "$r" = "2|a b|c" ] && echo ok || echo "got [$r]")"
done

echo "push-scope: a merge of main still in progress, concluded by the command that pushes (claude-config#3062)"

# ps_pending_merge_of_default answers whether the commit a command makes before it pushes would
# conclude a merge that brings the default branch's commits in, which no gate can set apart before
# that commit exists. It asks ps_commit_in_chain, the question every gate asks before folding the
# pending commit in, so it is true exactly where the gates would misread.
. "$DIR/lib/merged-main-fixture.sh"
WP="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.pendmerge.XXXXXXXX")"
PW="$(mmf_repo "$WP" pending guide/old.md $'from main\n')"
mmf_pending "$PW" guide/old.md && check "#3062 the fixture leaves a merge of main in progress" ok \
  || check "#3062 the fixture leaves a merge of main in progress" "it does not, so the cases below prove nothing"
r="$(ps_pending_merge_of_default "git commit --no-edit && git push" "$PW")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = origin/main ] && check "#3062 a commit and push in one command concludes the merge of main" ok \
  || check "#3062 a commit and push in one command concludes the merge of main" "exit $rc, printed [$r]"
r="$(cd "$PW" && ps_pending_merge_of_default "git commit --no-edit && git push")"; rc=$?
[ "$rc" -eq 0 ] && check "#3062 the directory defaults to where it is asked" ok || check "#3062 the directory defaults to where it is asked" "exit $rc"
ps_pending_merge_of_default "git push" "$PW" >/dev/null; rc=$?
[ "$rc" = "$NO" ] && check "#3062 a push alone does not conclude it" ok || check "#3062 a push alone does not conclude it" "exit $rc"
# git merge --continue concludes the same merge and makes the same commit, so it is a commit in the
# chain, for every gate and for this question (claude-config#3081). It used to be read as no commit
# at all, so no gate folded the pending merge commit in and a conflict resolution went out unread.
# Measured on git 2.51.1 with a merge in progress: --continue is the only spelling of git merge that
# concludes it. A git merge with anything else, or with nothing, is refused there ("You have not
# concluded your merge"), and --continue beside any other argument is refused too.
for c in "git merge --continue && git push" "git merge --continue; git push" "git merge --continue;git push" \
         "GIT_EDITOR=true git merge --continue && git push" "git -c core.editor=true merge --continue && git push" \
         "rtk git merge --continue && git push" "cd $PW && git merge --continue && git push origin HEAD" \
         "bash -c 'git merge --continue' && git push" "eval \"git merge --continue\" && git push" \
         "/usr/bin/git merge --continue&&git push"; do
  ps_commit_in_chain "$c" && check "#3081 concluding a merge is a commit in the chain: $c" ok \
    || check "#3081 concluding a merge is a commit in the chain: $c" "not seen"
done
# What does not conclude a merge is not one. A git merge naming a branch starts a merge: nothing of
# it is in the index when the gates run, so there is no pending commit to fold in.
for c in "git push" "git merge --abort && git push" "git merge --quit; git push" \
         "git merge --no-edit origin/main && git push" "git merge-base --is-ancestor a b && git push" \
         "git merge --continued && git push"; do
  ps_commit_in_chain "$c" && check "#3081 control: no commit in the chain: $c" "seen as a commit" \
    || check "#3081 control: no commit in the chain: $c" ok
done
r="$(ps_pending_merge_of_default "git merge --continue && git push" "$PW")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = origin/main ] && check "#3081 git merge --continue and a push in one command concludes the merge of main" ok \
  || check "#3081 git merge --continue and a push in one command concludes the merge of main" "exit $rc, printed [$r]"
ps_pending_merge_of_default "git merge --abort && git push" "$PW" >/dev/null; rc=$?
[ "$rc" = "$NO" ] && check "#3081 abandoning the merge and pushing does not conclude it" ok \
  || check "#3081 abandoning the merge and pushing does not conclude it" "exit $rc"
git -C "$PW" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false commit -q --no-edit >/dev/null 2>&1
ps_pending_merge_of_default "git commit --no-edit && git push" "$PW" >/dev/null; rc=$?
[ "$rc" = "$NO" ] && check "#3062 once the merge is committed nothing is pending" ok || check "#3062 once the merge is committed nothing is pending" "exit $rc"
# A clean merge of main left in progress again, first with origin/main known (the control: it is
# pending), then with no default branch known, where nothing can say what came from main and the
# gates judge the range whole as ps_merged_apart does, so it does not answer yes.
git -C "$PW" checkout -q main >/dev/null 2>&1
printf 'again\n' > "$PW/again.txt"; git -C "$PW" add again.txt >/dev/null 2>&1
git -C "$PW" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false commit -qm again >/dev/null 2>&1
git -C "$PW" push -q origin main >/dev/null 2>&1
git -C "$PW" checkout -q feat >/dev/null 2>&1
git -C "$PW" -c user.name=t -c user.email=t@t.t merge -q --no-commit --no-ff origin/main >/dev/null 2>&1
ps_pending_merge_of_default "git commit --no-edit && git push" "$PW" >/dev/null \
  && check "#3062 control: a clean merge of main left uncommitted is pending" ok \
  || check "#3062 control: a clean merge of main left uncommitted is pending" "said it is not"
git -C "$PW" update-ref -d refs/remotes/origin/main >/dev/null 2>&1
git -C "$PW" symbolic-ref -d refs/remotes/origin/HEAD >/dev/null 2>&1
ps_pending_merge_of_default "git commit --no-edit && git push" "$PW" >/dev/null; rc=$?
[ "$rc" = "$NO" ] && check "#3062 with no default branch known it does not answer yes" ok \
  || check "#3062 with no default branch known it does not answer yes" "exit $rc"
rm -rf "$WP"

echo "push-scope: a commit written straight after a bracket or a backquote (claude-config#3091)"

# ps_commit_in_chain read where a git starts from a list of characters that left out the opener of a
# subshell and of a command substitution, so `(git commit -m x) && git push` was read as no commit:
# no gate folded the pending commit in, and it went out unread. ps__git_add_in_chain has accepted
# those openers since #2203; the commit question now reads them the same way, for both spellings it
# knows (git commit, and git merge --continue since #3081). The word that ends the spelling may be
# closed the same way, `(git commit)`, or be followed by a separator with no space between.
for c in "(git commit -m x) && git push" "(git merge --continue) && git push" \
         "x=\$(git commit -m x) && git push" "x=\$(git merge --continue) && git push" \
         "echo \"\$(git commit -m x)\" && git push" "x=\`git commit -m x\` && git push" \
         "x=\`git merge --continue\` && git push" "(git commit) && git push" \
         "(rtk git commit -m x) && git push" "(/usr/bin/git commit -m x) && git push" \
         "(git -c core.editor=true merge --continue); git push" \
         "git commit;git push" "git commit&&git push" "git commit|cat; git push"; do
  ps_commit_in_chain "$c" && check "#3091 a commit after an opener is a commit in the chain: $c" ok \
    || check "#3091 a commit after an opener is a commit in the chain: $c" "not seen"
done
# What an opener starts but is no commit stays none, and the shapes read before are read still.
for c in "(git commit-graph write) && git push" "(git committed) && git push" "(git log) && git push" \
         "(legit commit -m x) && git push" "(git merge --abort) && git push" \
         "x=\$(git merge-base a b) && git push" "(git merge --continued) && git push" \
         "x=\$(git rev-parse HEAD) && git push"; do
  ps_commit_in_chain "$c" && check "#3091 control: no commit in the chain: $c" "seen as a commit" \
    || check "#3091 control: no commit in the chain: $c" ok
done
for c in "git commit -m x && git push" "(cd sub && git commit -m x) && git push" "{ git commit -m x; } && git push"; do
  ps_commit_in_chain "$c" && check "#3091 control: read before, and still: $c" ok \
    || check "#3091 control: read before, and still: $c" "not seen"
done

echo "push-scope: commits a command makes by a route no gate can read (claude-config#3092)"

# The five questions push-scope-notice.sh asks answer no with PS_NO (claude-config#3120), a code a
# crash inside one cannot give: never 1 or 2 (bash's own for an unbound variable or a misused
# builtin, and what a failing test, git, grep, awk or python3 gives as a last command), 3 (what
# ps__shell_segments gives), 126 or 127, or 128 and over (git's fatal errors, and every signal).
case "$NO" in
  ''|*[!0-9]*) check "#3120 the questions' no has a code of its own" "PS_NO is [$NO]" ;;
  *) if [ "$NO" -ge 4 ] && [ "$NO" -le 125 ]; then check "#3120 the questions' no has a code of its own" ok
     else check "#3120 the questions' no has a code of its own" "PS_NO is $NO, which a crash can give"; fi ;;
esac

# ps_unread_commit_route answers whether a command runs, before a push, a git command that puts
# commits on the branch (or stages changes for a commit later in the command) by a route other than
# the two the gates read, git commit and git merge --continue. Measured in throwaway repositories on
# git 2.51.1: each of these makes at least one commit that did not exist when a gate would have run.
# It prints the route as the refusal names it.
# A command of several lines is named on one, its line ends written out, so a FAIL line never goes on
# at the margin (test-fail-margin.sh).
route_is() { # route_is <description> <command> <the route it must print>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_commit_route "$2")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$r" = "$3" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r], wanted [$3]"; fi
}
no_route() { # no_route <description> <command>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_commit_route "$2")"; rc=$?
  if [ "$rc" = "$NO" ] && [ -z "$r" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r]"; fi
}
# The seven the issue names.
route_is "#3092 a route no gate reads" "git rebase --continue && git push" "git rebase --continue"
route_is "#3092 a route no gate reads" "git cherry-pick --continue && git push" "git cherry-pick --continue"
route_is "#3092 a route no gate reads" "git revert --continue && git push" "git revert --continue"
route_is "#3092 a route no gate reads" "git am --continue && git push" "git am --continue"
route_is "#3092 a route no gate reads" "git merge --no-edit side && git push" "git merge"
route_is "#3092 a route no gate reads" "git cherry-pick abc123 && git push" "git cherry-pick"
route_is "#3092 a route no gate reads" "git pull --no-edit && git push" "git pull"
# The same six commands spelled another way make commits too (measured beside the seven): a rebase
# onto a branch, a revert or an am that starts, a --skip that replays the rest, a merge that only
# fast forwards (it makes no commit, and still puts commits on the branch that were not there), and
# the forms that stage for a commit later in the command.
route_is "#3092 the same command, started rather than continued" "git rebase origin/main && git push --force-with-lease" "git rebase"
route_is "#3092 the same command, started rather than continued" "git revert --no-edit HEAD && git push" "git revert"
route_is "#3092 the same command, started rather than continued" "git am fix.patch && git push" "git am"
route_is "#3092 a skip replays the commits after it" "git rebase --skip; git push -f" "git rebase --skip"
route_is "#3092 a skip replays the commits after it" "git cherry-pick --skip && git push" "git cherry-pick --skip"
route_is "#3092 a fast forward puts commits on the branch too" "git merge --ff-only side && git push" "git merge"
route_is "#3092 a pull that rebases replays this branch's commits" "git pull --rebase && git push" "git pull"
route_is "#3092 staged for a commit later in the command" "git merge --squash side && git commit -m x && git push" "git merge"
route_is "#3092 staged for a commit later in the command" "git cherry-pick -n abc123 && git commit -m x && git push" "git cherry-pick"
route_is "#3092 staged for a commit later in the command" "git merge --no-commit side && git commit -m x && git push" "git merge"
# However the git is written, as every other question here reads one.
route_is "#3092 however the git is written" "rtk git pull && rtk git push" "git pull"
route_is "#3092 however the git is written" "git -C /tmp/x pull && git -C /tmp/x push" "git pull"
route_is "#3092 however the git is written" "GIT_EDITOR=true git rebase --continue && git push" "git rebase --continue"
route_is "#3092 however the git is written" "git -c core.editor=true rebase --continue && git push" "git rebase --continue"
route_is "#3092 however the git is written" "/usr/bin/git pull&&git push" "git pull"
route_is "#3092 however the git is written" "git pull;git push" "git pull"
route_is "#3092 however the git is written" $'git pull\ngit push' "git pull"
route_is "#3092 however the git is written" "(git rebase --continue) && git push" "git rebase --continue"
route_is "#3092 however the git is written" "bash -c 'git pull && git push'" "git pull"
route_is "#3092 however the git is written" "git fetch origin && git merge origin/main && git push origin HEAD" "git merge"
route_is "#3092 the first route is the one named" "git pull && git rebase --continue && git push" "git pull"
route_is "#3092 a route after one that makes nothing is still found" "git merge --abort; git merge side && git push" "git merge"
# What makes no commit and stages nothing is no route: measured, --abort and --quit of each. A git
# merge --continue is the commit ps_commit_in_chain reads, so the gates read it and it is not one.
for c in "git push" "git commit -m x && git push" "git add -A && git commit -m x && git push" \
         "git merge --continue && git push" "git merge --abort && git push" "git merge --quit; git push" \
         "git rebase --abort && git push" "git rebase --quit && git push" \
         "git cherry-pick --abort && git push" "git cherry-pick --quit; git push" \
         "git revert --abort && git push" "git revert --quit && git push" \
         "git am --abort && git push" "git am --quit && git push" \
         "git merge-base --is-ancestor a b && git push" "git fetch origin && git push" \
         "git log --grep=rebase && git push" "git branch -d merge && git push" \
         "git status && git push origin pull"; do
  no_route "#3092 control: no route in the command" "$c"
done
# A route nothing pushes after is not this question's: with no push, or with the push before it,
# what it makes is not carried by a push in this command.
for c in "git rebase --continue" "git pull" "git merge side" "git push && git pull" \
         "git push origin feat; git checkout main && git pull" "git push -u origin feat && git merge --no-edit side"; do
  no_route "#3092 control: nothing pushes what it makes" "$c"
done
# Words that only name a route, in a message or a heredoc body, run nothing.
no_route "#3092 control: a route named in a commit message" "git commit -m 'run git pull and then git rebase --continue' && git push"
no_route "#3092 control: a route named in a heredoc body" \
  $'git commit -F - <<\'EOF\'\nRefuse git pull && git push in one command\n\ngit rebase --continue && git push is refused too.\nEOF\ngit push'
no_route "#3092 control: a route named in an echo" "echo git pull && git push"
# With nothing to read the command, the crude cut still finds the route, so a missing reader refuses
# rather than letting the command past unread (L42).
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_commit_route "git pull && git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "git pull" ] && check "#3092 with no reader the route is still found" ok \
  || check "#3092 with no reader the route is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_commit_route "GIT_EDITOR=true git rebase --continue; git push -f")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "git rebase --continue" ] && check "#3092 with no reader a continued rebase is still found" ok \
  || check "#3092 with no reader a continued rebase is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_commit_route "git merge --abort && git push")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3092 with no reader an abandoned merge is still no route" ok \
  || check "#3092 with no reader an abandoned merge is still no route" "exit $rc, printed [$r]"

echo "push-scope: a branch moved or a commit staged by a route no gate reads (claude-config#3098)"

# ps_unread_move_or_stage answers whether a command runs, before a push, a git command that changes
# what the push sends without making a commit: one that MOVES the branch onto commits that already
# exist (or off ones a gate read), or one that changes the INDEX by a route other than git add ahead
# of a commit and a push. It prints `move` or `stage`, a space, and the route as the refusal names
# it. Each spelling below was measured first in a throwaway repository on git 2.51.1 (HEAD, the tree
# the index holds and the files compared before and after), and the controls are the spellings
# measured to change neither HEAD nor the index.
moves_or_stages() { # moves_or_stages <description> <command> <what it must print>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_move_or_stage "$2")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$r" = "$3" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r], wanted [$3]"; fi
}
neither() { # neither <description> <command>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_move_or_stage "$2")"; rc=$?
  if [ "$rc" = "$NO" ] && [ -z "$r" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r]"; fi
}
# The branch moves: HEAD names another commit afterwards, so the push sends commits no gate read, or
# leaves out ones a gate read as part of it.
while IFS='|' read -r c want; do
  [ -n "$c" ] || continue
  moves_or_stages "#3098 the branch is moved before the push" "$c" "move $want"
done <<'MOVES'
git checkout main && git push|git checkout
git switch main && git push|git switch
git checkout -b new origin/main && git push -u origin new|git checkout
git switch -c new side && git push -u origin new|git switch
git checkout -B feat side && git push -f|git checkout
git checkout --detach side && git push origin HEAD:refs/heads/x|git checkout
git switch --detach side && git push origin HEAD:refs/heads/x|git switch
git checkout - && git push|git checkout
git checkout --orphan fresh && git commit -m x && git push -u origin fresh|git checkout
git checkout -b new --track origin/main && git push|git checkout
git checkout --track origin/other && git push|git checkout
git checkout -f -b new && git push|git checkout
git checkout side -- && git push|git checkout
git reset --hard origin/main && git push -f|git reset
git reset --hard side && git push|git reset
git reset --soft HEAD~1 && git commit -m x && git push -f|git reset
git reset HEAD~1; git push -f|git reset
git reset --keep side && git push|git reset
git reset --hard @{u} && git push|git reset
git update-ref refs/heads/feat side && git push|git update-ref
git update-ref HEAD side && git push|git update-ref
git symbolic-ref HEAD refs/heads/side && git push|git symbolic-ref
git bisect reset && git push|git bisect
git bisect start HEAD main && git push|git bisect
git filter-branch -f --msg-filter cat HEAD~1..HEAD && git push -f|git filter-branch
git stash branch fromstash && git push -u origin fromstash|git stash branch
git rebase --abort && git push|git rebase --abort
git cherry-pick --abort && git push|git cherry-pick --abort
git revert --abort && git push|git revert --abort
git am --abort && git push|git am --abort
MOVES
# The index changes by a route other than git add, and a commit later in the command takes it: the
# gates fold in the index as it was before the command ran.
while IFS='|' read -r c want; do
  [ -n "$c" ] || continue
  moves_or_stages "#3098 staged by another route for a commit the command then pushes" "$c" "stage $want"
done <<'STAGES'
git apply --index fix.patch && git commit -m x && git push|git apply
git apply --cached fix.patch && git commit -m x && git push|git apply
git apply --3way fix.patch && git commit -m x && git push|git apply
git apply -3 fix.patch && git commit -m x && git push|git apply
git stash pop && git commit -m x && git push|git stash pop
git stash pop --index && git commit -m x && git push|git stash pop
git stash apply && git add -A && git commit -m x && git push|git stash apply
git stash; git commit --allow-empty -m x; git push|git stash
git stash push -u -m aside; git commit --allow-empty -m x; git push|git stash
git stash -k; git commit -m x; git push|git stash
git rm old.txt && git commit -m x && git push|git rm
git rm --cached old.txt && git commit -m x && git push|git rm
git mv old.txt older.txt && git commit -m x && git push|git mv
git checkout side -- notes.txt && git commit -m x && git push|git checkout
git checkout origin/main -- a.txt b.txt && git commit -m x && git push|git checkout
git checkout HEAD -- a.txt && git commit -m x && git push|git checkout
git restore --staged a.txt && git commit -m x && git push|git restore
git restore -S a.txt && git commit -m x && git push|git restore
git restore -s side -SW a.txt && git commit -m x && git push|git restore
git restore --source=side --staged a.txt && git commit -m x && git push|git restore
git reset && git add a.txt && git commit -m x && git push|git reset
git reset -q && git commit -m x && git push|git reset
git reset HEAD && git commit -m x && git push|git reset
git reset -- a.txt && git commit -m x && git push|git reset
git reset HEAD -- a.txt && git commit -m x && git push|git reset
git reset --hard && git commit --allow-empty -m x && git push|git reset
git reset --hard HEAD && git commit --allow-empty -m x && git push|git reset
git read-tree side && git commit -m x && git push|git read-tree
git update-index --add hand.txt && git commit -m x && git push|git update-index
git update-index --force-remove old.txt && git commit -m x && git push|git update-index
git update-index --chmod=+x old.txt && git commit -m x && git push|git update-index
git merge --abort && git commit -m x && git push|git merge --abort
git checkout side -- notes.txt && git merge --continue && git push|git checkout
STAGES
# A move is named ahead of a staging route, wherever each stands: it is refused whatever follows it.
moves_or_stages "#3098 a move is named ahead of a staging route" "git rm old.txt && git checkout main && git push" "move git checkout"
moves_or_stages "#3098 a move is named ahead of a staging route" "git stash && git checkout main && git commit -m x && git push" "move git checkout"
moves_or_stages "#3098 the first staging route is the one named" "git rm old.txt && git mv a b && git commit -m x && git push" "stage git rm"
moves_or_stages "#3098 a route after one that changes nothing is still found" "git checkout -b new && git reset --hard side && git push" "move git reset"
# However the git is written, as every other question here reads one.
moves_or_stages "#3098 however the git is written" "rtk git checkout main && rtk git push" "move git checkout"
moves_or_stages "#3098 however the git is written" "git -C /tmp/x reset --hard origin/main && git -C /tmp/x push -f" "move git reset"
moves_or_stages "#3098 however the git is written" "GIT_TRACE=0 git switch main && git push" "move git switch"
moves_or_stages "#3098 however the git is written" "git -c advice.detachedHead=false checkout side && git push" "move git checkout"
moves_or_stages "#3098 however the git is written" "/usr/bin/git checkout main&&git push" "move git checkout"
moves_or_stages "#3098 however the git is written" "git checkout main;git push" "move git checkout"
moves_or_stages "#3098 however the git is written" $'git checkout main\ngit push' "move git checkout"
moves_or_stages "#3098 however the git is written" "(git checkout main) && git push" "move git checkout"
moves_or_stages "#3098 however the git is written" "bash -c 'git checkout main && git push'" "move git checkout"
moves_or_stages "#3098 however the git is written" "(git stash pop) && git commit -m x && git push" "stage git stash pop"
moves_or_stages "#3098 however the git is written" "git stash pop;git commit -m x;git push" "stage git stash pop"
moves_or_stages "#3098 however the git is written" "git fetch origin && git checkout origin/main -- a.txt && git commit -m x && git push origin HEAD" "stage git checkout"
# Measured to change neither HEAD nor the index: a branch made where HEAD already is, files written
# back from the index, the forms that only look, and a sequence left where it stands.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  neither "#3098 control: neither HEAD nor the index changes" "$c"
done <<'HARMLESS'
git push
git commit -m x && git push
git add -A && git commit -m x && git push
git checkout -b new && git add a.txt && git commit -m x && git push -u origin new
git checkout -q -b new && git push -u origin new
git checkout -B new && git push -u origin new
git switch -c new && git commit -am x && git push -u origin new
git switch --create new && git push -u origin new
git switch -C new && git push -u origin new
git checkout -- README.md && git commit -am x && git push
git checkout . && git commit -am x && git push
git checkout && git push
git restore README.md && git commit -am x && git push
git restore --source=side a.txt && git commit -m x && git push
git reset --soft && git commit -m x && git push
git reset --soft HEAD && git commit -m x && git push
git apply --check fix.patch && git commit -m x && git push
git apply --stat fix.patch && git commit -m x && git push
git rm -n old.txt && git commit -m x && git push
git rm --dry-run old.txt && git commit -m x && git push
git mv -n old.txt older.txt && git commit -m x && git push
git stash list && git commit -m x && git push
git stash show && git commit -m x && git push
git stash drop && git commit -m x && git push
git update-index --refresh; git commit -m x && git push
git update-index -q --refresh && git commit -m x && git push
git symbolic-ref --short HEAD && git push
git symbolic-ref -q refs/remotes/origin/HEAD; git push
git branch -f other side && git push
git branch -m renamed && git push -u origin renamed
git rebase --quit && git push
git cherry-pick --quit; git push
git am --quit && git push
git merge --quit && git commit -m x && git push
git fetch origin && git push
git log --grep=checkout && git push
git branch -d reset && git push
git status && git push origin checkout
git checkout -b new 2>&1 && git push -u origin new
git checkout -b new >/dev/null 2>&1 && git push -u origin new
git checkout -b new > out.txt && git push -u origin new
git symbolic-ref --short HEAD 2>/dev/null; git push
git symbolic-ref HEAD > branch.txt; git push
git reset --soft 2>&1; git commit -m x; git push
git update-index --refresh >/dev/null; git commit -m x && git push
git stash list | wc -l; git commit -m x && git push
x=$(git symbolic-ref --short HEAD) && git push origin "$x"
HARMLESS
# A redirection is none of git's own words, and since #3322 the reader hands none over, so a branch
# made at HEAD with its output sent away is still that, and a move with its output sent away still a
# move.
moves_or_stages "#3098 a redirection is not one of git's words" "git checkout main 2>&1 | tail -1; git push" "move git checkout"
moves_or_stages "#3098 a redirection is not one of git's words" "git checkout -b new origin/main >/dev/null 2>&1 && git push -u origin new" "move git checkout"
moves_or_stages "#3098 a redirection is not one of git's words" "git reset 2>/dev/null; git commit -m x; git push" "stage git reset"
moves_or_stages "#3098 a redirection is not one of git's words" "git apply --index < fix.patch && git commit -m x && git push" "stage git apply"
# claude-config#3322: the reader hands over no redirection, wherever one was written, so this reader
# steps over none itself. A quoted word that only looks like one is a word of git's, which the step
# this reader used to take passed over: `git checkout -b new '>odd'` names a start point, so it is no
# branch made where HEAD already is.
moves_or_stages "#3322 a quoted word that looks like a redirection is one of git's words" "git checkout -b new '>odd' && git push -u origin new" "move git checkout"
moves_or_stages "#3322 a redirection before the words is not one of git's words" "git checkout 2>&1 main; git push" "move git checkout"
r="$(ps_unread_move_or_stage "git checkout > out.txt -b new && git push -u origin new")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3322 a branch made at HEAD with a redirection before its words is still that" ok \
  || check "#3322 a branch made at HEAD with a redirection before its words is still that" "exit $rc, printed [$r]"
# With nothing to read the command the words are the crude cut's, and a redirection is taken out of
# those once too (ps__drop_redirections), by its look alone.
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_move_or_stage "git checkout -b new > out.txt && git push -u origin new")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3322 with no reader a redirection is still none of git's words" ok \
  || check "#3322 with no reader a redirection is still none of git's words" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_runs_git "git push > out.txt origin 2>&1 main" push && printf '%s,' "${PS_RUN_ARGS[@]}")"
[ "$r" = "origin,main," ] && check "#3322 with no reader the words handed out hold no redirection" ok \
  || check "#3322 with no reader the words handed out hold no redirection" "got [$r]"
# A move inside a loop, a condition or a list is one too.
moves_or_stages "#3098 wherever the command stands" "for b in a b; do git checkout \$b && git push; done" "move git checkout"
moves_or_stages "#3098 wherever the command stands" "if git checkout main; then git push; fi" "move git checkout"
moves_or_stages "#3098 wherever the command stands" "git checkout main || exit 1; git push" "move git checkout"
moves_or_stages "#3098 a target worked out by another command is still a target" 'git reset --hard "$(git merge-base HEAD origin/main)" && git push -f' "move git reset"
# A file written by git apply with no --index, --cached or --3way is a file written, as by any
# program: the index is as the gates read it (measured), so this question lets it through. What a
# later git add or commit -a takes of it is the wider gap ps_unread_write closes (claude-config#3113).
neither "#3098 control: a patch applied to the files only" "git apply fix.patch && git commit -m x && git push"
# A staging route with no commit after it changes nothing the push sends: the push carries commits,
# and none was made. Nor does one that comes after the commit.
for c in "git stash pop && git push" "git stash && git push" "git rm --cached a.txt && git push" \
         "git merge --abort && git push" "git apply --index fix.patch && git push" "git reset && git push" \
         "git restore --staged a.txt; git push" "git commit -m x && git stash pop && git push" \
         "git commit -m x && git rm old.txt && git push"; do
  neither "#3098 control: nothing commits what it staged before the push" "$c"
done
# Nothing pushes after it: with no push, or with the push before it.
for c in "git checkout main" "git reset --hard origin/main" "git push && git checkout main" \
         "git push origin feat; git checkout main && git pull" "git stash pop && git commit -m x" \
         "git push -u origin feat && git rm old.txt && git commit -m x"; do
  neither "#3098 control: nothing pushes afterwards" "$c"
done
# Words that only name a route, in a message or a heredoc body, run nothing.
neither "#3098 control: a route named in a commit message" "git commit -m 'git checkout main and git reset --hard, then git push' && git push"
neither "#3098 control: a route named in a heredoc body" \
  $'git commit -F - <<\'EOF\'\nRefuse git checkout main && git push in one command\n\ngit stash pop && git commit -m x && git push is refused too.\nEOF\ngit push'
neither "#3098 control: a route named in an echo" "echo git checkout main && git push"
# The question #3092 asks is left as it was: an abandoned sequence makes no commit, so it is not one
# of ITS routes, and is this question's.
no_route "#3098 an abandoned rebase is still no commit making route" "git rebase --abort && git push"
# With nothing to read the command, the crude cut still finds the route, so a missing reader refuses
# rather than letting the command past unread (L42).
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_move_or_stage "git checkout main && git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "move git checkout" ] && check "#3098 with no reader a checkout is still found" ok \
  || check "#3098 with no reader a checkout is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_move_or_stage "git stash pop && git commit -m x; git push -f")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "stage git stash pop" ] && check "#3098 with no reader a staging route is still found" ok \
  || check "#3098 with no reader a staging route is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_move_or_stage "(git reset --hard origin/main) && git push -f")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "move git reset" ] && check "#3098 with no reader a reset inside brackets is still found" ok \
  || check "#3098 with no reader a reset inside brackets is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_move_or_stage "git checkout -b new && git push -u origin new")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3098 with no reader a branch made at HEAD is still neither" ok \
  || check "#3098 with no reader a branch made at HEAD is still neither" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_move_or_stage "git stash pop && git push")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3098 with no reader a staging route nothing commits is still neither" ok \
  || check "#3098 with no reader a staging route nothing commits is still neither" "exit $rc, printed [$r]"

echo "push-scope: a commit that names the paths it takes (claude-config#3111)"

# `git commit <paths>` takes those files' edits straight from the working tree, with no git add
# (measured on git 2.51.1: the commit holds the path's edit, a directory's tracked edits, and with -i
# what was staged as well; an untracked path is refused by git). ps_add_scope read only a git add
# and a commit -a, so the gates folded in the index alone and the edit went out unread. The paths
# are in the command, so they are read as an add's paths are.
want_scope "git commit notes/a.txt -m x && git push" "PATHS|notes/a.txt" \
  "#3111 a commit naming a path takes that path"
want_scope "git commit -m x -- a.txt 'b c.txt' && git push" "PATHS|a.txt|b c.txt" \
  "#3111 paths after a double dash, one of them quoted with a space"
want_scope "git commit -m x a.txt && git push" "PATHS|a.txt" \
  "#3111 a path after the message"
want_scope "git commit -qm x notes && git push" "PATHS|notes" \
  "#3111 a directory, after a cluster of short options ending in m"
want_scope "git commit -o a.txt -m x && git push" "PATHS|a.txt" "#3111 with -o"
want_scope "git commit --only a.txt -m x && git push" "PATHS|a.txt" "#3111 with --only"
want_scope "git commit -i a.txt -m x && git push" "PATHS|a.txt" "#3111 with -i"
want_scope "git commit --include a.txt -m x && git push" "PATHS|a.txt" "#3111 with --include"
want_scope "git commit . -m x && git push" "PATHS|." "#3111 the dot is a path here, never every untracked file"
want_scope "(git commit a.txt -m x) && git push" "PATHS|a.txt" "#3111 inside brackets"
want_scope "git commit -F msg.txt a.txt && git push" "PATHS|a.txt" "#3111 the message file is no path, the word after it is"
want_scope "git commit -m x a.txt 2>&1 && git push" "PATHS|a.txt" "#3111 a redirection is not a path"
want_scope "git commit a.txt -m x > out.txt && git push" "PATHS|a.txt" "#3111 nor is the file a redirection writes"
# claude-config#3322: the reader hands over no redirection, so this reader steps over none itself;
# a quoted path that only looks like one, which that step passed over, is read as the path it is.
want_scope "git commit a.txt > out.txt b.txt -m x && git push" "PATHS|a.txt|b.txt" "#3322 a redirection between two paths is neither"
want_scope "git commit -m x '>odd' a.txt && git push" "PATHS|>odd|a.txt" "#3322 a quoted path that looks like a redirection is a path"
want_scope "git -C sub commit a.txt -m x && git -C sub push" "PATHS|a.txt" "#3111 behind git -C"
want_scope "rtk git commit a.txt -m x && rtk git push" "PATHS|a.txt" "#3111 behind rtk"
want_scope "git commit a.txt -m x && git commit b.txt -m y && git push" "PATHS|a.txt|b.txt" "#3111 two commits, each naming one"
want_scope "git add b.txt && git commit a.txt -m x && git push" "PATHS|b.txt|a.txt" "#3111 beside an add naming another path"
want_scope "git add a.txt && git commit a.txt -m x && git push" "PATHS|a.txt" "#3111 a path both name is listed once"
want_scope "git add -u && git commit a.txt -m x && git push" "TRACKED|a.txt" "#3111 beside git add -u"
want_scope "git commit -am x a.txt && git push" "TRACKED|a.txt" "#3111 beside commit -a"
want_scope "git add -A && git commit a.txt -m x && git push" "ALL" "#3111 beside an add that takes everything"
want_scope "git commit -Skey a.txt -m x && git push" "PATHS|a.txt" "#3111 a signing key glued to -S takes no word after it"
want_scope "git commit -uno a.txt -m x && git push" "PATHS|a.txt" "#3111 nor does a mode glued to -u"
# A list of paths in a file cannot be read from the command, so it is an add nobody can account
# for. It used to be read as commit -a, by a pattern that takes any option holding an a for one.
want_scope "git commit --pathspec-from-file=list.txt -m x && git push" "UNKNOWN" \
  "#3111 paths named in a file are UNKNOWN, never narrowed to the index"
want_scope "git commit --pathspec-from-file list.txt -m x && git push" "UNKNOWN" \
  "#3111 and so with the file as a word of its own"
# Controls: the value of an option is no path, and a commit only named is no commit.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  want_scope "$c" "INDEX" "#3111 control, no path is named: $c"
done <<'NOPATHS'
git commit -m a.txt && git push
git commit -F a.txt && git push
git commit -qm 'see a.txt' && git push
git commit -mfix.txt && git push
git commit -C HEAD~1 && git push
git commit --fixup HEAD~1 && git push
git commit --file b.txt && git push
git commit --file=b.txt && git push
git commit -m x -m y && git push
git commit -t b.txt && git push
git commit -m 'git commit b.txt' && git push
echo git commit b.txt && git commit -m x && git push
git commit -m x 2>&1 && git push origin feat
NOPATHS
# The pattern that reads commit -a takes any option holding an a for one (--message, --author,
# --squash, --cleanup, --trailer, --amend), so these are read as every tracked change, as they were
# before. What matters here is that the word after each is still no path.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  want_scope "$c" "TRACKED" "#3111 control, the value of an option is no path: $c"
done <<'VALUES'
git commit --message b.txt && git push
git commit --message=b.txt && git push
git commit --squash HEAD~1 && git push
git commit --author 'A B <a@b.c>' --date now -m x && git push
git commit -m x --cleanup strip --trailer 'Refs: 1' && git push
git commit --reuse-message HEAD~1 && git push
git commit --amend --no-edit && git push
VALUES
want_scope $'git commit -q -F - <<\'EOF\' && git push\nfix b.txt\nEOF' "INDEX" \
  "#3111 control, a message read from the commit's own input names no path"
want_scope 'git commit -m "$(cat <<'"'"'EOF'"'"'
fix b.txt and c.txt
EOF
)" && git push' "INDEX" "#3111 control, a heredoc message that names files names no path"
# With nothing to read the command the crude cut answers, which can only see more (L42).
got="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_add_scope "git commit a.txt -m x && git push" | tr '\n' '|' | sed 's/|$//')"
[ "$got" = "PATHS|a.txt" ] && check "#3111 with no reader a path a commit names is still read" ok \
  || check "#3111 with no reader a path a commit names is still read" "got [$got]"
got="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_add_scope "git commit -m x && git push" | tr '\n' '|' | sed 's/|$//')"
[ "$got" = "INDEX" ] && check "#3111 with no reader a bare commit still takes only the index" ok \
  || check "#3111 with no reader a bare commit still takes only the index" "got [$got]"
# And as files, in the repository ps_pending_files is asked in (tracked.txt edited, the rest untracked).
PF="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.commitpaths.XXXXXXXX")"
git init -q -b main "$PF" 2>/dev/null
( cd "$PF" && printf 'a\n' > tracked.txt && mkdir -p sub && printf 's\n' > sub/t.txt \
    && git add tracked.txt sub/t.txt && gc commit -qm seed \
    && printf 'changed\n' >> tracked.txt && printf 'changed\n' >> sub/t.txt \
    && printf 'new\n' > named.txt ) >/dev/null 2>&1
want_pending "git commit -qm x && git push" "EXACT" "#3111 control: a bare commit takes nothing beyond the index"
want_pending "git commit tracked.txt -qm x && git push" "EXACT|tracked.txt" \
  "#3111 a commit naming an edited file takes that file"
want_pending "git commit -qm x -- sub && git push" "EXACT|sub/t.txt" \
  "#3111 a commit naming a directory takes what changed under it"
want_pending "git commit -qm tracked.txt && git push" "EXACT" \
  "#3111 control: a message that is a file's name takes nothing"
want_pending "git commit gone.txt -qm x && git push" "WIDENED|named.txt|sub/t.txt|tracked.txt" \
  "#3111 a commit naming a path that is not there widens and says so"
want_pending "git commit --pathspec-from-file=list.txt -qm x && git push" "WIDENED|named.txt|sub/t.txt|tracked.txt" \
  "#3111 paths named in a file widen to the whole tree and say so"
rm -rf "$PF"

echo "push-scope: files a command writes before it stages, commits and pushes (claude-config#3113)"

# ps_unread_write answers whether a command runs something that may write a file, then stages (a
# git add, or a commit that takes files itself with -a or by naming paths), commits and pushes. The
# gates read the files as they stand before the command runs, so what such a command writes goes
# out unread. It prints what may write, as the refusal names it. Anything is taken to write unless
# it is one of the commands measured to change no file (the probe in the pull request).
writes() { # writes <description> <command> <what it must print>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_write "$2")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$r" = "$3" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r], wanted [$3]"; fi
}
no_write() { # no_write <description> <command>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_write "$2")"; rc=$?
  if [ "$rc" = "$NO" ] && [ -z "$r" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r]"; fi
}
# The answer is after the LAST bar of a line, since a command can hold a pipe of its own.
while IFS= read -r line; do
  [ -n "$line" ] || continue
  c="${line%|*}"; want="${line##*|}"
  writes "#3113 a file may be written, then staged, committed and pushed" "$c" "$want"
done <<'WRITES'
cp ../held.txt notes/copied.md && git add -A && git commit -m x && git push|cp
sed -i '' s/a/b/ a.txt && git add -u && git commit -m x && git push|sed
npx prettier --write . && git add . && git commit -m x && git push|npx
git apply fix.patch && git add -A && git commit -m x && git push|git apply
git checkout -- a.txt && git add a.txt && git commit -m x && git push|git checkout
git restore a.txt && git add a.txt && git commit -m x && git push|git restore
git stash pop && git add -A && git commit -m x && git push|git stash
cp a b && git commit -am x && git push|cp
./cat notes.txt && git add a && git commit -m x && git push|./cat
bin/test -f a && git add a && git commit -m x && git push|bin/test
scripts/set up && git add a && git commit -m x && git push|scripts/set
cp a b && git commit -qam x && git push|cp
cp a b && git commit --all -m x && git push|cp
cp a b && git commit -p -m x && git push|cp
cp a b && git commit --patch -m x && git push|cp
cp a b && git commit --interactive -m x && git push|cp
cp a b && git commit b -m x && git push|cp
cp a b && git commit -m x -- b && git push|cp
bash build.sh && git add . && git commit -m x && git push|bash
bash -c 'cp a b' && git add b && git commit -m x && git push|cp
python3 gen.py; git add out.txt; git commit -m x; git push|python3
make fmt && git add -u && git commit -m x && git push|make
(cd sub && npm run build) && git add -A && git commit -m x && git push|npm
X=1 ./gen.sh && git add . && git commit -m x && git push|./gen.sh
mv a b && git add -A && git commit -m x && git push|mv
rm a && git add -A && git commit -m x && git push|rm
touch a && git add a && git commit -m x && git push|touch
gh pr checkout 5 && git add -A && git commit -m x && git push|gh
git add a && cp x b && git add b && git commit -m x && git push|cp
cp a b && git status && git add b && git commit -m x && git push origin HEAD|cp
cp a b && git add b && git commit -m x && rtk git push|cp
cp a b && git add b && git merge --continue && git push|cp
echo hi > notes/new.txt && git add notes && git commit -m x && git push|echo into a file
printf '%s\n' hi >> notes/new.txt; git add notes; git commit -m x; git push|printf into a file
git diff > fix.patch && git add fix.patch && git commit -m x && git push|git diff into a file
git show HEAD~1:a.txt >a.txt && git add a.txt && git commit -m x && git push|git show into a file
git log --output=log.txt -1 && git add log.txt && git commit -m x && git push|git log
echo x | tee f.txt && git add f.txt && git commit -m x && git push|tee
if cp a b; then git add b && git commit -m x && git push; fi|cp
WRITES
writes "#3113 a heredoc written into a file, then staged, committed and pushed" \
  $'cat > notes/h.txt <<\'EOF\'\nbody\nEOF\ngit add notes/h.txt && git commit -m x && git push' "cat into a file"
# Controls: nothing before the staging step may write, or nothing stages, commits or pushes what
# was written.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  no_write "#3113 control" "$c"
done <<'NOWRITES'
git add -A && git commit -m x && git push
cd repo && git add a.txt && git commit -m x && git push
git status && git add -u && git commit -qm x && git push 2>&1 | tail -3
git fetch origin && git add a && git commit -m x && git push
git checkout -b new && git add a && git commit -m x && git push -u origin new
git switch -c new 2>&1 && git add a && git commit -m x && git push -u origin new
test -f a && git add a && git commit -m x && git push
[ -f a ] && git add a && git commit -m x && git push
echo staging && git add a && git commit -m x && git push
echo staging >/dev/null 2>&1 && git add a && git commit -m x && git push
git diff --stat 2>/dev/null && git add a && git commit -m x && git push
git log -1 >&2; git add a; git commit -m x; git push
X=1 Y=2 git add a && git commit -m x && git push
git add a && cp x b && git commit -m x && git push
cp a b && git commit -m x && git push
cp a b && git commit --allow-empty -m x && git push
cp a b && git commit --amend --no-edit && git push
cp a b && git commit -m a && git push
cp a b && git commit -ma && git push
git stash list && git commit --allow-empty -m none && git push
cp a b && git add b && git push
cp a b && git add b && git commit -m x
git add a && git commit -m x && git push && cp a b
git add a && git commit -m x && git push > out.txt
git add a && git commit -m 'cp a b' && git push
echo cp a b && git add a && git commit -m x && git push
cat notes.txt && git add a && git commit -m x && git push
git branch keep && git tag v1 && git add a && git commit -m x && git push
NOWRITES
no_write "#3113 control: a heredoc commit message writes no file" \
  $'git add a.txt && git commit -m "$(cat <<\'EOF\'\ncp a b, then > c\nEOF\n)" && git push'
no_write "#3113 control: nor does one read from the commit's own input" \
  $'git add a.txt && git commit -q -F - <<\'EOF\' && git push\ncp a b > c\nEOF'
# With nothing to read the command the crude cut answers, which can only see more (L42).
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "cp a b && git add -A && git commit -m x && git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "cp" ] && check "#3113 with no reader a write before the add is still found" ok \
  || check "#3113 with no reader a write before the add is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "(git apply fix.patch) && git commit -am x; git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "git apply" ] && check "#3113 with no reader a patch applied before a commit -a is still found" ok \
  || check "#3113 with no reader a patch applied before a commit -a is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "cd repo && git add -A && git commit -m x && git push")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3113 with no reader an add, commit and push alone is still let through" ok \
  || check "#3113 with no reader an add, commit and push alone is still let through" "exit $rc, printed [$r]"
# Which subcommand a git runs is the reader's to say (lib/word-position-scan.py). With no reader
# this keeps no second reading of it, so any git but an add, a commit or a push may write: more
# refused on a machine that has lost its reader, never less (L42).
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "cd repo && git status && git add -A && git commit -m x && git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "git status" ] && check "#3113 with no reader a git that only looks is not told from one that writes" ok \
  || check "#3113 with no reader a git that only looks is not told from one that writes" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "rtk git stash pop; git add -A; git commit -m x; git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "git stash" ] && check "#3113 with no reader a git behind rtk is named with its next word" ok \
  || check "#3113 with no reader a git behind rtk is named with its next word" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "./cat notes.txt && git add -A && git commit -m x && git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "./cat" ] && check "#3113 with no reader a project script named like a command that only reads may write" ok \
  || check "#3113 with no reader a project script named like a command that only reads may write" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "cat notes.txt && git add -A && git commit -m x && git push")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3113 control: with no reader the command of that name is still let stand" ok \
  || check "#3113 control: with no reader the command of that name is still let stand" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_write "cp status git && git add -A && git commit -m x && git push")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "cp" ] && check "#3113 with no reader a copy whose words name git and status is still a copy" ok \
  || check "#3113 with no reader a copy whose words name git and status is still a copy" "exit $rc, printed [$r]"

echo "push-scope: a push that names what it sends (claude-config#3112)"

# ps_unread_push_source answers whether a push names, as the source of a refspec, something other
# than the branch checked out that the gates did not read: `other`, when it holds commits that are
# neither in the history of the branch checked out nor on the remote already; `unresolved`, when it
# cannot be resolved to a commit before the command runs; `moved`, when the command makes or moves
# it, or commits, before pushing it. The fixture is on feat, one merge commit ahead of origin/feat;
# the branch other holds one commit nothing else does; the branch pushed holds one that origin has;
# the tag onother is on other and the tag onhead on HEAD.
RS="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.pushsource.XXXXXXXX")"
PSRC="$(mmf_repo "$RS" clean guide/new.md $'from main\n')"
( cd "$PSRC" && git checkout -qb other && printf 'only here\n' > notes/other.md && git add notes/other.md && gc commit -qm other \
    && git checkout -q feat && git checkout -qb pushed && printf 'on origin\n' > notes/pushed.md && git add notes/pushed.md \
    && gc commit -qm pushed && git push -qu origin pushed && git checkout -q feat \
    && git tag onother other && git tag onhead ) >/dev/null 2>&1
[ "$(git -C "$PSRC" branch --show-current 2>/dev/null)" = feat ] \
  && [ "$(git -C "$PSRC" rev-list --count other --not HEAD --remotes=origin 2>/dev/null)" = 1 ] \
  && [ "$(git -C "$PSRC" rev-list --count pushed --not HEAD --remotes=origin 2>/dev/null)" = 0 ] \
  && [ "$(git -C "$PSRC" rev-list --count onhead --not HEAD 2>/dev/null)" = 0 ] \
  && check "#3112 the fixture is on feat, and only other and its tag hold a commit neither feat nor origin has" ok \
  || check "#3112 the fixture is on feat, and only other and its tag hold a commit neither feat nor origin has" "it is not, so the cases below prove nothing"
OTHER_SHA="$(git -C "$PSRC" rev-parse other 2>/dev/null)"
source_is() { # source_is <description> <command> <what it must print>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_push_source "$2" "$PSRC")"; rc=$?
  if [ "$rc" -eq 0 ] && [ "$r" = "$3" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r], wanted [$3]"; fi
}
source_read() { # source_read <description> <command>
  local r rc name="$1: ${2//$'\n'/\\n}"
  r="$(ps_unread_push_source "$2" "$PSRC")"; rc=$?
  if [ "$rc" = "$NO" ] && [ -z "$r" ]; then check "$name" ok
  else check "$name" "exit $rc, printed [$r]"; fi
}
# The answer is after the LAST bar of a line, since a command can hold a pipe of its own.
while IFS= read -r line; do
  [ -n "$line" ] || continue
  c="${line%|*}"; want="${line##*|}"
  source_is "#3112 the push sends commits no gate read" "$c" "$want"
done <<'SOURCES'
git push origin other|other other
git push origin other:other|other other
git push origin +other:refs/heads/x|other other
git push origin refs/heads/other|other refs/heads/other
git push -u origin other|other other
git push -f origin other|other other
git push --force-with-lease origin other|other other
git push -q origin other 2>&1 | tail -1|other other
git push -o ci.skip origin other|other other
git push -odeploy origin other|other other
git push -onotify origin other|other other
git push -fo ci.skip origin other|other other
git push -fonotify origin other|other other
git push -oecho origin other|other other
git push -foecho origin other|other other
git push -oo origin other|other other
git push -fo -oecho origin other|other other
git push origin feat other|other other
git push origin HEAD other:x|other other
git push origin onother|other onother
git push origin tag onother|other onother
git push --all origin|other --all
git push --all|other --all
git push origin --branches|other --branches
git push --mirror origin|other --mirror
git push --tags origin|other --tags
git push origin feat --tags|other --tags
rtk git push origin other|other other
(git push origin other)|other other
git status && git push origin other|other other
git push && git push origin other|other other
bash -c 'git push origin other'|other other
git push origin "$BRANCH"|unresolved $BRANCH
git push origin $BRANCH:feat|unresolved $BRANCH
git push origin "$(cat branch.txt)"|unresolved $(cat branch.txt)
git push origin $(cat branch.txt)|unresolved $(cat branch.txt)
git push origin $(cat branch.txt):feat|unresolved $(cat branch.txt)
git push -n origin $(cat branch.txt)|unresolved $(cat branch.txt)
git push origin $(echo other|unresolved $(echo other
git push origin nosuch|unresolved nosuch
git push origin tag nosuch|unresolved nosuch
git push origin 'refs/heads/*:refs/heads/*'|unresolved refs/heads/*
git branch -f pushed other && git push origin pushed|moved pushed
git branch -M pushed && git push origin pushed|moved pushed
git branch new other && git push origin new|moved new
git tag v9 other && git push origin v9|moved v9
git tag -f onhead other && git push origin onhead|moved onhead
git tag -a v9 -m 'rel nine' other && git push origin v9|moved v9
git fetch origin main:pushed && git push origin pushed|moved pushed
git worktree add -b new ../wt other && git push origin new|moved new
git commit -m x && git push origin pushed|moved pushed
git commit -m x && git push origin HEAD~1:feat|moved HEAD~1
git merge --continue && git push origin pushed|moved pushed
SOURCES
source_is "#3112 a commit named by its hash is still another branch's" "git push origin $OTHER_SHA:refs/heads/x" "other $OTHER_SHA"
source_is "#3112 asked through git -C" "git -C $PSRC push origin other" "other other"
# Read, and let through: what the push sends is in the range the gates read, is on the remote
# already, or is nothing at all.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  source_read "#3112 control, the gates read what this sends" "$c"
done <<'READ'
git push
git push origin
git push -u origin feat
git push origin feat:feat
git push origin +feat
git push origin refs/heads/feat
git push origin feat:refs/heads/elsewhere
git push origin HEAD
git push origin HEAD:other
git push origin HEAD:refs/heads/x
git push origin @
git push origin HEAD~1:feat
git push origin pushed
git push origin main
git push origin onhead
git push origin tag onhead
git push --follow-tags origin feat
git push origin "$(git branch --show-current)"
git push -u origin $(git rev-parse --abbrev-ref HEAD)
git push origin $(git branch --show-current)
git push origin "$(git symbolic-ref --short HEAD)"
git push origin --delete other
git push -d origin other
git push origin :other
git push -n origin other
git push --dry-run origin other
git checkout -b new && git push -u origin new
git switch -c new && git push -u origin new
git switch -c new && git add a && git commit -m x && git push -u origin new
git branch new && git push origin new
git tag v9 && git push origin v9
git tag -a v9 -m 'rel nine' && git push origin v9
git commit -m x && git push -u origin feat
git commit -m x && git push origin HEAD
git commit -m 'git push origin other' && git push
echo git push origin other && git push
git push origin feat && git branch -f pushed other
git fetch origin main && git push origin main
READ
# A name this command makes where HEAD is, when it is there already, is whatever it already was.
source_is "#3112 a branch the command would make at HEAD, already there with commits of its own" \
  "git branch other; git push origin other" "other other"
# A repository with no commit has nothing to compare against, and git itself refuses its push.
git init -q "$RS/empty" 2>/dev/null
r="$(ps_unread_push_source "git push origin other" "$RS/empty")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3112 a repository with no commit is not asked" ok \
  || check "#3112 a repository with no commit is not asked" "exit $rc, printed [$r]"
r="$(cd "$PSRC" && ps_unread_push_source "git push origin other")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "other other" ] && check "#3112 the directory defaults to where it is asked" ok \
  || check "#3112 the directory defaults to where it is asked" "exit $rc, printed [$r]"
# Once every tag is in the range the gates read, a push of the tags sends nothing unread.
git -C "$PSRC" tag -d onother >/dev/null 2>&1
source_read "#3112 control, every tag is on the branch checked out" "git push --tags origin"
# With nothing to read the command the crude cut answers, which can only see more (L42).
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_push_source "git status; git push origin other" "$PSRC")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "other other" ] && check "#3112 with no reader a push of another branch is still found" ok \
  || check "#3112 with no reader a push of another branch is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_push_source "git branch -f pushed other && git push origin pushed" "$PSRC")"; rc=$?
[ "$rc" -eq 0 ] && [ "$r" = "moved pushed" ] && check "#3112 with no reader a branch moved before its push is still found" ok \
  || check "#3112 with no reader a branch moved before its push is still found" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_push_source "git checkout -b new && git push -u origin new" "$PSRC")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3112 with no reader a branch made at HEAD and pushed is still let through" ok \
  || check "#3112 with no reader a branch made at HEAD and pushed is still let through" "exit $rc, printed [$r]"
r="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_unread_push_source "git push -u origin feat" "$PSRC")"; rc=$?
[ "$rc" = "$NO" ] && [ -z "$r" ] && check "#3112 with no reader a push of the branch checked out is still let through" ok \
  || check "#3112 with no reader a push of the branch checked out is still let through" "exit $rc, printed [$r]"
rm -rf "$RS"

# A redirection glued to a word, or written among the words, and a function's body (claude-config
# #3252). The shell runs each of these as a push; the shared reader named the program git>/dev/null,
# or the subcommand 2>/dev/null or push>/dev/null, so ps_is_git_push saw none. The reader is fixed
# in lib/shell-words.py; these hold that the fix reaches the push question every push gate asks.
want_push "git>/dev/null push origin main" "#3252 a redirection glued to git's name is still a push"
want_push "git>>log push" "#3252 an append glued to git's name is still a push"
want_push "git 2>/dev/null push origin main" "#3252 a redirection between git and push is still a push"
want_push "git > /dev/null push" "#3252 an operator and its target between git and push is still a push"
want_push "git push>/dev/null origin main" "#3252 a redirection glued to push is still a push"
want_push "env>/dev/null git push" "#3252 a redirection glued to a runner in front is still a push"
want_push "timeout 2>/dev/null 30 git push" "#3252 a redirection before a runner's duration is still a push"
want_push "f() { git push; }; f" "#3252 the first command of a function's body is read"
want_push "f() ( git push ); f" "#3252 a function body written as a subshell is read"
want_notpush "echo 'git>/dev/null push'" "#3252 control: the same text quoted as an argument is no push"
want_notpush "git status>/dev/null" "#3252 control: another subcommand with a redirection glued on is no push"

# ---------------------------------------------------------------------------
# A line a backslash joins to the next (claude-config#3470)
# ---------------------------------------------------------------------------
# The shell removes a backslash and the line break after it before it reads words, so the two lines
# are one. The segmented form wrote that line break as "; " like any other, the backslash escaped
# the ;, and the reader saw one command with a ; among its words: a push, an add, a commit or a pull
# request creation written across such a pair was none of them to any hook reading that form.
# Measured 2026-11-25 on bash 3.2.57 and zsh 5.9, with check-style-guide.sh and check-add-scope.sh
# each exiting 0 on a command their shell ran.
#
# THE TABLE is held against this machine's own shells, never against what this file expects of
# them: each text is run by bash, and by zsh where there is one, in an empty throwaway directory
# with a PATH whose git and gh are stand ins that only write their arguments to a log (nothing but
# those, echo, true and cat is ever run), and a row's expectation must be what every shell did
# before the library is asked. Then the whole chain a hook runs answers the row's question.
# In the texts below J is the pair: a backslash and then a line break.
J=$'\\\n'
asked() { # asked <predicate> <command text>: the predicate's answer through ps_parse_payload, as a hook asks
  local parsed
  parsed="$(ps_parse_payload "$(payload_for "$2")" segmented)" || return 2
  "$1" "${parsed%%$'\x1f'*}"
}
flat_of() { # flat_of <command text> [cwd]: the segmented form, the command and the folder after it
  ps_parse_payload "$(payload_for "$1" "${2:-}")" segmented
}
J3470="$(mktemp -d "${TMPDIR:-/tmp}/psjoined.XXXXXXXX")" || J3470=""
case "${J3470%/}" in ''|/|"${HOME%/}") echo "$(basename "${BASH_SOURCE[0]}"): refusing to run: throwaway directory came back as '$J3470'." >&2; exit 2 ;; esac
mkdir -p "$J3470/stub" "$J3470/empty" "$J3470/jq-only" "$J3470/py-only"
ln -s "$(command -v jq)" "$J3470/jq-only/jq"
ln -s "$(command -v python3)" "$J3470/py-only/python3"
for t in git gh; do
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "${0##*/} $*" >> "$J3470_LOG"' > "$J3470/stub/$t"
  chmod +x "$J3470/stub/$t"
done
J3470_SHELLS="bash"
command -v zsh >/dev/null 2>&1 && J3470_SHELLS="bash zsh"
shell_ran() { # shell_ran <shell> <command text> <words the stand in's log line starts with>
  : > "$J3470/log"
  case "$1" in
    bash) ( cd "$J3470/empty" && PATH="$J3470/stub:/usr/bin:/bin" J3470_LOG="$J3470/log" bash --noprofile --norc -c "$2" ) >/dev/null 2>&1 ;;
    zsh)  ( cd "$J3470/empty" && PATH="$J3470/stub:/usr/bin:/bin" J3470_LOG="$J3470/log" zsh -f -c "$2" ) >/dev/null 2>&1 ;;
  esac
  grep -q "^$3" "$J3470/log"
}
ROW_ISSUE=3470 # the issue a row's check is named for: this table is #3470's, and #3739's follows it
joined_row() { # joined_row <yes|no> <predicate> <log words> <command text> <description>
  local want="$1" pred="$2" words="$3" text="$4" desc="$5" sh ran rc=0
  for sh in $J3470_SHELLS; do
    ran=no; shell_ran "$sh" "$text" "$words" && ran=yes
    [ "$ran" = "$want" ] && check "#$ROW_ISSUE ($sh) the row is the shell's own reading: $desc" ok \
      || check "#$ROW_ISSUE ($sh) the row is the shell's own reading: $desc" "$sh ran it: $ran, the row says $want"
  done
  # 0 is yes and 1 is no; anything else is the parse or the predicate failing, and fails the row.
  asked "$pred" "$text" || rc=$?
  case "$rc" in
    0) ran=yes ;;
    1) ran=no ;;
    *) check "#$ROW_ISSUE $desc" "the check failed with exit $rc, which is neither yes (0) nor no (1)"; return ;;
  esac
  [ "$ran" = "$want" ] && check "#$ROW_ISSUE $desc" ok || check "#$ROW_ISSUE $desc" "read as $ran, the shell says $want"
}
# What every shell runs and no hook saw.
joined_row yes ps_is_git_push "git push" "echo ok && ${J}git push origin main" "a push on the line after && and the pair is a push"
joined_row yes ps_is_git_push "git push" "git ${J}push origin main" "git, the pair, push is a push"
joined_row yes ps_is_git_push "git push" "git ${J}    push --force" "git, the pair, an indented push is a push"
joined_row yes ps_is_git_push "git push" "git pu${J}sh origin main" "push written across the pair is a push"
joined_row yes ps_is_git_push "git push" "gi${J}t push" "git written across the pair is still git"
joined_row yes ps_is_git_push "git push" "echo a${J}#b && git push" "a hash inside a word the pair joined starts no comment, and the push after it is read"
joined_row yes ps_is_git_push "git push" "echo a${J}#b;git push" "the same with the push after a ; and no space"
joined_row yes ps_is_git_push "git push" "git add x && ${J}git commit -m y && ${J}git push" "three commands chained over two pairs end in a push"
joined_row yes ps_is_git_commit "git commit" "git add x && ${J}git commit -m y && ${J}git push" "and hold a commit"
joined_row yes ps_is_git_push "git push" "x=\$(git ${J}push)" "a push across the pair inside a substitution is a push"
joined_row yes ps_is_git_push "git push" "bash -c \"git ${J}push\"" "a push across the pair in a wrapper's double quoted string is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF"$'\n'"\$(git ${J}push)"$'\n'"EOF" "a push across the pair in a substitution of an unquoted heredoc body is a push"
joined_row yes ps_is_git_commit "git commit" "git ${J}commit -m x" "git, the pair, commit is a commit"
joined_row yes ps_is_git_add "git add" "git ${J}add -A" "git, the pair, add is an add"
joined_row yes ps_is_gh_pr_create "gh pr create" "gh pr ${J}create --fill" "gh pr, the pair, create is a pull request creation"
joined_row yes ps_is_gh_pr_create "gh pr create" "gh ${J}pr create --fill" "gh, the pair, pr create is a pull request creation"
# What was read before and still is.
joined_row yes ps_is_git_push "git push" "git push ${J}origin main" "control: a push whose arguments follow the pair is a push"
joined_row yes ps_is_git_push "git push" "echo 'a${J}#b' && git push" "control: the pair inside single quotes joins nothing, and the push after the string is read"
joined_row yes ps_is_git_push "git push" "echo a\\\\"$'\n'"git push" "control: two backslashes and a line break join nothing, and the push on the next line is read"
joined_row yes ps_is_git_push "git push" "# note ${J}git push" "control: a backslash that ends a comment joins nothing, and the push on the next line is read"
# The quiet twins: no shell runs the action, and nothing was fixed by reading one everywhere.
joined_row no ps_is_git_push "git push" "echo a ${J}#b && git push" "quiet twin: a hash that starts a word after the pair starts a comment, and its push is not one"
joined_row no ps_is_git_push "git push" "git ${J}status" "quiet twin: git, the pair, status is no push"
joined_row no ps_is_git_push "git push" "echo a${J}#b && echo done" "quiet twin: the joined hash word with no push after it is no push"
joined_row no ps_is_git_push "git push" "echo git ${J}push" "quiet twin: git and push joined as the arguments of another command are no push"
joined_row no ps_is_git_push "git push" "cat <<'EOF'"$'\n'"git ${J}push"$'\n'"EOF" "quiet twin: the pair in a quoted heredoc's body is text, and so is its push"
joined_row no ps_is_git_add "git add" "git ${J}commit -m x" "quiet twin: git, the pair, commit is no add"

# A CHECK THAT ERRORS IS NEITHER ANSWER. asked returns 2 when ps_parse_payload fails, and a predicate
# can exit with anything; a row reading every exit but 0 as no passed each row that expects no on a
# crash. These run joined_row itself, with check replaced inside a subshell so its verdict comes back
# as text instead of being counted, and hold that verdict.
exits_two() { return 2; }
exits_three() { return 3; }
row_verdict() { # row_verdict <joined_row arguments>: the verdict joined_row gave its own question
  ( check() { printf '%s\n' "$2"; }; joined_row "$@" ) | tail -n 1
}
v3470="$(row_verdict no exits_two "git push" "git ${J}status" "a check that exits 2")"
case "$v3470" in
  *"exit 2,"*) check "#3470 a check that exits 2 fails a row that expects no, and the failure names the exit" ok ;;
  *) check "#3470 a check that exits 2 fails a row that expects no, and the failure names the exit" "joined_row gave [$v3470]" ;;
esac
v3470="$(row_verdict yes exits_three "git push" "git ${J}push" "a check that exits 3")"
case "$v3470" in
  *"exit 3,"*) check "#3470 a check that exits 3 fails a row that expects yes, and the failure names the exit" ok ;;
  *) check "#3470 a check that exits 3 fails a row that expects yes, and the failure names the exit" "joined_row gave [$v3470]" ;;
esac
v3470="$(row_verdict no false "git push" "git ${J}status" "a check that exits 1")"
[ "$v3470" = ok ] && check "#3470 control: a check that exits 1 still passes a row that expects no" ok \
  || check "#3470 control: a check that exits 1 still passes a row that expects no" "joined_row gave [$v3470]"

# NO HOOK IS HANDED FEWER COMMANDS THAN BEFORE. The plain flattening names commands no shell runs,
# and a hook refused on them: the joined text may not lose one. Neither text is run here (the
# first would run sudo); what the shells do with each was measured once, 2026-11-25: sudo is run
# with -u, git and push as its arguments, and the wrapper's shell runs echo alone.
if asked ps_is_git_push "sudo -u ${J}git push"; then check "#3470 a push the plain flattening named and no shell runs is still named: sudo -u, the pair, git push" ok
else check "#3470 a push the plain flattening named and no shell runs is still named: sudo -u, the pair, git push" "no longer seen as a push"; fi
if asked ps_is_git_push "bash -c \"echo a #x ${J}git push\""; then check "#3470 and so is one after a comment the pair joins it to, in a wrapper's string" ok
else check "#3470 and so is one after a comment the pair joins it to, in a wrapper's string" "no longer seen as a push"; fi

# The text itself: joined where the shell joins, and written as it always was everywhere else.
flat_is() { # flat_is <command text> <expected segmented command> <description>
  local got; got="$(flat_of "$1")"; got="${got%%$'\x1f'*}"
  [ "$got" = "$2" ] && check "#$ROW_ISSUE $3" ok || check "#$ROW_ISSUE $3" "got [$got], expected [$2]"
}
flat_is "git ${J}push" "git push" "the pair is gone from the segmented form, as it is gone from what the shell reads"
flat_is "echo one"$'\n'"git ${J}push"$'\n'"echo two" "echo one; git push; echo two" "and every other line break is still written as a separator"
flat_is "echo 'a${J}b' && git ${J}push" "echo 'a\\; b' && git push" "a pair inside single quotes is written as it always was, beside one that is joined"
flat_is "# note ${J}git ${J}push" "# note \\; git push" "a pair that ends a comment is written as it always was"
flat_is "cat <<'EOF'"$'\n'"a${J}b"$'\n'"EOF"$'\n'"git ${J}push" "cat <<'EOF'; a\\; b; EOF; git push" "a pair in a quoted heredoc's body is written as it always was"
flat_is "cat <<EOF"$'\n'"a${J}b"$'\n'"EOF"$'\n'"git ${J}push" "cat <<EOF; a\\; b; EOF; git push" "and so is one in the text of an unquoted heredoc's body"
flat_is "x=\`git ${J}push\`" "x=\`git \\; push\`" "a pair inside backquotes, which read a backslash first themselves, is written as it always was"
flat_is "cat <<EOF"$'\n'"x${J}EOF"$'\n'"EOF"$'\n'"git ${J}push" "cat <<EOF; x\\; EOF; EOF; git \\; push" "where the reader names a line it is unsure of (a heredoc's marker after a joined line), nothing is joined"
flat_is "echo \"a${J}b" "echo \"a\\; b" "where the reader cannot read the text to its end (a quote never closed), nothing is joined"
flat_is "cat <<EOF; echo \"x"$'\n'"EOF"$'\n'"git ${J}push" "cat <<EOF; echo \"x; EOF; git \\; push" "and nothing is joined where only the text as typed cannot be read (a quote opened on a heredoc's opening line), though the flattened text can"
flat_is "sudo -u ${J}git push" "sudo -u git push; sudo -u \\; git push" "where the joined text would lose a command and name another, both are given, the joined one first"
flat_is "bash -c \"echo a #x ${J}git push\"" "bash -c \"echo a #x \\; git push\"" "where it would lose one and name nothing new, the plain flattening is given"
flat_is "echo a${US:-$'\x1f'}b && ${J}git push" "echo a"$'\xef\xbf\xbd'"b && git push" "#2055 a unit separator in a joined command is still written as U+FFFD"
flat_is "printf 'a\\\\nb'"$'\n'"echo two" "printf 'a\\\\nb'; echo two" "two backslashes and the letter n, which the first look at the payload takes for the pair, are read as they always were"
got="$(flat_of "git ${J}push" /tmp/somewhere)"
[ "$got" = "git push"$'\x1f'"/tmp/somewhere" ] && check "#3470 the folder still follows the one separator" ok \
  || check "#3470 the folder still follows the one separator" "got [$got]"
got="$(ps_parse_payload "$(payload_for "git ${J}push")" raw)"
[ "${got%%$'\x1f'*}" = "git ${J}push" ] && check "#3470 raw mode still hands the command over as typed, the pair in it" ok \
  || check "#3470 raw mode still hands the command over as typed, the pair in it" "got [${got%%$'\x1f'*}]"
# JSON can spell the backslash and the line break as escapes of their code points, and a payload
# spelled that way is the same command. Each escape is put together here from two halves, so this
# file holds none.
ESC_BS='\u00''5c'; ESC_BS_UP='\u00''5C'; ESC_NL='\u00''0a'; ESC_NL_UP='\u00''0A'
spelled_case() { # spelled_case <the command as written inside the JSON string> <description>
  local got; got="$(ps_parse_payload '{"tool_input":{"command":"'"$1"'"},"cwd":""}' segmented)"
  [ "${got%%$'\x1f'*}" = "git push" ] && check "#3470 the pair spelled as JSON escapes is joined too: $2" ok \
    || check "#3470 the pair spelled as JSON escapes is joined too: $2" "got [${got%%$'\x1f'*}]"
}
spelled_case "git ${ESC_BS}${ESC_NL}push" "both as escapes of their code points"
spelled_case "git \\\\${ESC_NL_UP}push" "the line break as an escape, in capitals"
spelled_case "git ${ESC_BS_UP}\\npush" "the backslash as an escape, in capitals"
# Under each reader alone. The join is the shared reader's, which is python3: a machine holding only
# jq flattens the text as it always did, and so does one whose copy of the reader is missing, where
# the hooks that read commands say they could not (L490).
joined_payload="$(payload_for "git ${J}push")"
got="$(PATH="$J3470/py-only" ps_parse_payload "$joined_payload" segmented)"
[ "${got%%$'\x1f'*}" = "git push" ] && check "#3470 (python3 alone) the pair is joined" ok \
  || check "#3470 (python3 alone) the pair is joined" "got [${got%%$'\x1f'*}]"
got="$(PATH="$J3470/jq-only" ps_parse_payload "$joined_payload" segmented)"
[ "${got%%$'\x1f'*}" = "git \\; push" ] && check "#3470 (jq alone) with no python3 nothing can make the join, and the text is what it was" ok \
  || check "#3470 (jq alone) with no python3 nothing can make the join, and the text is what it was" "got [${got%%$'\x1f'*}]"
got="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_parse_payload "$joined_payload" segmented)"
[ "${got%%$'\x1f'*}" = "git \\; push" ] && check "#3470 with the reader's file missing the text is what it was" ok \
  || check "#3470 with the reader's file missing the text is what it was" "got [${got%%$'\x1f'*}]"
# The reader's mode on its own: it prints nothing and exits 4 where there is no join to make, so the
# readers ps_parse_payload always had go on to read the payload.
got="$(payload_for "echo one"$'\n'"echo two" | python3 "$PS_SHELL_WORDS" flatten)"; rc=$?
[ "$rc" = 4 ] && [ -z "$got" ] && check "#3470 the flatten mode leaves a command holding no pair to the other readers (exit 4, nothing printed)" ok \
  || check "#3470 the flatten mode leaves a command holding no pair to the other readers (exit 4, nothing printed)" "exit $rc, printed [$got]"
got="$(printf 'not json at all \\\n' | python3 "$PS_SHELL_WORDS" flatten)"; rc=$?
[ "$rc" = 4 ] && [ -z "$got" ] && check "#3470 and a payload that is no JSON (exit 4, nothing printed)" ok \
  || check "#3470 and a payload that is no JSON (exit 4, nothing printed)" "exit $rc, printed [$got]"

# ---------------------------------------------------------------------------
# A command after a heredoc's opener, on the opener's own line (claude-config#3739)
# ---------------------------------------------------------------------------
# `cat <<EOF; git push`, then the body and its closing line: the shell runs every command on the
# opener's line and reads the body from the line after. The segmented form writes that line break as
# "; ", so the reader cannot tell it from the ; after the opener: it took that ; for the line break
# that starts the body, and the push for the body's first line. No backslash is involved, and a
# gate reading that form let through a push its shell ran.
# The shared reader now gives a second reading of such a command, apart from the first: the same
# program with each body moved up to follow the command that opens it, the shape the segmented
# form has always been read right in, and a heredoc the text gives no body at all (its opener on
# the last line) written as the here string it amounts to. A hook judges the first reading as it
# always did and then the second in a run of its own (ps_both_readings), so a row below asks
# what either reading says, as those two runs together do.
# The rows are held against this machine's own shells, as #3470's above are.
ROW_ISSUE=3739
NL=$'\n'; TAB=$'\t'
BODY="${NL}body${NL}EOF"
second_of() { # second_of <command text> [cwd]: the second reading and the folder after it; fails where there is none
  PS__READING=second ps_parse_payload "$(payload_for "$1" "${2:-}")" segmented
}
asked_first() { # asked_first <predicate> <command text>: the predicate's answer for the first reading alone
  local parsed
  parsed="$(ps_parse_payload "$(payload_for "$2")" segmented)" || return 2
  "$1" "${parsed%%$'\x1f'*}"
}
asked() { # asked <predicate> <command text>: yes where the predicate holds for either reading
  local parsed rc=0
  asked_first "$1" "$2" || rc=$?
  [ "$rc" = 1 ] || return "$rc"
  parsed="$(second_of "$2")" || return 1
  "$1" "${parsed%%$'\x1f'*}"
}
# What every shell runs and no hook saw.
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push origin main${BODY}" "a push after the opener by ; is a push (unquoted marker)"
joined_row yes ps_is_git_push "git push" "cat <<'EOF'; git push${BODY}" "the same after a single quoted marker"
joined_row yes ps_is_git_push "git push" "cat <<\"EOF\"; git push${BODY}" "the same after a double quoted marker"
joined_row yes ps_is_git_push "git push" "cat <<\\EOF; git push${BODY}" "the same after a marker quoted by a backslash"
joined_row yes ps_is_git_push "git push" "cat <<\$'EOF'; git push${BODY}" "the same after a dollar quoted marker"
joined_row yes ps_is_git_push "git push" "cat << EOF; git push${BODY}" "the same with a blank before the marker"
joined_row yes ps_is_git_push "git push" "cat <<-EOF; git push${NL}${TAB}body${NL}${TAB}EOF" "the same in the dash form, its body and closing line behind tabs"
joined_row yes ps_is_git_push "git push" "cat <<A <<B; git push${NL}one${NL}A${NL}two${NL}B" "a push after two openers on one line is a push"
joined_row yes ps_is_git_push "git push" "cat <<A; cat <<B; git push${NL}one${NL}A${NL}two${NL}B" "a push after a second opener that itself follows the first by ; is a push"
joined_row yes ps_is_git_push "git push" "x=\$(cat <<EOF; git push${BODY}${NL})" "a push after an opener inside a substitution is a push"
joined_row yes ps_is_git_push "git push" "x=\`cat <<EOF; git push${BODY}${NL}\`" "a push after an opener inside backquotes is a push"
joined_row yes ps_is_git_push "git push" "echo \"\$(cat <<EOF; git push${BODY}${NL})\"" "a push after an opener in a substitution inside double quotes is a push"
joined_row yes ps_is_git_push "git push" "( cat <<EOF; git push${BODY}${NL})" "a push after an opener in a subshell is a push"
joined_row yes ps_is_git_push "git push" "{ cat <<EOF; git push; }${BODY}" "a push after an opener in a brace group is a push"
joined_row yes ps_is_git_push "git push" "if true; then cat <<EOF; git push; fi${BODY}" "a push after an opener in an if is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF && echo a; git push${BODY}" "a push after the opener, && and another command is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF | cat; git push${BODY}" "a push after the opener, a pipe and another command is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF; echo a; git push${BODY}" "a push two commands after the opener is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF;  git push${BODY}" "a push after the opener, a ; and two blanks is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push${BODY}${NL}echo done" "a push after the opener is a push with more lines after the heredoc"
joined_row yes ps_is_git_push "git push" "cat <<EOF; git ${J}push${BODY}" "a push after the opener written across a backslash and a line break is a push"
joined_row yes ps_is_git_push "git push" "git commit -F - <<EOF; git push${BODY}" "a push after a commit that reads its message from the heredoc is a push"
joined_row yes ps_is_git_commit "git commit" "git commit -F - <<EOF; git push${BODY}" "and the commit is still a commit"
joined_row yes ps_is_git_commit "git commit" "cat <<EOF; git commit -m x${BODY}" "a commit after the opener is a commit"
joined_row yes ps_is_git_add "git add" "cat <<EOF; git add -A${BODY}" "an add after the opener is an add"
joined_row yes ps_is_gh_pr_create "gh pr create" "cat <<EOF; gh pr create --fill${BODY}" "a pull request creation after the opener is one"
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push; EOF" "a push after an opener on a command of one line, which gives the heredoc no body, is a push"
joined_row yes ps_is_git_push "git push" "echo a${NL}cat <<EOF; git push; EOF" "and so is one after an opener on the last line of several"
# A heredoc the text never closes on a line of its own is fed the rest of the text, and every
# command on its opener's line runs. The segmented form closed it at a marker word standing on
# that same line, which is every one line command that ends in a line break.
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push; EOF${NL}" "a push after an opener on a command of one line that ends in a line break is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push; EOF${NL}${NL}" "and so is one before two line breaks"
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push; EOF${NL}echo done" "and so is one with lines after it, none of them the closing line"
joined_row yes ps_is_git_push "git push" "( cat <<EOF; git push; EOF )${NL}echo done" "and so is one in a subshell on such a line"
joined_row yes ps_is_git_push "git push" "cat <<A <<EOF; git push; EOF${NL}one${NL}A${NL}two" "and so is one after two openers, the first closed and the second never"
# The same line inside the string a wrapper hands a shell, which reads it as typed.
joined_row yes ps_is_git_push "git push" "bash -c 'cat <<EOF; git push${BODY}'" "a push after the opener in a wrapper's single quoted string is a push"
joined_row yes ps_is_git_push "git push" "bash -c 'cat <<EOF; git push; EOF'" "and so is one where that string is one line"
joined_row yes ps_is_git_push "git push" "bash -c 'cat <<EOF; git push; EOF${NL}'" "and so is one where that string ends in a line break"
joined_row yes ps_is_git_push "git push" "eval 'cat <<EOF; git push${BODY}'" "and so is one in a string eval reads"
# The pair inside a wrapper's single quoted string, and inside backquotes: the outer shell keeps
# it, and the shell that reads the string, or the backquotes, removes it.
joined_row yes ps_is_git_push "git push" "bash -c 'git ${J}push'" "a push written across the pair in a wrapper's single quoted string is a push"
joined_row yes ps_is_git_push "git push" "bash -c 'git${J} push origin main'" "the same with the blank after the pair"
joined_row yes ps_is_git_push "git push" "sh -c 'echo ok && ${J}git push'" "a push on the line after && and the pair in a wrapper's string is a push"
joined_row yes ps_is_git_push "git push" "eval 'git ${J}push'" "a push written across the pair in a string eval reads is a push"
joined_row yes ps_is_git_push "git push" "bash -c 'bash -c \"git ${J}push\"'" "a push written across the pair two wrappers deep is a push"
joined_row yes ps_is_git_push "git push" "x=\`git ${J}push\`" "a push written across the pair inside backquotes is a push"
joined_row yes ps_is_git_push "git push" "echo \`git ${J}push origin main\`" "the same in the argument of another command"
joined_row yes ps_is_git_push "git push" "echo \"\`git ${J}push\`\"" "the same inside double quotes"
joined_row yes ps_is_git_push "git push" "x=\`git \\${J}push\`" "inside backquotes two backslashes and a line break are a pair to the shell that reads them"
joined_row yes ps_is_git_commit "git commit" "bash -c 'git ${J}commit -m x'" "a commit written across the pair in a wrapper's string is a commit"
joined_row no ps_is_git_push "git push" "bash -c 'git \\${J}push'" "quiet twin: two backslashes and a line break in a wrapper's string join nothing"
joined_row yes ps_is_git_push "git push" "x=\`git \\\\${J}push\`" "inside backquotes three backslashes and a line break join the next line too, its first letter escaped (bash 3.2.57 and zsh 5.9, measured 2026-11-28)"
joined_row yes ps_is_git_push "git push" "echo \"\`git \\\\${J}push\`\"" "the same inside double quotes"
joined_row no ps_is_git_push "git push" "x=\`git \\\\\\${J}push\`" "quiet twin: after four backslashes inside backquotes the next line is a command of its own, and it is no git"
joined_row no ps_is_git_push "git push" "x=\`git \\\\\\\\${J}push\`" "quiet twin: after five the next line joins as a word that keeps a backslash, which is no push"
joined_row no ps_is_git_push "git push" "echo 'git ${J}push'" "quiet twin: the pair in a single quoted argument of echo runs nothing"
joined_row no ps_is_git_push "git push" "bash -c 'git ${J}status'" "quiet twin: a status written across the pair in a wrapper's string is no push"
# What was read before and still is.
joined_row yes ps_is_git_push "git push" "cat <<EOF${BODY}${NL}git push" "control: a push on a line after the heredoc is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF && git push${BODY}" "control: a push after the opener by && is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF;git push${BODY}" "control: a push after the opener by a ; with no blank is a push"
joined_row yes ps_is_git_push "git push" "cat <<<EOF; git push" "control: a push after a here string is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF; git push${NL}body" "control: a push after the opener of a heredoc that never closes is a push"
joined_row yes ps_is_git_push "git push" "cat <<EOF; EOF; git push${BODY}" "control: a push after the opener and the marker run as a command is a push"
# The quiet twins: no shell runs the action, and nothing was fixed by reading one everywhere.
joined_row no ps_is_git_push "git push" "cat <<EOF; git status${BODY}" "quiet twin: a status after the opener is no push"
joined_row no ps_is_git_push "git push" "cat <<EOF${NL}x; git push${NL}EOF" "quiet twin: a push written in the body alone is no push"
joined_row no ps_is_git_push "git push" "cat <<'EOF'${NL}cat <<X; git push${NL}X${NL}EOF" "quiet twin: an opener and a push that are both a quoted heredoc's body are no push"
joined_row no ps_is_git_push "git push" "cat <<EOF # note; git push${BODY}" "quiet twin: a push in a real comment on the opener's line is no push"
joined_row no ps_is_git_push "git push" "cat <<EOF \"a; git push\"${BODY}" "quiet twin: a push inside double quotes on the opener's line is no push"
joined_row no ps_is_git_push "git push" "cat <<EOF 'a; git push'${BODY}" "quiet twin: a push inside single quotes on the opener's line is no push"
joined_row no ps_is_git_push "git push" "cat <<EOF; echo git push${BODY}" "quiet twin: git and push as the arguments of another command after the opener are no push"
joined_row no ps_is_git_push "git push" "echo \$((1<<2)); git status" "quiet twin: a shift in arithmetic opens nothing, and the status after it is no push"
joined_row no ps_is_git_add "git add" "cat <<EOF; git commit -m x${BODY}" "quiet twin: a commit after the opener is no add"

# The two texts themselves. THE FIRST READING IS WHAT IT ALWAYS WAS, and the second is a text of
# its own, each body moved up to follow the command that opens it. Neither is ever written into
# the other: joined, a folder, a commit, a second repository or a closing backslash in one
# changed how a hook read the other, and a command refused on the old text passed.
second_is() { # second_is <command text> <expected second reading, empty for none> <description>
  local got; got="$(second_of "$1")" || got=""; got="${got%%$'\x1f'*}"
  [ "$got" = "$2" ] && check "#$ROW_ISSUE $3" ok || check "#$ROW_ISSUE $3" "got [$got], expected [$2]"
}
both_are() { # both_are <command text> <first reading> <second reading, empty for none> <description>
  flat_is "$1" "$2" "the first reading is the text as it always was: $4"
  second_is "$1" "$3" "the second reading: $4"
}
OLD3739="cat <<EOF; git push; body; EOF"
NEW3739="cat <<EOF; body; EOF; git push"
both_are "cat <<EOF; git push${BODY}" "$OLD3739" "$NEW3739" "the body follows the command that opens it and what stood after the opener follows the body"
both_are "cat <<EOF; git push${BODY}${NL}echo done" "cat <<EOF; git push; body; EOF; echo done" "cat <<EOF; body; EOF; git push; echo done" "and the lines after the heredoc follow in each"
both_are "cat <<A <<B; git push${NL}one${NL}A${NL}two${NL}B" "cat <<A <<B; git push; one; A; two; B" "cat <<A <<B; one; A; two; B; git push" "two bodies opened before the ; both move up, in their order"
both_are "cat <<A; cat <<B; git push${NL}one${NL}A${NL}two${NL}B" "cat <<A; cat <<B; git push; one; A; two; B" "cat <<A; one; A; cat <<B; two; B; git push" "each of two openers either side of a ; is followed by its own body"
both_are "cat <<EOF; git push${BODY}${NL}cat <<X; echo \"q${NL}X" "$OLD3739; cat <<X; echo \"q; X" "cat <<EOF; body; EOF; git push; cat <<X; echo \"q; X" "a text that cannot be read to its end as typed (a quote opened on a later line and never closed) has the bodies before that line moved all the same: bash runs those lines before it reaches the quote (measured 2026-11-26; zsh reads the whole text first and runs nothing)"
both_are "cat <<EOF; git push${BODY}${NL}true \\" "$OLD3739; true \\" "cat <<EOF; body; EOF; git push; true \\" "a backslash that ends the text ends each reading, and nothing is written after either for it to escape"
both_are "x=\`git ${J}push\`" "x=\`git \\; push\`" "x=\`git push\`" "inside backquotes the pair is taken out as the shell reading the backquotes takes it out"
both_are "x=\`echo a${J}b\`" "x=\`echo a\\; b\`" "x=\`echo ab\`" "and so it is where the join changes a command's words and no command's name: which words a command has is what a hook judges it by"
if asked ps_is_git_push "cat <<EOF; git push${BODY}${NL}true \\"; then check "#3739 and the push in a text that ends in a backslash is a push" ok
else check "#3739 and the push in a text that ends in a backslash is a push" "not seen as a push"; fi
if asked ps_is_git_push "bash -c 'git ${J}push'${NL}true \\"; then check "#3739 and so is one written across the pair in a wrapper's string in such a text" ok
else check "#3739 and so is one written across the pair in a wrapper's string in such a text" "not seen as a push"; fi
# That text is not a row of the table above, because the two shells differ on it. Its push is read.
if asked ps_is_git_push "cat <<EOF; git push${BODY}${NL}cat <<X; echo \"q${NL}X"; then check "#3739 and the push bash runs there is a push" ok
else check "#3739 and the push bash runs there is a push" "not seen as a push"; fi
both_are "cat <<-EOF; git push${NL}${TAB}body${NL}${TAB}EOF" "cat <<-EOF; git push; ${TAB}body; ${TAB}EOF" "cat <<-EOF; ${TAB}body; ${TAB}EOF; git push" "the dash form's body moves with its tabs"
both_are "x=\$(cat <<EOF; git push${BODY}${NL})" "x=\$(cat <<EOF; git push; body; EOF; )" "x=\$(cat <<EOF; body; EOF; git push; )" "inside a substitution the body moves up inside it"
both_are "cat <<EOF; git ${J}push${BODY}" "$OLD3739" "$NEW3739" "a pair the shell removes is joined first, in each, and then the body moves up"
both_are "cat <<EOF; git push; EOF" "cat <<EOF; git push; EOF" "cat <<<EOF; git push; EOF" "a heredoc on a command of one line is given no body by any shell, and is written again as the here string it amounts to"
both_are "echo a${NL}cat <<EOF; git push; EOF" "echo a; cat <<EOF; git push; EOF" "echo a; cat <<<EOF; git push; EOF" "and so is one opened on the last line of several"
both_are "cat <<EOF${BODY}${NL}git push" "cat <<EOF; body; EOF; git push" "" "a heredoc with nothing after its opener has no second reading"
both_are "cat <<EOF; # note${BODY}" "cat <<EOF; # note; body; EOF" "" "where what follows the opener names no command there is none"
both_are "cat <<EOF \"a; b\"${BODY}" "cat <<EOF \"a; b\"; body; EOF" "" "a ; inside quotes on the opener's line moves nothing"
both_are "cat <<EOF; EOF; git push${BODY}" "cat <<EOF; EOF; git push; body; EOF" "" "where the moved text holds no command the first reading lacks there is none"
both_are "cat <<EOF; cd /tmp/elsewhere${BODY}${NL}git push" "cat <<EOF; cd /tmp/elsewhere; body; EOF; git push" "cat <<EOF; body; EOF; cd /tmp/elsewhere; git push" "a push in the folder a cd after the opener moves to is read there in the second reading, and in the folder it was always read in by the first"
both_are "cat <<EOF; echo a${US:-$'\x1f'}b${BODY}" "cat <<EOF; echo a"$'\xef\xbf\xbd'"b; body; EOF" "cat <<EOF; body; EOF; echo a"$'\xef\xbf\xbd'"b" "#2055 a unit separator in a moved command is still written as U+FFFD"
both_are "cat <<EOF; echo \"x${NL}EOF${NL}git push" "cat <<EOF; echo \"x; EOF; git push" "" "where the text as typed cannot be read to its end and names nothing more there is none"
# A folder, a hidden command and a skip word, each in the reading that holds it and no other.
has_style_skip() { ps_has_override "$1" SKIP_STYLE_CHECK; }
both_are "cd a; cat <<EOF; cd b; git push${BODY}${NL}ls" "cd a; cat <<EOF; cd b; git push; body; EOF; ls" "cd a; cat <<EOF; body; EOF; cd b; git push; ls" "behind a relative cd each reading starts from the folder the command starts in, since neither is written after the other"
both_are "bash -c 'true # c${J}git push; l${J}s'" "bash -c 'true # c\\; git push; l\\; s'" "bash -c 'true # c\\; git push; ls'" "in a wrapper's string a pair that ends a comment stays, as the shell reading the string keeps it, so the push on the next line is still read"
both_are "echo 'x SKIP_STYLE_${J}CHECK=1 y'; bash -c 'l${J}s'" "echo 'x SKIP_STYLE_\\; CHECK=1 y'; bash -c 'l\\; s'" "echo 'x SKIP_STYLE_\\; CHECK=1 y'; bash -c 'ls'" "a single quoted string no shell reads (an argument of echo) is left as typed, so no skip word is put together in it"
both_are "echo 'l${J}s'; bash -c 'l${J}s'" "echo 'l\\; s'; bash -c 'l\\; s'" "echo 'l\\; s'; bash -c 'ls'" "and so is one that holds the very text a wrapper beside it is handed: a string is a wrapper's by where it stands"
both_are "bash -c 'true; SKIP_STYLE_${J}CHECK=1 git push'" "bash -c 'true; SKIP_STYLE_\\; CHECK=1 git push'" "bash -c 'true; SKIP_STYLE_CHECK=1\\;  git push'" "where a join in a wrapper's string would put a skip word together, the pair is written after the word, which is then no skip word, and the push behind it is read"
if asked has_style_skip "bash -c 'true; SKIP_STYLE_${J}CHECK=1 git push'"; then check "#3739 and no hook reads either text as holding the skip word" "ps_has_override said it does"
else check "#3739 and no hook reads either text as holding the skip word" ok; fi
if asked ps_is_git_push "bash -c 'true; SKIP_STYLE_${J}CHECK=1 git push'"; then check "#3739 while its push is a push" ok
else check "#3739 while its push is a push" "not seen as a push"; fi
both_are "git push; cat <<EOF; ls; SKIP_STYLE_CHECK=1${BODY}" "git push; cat <<EOF; ls; SKIP_STYLE_CHECK=1; body; EOF" "git push; cat <<EOF; body; EOF; ls; SKIP_STYLE_CHECK=1" "a NAME=1 word the move leaves where the second reading ends is in that reading alone"
if asked_first has_style_skip "git push; cat <<EOF; ls; SKIP_STYLE_CHECK=1${BODY}"; then check "#3739 and the first reading, which is judged first and alone, holds no skip word, so its push is answered for whatever the second holds" "ps_has_override said it does"
else check "#3739 and the first reading, which is judged first and alone, holds no skip word, so its push is answered for whatever the second holds" ok; fi
if asked has_style_skip "cat <<EOF; SKIP_STYLE_CHECK=1 git push${BODY}"; then check "#3739 control: a skip word typed whole in front of a push after the opener is one, as it was before" ok
else check "#3739 control: a skip word typed whole in front of a push after the opener is one, as it was before" "ps_has_override said it is not"; fi
both_are "git commit -m 'a${J}b' && bash -c 'l${J}s'" "git commit -m 'a\\; b' && bash -c 'l\\; s'" "git commit -m 'a\\; b' && bash -c 'ls'" "a commit message holding the pair is left as typed in the second reading too"
got="$(second_of "cat <<EOF; git push${BODY}" /tmp/somewhere)"
[ "$got" = "$NEW3739"$'\x1f'"/tmp/somewhere" ] && check "#3739 the folder still follows the one separator in the second reading" ok \
  || check "#3739 the folder still follows the one separator in the second reading" "got [$got]"
got="$(flat_of "cat <<EOF; git push${BODY}" /tmp/somewhere)"
[ "$got" = "$OLD3739"$'\x1f'"/tmp/somewhere" ] && check "#3739 and in the first" ok \
  || check "#3739 and in the first" "got [$got]"
got="$(ps_parse_payload "$(payload_for "cat <<EOF; git push${BODY}")" raw)"
[ "${got%%$'\x1f'*}" = "cat <<EOF; git push${BODY}" ] && check "#3739 raw mode still hands the command over as typed" ok \
  || check "#3739 raw mode still hands the command over as typed" "got [${got%%$'\x1f'*}]"
# JSON can spell the <, the ; and the blank as escapes of their code points, and a payload spelled
# that way is the same command. Each escape is put together from two halves, so this file holds none.
ESC_LT='\u00''3c'; ESC_LT_UP='\u00''3C'; ESC_SEMI='\u00''3b'; ESC_SEMI_UP='\u00''3B'; ESC_BLANK='\u00''20'
opener_spelled() { # opener_spelled <the command as written inside the JSON string> <description>
  local got raw='{"tool_input":{"command":"'"$1"'"},"cwd":""}'
  if ps__may_hide "$raw"; then check "#3739 the look for a second reading sees an opener's line spelled as JSON escapes: $2" ok
  else check "#3739 the look for a second reading sees an opener's line spelled as JSON escapes: $2" "ps__may_hide said there is nothing to look for"; fi
  got="$(PS__READING=second ps_parse_payload "$raw" segmented)"
  [ "${got%%$'\x1f'*}" = "$NEW3739" ] && check "#3739 the opener's line spelled as JSON escapes is read too: $2" ok \
    || check "#3739 the opener's line spelled as JSON escapes is read too: $2" "got [${got%%$'\x1f'*}]"
}
opener_spelled "cat ${ESC_LT}${ESC_LT}EOF; git push\\nbody\\nEOF" "each < as an escape"
opener_spelled "cat <${ESC_LT_UP}EOF; git push\\nbody\\nEOF" "one < as an escape, in capitals"
opener_spelled "cat <<EOF${ESC_SEMI} git push\\nbody\\nEOF" "the ; as an escape"
opener_spelled "cat <<EOF${ESC_SEMI_UP} git push\\nbody\\nEOF" "the ; as an escape, in capitals"
opener_spelled "cat <<EOF;${ESC_BLANK}git push\\nbody\\nEOF" "the blank after the ; as an escape"
opener_spelled "cat <<EOF; git push${ESC_NL}body\\nEOF" "the line break after the opener's line as an escape"
# Under each reader alone, as for the pair above: the move is the shared reader's, which is python3.
opener_payload="$(payload_for "cat <<EOF; git push${BODY}")"
got="$(PATH="$J3470/py-only" ps_parse_payload "$opener_payload" segmented)"
[ "${got%%$'\x1f'*}" = "$OLD3739" ] && check "#3739 (python3 alone) the first reading is the text as it always was" ok \
  || check "#3739 (python3 alone) the first reading is the text as it always was" "got [${got%%$'\x1f'*}]"
got="$(PS__READING=second PATH="$J3470/py-only" ps_parse_payload "$opener_payload" segmented)"
[ "${got%%$'\x1f'*}" = "$NEW3739" ] && check "#3739 (python3 alone) in the second reading the body moves up" ok \
  || check "#3739 (python3 alone) in the second reading the body moves up" "got [${got%%$'\x1f'*}]"
got="$(PATH="$J3470/jq-only" ps_parse_payload "$opener_payload" segmented)"
[ "${got%%$'\x1f'*}" = "$OLD3739" ] && check "#3739 (jq alone) the first reading is the text as it always was" ok \
  || check "#3739 (jq alone) the first reading is the text as it always was" "got [${got%%$'\x1f'*}]"
got="$(PS__READING=second PATH="$J3470/jq-only" ps_parse_payload "$opener_payload" segmented)"; rc=$?
[ "$rc" != 0 ] && [ -z "$got" ] && check "#3739 (jq alone) with no python3 there is no second reading to hand over, and the parse says so by failing" ok \
  || check "#3739 (jq alone) with no python3 there is no second reading to hand over, and the parse says so by failing" "exit $rc, printed [$got]"
got="$(PS_SHELL_WORDS=/nonexistent/shell-words.py; ps_parse_payload "$opener_payload" segmented)"
[ "${got%%$'\x1f'*}" = "$OLD3739" ] && check "#3739 with the reader's file missing the text is what it was" ok \
  || check "#3739 with the reader's file missing the text is what it was" "got [${got%%$'\x1f'*}]"
got="$(PS__READING=first ps_parse_payload "$opener_payload" segmented)"
[ "${got%%$'\x1f'*}" = "$OLD3739" ] && check "#3739 a run told it is the first reading is handed the text as it always was" ok \
  || check "#3739 a run told it is the first reading is handed the text as it always was" "got [${got%%$'\x1f'*}]"
got="$(PS__READING=second ps_parse_payload "$(payload_for "cat <<EOF; git push${BODY}")" raw)"
[ "${got%%$'\x1f'*}" = "cat <<EOF; git push${BODY}" ] && check "#3739 raw mode hands the command over as typed in the second run too" ok \
  || check "#3739 raw mode hands the command over as typed in the second run too" "got [${got%%$'\x1f'*}]"
# WHAT IT COSTS. Parsing a payload starts exactly what it started before any of this: the look for
# a second reading is ps_both_readings' own, and it starts the reader only for a payload in which
# a ; and a blank follow a << before that line ends, or a pair stands beside a quote, a backquote
# or a <. A heredoc with nothing after its opener, which is nearly every heredoc there is, and a
# line continued with nothing of the kind beside it, start nothing.
mkdir -p "$J3470/counted"
printf '%s\n' '#!/bin/sh' 'echo start >> "$J3739_STARTS"' "exec '$(command -v python3)' \"\$@\"" > "$J3470/counted/python3"
chmod +x "$J3470/counted/python3"
starts_for() { # starts_for <command text>: how many times python3 was started to flatten it
  : > "$J3470/starts"
  PATH="$J3470/counted:$PATH" J3739_STARTS="$J3470/starts" ps_parse_payload "$(payload_for "$1")" segmented >/dev/null
  wc -l < "$J3470/starts" | tr -d ' '
}
starts_plain="$(starts_for "echo one${NL}echo two")"
starts_heredoc="$(starts_for "git commit -F - <<EOF${NL}a message; with a separator in it${NL}EOF${NL}git push")"
starts_shape="$(starts_for "cat <<EOF; git push${BODY}")"
[ "$starts_heredoc" = "$starts_plain" ] && check "#3739 a heredoc with nothing after its opener starts no more python3 than a command with no heredoc" ok \
  || check "#3739 a heredoc with nothing after its opener starts no more python3 than a command with no heredoc" "$starts_heredoc starts against $starts_plain"
[ "$starts_shape" = "$starts_plain" ] && check "#3739 and neither does parsing a command after an opener: the first reading is made as it always was" ok \
  || check "#3739 and neither does parsing a command after an opener: the first reading is made as it always was" "$starts_shape starts against $starts_plain"
may_hide() { # may_hide <yes|no> <command text> <description>: whether the look for a second reading starts the reader
  local got=no
  ps__may_hide "$(ps_clean_payload "$(payload_for "$2")")" && got=yes
  [ "$got" = "$1" ] && check "#3739 $3" ok || check "#3739 $3" "the look said $got, expected $1"
}
may_hide no "echo one${NL}echo two" "the look for a second reading starts nothing for a command of two plain lines"
may_hide no "git commit -F - <<EOF${NL}a message; with a separator in it${NL}EOF${NL}git push" "nor for a heredoc with nothing after its opener, whatever its body holds"
may_hide no "git commit -m \"one\" ${J}--no-verify" "nor for a line continued with no quote, backquote or < beside it"
may_hide yes "cat <<EOF; git push${BODY}" "it starts the reader for a command after an opener on its line"
may_hide yes "cat <<\"EOF\"; git push${BODY}" "and for one after a marker in double quotes, which the payload writes with an escape between the << and the ;"
may_hide yes "cat <<\\EOF; git push${BODY}" "and for one after a marker quoted by a backslash"
may_hide yes "bash -c 'git ${J}push'" "and for a pair beside a single quote"
may_hide yes "x=\`git ${J}push\`" "and for a pair beside a backquote"
may_hide yes "cat <${J}<EOF; git push${BODY}" "and for a pair beside a <, which may be half of an opener the pair splits"
# Each mode of the reader on its own prints nothing and exits 4 where it has nothing to hand over.
got="$(payload_for "cat <<EOF; # note${BODY}" | python3 "$PS_SHELL_WORDS" flatten)"; rc=$?
[ "$rc" = 4 ] && [ -z "$got" ] && check "#3739 the flatten mode leaves a text with no pair to the other readers (exit 4, nothing printed)" ok \
  || check "#3739 the flatten mode leaves a text with no pair to the other readers (exit 4, nothing printed)" "exit $rc, printed [$got]"
got="$(payload_for "cat <<EOF; git push${BODY}" | python3 "$PS_SHELL_WORDS" flatten)"; rc=$?
[ "$rc" = 4 ] && [ -z "$got" ] && check "#3739 and so it does a command after an opener, which is the first reading's to flatten as it always was" ok \
  || check "#3739 and so it does a command after an opener, which is the first reading's to flatten as it always was" "exit $rc, printed [$got]"
got="$(payload_for "cat <<EOF; # note${BODY}" | python3 "$PS_SHELL_WORDS" second)"; rc=$?
[ "$rc" = 4 ] && [ -z "$got" ] && check "#3739 the second mode prints nothing where there is no second reading (exit 4)" ok \
  || check "#3739 the second mode prints nothing where there is no second reading (exit 4)" "exit $rc, printed [$got]"
ROW_ISSUE=3470
rm -rf "$J3470"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
