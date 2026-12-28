#!/usr/bin/env bash
# The warning that the payload is being edited in a checkout the daemon will revert
# (claude-config#279).
#
# On 2026-09-03 most of a day's work was made in the development checkout and pushed, and at 11:03
# the watch daemon on the SAME Mac mirrored its ~/.claude up over payload/ and reverted 84 files in
# one commit, deleting lib/match-open-issues.py outright, because a file that exists only in the
# repo is one the mirror has never heard of and it runs with --delete. Nothing warned before it and
# the tests passed afterwards, because they were reverted alongside the code they covered. It was
# found by an unrelated ratchet days later. The rule was written into DESIGN.md, which is a rule in
# prose and therefore a hope (L27).
#
# Every case here drives the real hook. The watcher is a REAL process with a real command line
# rather than a stub of `ps`, because what the hook has to get right is reading a live process
# (L52), and the two ways that goes wrong, a pid that is dead and a pid the system has handed to
# something else, are both cases here (L237).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
HOOK="$DIR/payload-revert-warning.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "test-payload-revert-warning: there is no payload-revert-warning.sh beside this suite at $DIR, so nothing could be run." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs payload-revert-warning.sh beside it, and $DIR does not hold one"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
fi

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-revert-warning.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones of the tool: the development checkout, and the one the daemon runs from. Each is a
# directory holding a claude-sync and a payload/, which is what makes it a clone of this tool.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/src/payload/hooks" "$FIX/state" "$FIX/elsewhere"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
# The development checkout is a real git checkout, because that is what the daemon can reach: the
# same folder with no repository is a plain copy, which is not warned about (claude-config#2705).
# The daemon's clone is one too, so a case about it is quiet for being the watcher's own clone and
# never for being a plain copy.
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || {
  echo "test-payload-revert-warning: git init left no repository in the fixture checkouts, so no case could ask about a checkout." >&2
  printf 'SUITE-NOT-RUN %s\n' "the fixture checkouts could not be made git checkouts"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}

HOLD="$FIX/hold"
# Whose hold counts depends on the session asking (claude-config#1886), and this suite runs inside a
# session whose id Claude Code exports; each case names its own session in the payload instead.
unset CLAUDE_CODE_SESSION_ID
PIDF="$FIX/watch.pid"

# A REAL process whose command line is the one the daemon has. `exec -a` puts the script path and
# the subcommand into argv, so `ps -o command=` reads exactly what it reads for the live daemon,
# and it is a single process, so killing the pid leaves nothing behind (L321). Started by a subshell
# that ends at once and writes nowhere, its pid recorded, so it is never this suite's child: one that
# ran out while a check was printing would cut the line short on bash 3.2 (L1035, #2040).
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 300' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
# Wait for the process to be readable rather than sleeping a fixed time, so the suite is not timing
# the machine's load (L290).
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *)
    echo "test-payload-revert-warning: the fixture watcher process never showed a claude-sync watch command line, so the hook could not be asked anything." >&2
    printf 'SUITE-NOT-RUN %s\n' "the fixture watcher process could not be started with a readable command line"
    echo "passed: $pass, failed: $fail"
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
    exit 2 ;;
esac
printf '%s\n' "$WPID" > "$PIDF"

run(){ # run <session> <cwd> [pid-file] -> the hook's stdout
  local sess="$1" cwd="$2" pidf="${3:-$PIDF}"
  printf '{"session_id":"%s","cwd":"%s"}' "$sess" "$cwd" \
    | env SYNC_WATCH_PID_FILE="$pidf" SYNC_HOLD_FILE="$HOLD" \
          CLAUDE_PAYLOAD_WARN_STATE_DIR="$FIX/state" bash "$HOOK" 2>/dev/null
}
fresh(){ rm -f "$FIX/state"/* 2>/dev/null; }

# ---------------------------------------------------------------------------
# It speaks, on the FIRST prompt, which is the whole point: before the day's work rather than after
# it. This is deliberately unlike rule-files-changed.sh, which re-seeds quietly on a first prompt
# because its subject is a CHANGE. Here the condition itself is the report.
fresh
out1="$(run s1 "$FIX/dev")"
case "$out1" in
  *"$FIX/dev"*) check "#279 the development checkout is named" ok ;;
  *)            check "#279 the development checkout is named" "out=$out1" ;;
esac
case "$out1" in
  *"claude-sync hold"*) check "#279 and the notice names the hold command" ok ;;
  *)                    check "#279 and the notice names the hold command" "out=$out1" ;;
esac
case "$out1" in
  *"$FIX/src"*) check "#279 and the clone the daemon runs from is named" ok ;;
  *)            check "#279 and the clone the daemon runs from is named" "out=$out1" ;;
esac
# The half a hold does not solve: a hold expires, and if ~/.claude was never made to match, the
# next send reverts the work anyway. A notice that stops at the hold teaches half the remedy (L111).
case "$out1" in
  *".claude"*) check "#279 and it says the config directory must be made to match afterwards" ok ;;
  *)           check "#279 and it says the config directory must be made to match afterwards" "out=$out1" ;;
esac

# ONE notice per state, not one per prompt: the noise it exists to prevent (the sibling rule).
out2="$(run s1 "$FIX/dev")"
[ -z "$out2" ] \
  && check "#279 a second prompt in the same state is quiet" ok \
  || check "#279 a second prompt in the same state is quiet" "out=$out2"

# A DIFFERENT session gets its own notice: two sessions open at once must each be told (the state
# is keyed on the session, as the sibling's is).
out3="$(run s2 "$FIX/dev")"
[ -n "$out3" ] \
  && check "#279 a second session is told as well" ok \
  || check "#279 a second session is told as well" "it said nothing"

# ---------------------------------------------------------------------------
# A hold is the remedy, so it must silence it, and its EXPIRY must bring it back. A hold that runs
# out while a session is still editing is the same loss with a delay on it.
fresh
printf '%s %s host held for a reason\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$HOLD"
out4="$(run s1 "$FIX/dev")"
[ -z "$out4" ] \
  && check "#279 a live hold silences it" ok \
  || check "#279 a live hold silences it" "out=$out4"

printf '%s %s host held for a reason\n' "$(( $(date +%s) - 60 ))" "$(( $(date +%s) - 3660 ))" > "$HOLD"
out5="$(run s1 "$FIX/dev")"
[ -n "$out5" ] \
  && check "#279 and it speaks again once that hold has expired" ok \
  || check "#279 and it speaks again once that hold has expired" "it stayed quiet"

# Only this session's own hold, or one with no session recorded, is a remedy for this session
# (claude-config#1886): its edits are sent the moment another session releases.
fresh
printf '%s %s host session=s2 their work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$HOLD"
out5b="$(run s1 "$FIX/dev")"
[ -n "$out5b" ] \
  && check "#1886 another session's hold does not silence it" ok \
  || check "#1886 another session's hold does not silence it" "it stayed quiet"
case "$out5b" in
  *"session s2 holds"*) check "#1886 and it names the session whose hold that is" ok ;;
  *)                    check "#1886 and it names the session whose hold that is" "out=$out5b" ;;
esac
fresh
printf '%s %s host session=s1 my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$HOLD"
out5c="$(run s1 "$FIX/dev")"
[ -z "$out5c" ] \
  && check "#1886 this session's own hold silences it" ok \
  || check "#1886 this session's own hold silences it" "out=$out5c"

# Reading the marker must not CLEAR it. claude-sync's own hold_remaining deletes an expired or
# unreadable marker, which is right for the tool and wrong for a hook: a hook that removes a
# decision somebody made destroys state it does not own (L5).
[ -f "$HOLD" ] \
  && check "#279 and reading an expired hold does not delete the marker" ok \
  || check "#279 and reading an expired hold does not delete the marker" "the hook removed $HOLD"

printf 'not a number at all\n' > "$HOLD"
fresh
out6="$(run s1 "$FIX/dev")"
[ -f "$HOLD" ] \
  && check "#279 and an unreadable hold marker is left where it is" ok \
  || check "#279 and an unreadable hold marker is left where it is" "the hook removed $HOLD"
# An unreadable marker is not a hold: obeying it would stop the notice for as long as the bad file
# sits there, which is the direction that loses work (L11, fail closed).
[ -n "$out6" ] \
  && check "#279 and an unreadable hold marker does not pass for a hold" ok \
  || check "#279 and an unreadable hold marker does not pass for a hold" "it stayed quiet"
rm -f "$HOLD"

# ---------------------------------------------------------------------------
# Every reason there is nothing to warn about, each of which must be silent.
fresh
out7="$(run s1 "$FIX/src")"
[ -z "$out7" ] \
  && check "#279 editing the clone the daemon runs from is not warned about" ok \
  || check "#279 editing the clone the daemon runs from is not warned about" "out=$out7"

fresh
out8="$(run s1 "$FIX/elsewhere")"
[ -z "$out8" ] \
  && check "#279 a directory that is not a clone of this tool is not warned about" ok \
  || check "#279 a directory that is not a clone of this tool is not warned about" "out=$out8"

fresh
out9="$(run s1 "$FIX/dev" "$FIX/nosuchpidfile")"
[ -z "$out9" ] \
  && check "#279 with no watcher there is nothing to revert the work" ok \
  || check "#279 with no watcher there is nothing to revert the work" "out=$out9"

# A pid that is DEAD, and a pid the system has handed to something else. Both read as a live
# watcher to anything that trusts the number in the file (L237, L70).
fresh
printf '%s\n' "999999" > "$FIX/deadpid"
out10="$(run s1 "$FIX/dev" "$FIX/deadpid")"
[ -z "$out10" ] \
  && check "#279 a stale pid is not a live watcher" ok \
  || check "#279 a stale pid is not a live watcher" "out=$out10"

fresh
printf '%s\n' "$$" > "$FIX/otherpid"
out11="$(run s1 "$FIX/dev" "$FIX/otherpid")"
[ -z "$out11" ] \
  && check "#279 a live pid that is not a claude-sync watcher is not one either" ok \
  || check "#279 a live pid that is not a claude-sync watcher is not one either" "out=$out11"

# The control for all six silences above: with the fixture back in its warning state the hook still
# speaks, so a silence above is the condition under test rather than a hook that says nothing at
# all (L159).
fresh
out12="$(run s1 "$FIX/dev")"
[ -n "$out12" ] \
  && check "#279 and the fixture still warns once the reason for silence is removed" ok \
  || check "#279 and the fixture still warns once the reason for silence is removed" "it stayed quiet"

# An agent's own linked worktree on its own branch is not at risk, and this agrees with the payload
# write gate about that (claude-config#800, L370): quiet there, and still a warning in a worktree on
# the default branch, from the same shared question.
G="$FIX/gitfix"
mkdir -p "$G"
git init -q "$G/primary" 2>/dev/null
GG(){ git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "${@:2}"; }
GG "$G/primary" symbolic-ref HEAD refs/heads/main
mkdir -p "$G/primary/payload"; : > "$G/primary/claude-sync"; printf 'x\n' > "$G/primary/payload/a.md"
GG "$G/primary" add claude-sync payload/a.md
GG "$G/primary" commit -q -m seed
GG "$G/primary" checkout -q -b other
GG "$G/primary" worktree add -q -b feat "$G/wt" 2>/dev/null
GG "$G/primary" worktree add -q "$G/wtmain" main 2>/dev/null
fresh
out_wt="$(run s1 "$G/wt")"
[ -z "$out_wt" ] && check "#800 an agent's linked worktree on its own branch is not warned about" ok \
  || check "#800 an agent's linked worktree on its own branch is not warned about" "out=$out_wt"
fresh
out_main="$(run s1 "$G/wtmain")"
[ -n "$out_main" ] && check "#800 a linked worktree on the default branch still is" ok \
  || check "#800 a linked worktree on the default branch still is" "it stayed quiet"
fresh
out_primary="$(run s1 "$G/primary")"
[ -n "$out_primary" ] && check "#800 and so is the primary checkout" ok \
  || check "#800 and so is the primary checkout" "it stayed quiet"

# A plain copy of the tree with no repository around it is out of the daemon's reach, and this
# agrees with the payload write gate about that too (claude-config#2705, L370): quiet in a copy kept
# in a session notes folder, and still a warning once that same copy is a git checkout of its own,
# or when git cannot be asked.
N="$FIX/home/.claude/state/session-notes/project/session/2678"
mkdir -p "$N/copy/payload/hooks"; : > "$N/copy/claude-sync"
fresh
out_copy="$(run s1 "$N/copy")"
[ -z "$out_copy" ] && check "#2705 a plain copy with no repository is not warned about" ok \
  || check "#2705 a plain copy with no repository is not warned about" "out=$out_copy"
cp -R "$N/copy" "$N/gitcopy"
git init -q "$N/gitcopy" 2>/dev/null
fresh
out_gitcopy="$(run s1 "$N/gitcopy")"
[ -n "$out_gitcopy" ] && check "#2705 the same copy is warned about once it is a git checkout" ok \
  || check "#2705 the same copy is warned about once it is a git checkout" "it stayed quiet"
mkdir -p "$FIX/nogit"; printf '#!/usr/bin/env bash\nexit 1\n' > "$FIX/nogit/git"; chmod +x "$FIX/nogit/git"
fresh
out_nogit="$(printf '{"session_id":"s1","cwd":"%s"}' "$N/copy" \
  | env PATH="$FIX/nogit:$PATH" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" \
        CLAUDE_PAYLOAD_WARN_STATE_DIR="$FIX/state" bash "$HOOK" 2>/dev/null)"
[ -n "$out_nogit" ] && check "#2705 and a plain copy still is when git cannot run" ok \
  || check "#2705 and a plain copy still is when git cannot run" "it stayed quiet"

# A subdirectory of the checkout is the same checkout: a session is rarely sitting at the root.
fresh
out13="$(run s1 "$FIX/dev/payload/hooks")"
[ -n "$out13" ] \
  && check "#279 a subdirectory of the checkout is the same checkout" ok \
  || check "#279 a subdirectory of the checkout is the same checkout" "it stayed quiet"

# ---------------------------------------------------------------------------
# No session id means a first prompt cannot be told from a later one. Said on stderr and passed
# over, rather than reported as a clean answer (L98), matching the sibling hook exactly.
fresh
err14="$(printf '{"cwd":"%s"}' "$FIX/dev" \
  | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" \
        CLAUDE_PAYLOAD_WARN_STATE_DIR="$FIX/state" bash "$HOOK" 2>&1 >/dev/null)"
case "$err14" in
  *session*) check "#279 a payload with no session says so rather than reporting silence" ok ;;
  *)         check "#279 a payload with no session says so rather than reporting silence" "err=$err14" ;;
esac

# ---------------------------------------------------------------------------
# What it cannot read is said, never taken for nothing to say (claude-config#1900, L10).
#
# A prompt holding a byte that is not UTF-8: jq reads it as U+FFFD, and python3 reading its stdin in
# text mode raised, so the session came back unknown and the warning was never given.
bad_byte_measured python-stdin "#1900 payload-revert-warning reading a byte that is not UTF-8" || true
fresh
out_bad="$(printf '{"session_id":"sbad","cwd":"%s","prompt":"a\xffb"}' "$FIX/dev" \
  | env LC_ALL="$BAD_BYTE_LOCALE" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" \
        CLAUDE_PAYLOAD_WARN_STATE_DIR="$FIX/state" bash "$HOOK" 2>/dev/null)"
case "$out_bad" in
  *"$FIX/dev"*) check "#1900 a prompt holding a byte that is not UTF-8 still gets the warning" ok ;;
  *)            check "#1900 a prompt holding a byte that is not UTF-8 still gets the warning" "out=$out_bad" ;;
esac

# lib/sync-clone.sh was sourced with `|| exit 0`, so with it missing this said nothing at all, which
# reads exactly as a checkout nothing can revert. Now it says, in its own notice, that it could not
# check and why, once per session like every other state.
rm -rf "$FIX/nolib"; mkdir -p "$FIX/nolib"
cp "$HOOK" "$FIX/nolib/payload-revert-warning.sh"
cp -RL "$DIR/lib" "$FIX/nolib/lib"
rm -f "$FIX/nolib/lib/sync-clone.sh"
fresh
run_nolib(){ printf '{"session_id":"%s","cwd":"%s"}' "$1" "$FIX/dev" \
  | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" CLAUDE_PAYLOAD_WARN_STATE_DIR="$FIX/state" \
        bash "$FIX/nolib/payload-revert-warning.sh" 2>/dev/null; }
out_nolib="$(run_nolib snolib)"
case "$out_nolib" in
  *"lib/sync-clone.sh"*) check "#1900 with lib/sync-clone.sh missing it says it could not check, naming the library" ok ;;
  *)                     check "#1900 with lib/sync-clone.sh missing it says it could not check, naming the library" "out=$out_nolib" ;;
esac
case "$out_nolib" in
  *"claude-sync pull"*) check "#1900 and says how to restore it" ok ;;
  *)                    check "#1900 and says how to restore it" "out=$out_nolib" ;;
esac
# Said to the person as well as the session (#1924). A UserPromptSubmit hook's plain stdout reaches
# Claude as context and shows the person nothing, so stdout is one JSON object: the notice as a
# systemMessage, and the same text as the prompt's additionalContext, which the session read before.
. "$DIR/lib/hook-notice.sh"
why_nolib="$(hook_notice_verdict "$out_nolib" 'could not load lib/sync-clone\.sh')"
[ -z "$why_nolib" ] && check "#1924 the could not check notice is a systemMessage the person sees" ok \
  || check "#1924 the could not check notice is a systemMessage the person sees" "$why_nolib"
ctx_nolib="$(printf '%s' "$out_nolib" | python3 -c 'import json, sys
try:
    h = json.load(sys.stdin).get("hookSpecificOutput") or {}
    print(h.get("hookEventName"), "could not load lib/sync-clone.sh" in (h.get("additionalContext") or ""))
except Exception as e:
    print("broken: %s" % e)' 2>&1)"
[ "$ctx_nolib" = "UserPromptSubmit True" ] && check "#1924 and the session is still told, as the prompt's additionalContext" ok \
  || check "#1924 and the session is still told, as the prompt's additionalContext" "got: $ctx_nolib out=$out_nolib"
out_nolib2="$(run_nolib snolib)"
[ -z "$out_nolib2" ] && check "#1900 and says it once per session, not on every prompt" ok \
  || check "#1900 and says it once per session, not on every prompt" "out=$out_nolib2"

# ---------------------------------------------------------------------------
# A watcher it cannot read is not one that is absent (claude-config#3547). The command line is read
# with ps, whose failure was discarded, so a ps that could not run left this saying nothing, which
# reads exactly as a checkout nothing can revert. Now it says once that it could not check, the way
# it does of a library it cannot load. ps is taken away for the hook alone, by a stand in first on
# PATH that fails.
BADPS="$FIX/badps"; mkdir -p "$BADPS"
printf '#!/bin/sh\necho "ps: operation not permitted" >&2\nexit 1\n' > "$BADPS/ps"
chmod +x "$BADPS/ps"
if PATH="$BADPS:$PATH" ps -o command= -p "$WPID" >/dev/null 2>&1; then
  check "#3547 the stand in ps really fails" "it answered, so nothing below measures a ps that cannot run"
else check "#3547 the stand in ps really fails" ok; fi
rm -f "$HOLD"
fresh
out_unread="$(PATH="$BADPS:$PATH" run sunread "$FIX/dev")"
case "$out_unread" in
  *"could not be read"*) check "#3547 with a ps that fails it says the watcher could not be read, instead of nothing" ok ;;
  *)                     check "#3547 with a ps that fails it says the watcher could not be read, instead of nothing" "out=$out_unread" ;;
esac
case "$out_unread" in
  *"ps -o command= -p $WPID"*) check "#3547 naming the command that failed" ok ;;
  *)                           check "#3547 naming the command that failed" "out=$out_unread" ;;
esac
case "$out_unread" in
  *"$FIX/dev"*"claude-sync hold"*) check "#3547 and the checkout, and the hold that still protects it" ok ;;
  *)                               check "#3547 and the checkout, and the hold that still protects it" "out=$out_unread" ;;
esac
# Nothing here saw a live watcher, so the notice must not say one is live (L11).
case "$out_unread" in
  *"a watch daemon is live on this Mac running from"*) check "#3547 without claiming a watcher is live" "out=$out_unread" ;;
  *)                                                   check "#3547 without claiming a watcher is live" ok ;;
esac
why_unread="$(hook_notice_verdict "$out_unread" 'could not be read')"
[ -z "$why_unread" ] && check "#3547 as a systemMessage the person sees" ok \
  || check "#3547 as a systemMessage the person sees" "$why_unread"
out_unread2="$(PATH="$BADPS:$PATH" run sunread "$FIX/dev")"
[ -z "$out_unread2" ] && check "#3547 once per state, not on every prompt" ok \
  || check "#3547 once per state, not on every prompt" "out=$out_unread2"
# ps answering again is a new state, and the watcher it then sees is warned about as ever.
out_unread3="$(run sunread "$FIX/dev")"
case "$out_unread3" in
  *"$FIX/src"*) check "#3547 and once ps answers, the live watcher is warned about as before" ok ;;
  *)            check "#3547 and once ps answers, the live watcher is warned about as before" "out=$out_unread3" ;;
esac
# And nothing else: a hold covers the checkout whatever ps does, and with no pid file ps is never asked.
fresh
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$HOLD"
out_unread_held="$(PATH="$BADPS:$PATH" run sunread2 "$FIX/dev")"
[ -z "$out_unread_held" ] && check "#3547 under a hold it stays quiet while ps cannot run" ok \
  || check "#3547 under a hold it stays quiet while ps cannot run" "out=$out_unread_held"
rm -f "$HOLD"
fresh
out_unread_nopid="$(PATH="$BADPS:$PATH" run sunread3 "$FIX/dev" "$FIX/nosuchpidfile")"
[ -z "$out_unread_nopid" ] && check "#3547 with no pid file it stays quiet whatever ps does" ok \
  || check "#3547 with no pid file it stays quiet whatever ps does" "out=$out_unread_nopid"
fresh
out_unread_else="$(PATH="$BADPS:$PATH" run sunread4 "$FIX/elsewhere")"
[ -z "$out_unread_else" ] && check "#3547 and outside any checkout it stays quiet" ok \
  || check "#3547 and outside any checkout it stays quiet" "out=$out_unread_else"

# ---------------------------------------------------------------------------
# And the wiring, in the same suite, because a check nothing invokes is the defect this closes
# (L3, L27). Same two places as the sibling: the shipped settings in the checkout, the installed
# ones on a deployed Mac.
SETTINGS_DIR="${PAYLOAD_REVERT_SETTINGS_DIR:-$DIR/..}"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$SETTINGS_DIR")"
case "$SETTINGS" in
  */settings.json) SETTINGS_KIND="the settings installed on this Mac" ;;
  ?*) SETTINGS_KIND="the settings the sync ships" ;;
  *) SETTINGS_KIND="" ;;
esac
if [ -z "$SETTINGS" ]; then
  echo "test-payload-revert-warning: neither settings.hooks.json nor settings.json is in $SETTINGS_DIR, so nothing there states which hooks are registered and the wiring could not be checked." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the settings file that registers the hook, and $SETTINGS_DIR holds neither settings.hooks.json nor settings.json"
else
  grep -F 'payload-revert-warning.sh' "$SETTINGS" > /dev/null \
    && check "the hook is named in $SETTINGS_KIND" ok \
    || check "the hook is named in $SETTINGS_KIND" "$(basename "$SETTINGS") does not mention payload-revert-warning.sh"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
