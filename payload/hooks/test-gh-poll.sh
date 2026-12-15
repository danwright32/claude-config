#!/usr/bin/env bash
# Tests for lib/gh-poll.sh, the one polling policy every loop here that asks GitHub follows
# (claude-config#1482). On 2026-10-22 GitHub's secondary (burst) limit refused every session on the
# shared account for about 40 minutes while several agents polled at once. The policy is: a wait
# between looks that grows while nothing changes and starts again at the base on any change, a pause
# on a rate limit answer that honours Retry-After or the reset time, and a cap on looks a minute per
# session that every loop in the session shares through one small state file.
#
# Every clock here is passed in, so nothing waits on a real one (L524, L290). Two loops in one
# session are two separate bash processes, as two helpers run by two agents are.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/gh-poll.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

export GH_POLL_STATE_DIR="$WORKDIR/state"
export GH_POLL_LOCK_SLEEP=true
unset GH_POLL_PER_MINUTE GH_POLL_RATE_FIRST_SECONDS GH_POLL_RATE_MAX_SECONDS 2>/dev/null || true

# One loop's call into the library, in a process of its own: $1 = session, then the shell to run.
# The call is written into a driver beside the suite's scratch, which sources the library by its path
# written out: a double quoted bash -c string sourcing it is one the Slack drafts gate cannot work out,
# and refuses (claude-config#2538).
loop(){
  local s="$1"; shift
  printf '. %q || exit 99\n%s\n' "$LIB" "$*" > "$WORKDIR/loop-call.sh"
  CLAUDE_CODE_SESSION_ID="$s" bash "$WORKDIR/loop-call.sh" 2>&1
}

if [ ! -f "$LIB" ]; then
  bad "#1482 lib/gh-poll.sh exists"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 1
fi

# =================================================================================================
# 1. The interval grows on each unchanged look, up to its ceiling, and starts again at the base on
#    any change, so a merge is never kept waiting by a long quiet spell before it.
# =================================================================================================
out="$(loop s1 'i=60; for k in 1 2 3 4; do i=$(ghp_next_interval "$i" 60 180 0); printf "%s " "$i"; done')"
check_eq "#1482 an unchanged look doubles the wait, up to the ceiling" "120 180 180 180 " "$out"
check_eq "#1482 a change starts it again at the base" "60" "$(loop s1 'ghp_next_interval 180 60 180 1')"
check_eq "#1482 a ceiling under the base is the base: no growth" "30" "$(loop s1 'ghp_next_interval 30 30 10 0')"
check_eq "#1482 a wait under the base is raised to it" "60" "$(loop s1 'ghp_next_interval 5 60 180 1')"

# =================================================================================================
# 2. What counts as a rate limit answer: read from gh's own error text, in this one place (L35).
# =================================================================================================
for t in "gh: API rate limit exceeded for user ID 241846707. (HTTP 403)" \
         "GraphQL: API rate limit already exceeded for user ID 241846707." \
         "gh: You have exceeded a secondary rate limit. Please wait a few minutes before you try again. (HTTP 403)" \
         "gh: You have triggered an abuse detection mechanism. (HTTP 403)" \
         "HTTP 429: Too Many Requests"; do
  check_eq "#1482 a rate limit answer: $t" "yes" "$(loop s1 "ghp_rate_limited '$t' && echo yes || echo no")"
done
for t in "gh: Resource not accessible by integration (HTTP 403)" "gh: Not Found (HTTP 404)" \
         "Get \"https://api.github.com/\": net/http: TLS handshake timeout" "" "the rate limit page says nothing here"; do
  check_eq "#1482 not a rate limit answer: '$t'" "no" "$(loop s1 "ghp_rate_limited '$t' && echo yes || echo no")"
done

# =================================================================================================
# 3. Two loops in one session share the cap on looks a minute; another session has its own.
# =================================================================================================
rm -rf "$GH_POLL_STATE_DIR"
export GH_POLL_PER_MINUTE=4
check_eq "#1482 loop A takes a look" "took" "$(loop s1 'ghp_take 1000 && echo took')"
check_eq "#1482 loop B, the same session, takes one" "took" "$(loop s1 'ghp_take 1010 && echo took')"
check_eq "#1482 loop A again" "took" "$(loop s1 'ghp_take 1020 && echo took')"
check_eq "#1482 loop B again: four in the minute" "took" "$(loop s1 'ghp_take 1030 && echo took')"
out="$(loop s1 'ghp_take 1040 && echo took || echo "wait $GHP_WHY $GHP_WAIT $GHP_CAP"')"
check_eq "#1482 a fifth look in the same minute waits for the oldest to age out, from either loop" "wait cap 20 4" "$out"
check_eq "#1482 a loop in another session is not held by this one's looks" "took" "$(loop s2 'ghp_take 1040 && echo took')"
check_eq "#1482 once the first look is a minute old the session looks again" "took" "$(loop s1 'ghp_take 1060 && echo took')"
check_eq "#1482 the cap counts only the last minute" "4" "$(wc -l < "$GH_POLL_STATE_DIR/s1/polls" | tr -d ' ')"

# A look that leaves room for others (claude-config#2715): a merge helper only waiting for its turn
# takes a look with one of the minute's looks left free, so the helper holding the turn is never
# held back by the line behind it. Three looks in the minute: a waiter waits for the oldest to age
# out, while a look leaving nothing free (the holder's) is still taken.
rm -rf "$GH_POLL_STATE_DIR"
for t in 1000 1010 1020; do loop s1 "ghp_take $t" >/dev/null; done
out="$(loop s1 'ghp_take 1030 1 && echo took || echo "wait $GHP_WHY $GHP_WAIT $GHP_CAP $GHP_SEEN"')"
check_eq "#2715 a look leaving one free waits with three of four taken, for the oldest to age out" "wait cap 30 3 3" "$out"
check_eq "#2715 the refused look was not counted" "3" "$(wc -l < "$GH_POLL_STATE_DIR/s1/polls" | tr -d ' ')"
check_eq "#2715 a look leaving none free is taken in the same second" "took" "$(loop s1 'ghp_take 1030 && echo took')"
out="$(loop s1 'ghp_take 1035 1 && echo took || echo "wait $GHP_WHY $GHP_WAIT"')"
check_eq "#2715 with four taken it waits until two have aged out, not one" "wait cap 35" "$out"
check_eq "#2715 once enough have aged out it is taken" "took" "$(loop s1 'ghp_take 1080 1 && echo took')"
# Control (L497): two of four taken, a look leaving one free is taken at once.
rm -rf "$GH_POLL_STATE_DIR"
for t in 1000 1010; do loop s1 "ghp_take $t" >/dev/null; done
check_eq "#2715 control: with two of four taken a look leaving one free is taken" "took" "$(loop s1 'ghp_take 1020 1 && echo took')"
# A cap of one leaves nothing to keep free: the look is still taken once a minute, never refused for ever.
rm -rf "$GH_POLL_STATE_DIR"
check_eq "#2715 with a cap of one, a look leaving one free is still taken" "took" "$(GH_POLL_PER_MINUTE=1 loop s1 'ghp_take 1000 1 && echo took')"
check_eq "#2715 and the next waits for the minute, as any look would" "wait cap 60" "$(GH_POLL_PER_MINUTE=1 loop s1 'ghp_take 1000 1 && echo took || echo "wait $GHP_WHY $GHP_WAIT"')"
rm -rf "$GH_POLL_STATE_DIR"

# No session (a helper run by hand): its own key, never a crash, never another session's budget.
out="$(env -u CLAUDE_CODE_SESSION_ID bash -c '. "$1"; ghp_session_key' _ "$LIB")"
check_eq "#1482 with no session the key is no-session" "no-session" "$out"
check_eq "#1482 a session id is kept to a file name's characters" "a_b_c" "$(loop 'a/b c' 'ghp_session_key')"

# A lock left by a loop that died is broken, never waited on for ever.
rm -rf "$GH_POLL_STATE_DIR"; mkdir -p "$GH_POLL_STATE_DIR/s3/.lock"
( exit 0 ) & dead=$!; wait "$dead"
printf '%s' "$dead" > "$GH_POLL_STATE_DIR/s3/.lock/pid"
check_eq "#1482 a dead loop's lock is broken" "took" "$(loop s3 'ghp_take 1000 && echo took')"

# =================================================================================================
# 4. A rate limit answer pauses every loop in the session, for as long as GitHub says.
# =================================================================================================
LIMITED="gh: API rate limit exceeded for user ID 241846707. (HTTP 403)"
SECONDARY="gh: You have exceeded a secondary rate limit. Please wait a few minutes before you try again. (HTTP 403)"
probe_file="$WORKDIR/probe"
cat > "$WORKDIR/probe.sh" <<EOS
#!/usr/bin/env bash
cat "$probe_file"
EOS
chmod +x "$WORKDIR/probe.sh"
probe_ok(){   # $1 = graphql remaining, $2 = graphql reset, $3 = core remaining, $4 = core reset
  printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":%s,"reset":%s},"graphql":{"limit":5000,"remaining":%s,"reset":%s}}}\n' "$3" "$4" "$1" "$2" > "$probe_file"
}

# The reset time: the GraphQL allowance is spent until 1300.
rm -rf "$GH_POLL_STATE_DIR"; probe_ok 0 1300 4989 4000
out="$(loop s1 "ghp_rate_pause '$LIMITED' 1000 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT|\$GHP_SAID\"")"
check "#1482 a spent allowance pauses until GitHub's reset time" "300|" "$out"
check "#1482 and says it is the reset time, naming the allowance" "graphql" "$out"
out="$(loop s1 'ghp_take 1100 && echo took || echo "wait $GHP_WHY $GHP_WAIT"')"
check_eq "#1482 another loop in the session is paused too, until the same reset" "wait pause 200" "$out"
out="$(loop s1 'ghp_take 1100 || echo "$GHP_SAID"')"
check "#1482 and it can say why" "graphql" "$out"
check_eq "#1482 at the reset the session looks again" "took" "$(loop s1 'ghp_take 1300 && echo took')"

# Retry-After: GitHub's own answer to the probe names the wait.
rm -rf "$GH_POLL_STATE_DIR"
printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: 90\r\nContent-Type: application/json\r\n\r\n{"message":"You have exceeded a secondary rate limit."}\n' > "$probe_file"
out="$(loop s1 "ghp_rate_pause '$SECONDARY' 1000 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT|\$GHP_SAID\"")"
check "#1482 Retry-After is honoured" "90|" "$out"
check "#1482 and said" "Retry-After" "$out"
# Retry-After carried in the answer itself is honoured without a probe.
rm -rf "$GH_POLL_STATE_DIR"; : > "$probe_file"
out="$(loop s1 "ghp_rate_pause 'HTTP 429 Too Many Requests
Retry-After: 45' 1000 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT\"")"
check_eq "#1482 Retry-After in GitHub's own answer is honoured" "45" "$out"

# A secondary limit that names no time: a minute, then twice as long each time it refuses again,
# up to the ceiling, and back to a minute once a look is answered.
rm -rf "$GH_POLL_STATE_DIR"; probe_ok 4900 4000 4989 4000
export GH_POLL_RATE_MAX_SECONDS=200
out="$(loop s1 "ghp_rate_pause '$SECONDARY' 1000 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT|\$GHP_SAID\"")"
check "#1482 a burst limit naming no time waits a minute first" "60|" "$out"
check "#1482 and says it named no time" "named no time" "$out"
check_eq "#1482 refused again: twice as long" "120" "$(loop s1 "ghp_rate_pause '$SECONDARY' 1060 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT\"")"
check_eq "#1482 and again, up to the ceiling" "200" "$(loop s1 "ghp_rate_pause '$SECONDARY' 1180 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT\"")"
loop s1 'ghp_answered' >/dev/null
check_eq "#1482 an answered look starts the next pause at a minute again" "60" "$(loop s1 "ghp_rate_pause '$SECONDARY' 1400 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT\"")"
unset GH_POLL_RATE_MAX_SECONDS

# A probe that cannot be read is no reason to look sooner: the burst wait applies.
rm -rf "$GH_POLL_STATE_DIR"; printf 'gh: connection reset by peer\n' > "$probe_file"
check_eq "#1482 an unreadable probe falls back to the burst wait" "60" "$(loop s1 "ghp_rate_pause '$LIMITED' 1000 '$WORKDIR/probe.sh'; echo \"\$GHP_WAIT\"")"

# The probe is a network call, so it runs with the session's lock NOT held: another loop never
# waits on GitHub through the lock, nor breaks it as stale while the probe is out.
rm -rf "$GH_POLL_STATE_DIR"; mkdir -p "$GH_POLL_STATE_DIR/s1"
cat > "$WORKDIR/probe-lock.sh" <<EOS
#!/usr/bin/env bash
if [ -d "$GH_POLL_STATE_DIR/s1/.lock" ]; then echo held > "$WORKDIR/lock-seen"; else echo free > "$WORKDIR/lock-seen"; fi
printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: 30\r\n\r\n{}\n'
EOS
chmod +x "$WORKDIR/probe-lock.sh"
loop s1 "ghp_rate_pause '$SECONDARY' 1000 '$WORKDIR/probe-lock.sh'" >/dev/null
check_eq "#1482 the probe runs with the session's lock free" "free" "$(cat "$WORKDIR/lock-seen" 2>/dev/null)"

# A pause is never shortened by a later, shorter one.
rm -rf "$GH_POLL_STATE_DIR"; probe_ok 0 1300 4989 4000
loop s1 "ghp_rate_pause '$LIMITED' 1000 '$WORKDIR/probe.sh'" >/dev/null
printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: 10\r\n\r\n{}\n' > "$probe_file"
loop s1 "ghp_rate_pause '$SECONDARY' 1010 '$WORKDIR/probe.sh'" >/dev/null
check_eq "#1482 a later shorter pause keeps the longer one" "wait 290" "$(loop s1 'ghp_take 1010 || echo "wait $GHP_WAIT"')"

# =================================================================================================
# 5. Run as a command, for the loops written in TypeScript (the status bar's and scope modes' reads
#    of a pull request), so they follow this one policy rather than a copy of it (L370). One line
#    out, tab separated; a non zero exit only when it was called wrongly.
# =================================================================================================
cli(){ local s="$1"; shift; CLAUDE_CODE_SESSION_ID="$s" bash "$LIB" "$@" 2>&1; }
rm -rf "$GH_POLL_STATE_DIR"; export GH_POLL_PER_MINUTE=2
check_eq "#1482 take: a look is taken" "ok" "$(cli s1 take 1000)"
check_eq "#1482 take: and another" "ok" "$(cli s1 take 1001)"
check_eq "#1482 take: the minute full says wait, why and how long" "$(printf 'wait\tcap\t58\t')" "$(cli s1 take 1002)"
check_eq "#1482 next: unchanged doubles, from the policy's own base and ceiling" "120" "$(cli s1 next 60 0)"
check_eq "#1482 next: up to the policy's ceiling" "180" "$(cli s1 next 120 0)"
check_eq "#1482 next: changed starts again at the base" "60" "$(cli s1 next 180 1)"
check_eq "#1482 next: a caller's own ceiling (scope modes keeps ten minutes)" "600" "$(cli s1 next 480 0 60 600)"
check_eq "#1482 next: and its own base" "30" "$(cli s1 next 480 1 30 600)"
cat > "$WORKDIR/probe-cli.sh" <<'EOS'
#!/usr/bin/env bash
printf 'HTTP/2.0 403 Forbidden\r\nRetry-After: 75\r\n\r\n{}\n'
EOS
chmod +x "$WORKDIR/probe-cli.sh"
export GH_POLL_PROBE="$WORKDIR/probe-cli.sh"
out="$(cli s1 failed 1100 "$SECONDARY")"
check_eq "#1482 failed: a rate limit pauses the session, saying for how long and why" "$(printf 'paused\t75\tGitHub said to wait 75s (Retry-After)')" "$out"
check_eq "#1482 take: then waits out the pause" "$(printf 'wait\tpause\t75\tGitHub said to wait 75s (Retry-After)')" "$(cli s1 take 1100)"
check_eq "#1482 failed: any other failure is not a pause" "other" "$(cli s1 failed 1100 'gh: Not Found (HTTP 404)')"
check_eq "#1482 answered" "ok" "$(cli s1 answered)"
unset GH_POLL_PROBE GH_POLL_PER_MINUTE
out="$(cli s1 sideways 2>&1)"; rc=$?
check_eq "#1482 a command it does not know exits 64" "64" "$rc"
check "#1482 and names what it knows" "take" "$out"

# =================================================================================================
# 5b. Python's way onto the command, lib/gh_poll.py (#5098), the counterpart of mod-kit's ghpoll.ts:
#     it runs the real library and holds none of its rules, so each answer below is the library's.
#     An answer it cannot read, or a library that cannot run, is an error, never a yes or a no.
# =================================================================================================
cat > "$WORKDIR/bridge.py" <<'PY'
import os, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import gh_poll
op, rest = sys.argv[2], sys.argv[3:]
kw = {"session": os.environ.get("BRIDGE_SESSION") or None}
if os.environ.get("BRIDGE_LIB"):
    kw["lib"] = os.environ["BRIDGE_LIB"]
try:
    if op == "take":
        print(gh_poll.take(int(rest[0]), **kw))
    elif op == "failed":
        print(gh_poll.failed(int(rest[0]), rest[1], **kw))
    elif op == "answered":
        print(gh_poll.answered(**kw))
    elif op == "next":
        b = [int(x) for x in rest[2:]]
        print(gh_poll.next_wait(int(rest[0]), rest[1] == "1", *b, **kw))
except gh_poll.PollError as e:
    print("PollError:", e)
PY
bridge(){ local s="$1"; shift; BRIDGE_SESSION="$s" python3 -I "$WORKDIR/bridge.py" "$DIR/lib" "$@" 2>&1; }
rm -rf "$GH_POLL_STATE_DIR"; export GH_POLL_PER_MINUTE=2
check_eq "#5098 bridge: take, a look is taken" "None" "$(bridge s7 take 1000)"
check_eq "#5098 bridge: and another" "None" "$(bridge s7 take 1001)"
check_eq "#5098 bridge: the minute full says wait, why and how long" "Wait(why='cap', seconds=58, said='')" "$(bridge s7 take 1002)"
check_eq "#5098 bridge: the looks are counted in the session it names" "2" "$(wc -l < "$GH_POLL_STATE_DIR/s7/polls" | tr -d ' ')"
check_eq "#5098 bridge: another session has its own minute" "None" "$(bridge s8 take 1002)"
check_eq "#5098 bridge: next, unchanged doubles from the policy's own base and ceiling" "120" "$(bridge s7 next 60 0)"
check_eq "#5098 bridge: next, within a caller's own base and ceiling" "8" "$(bridge s7 next 8 0 2 8)"
check_eq "#5098 bridge: next, changed starts again at the caller's base" "2" "$(bridge s7 next 8 1 2 8)"
check_eq "#5098 bridge: next, a base without a ceiling is an error, never dropped" "PollError: next_wait takes a base and a ceiling together, or neither" "$(bridge s7 next 8 0 2)"
export GH_POLL_PROBE="$WORKDIR/probe-cli.sh"
check_eq "#5098 bridge: failed, a rate limit pauses the session" "Paused(seconds=75, said='GitHub said to wait 75s (Retry-After)')" "$(bridge s7 failed 1100 "$SECONDARY")"
check_eq "#5098 bridge: take then waits out the pause" "Wait(why='pause', seconds=75, said='GitHub said to wait 75s (Retry-After)')" "$(bridge s7 take 1100)"
check_eq "#5098 bridge: failed, any other failure is not a pause" "None" "$(bridge s7 failed 1100 'gh: Not Found (HTTP 404)')"
check_eq "#5098 bridge: answered" "None" "$(bridge s7 answered)"
unset GH_POLL_PROBE GH_POLL_PER_MINUTE
check "#5098 bridge: a library that cannot run is an error" "PollError:" "$(BRIDGE_LIB="$WORKDIR/no-such-lib.sh" bridge s7 take 1000)"
printf '#!/usr/bin/env bash\necho sideways\n' > "$WORKDIR/odd-lib.sh"
check "#5098 bridge: an answer it cannot read is an error, never a look taken" "PollError: gh-poll.sh answered a look with \"sideways\"" "$(BRIDGE_LIB="$WORKDIR/odd-lib.sh" bridge s7 take 1000)"
check "#5098 bridge: nor a next wait" "PollError:" "$(BRIDGE_LIB="$WORKDIR/odd-lib.sh" bridge s7 next 2 0)"
# It holds no copy of the policy's rules (L370): no number of the policy's is written in it. The
# lines of a file holding one, as a whole number or with a decimal point (60, 60.0), read with no
# word boundary escape, which greps read differently.
policy_numbers_in(){ grep -n -E '(^|[^0-9.])(60|180|960)(\.0*)?([^0-9.]|$)' "$1"; }
check_eq "#5098 bridge: holds none of the library's numbers" "" "$(policy_numbers_in "$DIR/lib/gh_poll.py")"
# Control (L1): the same reading finds a number of the policy's planted in a copy, in either spelling.
{ cat "$DIR/lib/gh_poll.py"; printf 'CAP = 60\n'; } > "$WORKDIR/gh_poll_60.py"
{ cat "$DIR/lib/gh_poll.py"; printf 'wait(timeout=960.0)\n'; } > "$WORKDIR/gh_poll_960.py"
check "#5098 bridge: control, a whole number of the policy's is found" "CAP = 60" "$(policy_numbers_in "$WORKDIR/gh_poll_60.py")"
check "#5098 bridge: control, and one written with a decimal point" "timeout=960.0" "$(policy_numbers_in "$WORKDIR/gh_poll_960.py")"

# =================================================================================================
# 6. No instruction tells a session to run gh's own checks watcher (`gh pr checks --watch`, `gh run
#    watch`), whose loop is gh's and so can follow none of this policy: no growing wait, no pause on a
#    rate limit, not counted in the session's looks. The skills, commands, agents and the global
#    CLAUDE.md are read, since they are what sessions do; the shared watcher is merge-when-ready.sh.
#    Read by what an instruction does (L247): either spelling, any flags between.
# =================================================================================================
PAYLOAD="$(cd "$DIR/.." && pwd)"
told="$(grep -rn -E 'gh (-R [^ ]+ )?pr checks [^`]*--watch|gh (-R [^ ]+ )?run watch' \
  "$PAYLOAD/skills" "$PAYLOAD/commands" "$PAYLOAD/agents" "$PAYLOAD/CLAUDE.md" --include='*.md' 2>/dev/null)"
check_eq "#1482 no skill, command, agent or global rule tells a session to run gh's own watcher (use merge-when-ready.sh)" "" "$told"
# Control: the same search finds such an instruction when one is there, so its silence means none.
mkdir -p "$WORKDIR/skills/x"; printf 'Wait: `gh pr checks 7 --watch --interval 60`.\n' > "$WORKDIR/skills/x/SKILL.md"
check "#1482 control: the search finds a watcher instruction" "SKILL.md" "$(grep -rn -E 'gh (-R [^ ]+ )?pr checks [^`]*--watch|gh (-R [^ ]+ )?run watch' "$WORKDIR/skills" --include='*.md')"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
