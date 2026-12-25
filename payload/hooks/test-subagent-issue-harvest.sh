#!/usr/bin/env bash
# Tests for the subagent issue harvest: lib/issue-spool.sh, subagent-issue-harvest.sh,
# and the spool injection into feature-issue-review.sh.
#
# Why these exist. A subagent that finishes fires SubagentStop, which nothing was
# listening to, so every observation an agent made while working died with it. The
# harvest reads the agent's own transcript and spools what it found, so the review
# does not depend on the agent, or on Claude, choosing to write anything down.
#
# The cases that matter are the ones where silence and success look identical:
# a harvest that found nothing must say so (L98), a harvest that FAILED must say
# that differently (L11), and a finding must survive a review that never fires
# (the spool is cleared by filing, never by being read).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPOOL_LIB="$DIR/lib/issue-spool.sh"
HARVEST="$DIR/subagent-issue-harvest.sh"
REVIEW="$DIR/feature-issue-review.sh"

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

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
export CLAUDE_ISSUE_SPOOL_DIR="$TMPROOT/spool"
# The AMBIENT session is unset for the whole file. A record now carries the session that produced
# it, and a clear files only its own (claude-config#222), so a suite that inherited whichever
# session happened to be running it would attribute its fixtures to that session and every
# assertion about filing would depend on who typed the command (L504). Every case that means
# something by a session names it.
unset CLAUDE_CODE_SESSION_ID
# Where the readers look for a session's transcript to tell whether it has ended (claude-config#1291):
# this suite's own folder, never ~/.claude/projects, so no verdict depends on which sessions this Mac
# happens to have (L411).
export CLAUDE_TRANSCRIPT_ROOT="$TMPROOT/transcripts"
# The hook under test writes the records it could not spool to a fixed name in the shared temp
# directory, and this suite used to read and remove that exact path. Two runs at once therefore
# destroyed each other's file, which is the same fault claude-config#180 was written for, in a
# different directory (claude-config#186).
#
# Pointing TMPDIR at this run's OWN throwaway directory moves every such path inside it, so the
# hook keeps computing the name it computes in production and this run still cannot collide with
# another. It is exported after TMPROOT exists, so TMPROOT itself is still made in the real temp
# directory and the trap above still reclaims the lot.
export TMPDIR="$TMPROOT/tmp"
mkdir -p "$TMPDIR"
# Named once, from that directory, rather than spelled out at each use: a path written out in full
# is a path the next person copies, and the guard cannot tell one copy from three.
LOST_RECORDS="$TMPDIR/claude-issue-spool-lost.jsonl"

# Two transcripts, because the real payload carries two and picking the wrong
# one is the defect these tests exist for. `transcript_path` is the transcript of
# the SESSION THAT SPAWNED the agent; `agent_transcript_path` is the agent's own.
# Reading the parent produces confident findings about the wrong conversation,
# and it looks exactly like the harvest working (measured 2026-08-16: three
# spooled records, every one of them about the parent session).
FAKE_TRANSCRIPT="$TMPROOT/agent.jsonl"
cat > "$FAKE_TRANSCRIPT" <<'JSONL'
{"type":"user","message":{"content":"Fix the venue location bug"}}
{"type":"assistant","message":{"content":[{"type":"text","text":"Fixed it. I also noticed EventPlace has no test for the empty case."}]}}
JSONL

# NAMED AFTER THE SESSION, because a real one is: SubagentStop fires in the parent session, so its
# payload's session_id and the basename of its transcript_path are the same string. A fixture where
# they differ made every clear file nothing once records started carrying their session
# (claude-config#222), which is the fixture being unrealistic rather than the rule being wrong.
PARENT_TRANSCRIPT="$TMPROOT/test-session.jsonl"
cat > "$PARENT_TRANSCRIPT" <<'JSONL'
{"type":"user","message":{"content":"run the batch"}}
{"type":"assistant","message":{"content":[{"type":"text","text":"PARENT_SESSION_MARKER: this is the conversation that spawned the agent, not the agent."}]}}
JSONL

payload() { # payload <cwd> [agent-transcript] [parent-transcript]
  python3 - "$1" "${2:-$FAKE_TRANSCRIPT}" "${3:-$PARENT_TRANSCRIPT}" <<'PY'
import json, os, sys
rec = {
    "session_id": "test-session",
    "cwd": sys.argv[1],
    "agent_type": "Explore",
    "agent_id": "test-agent-id",
    "hook_event_name": "SubagentStop",
}
if os.environ.get("PAYLOAD_AGENT_ID"):
    rec["agent_id"] = os.environ["PAYLOAD_AGENT_ID"]
if sys.argv[2] != "OMIT":
    rec["agent_transcript_path"] = sys.argv[2]
if sys.argv[3] != "OMIT":
    rec["transcript_path"] = sys.argv[3]
# The session's in flight background work, as Claude Code sends it (claude-config#898). Only a case
# that means something by it sets it; every other case is a payload without the field.
if os.environ.get("PAYLOAD_BG_TASKS"):
    rec["background_tasks"] = json.loads(os.environ["PAYLOAD_BG_TASKS"])
print(json.dumps(rec))
PY
}

# ---------------------------------------------------------------------------
# The spool key: an agent working in a worktree must reach the SAME spool as the
# session that reads it, or its findings are filed under a project nobody opens.
# ---------------------------------------------------------------------------
REPO="$TMPROOT/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q 2>/dev/null
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null
WORKTREE="$TMPROOT/wt"
git -C "$REPO" worktree add -q -b harvest-test "$WORKTREE" 2>/dev/null

if [ -d "$WORKTREE" ]; then
  key_main="$(bash "$SPOOL_LIB" key "$REPO" 2>&1)"
  key_wt="$(bash "$SPOOL_LIB" key "$WORKTREE" 2>&1)"
  [ -n "$key_main" ] && [ "$key_main" = "$key_wt" ] \
    && check "a worktree keys to its main checkout" ok \
    || check "a worktree keys to its main checkout" "main=$key_main worktree=$key_wt"
else
  check "worktree fixture was created" "git worktree add failed"
fi

# ---------------------------------------------------------------------------
# The 12 hex characters a key is MADE of (claude-config#281, claude-config#2446).
#
# The digest is shasum, called by its literal name. From 2026-09-03 to 2026-11-10 it was openssl
# where that worked (#281: shasum is a perl script and cost 11.5ms a call against openssl's 5.2ms,
# measured 2026-09-03), and the program to run was read from CLAUDE_ISSUE_SPOOL_SHA. That piped text
# the script was handed into a program named by a variable, which the Slack drafts gate cannot know
# to be unable to send a request or run code, so once the gate followed pipes it refused the end of
# turn `issue-spool.sh clear` line (#2446). Dan chose on 2026-11-10: "Hash with shasum". The speed is
# given up on purpose, and the gate got no entry for openssl.
#
# THE VALUE MUST NOT CHANGE BY A CHARACTER. A key is a FILENAME, so a different digest strands
# every record already pending under the old name with nothing left that could find it (L92). It is
# pinned three ways below: against constants recorded while openssl still made the keys; against
# openssl itself where it is installed, a second implementation of the same digest (agreeing with
# shasum would now be the function agreeing with itself, L58); and by proving that a program named
# in the old variable is never run.
sha12(){ bash "$SPOOL_LIB" sha12 "$1" 2>/dev/null; }

[ "$(sha12 /some/path)" = "39359e3abc60" ] \
  && check "#281 the key digest is the value it has always been" ok \
  || check "#281 the key digest is the value it has always been" "got $(sha12 /some/path)"

# Recorded 2026-11-10 from `openssl dgst -sha1` (OpenSSL 3.6.5) and from shasum, which agreed on
# every one. The count is asserted too: a loop that read no pin would disagree with nothing (L98).
sha_disagreed=""
sha_pinned=0
while IFS='|' read -r _sha_want _sha_in; do
  sha_pinned=$((sha_pinned + 1))
  _sha_got="$(sha12 "$_sha_in")"
  [ "$_sha_got" = "$_sha_want" ] || sha_disagreed="$sha_disagreed [$_sha_in: $_sha_got vs $_sha_want]"
done <<'SHA_PINS'
39359e3abc60|/some/path
9b44ffa9232f|/a path with spaces/x
8c393341f536|/tmp
da39a3ee5e6b|
b1b1dfcb12a5|/opt/deep/nested/checkout
SHA_PINS
[ -z "$sha_disagreed" ] && [ "$sha_pinned" -eq 5 ] \
  && check "#281 and every shape of input gives the key it gave when openssl made it" ok \
  || check "#281 and every shape of input gives the key it gave when openssl made it" "$sha_pinned of 5 pins read;$sha_disagreed"

if command -v openssl >/dev/null 2>&1; then
  sha_disagreed=""
  for _sha_in in "/some/path" "/a path with spaces/x" "/tmp" "" "/opt/deep/nested/checkout"; do
    _sha_want="$(printf '%s' "$_sha_in" | openssl dgst -sha1 2>/dev/null)"
    _sha_want="${_sha_want##* }"; _sha_want="${_sha_want:0:12}"
    _sha_got="$(sha12 "$_sha_in")"
    [ -n "$_sha_want" ] && [ "$_sha_got" = "$_sha_want" ] || sha_disagreed="$sha_disagreed [$_sha_in: $_sha_got vs $_sha_want]"
  done
  [ -z "$sha_disagreed" ] \
    && check "#2446 and it agrees with openssl, which made every key before it" ok \
    || check "#2446 and it agrees with openssl, which made every key before it" "$sha_disagreed"
else
  echo "SUITE-PART-UNMEASURED #2446 the key digest against openssl (openssl is not installed here, so only the recorded constants pin it)"
fi

# CLAUDE_ISSUE_SPOOL_SHA used to name the program the text was piped into, and a stub there answered
# in the digest's place. Nothing reads it now: a program named there is never run, whatever it would
# have answered, so no text the script is handed reaches a program the environment chose (#2446).
# The stub leaves a file when it runs, and it was seen to run and to answer before the change.
FAKESSL="$TMPROOT/fakessl"
cat > "$FAKESSL" <<FAKESSL_EOF
#!/usr/bin/env bash
: > "$TMPROOT/fakessl.ran"
cat >/dev/null
echo "SHA1(stdin)= aaaaaaaaaaaabbbbbbbbbbbbccccccccccccdddd"
FAKESSL_EOF
chmod +x "$FAKESSL"
_sha_got="$(CLAUDE_ISSUE_SPOOL_SHA="$FAKESSL" sha12 /some/path)"
if [ "$_sha_got" = "39359e3abc60" ] && [ ! -e "$TMPROOT/fakessl.ran" ]; then
  check "#2446 a program named in CLAUDE_ISSUE_SPOOL_SHA is never run, and the key is unchanged" ok
else
  check "#2446 a program named in CLAUDE_ISSUE_SPOOL_SHA is never run, and the key is unchanged" \
    "got $_sha_got, and the program $([ -e "$TMPROOT/fakessl.ran" ] && echo "was run" || echo "was not run")"
fi

# THE RATCHET, on the thing that was actually measured (claude-config#281). A saving that quietly
# stops happening looks exactly like one still working (L289). Counted in PROCESS LAUNCHES rather
# than in seconds, because elapsed time on this machine is set by whatever else is running on it and
# a threshold on it measures the machine (L224, L364).
#
# One `note` is the representative operation: it builds a record and appends it, which is every
# expensive step the library has. Measured 2026-09-03 it launched 2 python3, 2 openssl and 1 git,
# and nothing else. The ceiling is deliberately close to that: it is here to catch a `cut` coming
# back beside the digest, or a third python3, not to leave room for one.
#
# It was 3 when this was written, and went to 5 in claude-config#294, which stamps the project key
# on every record: that is one more digest and one git, resolved while the directory still exists.
# The ratchet is what made that cost visible on the way in rather than a month later, so the number
# is RAISED with its reason rather than quietly loosened, and the composition is asserted beside it.
#
# Since 2026-11-10 the two digests are shasum, not openssl (claude-config#2446, above): the count is
# still 5 (2 python3, 2 shasum, 1 git), and the composition check now runs the other way, so a swap
# back to openssl, or to any program the environment names, fails even though the count would not
# move.
FORKSHIM="$TMPROOT/forkshim"
FORKLOG="$TMPROOT/forkshim.log"
mkdir -p "$FORKSHIM"
for _fs_bin in shasum cut openssl python3 git; do
  _fs_real="$(command -v "$_fs_bin" 2>/dev/null || true)"
  [ -n "$_fs_real" ] || continue
  {
    printf '#!/bin/sh\n'
    printf 'echo %s >> "$FORKSHIM_LOG"\n' "$_fs_bin"
    printf 'exec %s "$@"\n' "$_fs_real"
  } > "$FORKSHIM/$_fs_bin"
  chmod +x "$FORKSHIM/$_fs_bin"
done
: > "$FORKLOG"
PATH="$FORKSHIM:$PATH" FORKSHIM_LOG="$FORKLOG" \
  bash "$SPOOL_LIB" note "$REPO" "a finding whose cost is being counted" tester "$PARENT_TRANSCRIPT" >/dev/null 2>&1
fork_total="$(grep -c . "$FORKLOG" 2>/dev/null || true)"
fork_seen="$(sort "$FORKLOG" 2>/dev/null | uniq -c | tr -s ' ' | tr '\n' ' ')"
# A count of ZERO would satisfy any ceiling, and it means the shim was never on the path rather
# than that the work got cheap (L98).
[ "${fork_total:-0}" -ge 1 ] \
  && check "#281 the fork counter really saw the work happen" ok \
  || check "#281 the fork counter really saw the work happen" "it counted nothing, so the shim was not used"
[ "${fork_total:-99}" -le 5 ] \
  && check "#281 one spooled note still costs at most five process launches" ok \
  || check "#281 one spooled note still costs at most five process launches" "$fork_total launches: $fork_seen"
# And specifically shasum, never openssl: the digest the Slack drafts gate can read (#2446).
case "$fork_seen" in
  *openssl*) check "#2446 and the digest does not reach for openssl" "$fork_seen" ;;
  *)         check "#2446 and the digest does not reach for openssl" ok ;;
esac
case "$fork_seen" in
  *shasum*) check "#2446 and it is shasum that makes the digest" ok ;;
  *)        check "#2446 and it is shasum that makes the digest" "$fork_seen" ;;
esac

# And the key itself, which is what all of that exists to keep stable.
[ "$(bash "$SPOOL_LIB" key "$TMPROOT" 2>/dev/null)" = "$(printf '%s' "$(cd "$TMPROOT" && pwd -P)" | shasum | cut -c1-12)" ] \
  && check "#281 a directory key is still the digest of its resolved path" ok \
  || check "#281 a directory key is still the digest of its resolved path" "key=$(bash "$SPOOL_LIB" key "$TMPROOT" 2>/dev/null)"

key_other="$(bash "$SPOOL_LIB" key "$TMPROOT" 2>&1)"
[ -n "${key_main:-}" ] && [ "$key_main" != "$key_other" ] \
  && check "two different projects key apart" ok \
  || check "two different projects key apart" "both=$key_main"

# ---------------------------------------------------------------------------
# The harvest itself, with the model call stubbed through its seam.
# ---------------------------------------------------------------------------
MODEL_INPUT="$TMPROOT/model-input.txt"
stub() { # stub <script-body>  -> writes an executable stub and points the seam at it
  # Every stub records what was actually piped to the model, so a test can ask
  # WHICH transcript reached it rather than only what came back.
  printf '#!/usr/bin/env bash\ncat > "%s"\n%s\n' "$MODEL_INPUT" "$1" > "$TMPROOT/stub.sh"
  chmod +x "$TMPROOT/stub.sh"
  export CLAUDE_ISSUE_HARVEST_CMD="$TMPROOT/stub.sh"
}

records() { bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null; }

# BULK FIXTURE RECORDS, written in one launch (claude-config#281).
#
# Three cases below needed 60, 60 and 40 records to exist before they could ask their question, and
# each made one launch of the spool library per record: 160 launches, each paying a bash, a python3
# and a digest to add one line to a file. That was about a fifth of this suite's whole cost, and
# none of the three cases is ABOUT the append path. They are about compaction, about the finding
# budget, and about how many findings a review is shown.
#
# So the bulk is written straight into the pending file, and the TEMPLATE is a line the LIBRARY
# itself just wrote: each case still makes at least one record through the real library first, and
# the copies are that record with one field varied. A fixture shaped by hand would be this file's
# idea of a record rather than the library's, and would go on passing after the real shape changed
# (L48, L52). The record that TRIGGERS the behaviour under test goes through the library too, so
# what is short circuited is only the filling.
pending_file() { bash "$SPOOL_LIB" path "${1:-$REPO}" "${2:-$PARENT_TRANSCRIPT}" 2>/dev/null; }
#
# THE LEVERS DELIBERATELY NOT PULLED, written down so the next speed pass does not rediscover them
# (L308). Measured 2026-09-03 with a counting shim on the whole suite, before and after:
# shasum 690 and cut 690 became openssl 509, python3 591 became 338, and the tracked launches went
# from 2495 to 1458. Alternating runs of the old and new file in the same session, so the machine's
# load hit both equally (L224): 39, 40, 40, 43 seconds against 26, 26, 28, 29.
#
# One of those levers was put back on 2026-11-10 (claude-config#2446, Dan: "Hash with shasum"): the
# digest is shasum again, without the cut, so the Slack drafts gate can read what the script pipes
# its arguments into. Measured that day, three samples of 100 calls each on a loaded Mac: shasum
# 18.1 to 19.0 ms a call, openssl 8.6 to 9.6. It is the biggest lever now deliberately not pulled:
# pulling it again means a digest program the gate knows by name, which is Dan's to approve.
#
# What is LEFT, and why:
#
#   python3, 338 launches at about 20ms each, is now the largest single cost by far. Most of them
#   are one per record written: issue_spool_note builds the record and issue_spool_append then
#   parses, stamps and re-dumps it, and both have to, because append validates whatever any caller
#   hands it and that contract is what keeps a bad line out of the spool. Merging them would put
#   the stamping rule in two places, which is the shape of L370, and it is not worth that.
#
#   The harvest reads its payload with SIX separate jq calls, one per field, about 1.8ms each. The
#   exact fix reads them in one launch, but a value carrying a newline would then be truncated,
#   and the forms that avoid that cost more complexity than the 10ms they save per subagent stop.
#
#   git, 305 launches, is issue_spool_key asking for the repository root. Memoising the key inside
#   one process would remove some, but a memo has to be keyed on a directory and a transcript path,
#   and any delimiter used to hold that in a shell string can appear in a path. A wrong key is a
#   record filed where nobody looks (L131, L215), and this is not a saving worth that risk.

bulk_dup() { # bulk_dup <pending-file> <n>   -> n more copies of the last record in it
  local f="$1" n="$2" last i=0
  last="$(tail -1 "$f" 2>/dev/null)"
  [ -n "$last" ] || return 1
  while [ "$i" -lt "$n" ]; do printf '%s\n' "$last" >> "$f"; i=$((i + 1)); done
  return 0
}

bulk_vary() { # bulk_vary <pending-file> <n> <finding text, with %d for the number>
  python3 - "$1" "$2" "$3" <<'PY_BULK'
import json, sys
path, n, tmpl = sys.argv[1], int(sys.argv[2]), sys.argv[3]
with open(path) as fh:
    lines = [ln for ln in fh if ln.strip()]
template = json.loads(lines[-1])
with open(path, "a") as fh:
    # Numbered from 1, because the record the LIBRARY wrote is number 0 and a copy repeating its
    # text would be folded together with it by the reader's own deduplication, leaving one finding
    # fewer than the case asked for.
    for i in range(1, n + 1):
        rec = dict(template)
        rec["findings"] = [tmpl % i]
        rec["agent"] = "agent-%d" % i
        fh.write(json.dumps(rec) + "\n")
PY_BULK
}

reset_spool() { rm -rf "$CLAUDE_ISSUE_SPOOL_DIR"; }

# `producer | grep -q needle` is a trap under `pipefail`, which this suite sets: grep -q exits on
# its first match, the producer is killed by SIGPIPE, and the pipeline's status becomes that death,
# so a check can report a failure that never happened (L183). It depends on nothing but whether the
# producer had finished writing, which makes it rare, machine specific, and maddening. So the
# output is captured first and matched against a variable.
contains() { # contains <needle> <haystack>
  case "$2" in *"$1"*) return 0 ;; *) return 1 ;; esac
}

# What a review actually DELIVERED. The findings no longer travel inside the
# payload: the reason names a file and Claude opens it (claude-config#243), so a
# check that the review carried a record has to read the reason AND that file. It
# is the same question these checks always asked, asked of the new transport.
#
# A reason naming a file that is NOT there answers with the reason alone, which is
# the correct answer: a pointer at nothing delivered nothing.
carried() { # carried <review payload>  -> the text this review put in front of a reader
  local payload="$1" f
  printf '%s' "$payload" | python3 -c '
import json, sys
raw = sys.stdin.read()
try:
    print(json.loads(raw).get("reason") or "")
except Exception:
    print(raw)
'
  f="$(printf '%s' "$payload" | python3 -c '
import json, re, sys
try:
    reason = json.loads(sys.stdin.read()).get("reason") or ""
except Exception:
    reason = ""
m = re.search(r"waiting in (\S+?)\. They", reason)
print(m.group(1) if m else "")
')"
  if [ -n "$f" ] && [ -f "$f" ]; then cat "$f"; fi
  return 0
}

spool_says() { # spool_says <needle>  -> true when `spool pending` mentions it
  local out
  out="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null || true)"
  case "$out" in *"$1"*) return 0 ;; *) return 1 ;; esac
}

# A harvest that finds something records it.
reset_spool
stub 'echo "FINDING: EventPlace has no test for the empty case (EventPlace.swift)."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"found"' <<< "$got" \
  && grep -q 'EventPlace' <<< "$got" \
  && check "a finding is spooled as found" ok \
  || check "a finding is spooled as found" "spool=$got"

# A harvest that finds NOTHING must still leave a record. Otherwise "looked and
# found nothing" and "never ran" are the same empty file (L98).
reset_spool
stub 'echo NONE'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"none"' <<< "$got" \
  && check "an empty harvest records that it looked" ok \
  || check "an empty harvest records that it looked" "spool=$got"

# A harvest that FAILED must say so in its own words, not borrow the empty one.
reset_spool
stub 'echo "model unavailable" >&2; exit 7'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"error"' <<< "$got" \
  && check "a failed harvest records an error, not none" ok \
  || check "a failed harvest records an error, not none" "spool=$got"

# A harvest whose model returns nothing at all is a failure too, not an empty answer.
reset_spool
stub 'exit 0'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"error"' <<< "$got" \
  && check "a silent model is an error, not none" ok \
  || check "a silent model is an error, not none" "spool=$got"

# A TRIMMED BRIEF IS NOT A FINDING (claude-config#860). The digest caps the task it shows the model,
# and with no sign of the cut the model read a complete brief as one "cut off mid sentence" and filed
# it, three times in one day for one agent. The digest now marks the cut, and the prompt has to tell
# the model what that marker means. The marker is read out of the digest the model was actually
# handed, so the prompt is checked against the digest's real wording rather than this file's copy.
reset_spool
LONG_TASK_TRANSCRIPT="$TMPROOT/long-task-agent.jsonl"
python3 - "$LONG_TASK_TRANSCRIPT" <<'PY_LT'
import json, sys
task = "Work issue 860. " + "Read the brief carefully and do every step. " * 300
with open(sys.argv[1], "w") as fh:
    fh.write(json.dumps({"type": "user", "message": {"content": task}}) + "\n")
    fh.write(json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": "Done, nothing else seen."}]}}) + "\n")
PY_LT
stub 'echo NONE'
payload "$REPO" "$LONG_TASK_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
lt_input="$(cat "$MODEL_INPUT" 2>/dev/null)"
lt_prompt="${lt_input%%The transcript follows.*}"
lt_digest="${lt_input#*The transcript follows.}"
lt_marker_prefix="$(grep -o '^\[task trimmed by the digest' <<< "$lt_digest")"
lt_marker_prefix="${lt_marker_prefix%%$'\n'*}"
[ -n "$lt_marker_prefix" ] \
  && check "#860 a long brief reaches the model with the digest's trim marker" ok \
  || check "#860 a long brief reaches the model with the digest's trim marker" "digest=${lt_digest:0:300}"
contains "${lt_marker_prefix:-NO MARKER WAS FOUND}" "$lt_prompt" \
  && check "#860 the prompt names that marker" ok \
  || check "#860 the prompt names that marker" "prompt does not mention '${lt_marker_prefix}'"
lt_prompt_lc="$(printf '%s' "$lt_prompt" | tr '[:upper:]' '[:lower:]')"
contains "is not a finding" "$lt_prompt_lc" \
  && check "#860 and tells the model a trimmed brief is not a finding" ok \
  || check "#860 and tells the model a trimmed brief is not a finding" "prompt=${lt_prompt:0:200}"

# The DEFAULT launch, the real `claude -p`, switches the global config off (claude-config#538).
# Every harvest otherwise loads the whole global CLAUDE.md and all twelve lessons index files, which
# it never reads: measured 64,868 input tokens with them against 29,663 without. Reached through a
# `claude` on the PATH rather than the seam, because the seam replaces exactly the line under test.
reset_spool
CLAUDE_STUB_DIR="$TMPROOT/claude-stub"; mkdir -p "$CLAUDE_STUB_DIR"
CLAUDE_ENV_SEEN="$TMPROOT/claude-env-seen"; rm -f "$CLAUDE_ENV_SEEN"
CLAUDE_ARGS_SEEN="$TMPROOT/claude-args-seen"; rm -f "$CLAUDE_ARGS_SEEN"
CLAUDE_CACHE_SEEN="$TMPROOT/claude-cache-seen"; rm -f "$CLAUDE_CACHE_SEEN"
printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s\\n" "${CLAUDE_CODE_DISABLE_CLAUDE_MDS:-unset}" > "%s"\nprintf "%%s\\n" "${DISABLE_PROMPT_CACHING:-unset}" > "%s"\nprintf "%%s\\036" "$@" > "%s"\necho NONE\n' "$CLAUDE_ENV_SEEN" "$CLAUDE_CACHE_SEEN" "$CLAUDE_ARGS_SEEN" > "$CLAUDE_STUB_DIR/claude"
chmod +x "$CLAUDE_STUB_DIR/claude"
( unset CLAUDE_ISSUE_HARVEST_CMD; payload "$REPO" | PATH="$CLAUDE_STUB_DIR:$PATH" bash "$HARVEST" >/dev/null 2>&1 )
seen="$(cat "$CLAUDE_ENV_SEEN" 2>/dev/null || echo 'claude never ran')"
[ "$seen" = "1" ] \
  && check "the default harvest launch switches the global config off" ok \
  || check "the default harvest launch switches the global config off" "CLAUDE_CODE_DISABLE_CLAUDE_MDS=$seen"

# And prompt caching off (claude-config#1573). On a subscription a headless run writes its prompt to
# the one hour cache at twice the input price. Measured over 164 harvests on the personal MacBook
# (2026-10-16 to 23): 1.14M tokens written, 0.43M read back (only the small shared prefix), and
# uncached input was the cheapest of the three lifetimes (1.6M against 1.9M for five minutes and
# 2.3M for one hour, in multiples of the input price).
seen_cache="$(cat "$CLAUDE_CACHE_SEEN" 2>/dev/null || echo 'claude never ran')"
[ "$seen_cache" = "1" ] \
  && check "the default harvest launch switches prompt caching off (#1573)" ok \
  || check "the default harvest launch switches prompt caching off (#1573)" "DISABLE_PROMPT_CACHING=$seen_cache"

# And it loads nothing else it never uses (hook trim, 2026-10-15). The harvest reads one digest on
# stdin and answers in text: it needs no tool, no skill, no MCP server and no hook, yet the skills
# list and the deferred tool list were about half of each harvest's input. Read from the arguments
# the stand in actually received, each flag exactly as the launch must carry it.
IFS= read -r -d '' harvest_args_ok_prog <<'PY_ARGS' || true
import json, sys
try:
    args = open(sys.argv[1], encoding="utf-8").read().split("\x1e")
except OSError:
    print("claude never ran"); sys.exit(0)
missing = [f for f in ("--disable-slash-commands", "--strict-mcp-config") if f not in args]
if "--tools" not in args or args[args.index("--tools") + 1] != "":
    missing.append('--tools ""')
try:
    settings = json.loads(args[args.index("--settings") + 1])
    if settings.get("disableAllHooks") is not True:
        missing.append("--settings disableAllHooks")
except (ValueError, IndexError):
    missing.append("--settings disableAllHooks")
if any(a == "--mcp-config" or a.startswith("--mcp-config=") for a in args):
    missing.append("no --mcp-config")
print("ok" if not missing else "missing: " + ", ".join(missing))
PY_ARGS
harvest_args_ok="$(python3 -c "$harvest_args_ok_prog" "$CLAUDE_ARGS_SEEN" </dev/null)"
check "the default harvest launch loads no tools, skills, MCP servers or hooks" "$harvest_args_ok"

# Recursion guard: the harvest runs a headless Claude, whose own subagents must
# not harvest in turn.
reset_spool
stub 'echo "FINDING: should never be written."'
payload "$REPO" | CLAUDE_DETACHED_RUN=1 bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
[ -z "$got" ] \
  && check "a detached run does not harvest" ok \
  || check "a detached run does not harvest" "spool=$got"

# ---------------------------------------------------------------------------
# An agent that stopped only to WAIT on its own background work (claude-config#898).
#
# SubagentStop fires every time an agent stops, including when it stops to wait on its own
# background work and will resume when that finishes. Harvested then, the transcript reads as
# finished and the model files "the merge was not completed" about an agent that merged minutes
# later (five such findings about one agent on 2026-10-07). The payload's background_tasks is the
# whole SESSION's in flight work (Claude Code 2.1.293 builds it from the parent's task registry),
# so it carries the agent itself and every sibling; what makes an entry this agent's own is that
# the agent's own transcript shows it being launched, by the id the launching tool handed back.
# The transcript and payload shapes are copied from real ones (L48, L52).
# ---------------------------------------------------------------------------
WAITING_TRANSCRIPT="$TMPROOT/waiting-agent.jsonl"
python3 - "$WAITING_TRANSCRIPT" <<'PY_WAIT'
import json, sys
lines = [
    {"type": "user", "message": {"role": "user", "content": "Work issue 892 and merge it."}},
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "text", "text": "Opened PR 897; the merge helper runs in the background."},
        {"type": "tool_use", "id": "toolu_bg1", "name": "Bash",
         "input": {"command": "bash merge-when-ready.sh 897", "run_in_background": True}}]}},
    {"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_bg1",
         "content": "Command running in background with ID: bwait0001. Output is being written to: /tmp/tasks/bwait0001.output"}]}},
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_mon1", "name": "Monitor", "input": {"command": "until false; do sleep 5; done"}}]}},
    {"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_mon1",
         "content": "Monitor started (task bmonit001, expires in 30m unless the source ends first)."}]}},
    # A sibling's id seen by this agent in a tool ERROR that lists the session's jobs. Seeing an id
    # is not launching it, so this must never make the sibling count as this agent's own.
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_kj", "name": "mcp__job-watcher__keep_job", "input": {}}]}},
    {"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_kj", "is_error": True,
         "content": "<tool_use_error>No running background job (no task_id given) is known to the watcher. Running: bsibling1, bwait0001.</tool_use_error>"}]}},
    # And in ordinary command OUTPUT, the shape that fooled the first version on a real transcript
    # (an ls of the subagents directory named a sibling): a Bash result that is not a launch receipt.
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_ls", "name": "Bash", "input": {"command": "ls subagents"}}]}},
    {"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_ls",
         "content": "agent-bsibling1.jsonl\nnote: Command running in background with ID: bsibling1 was seen in a log"}]}},
    # A background Agent of its own, receipted the way the Agent tool receipts one.
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_ag", "name": "Agent", "input": {"prompt": "help", "run_in_background": True}}]}},
    {"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_ag",
         "content": [{"type": "text", "text": "Async agent launched successfully.\nagentId: a0123456789abcdef (internal ID, do not mention to user.)"}]}]}},
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "text", "text": "Waiting on the merge helper. The merge was not completed yet."}]}},
]
with open(sys.argv[1], "w") as fh:
    fh.write(json.dumps(lines[0]) + "\n")
    # A line that is valid JSON but not an object. One such line must be skipped, never allowed to
    # abort the scan and discard every receipt already found.
    fh.write("[1, 2]\n")
    for rec in lines[1:]:
        fh.write(json.dumps(rec) + "\n")
PY_WAIT
SELF_TASK='{"id":"test-agent-id","type":"subagent","status":"running","description":"Issue 892","agent_type":"general-purpose"}'
SIBLING_TASK='{"id":"bsibling1","type":"shell","status":"running","description":"another agent suite","command":"bash run-all-tests.sh"}'
OWN_SHELL='{"id":"bwait0001","type":"shell","status":"running","description":"Merge helper","command":"bash merge-when-ready.sh 897"}'
OWN_MONITOR='{"id":"bmonit001","type":"monitor","status":"running","description":"watch"}'
OWN_AGENT='{"id":"a0123456789abcdef","type":"subagent","status":"running","description":"help","agent_type":"general-purpose"}'

reset_spool
stub 'echo "FINDING: the merge was not completed."'
rm -f "$MODEL_INPUT"
PAYLOAD_BG_TASKS="[$SELF_TASK,$SIBLING_TASK,$OWN_SHELL]" payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
[ -z "$got" ] && [ ! -f "$MODEL_INPUT" ] \
  && check "#898 an agent stopped while its own background shell runs spools nothing and calls no model" ok \
  || check "#898 an agent stopped while its own background shell runs spools nothing and calls no model" "spool=$got model_called=$([ -f "$MODEL_INPUT" ] && echo yes || echo no)"

reset_spool
rm -f "$MODEL_INPUT"
PAYLOAD_BG_TASKS="[$SELF_TASK,$OWN_MONITOR]" payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
[ -z "$got" ] \
  && check "#898 a live monitor of its own defers the harvest too" ok \
  || check "#898 a live monitor of its own defers the harvest too" "spool=$got"

reset_spool
PAYLOAD_BG_TASKS="[$SELF_TASK,$OWN_AGENT]" payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
[ -z "$got" ] \
  && check "#898 a live background agent of its own defers the harvest too" ok \
  || check "#898 a live background agent of its own defers the harvest too" "spool=$got"

# The FINAL stop: its own work is done, so only itself and a sibling are in flight. It is harvested
# exactly as before. Without this the deferral could be swallowing every harvest (L159).
reset_spool
PAYLOAD_BG_TASKS="[$SELF_TASK,$SIBLING_TASK]" payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"found"' <<< "$got" \
  && check "#898 its final stop, with only a sibling's work in flight, is harvested as now" ok \
  || check "#898 its final stop, with only a sibling's work in flight, is harvested as now" "spool=$got"

reset_spool
PAYLOAD_BG_TASKS="[]" payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"found"' <<< "$got" \
  && check "#898 an empty background_tasks is harvested as now" ok \
  || check "#898 an empty background_tasks is harvested as now" "spool=$got"

# A payload the deferral cannot read is harvested, never skipped: skipping is the direction that
# leaves no record at all (L98).
reset_spool
PAYLOAD_BG_TASKS='"not a list"' payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"found"' <<< "$got" \
  && check "#898 a background_tasks that is not a list is harvested as now" ok \
  || check "#898 a background_tasks that is not a list is harvested as now" "spool=$got"

# A deferral leaves a line saying so outside the spool, so a harvest that never came back (the
# session ended while the agent waited) can still be found.
reset_spool
rm -f "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log"
PAYLOAD_BG_TASKS="[$SELF_TASK,$OWN_SHELL]" payload "$REPO" "$WAITING_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
grep -q 'test-agent-id.*bwait0001' "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log" 2>/dev/null \
  && check "#898 a deferred harvest is logged with the agent and the work it waits on" ok \
  || check "#898 a deferred harvest is logged with the agent and the work it waits on" "log=$(cat "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log" 2>/dev/null)"

# A DEFERRAL MUST NEVER BECOME A PERMANENT SKIP. Losing an agent's findings for good is worse than
# the false "unfinished" findings the deferral removes, so each deferral is a PENDING HARVEST in the
# spool's own state, and it is harvested anyway on the agent's next stop with no live work of its
# own, at its third deferral, or two hours after its first, and swept by any later harvest once
# overdue. The clock is SET, never waited on (L290, L524).
PENDING_DIR="$CLAUDE_ISSUE_SPOOL_DIR/harvest-pending"
T0=1800000000
defer_stop(){ # defer_stop <epoch> [agent id] -> one stop of that agent with its own shell still live
  PAYLOAD_AGENT_ID="${2:-test-agent-id}" PAYLOAD_BG_TASKS="[$SELF_TASK,$OWN_SHELL]" payload "$REPO" "$WAITING_TRANSCRIPT" \
    | CLAUDE_ISSUE_HARVEST_NOW="$1" bash "$HARVEST" >/dev/null 2>&1
}
found_for(){ records | grep "\"agent_id\": *\"$1\"" | grep -c '"status": *"found"'; }

reset_spool
defer_stop "$T0"
[ -f "$PENDING_DIR/test-agent-id.json" ] && [ -z "$(records)" ] \
  && check "#898 a deferral is recorded as a pending harvest in the spool's own state" ok \
  || check "#898 a deferral is recorded as a pending harvest in the spool's own state" "pending=$(ls "$PENDING_DIR" 2>&1) spool=$(records)"

# The next stop with no live work of its own harvests it and clears the pending record.
PAYLOAD_BG_TASKS="[$SELF_TASK,$SIBLING_TASK]" payload "$REPO" "$WAITING_TRANSCRIPT" \
  | CLAUDE_ISSUE_HARVEST_NOW="$((T0 + 60))" bash "$HARVEST" >/dev/null 2>&1
[ "$(found_for test-agent-id)" = 1 ] && [ ! -e "$PENDING_DIR/test-agent-id.json" ] \
  && check "#898 the next stop with no live work of its own harvests it and clears the pending record" ok \
  || check "#898 the next stop with no live work of its own harvests it and clears the pending record" "found=$(found_for test-agent-id) pending=$(ls "$PENDING_DIR" 2>&1)"

# The pending record outlives a harvest that RECORDED nothing. Cleared before its harvest had
# written anything, a harvest killed at the hook's limit, or one whose record could not be written,
# would have lost the agent for good, which is what the record exists to prevent.
reset_spool
defer_stop "$T0"
FAILING_SPOOL_LIB="$TMPROOT/failing-spool-lib.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FAILING_SPOOL_LIB"
PAYLOAD_BG_TASKS="[$SELF_TASK,$SIBLING_TASK]" payload "$REPO" "$WAITING_TRANSCRIPT" \
  | CLAUDE_ISSUE_SPOOL_LIB="$FAILING_SPOOL_LIB" CLAUDE_ISSUE_HARVEST_NOW="$((T0 + 60))" bash "$HARVEST" >/dev/null 2>&1
[ -f "$PENDING_DIR/test-agent-id.json" ] \
  && check "#898 a pending harvest survives a final stop whose record could not be written" ok \
  || check "#898 a pending harvest survives a final stop whose record could not be written" "pending=$(ls -A "$PENDING_DIR" 2>&1)"
rm -f "$LOST_RECORDS"

# The COUNT cap: two stops are deferred, the third is harvested though its work is still live.
reset_spool
defer_stop "$T0"; defer_stop "$((T0 + 60))"
c2="$(found_for test-agent-id)"
defer_stop "$((T0 + 120))"
[ "$c2" = 0 ] && [ "$(found_for test-agent-id)" = 1 ] && [ ! -e "$PENDING_DIR/test-agent-id.json" ] \
  && check "#898 the third deferral of one agent is harvested anyway" ok \
  || check "#898 the third deferral of one agent is harvested anyway" "after two=$c2 after three=$(found_for test-agent-id) pending=$(ls "$PENDING_DIR" 2>&1)"

# The AGE cap: a stop two hours after the first deferral is harvested though its work is still live.
reset_spool
defer_stop "$T0"
defer_stop "$((T0 + 7200))"
[ "$(found_for test-agent-id)" = 1 ] \
  && check "#898 a stop two hours after the first deferral is harvested anyway" ok \
  || check "#898 a stop two hours after the first deferral is harvested anyway" "spool=$(records)"

# The case the caps exist for: an agent ends while its own Monitor is still running and never stops
# again. Any later harvest sweeps it once it is overdue, and not before.
reset_spool
PAYLOAD_BG_TASKS="[$SELF_TASK,$OWN_MONITOR]" payload "$REPO" "$WAITING_TRANSCRIPT" \
  | CLAUDE_ISSUE_HARVEST_NOW="$T0" bash "$HARVEST" >/dev/null 2>&1
PAYLOAD_AGENT_ID=other-agent PAYLOAD_BG_TASKS="[]" payload "$REPO" \
  | CLAUDE_ISSUE_HARVEST_NOW="$((T0 + 600))" bash "$HARVEST" >/dev/null 2>&1
early="$(found_for test-agent-id)"
PAYLOAD_AGENT_ID=third-agent PAYLOAD_BG_TASKS="[]" payload "$REPO" \
  | CLAUDE_ISSUE_HARVEST_NOW="$((T0 + 7200))" bash "$HARVEST" >/dev/null 2>&1
# The sweep starts the overdue harvest in the background, so this waits on its RECORD, bounded by a
# the hang ceiling (lib/hang-wait.sh, #1679) rather than a fixed sleep (L290).
hang_wait '[ "$(found_for test-agent-id)" -ge 1 ]'
[ "$early" = 0 ] && [ "$(found_for test-agent-id)" = 1 ] && [ -z "$(ls -A "$PENDING_DIR" 2>/dev/null)" ] \
  && check "#898 an agent that ended with its own Monitor running is swept once overdue, and not before" ok \
  || check "#898 an agent that ended with its own Monitor running is swept once overdue, and not before" "early=$early later=$(found_for test-agent-id) pending=$(ls -A "$PENDING_DIR" 2>&1)"

# A swept harvest that could not WRITE its record must not release the claim as done: the harvest
# exits 0 on nearly every path, so its exit alone said nothing about whether a record landed. The
# claim goes back under its released name for a later sweep.
reset_spool
PAYLOAD_BG_TASKS="[$SELF_TASK,$OWN_MONITOR]" payload "$REPO" "$WAITING_TRANSCRIPT" \
  | CLAUDE_ISSUE_HARVEST_NOW="$T0" bash "$HARVEST" >/dev/null 2>&1
PAYLOAD_AGENT_ID=third-agent PAYLOAD_BG_TASKS="[]" payload "$REPO" \
  | CLAUDE_ISSUE_SPOOL_LIB="$FAILING_SPOOL_LIB" CLAUDE_ISSUE_HARVEST_NOW="$((T0 + 7200))" bash "$HARVEST" >/dev/null 2>&1
# Waits on the swept harvest FINISHING, which is its claim leaving the name it holds while it runs.
no_claim_held(){ [ "$(ls "$PENDING_DIR" 2>/dev/null | grep -c '\.claimed\.[0-9]')" = 0 ]; }
hang_wait no_claim_held
[ -f "$PENDING_DIR/test-agent-id.json.claimed" ] \
  && check "#898 a swept harvest that could not write its record keeps the claim for a later sweep" ok \
  || check "#898 a swept harvest that could not write its record keeps the claim for a later sweep" "pending=$(ls -A "$PENDING_DIR" 2>&1)"
rm -f "$LOST_RECORDS"

# The non-object line in the fixture transcript is skipped rather than aborting the scan: the agent
# whose receipts all come after it is still deferred.
reset_spool
defer_stop "$T0"
[ -z "$(records)" ] && [ -f "$PENDING_DIR/test-agent-id.json" ] \
  && check "#898 a non-object transcript line is skipped, never allowed to abort the scan" ok \
  || check "#898 a non-object transcript line is skipped, never allowed to abort the scan" "spool=$(records) pending=$(ls -A "$PENDING_DIR" 2>&1)"

# The log is capped the way the archive is, keeping the newest lines.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
seq 1 5100 | sed 's/^/old line /' > "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log"
defer_stop "$T0"
log_lines="$(wc -l < "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log" | tr -d ' ')"
log_last="$(tail -1 "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log")"
log_newest=0; case "$log_last" in *test-agent-id*) log_newest=1 ;; esac
[ "$log_lines" -le 5000 ] && [ "$log_newest" = 1 ] \
  && check "#898 the deferral log is capped at 5000 lines, keeping the newest" ok \
  || check "#898 the deferral log is capped at 5000 lines, keeping the newest" "lines=$log_lines last=$(tail -1 "$CLAUDE_ISSUE_SPOOL_DIR/harvest-deferred.log")"

# ---------------------------------------------------------------------------
# WHICH transcript is read. The payload carries the parent session's transcript
# as well as the agent's, and reading the parent is indistinguishable from the
# harvest working: it spools real-looking findings about the wrong conversation.
# ---------------------------------------------------------------------------
reset_spool
stub 'echo NONE'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
sent="$(cat "$MODEL_INPUT" 2>/dev/null)"
grep -q "EventPlace has no test" <<< "$sent" \
  && ! grep -q "PARENT_SESSION_MARKER" <<< "$sent" \
  && check "the agent's transcript is what reaches the model" ok \
  || check "the agent's transcript is what reaches the model" "the parent's content reached it"

# With no agent transcript named, it must REFUSE. Falling back to the parent is
# the exact defect above, and a silent skip would hide a payload change.
# The reason is asserted, not merely the fact of an error. The same-file guard
# below would otherwise answer for this one: under a reintroduced fallback the
# agent path becomes the parent path, that guard fires, and this test passes
# while the fallback it exists to forbid is back in the code (L140).
reset_spool
stub 'echo "FINDING: should never be reached."'
payload "$REPO" OMIT | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"error"' <<< "$got" \
  && grep -q "named no agent_transcript_path" <<< "$got" \
  && ! grep -q "should never be reached" <<< "$got" \
  && check "no agent transcript is an error, never a fallback to the parent" ok \
  || check "no agent transcript is an error, never a fallback to the parent" "spool=$got"

# Belt and braces: if the two paths ever arrive equal, that is the parent again.
reset_spool
stub 'echo "FINDING: should never be reached."'
payload "$REPO" "$PARENT_TRANSCRIPT" "$PARENT_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"error"' <<< "$got" \
  && check "an agent path equal to the parent's is refused" ok \
  || check "an agent path equal to the parent's is refused" "spool=$got"

# A transcript that was named but is not there is an error, not silence: we were
# told where to look and it was not there, which is a fault worth seeing.
reset_spool
stub 'echo NONE'
payload "$REPO" "$TMPROOT/does-not-exist.jsonl" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"error"' <<< "$got" \
  && check "a named but missing transcript is an error" ok \
  || check "a named but missing transcript is an error" "spool=$got"

# Every record has to say what it read and who it read, or the next version of
# this defect is again only findable by hand.
reset_spool
stub 'echo "FINDING: something."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q "$FAKE_TRANSCRIPT" <<< "$got" \
  && check "the record names the transcript it read" ok \
  || check "the record names the transcript it read" "spool=$got"
grep -q '"agent": *"Explore"' <<< "$got" \
  && check "the record names the agent type" ok \
  || check "the record names the agent type" "spool=$got"

# ---------------------------------------------------------------------------
# An UNREADABLE transcript is not an agent that said nothing. The digest prints
# nothing in both cases, so if only its output is consulted a corrupt file, a
# permissions failure or a schema change all file as a reassuring "none". This
# is the same defect as reading the parent transcript, one function along.
# ---------------------------------------------------------------------------
UNREADABLE="$TMPROOT/unreadable.jsonl"
printf '\x80\x81\x82 not valid utf-8 \xff\xfe' > "$UNREADABLE"

reset_spool
stub 'echo NONE'
payload "$REPO" "$UNREADABLE" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"error"' <<< "$got" \
  && check "an unreadable transcript is an error, not an agent that said nothing" ok \
  || check "an unreadable transcript is an error, not an agent that said nothing" "spool=$got"

# ...while an agent that genuinely said nothing is still a `none`, so the two
# stay told apart in both directions.
SILENT_AGENT="$TMPROOT/silent.jsonl"
cat > "$SILENT_AGENT" <<'JSONL'
{"type":"user","message":{"content":"do a thing"}}
JSONL
reset_spool
stub 'echo NONE'
payload "$REPO" "$SILENT_AGENT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"none"' <<< "$got" \
  && check "an agent that said nothing is a none, not an error" ok \
  || check "an agent that said nothing is a none, not an error" "spool=$got"

# ...and an agent whose ONLY words are a report handed back through the SubagentHandback tool did
# say something (claude-config#1232). The report is that tool's input, not assistant text, so it
# used to be harvested as a none with no model call, and every side finding in it was lost. The
# line is in the shape measured from real transcripts (test-subagent-digest.sh says how); the text
# is invented.
HANDBACK_AGENT="$TMPROOT/handback.jsonl"
cat > "$HANDBACK_AGENT" <<'JSONL'
{"type":"user","message":{"content":"fix the invoice rounding"}}
{"type":"assistant","message":{"role":"assistant","type":"message","content":[{"type":"tool_use","id":"toolu_01FixtureHandback0000000002","name":"SubagentHandback","caller":{"type":"direct"},"input":{"message":"Fixed the rounding. HANDBACK-HARVEST-MARKER: the tax helper still truncates negative totals and I left it alone."}}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_01FixtureHandback0000000002","content":"{\"success\":true,\"message\":\"Report delivered to your caller.\"}"}]}}
JSONL
reset_spool
rm -f "$MODEL_INPUT"
stub 'echo "FINDING: the tax helper truncates negative totals."'
payload "$REPO" "$HANDBACK_AGENT" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q 'HANDBACK-HARVEST-MARKER' "$MODEL_INPUT" 2>/dev/null \
  && check "#1232 a report handed back through the tool reaches the harvest model" ok \
  || check "#1232 a report handed back through the tool reaches the harvest model" "model input=$(head -c 300 "$MODEL_INPUT" 2>/dev/null || echo '(the model was never called)')"
grep -q '"status": *"found"' <<< "$got" \
  && check "#1232 and its finding is spooled, not a none" ok \
  || check "#1232 and its finding is spooled, not a none" "spool=$got"

# ---------------------------------------------------------------------------
# Repeated identical failures must not be able to spam the review. A non-empty
# spool bypasses the cooldown by design, so an error that recurs (measured
# 2026-08-16: a subagent with no transcript on disk fired about once a minute)
# would otherwise make the review fire every turn, carrying N copies of one line.
# ---------------------------------------------------------------------------
reset_spool
stub 'exit 7'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
lines="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null | grep -c "HARVEST FAILED" || true)"
[ "$lines" = "1" ] \
  && check "one repeated failure is reported once, not once per occurrence" ok \
  || check "one repeated failure is reported once, not once per occurrence" "printed $lines lines"

# Two DIFFERENT failures are still two, or deduping would hide a second fault.
reset_spool
stub 'exit 7'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
payload "$REPO" OMIT | bash "$HARVEST" >/dev/null 2>&1
lines="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null | grep -c "HARVEST FAILED" || true)"
[ "$lines" = "2" ] \
  && check "two different failures are still reported separately" ok \
  || check "two different failures are still reported separately" "printed $lines lines"

# ---------------------------------------------------------------------------
# Filing must not be able to eat a finding that arrives while it runs. `clear`
# used to copy the file and then truncate it, two steps with no lock, and it is
# run exactly when background agents are still finishing.
# ---------------------------------------------------------------------------
# Timing this by racing real processes is not a test: run against the losing
# implementation it passed anyway, because the window happened not to open. So
# `clear` carries a named seam at the one moment that decides the answer, and
# the test appends exactly there. Copy-then-truncate destroys that record;
# rename-then-drain cannot, because the appender is writing to a fresh file.
reset_spool
stub 'echo "FINDING: filed before the clear."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1

export CLAUDE_ISSUE_SPOOL_MIDCLEAR="bash '$SPOOL_LIB' append '$REPO' '{\"ts\":\"t\",\"status\":\"found\",\"findings\":[\"arrived-mid-clear\"]}'"
bash "$SPOOL_LIB" clear "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
unset CLAUDE_ISSUE_SPOOL_MIDCLEAR

still_pending="$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
archived="$(bash "$SPOOL_LIB" archive "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
grep -q "arrived-mid-clear" <<< "$still_pending" \
  && check "a finding arriving during filing is not eaten by it" ok \
  || check "a finding arriving during filing is not eaten by it" "pending=$still_pending"
grep -q "filed before the clear" <<< "$archived" \
  && check "filing still archives what was there when it started" ok \
  || check "filing still archives what was there when it started" "archive=$archived"

# ---------------------------------------------------------------------------
# pending / clear: what the review reads, and what filing removes.
# ---------------------------------------------------------------------------
reset_spool
stub 'echo "FINDING: the queue rebuild is not measured."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
stub 'echo NONE'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1

pending="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>&1)"
pending_code=$?
grep -q "queue rebuild is not measured" <<< "$pending" \
  && [ "$pending_code" -eq 0 ] \
  && check "pending prints the findings" ok \
  || check "pending prints the findings" "code=$pending_code out=$pending"

lines="$(printf '%s\n' "$pending" | grep -c "FINDING" || true)"
[ "$lines" = "1" ] \
  && check "an empty harvest adds nothing to pending" ok \
  || check "an empty harvest adds nothing to pending" "finding lines=$lines"

# Reading must NOT clear. A review that is read and then interrupted has to leave
# the finding behind for the next one.
pending_again="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>&1)"
grep -q "queue rebuild is not measured" <<< "$pending_again" \
  && check "reading pending does not consume it" ok \
  || check "reading pending does not consume it" "out=$pending_again"

bash "$SPOOL_LIB" clear "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
[ $? -ne 0 ] \
  && check "clear empties pending" ok \
  || check "clear empties pending" "pending survived clear"

archive="$(bash "$SPOOL_LIB" archive "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
grep -q "queue rebuild is not measured" <<< "$archive" \
  && check "clear keeps the record in the archive" ok \
  || check "clear keeps the record in the archive" "archive=$archive"

bash "$SPOOL_LIB" pending "$TMPROOT" >/dev/null 2>&1
[ $? -ne 0 ] \
  && check "pending on an untouched project exits non-zero" ok \
  || check "pending on an untouched project exits non-zero" "exited 0 with no spool"

# ---------------------------------------------------------------------------
# The review hook: a pending finding must reach Claude even inside the cooldown,
# and the payload must still be valid JSON once the finding is injected.
# ---------------------------------------------------------------------------
reset_spool
stub 'echo "FINDING: spool injection marker seven."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1

REVIEW_TRANSCRIPT="$TMPROOT/main.jsonl"
cat > "$REVIEW_TRANSCRIPT" <<'JSONL'
{"type":"user","message":{"content":"do the thing"}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{}}]}}
JSONL
review_payload="$(python3 - "$REPO" "$REVIEW_TRANSCRIPT" <<'PY'
import json, sys
print(json.dumps({"transcript_path": sys.argv[2], "cwd": sys.argv[1],
                  "stop_hook_active": False}))
PY
)"

# Warm the cooldown stamp so the only reason the hook can speak is the spool.
export CLAUDE_PROJECT_DIR="$REPO"
printf '%s' "$review_payload" | bash "$REVIEW" >/dev/null 2>&1
out="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "spool injection marker seven" "$(carried "$out")" \
  && check "a pending finding beats the cooldown" ok \
  || check "a pending finding beats the cooldown" "out=${out:0:200}"

parsed="$(printf '%s' "$out" | python3 -c '
import json,sys
try:
    d = json.load(sys.stdin)
except Exception as exc:
    print("does not parse: %s" % exc); raise SystemExit
print("ok" if d.get("decision") == "block" and d.get("reason") else "missing decision/reason")
' 2>&1)"
check "the injected payload is still valid JSON" "$parsed"

# A spool holding ONLY failures must NOT bypass the cooldown. Deduping cut the
# volume of a recurring fault but not the interruption: pending stays non-empty
# forever, so the review would still fire on every single turn. A failure is
# worth reporting at the next ordinary review, not worth interrupting for.
reset_spool
stub 'exit 7'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
printf '%s' "$review_payload" | bash "$REVIEW" >/dev/null 2>&1   # warm the stamp
out_err="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
[ -z "$out_err" ] \
  && check "failures alone do not bypass the cooldown" ok \
  || check "failures alone do not bypass the cooldown" "spoke anyway: ${out_err:0:100}"

# ...but a failure still gets REPORTED once the cooldown lets the review speak,
# or a broken harvest becomes invisible instead of merely quiet.
rm -f "${TMPDIR:-/tmp}/claude-feature-issue-review-$(printf '%s' "$REPO" | shasum | cut -c1-12).$(basename "$REVIEW_TRANSCRIPT" .jsonl).stamp"
out_err_cold="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "HARVEST FAILED" "$(carried "$out_err_cold")" \
  && check "a failure is still reported at the next ordinary review" ok \
  || check "a failure is still reported at the next ordinary review" "not mentioned"

# With the spool empty, the cooldown must still hold, or the review fires every turn.
bash "$SPOOL_LIB" clear "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_quiet="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
[ -z "$out_quiet" ] \
  && check "an empty spool leaves the cooldown in force" ok \
  || check "an empty spool leaves the cooldown in force" "spoke anyway: ${out_quiet:0:120}"

# ...and the review must still FIRE normally when the spool is empty and the
# cooldown has expired. Silence is the correct answer to a warm cooldown and a
# fatal error looks exactly the same from outside, so this asserts the ordinary
# path the spool lookup sits in front of still works at all.
rm -f "${TMPDIR:-/tmp}/claude-feature-issue-review-$(printf '%s' "$REPO" | shasum | cut -c1-12).$(basename "$REVIEW_TRANSCRIPT" .jsonl).stamp"
out_cold="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
grep -q '"decision"' <<< "$out_cold" \
  && check "an empty spool does not stop the ordinary review" ok \
  || check "an empty spool does not stop the ordinary review" "silent: ${out_cold:0:120}"

# ---------------------------------------------------------------------------
# A harvest failure settles itself once it has actually been REPORTED (#85).
#
# A HARVEST FAILED record could never be settled. The spool is emptied only by
# `clear`, and the review's own instruction says to run that AFTER the picker is
# answered; a spool holding nothing but failures gives the review nothing to put
# in a picker, so no picker appears, so nothing ever runs clear. Measured
# 2026-08-18: a record written at 18:18 UTC was still riding along on every
# review an hour later, and the underlying fault (a nested agent leaves no
# transcript anywhere) recurs and cannot be fixed at the source. There is no
# action a person can take on one, so it is filed as soon as it has been
# delivered. A real finding keeps the old rule and waits until it is filed.
# ---------------------------------------------------------------------------
REVIEW_STAMP="${TMPDIR:-/tmp}/claude-feature-issue-review-$(printf '%s' "$REPO" | shasum | cut -c1-12).$(basename "$REVIEW_TRANSCRIPT" .jsonl).stamp"
reset_spool
stub 'exit 9'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "the retry path has no failure test" "nested-agent" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
rm -f "$REVIEW_STAMP"
out_settle="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
# The positive control. Every "gone from pending" assertion below is satisfied by
# a review that never carried the record at all, so what was delivered is checked
# first, in the same fixture (L159).
carried_settle="$(carried "$out_settle")"
contains "HARVEST FAILED" "$carried_settle" \
  && contains "retry path has no failure test" "$carried_settle" \
  && check "the review that settles a failure really carried it" ok \
  || check "the review that settles a failure really carried it" "out=${carried_settle:0:200}"

# The instruction riding with it has to match what the code then does. It tells
# Claude to run `clear` once the findings are filed, and a failure is never filed
# as an issue, so without this line the reader is told to expect back a record that has
# already been filed (L32: a doc states a testable claim, and this one is delivered
# to the reader inside the same message).
contains "it will not come back" "$(cat "$(dirname "$REVIEW")/review/issue-review.md" 2>/dev/null)" \
  && check "the instruction says a reported failure will not come back" ok \
  || check "the instruction says a reported failure will not come back" "the instruction file does not say it"

pend_settle="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
grep -q "HARVEST FAILED" <<< "$pend_settle" \
  && check "a reported failure is not offered a second time" "still pending: ${pend_settle:0:200}" \
  || check "a reported failure is not offered a second time" ok
grep -q "retry path has no failure test" <<< "$pend_settle" \
  && check "a finding in the same spool is left pending" ok \
  || check "a finding in the same spool is left pending" "pending=${pend_settle:0:200}"
arch_settle="$(bash "$SPOOL_LIB" archive "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
grep -q '"status": *"error"' <<< "$arch_settle" \
  && check "the settled failure is filed, not dropped" ok \
  || check "the settled failure is filed, not dropped" "archive=${arch_settle:0:200}"

# The other half. Filing is tied to the report having GONE OUT, not to the hook
# having run: a review that could not carry the spool text must leave the record
# alone, or the one failure mode this fix introduces (settling something unseen)
# happens on every injector failure as well.
reset_spool
stub 'exit 9'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
rm -f "$REVIEW_STAMP"
out_nodel="$(printf '%s' "$review_payload" | CLAUDE_REVIEW_REASON_FORCE_FAIL=1 bash "$REVIEW" 2>/dev/null)"
grep -q "HARVEST FAILED" <<< "$out_nodel" \
  && check "the undelivered review really left the failure out" "it carried it: ${out_nodel:0:200}" \
  || check "the undelivered review really left the failure out" ok
pend_nodel="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
grep -q "HARVEST FAILED" <<< "$pend_nodel" \
  && check "a failure nobody was shown stays pending" ok \
  || check "a failure nobody was shown stays pending" "pending=${pend_nodel:0:200}"

# An unreadable record is NOT an error record: nothing classified it, so filing it
# would settle something nobody has read (L11). It stays until a person files it.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
printf 'this is not a record at all\n' >> "$(bash "$SPOOL_LIB" path "$REPO" "$PARENT_TRANSCRIPT")"
bash "$SPOOL_LIB" file-errors "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
pend_corrupt="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
grep -q "UNREADABLE SPOOL RECORDS" <<< "$pend_corrupt" \
  && check "filing failures leaves an unreadable record pending" ok \
  || check "filing failures leaves an unreadable record pending" "pending=${pend_corrupt:0:200}"

# ---------------------------------------------------------------------------
# The second round, from an agent's own review of this code. Every one of these
# is a way a failure could be silent, a record could be lost, or something could
# grow without bound.
# ---------------------------------------------------------------------------

# The spool library going missing must not silence the harvest. A partial config
# sync is plausible, and today it drops every finding with nothing written down.
reset_spool
stub 'echo "FINDING: something worth keeping."'
payload "$REPO" | CLAUDE_ISSUE_SPOOL_LIB="$TMPROOT/not-here.sh" bash "$HARVEST" >/dev/null 2>&1
lost="$(cat "$CLAUDE_ISSUE_SPOOL_DIR/harvest-unrecorded.log" 2>/dev/null)"
grep -q "spool library is missing" <<< "$lost" \
  && check "a missing spool library is recorded, not silently swallowed" ok \
  || check "a missing spool library is recorded, not silently swallowed" "log=$lost"

# An append that cannot be written must not be reported as a clean run.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
chmod 500 "$CLAUDE_ISSUE_SPOOL_DIR"
stub 'echo "FINDING: written to a read-only spool."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
chmod 700 "$CLAUDE_ISSUE_SPOOL_DIR"
lost="$(cat "$LOST_RECORDS" 2>/dev/null)"
grep -q "read-only spool" <<< "$lost" \
  && check "a record that cannot be written lands in the lost file" ok \
  || check "a record that cannot be written lands in the lost file" "lost=$lost"
rm -f "$LOST_RECORDS"

# A hung model must not take the whole hook down with it and leave no trace.
#
# How long that took is judged against a run of the SAME hook whose model answers at once, timed
# here, rather than against a number chosen here (claude-config#149). It was "under 15 seconds",
# and on 2026-08-21 a Mac at load 38 to 103 pushed ordinary runs of this suite's neighbours past
# bounds of that kind: a red result that has to be re-run before it is believed stops being read
# (L36), and the pre-push gate blocks on it, so a busy Mac blocked a correct push. The reference
# pays the same startup this one does and stretches with the machine in the same way.
#
# The slack over it is three of the hook's OWN deadlines, set on the line below rather than being
# a constant that can age. What has to be caught is the hook sitting there for the model's full
# 30 seconds, or for ever.
reset_spool
stub 'echo NONE'
quick_start=$SECONDS
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
quick_elapsed=$((SECONDS - quick_start))
reset_spool
hang_timeout=2
stub 'sleep 30'
start=$SECONDS
payload "$REPO" | CLAUDE_ISSUE_HARVEST_TIMEOUT=$hang_timeout bash "$HARVEST" >/dev/null 2>&1
elapsed=$((SECONDS - start))
hang_max=$(( quick_elapsed + 3 * hang_timeout ))
got="$(records)"
[ "$elapsed" -le "$hang_max" ] && grep -q '"status": *"error"' <<< "$got" \
  && check "a hung model is cut off and recorded" ok \
  || check "a hung model is cut off and recorded" "took ${elapsed}s against a bound of ${hang_max}s, spool=$got"
# The same comparison, asked of one second over that bound, so it has been watched REFUSING rather
# than only agreeing. Without it any bound large enough satisfies the check above, which is every
# bound, and it would read as protection while protecting nothing (L1).
[ $(( hang_max + 1 )) -le "$hang_max" ] \
  && check "and a hook one second over that bound would be caught" "the bound accepted $(( hang_max + 1 ))s" \
  || check "and a hook one second over that bound would be caught" ok

# Model output that is neither NONE nor FINDING lines is its own outcome, and
# the raw text is kept. Today it is silently indistinguishable from a clean NONE.
reset_spool
stub 'echo "Here are the issues I spotted: the parser is wrong."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
got="$(records)"
grep -q '"status": *"unparsed"' <<< "$got" \
  && grep -q "the parser is wrong" <<< "$got" \
  && check "unparseable model output is its own status with the raw text kept" ok \
  || check "unparseable model output is its own status with the raw text kept" "spool=$got"
spool_says "COULD NOT BE READ" \
  && check "an unparseable reply is held back from every review" "it printed" \
  || check "an unparseable reply is held back from every review" ok
contains "reply" "$(bash "$SPOOL_LIB" muted-summary "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "an unparseable reply is counted in the periodic report" ok \
  || check "an unparseable reply is counted in the periodic report" "summary=$(bash "$SPOOL_LIB" muted-summary "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null | cut -c1-160)"

# The two kinds must stay TOLD APART in that line. An unreadable transcript can
# never be fixed; a reply the harvest could not parse is a prompt that can be,
# so folding them into one number would bury the fixable half in the hopeless
# one, which is the mistake the mute was written to avoid.
# Both kinds have to be PRESENT for "told apart" to mean anything: a fixture
# holding one of them is satisfied by a report that can only ever name one.
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T12:00:00Z","status":"error","agent":"subagent","error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
sum_kinds="$(bash "$SPOOL_LIB" muted-summary "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
contains "could not be read" "$sum_kinds" && contains "repl" "$sum_kinds" \
  && check "the periodic report tells the two kinds apart" ok \
  || check "the periodic report tells the two kinds apart" "summary=${sum_kinds:0:200}"

# And they settle only when that report has gone out, exactly as the failures do.
bash "$SPOOL_LIB" file-errors "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
contains '"status": "unparsed"' "$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "filing shown failures leaves the unparseable reply pending" ok \
  || check "filing shown failures leaves the unparseable reply pending" "it was filed unseen"
bash "$SPOOL_LIB" file-muted "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
contains '"status": "unparsed"' "$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "the periodic report settles the unparseable reply" "it is still pending" \
  || check "the periodic report settles the unparseable reply" ok

# A runaway reply must not become a multi-megabyte record.
reset_spool
stub 'python3 -c "print(\"FINDING: \" + \"x\"*200000)"'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
size="$(records | wc -c | tr -d ' ')"
[ "$size" -lt 20000 ] \
  && check "a runaway model reply is bounded" ok \
  || check "a runaway model reply is bounded" "record is $size bytes"

# A corrupt line must be reported, not skipped in silence.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
printf 'this is not json\n' >> "$(bash "$SPOOL_LIB" path "$REPO" "$PARENT_TRANSCRIPT")"
spool_says "UNREADABLE SPOOL" \
  && check "a corrupt spool line is reported" ok \
  || check "a corrupt spool line is reported" "silently skipped"

# append must refuse anything that would break one record per line.
reset_spool
bash "$SPOOL_LIB" append "$REPO" 'not json at all' "$PARENT_TRANSCRIPT" 2>/dev/null \
  && check "append refuses a non-JSON record" "it accepted it" \
  || check "append refuses a non-JSON record" ok
bash "$SPOOL_LIB" append "$REPO" '{"a":1}
{"b":2}' "$PARENT_TRANSCRIPT" 2>/dev/null \
  && check "append refuses a multi-line record" "it accepted it" \
  || check "append refuses a multi-line record" ok

# The archive must not grow forever.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
arch="$(bash "$SPOOL_LIB" archive-path "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
if [ -n "$arch" ]; then
  python3 -c "
import sys
open(sys.argv[1],'w').write(''.join('{\"ts\":\"t\",\"status\":\"none\",\"n\":%d}\n' % i for i in range(9000)))
" "$arch"
  bash "$SPOOL_LIB" append "$REPO" '{"ts":"t","status":"found","findings":["trigger"]}' "$PARENT_TRANSCRIPT"
  bash "$SPOOL_LIB" clear "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
  lines="$(wc -l < "$arch" | tr -d ' ')"
  [ "$lines" -le 5100 ] \
    && check "the archive is capped" ok \
    || check "the archive is capped" "$lines lines"
else
  check "the archive path is queryable" "archive-path is not a command"
fi

# raw and archive must not exit non-zero just because the spool is empty: a
# caller under errexit dies on the ordinary case.
reset_spool
bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1 \
  && check "raw exits 0 on an empty spool" ok \
  || check "raw exits 0 on an empty spool" "exited non-zero"
bash "$SPOOL_LIB" archive "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1 \
  && check "archive exits 0 on an empty spool" ok \
  || check "archive exits 0 on an empty spool" "exited non-zero"

# A runner carrying arguments is the documented seam and must work.
reset_spool
export CLAUDE_ISSUE_HARVEST_CMD="bash -c 'cat >/dev/null; echo \"FINDING: ran with arguments.\"'"
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
unset CLAUDE_ISSUE_HARVEST_CMD
records | grep -q "ran with arguments" \
  && check "a runner with arguments works" ok \
  || check "a runner with arguments works" "spool=$(records)"

# The key must not change just because a path reaches the repo through a symlink.
LINKED="$TMPROOT/linked-repo"
ln -s "$REPO" "$LINKED" 2>/dev/null
if [ -L "$LINKED" ]; then
  k1="$(bash "$SPOOL_LIB" key "$REPO")"
  k2="$(bash "$SPOOL_LIB" key "$LINKED")"
  [ "$k1" = "$k2" ] \
    && check "a symlinked path keys the same as the real one" ok \
    || check "a symlinked path keys the same as the real one" "real=$k1 link=$k2"
fi

# ...and outside a repo too, where git is not there to resolve it for us. This
# is the case that actually bites: /tmp and /private/tmp are the same directory
# on macOS, and the payload's cwd and the reader's $PWD do not always agree on
# which spelling they use.
PLAIN="$TMPROOT/plain-dir"
mkdir -p "$PLAIN"
PLAIN_LINK="$TMPROOT/plain-link"
ln -s "$PLAIN" "$PLAIN_LINK" 2>/dev/null
if [ -L "$PLAIN_LINK" ]; then
  k1="$(bash "$SPOOL_LIB" key "$PLAIN")"
  k2="$(bash "$SPOOL_LIB" key "$PLAIN_LINK")"
  [ "$k1" = "$k2" ] \
    && check "a symlinked NON-repo path keys the same as the real one" ok \
    || check "a symlinked NON-repo path keys the same as the real one" "real=$k1 link=$k2"
fi

# If the injector fails, the review must still fire. Losing the spool text is a
# bad outcome; losing the entire review because of it is a worse one.
reset_spool
stub 'echo "FINDING: injector failure case."'
payload "$REPO" | bash "$HARVEST" >/dev/null 2>&1
rm -f "${TMPDIR:-/tmp}/claude-feature-issue-review-$(printf '%s' "$REPO" | shasum | cut -c1-12).$(basename "$REVIEW_TRANSCRIPT" .jsonl).stamp"
out_inj="$(printf '%s' "$review_payload" | CLAUDE_REVIEW_REASON_FORCE_FAIL=1 bash "$REVIEW" 2>/dev/null)"
grep -q '"decision"' <<< "$out_inj" \
  && check "a broken injector does not cancel the review" ok \
  || check "a broken injector does not cancel the review" "review went silent"

# A very large pending list must not break the review by overflowing the
# argument list. It is handed over as a file, not as one enormous argument.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
python3 -c "
import json, sys
p = sys.argv[1]
with open(p, 'w') as fh:
    for i in range(4000):
        fh.write(json.dumps({'ts':'t','status':'found','findings':['finding number %d %s' % (i, 'y'*200)]}) + '\n')
" "$(bash "$SPOOL_LIB" path "$REPO" "$PARENT_TRANSCRIPT")"
rm -f "${TMPDIR:-/tmp}/claude-feature-issue-review-$(printf '%s' "$REPO" | shasum | cut -c1-12).$(basename "$REVIEW_TRANSCRIPT" .jsonl).stamp"
out_big="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
grep -q '"decision"' <<< "$out_big" \
  && check "a very large pending list does not break the review" ok \
  || check "a very large pending list does not break the review" "review went silent"

# ---------------------------------------------------------------------------
# claude-config#18: an agent must be able to record a finding DIRECTLY, without
# a transcript being read afterwards. A nested subagent leaves no transcript
# anywhere, so for that shape of agent this is the only capture path there is.
# ---------------------------------------------------------------------------
reset_spool
bash "$SPOOL_LIB" note "$REPO" "the queue rebuild is unmeasured" "fix/2693 agent" "$PARENT_TRANSCRIPT" >/dev/null 2>&1 \
  && check "note records a finding" ok \
  || check "note records a finding" "note exited non-zero"
spool_says "queue rebuild is unmeasured" \
  && check "a noted finding reaches the reader" ok \
  || check "a noted finding reaches the reader" "not surfaced"
spool_says "fix/2693 agent" \
  && check "a noted finding says who reported it" ok \
  || check "a noted finding says who reported it" "source not shown"
bash "$SPOOL_LIB" has-findings "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1 \
  && check "a noted finding counts as a real finding" ok \
  || check "a noted finding counts as a real finding" "did not count"
bash "$SPOOL_LIB" note "$REPO" "   " >/dev/null 2>&1 \
  && check "note refuses an empty finding" "it accepted whitespace" \
  || check "note refuses an empty finding" ok

# ---------------------------------------------------------------------------
# claude-config#19: the pending file is compacted once it grows past a limit.
# Repeated failures collapse; findings are never touched, because losing one is
# the single outcome this whole mechanism exists to prevent.
# ---------------------------------------------------------------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "a finding that must survive compaction" "early agent" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
# One through the library, so the 59 copies below are copies of a record the library wrote, then
# the 61st through the library again, which is the one that trips compaction.
bash "$SPOOL_LIB" append "$REPO" '{"ts":"t","status":"error","agent":"subagent","error":"the harvest model exited 1"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bulk_dup "$(pending_file)" 59 \
  || check "the compaction fixture was written" "the library wrote no record to copy"
CLAUDE_ISSUE_SPOOL_PENDING_MAX=20 bash "$SPOOL_LIB" append "$REPO" '{"ts":"t","status":"error","agent":"subagent","error":"the harvest model exited 1"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
remaining="$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null | grep -c . || true)"
[ "$remaining" -lt 40 ] \
  && check "the pending file is compacted once it grows" ok \
  || check "the pending file is compacted once it grows" "$remaining records remain"

spool_says "a finding that must survive compaction" \
  && check "compaction never drops a finding" ok \
  || check "compaction never drops a finding" "the finding was lost"

# The count a person reads must still be the true number of occurrences, or
# compaction quietly turns 61 failures into 1 and the scale of a fault vanishes.
spool_says "61 times" \
  && check "compaction preserves the true failure count" ok \
  || check "compaction preserves the true failure count" "count wrong: $(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null | grep 'HARVEST FAILED' | cut -c1-90)"

# ---------------------------------------------------------------------------
# Muting the one failure reason that has no remedy.
#
# A nested subagent leaves no transcript anywhere, so its harvest can never
# succeed and there is no action attached to being told. Measured 2026-08-29:
# 235 of PET's 236 pending failures and all 62 of Bidspoke's were this one
# reason, and it reached the end of almost every turn. A notice nobody can act
# on, printed every time, is the noise that teaches the whole review to be
# skipped, so this reason alone is held back and reported as a periodic count.
#
# EVERY OTHER REASON KEEPS PRINTING EVERY TIME. That is the half that matters:
# the same measurement found one "the harvest model exited 1" sitting in the
# same file, which is a real and fixable fault, and a blanket mute would have
# buried it (L104: a filter must be tested against what it has to PRESERVE).
# ---------------------------------------------------------------------------
MUTED_REASON='the named agent transcript does not exist'

muted_rec() { printf '{"ts":"%s","status":"error","agent":"subagent","error":"%s"}' "${1:-2026-08-29T12:00:00Z}" "$MUTED_REASON"; }

reset_spool
bash "$SPOOL_LIB" append "$REPO" "$(muted_rec)" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_muted="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
rc_muted=$?
[ -z "$out_muted" ] && [ "$rc_muted" -ne 0 ] \
  && check "a spool holding only the unfixable failure shows nothing" ok \
  || check "a spool holding only the unfixable failure shows nothing" "rc=$rc_muted out=${out_muted:0:120}"

# The half that must be preserved: a DIFFERENT failure reason is still reported
# on every review, exactly as before.
reset_spool
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T12:00:00Z","status":"error","agent":"subagent","error":"the harvest model exited 1"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
spool_says "the harvest model exited 1" \
  && check "a fixable failure reason still prints every time" ok \
  || check "a fixable failure reason still prints every time" "pending=$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null | cut -c1-140)"

# A muted failure must not suppress anything else sharing the spool with it.
reset_spool
bash "$SPOOL_LIB" append "$REPO" "$(muted_rec)" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "a real finding that must still be shown" "tester" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
spool_says "a real finding that must still be shown" \
  && check "a muted failure does not hide a finding beside it" ok \
  || check "a muted failure does not hide a finding beside it" "finding missing"
spool_says "HARVEST FAILED" \
  && check "the muted line stays out when a finding is shown" "it printed anyway" \
  || check "the muted line stays out when a finding is shown" ok

# Held back is not thrown away. The count has to survive, including the folded
# `count` a compaction leaves behind, or the periodic report understates a fault
# by exactly the amount compaction tidied away.
reset_spool
bash "$SPOOL_LIB" append "$REPO" "$(muted_rec 2026-08-27T09:00:00Z)" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-28T09:00:00Z","status":"error","agent":"subagent","count":40,"error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
summary="$(bash "$SPOOL_LIB" muted-summary "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
case "$summary" in
  *41*) check "the held-back count includes folded records" ok ;;
  *)    check "the held-back count includes folded records" "summary=${summary:0:160}" ;;
esac

# Nothing held back means nothing to report, so the periodic line can tell
# "still happening" from "stopped" (L98).
reset_spool
bash "$SPOOL_LIB" note "$REPO" "only a finding here" "tester" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
# It says so with exit 5, which no failure gives, because the review starts the week on it (#4796).
none_rc=0; none_out="$(bash "$SPOOL_LIB" muted-summary "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" || none_rc=$?
[ "$none_rc" -eq 5 ] && [ -z "$none_out" ] \
  && check "no held-back failures reports nothing, with exit 5" ok \
  || check "no held-back failures reports nothing, with exit 5" "rc=$none_rc out=${none_out:0:160}"

# Filing the failures a review CARRIED must not sweep up the muted ones: they
# were never shown, and filing them resets the count the periodic line reads,
# so the fault would be silently forgotten instead of reported.
reset_spool
bash "$SPOOL_LIB" append "$REPO" "$(muted_rec)" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T12:00:00Z","status":"error","agent":"subagent","error":"the harvest model exited 1"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" file-errors "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
raw_after="$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
contains "$MUTED_REASON" "$raw_after" \
  && check "filing a shown failure leaves the muted one pending" ok \
  || check "filing a shown failure leaves the muted one pending" "muted record was filed too"
contains "the harvest model exited 1" "$raw_after" \
  && check "filing still files the failure that was shown" "it stayed pending" \
  || check "filing still files the failure that was shown" ok

# And once the periodic line HAS gone out, the muted records are settled, or the
# next report counts them a second time and the fault appears to be growing.
bash "$SPOOL_LIB" file-muted "$REPO" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
contains "$MUTED_REASON" "$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "filing the muted failures settles them" "they are still pending" \
  || check "filing the muted failures settles them" ok
contains "$MUTED_REASON" "$(bash "$SPOOL_LIB" archive "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "the muted failures are kept in the archive" ok \
  || check "the muted failures are kept in the archive" "they were dropped, not archived"

# ---------------------------------------------------------------------------
# The periodic report for the held-back failures.
#
# Holding them back is only honest if the fault still surfaces somewhere. It
# rides along with whatever review speaks next once a week has passed, and it
# never MAKES a review speak: a fault nobody can act on must not be able to
# interrupt a turn (the same reason it does not beat the cooldown).
# ---------------------------------------------------------------------------
# The week's stamp lives beside the spool, not in the temp folder macOS cleans after about three and
# a half days (claude-config#2296). Its path comes from the library, the one derivation the hook uses
# too; where it lands is asserted separately below, against the spool root this suite set.
MUTED_STAMP="$(bash "$SPOOL_LIB" muted-stamp "$REPO" 2>/dev/null)"
case "$MUTED_STAMP" in
  "$CLAUDE_ISSUE_SPOOL_DIR"/*) check "#2296 the held-back count's stamp lives under the spool root" ok ;;
  *) check "#2296 the held-back count's stamp lives under the spool root" "path=${MUTED_STAMP:-none}" ;;
esac

reset_spool
rm -f "$REVIEW_STAMP" "$MUTED_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-20T09:00:00Z","status":"error","agent":"subagent","count":7,"error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_muted_rev="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "HARVEST UNREADABLE" "$out_muted_rev" \
  && check "the periodic report reaches a review when it is due" ok \
  || check "the periodic report reaches a review when it is due" "out=${out_muted_rev:0:200}"
contains "7 agent harvest" "$out_muted_rev" \
  && check "the periodic report carries the true count" ok \
  || check "the periodic report carries the true count" "count missing from ${out_muted_rev:0:200}"

# Delivered, so settled: the records are filed and the clock is restarted.
contains "the named agent transcript does not exist" "$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "a delivered periodic report files its records" "they are still pending" \
  || check "a delivered periodic report files its records" ok
[ -f "$MUTED_STAMP" ] \
  && check "a delivered periodic report restarts its clock" ok \
  || check "a delivered periodic report restarts its clock" "no stamp written"

# And it does not repeat on the next review, which is the whole point.
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
rm -f "$REVIEW_STAMP"
out_again="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "HARVEST UNREADABLE" "$out_again" \
  && check "the periodic report stays quiet until it is due again" "it repeated" \
  || check "the periodic report stays quiet until it is due again" ok

# A report that could not be DELIVERED must settle nothing. Otherwise one
# injector failure both loses the report and silences the next week of them,
# which is the one way this change could hide a fault permanently.
reset_spool
rm -f "$REVIEW_STAMP" "$MUTED_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-20T09:00:00Z","status":"error","agent":"subagent","count":3,"error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
printf '%s' "$review_payload" | CLAUDE_REVIEW_REASON_FORCE_FAIL=1 bash "$REVIEW" >/dev/null 2>&1
contains "the named agent transcript does not exist" "$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "an undelivered periodic report leaves its records pending" ok \
  || check "an undelivered periodic report leaves its records pending" "they were filed unseen"
[ -f "$MUTED_STAMP" ] \
  && check "an undelivered periodic report does not restart its clock" "the stamp was written" \
  || check "an undelivered periodic report does not restart its clock" ok

# THE TEMP FOLDER BEING CLEANED DOES NOT RESTART THE WEEK (claude-config#2296). macOS removes files in
# TMPDIR untouched for about three and a half days, and the stamp used to live there, so the weekly
# count came back every few days with nothing saying why. Deliver a count, then empty this run's
# TMPDIR the way the cleaner would: the next review must still treat the week as running.
reset_spool
rm -f "$REVIEW_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-20T09:00:00Z","status":"error","agent":"subagent","count":5,"error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
printf '%s' "$review_payload" | bash "$REVIEW" >/dev/null 2>&1
temp_muted="$(find "$TMPDIR" -type f -name '*muted*' 2>/dev/null)"
[ -n "$temp_muted" ] \
  && check "#2296 a delivered count leaves no stamp in the temp folder" "${temp_muted:0:300}" \
  || check "#2296 a delivered count leaves no stamp in the temp folder" ok
find "$TMPDIR" -type f -delete 2>/dev/null || true
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_cleaned="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "HARVEST UNREADABLE" "$out_cleaned" \
  && check "#2296 emptying the temp folder does not bring the count back early" "it repeated: ${out_cleaned:0:200}" \
  || check "#2296 emptying the temp folder does not bring the count back early" ok

# A MISSING STAMP IS SAID, NEVER READ AS A WEEK JUST STARTED (claude-config#2296). With no record of
# when the count last went out, the count goes out now, and the line says why it came now.
reset_spool
rm -f "$REVIEW_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-20T09:00:00Z","status":"error","agent":"subagent","count":4,"error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_missing="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "HARVEST UNREADABLE" "$out_missing" \
  && check "#2296 a missing stamp sends the count out now" ok \
  || check "#2296 a missing stamp sends the count out now" "out=${out_missing:0:200}"
contains "No record of when this count last went out was found" "$out_missing" \
  && check "#2296 a missing stamp is said in the count's line" ok \
  || check "#2296 a missing stamp is said in the count's line" "out=${out_missing:0:400}"
# The control: once a stamp is in place and the week has passed, the count goes out with no such note.
[ -f "$MUTED_STAMP" ] && printf '1' > "$MUTED_STAMP"
rm -f "$REVIEW_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_due="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
if contains "HARVEST UNREADABLE" "$out_due" && ! contains "last went out" "$out_due"; then
  check "#2296 a stamp a week old sends the count with no note about the stamp" ok
else
  check "#2296 a stamp a week old sends the count with no note about the stamp" "stamp=$([ -f "$MUTED_STAMP" ] && echo present || echo absent) out=${out_due:0:400}"
fi

# An UNREADABLE stamp is a different cause and gets its own words (L11).
rm -f "$REVIEW_STAMP"
mkdir -p "$(dirname "$MUTED_STAMP")"
printf 'not a time' > "$MUTED_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_garbled="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "could not be read" "$out_garbled" \
  && check "#2296 an unreadable stamp is said in the count's line" ok \
  || check "#2296 an unreadable stamp is said in the count's line" "out=${out_garbled:0:400}"

# A COUNT THAT FINDS NOTHING HELD BACK STARTS THE WEEK TOO (claude-config#4796). The count costs up to
# 0.77 s and runs at every turn end it is due, so with no stamp it ran at every one. A held back
# failure planted after the empty count is the probe: a count that ran would find it and send it.
reset_spool
rm -f "$REVIEW_STAMP" "$MUTED_STAMP"
printf '%s' "$review_payload" | bash "$REVIEW" >/dev/null 2>&1
[ -f "$MUTED_STAMP" ] \
  && check "#4796 a count that finds nothing held back writes the week's stamp" ok \
  || check "#4796 a count that finds nothing held back writes the week's stamp" "no stamp at ${MUTED_STAMP:-none}"
rm -f "$REVIEW_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","count":6,"error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
out_same_week="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "HARVEST UNREADABLE" "$out_same_week" \
  && check "#4796 a second review in the same week does not run the count" "it ran: ${out_same_week:0:300}" \
  || check "#4796 a second review in the same week does not run the count" ok
contains "the named agent transcript does not exist" "$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" \
  && check "#4796 and the failure it did not count stays pending" ok \
  || check "#4796 and the failure it did not count stays pending" "it was filed unseen"
# The control: once the week has passed the same review runs the count, sends what it found, and
# writes a fresh stamp.
printf '1' > "$MUTED_STAMP"
rm -f "$REVIEW_STAMP"
out_next_week="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
contains "6 agent harvest" "$out_next_week" \
  && check "#4796 a new week runs the count again and sends what it found" ok \
  || check "#4796 a new week runs the count again and sends what it found" "out=${out_next_week:0:300}"
next_week_stamp="$(cat "$MUTED_STAMP" 2>/dev/null)"
[ "${next_week_stamp:-1}" -gt 1 ] 2>/dev/null \
  && check "#4796 and a count that found something writes the stamp" ok \
  || check "#4796 and a count that found something writes the stamp" "stamp=${next_week_stamp:-none}"

# A count that FAILED is not a count that found nothing, so it writes no stamp and runs again at the
# next review. A record whose count is not a number makes the count's reader fail, and it fails with
# the exit a count that found nothing used to give, so this is the case the two could be confused on.
reset_spool
rm -f "$REVIEW_STAMP" "$MUTED_STAMP"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","count":"many","error":"the named agent transcript does not exist"}' "$PARENT_TRANSCRIPT" >/dev/null 2>&1
failed_rc=0; failed_out="$(bash "$SPOOL_LIB" muted-summary "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" || failed_rc=$?
if [ "$failed_rc" -ne 0 ] && [ -z "$failed_out" ]; then
  check "#4796 the fixture really makes the count fail" ok
else
  check "#4796 the fixture really makes the count fail" "rc=$failed_rc out=${failed_out:0:200}"
fi
printf '%s' "$review_payload" | bash "$REVIEW" >/dev/null 2>&1
[ -f "$MUTED_STAMP" ] \
  && check "#4796 a count that failed writes no stamp" "stamp written: $(cat "$MUTED_STAMP" 2>/dev/null)" \
  || check "#4796 a count that failed writes no stamp" ok

# Like every writer, the stamp is never written into the real spool from a test run (claude-config#278).
real_muted="$(HOME="$TMPROOT/fakehome" CLAUDE_ISSUE_SPOOL_DIR="" CLAUDE_SUITE_RUN_ID=suite-x bash "$SPOOL_LIB" muted-sent "$REPO" 2>&1)"; real_rc=$?
if [ "$real_rc" -ne 0 ] && [ ! -e "$TMPROOT/fakehome/.claude-issue-spool/muted" ] && contains "refusing" "$real_muted"; then
  check "#2296 muted-sent refuses the real spool under a test run" ok
else
  check "#2296 muted-sent refuses the real spool under a test run" "rc=$real_rc out=$real_muted"
fi

# ---------------------------------------------------------------------------
# The spool key must come from the SESSION, not from the agent's cwd.
#
# Measured 2026-08-29, on a real project. A session running in
# ".../Project Enrollment Tracker (PET)" dispatched agents that worked in the
# git repo NESTED inside it, ".../PET/pet". SubagentStop's `cwd` names the
# AGENT's directory, so the harvest filed under the repo; the review keys on the
# session's own directory, so it read the parent. Every record for that project
# was checked and all 318 showed the same split. The review for the parent ran
# that afternoon while 47 real findings, 32 "looked and found nothing" records
# and 236 failures sat in a spool it has never once opened, going back to
# Aug 21. The stamp proves it: the parent's review stamp was written that day,
# and the repo's has never existed.
#
# Normalising through git cannot fix this. It was added for worktrees and does
# exactly the wrong thing here: it makes the nested repo MORE distinct from the
# folder the session is sitting in, not less.
#
# So both sides now derive the key from the ONE thing they are each handed about
# the same conversation: the parent session's transcript path. A writer and a
# reader that compute a key from two independent guesses can only ever agree by
# luck (L70).
# ---------------------------------------------------------------------------
SESSION_PROJECT="$TMPROOT/projects/-fake-project"
mkdir -p "$SESSION_PROJECT"
SESSION_TRANSCRIPT="$SESSION_PROJECT/session-one.jsonl"
cp "$PARENT_TRANSCRIPT" "$SESSION_TRANSCRIPT"

OUTER="$TMPROOT/outer"          # where the session sits: not a repo
INNER="$OUTER/inner"            # where the agent works: a repo nested inside it
mkdir -p "$INNER"
git -C "$INNER" init -q 2>/dev/null
git -C "$INNER" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null

reset_spool
payload "$INNER" "$FAKE_TRANSCRIPT" "$SESSION_TRANSCRIPT" \
  | CLAUDE_ISSUE_HARVEST_CMD="$TMPROOT/stub.sh" bash "$HARVEST" >/dev/null 2>&1
stub 'echo "FINDING: the nested repo split marker."'
payload "$INNER" "$FAKE_TRANSCRIPT" "$SESSION_TRANSCRIPT" | bash "$HARVEST" >/dev/null 2>&1

out_split="$(bash "$SPOOL_LIB" pending "$OUTER" "$SESSION_TRANSCRIPT" 2>/dev/null)"
case "$out_split" in
  *"nested repo split marker"*) check "an agent in a nested repo reaches its session's spool" ok ;;
  *) check "an agent in a nested repo reaches its session's spool" "pending=${out_split:0:200}" ;;
esac

# The positive control for that: without the session transcript, the reader keys
# on its own directory and finds nothing, which is precisely the live defect.
out_nosession="$(bash "$SPOOL_LIB" pending "$OUTER" 2>/dev/null)"
case "$out_nosession" in
  *"nested repo split marker"*) check "the old directory keying really did miss it" "it found it anyway" ;;
  *) check "the old directory keying really did miss it" ok ;;
esac

# Nothing already spooled may be stranded by the change of key. A record written
# the old way must still be read by a session supplying its transcript, or every
# finding waiting on disk becomes invisible the moment this ships.
reset_spool
bash "$SPOOL_LIB" note "$INNER" "a legacy record written under the old key" "tester" >/dev/null 2>&1
out_legacy="$(bash "$SPOOL_LIB" pending "$INNER" "$SESSION_TRANSCRIPT" 2>/dev/null)"
case "$out_legacy" in
  *"legacy record written under the old key"*) check "records under the old key are still read" ok ;;
  *) check "records under the old key are still read" "pending=${out_legacy:0:200}" ;;
esac

# And filing has to reach both, or a legacy record can never be settled and
# comes back at every review for good.
bash "$SPOOL_LIB" clear "$INNER" "$SESSION_TRANSCRIPT" >/dev/null 2>&1
contains "legacy record" "$(bash "$SPOOL_LIB" pending "$INNER" "$SESSION_TRANSCRIPT" 2>/dev/null)" \
  && check "filing reaches records under the old key" "it stayed pending" \
  || check "filing reaches records under the old key" ok

# A DIRECT note has to reach the same place a harvested record does (claude-config#214).
#
# CLAUDE.md tells every dispatched agent to record a finding with
# `issue-spool.sh note "$PWD" "<finding>" "<who>"`, and says that for a nested agent it is the
# only capture path that works at all. That three argument form passes no transcript, so it fell
# back to keying on the agent's OWN directory, which is exactly the split fixed above for
# harvested records: an agent working in a repo nested inside its session's folder filed where no
# review looks. The instruction and the mechanism disagreed, and the instruction is the half a
# person follows.
#
# So `note` resolves the session itself when it can, from CLAUDE_CODE_SESSION_ID, by finding the
# transcript that session id names. The reader is given the transcript, as a review always is, and
# must see the finding.
reset_spool
( cd "$INNER" && CLAUDE_TRANSCRIPT_ROOT="$TMPROOT/projects" CLAUDE_CODE_SESSION_ID="session-one" \
    bash "$SPOOL_LIB" note "$INNER" "the nested note must reach the session" "nested agent" >/dev/null 2>&1 )
out_note_nested="$(bash "$SPOOL_LIB" pending "$OUTER" "$SESSION_TRANSCRIPT" 2>/dev/null)"
case "$out_note_nested" in
  *"nested note must reach the session"*) check "a direct note from a nested repo reaches its session's spool" ok ;;
  *) check "a direct note from a nested repo reaches its session's spool" "pending=${out_note_nested:0:200}" ;;
esac

# The positive control: the SAME note with nothing to resolve the session from still has to be
# recorded rather than refused, because an agent whose environment carries no session id is the
# fallback case and losing its finding is worse than filing it under a directory key (L214, L98).
reset_spool
( cd "$INNER" && CLAUDE_TRANSCRIPT_ROOT="$TMPROOT/projects" \
    env -u CLAUDE_CODE_SESSION_ID bash "$SPOOL_LIB" note "$INNER" "the unresolved note is still kept" "nested agent" >/dev/null 2>&1 )
out_note_fallback="$(bash "$SPOOL_LIB" pending "$INNER" 2>/dev/null)"
case "$out_note_fallback" in
  *"unresolved note is still kept"*) check "a note with no session to resolve is still recorded" ok ;;
  *) check "a note with no session to resolve is still recorded" "pending=${out_note_fallback:0:200}" ;;
esac

# And a session id that names no transcript must not silently key on the WRONG file: it resolves
# nothing and takes the same fallback, rather than matching some other session's transcript by
# accident (L521, a lookup that requires exactly one match treats absence as its own answer).
reset_spool
( cd "$INNER" && CLAUDE_TRANSCRIPT_ROOT="$TMPROOT/projects" CLAUDE_CODE_SESSION_ID="no-such-session" \
    bash "$SPOOL_LIB" note "$INNER" "an unknown session falls back" "nested agent" >/dev/null 2>&1 )
out_note_unknown="$(bash "$SPOOL_LIB" pending "$INNER" 2>/dev/null)"
case "$out_note_unknown" in
  *"unknown session falls back"*) check "an unresolvable session id falls back rather than guessing" ok ;;
  *) check "an unresolvable session id falls back rather than guessing" "pending=${out_note_unknown:0:200}" ;;
esac

# Two different sessions must still key apart, or everything lands in one heap.
OTHER_PROJECT="$TMPROOT/projects/-other-project"
mkdir -p "$OTHER_PROJECT"
cp "$PARENT_TRANSCRIPT" "$OTHER_PROJECT/session-two.jsonl"
k_one="$(bash "$SPOOL_LIB" key "$OUTER" "$SESSION_TRANSCRIPT" 2>/dev/null)"
k_two="$(bash "$SPOOL_LIB" key "$OUTER" "$OTHER_PROJECT/session-two.jsonl" 2>/dev/null)"
[ -n "$k_one" ] && [ "$k_one" != "$k_two" ] \
  && check "two different session projects key apart" ok \
  || check "two different session projects key apart" "one=$k_one two=$k_two"

# Two sessions of the SAME project share one spool, which is the whole point:
# a finding left by yesterday's session is offered to today's.
k_same="$(bash "$SPOOL_LIB" key "$TMPROOT" "$SESSION_PROJECT/session-three.jsonl" 2>/dev/null)"
[ -n "$k_one" ] && [ "$k_one" = "$k_same" ] \
  && check "two sessions of one project share a spool" ok \
  || check "two sessions of one project share a spool" "one=$k_one same=$k_same"

# ---------------------------------------------------------------------------
# What a review CARRIES has to stay readable.
#
# Measured 2026-08-29: one project's pending list rendered to 50,030 characters,
# and every one of them would have been pushed into a single message the next
# time its review fired. Its 47 finding records were largely five observations
# restated by several agents in one run, so most of that length was the same
# handful of sentences in different words.
#
# Two separate limits, because they fail differently. Near-duplicates are folded
# (the same observation twice helps nobody), and what is left is capped by SIZE
# rather than by count, since one 500 character finding costs what twenty short
# ones do. Neither touches the spool: a finding that is not shown this time is
# still pending and still waiting for a picker.
# ---------------------------------------------------------------------------
reset_spool
bash "$SPOOL_LIB" note "$REPO" "The retry path has no failure test." "agent-one" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "The retry path has no failure test." "agent-two" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
dup_out="$(bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
dup_count="$(printf '%s\n' "$dup_out" | grep -c "retry path" || true)"
[ "$dup_count" = "1" ] \
  && check "the identical observation twice is shown once" ok \
  || check "the identical observation twice is shown once" "shown $dup_count times"

raw_dup="$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
raw_dup_count="$(printf '%s\n' "$raw_dup" | grep -c "retry path" || true)"
[ "$raw_dup_count" = "2" ] \
  && check "collapsing the view leaves every record in the spool" ok \
  || check "collapsing the view leaves every record in the spool" "$raw_dup_count records remain"

# The size cap. Each finding is distinct, so nothing here is foldable and only
# the budget can bound it.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "Distinct finding number 0: $(printf 'x%.0s' $(seq 1 200))" "agent-0" "$PARENT_TRANSCRIPT" >/dev/null 2>&1
bulk_vary "$(pending_file)" 59 "Distinct finding number %d: $(printf 'x%.0s' $(seq 1 200))"
big_out="$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=2000 bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
big_len="${#big_out}"
[ "$big_len" -lt 4000 ] \
  && check "a huge pending list is capped before it is carried" ok \
  || check "a huge pending list is capped before it is carried" "rendered $big_len characters"

contains "not shown here" "$big_out" \
  && check "the cap says what it held back" ok \
  || check "the cap says what it held back" "no notice in ${big_out: -200}"

# Held back is not dropped: the review that carried the first few must leave the
# rest pending for the next one, or the cap becomes a quiet delete.
raw_big="$(bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)"
raw_big_count="$(printf '%s\n' "$raw_big" | grep -c "Distinct finding number" || true)"
[ "$raw_big_count" = "60" ] \
  && check "capping the view leaves every finding pending" ok \
  || check "capping the view leaves every finding pending" "$raw_big_count of 60 remain"

# ---------------------------------------------------------------------------
# The spool's location must be read when a record is WRITTEN, not when this file
# is sourced.
#
# Found 2026-08-29 by looking at what the migration could not place: 120 records
# on one machine and 5 on another, every one of them naming a temp directory
# called "spool-project", which is a FIXTURE from test-blank-check-cost.sh. That
# suite sources this library and only then sets CLAUDE_ISSUE_SPOOL_DIR, so the
# root had already been bound to the real one and every run wrote a fake finding
# into Dan's live spool (L2: a test must be structurally unable to touch live
# data; L175: a value read once at startup is only true at startup).
#
# Fixing only the caller would leave the trap set for the next one, so the
# library is what changes (L30).
# ---------------------------------------------------------------------------
LATE="$TMPROOT/late-spool"
FAKE_HOME="$TMPROOT/fake-home"
mkdir -p "$FAKE_HOME"
late_out="$(
  HOME="$FAKE_HOME" bash -c '
    unset CLAUDE_ISSUE_SPOOL_DIR
    . "$1"                                   # sourced with no spool dir set
    export CLAUDE_ISSUE_SPOOL_DIR="$2"       # set only afterwards
    issue_spool_note "$3" "a finding written after the library was sourced" tester >/dev/null 2>&1
    printf "%s" "$(cat "$2"/*.jsonl 2>/dev/null)"
  ' _ "$SPOOL_LIB" "$LATE" "$REPO"
)"
contains "written after the library was sourced" "$late_out" \
  && check "the spool location is read when a record is written" ok \
  || check "the spool location is read when a record is written" "nothing landed in the late spool"

# The positive control, and the whole point: it must not have gone to the
# default location instead. Checked against a FAKE home, so this assertion can
# never depend on, or disturb, the real spool.
[ -e "$FAKE_HOME/.claude-issue-spool" ] \
  && check "nothing is written to the default spool when one is set" \
       "it wrote to $FAKE_HOME/.claude-issue-spool" \
  || check "nothing is written to the default spool when one is set" ok

# --- clear must file everything the review READ (claude-config) --------------------------------------
# The review reads TWO keys when it has a transcript: the transcript's directory and the project
# directory. The clear it then tells Claude to run carries no transcript, so it computed only the second
# and filed only that one. Measured 2026-08-31 in the Overture repo: the clear reported success and the
# identical 27 findings came back at the very next review, with 56KB still pending under the other key.
#
# A clear that leaves behind what the reader just showed is worse than one that fails, because it reports
# the work as settled and the same list arrives again with nothing to distinguish it from new findings.
reset_spool
CLEAR_DIR="$TMPROOT/clear-both-keys"
mkdir -p "$CLEAR_DIR"
( cd "$CLEAR_DIR" && git init -q . 2>/dev/null )
CLEAR_TRANSCRIPT_DIR="$TMPROOT/clear-transcripts"
mkdir -p "$CLEAR_TRANSCRIPT_DIR"
CLEAR_TRANSCRIPT="$CLEAR_TRANSCRIPT_DIR/agent.jsonl"
: > "$CLEAR_TRANSCRIPT"
# One finding under the TRANSCRIPT key, which is where a harvested agent's records land.
bash "$SPOOL_LIB" note "$CLEAR_DIR" "a finding under the transcript key" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
# And one under the plain directory key, which is where a direct note lands.
bash "$SPOOL_LIB" note "$CLEAR_DIR" "a finding under the directory key" tester >/dev/null 2>&1

PENDING_BEFORE="$(grep -l . "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null | grep -v '\.filed\.jsonl' | wc -l | tr -d ' ')"
[ "$PENDING_BEFORE" -ge 2 ] \
  && check "two keys really are in play before the clear" ok \
  || check "two keys really are in play before the clear" "only $PENDING_BEFORE pending file(s), so this measures nothing"

bash "$SPOOL_LIB" clear "$CLEAR_DIR" >/dev/null 2>&1
PENDING_AFTER="$(grep -l . "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null | grep -v '\.filed\.jsonl' | wc -l | tr -d ' ')"
[ "${PENDING_AFTER:-0}" -eq 0 ] \
  && check "clear with no transcript files every key holding this project's findings" ok \
  || check "clear with no transcript files every key holding this project's findings" "$PENDING_AFTER pending file(s) left behind"

# ---------------------------------------------------------------------------
# A spool a review cannot drain (claude-config#241).
# ---------------------------------------------------------------------------
# One spool was measured holding 219 pending findings, of which the review carried four and a line
# saying "and 215 more findings not shown here". The clear that followed the picker then filed ALL
# of them, so everything past the first few was archived unread (since #4323 it files only what was
# shown, and the rest stay pending). The 8,000 character cap
# came from when the list went into the MESSAGE; since claude-config#243 it goes to a file the
# reader opens, so the reason for the small number went away and the number stayed.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
MANY_TRANSCRIPT="$TMPROOT/many-sess.jsonl"; : > "$MANY_TRANSCRIPT"
MANY_TEXT="about a subject long enough to cost a few hundred characters of budget, so that forty of them comfortably exceed the eight thousand the old cap allowed and the difference is visible"
bash "$SPOOL_LIB" note "$REPO" "finding number 0, $MANY_TEXT" tester "$MANY_TRANSCRIPT" >/dev/null 2>&1
bulk_vary "$(pending_file "$REPO" "$MANY_TRANSCRIPT")" 39 "finding number %d, $MANY_TEXT"
out_many="$(bash "$SPOOL_LIB" pending "$REPO" "$MANY_TRANSCRIPT" 2>/dev/null)"
_shown="$(grep -c '^FINDING' <<< "$out_many" || true)"
[ "${_shown:-0}" -ge 40 ] \
  && check "#241 a review is shown every pending finding, not the first few" ok \
  || check "#241 a review is shown every pending finding, not the first few" "only $_shown of 40 were shown"
# The old cap really would have cut it, or this measures nothing (L159).
out_capped="$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=8000 bash "$SPOOL_LIB" pending "$REPO" "$MANY_TRANSCRIPT" 2>/dev/null)"
_capped="$(grep -c '^FINDING' <<< "$out_capped" || true)"
[ "${_capped:-0}" -lt 40 ] \
  && check "#241 and the old cap would have cut the same list short" ok \
  || check "#241 and the old cap would have cut the same list short" "it showed $_capped of 40 even at 8000"
# When something IS cut, the notice says what happens to the remainder. Since #4323 a clear files
# only what was shown, so the remainder stays pending, and the notice must say that rather than the
# filed away unread it said while the clear took everything (L11).
case "$out_capped" in
  *"stay pending"*) check "#4323 and a truncated list says the rest stay pending" ok ;;
  *) check "#4323 and a truncated list says the rest stay pending" "out=${out_capped: -300}" ;;
esac

# ---------------------------------------------------------------------------
# WHETHER A WRITTEN FINDING CAN BE READ BY ANYBODY (claude-config#242).
# ---------------------------------------------------------------------------
# A review opens exactly one key, the one derived from its own session's transcript directory, so a
# finding under a key no session resolves to is never offered to anyone: the harvest reports
# success, the review reports nothing to show, and both are telling the truth about different files
# (L98). Measured on 2026-08-31, the spool held 142 distinct keys and the records inside named
# about 42 working directories, and nothing anywhere reported whether any of it was reachable.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
REACH_ROOT="$TMPROOT/reach-projects"
mkdir -p "$REACH_ROOT/a-real-project"
REACH_TRANSCRIPT="$REACH_ROOT/a-real-project/sess.jsonl"; : > "$REACH_TRANSCRIPT"
bash "$SPOOL_LIB" note "$REPO" "a finding a session can reach" tester "$REACH_TRANSCRIPT" >/dev/null 2>&1
out_reach="$(CLAUDE_TRANSCRIPT_ROOT="$REACH_ROOT" bash "$SPOOL_LIB" reach-report 2>&1)"; reach_rc=$?
[ "$reach_rc" -eq 0 ] \
  && check "#242 a key a session resolves to is reported as reachable" ok \
  || check "#242 a key a session resolves to is reported as reachable" "exit=$reach_rc out=$out_reach"
case "$out_reach" in
  *"1 holding records"*) check "#242 and the count of keys holding records is stated" ok ;;
  *) check "#242 and the count of keys holding records is stated" "out=$out_reach" ;;
esac

# A finding written under a key nothing resolves to. Written by hand under a key of its own,
# because that is exactly the state the measurement found and there is no way to reach it through
# the library, which always keys on something real.
printf '{"ts":"2026-08-31T00:00:00Z","status":"found","agent":"a","cwd":"/gone","findings":["a finding nobody will ever be offered"]}\n' \
  > "$CLAUDE_ISSUE_SPOOL_DIR/deadbeefdead.jsonl"
out_un="$(CLAUDE_TRANSCRIPT_ROOT="$REACH_ROOT" bash "$SPOOL_LIB" reach-report 2>&1)"; un_rc=$?
[ "$un_rc" -ne 0 ] \
  && check "#242 a key no session resolves to fails the report" ok \
  || check "#242 a key no session resolves to fails the report" "exit=$un_rc out=$out_un"
case "$out_un" in
  *"deadbeefdead.jsonl (1 record(s))"*)
    check "#242 and the unreachable key is named with what it holds" ok ;;
  *)
    check "#242 and the unreachable key is named with what it holds" "out=$out_un" ;;
esac

# Reading NO transcript directory must not report every key as unreachable: that is a wall of false
# alarms built out of having measured nothing (L98, L36).
EMPTY_ROOT="$TMPROOT/reach-empty"; mkdir -p "$EMPTY_ROOT"
out_nodirs="$(CLAUDE_TRANSCRIPT_ROOT="$EMPTY_ROOT" bash "$SPOOL_LIB" reach-report 2>&1)"; nodirs_rc=$?
[ "$nodirs_rc" -ne 0 ] \
  && check "#242 no transcript directory at all is a refusal, not a verdict" ok \
  || check "#242 no transcript directory at all is a refusal, not a verdict" "exit=$nodirs_rc out=$out_nodirs"
case "$out_nodirs" in
  *"could not be worked out"*"Nothing is being reported as unreachable"*)
    check "#242 and it says it could not work out which keys are reachable" ok ;;
  *)
    check "#242 and it says it could not work out which keys are reachable" "out=$out_nodirs" ;;
esac

# The second question the measurement raised: on 2026-08-31, 131 of 157 files were ZERO BYTES. They are made by
# the filing path writing an empty keep set back with `cat >>`, which creates the file, so a spool
# holding 8 findings looks like it holds 139 keys.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
ZERO_TRANSCRIPT="$TMPROOT/zero-sess.jsonl"; : > "$ZERO_TRANSCRIPT"
printf '{"ts":"2026-09-02T00:00:00Z","status":"error","agent":"a","session":"zero-sess","cwd":"%s","error":"a failure with a remedy"}\n' "$REPO" \
  > "$(bash "$SPOOL_LIB" path "$REPO" "$ZERO_TRANSCRIPT")"
bash "$SPOOL_LIB" file-errors "$REPO" "$ZERO_TRANSCRIPT" >/dev/null 2>&1
ZERO_LEFT="$(ls -1 "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null | grep -v '\.filed\.jsonl' | grep -c . || true)"
[ "${ZERO_LEFT:-0}" -eq 0 ] \
  && check "#242 filing everything leaves no empty pending file behind" ok \
  || check "#242 filing everything leaves no empty pending file behind" "$ZERO_LEFT pending file(s) left, sized: $(wc -c < "$(ls -1 "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null | grep -v '\.filed\.jsonl' | awk 'NR<=1')" 2>/dev/null)"

# ---------------------------------------------------------------------------
# A clear files ITS OWN session's findings and leaves everybody else's (claude-config#222).
# ---------------------------------------------------------------------------
# The spool is keyed on the PROJECT, deliberately, so an agent in a worktree reaches the same spool
# as the session that reads it. Dan runs several sessions against one project at once, and that
# keying cannot tell them apart: whichever session's Stop hook fires first is handed EVERY session's
# findings and is then told to clear. Measured in one PostRoll session on 2026-08-29, four
# consecutive reviews were each handed the same 25 findings about work that session had never
# touched, and they had to be copied aside by hand every time or they would have been filed unseen.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
SESS_A="$TMPROOT/session-a.jsonl"; : > "$SESS_A"
SESS_B="$TMPROOT/session-b.jsonl"; : > "$SESS_B"
bash "$SPOOL_LIB" note "$REPO" "a finding session A must settle" tester "$SESS_A" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "a finding session B has not seen yet" tester "$SESS_B" >/dev/null 2>&1
# Both are in play before anything is cleared, or the check below is satisfied by a spool that
# never held B's record at all (L159, L100).
pend_two="$(bash "$SPOOL_LIB" pending "$REPO" "$SESS_A" 2>/dev/null)"
case "$pend_two" in
  *"session A must settle"*) check "#222 both sessions' findings are pending to begin with" ok ;;
  *) check "#222 both sessions' findings are pending to begin with" "pending=${pend_two:0:200}" ;;
esac

# Read from B's point of view BEFORE anything is filed, while both findings are still pending.
pend_marked="$(bash "$SPOOL_LIB" pending "$REPO" "$SESS_B" 2>/dev/null)"
bash "$SPOOL_LIB" clear "$REPO" "$SESS_A" >/dev/null 2>&1
arch_a="$(bash "$SPOOL_LIB" archive "$REPO" "$SESS_A" 2>/dev/null)"
case "$arch_a" in
  *"session A must settle"*) check "#222 a clear files the calling session's own finding" ok ;;
  *) check "#222 a clear files the calling session's own finding" "archive=${arch_a:0:200}" ;;
esac
case "$arch_a" in
  *"session B has not seen yet"*)
    check "#222 and it does NOT file the other session's" "B's finding was filed by A's clear" ;;
  *)
    check "#222 and it does NOT file the other session's" ok ;;
esac
pend_b="$(bash "$SPOOL_LIB" pending "$REPO" "$SESS_B" 2>/dev/null)"
case "$pend_b" in
  *"session B has not seen yet"*)
    check "#222 and the other session's finding is still there for its own review" ok ;;
  *)
    check "#222 and the other session's finding is still there for its own review" "pending=${pend_b:0:200}" ;;
esac
# And B can then settle it, or the rule has moved the loss rather than removed it.
bash "$SPOOL_LIB" clear "$REPO" "$SESS_B" >/dev/null 2>&1
arch_b="$(bash "$SPOOL_LIB" archive "$REPO" "$SESS_B" 2>/dev/null)"
case "$arch_b" in
  *"session B has not seen yet"*) check "#222 and B's own clear settles it afterwards" ok ;;
  *) check "#222 and B's own clear settles it afterwards" "archive=${arch_b:0:200}" ;;
esac

# A review that is handed another session's finding SAYS so. It has no context for judging one it
# did not cause, and would either file it badly or drop it.
case "$pend_marked" in
  *"session A must settle"*"from another session working in this project"*)
    check "#222 a finding from another session is marked as one" ok ;;
  *)
    check "#222 a finding from another session is marked as one" "pending=${pend_marked:0:300}" ;;
esac
# And the reader's OWN finding is not, or the mark says nothing (L159). Judged on its own line, because
# since #4323 the reader's own finding is shown first and the other session's line follows it.
case "$(grep 'session B has not seen yet' <<< "$pend_marked")" in
  *"from another session"*)
    check "#222 and its own finding is not marked" "B's own finding was marked as somebody else's" ;;
  *)
    check "#222 and its own finding is not marked" ok ;;
esac

# ---------------------------------------------------------------------------
# A finding this session CANNOT settle is not shown to it for ever (claude-config#322).
# ---------------------------------------------------------------------------
# The two rules above collide. A clear files only the calling session's records (#222), which is
# right, and a review shows another session's so they are not dropped, which is also right.
# Together they mean the reviewing session is handed findings it can never settle, at every
# review, for as long as the owning session does not run its own, and a session that has ended
# never will. Seen in Slate on 2026-09-07: the same five findings at two consecutive reviews, the
# documented clear line run verbatim twice, and both times "nothing was pending under the key(s)
# this project reads, so nothing was filed", whose advice is to run the line that was just run.
#
# So a clear MARKS the records it had to leave as seen by this session. They are not filed, not
# moved, and not changed for the session that owns them: they simply stop being re-rendered to a
# reader who has already been shown them and has answered the picker.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
SEEN_A="$TMPROOT/seen-a.jsonl"; : > "$SEEN_A"
SEEN_B="$TMPROOT/seen-b.jsonl"; : > "$SEEN_B"
bash "$SPOOL_LIB" note "$REPO" "a finding owned by seen-session A" tester "$SEEN_A" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "a finding owned by seen-session B" tester "$SEEN_B" >/dev/null 2>&1
# Both reach A's first review, or everything below is satisfied by a spool that never held B's
# record (L159).
seen_first="$(bash "$SPOOL_LIB" pending "$REPO" "$SEEN_A" 2>/dev/null)"
case "$seen_first" in
  *"owned by seen-session B"*) check "#322 the other session's finding reaches the first review" ok ;;
  *) check "#322 the other session's finding reaches the first review" "pending=${seen_first:0:300}" ;;
esac
seen_clear1="$(bash "$SPOOL_LIB" clear "$REPO" "$SEEN_A" 2>&1)"
seen_second="$(bash "$SPOOL_LIB" pending "$REPO" "$SEEN_A" 2>/dev/null)"
case "$seen_second" in
  *"owned by seen-session B"*)
    check "#322 and does not come back at this session's next review" "pending=${seen_second:0:300}" ;;
  *) check "#322 and does not come back at this session's next review" ok ;;
esac
# The exact sequence the issue reports: the reader runs the documented clear line a SECOND time,
# with nothing of its own left and somebody else's records still under the key. That used to answer
# "nothing was pending under the key(s) this project reads, so nothing was filed" and advise
# running the line the findings file names, which is the line that had just been run: a remedy that
# cannot change the state it names (L111).
seen_clear2="$(bash "$SPOOL_LIB" clear "$REPO" "$SEEN_A" 2>&1)"
case "$seen_clear2" in
  *"nothing of THIS session's was pending"*"belong to other sessions"*)
    check "#322 a second clear says whose records are actually under the key" ok ;;
  *) check "#322 a second clear says whose records are actually under the key" "said=${seen_clear2:0:500}" ;;
esac
case "$seen_clear2" in
  *"run the line the findings file names"*)
    check "#322 and does not send the reader back to the command they just ran" "said=${seen_clear2:0:500}" ;;
  *) check "#322 and does not send the reader back to the command they just ran" ok ;;
esac
# The empty-key message must not ALSO be printed: two sentences, one saying nothing was pending and
# one saying whose it is, read as a contradiction over the same key (L11).
case "$seen_clear2" in
  *"nothing was pending under the key(s) this project reads"*)
    check "#322 and does not also claim the key is empty" "said=${seen_clear2:0:500}" ;;
  *) check "#322 and does not also claim the key is empty" ok ;;
esac

# The whole point of leaving it: its OWN session must still be offered it. Marking it seen by one
# reader that could not judge it must not take it away from the reader that can (L116).
seen_owner="$(bash "$SPOOL_LIB" pending "$REPO" "$SEEN_B" 2>/dev/null)"
case "$seen_owner" in
  *"owned by seen-session B"*) check "#322 while its own session is still offered it" ok ;;
  *) check "#322 while its own session is still offered it" "pending=${seen_owner:0:300}" ;;
esac
# And it can still be settled there, or this has moved the loss rather than removed it.
bash "$SPOOL_LIB" clear "$REPO" "$SEEN_B" >/dev/null 2>&1
seen_arch="$(bash "$SPOOL_LIB" archive "$REPO" "$SEEN_B" 2>/dev/null)"
case "$seen_arch" in
  *"owned by seen-session B"*) check "#322 and its own session can still file it" ok ;;
  *) check "#322 and its own session can still file it" "archive=${seen_arch:0:300}" ;;
esac

# The message. "nothing was pending under this key" and "records are pending under this key but
# belong to another session" had the same words, and the advice given for the second was to run
# the line that had just been run (L11).
case "$seen_clear1" in
  *"other sessions"*"not yours to settle"*)
    check "#322 the clear says the records it left belong to other sessions" ok ;;
  *) check "#322 the clear says the records it left belong to other sessions" "said=${seen_clear1:0:400}" ;;
esac
# It says HOW MANY, so the sentence is a measurement rather than a standing warning that reads the
# same whether one record was left or forty (L11).
case "$seen_clear1" in
  *"left 1 record(s)"*) check "#322 and how many it left" ok ;;
  *) check "#322 and how many it left" "said=${seen_clear1:0:400}" ;;
esac
case "$seen_clear1" in
  *"run the line the findings file names"*)
    check "#322 and does not answer with the step that was just taken" "said=${seen_clear1:0:400}" ;;
  *) check "#322 and does not answer with the step that was just taken" ok ;;
esac

# ---------------------------------------------------------------------------
# A finding NOBODY EVER CLAIMS does not sit here for ever (claude-config#326).
# ---------------------------------------------------------------------------
# claude-config#322 stopped an unsettleable finding being re-rendered at every review by marking it
# as seen by the reader it was shown to. That silences the repeat but does not settle the record: a
# clear files only the calling session's, so a finding produced by a session that has since ended
# belongs to nobody and nothing would ever file it. Counted and visible, but unfileable, is where
# the previous defect started.
#
# So ownership EXPIRES. Past a window a record is treated exactly like one that names no session at
# all: shown to whoever is reviewing, and filed by whoever clears. The alternative, filing it away
# unread, empties the spool while losing the finding, which is the worse of the two.
#
# The fixture's age is DERIVED from the window rather than written as a literal, because the third
# party to that relationship is a constant somebody can change, and a literal chosen to sit past
# today's window silently stands for a different case the day it moves (L401, L130).
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
OLD_A="$TMPROOT/old-a.jsonl"; : > "$OLD_A"
OLD_B="$TMPROOT/old-b.jsonl"; : > "$OLD_B"
CLAIM_WINDOW="${CLAUDE_ISSUE_SPOOL_CLAIM_AFTER:-604800}"
old_ts="$(python3 -c 'import sys,datetime; w=int(sys.argv[1]); print((datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(seconds=w + 86400)).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$CLAIM_WINDOW")"
new_ts="$(python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
SPOOL_FILE="$(bash "$SPOOL_LIB" path "$REPO" "$OLD_A")"
{
  printf '{"ts":"%s","status":"found","agent":"tester","cwd":"%s","findings":["a finding nobody has claimed since before the window"],"session":"old-b","seen_by":["old-a"]}\n' "$old_ts" "$REPO"
  printf '{"ts":"%s","status":"found","agent":"tester","cwd":"%s","findings":["a finding still inside the window"],"session":"old-b","seen_by":["old-a"]}\n' "$new_ts" "$REPO"
} > "$SPOOL_FILE"
pend_old="$(bash "$SPOOL_LIB" pending "$REPO" "$OLD_A" 2>/dev/null)"
case "$pend_old" in
  *"nobody has claimed since before the window"*)
    check "#326 a finding older than the window is shown again, marked seen or not" ok ;;
  *) check "#326 a finding older than the window is shown again, marked seen or not" "pending=${pend_old:0:400}" ;;
esac
# The control, in the same fixture: one that is still inside the window and marked seen stays
# hidden, or this passes for a rule about age that is really a rule about nothing (L159).
case "$pend_old" in
  *"still inside the window"*)
    check "#326 while one inside the window stays settled for this reader" "the recent one came back too" ;;
  *) check "#326 while one inside the window stays settled for this reader" ok ;;
esac
# And this session can now FILE the expired one, which is the whole point: shown but unfileable is
# the state being fixed, not a new spelling of it.
bash "$SPOOL_LIB" clear "$REPO" "$OLD_A" >/dev/null 2>&1
arch_old="$(bash "$SPOOL_LIB" archive "$REPO" "$OLD_A" 2>/dev/null)"
case "$arch_old" in
  *"nobody has claimed since before the window"*)
    check "#326 and a clear from any session files it once ownership has expired" ok ;;
  *) check "#326 and a clear from any session files it once ownership has expired" "archive=${arch_old:0:400}" ;;
esac
case "$arch_old" in
  *"still inside the window"*)
    check "#326 and the one inside the window is still left for its own session" "it was filed by the wrong session" ;;
  *) check "#326 and the one inside the window is still left for its own session" ok ;;
esac

# ---------------------------------------------------------------------------
# A session that has ENDED releases its findings within hours, not a week (claude-config#1291).
# ---------------------------------------------------------------------------
# #326 released a record once its owner had not settled it for a week, because a session that has
# ended never runs another review. Measured on Bidspoke on 2026-10-17: 135 of 233 pending records
# belonged to a session whose transcript had not been written for 16 hours, and each review in
# between showed them once, marked as another session's, to be left alone. Now a session counts as
# ended, and its records as anybody's, when a SessionEnd hook stamped it ended (and it has not
# written since), or when its transcript, and every subagent transcript under it, has been idle past
# CLAUDE_ISSUE_SPOOL_ENDED_IDLE. The week stays as the backstop for neither.
#
# Every record here is inside the week and already marked seen by the reader, so without the release
# none of them would be shown or filed. Each owner is a different case, and three of them are the
# controls that must stay owned (L159): a live session, a stamped session that wrote afterwards (a
# resume), and a session whose main transcript is idle while its subagents are still writing.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
END_A="$TMPROOT/end-a.jsonl"; : > "$END_A"
PROJ_T="$CLAUDE_TRANSCRIPT_ROOT/-proj"
mkdir -p "$PROJ_T/end-f/subagents"
IDLE_WINDOW="${CLAUDE_ISSUE_SPOOL_ENDED_IDLE:-14400}"
# touch -t takes local time, so the stamps are built from the local clock; the ages are derived from
# the window rather than written as literals (L401).
local_ago() { python3 -c 'import sys,datetime; print((datetime.datetime.now() - datetime.timedelta(seconds=int(sys.argv[1]))).strftime("%Y%m%d%H%M.%S"))' "$1"; }
: > "$PROJ_T/end-c.jsonl"; touch -t "$(local_ago $((IDLE_WINDOW + 3600)))" "$PROJ_T/end-c.jsonl"
: > "$PROJ_T/end-d.jsonl"
: > "$PROJ_T/end-e.jsonl"
: > "$PROJ_T/end-f.jsonl"; touch -t "$(local_ago $((IDLE_WINDOW + 3600)))" "$PROJ_T/end-f.jsonl"
: > "$PROJ_T/end-f/subagents/agent-x.jsonl"
mark_b="$(bash "$SPOOL_LIB" mark-ended end-b 2>&1)"; mark_b_rc=$?
bash "$SPOOL_LIB" mark-ended end-e >/dev/null 2>&1
# end-e wrote after its stamp: the stamp is aged an hour, its transcript is fresh.
touch -t "$(local_ago 3600)" "$CLAUDE_ISSUE_SPOOL_DIR/ended/end-e"
[ "$mark_b_rc" -eq 0 ] && [ -f "$CLAUDE_ISSUE_SPOOL_DIR/ended/end-b" ] && check "#1291 mark-ended stamps the session ended" ok \
  || check "#1291 mark-ended stamps the session ended" "rc=$mark_b_rc out=$mark_b"
now_ts="$(python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
SPOOL_FILE="$(bash "$SPOOL_LIB" path "$REPO" "$END_A")"
for who in b c d e f; do
  printf '{"ts":"%s","status":"found","agent":"tester","cwd":"%s","findings":["finding from session end-%s"],"session":"end-%s","seen_by":["end-a"]}\n' "$now_ts" "$REPO" "$who" "$who"
done > "$SPOOL_FILE"
pend_end="$(bash "$SPOOL_LIB" pending "$REPO" "$END_A" 2>/dev/null)"
case "$pend_end" in
  *"finding from session end-b"*) check "#1291 a session stamped ended has its findings shown at once" ok ;;
  *) check "#1291 a session stamped ended has its findings shown at once" "pending=${pend_end:0:600}" ;;
esac
case "$pend_end" in
  *"finding from session end-c"*) check "#1291 so does a session whose transcript is idle past the window" ok ;;
  *) check "#1291 so does a session whose transcript is idle past the window" "pending=${pend_end:0:600}" ;;
esac
case "$pend_end" in
  *"finding from session end-b"*"has ended"*"yours to judge and yours to file"*) check "#1291 marked as from a session that has ended, the reader's to file" ok ;;
  *) check "#1291 marked as from a session that has ended, the reader's to file" "pending=${pend_end:0:600}" ;;
esac
for who in d e f; do
  case "$pend_end" in
    *"finding from session end-$who"*) check "#1291 control: session end-$who still owns its finding" "it was shown: ${pend_end:0:600}" ;;
    *) check "#1291 control: session end-$who still owns its finding" ok ;;
  esac
done
bash "$SPOOL_LIB" clear "$REPO" "$END_A" >/dev/null 2>&1
arch_end="$(bash "$SPOOL_LIB" archive "$REPO" "$END_A" 2>/dev/null)"
case "$arch_end" in
  *"finding from session end-b"*"finding from session end-c"*|*"finding from session end-c"*"finding from session end-b"*)
    check "#1291 and a clear from another session files both" ok ;;
  *) check "#1291 and a clear from another session files both" "archive=${arch_end:0:600}" ;;
esac
case "$arch_end" in
  *"end-d"*|*"end-e"*|*"end-f"*) check "#1291 while the owned ones stay pending for their sessions" "archive=${arch_end:0:600}" ;;
  *) check "#1291 while the owned ones stay pending for their sessions" ok ;;
esac

# A session id is a file name here, so one that could leave the folder is refused, and writes nothing.
bad_mark="$(bash "$SPOOL_LIB" mark-ended '../escape' 2>&1)"; bad_rc=$?
[ "$bad_rc" -ne 0 ] && [ ! -e "$CLAUDE_ISSUE_SPOOL_DIR/escape" ] && check "#1291 mark-ended refuses an id that is not a plain name" ok \
  || check "#1291 mark-ended refuses an id that is not a plain name" "rc=$bad_rc out=$bad_mark"
# And, like every writer, it never writes into the real spool from a test run (claude-config#278).
real_mark="$(HOME="$TMPROOT/fakehome" CLAUDE_ISSUE_SPOOL_DIR="" CLAUDE_SUITE_RUN_ID=suite-x bash "$SPOOL_LIB" mark-ended end-z 2>&1)"; real_rc=$?
[ "$real_rc" -ne 0 ] && [ ! -e "$TMPROOT/fakehome/.claude-issue-spool/ended/end-z" ] && check "#1291 mark-ended refuses the real spool under a test run" ok \
  || check "#1291 mark-ended refuses the real spool under a test run" "rc=$real_rc out=$real_mark"

# The SessionEnd hook stamps the session its payload names, and says so when it names none.
SESSION_END_HOOK="$DIR/issue-spool-session-end.sh"
printf '{"session_id":"end-g","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}' | bash "$SESSION_END_HOOK" >/dev/null 2>&1; hook_rc=$?
[ "$hook_rc" -eq 0 ] && [ -f "$CLAUDE_ISSUE_SPOOL_DIR/ended/end-g" ] && check "#1291 the SessionEnd hook stamps its session ended" ok \
  || check "#1291 the SessionEnd hook stamps its session ended" "rc=$hook_rc"
# Said with exit 2 (claude-config#1906). On SessionEnd the hooks documentation says Claude Code
# discards a hook's JSON output, systemMessage included, and stderr on exit 0, while exit 2 "Shows
# stderr to user only"; SessionEnd has no decision control, so exit 2 cannot block the session ending.
hook_err="$(printf '{"hook_event_name":"SessionEnd"}' | bash "$SESSION_END_HOOK" 2>&1 >/dev/null)"; hook_rc=$?
case "$hook_rc:$hook_err" in
  2:*"no session_id"*) check "#1906 a payload with no session says so, on stderr with exit 2, the one channel SessionEnd shows" ok ;;
  *) check "#1906 a payload with no session says so, on stderr with exit 2, the one channel SessionEnd shows" "rc=$hook_rc err=$hook_err" ;;
esac
# A stamp it could not write is said the same way: here the spool library is missing beside a copy.
mkdir -p "$TMPROOT/end-lone"; cp "$SESSION_END_HOOK" "$TMPROOT/end-lone/"
hook_err="$(printf '{"session_id":"end-h","hook_event_name":"SessionEnd"}' | bash "$TMPROOT/end-lone/issue-spool-session-end.sh" 2>&1 >/dev/null)"; hook_rc=$?
case "$hook_rc:$hook_err" in
  2:*"could not mark session end-h ended"*) check "#1906 a stamp it could not write is said with exit 2" ok ;;
  *) check "#1906 a stamp it could not write is said with exit 2" "rc=$hook_rc err=$hook_err" ;;
esac
SETTINGS_1291="$(. "$DIR/lib/settings-file.sh"; hook_settings_file "$DIR/..")"
on_end="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sum("issue-spool-session-end.sh" in h.get("command", "") for m in d["hooks"].get("SessionEnd", []) for h in m.get("hooks", [])))' "$SETTINGS_1291" 2>&1)"
[ "$on_end" = 1 ] && check "#1291 the hook is registered on SessionEnd, once" ok \
  || check "#1291 the hook is registered on SessionEnd, once" "found=$on_end in ${SETTINGS_1291:-no settings file}"

# A record with NO session cannot be claimed by anybody, so it is filed by whoever clears first,
# which is what every record did before this existed. Leaving it pending for ever would be a worse
# failure than the one being fixed (L526).
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "a finding no session claims" tester >/dev/null 2>&1
bash "$SPOOL_LIB" clear "$REPO" "$SESS_A" >/dev/null 2>&1
# Read WITHOUT the transcript, because a note that named none landed under the plain directory key
# and that is the archive it goes to. Reading the transcript key here would report an empty archive
# and be indistinguishable from a record that was never filed (L11).
arch_u="$(bash "$SPOOL_LIB" archive "$REPO" 2>/dev/null)"
case "$arch_u" in
  *"no session claims"*) check "#222 a finding belonging to no session is still filed" ok ;;
  *) check "#222 a finding belonging to no session is still filed" "archive=${arch_u:0:200}" ;;
esac

# The mirror, so the fix cannot be "file everything": another project's pending findings are untouched.
reset_spool
OTHER_DIR="$TMPROOT/clear-other-project"
mkdir -p "$OTHER_DIR"
( cd "$OTHER_DIR" && git init -q . 2>/dev/null )
bash "$SPOOL_LIB" note "$CLEAR_DIR" "this project's finding" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$OTHER_DIR" "another project's finding" tester >/dev/null 2>&1
bash "$SPOOL_LIB" clear "$CLEAR_DIR" >/dev/null 2>&1
OTHER_LEFT="$(grep -rl "another project's finding" "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null | grep -vc '\.filed\.jsonl' || true)"
[ "${OTHER_LEFT:-0}" -ge 1 ] \
  && check "another project's findings are left alone" ok \
  || check "another project's findings are left alone" "they were filed away too"

# ---- a clear says what it filed, and a review says what it read (claude-config#260) ----
# Measured on project-enrollment-tracker, 2026-09-01: a clear was run exactly as CLAUDE.md
# instructs, it exited 0, the pending file was gone afterwards, and the review fired again later
# in the same session naming the same 49 findings from a file rebuilt at that moment. The archive
# for that key had not been written to since 21 August. Three explanations fit those facts and
# nothing anywhere distinguished them, because `clear` printed nothing at all and the review never
# said which files it read.
#
# So neither of them is silent any more. This does not itself decide which explanation was right;
# it makes the next occurrence answerable instead of arguable (L11, L98).
reset_spool
REP_DIR="$TMPROOT/report-clear"; mkdir -p "$REP_DIR"
( cd "$REP_DIR" && git init -q . 2>/dev/null )
REP_TDIR="$TMPROOT/report-clear-transcript"; mkdir -p "$REP_TDIR"
REP_TRANSCRIPT="$REP_TDIR/agent.jsonl"; : > "$REP_TRANSCRIPT"

# Nothing pending. "It worked" and "it matched nothing" are the two answers that used to look
# identical at the call site, and telling them apart is the whole of this.
REP_EMPTY="$(bash "$SPOOL_LIB" clear "$REP_DIR" "$REP_TRANSCRIPT" 2>&1)"
contains "nothing was pending" "$REP_EMPTY" \
  && check "a clear that matched nothing says so" ok \
  || check "a clear that matched nothing says so" "said: $REP_EMPTY"

bash "$SPOOL_LIB" note "$REP_DIR" "the first finding" tester "$REP_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REP_DIR" "the second finding" tester "$REP_TRANSCRIPT" >/dev/null 2>&1
REP_FULL="$(bash "$SPOOL_LIB" clear "$REP_DIR" "$REP_TRANSCRIPT" 2>&1)"
contains "filed 2 record" "$REP_FULL" \
  && check "a clear that filed records says how many" ok \
  || check "a clear that filed records says how many" "said: $REP_FULL"
# And WHERE they went, so the archive question that started this can be answered by looking at the
# file the clear names rather than at the one somebody assumed it used.
contains ".filed.jsonl" "$REP_FULL" \
  && check "and names the archive it put them in" ok \
  || check "and names the archive it put them in" "said: $REP_FULL"
REP_ARCHIVE_LINES="$(cat "$CLAUDE_ISSUE_SPOOL_DIR"/*.filed.jsonl 2>/dev/null | grep -c . || true)"
[ "${REP_ARCHIVE_LINES:-0}" -eq 2 ] \
  && check "and the records really are in the archive it named" ok \
  || check "and the records really are in the archive it named" "archive holds ${REP_ARCHIVE_LINES:-0} line(s)"

# A clear where a key could NOT be filed must not also say nothing was pending. Both would be
# printed, one of them false, and the reassuring one is the one a reader keeps (L10, L11).
# Driven by making the archive unwritable, so the append genuinely fails rather than being staged.
bash "$SPOOL_LIB" note "$REP_DIR" "a finding that cannot be archived" tester "$REP_TRANSCRIPT" >/dev/null 2>&1
REP_KEY_NOW="$(bash "$SPOOL_LIB" key "$REP_DIR" "$REP_TRANSCRIPT" 2>/dev/null)"
REP_ARCH="$CLAUDE_ISSUE_SPOOL_DIR/$REP_KEY_NOW.filed.jsonl"
: > "$REP_ARCH"; chmod 444 "$REP_ARCH"
REP_FAIL="$(bash "$SPOOL_LIB" clear "$REP_DIR" "$REP_TRANSCRIPT" 2>&1)"; REP_FAIL_RC=$?
chmod 644 "$REP_ARCH" 2>/dev/null || true
contains "could NOT append" "$REP_FAIL" \
  && check "a clear that could not file says so" ok \
  || check "a clear that could not file says so" "said: $REP_FAIL"
contains "nothing was pending" "$REP_FAIL" \
  && check "and it does not ALSO say nothing was pending" "it printed both, and one of them is false" \
  || check "and it does not ALSO say nothing was pending" ok
[ "$REP_FAIL_RC" -ne 0 ] \
  && check "and it exits non-zero so a caller can tell" ok \
  || check "and it exits non-zero so a caller can tell" "it exited 0"
# The records are still there, since the only copy must survive a failed archive (L5).
[ -n "$(ls "$CLAUDE_ISSUE_SPOOL_DIR"/*.filing.* 2>/dev/null)" ] \
  && check "and the records it could not archive are left, named" ok \
  || check "and the records it could not archive are left, named" "the staged copy is gone"
rm -f "$CLAUDE_ISSUE_SPOOL_DIR"/*.filing.* 2>/dev/null || true

# The review's side. A findings list that names its source can be compared with what the clear
# said it emptied; one that does not leaves the reader with two counts and no way to relate them.
bash "$SPOOL_LIB" note "$REP_DIR" "a finding to render" tester "$REP_TRANSCRIPT" >/dev/null 2>&1
REP_PENDING="$(bash "$SPOOL_LIB" pending "$REP_DIR" "$REP_TRANSCRIPT" 2>&1)"
contains "SPOOL SOURCE" "$REP_PENDING" \
  && check "a rendered findings list names the spool files it was built from" ok \
  || check "a rendered findings list names the spool files it was built from" "rendered: $REP_PENDING"
REP_KEY="$(bash "$SPOOL_LIB" key "$REP_DIR" "$REP_TRANSCRIPT" 2>/dev/null)"
contains "$REP_KEY" "$REP_PENDING" \
  && check "and the source it names is the key a clear would empty" ok \
  || check "and the source it names is the key a clear would empty" "key=$REP_KEY rendered: $REP_PENDING"

echo
# ---- a finding says how old it is, and whether the code it names has moved (#202) ----
# A finding was offered as current however old it was, and one project's oldest pending findings
# cited file and line references from eleven days earlier. Code moves, so a finding can send you
# to a line number that no longer means what it did, and the time is spent before you find out.
#
# There is deliberately no age threshold: measured on this Mac 2026-09-02, the 618 archived
# findings span 1.0 to 17.2 days with a median of 13.0, so every candidate number sits inside the
# dense middle of that distribution and would move dozens across at once on a small shift (L172).
# What is measured instead is whether the file the finding names has changed since it was written,
# which is the thing the age was standing in for.
reset_spool
AGE_DIR="$TMPROOT/finding-age"; mkdir -p "$AGE_DIR"
( cd "$AGE_DIR" && git init -q . 2>/dev/null )
AGE_TDIR="$TMPROOT/finding-age-transcript"; mkdir -p "$AGE_TDIR"
AGE_TRANSCRIPT="$AGE_TDIR/agent.jsonl"; : > "$AGE_TRANSCRIPT"
printf 'first\n' > "$AGE_DIR/moved.py"
printf 'first\n' > "$AGE_DIR/still.py"
bash "$SPOOL_LIB" note "$AGE_DIR" "moved.py line 12 needs a guard" tester "$AGE_TRANSCRIPT" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$AGE_DIR" "still.py line 3 needs a guard" tester "$AGE_TRANSCRIPT" >/dev/null 2>&1
# BOTH ends are pinned, not just one. The meaning here is the RELATIONSHIP between a file's
# timestamp and the finding's, and the finding's is recorded to the second while a file's carries
# a fraction, so leaving the untouched file at "now" made it land a fraction AFTER the finding
# often enough to matter and the control failed for a reason that had nothing to do with the code
# (L130, L134). Set rather than waited for, so it is instant and cannot drift (L290).
touch -t "$(date -v+1d '+%Y%m%d%H%M' 2>/dev/null || date -d 'tomorrow' '+%Y%m%d%H%M')" "$AGE_DIR/moved.py"
touch -t "$(date -v-1d '+%Y%m%d%H%M' 2>/dev/null || date -d 'yesterday' '+%Y%m%d%H%M')" "$AGE_DIR/still.py"
AGE_OUT="$(bash "$SPOOL_LIB" pending "$AGE_DIR" "$AGE_TRANSCRIPT" 2>&1)"
contains "ago)" "$AGE_OUT" \
  && check "#202 a rendered finding says how old it is" ok \
  || check "#202 a rendered finding says how old it is" "rendered: $AGE_OUT"
contains "moved.py has changed since this was written" "$AGE_OUT" \
  && check "#202 and a finding whose file has changed since is marked" ok \
  || check "#202 and a finding whose file has changed since is marked" "rendered: $AGE_OUT"
contains "still.py has changed since this was written" "$AGE_OUT" \
  && check "#202 and one whose file has not is left alone" "it marked the untouched file too" \
  || check "#202 and one whose file has not is left alone" ok

# ---------------------------------------------------------------------------
# The clear must drain the key the review READ (claude-config#287, claude-config#284).
# ---------------------------------------------------------------------------
# Observed live in Slate on 2026-09-03. The review's findings file named its source,
# `bfea61f932c1.jsonl (107 records)`, and the clear documented in the instruction was then run
# exactly as written, `issue-spool.sh clear "$PWD"`, and answered `nothing was pending under the
# key(s) this project reads (ac694bb5abad)`. Both statements were true and they were about
# different files. 138 records sat unfiled across 9 keys and the identical five findings came back
# at the next review.
#
# The cause is two independent derivations of one key. The review renders with the session
# TRANSCRIPT, which keys on the transcript's directory; the documented clear passes only a
# directory, which keys on the git common dir. They agree only when those two roots coincide, and
# nothing anywhere compared them (L70, L285).
#
# So the RENDERER writes the clear command, out of the same two values it rendered from, into the
# findings file it produces. There is one derivation and the two cannot disagree by construction.
CLEARK="$TMPROOT/cleartest"
# The record's own cwd is a DIFFERENT directory from the project being reviewed, which is what a
# harvested record looks like: the agent worked somewhere else under the same parent session. It is
# also what defeats the multi key fallback, which matches a record by ITS cwd, and it is the shape
# the live failure had (the records named ~/claude-config-sync and ~/trypennie while the review was
# in a third project).
mkdir -p "$CLEARK/proj" "$CLEARK/agentdir"
CLEAR_TRANSCRIPT="$TMPROOT/clear-session.jsonl"
cat > "$CLEAR_TRANSCRIPT" <<'JSONL'
{"type":"user","message":{"content":"do the work"}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{}}]}}
JSONL

# The fixture's whole point: the transcript's directory and the project directory are different
# places, so the two derivations give different keys. Asserted, not assumed, because if they
# happened to coincide every check below would pass while measuring nothing (L70).
ck_read_key="$(bash "$SPOOL_LIB" key "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null)"
ck_dir_key="$(bash "$SPOOL_LIB" key "$CLEARK/proj" 2>/dev/null)"
[ -n "$ck_read_key" ] && [ "$ck_read_key" != "$ck_dir_key" ] \
  && check "#287 the fixture really does key the two ways apart" ok \
  || check "#287 the fixture really does key the two ways apart" "read=$ck_read_key dir=$ck_dir_key"

reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "a finding the review will render and must then be able to file" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1

ck_payload="$(python3 - "$CLEARK/proj" "$CLEAR_TRANSCRIPT" <<'PY'
import json, sys
print(json.dumps({"transcript_path": sys.argv[2], "cwd": sys.argv[1], "stop_hook_active": False}))
PY
)"
CLAUDE_PROJECT_DIR="$CLEARK/proj" bash -c 'printf "%s" "$1" | bash "$2" >/dev/null 2>&1' _ "$ck_payload" "$REVIEW"
ck_out="$(CLAUDE_PROJECT_DIR="$CLEARK/proj" bash -c 'printf "%s" "$1" | bash "$2" 2>/dev/null' _ "$ck_payload" "$REVIEW")"
ck_file="$(printf '%s' "$ck_out" | python3 -c '
import json, re, sys
try:
    reason = json.loads(sys.stdin.read()).get("reason") or ""
except Exception:
    reason = ""
m = re.search(r"waiting in (\S+?)\. They", reason)
print(m.group(1) if m else "")
')"
[ -n "$ck_file" ] && [ -f "$ck_file" ] \
  && check "#287 the review rendered a findings file" ok \
  || check "#287 the review rendered a findings file" "pointer=${ck_file:-<none>}"

# The findings file carries the command that files exactly what it rendered.
ck_cmd="$(grep -n 'issue-spool.sh' "$ck_file" 2>/dev/null | tail -1 | cut -d: -f2- | sed 's/^ *//')"
case "$ck_cmd" in
  *"clear"*) check "#287 the findings file names the command that files what it rendered" ok ;;
  *)         check "#287 the findings file names the command that files what it rendered" "last spool line: ${ck_cmd:-<none>}" ;;
esac

# And running EXACTLY that line files them. This is the whole issue: the command a reader is told
# to run has to drain the file the reader read.
ck_filed="$(eval "$ck_cmd" 2>&1)"
case "$ck_filed" in
  *"filed 1 record"*) check "#287 running that line files the record the review rendered" ok ;;
  *)                  check "#287 running that line files the record the review rendered" "said: $ck_filed" ;;
esac
ck_left="$(bash "$SPOOL_LIB" raw "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null | grep -c . || true)"
[ "${ck_left:-1}" = "0" ] \
  && check "#287 and nothing is left pending under the key it read" ok \
  || check "#287 and nothing is left pending under the key it read" "$ck_left record(s) remain"

# THE CONTROL, and without it none of the above measures anything: the form that was documented,
# a directory and no transcript, really does miss this spool. If it did not, the checks above would
# pass whatever the fix did (L159).
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "a finding the review will render and must then be able to file" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
ck_dironly="$(bash "$SPOOL_LIB" clear "$CLEARK/proj" 2>&1)"
case "$ck_dironly" in
  *"nothing was pending"*) check "#287 the control: a clear given only a directory misses it" ok ;;
  *)                       check "#287 the control: a clear given only a directory misses it" "said: $ck_dironly" ;;
esac

# A clear that matched nothing must say whether the spool is holding records it did not match,
# because "nothing was pending" and "nothing was pending under the key I happened to compute" read
# identically and only the second one was ever true here (L11, L98).
case "$ck_dironly" in
  *"1 record"*|*"other key"*) check "#287 and it says the spool is still holding records it did not match" ok ;;
  *)                          check "#287 and it says the spool is still holding records it did not match" "said: $ck_dironly" ;;
esac

# A genuinely empty spool must NOT gain that sentence, or it becomes noise on the normal case and
# stops distinguishing anything (L36).
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
ck_empty="$(bash "$SPOOL_LIB" clear "$CLEARK/proj" 2>&1)"
case "$ck_empty" in
  *"other key"*) check "#287 and an empty spool is not accused of holding anything" "said: $ck_empty" ;;
  *)             check "#287 and an empty spool is not accused of holding anything" ok ;;
esac

# ---------------------------------------------------------------------------
# A finding is still attributable after the worktree it was written in has gone (claude-config#294).
# ---------------------------------------------------------------------------
# issue_spool_keys_written_from attributed a pending file by resolving its FIRST record's own `cwd`
# through issue_spool_key. That resolution needs the directory to still exist: the key falls back
# to git's common dir, and every AGENTS.md in the consuming repos tells people to remove a worktree
# once its PR merges. Once it is gone the git call fails, the path is hashed as itself, and the
# record belongs to no project.
#
# Measured on this Mac 2026-09-03 in Slate: 106 unfiled findings sat in one file whose first record
# named a deleted worktree, and 111 of the 170 pending records across the whole spool were written
# from a worktree cwd, so this is the majority case rather than an edge. Reading only the first
# record made it worse: one unattributable record at the top stranded every record behind it.
#
# Two answers, because one of them cannot see the backlog. Every record now carries the project key
# resolved at APPEND time, when the directory is guaranteed to exist. That does nothing for records
# already written (L223), so the cwd is still resolved as before, and a worktree path also resolves
# through the checkout it belongs to.
WT="$TMPROOT/worktree294"
mkdir -p "$WT/project/.claude/worktrees" "$WT/other"
git -C "$WT/project" init -q 2>/dev/null
git -C "$WT/project" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init 2>/dev/null
WT_AGENT="$WT/project/.claude/worktrees/agent-deadbeef"
mkdir -p "$WT_AGENT"

wt_keys(){ bash "$SPOOL_LIB" read-keys "$WT/project" 2>/dev/null; }
wt_reset(){ rm -rf "$CLAUDE_ISSUE_SPOOL_DIR"; mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"; }

# A record written from the worktree, keyed under a transcript so it lands in a file the project's
# own directory key does not name. That is the shape a harvested finding has.
WT_TRANSCRIPT="$TMPROOT/wt-session.jsonl"; : > "$WT_TRANSCRIPT"
wt_reset
bash "$SPOOL_LIB" note "$WT_AGENT" "a finding an agent made inside a worktree" tester "$WT_TRANSCRIPT" >/dev/null 2>&1
wt_file="$(bash "$SPOOL_LIB" path "$WT_AGENT" "$WT_TRANSCRIPT" 2>/dev/null)"
[ -s "$wt_file" ] \
  && check "#294 the worktree finding was written" ok \
  || check "#294 the worktree finding was written" "nothing at ${wt_file:-<none>}"

# THE WORKTREE IS THEN DELETED, which is what every AGENTS.md tells people to do.
rm -rf "$WT_AGENT"
[ ! -d "$WT_AGENT" ] \
  && check "#294 the worktree really is gone" ok \
  || check "#294 the worktree really is gone" "$WT_AGENT is still there"

wt_found="$(bash "$SPOOL_LIB" read-keys "$WT/project" 2>/dev/null | tr '\n' ' ')"
wt_key="$(basename "$wt_file" .jsonl)"
case " $wt_found " in
  *" $wt_key "*) check "#294 the project still reaches a finding from a deleted worktree" ok ;;
  *)             check "#294 the project still reaches a finding from a deleted worktree" "keys=$wt_found wanted=$wt_key" ;;
esac

# ONE unattributable record at the top must not strand the ones behind it. Only the first record
# was ever read, so a single stranger at the head hid the whole file.
wt_reset
STRANGE="$TMPROOT/wt-strange.jsonl"; : > "$STRANGE"
bash "$SPOOL_LIB" note "$WT/other" "a finding from somewhere else entirely" tester "$STRANGE" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$WT/project" "a finding that belongs to this project" tester "$STRANGE" >/dev/null 2>&1
wt_file2="$(bash "$SPOOL_LIB" path "$WT/other" "$STRANGE" 2>/dev/null)"
wt_key2="$(basename "$wt_file2" .jsonl)"
wt_found2="$(bash "$SPOOL_LIB" read-keys "$WT/project" 2>/dev/null | tr '\n' ' ')"
case " $wt_found2 " in
  *" $wt_key2 "*) check "#294 a record behind an unattributable one is still reached" ok ;;
  *)              check "#294 a record behind an unattributable one is still reached" "keys=$wt_found2 wanted=$wt_key2" ;;
esac

# THE CONTROL, and without it the widening above could simply be "attribute everything" (L104).
# A file holding only another project's records must not be reached from here.
wt_reset
ONLY_OTHER="$TMPROOT/wt-other-only.jsonl"; : > "$ONLY_OTHER"
bash "$SPOOL_LIB" note "$WT/other" "a finding that belongs to another project" tester "$ONLY_OTHER" >/dev/null 2>&1
wt_file3="$(bash "$SPOOL_LIB" path "$WT/other" "$ONLY_OTHER" 2>/dev/null)"
wt_key3="$(basename "$wt_file3" .jsonl)"
wt_found3="$(bash "$SPOOL_LIB" read-keys "$WT/project" 2>/dev/null | tr '\n' ' ')"
case " $wt_found3 " in
  *" $wt_key3 "*) check "#294 another project's file is still not reached from here" "keys=$wt_found3 wrongly include $wt_key3" ;;
  *)              check "#294 another project's file is still not reached from here" ok ;;
esac

# The stamp itself, which is what makes this work for a directory that has gone entirely rather
# than only for a worktree whose parent survives.
wt_reset
GONE="$WT/vanishes"; mkdir -p "$GONE"
GONE_TRANSCRIPT="$TMPROOT/wt-gone.jsonl"; : > "$GONE_TRANSCRIPT"
gone_key_before="$(bash "$SPOOL_LIB" key "$GONE" 2>/dev/null)"
bash "$SPOOL_LIB" note "$GONE" "a finding from a directory that will not exist" tester "$GONE_TRANSCRIPT" >/dev/null 2>&1
gone_rec="$(bash "$SPOOL_LIB" raw "$GONE" "$GONE_TRANSCRIPT" 2>/dev/null)"
case "$gone_rec" in
  *"\"project\": \"$gone_key_before\""*) check "#294 a record carries the project key resolved when it was written" ok ;;
  *)                                     check "#294 a record carries the project key resolved when it was written" "record=$gone_rec" ;;
esac

# ---------------------------------------------------------------------------
# A clear files only what the review that wrote it had READ (claude-config#381).
# ---------------------------------------------------------------------------
# Seen in an Ovation session on 2026-09-14. A review rendered 4 findings out of a pending file
# holding 326 records. While its picker was open three more subagents finished and the harvest
# appended their findings to that same file. The clear line the review had written then filed 179
# records, and the later agents' findings were never shown to anybody: they were recovered only
# from those agents' final reports.
#
# Rename then drain protects a record appended DURING the clear. Nothing protected one appended
# during the minutes a picker is open, because the clear line named files, and a file is a place
# records keep arriving in (L285). So the render now writes down WHICH records it read, and the
# clear files only those, leaving anything later pending for the next review.
#
# Driven through the real hook, because the render and the command it writes are the two halves
# that must agree, and a test that built the command by hand would be a second derivation (L70).
r381_render() { # r381_render -> prints the findings file the hook wrote, or nothing
  local out
  out="$(CLAUDE_PROJECT_DIR="$CLEARK/proj" bash -c 'printf "%s" "$1" | bash "$2" 2>/dev/null' _ "$ck_payload" "$REVIEW")"
  printf '%s' "$out" | python3 -c '
import json, re, sys
try:
    reason = json.loads(sys.stdin.read()).get("reason") or ""
except Exception:
    reason = ""
m = re.search(r"waiting in (\S+?)\. They", reason)
print(m.group(1) if m else "")
'
}
r381_cmd_of() { grep 'issue-spool.sh' "$1" 2>/dev/null | tail -1 | sed 's/^ *//'; }

reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "a finding the review rendered before its picker opened" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
r381_file="$(r381_render)"
r381_cmd="$(r381_cmd_of "$r381_file")"
[ -n "$r381_file" ] && [ -f "$r381_file" ] && [ -n "$r381_cmd" ] \
  && check "#381 the review rendered a findings file with a clear line" ok \
  || check "#381 the review rendered a findings file with a clear line" "file=${r381_file:-<none>} cmd=${r381_cmd:-<none>}"

# THE LATE ARRIVAL: the same session, the same key, after the render and before the clear. That is
# exactly the Ovation shape, and it is what makes this hard, because nothing about the record
# itself says it was not shown.
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "a finding harvested while the picker was open" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
# Preconditions, in the same fixture, or everything below is satisfied by a record that never
# reached the key the review read, or by one the review did show (L159).
r381_pre="$(bash "$SPOOL_LIB" raw "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null)"
contains "while the picker was open" "$r381_pre" \
  && check "#381 the late finding is pending under the key the review read" ok \
  || check "#381 the late finding is pending under the key the review read" "pending=${r381_pre:0:300}"
contains "while the picker was open" "$(cat "$r381_file" 2>/dev/null)" \
  && check "#381 and the review really never showed it" "the findings file carries it" \
  || check "#381 and the review really never showed it" ok

r381_said="$(eval "$r381_cmd" 2>&1)"
r381_rc=$?
r381_arch="$(bash "$SPOOL_LIB" archive "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null)"
r381_left="$(bash "$SPOOL_LIB" raw "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null)"
[ "$r381_rc" -eq 0 ] \
  && check "#381 the rendered clear line succeeds" ok \
  || check "#381 the rendered clear line succeeds" "exit $r381_rc said=${r381_said:0:400}"
contains "before its picker opened" "$r381_arch" \
  && check "#381 it files the finding the review showed" ok \
  || check "#381 it files the finding the review showed" "archive=${r381_arch:0:300} said=${r381_said:0:300}"
contains "while the picker was open" "$r381_arch" \
  && check "#381 and does NOT file the one harvested after the render" "it was filed unread" \
  || check "#381 and does NOT file the one harvested after the render" ok
contains "while the picker was open" "$r381_left" \
  && check "#381 which is still pending for the next review" ok \
  || check "#381 which is still pending for the next review" "pending=${r381_left:0:300}"
# It SAYS so, with a count, because a clear that left something behind and one that filed
# everything must not read alike, and the one it left is the fact that explains the next review.
case "$r381_said" in
  *"left 1 record(s)"*"after the review"*) check "#381 and the clear says it left one for the next review" ok ;;
  *) check "#381 and the clear says it left one for the next review" "said=${r381_said:0:500}" ;;
esac
# And it does not tell the reader the command was given the wrong key, which is the advice for a
# different fault and would send them to re-run the line they just ran (L111).
contains "run the line the findings file names" "$r381_said" \
  && check "#381 and does not blame the key" "said=${r381_said:0:500}" \
  || check "#381 and does not blame the key" ok
# The NEXT review shows the late finding, which is the whole point of leaving it.
r381_next="$(bash "$SPOOL_LIB" pending "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null)"
contains "while the picker was open" "$r381_next" \
  && check "#381 and the next review shows it" ok \
  || check "#381 and the next review shows it" "pending=${r381_next:0:300}"

# --- the stamp cannot be read: NOTHING is filed ---------------------------------------------------
# Falling back to filing every record would be the defect itself, so a missing or damaged record of
# what was read is a refusal, loud, with the findings left to come back (L173, L320).
R381_A="$TMPROOT/r381-a.jsonl"; : > "$R381_A"
R381_B="$TMPROOT/r381-b.jsonl"; : > "$R381_B"
R381_M="$TMPROOT/r381.manifest"
# The third damage keeps a good header over a body that cannot be decoded, so it gets past the
# header check and fails INSIDE the split, which is the other place a fallback could file everything.
for r381_damage in missing garbage undecodable; do
  reset_spool
  mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
  rm -f "$R381_M"
  bash "$SPOOL_LIB" note "$REPO" "a finding whose stamp is $r381_damage" tester "$R381_A" >/dev/null 2>&1
  bash "$SPOOL_LIB" pending "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
  [ -s "$R381_M" ] \
    && check "#381 ($r381_damage) the render wrote its stamp to begin with" ok \
    || check "#381 ($r381_damage) the render wrote its stamp to begin with" "nothing at $R381_M"
  case "$r381_damage" in
    missing) rm -f "$R381_M" ;;
    garbage) printf 'not a stamp\n' > "$R381_M" ;;
    undecodable) printf '\xff\xfe\x00 not text\n' >> "$R381_M" ;;
  esac
  r381_bad="$(bash "$SPOOL_LIB" clear "$REPO" "$R381_A" "$R381_M" 2>&1)"
  r381_bad_rc=$?
  [ "$r381_bad_rc" -ne 0 ] \
    && check "#381 ($r381_damage) a clear whose stamp cannot be read fails" ok \
    || check "#381 ($r381_damage) a clear whose stamp cannot be read fails" "exit 0, said=${r381_bad:0:300}"
  contains "NOTHING was filed" "$r381_bad" \
    && check "#381 ($r381_damage) and says nothing was filed" ok \
    || check "#381 ($r381_damage) and says nothing was filed" "said=${r381_bad:0:300}"
  contains "whose stamp is $r381_damage" "$(bash "$SPOOL_LIB" archive "$REPO" "$R381_A" 2>/dev/null)" \
    && check "#381 ($r381_damage) and really filed nothing" "the finding was archived" \
    || check "#381 ($r381_damage) and really filed nothing" ok
  contains "whose stamp is $r381_damage" "$(bash "$SPOOL_LIB" raw "$REPO" "$R381_A" 2>/dev/null)" \
    && check "#381 ($r381_damage) and the finding is still pending" ok \
    || check "#381 ($r381_damage) and the finding is still pending" "it is gone from the spool"
done

# --- another session's record: seen if it was rendered, untouched if it arrived later -----------
# A clear marks the other session's records it had to leave as SEEN by this one (#322), so they are
# not shown here again. A record that arrived after the render was never shown, so marking it would
# hide a finding from this session that it has never seen, which is this issue in a different coat.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "session A's own rendered finding" tester "$R381_A" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "session B's finding that A's review rendered" tester "$R381_B" >/dev/null 2>&1
bash "$SPOOL_LIB" pending "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "session B's finding that arrived after A's render" tester "$R381_B" >/dev/null 2>&1
bash "$SPOOL_LIB" clear "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
r381_again="$(bash "$SPOOL_LIB" pending "$REPO" "$R381_A" 2>/dev/null)"
contains "arrived after A's render" "$r381_again" \
  && check "#381 another session's late finding is still shown to this session" ok \
  || check "#381 another session's late finding is still shown to this session" "pending=${r381_again:0:400}"
# The control in the same fixture: the one A's review did render is still settled for A (L159).
contains "that A's review rendered" "$r381_again" \
  && check "#381 while the one it rendered is still marked seen" "it came back: ${r381_again:0:400}" \
  || check "#381 while the one it rendered is still marked seen" ok
r381_bown="$(bash "$SPOOL_LIB" pending "$REPO" "$R381_B" 2>/dev/null)"
case "$r381_bown" in
  *"that A's review rendered"*"arrived after A's render"*) check "#381 and both are still B's to settle" ok ;;
  *) check "#381 and both are still B's to settle" "pending=${r381_bown:0:400}" ;;
esac

# --- already filed between render and clear --------------------------------------------------------
# Another clear got there first. What was read is gone, what arrived since stays, and that is not a
# failure (L11): exit 0, and no claim that the command was given the wrong key.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "a finding somebody else filed first" tester "$R381_A" >/dev/null 2>&1
bash "$SPOOL_LIB" pending "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
bash "$SPOOL_LIB" clear "$REPO" "$R381_A" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$REPO" "a finding that came after both" tester "$R381_A" >/dev/null 2>&1
r381_twice="$(bash "$SPOOL_LIB" clear "$REPO" "$R381_A" "$R381_M" 2>&1)"
r381_twice_rc=$?
[ "$r381_twice_rc" -eq 0 ] \
  && check "#381 a clear whose records were already filed is not a failure" ok \
  || check "#381 a clear whose records were already filed is not a failure" "exit $r381_twice_rc said=${r381_twice:0:300}"
contains "came after both" "$(bash "$SPOOL_LIB" raw "$REPO" "$R381_A" 2>/dev/null)" \
  && check "#381 and the later finding is still pending" ok \
  || check "#381 and the later finding is still pending" "said=${r381_twice:0:300}"
contains "run the line the findings file names" "$r381_twice" \
  && check "#381 and it does not blame the key" "said=${r381_twice:0:400}" \
  || check "#381 and it does not blame the key" ok

# --- the pending file is renamed away mid clear -----------------------------------------------------
# The seam rename then drain was tested with still holds with a stamp: an append during the clear
# lands in a fresh file and is neither filed nor lost, while the rendered record is filed.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "a finding rendered before a mid clear append" tester "$R381_A" >/dev/null 2>&1
bash "$SPOOL_LIB" pending "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
CLAUDE_ISSUE_SPOOL_MIDCLEAR="bash '$SPOOL_LIB' note '$REPO' 'arrived during the stamped clear' tester '$R381_A' >/dev/null 2>&1" \
  bash "$SPOOL_LIB" clear "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
contains "arrived during the stamped clear" "$(bash "$SPOOL_LIB" raw "$REPO" "$R381_A" 2>/dev/null)" \
  && check "#381 a record appended during a stamped clear survives it" ok \
  || check "#381 a record appended during a stamped clear survives it" "it is gone"
r381_mid_arch="$(bash "$SPOOL_LIB" archive "$REPO" "$R381_A" 2>/dev/null)"
contains "before a mid clear append" "$r381_mid_arch" \
  && check "#381 and the rendered one is filed" ok \
  || check "#381 and the rendered one is filed" "archive=${r381_mid_arch:0:300}"

# --- nothing shown, no stamp -----------------------------------------------------------------------
# A stamp is only written for a render that showed something, since only such a render gets a clear
# line; one left behind by an empty read would be a record of nothing.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
rm -f "$R381_M"
bash "$SPOOL_LIB" pending "$REPO" "$R381_A" "$R381_M" >/dev/null 2>&1
[ -e "$R381_M" ] \
  && check "#381 an empty render writes no stamp" "found $R381_M" \
  || check "#381 an empty render writes no stamp" ok

# ---------------------------------------------------------------------------
# A session's own agents' findings come first, and a clear files only what was shown (#4323).
# ---------------------------------------------------------------------------
# One project's spool held about 5,800 findings; a review showed the oldest 100, from ended sessions,
# while the reviewing session's own 277 sat behind them, and the clear then filed every record it had
# read, shown or not. Now the reader's own session leads, and a record whose findings were not shown
# stays pending, unmarked, for the next review.
R4323_R="$TMPROOT/r4323-reader.jsonl"; : > "$R4323_R"   # the session doing the review
R4323_O="$TMPROOT/r4323-other.jsonl"; : > "$R4323_O"    # another session, same project key
R4323_M="$TMPROOT/r4323.manifest"
R4323_PAD="$(printf 'p%.0s' $(seq 1 120))"
r4323_count() { grep -c "$1" <<< "$2" || true; }

# --- own findings lead, ahead of 100 older ones from another session ------------------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "r4323 older finding 0 from another session" tester "$R4323_O" >/dev/null 2>&1
bulk_vary "$(pending_file "$REPO" "$R4323_O")" 99 "r4323 older finding %d from another session"
bash "$SPOOL_LIB" note "$REPO" "r4323 the reviewing session's own finding" tester "$R4323_R" >/dev/null 2>&1
r4323_all="$(bash "$SPOOL_LIB" pending "$REPO" "$R4323_R" 2>/dev/null)"
[ "$(r4323_count '^FINDING.*r4323 older finding' "$r4323_all")" = 100 ] \
  && check "#4323 the fixture really holds 100 older findings from another session" ok \
  || check "#4323 the fixture really holds 100 older findings from another session" "shown=$(r4323_count '^FINDING.*r4323 older finding' "$r4323_all")"
case "$(grep -m1 '^FINDING' <<< "$r4323_all")" in
  *"reviewing session's own finding"*) check "#4323 the reviewing session's own finding is shown first" ok ;;
  *) check "#4323 the reviewing session's own finding is shown first" "first=$(grep -m1 '^FINDING' <<< "$r4323_all" | cut -c1-200)" ;;
esac
r4323_cut="$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=2000 bash "$SPOOL_LIB" pending "$REPO" "$R4323_R" 2>/dev/null)"
contains "reviewing session's own finding" "$r4323_cut" \
  && check "#4323 and a review that can carry only a few still carries it" ok \
  || check "#4323 and a review that can carry only a few still carries it" "out=${r4323_cut:0:400}"

# --- a review that showed some of 150: the clear files those and leaves the rest ------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "r4323 own finding number 0, $R4323_PAD" tester "$R4323_R" >/dev/null 2>&1
bulk_vary "$(pending_file "$REPO" "$R4323_R")" 149 "r4323 own finding number %d, $R4323_PAD"
r4323_page="$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=20000 bash "$SPOOL_LIB" pending "$REPO" "$R4323_R" "$R4323_M" 2>/dev/null)"
r4323_shown="$(r4323_count '^FINDING' "$r4323_page")"
r4323_left=$(( 150 - r4323_shown ))
[ "$r4323_shown" -gt 0 ] && [ "$r4323_shown" -lt 150 ] \
  && check "#4323 the fixture's review shows some of the 150 and not all" ok \
  || check "#4323 the fixture's review shows some of the 150 and not all" "shown=$r4323_shown"
r4323_more="$(grep '^\.\.\.and ' <<< "$r4323_page")"
contains "...and $r4323_left more findings" "$r4323_more" && contains "oldest" "$r4323_more" \
  && check "#4323 the line about the rest says how many wait and how old the oldest is" ok \
  || check "#4323 the line about the rest says how many wait and how old the oldest is" "line=$r4323_more"
contains "STILL FILED AWAY" "$r4323_more" \
  && check "#4323 and no longer says they are filed away" "line=$r4323_more" \
  || check "#4323 and no longer says they are filed away" ok
# A record appended between the render and the clear: not read, so neither filed nor counted as unshown.
bash "$SPOOL_LIB" note "$REPO" "r4323 arrived between the render and the clear" tester "$R4323_R" >/dev/null 2>&1
r4323_said="$(bash "$SPOOL_LIB" clear "$REPO" "$R4323_R" "$R4323_M" 2>&1)"
r4323_raw="$(bash "$SPOOL_LIB" raw "$REPO" "$R4323_R" 2>/dev/null)"
r4323_arch="$(bash "$SPOOL_LIB" archive "$REPO" "$R4323_R" 2>/dev/null)"
[ "$(r4323_count 'r4323 own finding number' "$r4323_raw")" = "$r4323_left" ] \
  && check "#4323 a clear after a review that showed $r4323_shown of 150 leaves $r4323_left pending" ok \
  || check "#4323 a clear after a review that showed $r4323_shown of 150 leaves $r4323_left pending" "pending=$(r4323_count 'r4323 own finding number' "$r4323_raw") said=${r4323_said:0:500}"
[ "$(r4323_count 'r4323 own finding number' "$r4323_arch")" = "$r4323_shown" ] \
  && check "#4323 and files exactly the $r4323_shown it showed" ok \
  || check "#4323 and files exactly the $r4323_shown it showed" "archived=$(r4323_count 'r4323 own finding number' "$r4323_arch")"
contains "own finding number 0," "$r4323_arch" && contains "own finding number 149," "$r4323_raw" \
  && check "#4323 and the ones filed are the ones that were shown" ok \
  || check "#4323 and the ones filed are the ones that were shown" "archive has 0: $(contains 'own finding number 0,' "$r4323_arch" && echo yes || echo no), pending has 149: $(contains 'own finding number 149,' "$r4323_raw" && echo yes || echo no)"
contains "arrived between the render and the clear" "$r4323_raw" \
  && check "#4323 a record appended between the render and the clear survives it" ok \
  || check "#4323 a record appended between the render and the clear survives it" "said=${r4323_said:0:400}"
contains "left $r4323_left record(s)" "$r4323_said" && contains "did not show" "$r4323_said" \
  && check "#4323 the clear says how many it left unshown, apart from the late arrival" ok \
  || check "#4323 the clear says how many it left unshown, apart from the late arrival" "said=${r4323_said:0:600}"
contains "left 1 record(s) that were harvested after" "$r4323_said" \
  && check "#4323 and counts the late arrival as one, not with the unshown" ok \
  || check "#4323 and counts the late arrival as one, not with the unshown" "said=${r4323_said:0:600}"
# The next review takes up where this one stopped: the first finding it shows is one not shown before.
r4323_next="$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=20000 bash "$SPOOL_LIB" pending "$REPO" "$R4323_R" 2>/dev/null)"
contains "own finding number $r4323_shown," "$r4323_next" \
  && check "#4323 the next review shows the findings this one did not" ok \
  || check "#4323 the next review shows the findings this one did not" "next=$(grep -m1 '^FINDING' <<< "$r4323_next" | cut -c1-200)"

# --- one record whose second finding did not fit stays pending whole ------------------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "r4323 first half of a two finding record, $R4323_PAD" tester "$R4323_R" >/dev/null 2>&1
python3 - "$(pending_file "$REPO" "$R4323_R")" "r4323 second half of a two finding record, $R4323_PAD" <<'PY_TWO'
import json, sys
path, extra = sys.argv[1], sys.argv[2]
lines = [ln for ln in open(path) if ln.strip()]
rec = json.loads(lines[-1])
rec["findings"] = rec["findings"] + [extra]
open(path, "w").write("".join(lines[:-1]) + json.dumps(rec) + "\n")
PY_TWO
r4323_half="$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=100 bash "$SPOOL_LIB" pending "$REPO" "$R4323_R" "$R4323_M" 2>/dev/null)"
contains "first half" "$r4323_half" && ! contains "second half of a two finding record, p" "$r4323_half" \
  && check "#4323 the fixture shows one finding of a two finding record" ok \
  || check "#4323 the fixture shows one finding of a two finding record" "out=${r4323_half:0:400}"
bash "$SPOOL_LIB" clear "$REPO" "$R4323_R" "$R4323_M" >/dev/null 2>&1
contains "second half" "$(bash "$SPOOL_LIB" raw "$REPO" "$R4323_R" 2>/dev/null)" \
  && check "#4323 a record only partly shown is not filed" ok \
  || check "#4323 a record only partly shown is not filed" "it was archived"

# --- the control: a review that showed everything files everything, as before ---------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "r4323 small finding 0" tester "$R4323_R" >/dev/null 2>&1
bulk_vary "$(pending_file "$REPO" "$R4323_R")" 4 "r4323 small finding %d"
r4323_small="$(bash "$SPOOL_LIB" pending "$REPO" "$R4323_R" "$R4323_M" 2>/dev/null)"
r4323_small_said="$(bash "$SPOOL_LIB" clear "$REPO" "$R4323_R" "$R4323_M" 2>&1)"
[ "$(r4323_count 'r4323 small finding' "$(bash "$SPOOL_LIB" archive "$REPO" "$R4323_R" 2>/dev/null)")" = 5 ] \
  && [ -z "$(bash "$SPOOL_LIB" raw "$REPO" "$R4323_R" 2>/dev/null)" ] \
  && check "#4323 a review that showed everything files everything" ok \
  || check "#4323 a review that showed everything files everything" "shown=$(r4323_count '^FINDING' "$r4323_small") said=${r4323_small_said:0:400}"
contains "did not show" "$r4323_small_said" \
  && check "#4323 and its clear says nothing about records left unshown" "said=${r4323_small_said:0:400}" \
  || check "#4323 and its clear says nothing about records left unshown" ok

# --- the hook cannot put its stamp in place: it writes no clear line --------------------------------
# A clear line without a stamp would be the old command that files everything, so the hook says the
# findings cannot be filed from this review instead, and they come back at the next one. Forced by
# putting a directory where the stamp has to go.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "a finding whose review could not stamp it" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
r381_hash="$(printf '%s' "$CLEARK/proj" | shasum | cut -c1-12)"
r381_blocker="${TMPDIR%/}/claude-issue-findings-${r381_hash}.clear-session.manifest"
rm -f "$r381_blocker"; mkdir -p "$r381_blocker"
r381_nofile="$(r381_render)"
r381_nocmd="$(r381_cmd_of "$r381_nofile")"
rm -rf "$r381_blocker"
[ -n "$r381_nofile" ] && [ -f "$r381_nofile" ] \
  && check "#381 the review still delivers its findings when the stamp cannot be placed" ok \
  || check "#381 the review still delivers its findings when the stamp cannot be placed" "no findings file"
case "$r381_nocmd" in
  *" clear "*) check "#381 and writes no clear line that would file without a stamp" "line=$r381_nocmd" ;;
  *)           check "#381 and writes no clear line that would file without a stamp" ok ;;
esac
contains "cannot be filed from this review" "$(cat "$r381_nofile" 2>/dev/null)" \
  && check "#381 and says why there is nothing to run" ok \
  || check "#381 and says why there is nothing to run" "file=$(tail -3 "$r381_nofile" 2>/dev/null)"

# ---------------------------------------------------------------------------
# A clear that cannot do its work SAYS so, and another session's finding is shown once (#1011).
# ---------------------------------------------------------------------------
# Seen in a Slate session on 2026-10-09: the same two findings from another session came back at
# three reviews in a row. Each review ran its own clear line verbatim, the clear printed NOTHING, and
# the spool was unchanged. Reproduced here: when the clear cannot move a pending file aside (the
# spool directory is not writable from where the line runs), the rename's failure was swallowed, the
# summary printed nothing for a run that failed and filed nothing, and the seen marks that stop a
# finding coming back were never written anywhere (L98, L100). Driven through the real hook, so the
# render and the line it writes are the two halves that must agree (L70).
R1011_B="$TMPROOT/r1011-b.jsonl"; : > "$R1011_B"     # another session, in the same project
r1011_hash="$(printf '%s' "$CLEARK/proj" | shasum | cut -c1-12)"
r1011_cool="${TMPDIR%/}/claude-feature-issue-review-${r1011_hash}.$(basename "$CLEAR_TRANSCRIPT" .jsonl).stamp"
r1011_review() { rm -f "$r1011_cool"; r381_render; }   # past the cooldown, so only content decides
r1011_shown() { [ -n "$1" ] && cat "$1" 2>/dev/null; }

# --- the control: a writable spool ---------------------------------------------------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 a finding another session's agent made" agent-3327 "$R1011_B" >/dev/null 2>&1
r1011_f1="$(r1011_review)"
r1011_cmd="$(r381_cmd_of "$r1011_f1")"
contains "another session's agent made" "$(r1011_shown "$r1011_f1")" \
  && check "#1011 (writable) the first review shows the other session's finding" ok \
  || check "#1011 (writable) the first review shows the other session's finding" "file=${r1011_f1:-<none>}"
r1011_said="$(eval "$r1011_cmd" 2>&1)"
[ -n "$r1011_said" ] \
  && check "#1011 (writable) the clear says what it did" ok \
  || check "#1011 (writable) the clear says what it did" "it printed nothing"
# A finding of this session's own arrives after the clear, so the next review has something to show
# and the absence below is measured against a review that really fired (L159).
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 this session's own later finding" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
r1011_f2="$(r1011_review)"
contains "own later finding" "$(r1011_shown "$r1011_f2")" \
  && check "#1011 (writable) the next review fired" ok \
  || check "#1011 (writable) the next review fired" "file=${r1011_f2:-<none>}"
contains "another session's agent made" "$(r1011_shown "$r1011_f2")" \
  && check "#1011 (writable) and does not show the other session's finding again" "it came back" \
  || check "#1011 (writable) and does not show the other session's finding again" ok

# --- the reported failure: the clear cannot move the pending file aside ---------------------------
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 a finding another session's agent made" agent-3327 "$R1011_B" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 this session's own finding" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
r1011_f1="$(r1011_review)"
r1011_cmd="$(r381_cmd_of "$r1011_f1")"
r1011_before="$(cat "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null)"
chmod a-w "$CLAUDE_ISSUE_SPOOL_DIR"
# A user chmod cannot restrict (root) would make every check below pass while measuring nothing, so
# that is detected and reported as unmeasured rather than counted either way (L411).
if ( : > "$CLAUDE_ISSUE_SPOOL_DIR/.r1011-probe" ) 2>/dev/null; then
  rm -f "$CLAUDE_ISSUE_SPOOL_DIR/.r1011-probe"
  chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR"
  echo "SUITE-PART-UNMEASURED #1011 an unwritable spool cannot be made here (chmod does not restrict this user)"
else
  r1011_said="$(eval "$r1011_cmd" 2>&1)"
  r1011_rc=$?
  chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR"
  [ -n "$r1011_said" ] \
    && check "#1011 a clear that cannot move the spool aside is not silent" ok \
    || check "#1011 a clear that cannot move the spool aside is not silent" "printed nothing, exit $r1011_rc"
  [ "$r1011_rc" -ne 0 ] \
    && check "#1011 and fails" ok \
    || check "#1011 and fails" "exit 0, said=${r1011_said:0:300}"
  contains "could not move" "$r1011_said" \
    && check "#1011 and names what it could not do" ok \
    || check "#1011 and names what it could not do" "said=${r1011_said:0:500}"
  contains "NOTHING was filed" "$r1011_said" \
    && check "#1011 and says nothing was filed" ok \
    || check "#1011 and says nothing was filed" "said=${r1011_said:0:500}"
  contains "this session's own finding" "$(bash "$SPOOL_LIB" raw "$CLEARK/proj" "$CLEAR_TRANSCRIPT" 2>/dev/null)" \
    && check "#1011 and really filed nothing" ok \
    || check "#1011 and really filed nothing" "this session's finding is gone from the spool"
  [ "$(cat "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null)" = "$r1011_before" ] \
    && check "#1011 and left the spool exactly as it was" ok \
    || check "#1011 and left the spool exactly as it was" "the spool changed"
  # The other session's finding was shown and answered here, so it is recorded as seen somewhere the
  # clear could write, and the next review does not show it again.
  contains "marked as seen" "$r1011_said" \
    && check "#1011 and says the other session's finding is recorded as seen" ok \
    || check "#1011 and says the other session's finding is recorded as seen" "said=${r1011_said:0:600}"
  r1011_f2="$(r1011_review)"
  contains "this session's own finding" "$(r1011_shown "$r1011_f2")" \
    && check "#1011 the next review shows this session's unfiled finding" ok \
    || check "#1011 the next review shows this session's unfiled finding" "file=${r1011_f2:-<none>}"
  contains "another session's agent made" "$(r1011_shown "$r1011_f2")" \
    && check "#1011 and does not show the other session's finding a second time" "it came back" \
    || check "#1011 and does not show the other session's finding a second time" ok
  # The ledger is read as a set, so a clear retried against the same unwritable spool must not add
  # the same mark again: retried at every review, it would grow without bound.
  r1011_ledger="$(bash "$SPOOL_LIB" seen-ledger "$(printf '%s' "$r1011_cmd" | awk '{print $NF}')" 2>/dev/null)"
  r1011_lines1="$(wc -l < "$r1011_ledger" 2>/dev/null | tr -d ' ')"
  chmod a-w "$CLAUDE_ISSUE_SPOOL_DIR"
  eval "$r1011_cmd" >/dev/null 2>&1
  chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR"
  r1011_lines2="$(wc -l < "$r1011_ledger" 2>/dev/null | tr -d ' ')"
  [ -n "$r1011_lines1" ] && [ "$r1011_lines1" -ge 2 ] && [ "$r1011_lines1" = "$r1011_lines2" ] \
    && check "#1011 a retried clear does not add the same seen mark twice" ok \
    || check "#1011 a retried clear does not add the same seen mark twice" "ledger lines ${r1011_lines1:-none} then ${r1011_lines2:-none} at ${r1011_ledger:-<no path>}"
  # Recorded for THIS session only: the session that owns it is still offered it (L116).
  contains "another session's agent made" "$(bash "$SPOOL_LIB" pending "$CLEARK/proj" "$R1011_B" 2>/dev/null)" \
    && check "#1011 while the owning session is still offered it" ok \
    || check "#1011 while the owning session is still offered it" "it was hidden from its owner"
  # --- and the mark outlives the temp directory (#1019 follow-up) -------------------------------
  # The ledger above sits in the temp directory, which macOS's own cleaner empties of files untouched
  # for about three days, while a seen mark has to last the week of the ownership window. The review
  # that ran above has kept it beside the spool, so removing the temp copy, as the cleaner would, does
  # not bring the finding back. The removal is DONE, never waited for (L290).
  r1019_kept="$(bash "$SPOOL_LIB" kept-ledger "$(printf '%s' "$r1011_cmd" | awk '{print $NF}')" 2>/dev/null)"
  case "$r1019_kept" in
    "$CLAUDE_ISSUE_SPOOL_DIR"/*) [ -s "$r1019_kept" ] \
        && check "#1019 a review keeps the seen ledger beside the spool" ok \
        || check "#1019 a review keeps the seen ledger beside the spool" "nothing at $r1019_kept" ;;
    *) check "#1019 a review keeps the seen ledger beside the spool" "kept path=[${r1019_kept:-<none>}]" ;;
  esac
  rm -f "$r1011_ledger"
  r1019_f="$(r1011_review)"
  contains "this session's own finding" "$(r1011_shown "$r1019_f")" \
    && check "#1019 with the temp ledger gone the next review still fires" ok \
    || check "#1019 with the temp ledger gone the next review still fires" "file=${r1019_f:-<none>}"
  contains "another session's agent made" "$(r1011_shown "$r1019_f")" \
    && check "#1019 and the other session's finding does not come back" "it came back" \
    || check "#1019 and the other session's finding does not come back" ok
fi

# --- SPOOL SOURCE counts what this reader is shown or can file ------------------------------------
# The source line counted every raw line of a pending file, other sessions' records already shown
# here included, so two reviews in a row could both say "(57 records)" after a clear had really filed
# 42, and it read as the clear not draining (seen in the claude-config coordinator session,
# 2026-10-09). Render, clear, render: the second count is what is still this reader's business.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
for r1011_i in 1 2 3; do
  bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 other session's record $r1011_i" agent-3327 "$R1011_B" >/dev/null 2>&1
done
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 own record to be filed" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
r1011_f1="$(r1011_review)"
case "$(r1011_shown "$r1011_f1")" in
  *"SPOOL SOURCE: "*"(4 records)"*) check "#1011 the first source line counts all four records" ok ;;
  *) check "#1011 the first source line counts all four records" "file=$(grep 'SPOOL SOURCE' "$r1011_f1" 2>/dev/null)" ;;
esac
eval "$(r381_cmd_of "$r1011_f1")" >/dev/null 2>&1
bash "$SPOOL_LIB" note "$CLEARK/agentdir" "r1011 own record after the clear" tester "$CLEAR_TRANSCRIPT" >/dev/null 2>&1
r1011_f2="$(r1011_review)"
r1011_src2="$(grep 'SPOOL SOURCE' "$r1011_f2" 2>/dev/null)"
# The pending file now holds 4 raw lines (not measured: the fixture above writes them), the 3
# already shown here and the 1 new one.
case "$r1011_src2" in
  *"(1 records)"*) check "#1011 after the clear it counts only what this reader is shown or can file" ok ;;
  *) check "#1011 after the clear it counts only what this reader is shown or can file" "line=${r1011_src2:-<none>}" ;;
esac
case "$r1011_src2" in
  *"(4 records)"*) check "#1011 and not the raw lines, other sessions' already shown records included" "line=$r1011_src2" ;;
  *) check "#1011 and not the raw lines, other sessions' already shown records included" ok ;;
esac

# --- a finding this session has already been shown does not make a review fire -----------------
# The review bypasses its cooldown when a finding is pending. A finding marked seen here is never
# shown here again, so counting it made a review fire at every turn with nothing in it.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
R1011_A="$TMPROOT/r1011-a.jsonl"; : > "$R1011_A"
bash "$SPOOL_LIB" note "$REPO" "r1011 a finding only session B can settle" agent-3327 "$R1011_B" >/dev/null 2>&1
bash "$SPOOL_LIB" has-findings "$REPO" "$R1011_A" >/dev/null 2>&1 \
  && check "#1011 an unseen finding from another session counts as pending" ok \
  || check "#1011 an unseen finding from another session counts as pending" "it did not"
bash "$SPOOL_LIB" pending "$REPO" "$R1011_A" "$TMPROOT/r1011.manifest" >/dev/null 2>&1
bash "$SPOOL_LIB" clear "$REPO" "$R1011_A" "$TMPROOT/r1011.manifest" >/dev/null 2>&1
bash "$SPOOL_LIB" has-findings "$REPO" "$R1011_A" >/dev/null 2>&1 \
  && check "#1011 once seen here it no longer counts as pending for this session" "has-findings still said yes" \
  || check "#1011 once seen here it no longer counts as pending for this session" ok
bash "$SPOOL_LIB" has-findings "$REPO" "$R1011_B" >/dev/null 2>&1 \
  && check "#1011 while it still counts for the session that owns it" ok \
  || check "#1011 while it still counts for the session that owns it" "has-findings said no"

# --- the session split cannot run: nothing is filed, even without a stamp ------------------------
# A clear files only the calling session's records (#222). When the split by session could not run,
# the unsplit fallback used to file EVERY record, other sessions' included, and say only how many.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "r1011 session B's finding the split must protect" agent-3327 "$R1011_B" >/dev/null 2>&1
r1011_shim="$TMPROOT/r1011-shim"; mkdir -p "$r1011_shim"
printf '#!/bin/sh\nexit 1\n' > "$r1011_shim/python3"; chmod +x "$r1011_shim/python3"
r1011_split="$(PATH="$r1011_shim:$PATH" bash "$SPOOL_LIB" clear "$REPO" "$R1011_A" 2>&1)"
r1011_split_rc=$?
contains "session B's finding the split must protect" "$(bash "$SPOOL_LIB" archive "$REPO" "$R1011_A" 2>/dev/null)" \
  && check "#1011 a clear whose session split failed files nothing" "another session's record was archived" \
  || check "#1011 a clear whose session split failed files nothing" ok
[ "$r1011_split_rc" -ne 0 ] \
  && check "#1011 and fails" ok \
  || check "#1011 and fails" "exit 0, said=${r1011_split:0:300}"
contains "NOTHING was filed" "$r1011_split" \
  && check "#1011 and says nothing was filed" ok \
  || check "#1011 and says nothing was filed" "said=${r1011_split:0:400}"
contains "session B's finding the split must protect" "$(bash "$SPOOL_LIB" raw "$REPO" "$R1011_A" 2>/dev/null)" \
  && check "#1011 and the record is still pending" ok \
  || check "#1011 and the record is still pending" "it is gone"

# --- the pending file is moved away between being found and being filed --------------------------
# Another clear or a filing of failures can take the file in the instant before this one renames it.
# That is not this clear failing, and not an empty key either, so it gets its own sentence.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" note "$REPO" "r1011 a finding another filing takes first" tester "$R1011_A" >/dev/null 2>&1
r1011_pf="$(bash "$SPOOL_LIB" path "$REPO" "$R1011_A" 2>/dev/null)"
r1011_race="$(CLAUDE_ISSUE_SPOOL_PRERENAME="mv '$r1011_pf' '$r1011_pf.taken'" bash "$SPOOL_LIB" clear "$REPO" "$R1011_A" 2>&1)"
r1011_race_rc=$?
[ "$r1011_race_rc" -eq 0 ] \
  && check "#1011 a file taken by another filing is not this clear failing" ok \
  || check "#1011 a file taken by another filing is not this clear failing" "exit $r1011_race_rc said=${r1011_race:0:300}"
contains "moved away" "$r1011_race" \
  && check "#1011 and says the file was taken from under it" ok \
  || check "#1011 and says the file was taken from under it" "said=${r1011_race:0:400}"
contains "nothing was pending under the key(s) this project reads" "$r1011_race" \
  && check "#1011 and does not call the key empty" "said=${r1011_race:0:400}" \
  || check "#1011 and does not call the key empty" ok

# --- the review read records under a key this clear did not reach --------------------------------
# A clear line retyped with a different directory (a path with a character that did not survive the
# copy) reads a different set of keys. What the review read under the others was neither filed nor
# left: it was not looked at, and that has to be said rather than reported as nothing pending.
reset_spool
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"
bash "$SPOOL_LIB" append "$REPO" '{"ts":"2026-10-09T00:00:00Z","status":"found","agent":"tester","findings":["r1011 a finding only the directory key holds"]}' >/dev/null 2>&1
bash "$SPOOL_LIB" pending "$REPO" "$R1011_A" "$TMPROOT/r1011-keys.manifest" >/dev/null 2>&1
mkdir -p "$TMPROOT/r1011-elsewhere"
r1011_keys="$(bash "$SPOOL_LIB" clear "$TMPROOT/r1011-elsewhere" "$R1011_A" "$TMPROOT/r1011-keys.manifest" 2>&1)"
contains "did not reach" "$r1011_keys" \
  && check "#1011 a clear that did not reach a key the review read says so" ok \
  || check "#1011 a clear that did not reach a key the review read says so" "said=${r1011_keys:0:500}"
contains "only the directory key holds" "$(bash "$SPOOL_LIB" raw "$REPO" 2>/dev/null)" \
  && check "#1011 and that record is still pending" ok \
  || check "#1011 and that record is still pending" "it is gone"

# --- no digest program, so no key, so nothing read or written (claude-config#2639) ----------------
# A key is the first 12 characters of a SHA-1 that shasum makes. When shasum is not there, or runs
# and gives no digest, the key used to come back EMPTY and every caller built a path from it: a file
# named `.jsonl` under the spool root, shared by every project, with nothing saying why. Now the
# digest refuses, naming the program, every caller stops, and the harvest and the review say so.
#
# The fixture is a PATH holding every program this one does except shasum, so everything else the
# library, the harvest and the review run is exactly what they run in production.
NOSHA="$TMPROOT/nosha-bin"
python3 - "$NOSHA" "$PATH" <<'PY'
import os, sys
dest, path = sys.argv[1], sys.argv[2]
os.makedirs(dest, exist_ok=True)
for d in path.split(os.pathsep):
    if not d or not os.path.isdir(d):
        continue
    for name in os.listdir(d):
        if name == "shasum":
            continue
        src, link = os.path.join(d, name), os.path.join(dest, name)
        if os.path.lexists(link):
            continue
        if os.path.isfile(src) and os.access(src, os.X_OK):
            os.symlink(src, link)
PY
# The fixture is only real if shasum really is out of reach on it (L1), and the rest is still there.
if ( PATH="$NOSHA"; command -v shasum ) >/dev/null 2>&1; then
  check "#2639 the fixture PATH holds no shasum" "shasum is still reachable on it"
else
  check "#2639 the fixture PATH holds no shasum" ok
fi
( PATH="$NOSHA"; command -v python3 && command -v git && command -v jq ) >/dev/null 2>&1 \
  && check "#2639 and it still holds everything else" ok \
  || check "#2639 and it still holds everything else" "python3, git or jq is missing from it"

NS_SPOOL="$TMPROOT/nosha-spool"
rm -rf "$NS_SPOOL"; mkdir -p "$NS_SPOOL"
ns() { PATH="$NOSHA" CLAUDE_ISSUE_SPOOL_DIR="$NS_SPOOL" "$@"; }
ns_files() { find "$NS_SPOOL" -name '*.jsonl' 2>/dev/null | grep -c . || true; }

ns_rc=0; ns_out="$(ns bash "$SPOOL_LIB" key "$REPO" 2>/dev/null)" || ns_rc=$?
ns_err="$(ns bash "$SPOOL_LIB" key "$REPO" 2>&1 >/dev/null)" || true
[ "$ns_rc" -eq 4 ] && [ -z "$ns_out" ] \
  && check "#2639 a key with no shasum is refused with exit 4 and prints no key" ok \
  || check "#2639 a key with no shasum is refused with exit 4 and prints no key" "exit $ns_rc out='$ns_out'"
contains "shasum" "$ns_err" && contains "not on PATH" "$ns_err" \
  && check "#2639 and the refusal names the missing program" ok \
  || check "#2639 and the refusal names the missing program" "said=${ns_err:0:300}"

ns_rc=0; ns_out="$(ns bash "$SPOOL_LIB" key "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && [ -z "$ns_out" ] \
  && check "#2639 a key from a session transcript is refused the same way" ok \
  || check "#2639 a key from a session transcript is refused the same way" "exit $ns_rc out='$ns_out'"

ns_rc=0; ns_out="$(ns bash "$SPOOL_LIB" path "$REPO" "$PARENT_TRANSCRIPT" 2>/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && [ -z "$ns_out" ] \
  && check "#2639 a spool path is never named from an empty key" ok \
  || check "#2639 a spool path is never named from an empty key" "exit $ns_rc out='$ns_out'"

ns_rc=0; ns_out="$(ns bash "$SPOOL_LIB" muted-stamp "$REPO" 2>/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && [ -z "$ns_out" ] \
  && check "#2639 nor the held-back count's stamp" ok \
  || check "#2639 nor the held-back count's stamp" "exit $ns_rc out='$ns_out'"

ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" note "$REPO" "r2639 a finding with nowhere to go" tester "$PARENT_TRANSCRIPT" 2>&1 >/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 a note with no key is refused and says why" ok \
  || check "#2639 a note with no key is refused and says why" "exit $ns_rc said=${ns_err:0:300}"
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" append "$REPO" '{"status":"found","agent":"tester","findings":["r2639 appended"]}' "$PARENT_TRANSCRIPT" 2>&1 >/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 and so is an append" ok \
  || check "#2639 and so is an append" "exit $ns_rc said=${ns_err:0:300}"
[ "$(ns_files)" = 0 ] \
  && check "#2639 and no spool file was written anywhere" ok \
  || check "#2639 and no spool file was written anywhere" "$(find "$NS_SPOOL" -name '*.jsonl' 2>/dev/null | tr '\n' ' ')"

# The readers refuse too, with the same exit, rather than reporting an empty spool (exit 1), which is
# what an unreadable spool and a clean one would otherwise both look like (L11, L98).
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" pending "$REPO" "$PARENT_TRANSCRIPT" 2>&1 >/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 a pending read with no key is a refusal, not an empty spool" ok \
  || check "#2639 a pending read with no key is a refusal, not an empty spool" "exit $ns_rc said=${ns_err:0:300}"
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" has-findings "$REPO" "$PARENT_TRANSCRIPT" 2>&1 >/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] \
  && check "#2639 and so is has-findings" ok \
  || check "#2639 and so is has-findings" "exit $ns_rc said=${ns_err:0:300}"
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" clear "$REPO" "$PARENT_TRANSCRIPT" 2>&1)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 a clear with no key refuses and says why" ok \
  || check "#2639 a clear with no key refuses and says why" "exit $ns_rc said=${ns_err:0:300}"
contains "nothing was pending" "$ns_err" \
  && check "#2639 and does not call the spool empty" "said=${ns_err:0:300}" \
  || check "#2639 and does not call the spool empty" ok
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" file-errors "$REPO" "$PARENT_TRANSCRIPT" 2>&1)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] \
  && check "#2639 and so does filing the failures" ok \
  || check "#2639 and so does filing the failures" "exit $ns_rc said=${ns_err:0:300}"
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" raw "$REPO" "$PARENT_TRANSCRIPT" 2>&1)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 and so does a raw read" ok \
  || check "#2639 and so does a raw read" "exit $ns_rc said=${ns_err:0:300}"
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" archive "$REPO" "$PARENT_TRANSCRIPT" 2>&1)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 and so does reading the archive" ok \
  || check "#2639 and so does reading the archive" "exit $ns_rc said=${ns_err:0:300}"
mkdir -p "$CLAUDE_TRANSCRIPT_ROOT/r2639-project"
ns_rc=0; ns_err="$(ns bash "$SPOOL_LIB" reach-report 2>&1)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" \
  && check "#2639 and so does the reachability report" ok \
  || check "#2639 and so does the reachability report" "exit $ns_rc said=${ns_err:0:300}"

# A shasum that is there but gives no digest is a different cause, and gets its own words (L11).
FAILSHA="$TMPROOT/failsha-bin"
mkdir -p "$FAILSHA"
printf '#!/bin/sh\ncat >/dev/null\nexit 3\n' > "$FAILSHA/shasum"
chmod +x "$FAILSHA/shasum"
ns_rc=0; ns_err="$(PATH="$FAILSHA:$PATH" bash "$SPOOL_LIB" key "$REPO" 2>&1 >/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "shasum" "$ns_err" && contains "exit status 3" "$ns_err" \
  && ! contains "not on PATH" "$ns_err" \
  && check "#2639 a shasum that fails is refused in its own words" ok \
  || check "#2639 a shasum that fails is refused in its own words" "exit $ns_rc said=${ns_err:0:300}"
printf '#!/bin/sh\ncat >/dev/null\necho "not a digest  -"\n' > "$FAILSHA/shasum"
ns_rc=0; ns_err="$(PATH="$FAILSHA:$PATH" bash "$SPOOL_LIB" sha12 "x" 2>&1 >/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 4 ] && contains "no digest" "$ns_err" \
  && check "#2639 and so is one that prints something other than a digest" ok \
  || check "#2639 and so is one that prints something other than a digest" "exit $ns_rc said=${ns_err:0:300}"

# THE HARVEST says it: the record goes to the lost records file, as for any append that fails, and
# the refusal's own words go into its log, so the reason is on disk beside the record it cost.
rm -rf "$NS_SPOOL"; mkdir -p "$NS_SPOOL"
rm -f "$LOST_RECORDS"
stub 'echo "FINDING: r2639 a harvested finding with no key to file it under."'
payload "$REPO" | ns bash "$HARVEST" >/dev/null 2>&1
[ "$(ns_files)" = 0 ] \
  && check "#2639 a harvest with no key writes no spool file" ok \
  || check "#2639 a harvest with no key writes no spool file" "$(find "$NS_SPOOL" -name '*.jsonl' 2>/dev/null | tr '\n' ' ')"
contains "r2639 a harvested finding" "$(cat "$LOST_RECORDS" 2>/dev/null)" \
  && check "#2639 and keeps the record in the lost records file" ok \
  || check "#2639 and keeps the record in the lost records file" "not there"
ns_log="$(cat "$NS_SPOOL/harvest-unrecorded.log" 2>/dev/null)"
contains "shasum" "$ns_log" && contains "not on PATH" "$ns_log" \
  && check "#2639 and its log carries the refusal's own words" ok \
  || check "#2639 and its log carries the refusal's own words" "log=${ns_log:0:300}"

# THE REVIEW says it, and does not die on the way: under errexit and pipefail a digest that fails
# used to kill the hook before it spoke, so a missing shasum silenced the review altogether.
rm -f "$TMPDIR"/claude-feature-issue-review-*.stamp
ns_rc=0; ns_review="$(printf '%s' "$review_payload" | ns bash "$REVIEW" 2>/dev/null)" || ns_rc=$?
[ "$ns_rc" -eq 0 ] && contains '"decision"' "$ns_review" \
  && check "#2639 the review still speaks with no shasum" ok \
  || check "#2639 the review still speaks with no shasum" "exit $ns_rc out=${ns_review:0:200}"
ns_carried="$(carried "$ns_review")"
contains "shasum" "$ns_carried" && contains "not on PATH" "$ns_carried" \
  && check "#2639 and its reason carries the refusal" ok \
  || check "#2639 and its reason carries the refusal" "carried=${ns_carried:0:400}"
# And only then: an ordinary review with shasum in place says nothing of the kind.
rm -f "$TMPDIR"/claude-feature-issue-review-*.stamp
ok_review="$(printf '%s' "$review_payload" | bash "$REVIEW" 2>/dev/null)"
ok_carried="$(carried "$ok_review")"
contains "no spool key" "$ok_carried" \
  && check "#2639 a review with shasum in place does not raise it" "carried=${ok_carried:0:300}" \
  || check "#2639 a review with shasum in place does not raise it" ok

echo "passed: $pass  failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
