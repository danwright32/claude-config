#!/usr/bin/env bash
# Tests for local-allow-sweep.sh (SessionStart) and lib/local-allow-rules.py remove (claude-config#1582).
#
# Answering a permission prompt with "Yes, don't ask again" saves that exact command as an allow rule
# in the project's .claude/settings.local.json, which is out of git and read by nothing we own. One off
# rules pile up and warn at every session start, and in Bidspoke one held a live token in plain text.
# The sweep flags them and says so once; the remove command takes out only what Dan picked.
#
# Every settings file here is invented. Each fake key or token is written whole, in a shape the push
# scan accepts by its own rules (see the FAKE_ values below), and the test asserts none of them ever
# reaches any output, record or log.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/local-allow-sweep.sh"
LIB="$DIR/lib/local-allow-rules.py"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/local-allow-sweep-test.XXXXXXXX")" && pwd -P)"
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing: scratch came back as '$T'" >&2; exit 2 ;; esac
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT

# Invented secrets, each written whole in a shape the push's secret scan accepts by its own rules,
# never assembled from pieces to get past it (claude-config#1125): a bearer value (the scan has no
# bearer rule), an assigned value under the 24 characters the scan reads as a credential, a value
# after a --token flag with a space, and a bare 40 character token of Cloudflare's shape (#1585).
FAKE_BEARER="Zq7Kp9wKp9wKp9wKp9wKp9wKp9wKp9wKp9wXv"
FAKE_ASSIGN="RGsbDJuyuFSMCiK4gnZm"
FAKE_FLAG="TARKU4xHlfoL8Ld3pIAvjkaeiElo8X5Y6hvV"
FAKE_CF="Mu2Q7bFErl22VHXrRzdRySqGZ7eUhA6SpanQFtu0"
TOKEN_NAME="CLOUDFLARE_API_TOKEN"
CR="$(printf '\r')"

# A bare first word is shown as a rule's program only when a folder on the PATH holds a file of that
# name, so the programs the fixtures run are files in a folder of this suite's own, whatever this
# machine has installed. It goes last on the PATH and no file in it can be run, so it shadows nothing.
PROG32="program-name-exactly-thirty-two-"
PROG33="program-name-exactly-thirty-three"
BIN="$T/bin"; mkdir -p "$BIN"
for prog in bash cat curl deploy gh git grep kill ls mytool node npm npx printf wrangler \
  -dashprog fedcba9876543210 "$PROG32" "$PROG33"; do
  : > "$BIN/$prog"
done

fp(){ printf '%s' "$1" | shasum -a 256 | cut -c1-12; }
# Permission bits as octal digits, read the same way on macOS and Linux (stat's flags differ).
mode_of(){ python3 -c 'import os, sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "o"))' "$1"; }

# world <name>: a fresh HOME, CLAUDE_HOME, project and backup folder.
world(){
  W="$T/$1"
  mkdir -p "$W/hm/.claude" "$W/proj/.claude"
  P="$W/proj"; F="$P/.claude/settings.local.json"
}
# fixture <rules...>: a settings file holding these allow rules, written as JSON by python so the
# escaping is right, with other keys around them.
fixture(){
  python3 -c '
import json, sys
json.dump({"permissions": {"allow": sys.argv[2:], "deny": []}, "enableAllProjectMcpServers": True},
          open(sys.argv[1], "w"), indent=2)
' "$F" "$@"
}
# sweep_as <source> [env...] -> stdout and stderr of one session start, in OUT. The source is how
# Claude Code says the session start began (startup, resume, clear, compact); "none" hands the hook
# no input at all, and "garbled" input that is not JSON.
sweep_as(){
  local src="$1"; shift
  case "$src" in
    none) : > "$W/hook-input" ;;
    garbled) printf 'not json at all\n' > "$W/hook-input" ;;
    *) printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"%s"}\n' "$src" > "$W/hook-input" ;;
  esac
  OUT="$(cd "$P" && env HOME="$W/hm" CLAUDE_HOME="$W/hm/.claude" CLAUDE_PROJECT_DIR="$P" \
    LOCAL_ALLOW_BACKUP_DIR="$W/backups" PATH="$PATH:$BIN" "$@" bash "$HOOK" < "$W/hook-input" 2>&1)"
  RC=$?
}
sweep(){ sweep_as startup "$@"; } # a new session, the one start at which rules are offered
# offer [env...]: two new sessions. A rule is offered only from the start after the one that first
# saw it, so the first start records the rules as seen (FIRST is what it said) and OUT is what the
# second says.
offer(){ sweep "$@"; FIRST="$OUT"; sweep "$@"; }
record_file(){ find "$W/hm/.claude/state/local-allow-sweep" -type f -print -quit 2>/dev/null; }
# in_record <text>: how many lines of this world's record hold it.
in_record(){ local r; r="$(record_file)"; if [ -n "$r" ]; then grep -c -F -- "$1" "$r"; else echo "no record"; fi; }
drop_rule(){ # drop_rule <rule>: take one allow rule out of the fixture
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1])); d["permissions"]["allow"].remove(sys.argv[2])
json.dump(d, open(sys.argv[1], "w"), indent=2)' "$F" "$1"
}
add_rule(){ # add_rule <rule>: append one allow rule to the fixture
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1])); d["permissions"]["allow"].append(sys.argv[2])
json.dump(d, open(sys.argv[1], "w"), indent=2)' "$F" "$1"
}
remove(){ # remove <rules arg> [env...] -> OUT, RC
  local r="$1"; shift
  OUT="$(env HOME="$W/hm" CLAUDE_HOME="$W/hm/.claude" LOCAL_ALLOW_BACKUP_DIR="$W/backups" "$@" \
    python3 "$LIB" remove --project "$P" --rules "$r" 2>&1)"
  RC=$?
}
has(){ case "$OUT" in *"$1"*) echo ok ;; *) echo "output lacks '$1': ${OUT:0:600}" ;; esac; }
has_re(){ printf '%s\n' "$OUT" > "$W/has-re.out"; if grep -q -E -- "$1" "$W/has-re.out"; then echo ok; else echo "output has no line matching '$1': ${OUT:0:600}"; fi; }
lacks(){ case "$OUT" in *"$1"*) echo "output carries '$2'" ;; *) echo ok ;; esac; }
same_file(){ cmp -s "$1" "$2" && echo ok || echo "the file changed"; }
no_secret_under(){ # no_secret_under <dir>: no fake secret is in any file there
  if grep -r -l -F -e "$FAKE_BEARER" -e "$FAKE_ASSIGN" -e "$FAKE_FLAG" -e "$FAKE_CF" "$1" >/dev/null 2>&1; then echo "a secret was written under $1"; else echo ok; fi
}

# --- wiring ------------------------------------------------------------------------------------
if [ -n "$SETTINGS" ] && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))["hooks"]
cmds = [h.get("command", "") for m in d.get("SessionStart", []) for h in m.get("hooks", [])]
sys.exit(0 if any(c.endswith("/hooks/local-allow-sweep.sh") for c in cmds) else 1)
' "$SETTINGS"; then check "SessionStart runs local-allow-sweep.sh" ok
else check "SessionStart runs local-allow-sweep.sh" "not wired in ${SETTINGS:-the hooks block}"; fi

# --- nothing to read, nothing to flag -----------------------------------------------------------
world none; rm -rf "$P/.claude"
sweep
check "no settings file: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "no settings file: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: $OUT")"

world clean
fixture 'Bash(npm run test:*)' 'Bash(git status)' 'Bash(swift test)' 'Bash(ls *)' \
  'WebFetch(domain:example.test)' 'mcp__posthog__exec' 'Bash(./scripts/check.sh)' 'Read(//srv/project/**)'
cp "$F" "$W/orig"
sweep
check "a clean file: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "a clean file: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: $OUT")"
check "a clean file: is not changed" "$(same_file "$F" "$W/orig")"
check "a clean file: no record written" "$([ ! -e "$W/hm/.claude/state/local-allow-sweep" ] && echo ok || echo "a state folder was made")"

# --- a rule holding a lone surrogate escape (claude-config#1944) --------------------------------
# The file is UTF-8 and valid JSON, and its decoder hands back a lone surrogate for the escape, which
# hashing the rule for its fingerprint met with a bare .encode() and raised on, so nothing was said.
world lone
python3 -c '
import json, sys
json.dump({"permissions": {"allow": ["Bash(grep -rn foo * --include=x\ud800)", "Bash(git status)"], "deny": []}},
          open(sys.argv[1], "w"), indent=2)
' "$F"
offer
check "#1944 a rule with a lone surrogate escape: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "#1944 a rule with a lone surrogate escape: no traceback" "$(lacks Traceback "a traceback")"
check "#1944 a rule with a lone surrogate escape: it is still flagged" "$(has 'rule 1 (Bash grep)')"

# --- the key or token flag on a rule holding a lone surrogate escape (claude-config#1952) ----------
# The redactor was handed the rules encoded with errors=replace, so the surrogate reached it as ? and
# the line that came back differed from the rule: a rule holding neither a key nor a token was said
# to hold one. Rule 1 is clean apart from the escape, rule 2 holds a real token beside one, and rule
# 3 is the same clean rule with no escape, so the two cases differ only in the escape.
world lonekey
python3 -c '
import json, sys
json.dump({"permissions": {"allow": ["Bash(git status\ud800)",
                                     "Bash(npx wrangler whoami --api-key %s \ud800)" % sys.argv[2],
                                     "Bash(git status)"], "deny": []}},
          open(sys.argv[1], "w"), indent=2)
' "$F" "$FAKE_FLAG"
offer
check "#1952 lone surrogate: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "#1952 lone surrogate: no traceback" "$(lacks Traceback "a traceback")"
check "#1952 a clean rule holding the escape is not said to hold a key or token" "$(lacks 'rule 1 (Bash git)' 'rule 1 flagged')"
check "#1952 a rule holding a real token beside the escape is still flagged" "$(has 'rule 2 (Bash npx): holds a key or token')"
check "#1952 the token is not printed" "$(lacks "$FAKE_FLAG" 'the flag token')"
check "#1952 the same clean rule without the escape is not flagged" "$(lacks 'rule 3' 'rule 3 flagged')"

# --- each kind flagged ---------------------------------------------------------------------------
world kinds
fixture 'Bash(npm run test:*)' \
  'Bash(grep -rn foo * --include=x)' \
  'Bash(grep -n "handleSubmit" src/app/page.tsx)' \
  'Bash(node dist/cli.js:*)' \
  'Read(//tmp/no-such-folder-4608/scratch/**)' \
  "Bash(curl -s -H \"Authorization: Bearer $FAKE_BEARER\" https://api.example.test/v1/zones)" \
  "Bash($TOKEN_NAME=$FAKE_ASSIGN wrangler deploy)" \
  'Bash(git status)'
cp "$F" "$W/orig"
offer
check "flagged: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "flagged: says how many are flagged" "$(has '8 allow rules; 6 are flagged')"
check "flagged: a * inside the command" "$(has 'rule 2 (Bash grep): one off: a * inside the command')"
check "flagged: literal arguments" "$(has 'rule 3 (Bash grep): one off: literal arguments')"
check "flagged: a path into dist" "$(has 'rule 4 (Bash node): one off: a path into dist or a temp folder')"
check "flagged: a path into a temp folder, named by where the path starts" "$(has 'rule 5 (Read //tmp/...): one off: a path into dist or a temp folder')"
check "flagged: a bearer header" "$(has 'rule 6 (Bash curl): holds a key or token')"
check "flagged: a token assignment, named by the command after it" "$(has 'rule 7 (Bash wrangler): holds a key or token')"
check "flagged: rule 1, a prefix rule, is not named" "$(lacks 'rule 1 ' 'rule 1')"
check "flagged: rule 8, an exact plain command, is not named" "$(lacks 'rule 8 ' 'rule 8')"
check "flagged: the bearer token is not printed" "$(lacks "$FAKE_BEARER" 'the bearer token')"
check "flagged: the assigned token is not printed" "$(lacks "$FAKE_ASSIGN" 'the assigned token')"
check "flagged: no rule text is printed" "$(lacks 'handleSubmit' 'the text of rule 3')"
check "flagged: asks with a picker" "$(has 'AskUserQuestion')"
check "flagged: more than three flagged offers removal by kind" "$(has "Remove the 2 holding a key or token")"
check "flagged: the removal command names rules by position and fingerprint" \
  "$(has "6:$(fp "Bash(curl -s -H \"Authorization: Bearer $FAKE_BEARER\" https://api.example.test/v1/zones)")")"
check "flagged: the file is not changed by the sweep" "$(same_file "$F" "$W/orig")"
check "flagged: the record holds no secret" "$(no_secret_under "$W/hm")"

# --- once per set ---------------------------------------------------------------------------------
sweep
check "the same set again: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
python3 -c '
import json, sys
d = json.load(open(sys.argv[1])); d["permissions"]["allow"] = d["permissions"]["allow"][:3]
json.dump(d, open(sys.argv[1], "w"), indent=2)' "$F"
sweep
check "a smaller set (some removed): says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
add_rule 'Bash(cat /tmp/no-such-folder-4608/x.log)'
sweep
check "a new flagged rule: the start that first sees it says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
sweep
check "a new flagged rule: the start after that says again" "$(has 'rule 4 (Bash cat /tmp/...): one off')"
check "a new flagged rule: three or fewer are offered one by one" "$(has 'Remove rule 4')"

# --- a rule added after the session started is not offered (claude-config#4608) --------------------
# The hook runs again at every compaction, resume and /clear, where a flagged rule not yet said is
# one a "Yes, don't ask again" saved after the session began. Only a new session offers, and a rule
# held back is not recorded as said, so the next new session offers it.
world midsession
fixture 'Bash(npm run test:*)' 'Bash(cat /tmp/x.log)'
offer
check "#4608 a new session offers a rule an earlier one saw" "$(has 'Remove rule 2')"
add_rule 'Bash(kill 48213)'
cp "$F" "$W/orig"
for src in compact resume clear; do
  sweep_as "$src"
  check "#4608 a rule added after the session started is not offered at a $src" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
done
check "#4608 a rule added after the session started: the file is not changed" "$(same_file "$F" "$W/orig")"
sweep
check "#4608 a later start did not record the rule as seen: the next new session does not offer it" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
sweep
check "#4608 the new session after that offers the rule held back" "$(has 'Remove rule 3')"

# How the start began cannot be read: nothing is offered, that is said every time, and nothing is
# recorded as said, so a start that can be read still offers the rule.
world nosource
fixture 'Bash(kill 48213)'
for src in none garbled fork; do
  sweep_as "$src"
  check "#4608 a start whose source is $src: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
  check "#4608 a start whose source is $src: no rule is offered" "$(lacks 'Remove' 'a removal option')"
  check "#4608 a start whose source is $src: no picker" "$(lacks 'AskUserQuestion' 'a picker')"
  check "#4608 a start whose source is $src: says none was offered, and why" "$(has 'did not say how it began')"
done
sweep
check "#4608 unreadable starts recorded nothing: the next new session is the first to see the rule" "$(lacks 'Remove' 'a removal option')"
sweep
check "#4608 unreadable starts recorded nothing: the new session after that offers it" "$(has 'Remove rule 1')"

# --- a rule is offered only from the start after the one that first saw it (claude-config#4608) -----
# A rule another session saved minutes ago is older than the next new session, so that session would
# offer it. The record of rules seen at a new session is what holds it back: session A saves a rule,
# session B's start is the first to see it and offers nothing, and a start after B's offers it.
world seenrecord
fixture 'Bash(npm run test:*)' 'Bash(kill 48213)'
cp "$F" "$W/orig"
sweep
check "#4608 first start: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "#4608 first start: no rule is offered" "$(lacks 'Remove' 'a removal option')"
check "#4608 first start: no picker" "$(lacks 'AskUserQuestion' 'a picker')"
check "#4608 first start: says the record could not be read" "$(has 'could not be read')"
check "#4608 first start: says why, that there is no record yet" "$(has 'there is none yet')"
check "#4608 first start: says it in one line" "$([ "$(printf '%s\n' "$OUT" | grep -c .)" -eq 1 ] && echo ok || echo "$(printf '%s\n' "$OUT" | grep -c .) lines")"
check "#4608 first start: the rule is recorded as seen, by its hash" "$([ "$(in_record "seen:$(fp 'Bash(kill 48213)')")" = 1 ] && echo ok || echo "record: $(in_record "seen:$(fp 'Bash(kill 48213)')")")"
check "#4608 first start: the record holds no rule text" "$(grep -r -q -e 48213 -e kill "$W/hm/.claude/state" && echo "rule text is in the record" || echo ok)"
check "#4608 first start: the file is not changed" "$(same_file "$F" "$W/orig")"
sweep
check "#4608 second start: the rule seen at the first is offered" "$(has '"Remove rule 2 (Bash kill)"')"
check "#4608 second start: says nothing about the record" "$(lacks 'could not be read' 'the record line')"
sweep
check "#4608 third start: the same set is not said again" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"

# The two session case: this rule is saved by one session, first seen by the next new one, and
# offered by the one after, together with the rule offered before and kept.
add_rule 'Bash(kill 48214)'
sweep
check "#4608 two sessions: the start that first sees a rule another session saved offers nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
sweep
check "#4608 two sessions: a later start offers it" "$(has '"Remove rule 3 (Bash kill)"')"
check "#4608 two sessions: with the rule offered before and kept" "$(has '"Remove rule 2 (Bash kill)"')"

# The record drops the hash of a rule no longer in the settings, so the same rule added again is new
# again. Rule 48214 is the control: it stays in the file and in the record.
drop_rule 'Bash(kill 48213)'
sweep
check "#4608 a rule taken out: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
check "#4608 a rule taken out: its hash leaves the record" "$([ "$(in_record "$(fp 'Bash(kill 48213)')")" = 0 ] && echo ok || echo "record: $(in_record "$(fp 'Bash(kill 48213)')")")"
check "#4608 a rule taken out: the rule beside it stays in the record" "$([ "$(in_record "$(fp 'Bash(kill 48214)')")" = 1 ] && echo ok || echo "record: $(in_record "$(fp 'Bash(kill 48214)')")")"
add_rule 'Bash(kill 48213)'
sweep
check "#4608 the same rule added again is new again: first seen, not offered" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
sweep
check "#4608 the same rule added again: offered at the start after" "$(has '"Remove rule 3 (Bash kill)"')"
# Every flagged rule gone: the record holds no hash, where before this it was not even opened.
fixture 'Bash(npm run test:*)'
sweep
check "#4608 every flagged rule taken out: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
check "#4608 every flagged rule taken out: the record holds no hash" "$([ "$(grep -c . "$(record_file)")" = 0 ] && echo ok || echo "$(grep -c . "$(record_file)") lines left")"

# A record in the older format holds the hashes of the rules said, one to a line. Those rules
# were seen at an earlier start, so they are not held back, and the record is not called unreadable.
world legacyrecord
fixture 'Bash(kill 48213)' 'Bash(kill 48214)'
sweep
REC="$(record_file)"
printf '%s\n' "$(fp 'Bash(kill 48213)')" > "$REC"
sweep
check "#4608 a record from before: a rule not in it is first seen, and nothing is said" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
sweep
check "#4608 a record from before: the rule not in it is offered at the start after" "$(has '"Remove rule 2 (Bash kill)"')"
check "#4608 a record from before: the rule in it is offered with it" "$(has '"Remove rule 1 (Bash kill)"')"

# A record that cannot be read: nothing is offered, one line says so with its own reason, and a new
# record is written, so the start after that offers.
world badrecord
fixture 'Bash(kill 48213)'
offer
check "#4608 a readable record: the rule is offered" "$(has 'Remove rule 1')"
REC="$(record_file)"
printf 'this is not a line the check writes\n' > "$REC"
add_rule 'Bash(kill 48214)'
sweep
check "#4608 a record holding something else: no rule is offered" "$(lacks 'Remove' 'a removal option')"
check "#4608 a record holding something else: says the record could not be read" "$(has 'could not be read')"
check "#4608 a record holding something else: says why" "$(has 'holds a line this check did not write')"
check "#4608 a record holding something else: does not call it missing" "$(lacks 'there is none yet' 'the missing record reason')"
check "#4608 a record holding something else: says it in one line" "$([ "$(printf '%s\n' "$OUT" | grep -c .)" -eq 1 ] && echo ok || echo "$(printf '%s\n' "$OUT" | grep -c .) lines")"
sweep
check "#4608 a record holding something else: a new one was written, so the start after offers" "$(has 'Remove rule 2')"
if [ "$(id -u)" != 0 ]; then
  add_rule 'Bash(kill 48215)'
  chmod 000 "$REC"
  sweep
  check "#4608 a record that cannot be opened: no rule is offered" "$(lacks 'Remove' 'a removal option')"
  check "#4608 a record that cannot be opened: says so, with the system's reason" "$(has '(it could not be opened: ')"
  sweep
  check "#4608 a record that cannot be opened: replaced, so the start after offers" "$(has 'Remove rule 3')"

  # A record that cannot be written: the rules are seen again as new at every start, so they would
  # never be offered. That is said at every start rather than passed in silence.
  world recordfails
  fixture 'Bash(kill 48213)'
  mkdir -p "$W/ro"; chmod 555 "$W/ro"
  for n in first second; do
    sweep LOCAL_ALLOW_STATE_DIR="$W/ro/state"
    check "#4608 a record that cannot be written, $n start: no rule is offered" "$(lacks 'Remove' 'a removal option')"
    check "#4608 a record that cannot be written, $n start: says it could not be recorded" "$(has 'could not be recorded')"
  done
  chmod 755 "$W/ro"

  # The same fault when the only change is a rule that is gone: the record keeps its hash, so the
  # rule saved again would read as already offered. Said, in its own words.
  world recordstale
  fixture 'Bash(npm run test:*)' 'Bash(kill 48213)'
  offer
  drop_rule 'Bash(kill 48213)'
  chmod 555 "$W/hm/.claude/state/local-allow-sweep"
  sweep
  chmod 755 "$W/hm/.claude/state/local-allow-sweep"
  check "#4608 a record that cannot be updated when a rule is gone: says so" "$(has 'could not be updated')"
  check "#4608 a record that cannot be updated when a rule is gone: does not speak of rules first seen" "$(lacks 'first seen' 'the first seen message')"
else
  echo "SUITE-PART-UNMEASURED the record that cannot be opened or written: running as root, which reads a mode 000 file and writes into a mode 555 folder"
fi

# What an unreadable record costs: it was the only copy of which rules were already offered and
# kept, so those are offered once more at the new session after it, and then no more.
world recordcost
fixture 'Bash(kill 48213)'
offer
sweep
check "#4608 a rule offered and kept: not offered again while the record reads" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
printf 'this is not a line the check writes\n' > "$(record_file)"
sweep
check "#4608 a rule offered and kept, record unreadable: says so and offers nothing" "$(has 'could not be read')"
check "#4608 a rule offered and kept, record unreadable: says the next offer holds the kept rules too" "$(has 'including any Dan was already offered and kept')"
check "#4608 a rule offered and kept, record unreadable: still one line" "$([ "$(printf '%s\n' "$OUT" | grep -c .)" -eq 1 ] && echo ok || echo "$(printf '%s\n' "$OUT" | grep -c .) lines")"
sweep
check "#4608 a rule offered and kept, record unreadable: offered once more at the start after" "$(has 'Remove rule 1')"
sweep
check "#4608 a rule offered and kept, record unreadable: and not again after that" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"

# A rule seen at an earlier new session is still offered only by a new session: a resume, /clear or
# compaction says nothing, and a start that does not say how it began says so and changes nothing.
world seenlater
fixture 'Bash(kill 48213)'
sweep
for src in compact resume clear; do
  sweep_as "$src"
  check "#4608 a rule seen at an earlier start is not offered at a $src" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"
done
sweep_as none
check "#4608 a rule seen at an earlier start, source unreadable: no rule is offered" "$(lacks 'Remove' 'a removal option')"
check "#4608 a rule seen at an earlier start, source unreadable: says none was offered" "$(has 'did not say how it began')"
sweep
check "#4608 a rule seen at an earlier start: the next new session offers it" "$(has 'Remove rule 1')"
# With the rule offered, nothing is new or waiting, so a start that does not say how it began has
# nothing to hold back and says nothing.
sweep_as none
check "#4608 every flagged rule already offered, source unreadable: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"

# --- an offer leaves out the rules first seen at this start (claude-config#4608) ---------------------
# With more than three to offer the picker is groups, so one pick removes many rules. A grouped
# option removes only rules seen at an earlier start, and says how many newer ones it left out.
world groupnew
fixture 'Bash(npm run test:*)' 'Bash(kill 48211)' 'Bash(kill 48212)' 'Bash(kill 48213)' 'Bash(kill 48214)'
sweep
add_rule 'Bash(kill 48215)'
sweep
NEWER="$(fp 'Bash(kill 48215)')"
check "#4608 group mode: the grouped option counts only the rules seen at an earlier start" "$(has '"Remove all 4 seen at an earlier start (1 newer left out)"')"
check "#4608 group mode: says how many newer rules are not offered" "$(has '1 newer flagged rule ')"
check "#4608 group mode: the newer rule is in no command" "$(lacks "$NEWER" 'the hash of the newer rule')"
check "#4608 group mode: the newer rule is not listed" "$(lacks 'rule 6 ' 'rule 6')"
check "#4608 group mode: a rule seen earlier is in the command" "$(has "2:$(fp 'Bash(kill 48211)')")"
# The grouped option's own command is run, and the newer rule must still be in the file after it.
ARG="$(printf '%s\n' "$OUT" | sed -n 's/^  "Remove all 4 seen at an earlier start (1 newer left out)": .* --rules \([0-9a-f:,]*\)$/\1/p')"
remove "$ARG"
check "#4608 group mode: the grouped option's command runs" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC with rules '$ARG': ${OUT:0:300}")"
check "#4608 group mode: the newer rule is still in the file" "$(grep -q -F 'kill 48215' "$F" && echo ok || echo "it was removed")"
check "#4608 group mode: the four seen earlier are gone" "$(grep -q -e 48211 -e 48212 -e 48213 -e 48214 "$F" && echo "one is still there" || echo ok)"

# The counts are all of entries in the file, so they add up when one rule is saved more than once:
# the flagged are the offered plus the newer.
world groupcopies
fixture 'Bash(kill 48211)' 'Bash(kill 48212)' 'Bash(kill 48213)' 'Bash(kill 48214)' 'Bash(kill 48215)'
sweep
add_rule 'Bash(kill 48216)'; add_rule 'Bash(kill 48216)'; add_rule 'Bash(kill 48216)'
sweep
check "#4608 one new rule saved three times: the flagged and the offered are counted" "$(has '8 are flagged, and the 5 seen at an earlier session start are offered')"
check "#4608 one new rule saved three times: the newer count is of entries too" "$(has '3 newer flagged rules were first seen')"
check "#4608 one new rule saved three times: the grouped option counts the same" "$(has '"Remove all 5 seen at an earlier start (3 newer left out)"')"

# The lines that are not an offer count entries of the file too, so a rule saved three times is three
# there as it is in the offer that follows.
world countcopies
fixture 'Bash(kill 48213)' 'Bash(kill 48213)' 'Bash(kill 48213)' 'Bash(kill 48214)'
sweep_as none
check "#4608 counted in entries: the line at a start that does not say how it began" "$(has 'holds flagged allow rules not said before (4)')"
sweep
check "#4608 counted in entries: the line at a record that could not be read" "$(has 'its flagged allow rules (4) are not offered at this start')"
sweep
check "#4608 counted in entries: the offer after it counts the same four" "$(has 'has 4 allow rules; 4 are flagged:')"
if [ "$(id -u)" != 0 ]; then
  add_rule 'Bash(kill 48215)'; add_rule 'Bash(kill 48215)'
  chmod 555 "$W/hm/.claude/state/local-allow-sweep"
  sweep
  chmod 755 "$W/hm/.claude/state/local-allow-sweep"
  check "#4608 counted in entries: the line at rules first seen that could not be recorded" "$(has 'first seen at this session start (2)')"
else
  echo "SUITE-PART-UNMEASURED the count of rules first seen that could not be recorded: running as root, which writes into a mode 555 folder"
fi

# With no newer rule the grouped option is worded as before.
world groupold
fixture 'Bash(kill 48211)' 'Bash(kill 48212)' 'Bash(kill 48213)' 'Bash(kill 48214)'
offer
check "#4608 group mode, nothing newer: the option covers every flagged rule" "$(has '"Remove all 4 flagged"')"
check "#4608 group mode, nothing newer: does not mention newer rules" "$(lacks 'newer' 'a newer rules line')"

# One option per rule, when three or fewer are offered: the newer rule has no option.
world onenew
fixture 'Bash(kill 48211)'
sweep
add_rule 'Bash(kill 48212)'
sweep
check "#4608 one option per rule: the rule seen earlier is offered" "$(has '"Remove rule 1 (Bash kill)"')"
check "#4608 one option per rule: the newer rule has no option" "$(lacks 'Remove rule 2' 'an option for the newer rule')"
check "#4608 one option per rule: the newer rule is in no command" "$(lacks "$(fp 'Bash(kill 48212)')" 'the hash of the newer rule')"
check "#4608 one option per rule: says how many newer rules are not offered" "$(has '1 newer flagged rule ')"

# --- a repository's own .claude/worktrees is not a temp folder (claude-config#4608) -----------------
# A script kept in a worktree is used for as long as the branch lives. Rule 4 is the control: a path
# into /tmp is still one off, and so is a worktree that itself sits inside a temp folder.
world worktree
fixture 'Bash(/srv/repo/.claude/worktrees/fix-1/tools/check.sh:*)' \
  'Bash(/srv/repo/.claude/worktrees/fix-1/tools/check.sh)' \
  'Read(//srv/repo/.claude/worktrees/fix-1/**)' \
  'Bash(cat /tmp/no-such-folder-4608/x.log)' \
  'Read(//tmp/no-such-folder-4608/.claude/worktrees/agent-1/**)'
offer
check "#4608 a prefix rule for a script in .claude/worktrees: not flagged" "$(lacks 'rule 1 ' 'rule 1')"
check "#4608 an exact rule for a script in .claude/worktrees: not flagged" "$(lacks 'rule 2 ' 'rule 2')"
check "#4608 a Read rule into .claude/worktrees: not flagged" "$(lacks 'rule 3 ' 'rule 3')"
check "#4608 a path into /tmp is still one off" "$(has 'rule 4 (Bash cat /tmp/...): one off: a path into dist or a temp folder')"
check "#4608 a worktree inside a temp folder is still one off" "$(has 'rule 5 (Read //tmp/...): one off: a path into dist or a temp folder')"

# /var/tmp is a temp folder like /tmp, with or without /private before it, so a worktree inside it
# is temp by that folder. Rules 3 and 4 are the controls: a project's own var/tmp further down a
# path, and a folder whose name only starts with tmp, are not the system's temp folder. The names
# are matched loosely, since /private exists on macOS alone.
world vartmp
fixture 'Bash(/var/tmp/wt-4608/.claude/worktrees/a/x.sh)' \
  'Read(//private/var/tmp/wt-4608/.claude/worktrees/a/**)' \
  'Bash(/srv/app/var/tmp/x.sh)' \
  'Bash(/var/tmpfiles/x.sh)'
offer
check "#4608 a worktree inside /var/tmp is one off, as a path into a temp folder" "$(has_re '^  rule 1 \(Bash[^)]*\): one off: a path into dist or a temp folder$')"
check "#4608 a worktree inside /private/var/tmp is one off, as a path into a temp folder" "$(has_re '^  rule 2 \(Read[^)]*\): one off: a path into dist or a temp folder$')"
check "#4608 a project's own var/tmp is not the system's temp folder" "$(lacks 'rule 3 ' 'rule 3')"
check "#4608 a folder whose name only starts with tmp is not a temp folder" "$(lacks 'rule 4 ' 'rule 4')"

# --- each rule is named by its program and where its path starts (claude-config#4608) ---------------
# A rule named by number and kind alone cannot be recognized, so a pick removes a rule nobody saw. A
# path is shown only as far as it exists on this machine, which a key written where a path would go
# does not, and only as far as plain folder names go.
world named
LONG="long-folder-name-one/long-folder-name-two/long-folder-name-three/long-folder-name-four"
mkdir -p "$W/hm/Apps/repo/.claude/worktrees/fix-1/tools" "$P/src/app" "$W/hm/$LONG"
: > "$W/hm/Apps/repo/.claude/worktrees/fix-1/tools/check.sh"
: > "$P/src/app/page.tsx"
: > "$W/hm/$LONG/e.log"
fixture 'Bash(git status)' \
  'Bash(bash ~/Apps/repo/.claude/worktrees/fix-1/tools/check.sh --fast)' \
  'Bash(grep -n "handleSubmit" src/app/page.tsx)' \
  "Bash(cat ~/$LONG/e.log)"
offer
check "#4608 named: the list names the program and the path" "$(has 'rule 2 (Bash bash ~/Apps/repo/.claude/worktrees/fix-1/tools/check.sh): one off: literal arguments')"
check "#4608 named: the option names the program and the path" "$(has '"Remove rule 2 (Bash bash ~/Apps/repo/.claude/worktrees/fix-1/tools/check.sh)"')"
check "#4608 named: a path inside the project" "$(has '"Remove rule 3 (Bash grep src/app/page.tsx)"')"
check "#4608 named: a quoted argument is still never printed" "$(lacks 'handleSubmit' 'the quoted text of rule 3')"
check "#4608 named: a long path is cut to its start" "$(has '"Remove rule 4 (Bash cat ~/long-folder-name-one/long-folder-name-two/...)"')"
check "#4608 named: the cut path's later folders are not printed" "$(lacks 'name-three' 'the third folder')"
check "#4608 named: the session is told to name the rules" "$(has 'as it is named below')"

# A path under the home folder is written from ~, so its start says which project it is in.
world namedhome
mkdir -p "$W/hm/Apps/repo/tools"
: > "$W/hm/Apps/repo/tools/check.sh"
fixture "Bash(bash $W/hm/Apps/repo/tools/check.sh --fast)"
offer
check "#4608 named: a path under the home folder is shown from ~" "$(has '"Remove rule 1 (Bash bash ~/Apps/repo/tools/check.sh)"')"

# A rule holding a key or token shows its program and nothing else, wherever the key sits.
world namedsecret
mkdir -p "$W/hm/Zebra"
fixture "Bash(curl -s -H \"Authorization: Bearer $FAKE_BEARER\" -o ~/Zebra/out.json https://api.example.test/v1/zones)" \
  "Bash(deploy ~/Zebra/site --token $FAKE_FLAG)"
offer
check "#4608 a rule holding a token: its option names the program only" "$(has '"Remove rule 1 (Bash curl)" (holds a key or token)')"
check "#4608 a rule holding a token: no path of it is printed" "$(lacks 'Zebra' 'a path from a rule holding a key')"
check "#4608 a rule holding a token: the bearer token is not printed" "$(lacks "$FAKE_BEARER" 'the bearer token')"
check "#4608 a rule holding a token: the flag token is not printed" "$(lacks "$FAKE_FLAG" 'the flag token')"
check "#4608 a rule holding a token: the record holds no secret" "$(no_secret_under "$W/hm")"

# A value in a shape the redactor has no rule for, written where a path would go, is not a path: no
# folder of that name exists, so it is not printed. Both values are invented.
FAKE_SLASHED="/Qm9ndXNLZXlOb3RSZWFs/c2VjcmV0VmFsdWU"
FAKE_RELATIVE="Qm9ndXNLZXk/c2VjcmV0VmFsdWU"
world namedunknown
fixture "Bash(mytool put $FAKE_SLASHED)" "Bash(mytool put $FAKE_RELATIVE)"
offer
check "#4608 an unknown shape: the redactor has no rule for it, so the path rule alone is tested" "$(lacks 'holds a key or token' 'a key or token flag')"
check "#4608 an unknown shape after a slash: flagged, named by its program only" "$(has '"Remove rule 1 (Bash mytool)"')"
check "#4608 an unknown shape with a slash inside: named by its program only" "$(has '"Remove rule 2 (Bash mytool)"')"
check "#4608 an unknown shape after a slash: not printed" "$(lacks 'Qm9ndXNLZXlOb3RSZWFs' 'the invented value')"
check "#4608 an unknown shape with a slash inside: not printed" "$(lacks 'Qm9ndXNLZXk' 'the invented value')"

# The name itself goes through the one redactor too. This stand in changes the name of rule 1 and
# leaves the rule alone, so the path must go and the rule is not said to hold a key. Rule 2 is the
# control: the same stand in leaves its name alone.
world nameredacted
mkdir -p "$W/hm/logs" "$W/hm/bin"
: > "$W/hm/logs/x.log"; : > "$W/hm/logs/y.log"; : > "$W/hm/bin/zed"
cat > "$W/redactor.sh" <<'EOF'
ar_redact(){ sed -e 's#^Bash cat ~/logs/x.log$#[REDACTED]#' -e 's#^Bash zed.*$#[REDACTED]#'; }
EOF
fixture 'Bash(cat ~/logs/x.log)' 'Bash(cat ~/logs/y.log)' 'Bash(~/bin/zed --port 12345)'
offer LOCAL_ALLOW_REVIEW_COMMON="$W/redactor.sh"
check "#4608 a name the redactor would change loses its path" "$(has '"Remove rule 1 (Bash cat)" (one off')"
check "#4608 a name the redactor would change: the path is not printed" "$(lacks 'x.log' 'the path')"
check "#4608 a name the redactor leaves alone keeps its path" "$(has '"Remove rule 2 (Bash cat ~/logs/y.log)"')"
check "#4608 a program name the redactor would change is not shown either" "$(has '"Remove rule 3 (Bash)" (one off')"

# --- nothing is shown but a program name or a path already on disk (claude-config#4608) --------------
# Every part of a shown path exists on this machine. A part that does not, and everything after it,
# is "...", so a name that is only text in a rule (a repository in an API path, a key where a folder
# would be) is never printed. Rule 1 is the control: the same shape, on disk, is shown whole.
world ondisk
mkdir -p "$W/hm/Shared/made" "$W/hm/Clients/AcmeHoldings" "$P/repos"
: > "$W/hm/Shared/made/out.log"; : > "$W/hm/Clients/AcmeHoldings/contract-terms.pdf"
fixture 'Bash(cat ~/Shared/made/out.log)' \
  'Bash(cat ~/Shared/never-made-4608/second.log)' \
  'Bash(gh api repos/ExampleOrg/private-repo-name/issues)' \
  'Bash(cat ~/Clients/AcmeHoldings/contract-terms.pdf)'
offer
check "#4608 on disk: a path that exists is shown whole" "$(has 'rule 1 (Bash cat ~/Shared/made/out.log): ')"
check "#4608 on disk: a later part that does not exist is not shown" "$(has 'rule 2 (Bash cat ~/Shared/...): ')"
check "#4608 on disk: nor is anything after it" "$(lacks 'second.log' 'a name after the missing part')"
check "#4608 on disk: an API path whose first name is a folder of the project shows that folder only" "$(has 'rule 3 (Bash gh repos/...): ')"
check "#4608 on disk: the organization in the API path is not printed" "$(lacks 'ExampleOrg' 'the organization')"
check "#4608 on disk: the repository in the API path is not printed" "$(lacks 'private-repo-name' 'the repository')"
check "#4608 on disk: a client folder that exists still shows" "$(has 'rule 4 (Bash cat ~/Clients/AcmeHoldings/contract-terms.pdf): ')"

# A part holding an @, a long run of hex or a long run of mixed letters and digits is "[hidden]"
# wherever it sits in the path, and so is a part over 32 characters, while the parts after it that
# exist still show. Each folder here exists, so only the shape test hides it. More than three
# flagged rules put the picker in groups, where the names are on the rules' lines.
HEXNAME="0123456789abcdef0123456789abcdef"
MIXNAME="Qm9ndXNLZXlOb3RSZWFs"
HEX16="fedcba9876543210"
HEX15="fedcba987654321"
MAILNAME="GoogleDrive-ab@examplecorp.com"
N32="folder-name-exactly-thirty-two-c"
N33="folder-name-exactly-thirty-threes"
check "fixture: the 32 character name is 32 characters" "$([ "${#N32}" -eq 32 ] && echo ok || echo "${#N32}")"
check "fixture: the 33 character name is 33 characters" "$([ "${#N33}" -eq 33 ] && echo ok || echo "${#N33}")"
world placeholders
mkdir -p "$W/hm/Shared/$HEXNAME" "$W/hm/Shared/$MIXNAME" "$W/hm/Shared/$N32" "$W/hm/Shared/$N33" \
  "$W/hm/Library/CloudStorage/$MAILNAME/My Drive/x" "$P/$HEXNAME" "$W/hm/Shared/$HEX16" "$W/hm/Shared/$HEX15"
: > "$W/hm/Shared/$HEXNAME/one.log"; : > "$W/hm/Shared/$MIXNAME/two.log"
: > "$W/hm/Shared/$N32/three.log"; : > "$W/hm/Shared/$N33/four.log"; : > "$P/$HEXNAME/five.log"
: > "$W/hm/Shared/$HEX16/six.log"; : > "$W/hm/Shared/$HEX15/seven.log"
fixture "Bash(cat ~/Shared/$HEXNAME/one.log)" \
  "Bash(ls ~/Library/CloudStorage/$MAILNAME/My Drive/x)" \
  "Bash(cat ~/Shared/$MIXNAME/two.log)" \
  "Bash(cat ~/Shared/$N32/three.log)" \
  "Bash(cat ~/Shared/$N33/four.log)" \
  "Bash(cat $HEXNAME/five.log)" \
  "Bash(cat ~/Shared/$HEX16/six.log)" \
  "Bash(cat ~/Shared/$HEX15/seven.log)"
offer
check "#4608 hidden: a folder named by 16 hex digits, too short for the mixed run test" "$(has 'rule 7 (Bash cat ~/Shared/[hidden]/six.log): ')"
check "#4608 hidden: a folder named by 15 hex digits is short enough to show" "$(has "rule 8 (Bash cat ~/Shared/$HEX15/seven.log): ")"
check "#4608 hidden: more than three flagged rules are offered in groups" "$(has 'Picker, single select')"
check "#4608 hidden: in groups each rule's line still names it" "$(has 'rule 4 (Bash cat ~/Shared/folder-name-exactly-thirty-two-c/three.log): ')"
check "#4608 hidden: a folder named by a long run of hex" "$(has 'rule 1 (Bash cat ~/Shared/[hidden]/one.log): ')"
check "#4608 hidden: the hex name is not printed" "$(lacks "$HEXNAME" 'the hex name')"
check "#4608 hidden: a folder named for an address, and the part after it that is not on disk" "$(has 'rule 2 (Bash ls ~/Library/CloudStorage/[hidden]/...): ')"
check "#4608 hidden: the address is not printed" "$(lacks 'examplecorp' 'the address')"
check "#4608 hidden: a folder named by a long run of mixed letters and digits" "$(has 'rule 3 (Bash cat ~/Shared/[hidden]/two.log): ')"
check "#4608 hidden: the mixed name is not printed" "$(lacks "$MIXNAME" 'the mixed name')"
check "#4608 hidden: a 33 character name" "$(has 'rule 5 (Bash cat ~/Shared/[hidden]/four.log): ')"
check "#4608 hidden: the 33 character name is not printed" "$(lacks "$N33" 'the 33 character name')"
check "#4608 hidden: the first part of a path too" "$(has 'rule 6 (Bash cat [hidden]/five.log): ')"
check "#4608 hidden: the session is told what the placeholder stands for" "$(has '[hidden] stands for')"

# The program name passes the same tests: a first word with a slash is a program only where that
# path exists, so the last part of a URL is never printed as one, and a name of the hidden shapes is
# not shown. Rules 2 and 5 are the controls: a program that exists is named.
world program
mkdir -p "$W/hm/bin" "$P/scripts"
: > "$W/hm/bin/mytool"; : > "$P/scripts/check.sh"
fixture 'Bash(https://hooks.example.test/services/T0/B0/inventedhooktokenvalue --data 12345)' \
  'Bash(~/bin/mytool --port 12345)' \
  'Bash(/no-such-folder-4608/place/tool.sh --port 12345)' \
  'Bash(0123456789abcdef0123 --port 12345)' \
  'Bash(./scripts/check.sh --port 12345)' \
  'Qm9ndXNLZXlOb3RSZWFsQm9n(//tmp/no-such-folder-4608/x)'
offer
check "#4608 program: a rule starting with a URL is named by its tool alone" "$(has 'rule 1 (Bash): ')"
check "#4608 program: the last part of the URL is not printed" "$(lacks 'inventedhooktokenvalue' 'the last part of the URL')"
check "#4608 program: a program at a path that exists is named" "$(has 'rule 2 (Bash mytool ~/bin/mytool): ')"
check "#4608 program: a program at a path that does not exist is not named" "$(has 'rule 3 (Bash): ')"
check "#4608 program: its file name is not printed" "$(lacks 'tool.sh' 'the file name')"
check "#4608 program: a first word of a hidden shape is not named" "$(has 'rule 4 (Bash): ')"
check "#4608 program: the first word of a hidden shape is not printed" "$(lacks '0123456789abcdef0123' 'the first word')"
check "#4608 program: a script inside the project is named" "$(has 'rule 5 (Bash check.sh ./scripts/check.sh): ')"
check "#4608 program: a tool name of a hidden shape is not printed" "$(lacks 'Qm9ndXNLZXlOb3RSZWFsQm9n' 'the tool name')"
check "#4608 program: that rule is still listed" "$(has 'rule 6 (rule //tmp/...): ')"

# A word holding = is an assignment or an option's value, never shown as a path, even where a
# folder of that very name exists, as FOO=secret does here. Rule 2 is the control: the folders
# written without = are shown, so only the = keeps them out.
world equalswords
mkdir -p "$P/FOO=secret/abc" "$P/secret/abc" "$W/hm/Zebra/site" "$W/hm/Apps"
fixture 'Bash(FOO=secret/abc mytool --out=~/Zebra/site ~/Apps/)' 'Bash(mytool secret/abc ~/Zebra/site)'
offer
check "#4608 a word holding =: the path after the words holding = is the one shown" "$(has '"Remove rule 1 (Bash mytool ~/Apps)"')"
check "#4608 a word holding =: the same folder without = is shown" "$(has '"Remove rule 2 (Bash mytool secret/abc)"')"
check "#4608 a word holding =: an option's value is not printed" "$(lacks 'Zebra' 'the value of the option')"

# The program is read with quotes honored, and shown only where that reading is sure. A word inside
# a quoted value is not the program, so none is shown after an assignment holding a quote or an
# escape, after one with nothing behind its =, or when a quote before the program never closes. A
# first word holding = that is no assignment (a URL) is the program word itself, and not a plain
# one. Each word that must not show here is mytool, a program on the PATH, so only the reading
# keeps it out. Rules 5 and 6 are the controls: mytool as the program is named.
world quotedvalue
mkdir -p "$W/hm/Apps"
fixture 'Bash(NOTE="run mytool again later" kill 48213)' \
  'Bash(PASSPHRASE="correct horse battery staple" gpg --decrypt ~/Apps/)' \
  'Bash(TOKEN= mytool kill 48213)' \
  'Bash(https://hooks.example.test/x?key=abc mytool 12345)' \
  'Bash(MODE=fast mytool --port 12345)' \
  'Bash(mytool --name "never closed 12345)' \
  "Bash(NOTE='never closed mytool 12345)" \
  'Bash(NOTE=two\ mytool kill 48213)' \
  'Bash(-dashprog --port 12345)'
offer
check "#4608 quoted value: a word inside a quoted assignment is not the program" "$(has 'rule 1 (Bash): ')"
# The redactor reads a passphrase given to a PASS name as a key, so this rule is flagged for one and,
# like every rule flagged only for a key, shows no path.
check "#4608 quoted value: the review's passphrase rule is flagged for its key and shows no path" "$(has 'rule 2 (Bash): holds a key or token')"
check "#4608 quoted value: no word of the passphrase is printed" "$(lacks 'horse' 'a word of the quoted value')"
check "#4608 quoted value: no program after an assignment with nothing behind its =" "$(has 'rule 3 (Bash): ')"
check "#4608 quoted value: a URL holding = is the program word, so the word after it is not" "$(has 'rule 4 (Bash): ')"
check "#4608 quoted value: the program after a plain assignment is named" "$(has 'rule 5 (Bash mytool): ')"
check "#4608 quoted value: a quote left open after the program does not hide it" "$(has 'rule 6 (Bash mytool): ')"
check "#4608 quoted value: a quote left open before the program hides it" "$(has 'rule 7 (Bash): ')"
check "#4608 quoted value: a word inside an escaped value is not the program" "$(has 'rule 8 (Bash): ')"
check "#4608 quoted value: a first word starting with a dash is not a program, even one on the PATH" "$(has 'rule 9 (Bash): ')"

# A value holding $, a backtick or an opening bracket can run past the next space as a shell reads
# it, so the word after such an assignment may still be inside the value and is not the program. A
# value holding a separator names a second program inside the word, so the word after it is that
# program's argument. Each such word here is mytool, a program on the PATH, so only the reading
# keeps it out. A carriage return splits no word in a shell, so the value it sits in is one word
# and the program after it is the true one. An opening brace with no $ before it ends at the space
# like any other character (bash and zsh both run the word after NOTE=a{), so the word after it is
# the program and is named. Rules 6, 7 and 12 are the controls.
world substitution
fixture 'Bash(NOTE=$( mytool list ) kill 48213)' \
  'Bash(NOTE=`echo mytool list` kill 48213)' \
  'Bash(NOTE=${NOTE:- mytool list } kill 48213)' \
  'Bash(NOTE=( mytool list ) kill 48213)' \
  'Bash(NOTE=$[ mytool + 1 ] kill 48213)' \
  "Bash(NOTE=correct${CR}mytool kill 48213)" \
  'Bash(MODE=fast mytool --port 12345)' \
  'Bash(NOTE=x;echo mytool 48213)' \
  'Bash(NOTE=x|echo mytool 48213)' \
  'Bash(NOTE=x&&echo mytool 48213)' \
  'Bash(NOTE=x>echo mytool 48213)' \
  'Bash(NOTE=a{ mytool list }b kill 48213)'
offer
check "#4608 substitution: an opening brace alone ends at the space, so the program after it is named" "$(has 'rule 12 (Bash mytool): ')"
for n in 8 9 10 11; do
  check "#4608 substitution: rule $n, a value holding a separator ends the command, so the word after it is not named" "$(has "rule $n (Bash): ")"
done
check "#4608 substitution: a word inside an unquoted \$( ) is not the program" "$(has 'rule 1 (Bash): ')"
check "#4608 substitution: a word inside backticks is not the program" "$(has 'rule 2 (Bash): ')"
check "#4608 substitution: a word inside \${X:- } is not the program" "$(has 'rule 3 (Bash): ')"
check "#4608 substitution: a word inside an array is not the program" "$(has 'rule 4 (Bash): ')"
check "#4608 substitution: a word inside \$[ ] is not the program" "$(has 'rule 5 (Bash): ')"
check "#4608 substitution: a carriage return splits no word, so the program after the value is named" "$(has 'rule 6 (Bash kill): ')"
check "#4608 substitution: the program after a plain assignment is named" "$(has 'rule 7 (Bash mytool): ')"

# A bare first word is shown only when a folder on the PATH holds a file of that name, so a token
# run as a command is not printed; a shell builtin, an alias or a function shows as the tool alone.
# A name that is on the PATH still passes the tests a path part does. A PATH entry that is not a
# full path (an empty one stands for the folder the hook runs in) is not looked in. Rules 4 and 6
# are the controls.
check "fixture: the 32 character program name is 32 characters" "$([ "${#PROG32}" -eq 32 ] && echo ok || echo "${#PROG32}")"
check "fixture: the 33 character program name is 33 characters" "$([ "${#PROG33}" -eq 33 ] && echo ok || echo "${#PROG33}")"
world onpath
mkdir -p "$P/herebin"
: > "$P/herebin/hereprog"; : > "$P/cwdprog"
fixture 'Bash(JBSWY3DPEHPK3PXP 123456)' \
  'Bash(ab12cd34-ef56gh78-ij90kl12 --data 12345)' \
  'Bash(inventedpassphraseword and more words here 12345)' \
  'Bash(mytool --port 12345)' \
  'Bash(fedcba9876543210 --port 12345)' \
  "Bash($PROG32 --port 12345)" \
  "Bash($PROG33 --port 12345)" \
  'Bash(cwdprog --port 12345)' \
  'Bash(hereprog --port 12345)' \
  'Bash(. setup.sh 12345)'
offer PATH="$PATH:$BIN::herebin"
check "#4608 on the PATH: a lone dot is not a program, though every folder holds that name" "$(has 'rule 10 (Bash): ')"
check "#4608 on the PATH: a first word in the shape of a one time code seed is not printed" "$(lacks 'JBSWY3DPEHPK3PXP' 'the first word of rule 1')"
check "#4608 on the PATH: that rule is named by its tool alone" "$(has 'rule 1 (Bash): ')"
check "#4608 on the PATH: a first word of short runs between dashes is not printed" "$(lacks 'ab12cd34-ef56gh78-ij90kl12' 'the first word of rule 2')"
check "#4608 on the PATH: a first word that is one long plain word is not printed" "$(lacks 'inventedpassphraseword' 'the first word of rule 3')"
check "#4608 on the PATH: a program on the PATH is named" "$(has 'rule 4 (Bash mytool): ')"
check "#4608 on the PATH: a file on the PATH named in a hidden shape is not shown" "$(has 'rule 5 (Bash): ')"
check "#4608 on the PATH: a program of 32 characters is named" "$(has "rule 6 (Bash $PROG32): ")"
check "#4608 on the PATH: a program of 33 characters is not" "$(has 'rule 7 (Bash): ')"
check "#4608 on the PATH: an empty PATH entry is not looked in" "$(has 'rule 8 (Bash): ')"
check "#4608 on the PATH: a PATH entry that is not a full path is not looked in" "$(has 'rule 9 (Bash): ')"

# The name before the bracket of a rule that is not a Bash rule is never shown as typed: one of
# Claude Code's own tools shows as that tool, a name starting mcp__ as "an MCP tool", and anything
# else as "rule". The name is the whole text before the bracket, or the whole rule where there is
# no bracket, so no piece cut out of a longer word is shown either. Rules 9 to 13 are the controls.
world toolname
fixture 'JBSWY3DPEHPK3PXP(/tmp/no-such-folder-4608/x)' \
  'ab12cd34_ef56gh78_ij90kl12(/tmp/no-such-folder-4608/x)' \
  'hunter2secret(/tmp/no-such-folder-4608/x)' \
  'inventedpassphraseword /tmp/no-such-folder-4608/x' \
  'abcd1234-ef56gh78-secretpart(/tmp/no-such-folder-4608/x)' \
  'mcp__inventedserver__tool(/tmp/no-such-folder-4608/x)' \
  'mcp__invented-server__hunter2secret /tmp/no-such-folder-4608/x' \
  'read(/tmp/no-such-folder-4608/x)' \
  'Read(/tmp/no-such-folder-4608/x)' \
  'Edit(/tmp/no-such-folder-4608/x)' \
  'Write(/tmp/no-such-folder-4608/x)' \
  'WebFetch(/tmp/no-such-folder-4608/x)' \
  'NotebookEdit(/tmp/no-such-folder-4608/x)' \
  'Read /tmp/no-such-folder-4608/x' \
  'Readhunter2secret(/tmp/no-such-folder-4608/x)'
offer
check "#4608 tool name: a typed name in the shape of a one time code seed is not printed" "$(lacks 'JBSWY3DPEHPK3PXP' 'the typed name of rule 1')"
check "#4608 tool name: that rule is still listed, as a rule" "$(has 'rule 1 (rule /tmp/...): ')"
check "#4608 tool name: a typed name of short runs between underscores is not printed" "$(lacks 'ab12cd34_ef56gh78_ij90kl12' 'the typed name of rule 2')"
check "#4608 tool name: that rule is listed as a rule" "$(has 'rule 2 (rule /tmp/...): ')"
check "#4608 tool name: a typed name that is a plain short word is not printed" "$(lacks 'hunter2secret' 'the typed name of rule 3, 7 or 15')"
check "#4608 tool name: that rule is listed as a rule" "$(has 'rule 3 (rule /tmp/...): ')"
check "#4608 tool name: a bare word with no bracket is not printed" "$(lacks 'inventedpassphraseword' 'the bare word of rule 4')"
check "#4608 tool name: a rule with no bracket is listed as a rule" "$(has 'rule 4 (rule): ')"
check "#4608 tool name: no piece of a typed name holding dashes is printed" "$(lacks 'abcd1234' 'a piece of the typed name of rule 5')"
check "#4608 tool name: that rule is listed as a rule" "$(has 'rule 5 (rule): ')"
check "#4608 tool name: a name starting mcp__ shows as an MCP tool" "$(has 'rule 6 (an MCP tool /tmp/...): ')"
check "#4608 tool name: the server of an MCP rule is not printed" "$(lacks 'inventedserver' 'the server of rule 6')"
check "#4608 tool name: a name starting mcp__ with a dash and no bracket shows as an MCP tool" "$(has 'rule 7 (an MCP tool): ')"
check "#4608 tool name: nothing typed after mcp__ is printed" "$(lacks 'mcp__' 'a typed MCP name')"
check "#4608 tool name: a tool's name in another case is not on the list" "$(has 'rule 8 (rule /tmp/...): ')"
check "#4608 tool name: Read is shown" "$(has 'rule 9 (Read /tmp/...): ')"
check "#4608 tool name: Edit is shown" "$(has 'rule 10 (Edit /tmp/...): ')"
check "#4608 tool name: Write is shown" "$(has 'rule 11 (Write /tmp/...): ')"
check "#4608 tool name: WebFetch is shown" "$(has 'rule 12 (WebFetch /tmp/...): ')"
check "#4608 tool name: another of Claude Code's own tools is shown" "$(has 'rule 13 (NotebookEdit /tmp/...): ')"
check "#4608 tool name: a tool's name before a space is not the whole name" "$(has 'rule 14 (rule): ')"
check "#4608 tool name: a typed name that only starts with a tool's name is a rule" "$(has 'rule 15 (rule /tmp/...): ')"
check "#4608 tool name: every rule of the fixture is offered" "$(has '15 are flagged:')"

# The list a tool's name is shown from is written out in the module, because the installed hook
# cannot read the repository's own record of Claude Code's tools. In a checkout that record is
# there, so every tool it declares must be on the list, or a tool a later build adds reads "rule"
# with nothing to say so.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
TYPES="$REPO/tools/typescript/claude-code-types/claude-code-tools/index.d.ts"
if [ -n "$REPO" ] && [ -f "$TYPES" ]; then
  OUT="$(python3 -c '
import importlib.util, re, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("lar", sys.argv[1])
lar = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lar)
declared = set(re.findall(r"^    ([A-Za-z_][A-Za-z0-9_]*)\??: ", open(sys.argv[2], encoding="utf-8").read(), re.M))
missing = sorted(declared - lar.CLAUDE_CODE_TOOLS)
if not {"Read", "Bash", "WebFetch"} <= declared:
    print("the types file was not read as a list of tools: %d names found" % len(declared))
elif missing:
    print("declared and not listed: " + " ".join(missing))
else:
    print("ok")
' "$LIB" "$TYPES" 2>&1)"
  check "#4608 tool list: every tool the repository's types file declares is in CLAUDE_CODE_TOOLS" "$OUT"
else
  echo "SUITE-PART-UNMEASURED the tool list against the types file: $TYPES is not there, as in an installed copy"
fi

# Looking names up has a time limit, so a disk that does not answer cannot hold the session start.
# Past it nothing more is looked up, the rules are named by what is already known, and that is said.
# The loop below is the control: a limit the timer cannot take falls back to the default, and the
# same rule is then named whole.
world lookuplimit
mkdir -p "$W/hm/Apps"
fixture 'Bash(mytool ~/Apps/)'
offer LOCAL_ALLOW_LOOKUP_SECONDS=0
check "#4608 no time to look up: the rule is named by its tool alone" "$(has '"Remove rule 1 (Bash)"')"
check "#4608 no time to look up: says names were not looked up" "$(has 'were not looked up')"
# A limit that is not a number the timer takes is not used, and the sweep does not end on it.
for limit in nan inf -inf 1e300; do
  world "limit$limit"
  mkdir -p "$W/hm/Apps"
  fixture 'Bash(mytool ~/Apps/)'
  offer LOCAL_ALLOW_LOOKUP_SECONDS="$limit"
  check "#4608 a lookup limit of $limit: the rule is still named whole" "$(has '"Remove rule 1 (Bash mytool ~/Apps)"')"
  check "#4608 a lookup limit of $limit: nothing is said about lookups cut short" "$(lacks 'were not looked up' 'the cut short line')"
done
# A lookup that hangs is broken off at the limit. The stand in sleeps where a dead disk would block.
IFS= read -r -d '' prog <<'PY' || true
import importlib.util, os, sys, time
spec = importlib.util.spec_from_file_location("lar", sys.argv[1])
lar = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lar)
def stuck(path):
    time.sleep(8)
    return True
os.path.lexists = stuck
sys.path.insert(0, sys.argv[2])
import wall_yardstick as wy
began = wy.begin("hung-lookup")
with lar.Lookups(0.2) as look:
    first, second = look("/a"), look("/b")
with open(sys.argv[3], "a") as note:
    quick, said = wy.within(began, 1, fault=8, what="#4608 a hung lookup broken off at its limit", err=note)
print("first=%s second=%s gave_up=%s quick=%s" % (first, second, look.gave_up, quick) + ("" if quick else ": " + said))
PY
OUT="$(python3 -B -c "$prog" "$LIB" "$DIR/lib" "$W/hung-lookup.note" </dev/null 2>&1)"
cat "$W/hung-lookup.note" >&2 2>/dev/null
check "#4608 a lookup that hangs is broken off, and nothing is looked up after it" "$([ "$OUT" = "first=False second=False gave_up=True quick=True" ] && echo ok || echo "got: ${OUT:0:300}")"

# The record is written whatever it holds: an entry UTF-8 cannot encode is written replaced, never
# raised, so a start cannot end on its own record.
mkdir -p "$W/record-bytes"
IFS= read -r -d '' prog <<'PY' || true
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("lar", sys.argv[1])
lar = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lar)
os.environ["LOCAL_ALLOW_STATE_DIR"] = sys.argv[2]
why = lar.write_record("/nowhere/settings.local.json", {"ab12\udcff"}, set(), set())
_, path = lar.state_path("/nowhere/settings.local.json")
print("why=%s written=%s" % (why, os.path.isfile(path)))
PY
OUT="$(python3 -B -c "$prog" "$LIB" "$W/record-bytes" </dev/null 2>&1)"
check "#4608 a record entry UTF-8 cannot encode is written, not raised" "$([ "$OUT" = "why=None written=True" ] && echo ok || echo "got: ${OUT:0:300}")"

# Only a rule that can be in an offer is named, so a start with nothing to offer looks no path up:
# that is every start but the rare one that offers. The sweep is run in process with the lookup
# counted. The second run is the control: a start that offers does look paths up.
count_lookups(){ # -> OUT, how many paths one new session looked up and how much it said
  IFS= read -r -d '' prog <<'PY' || true
import contextlib, importlib.util, io, os, sys
spec = importlib.util.spec_from_file_location("lar", sys.argv[1])
lar = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lar)
asked, real = [], os.path.lexists
def counting(path):
    asked.append(path)
    return real(path)
os.path.lexists = counting
sys.stdin = io.TextIOWrapper(io.BytesIO(b'{"hook_event_name":"SessionStart","source":"startup"}'))
said = io.StringIO()
with contextlib.redirect_stdout(said):
    lar.sweep(sys.argv[2], sys.argv[3], os.path.join(os.path.dirname(sys.argv[1]), "ai-review-common.sh"))
print("lookups=%s offered=%s" % ("some" if asked else "none", "yes" if "Remove rule" in said.getvalue() else "no"))
PY
  OUT="$(env HOME="$W/hm" CLAUDE_HOME="$W/hm/.claude" PATH="$PATH:$BIN" python3 -B -c "$prog" "$LIB" "$F" "$P" </dev/null 2>&1)"
}
world quietstart
mkdir -p "$W/hm/Apps"
fixture 'Bash(mytool ~/Apps/)'
offer
count_lookups
check "#4608 a start with nothing to offer looks no path up" "$([ "$OUT" = "lookups=none offered=no" ] && echo ok || echo "got: ${OUT:0:300}")"
add_rule 'Bash(mytool ~/Apps/ --fast)'
sweep
count_lookups
check "#4608 a start that offers does look paths up" "$([ "$OUT" = "lookups=some offered=yes" ] && echo ok || echo "got: ${OUT:0:300}")"

# A process id is a literal argument: kill 48213 matches one process, once. A plain word is not.
world pid
fixture 'Bash(kill 48213)' 'Bash(git status)'
offer
check "a process id: flagged as literal arguments" "$(has 'rule 1 (Bash kill): one off: literal arguments')"
check "a process id: the plain command beside it is not" "$(lacks 'rule 2 ' 'rule 2')"

# A detached headless run says nothing and records nothing, so the next real session still says it.
world detached
fixture 'Bash(grep -n "x" a/b.ts)'
sweep CLAUDE_DETACHED_RUN=1
check "detached: says nothing" "$([ -z "$OUT" ] && echo ok || echo "said: $OUT")"
check "detached: records nothing" "$([ -z "$(record_file)" ] && echo ok || echo "a record was written")"
offer
check "detached: the next real session is the first to see the rule" "$(OUT="$FIRST" lacks 'Remove' 'a removal option')"
check "detached: the real session after that says it" "$(has 'rule 1 (Bash grep): one off: literal arguments')"

# --- a file that cannot be judged says so, distinctly, and once -------------------------------------
world malformed
printf '{ "permissions": { "allow": [ "Bash(ls)", ] }\n' > "$F"
cp "$F" "$W/orig"
sweep
check "malformed: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC")"
check "malformed: says it could not be read as JSON" "$(has 'could not be read as JSON')"
check "malformed: is not changed" "$(same_file "$F" "$W/orig")"
sweep
check "malformed: says it once" "$([ -z "$OUT" ] && echo ok || echo "said: $OUT")"

# A file broken for a moment and then mended does not make its flagged rules new again.
world mended
fixture 'Bash(grep -n "x" a/b.ts)'
cp "$F" "$W/good"
offer
check "mended: the flagged rule is said first" "$(has 'rule 1 (Bash grep)')"
printf '{ "permissions": ' > "$F"
sweep
check "mended: the broken file is said" "$(has 'could not be read as JSON')"
cp "$W/good" "$F"
sweep
check "mended: the same flagged rule is not said again" "$([ -z "$OUT" ] && echo ok || echo "said: ${OUT:0:300}")"

world notalist
printf '{ "permissions": { "allow": "Bash(ls)" } }\n' > "$F"
sweep
check "allow not a list: says so" "$(has 'is not a list')"

if [ "$(id -u)" != 0 ]; then
  world unreadable
  fixture 'Bash(grep -n "x" a/b.ts)'
  chmod 000 "$F"
  sweep
  chmod 644 "$F"
  check "unreadable: says it could not be read" "$(has 'could not be read (')"
  check "unreadable: does not call it malformed" "$(lacks 'as JSON' 'the malformed message')"
else
  echo "SUITE-PART-UNMEASURED the unreadable file case: running as root, which reads a file with mode 000"
fi

# A token after a flag and a space, and a bare token of Cloudflare's shape, are keys too (#1585):
# Bidspoke's saved rules held exactly such a Cloudflare token. A commit id and a long plain name
# beside them are not.
world flagtokens
fixture "Bash(npx wrangler whoami --api-key $FAKE_FLAG)" \
  "Bash(printf %s $FAKE_CF | npx wrangler secret put CF_KEY)" \
  'Bash(git show 4dbee97a1c2e3f4a5b6c7d8e9f00112233445566:*)' \
  'Bash(npm run run_every_hook_against_its_own_suite_now:*)'
offer
check "a token after --api-key: flagged" "$(has 'rule 1 (Bash npx): holds a key or token')"
check "a bare Cloudflare shaped token: flagged" "$(has 'rule 2 (Bash printf): holds a key or token')"
check "a commit id: not flagged" "$(lacks 'rule 3 ' 'rule 3')"
check "a long plain name: not flagged" "$(lacks 'rule 4 ' 'rule 4')"
check "the flag token is not printed" "$(lacks "$FAKE_FLAG" 'the flag token')"
check "the Cloudflare shaped token is not printed" "$(lacks "$FAKE_CF" 'the Cloudflare token')"
check "flag tokens: the record holds no secret" "$(no_secret_under "$W/hm")"
# Two bare tokens one character apart are both redacted: the first one's match takes the separator,
# so a single pass would leave the second without the character it needs before it.
FAKE_CF2="SUHMuveiIpLdxVyy7bPBz6QJY7JWXZEBI4HMVTqY"
OUT="$(printf '%s %s,%s\n' "$FAKE_CF" "$FAKE_CF2" "$FAKE_CF" | bash -c '. "$1" && ar_redact' _ "$DIR/lib/ai-review-common.sh")"
check "three adjacent bare tokens: none is left" "$(lacks "$FAKE_CF2" 'the second token')"
check "three adjacent bare tokens: all three redacted" "$([ "$OUT" = '[REDACTED] [REDACTED],[REDACTED]' ] && echo ok || echo "got: $OUT")"
# The detector is the one redactor (lib/review-redact.sed, through ar_redact). Without it nothing can
# say whether a rule holds a key, and that is said rather than passed as clean.
world noredactor
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$W/lib" ai-review-common.sh >/dev/null \
  || check "#2204 ai-review-common.sh could be installed with what it sources" "the install refused"
fixture 'Bash(npm run test:*)'
sweep LOCAL_ALLOW_REVIEW_COMMON="$W/lib/ai-review-common.sh"
check "no redactor: says the keys could not be checked" "$(has 'could not check')"
sweep LOCAL_ALLOW_REVIEW_COMMON="$W/lib/ai-review-common.sh"
check "no redactor: says it again next session, since it is never recorded" "$(has 'could not check')"

# --- remove -------------------------------------------------------------------------------------------
# Hand formatted, with tabs, odd spacing, a key after the rules and a non ASCII escape, so any
# rewrite that re-serialises the file changes bytes this compares.
world remove
RULE2='Bash(grep -rn \"handleSubmit\" src/app/page.tsx)'
RULE4="Bash(curl -s -H \\\"Authorization: Bearer $FAKE_BEARER\\\" https://api.example.test/v1/zones)"
TAB="$(printf '\t')"
cat > "$F" <<EOF
{
${TAB}"permissions" : {
${TAB}${TAB}"allow":[
${TAB}${TAB}${TAB}"Bash(npm run test:*)",
${TAB}${TAB}${TAB}"$RULE2",
${TAB}${TAB}${TAB}"Bash(git status)",
${TAB}${TAB}${TAB}"$RULE4",
${TAB}${TAB}${TAB}"WebFetch(domain:example.test)"
${TAB}${TAB}],
${TAB}${TAB}"deny" : [ "Bash(rm -rf /)" ]
${TAB}},
${TAB}"enabledMcpjsonServers": ["café"],
${TAB}"note":   "kept   exactly"
}
EOF
cat > "$W/expected" <<EOF
{
${TAB}"permissions" : {
${TAB}${TAB}"allow":[
${TAB}${TAB}${TAB}"Bash(npm run test:*)",
${TAB}${TAB}${TAB}"Bash(git status)",
${TAB}${TAB}${TAB}"WebFetch(domain:example.test)"
${TAB}${TAB}],
${TAB}${TAB}"deny" : [ "Bash(rm -rf /)" ]
${TAB}},
${TAB}"enabledMcpjsonServers": ["café"],
${TAB}"note":   "kept   exactly"
}
EOF
cp "$F" "$W/orig"
chmod 640 "$F"
R2="2:$(fp 'Bash(grep -rn "handleSubmit" src/app/page.tsx)')"
R4="4:$(fp "Bash(curl -s -H \"Authorization: Bearer $FAKE_BEARER\" https://api.example.test/v1/zones)")"
remove "$R2,$R4"
check "remove: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "remove: only the picked rules go, every other byte stays" "$(same_file "$F" "$W/expected")"
check "remove: says which rules it removed" "$(has 'Removed rules 2, 4')"
check "remove: does not print the token" "$(lacks "$FAKE_BEARER" 'the bearer token')"
check "remove: keeps the file's mode" "$([ "$(mode_of "$F")" = 640 ] && echo ok || echo "mode is now $(mode_of "$F")")"
find "$W/backups" -type f > "$W/backups.list" 2>/dev/null
IFS= read -r bk < "$W/backups.list" || bk=""
check "remove: took a backup" "$([ -n "$bk" ] && echo ok || echo "no backup under $W/backups")"
[ -n "$bk" ] && check "remove: the backup is the original, byte for byte" "$(same_file "$bk" "$W/orig")"
[ -n "$bk" ] && check "remove: the backup is readable by its owner only" "$([ "$(mode_of "$bk")" = 600 ] && echo ok || echo "mode $(mode_of "$bk")")"
check "remove: names the backup and how to put it back" "$(has "$bk")"
check "remove: nothing was left beside the file" "$([ "$(ls -A "$P/.claude")" = settings.local.json ] && echo ok || echo "found: $(ls -A "$P/.claude" | tr '\n' ' ')")"

# Removing the last rules leaves an empty list, still with everything else exactly as it was.
remove "1:$(fp 'Bash(npm run test:*)'),2:$(fp 'Bash(git status)'),3:$(fp 'WebFetch(domain:example.test)')"
check "remove all: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
python3 - "$W/expected" "$W/expected-empty" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = s.index('"allow":[') + len('"allow":[')
b = s.index("]", a)
open(sys.argv[2], "w").write(s[:a] + s[b:])
PY
check "remove all: an empty list and nothing else changed" "$(same_file "$F" "$W/expected-empty")"

# A settings file that is a symlink stays one: the removal lands in the file it points at.
world symlink
mkdir -p "$W/shared"
fixture 'Bash(npm run test:*)' 'Bash(grep -n "x" a/b.ts)'
mv "$F" "$W/shared/settings.local.json"
ln -s "$W/shared/settings.local.json" "$F"
remove "2:$(fp 'Bash(grep -n "x" a/b.ts)')"
check "symlink: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "symlink: is still a symlink" "$([ -L "$F" ] && echo ok || echo "it was replaced by a regular file")"
check "symlink: the target lost the rule" "$(grep -q 'grep -n' "$W/shared/settings.local.json" && echo "the rule is still in the target" || echo ok)"

# The default backup folder is outside ~/.claude (the sync only keeps out names ending in .local.json).
world defaultbackup
fixture 'Bash(npm run test:*)' 'Bash(grep -n "x" a/b.ts)'
OUT="$(env -u LOCAL_ALLOW_BACKUP_DIR HOME="$W/hm" CLAUDE_HOME="$W/hm/.claude" \
  python3 "$LIB" remove --project "$P" --rules "2:$(fp 'Bash(grep -n "x" a/b.ts)')" 2>&1)"; RC=$?
check "default backup: exit 0" "$([ "$RC" -eq 0 ] && echo ok || echo "rc $RC: $OUT")"
check "default backup: lands in ~/.claude-allow-rule-backups" "$([ -n "$(find "$W/hm/.claude-allow-rule-backups" -type f 2>/dev/null)" ] && echo ok || echo "none there")"
check "default backup: nothing written under ~/.claude" "$([ -z "$(find "$W/hm/.claude" -type f 2>/dev/null)" ] && echo ok || echo "found $(find "$W/hm/.claude" -type f)")"

world backupinside
fixture 'Bash(grep -n "x" a/b.ts)'; cp "$F" "$W/orig"
remove "1:$(fp 'Bash(grep -n "x" a/b.ts)')" LOCAL_ALLOW_BACKUP_DIR="$W/hm/.claude/backups"
check "a backup folder inside ~/.claude: refused" "$([ "$RC" -ne 0 ] && echo ok || echo "it removed")"
check "a backup folder inside ~/.claude: says why" "$(has 'inside')"
check "a backup folder inside ~/.claude: file unchanged" "$(same_file "$F" "$W/orig")"

# --- removals that cannot be done change nothing ------------------------------------------------------
world stale
fixture 'Bash(npm run test:*)' 'Bash(grep -n "x" a/b.ts)'; cp "$F" "$W/orig"
remove "2:$(fp 'Bash(grep -n "y" a/b.ts)')"
check "a fingerprint not in the file: refused" "$([ "$RC" -ne 0 ] && echo ok || echo "rc 0")"
check "a fingerprint not in the file: says the file changed since the sweep" "$(has 'changed since')"
check "a fingerprint not in the file: unchanged" "$(same_file "$F" "$W/orig")"
check "a fingerprint not in the file: no backup taken" "$([ ! -e "$W/backups" ] && echo ok || echo "a backup was taken")"

world removemalformed
printf '{ "permissions": { "allow": [ "Bash(ls)", ] }\n' > "$F"; cp "$F" "$W/orig"
remove "1:$(fp 'Bash(ls)')"
check "remove on a malformed file: refused" "$([ "$RC" -ne 0 ] && echo ok || echo "rc 0")"
check "remove on a malformed file: says it could not be read as JSON" "$(has 'could not be read as JSON')"
check "remove on a malformed file: unchanged" "$(same_file "$F" "$W/orig")"

if [ "$(id -u)" != 0 ]; then
  world writefails
  fixture 'Bash(npm run test:*)' 'Bash(grep -n "x" a/b.ts)'; cp "$F" "$W/orig"
  chmod 555 "$P/.claude"
  remove "2:$(fp 'Bash(grep -n "x" a/b.ts)')"
  chmod 755 "$P/.claude"
  check "a write that fails: refused" "$([ "$RC" -ne 0 ] && echo ok || echo "rc 0")"
  check "a write that fails: says the file was not changed" "$(has 'not changed')"
  check "a write that fails: the original is untouched" "$(same_file "$F" "$W/orig")"
  check "a write that fails: names the backup" "$(has "$W/backups")"

  world backupfails
  fixture 'Bash(npm run test:*)' 'Bash(grep -n "x" a/b.ts)'; cp "$F" "$W/orig"
  mkdir -p "$W/backups"; chmod 555 "$W/backups"
  remove "2:$(fp 'Bash(grep -n "x" a/b.ts)')"
  chmod 755 "$W/backups"
  check "a backup that fails: refused" "$([ "$RC" -ne 0 ] && echo ok || echo "rc 0")"
  check "a backup that fails: says no backup, nothing removed" "$(has 'no backup')"
  check "a backup that fails: the original is untouched" "$(same_file "$F" "$W/orig")"
else
  echo "SUITE-PART-UNMEASURED the failed write and failed backup cases: running as root, which writes into a mode 555 folder"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
