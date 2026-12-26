#!/usr/bin/env bash
#
# verification-tally-notice.sh
# Claude Code PostToolUse(Bash) hook (claude-config#1529): once a repository's pass rate in its warn
# tally has moved, or held high, since Dan was last asked (verification.py tally_due, the rule's one
# home, claude-config#5226), ask the MAIN session to put the switch to block question to him as a
# picker, with what the tally saw. Never on a count of merges alone: at a rate that does not move
# the answer cannot change.
#
# require-verification-run.sh judges every merge it sees in a repository whose areas.json says
# `mode: warn`, and appends its verdict to that repository's tally, keyed by pull request. Warn mode
# exists to watch real merges before anything blocks (L56), and a tally nobody reads is the counter
# that is not a detector (L357), so this is what reads it. Keyed on the STATE reached (the tally's
# pass rate against the rate last asked at), never on a merge having just happened, so a rate reached
# through a subagent's merge or through merge-when-ready.sh is still asked about here (L247).
#
# THE MERGES NO HOOK SAW (claude-config#5284). A merge made on the GitHub website or by another tool
# never reaches the gate, and one made with ALLOW_UNVERIFIED_MERGE=1 leaves it before it judges, so
# this hook also starts the count that puts those in the tally:
# `merge_check.py unseen --detach`, which reads each repository's merged pull requests in a process
# of its own, one count of a repository at a time. The start looks for the count failing at once
# for at most half a second (DETACH_LOOK_S), and only on a call where a count is due; it never waits
# for the count itself. When a count is next due is kept as a time in
# merge-tally/unseen-next, so the calls in between start no python for it. The question is held
# while a count runs, and where the merges could not be counted it says so, with why, and does not
# recommend block on a rate that may leave merges out.
#
# Guards:
#   agent_id in the payload     a subagent has nobody to ask; the main session's payload carries none
#   CLAUDE_DETACHED_RUN set     a headless run has nobody to ask
#   no tally folder             no repository has been judged in warn mode: leaves before python
#   asleep (sleep mode)         nobody is there; it is asked after wake, with nothing marked. The
#                               count is still started, since the gate's verdicts read it at night too
# Each question is marked asked by verification.py at the rate and time it was asked at, so it comes
# again only when the rate moves from there, or holds high for a whole week after, never on every
# tool call.
#
# Fails QUIET: anything it cannot read exits 0 with no output, since a notice that cannot be read
# costs one late question, and this hook runs after every Bash call in every session. A count that
# could not be made is never quiet: it is recorded beside the tally and said in the question and in
# the gate's verdicts.
#
# Seams: VERIFICATION_HOME (verification.py), VR_SCRIPTS (the skill's scripts folder), CLAUDE_SLEEP_RECORD
# (lib/sleep.sh).

set -uo pipefail

[ -n "${CLAUDE_DETACHED_RUN:-}" ] && exit 0
payload="$(cat 2>/dev/null || true)"
# Cleaned by the shared reader when it loads: a lone surrogate escape anywhere in the payload
# (an emoji cut in half is enough) makes jq read none of it (claude-config#1944). Without the
# library the payload is read as it came, as before.
case "${BASH_SOURCE[0]}" in */*) _ps_dir="${BASH_SOURCE[0]%/*}" ;; *) _ps_dir=. ;; esac
. "$_ps_dir/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"
case "$payload" in *'"agent_id"'*) exit 0 ;; esac

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
TALLY_DIR="${VERIFICATION_HOME:-$HOME/.claude-verification}/merge-tally"
[ -d "$TALLY_DIR" ] || exit 0

command -v python3 >/dev/null 2>&1 || exit 0
SCRIPTS="${VR_SCRIPTS:-$HOOK_DIR/../skills/verification-guides/scripts}"
[ -f "$SCRIPTS/verification.py" ] || exit 0

# A time that does not read is one that has passed: the count's own record decides whether one is
# due, and writes the time again.
next="$(cat "$TALLY_DIR/unseen-next" 2>/dev/null || true)"
case "$next" in ''|*[!0-9]*) next=0 ;; esac
if [ "$(date +%s)" -ge "$next" ] && [ -f "$SCRIPTS/merge_check.py" ]; then
  python3 "$SCRIPTS/merge_check.py" unseen --detach >/dev/null 2>&1 || true
fi

if . "$HOOK_DIR/lib/sleep.sh" 2>/dev/null && sleep_active --payload "$payload"; then
  exit 0
fi

# Read without marking: the question is marked asked only once it has been handed over below, so a
# failure building it costs a repeat, never a lost question.
due="$(python3 "$SCRIPTS/verification.py" tally due 2>/dev/null)" || exit 0
[ -n "$due" ] || exit 0

# The folder the code below imports verification from, only for the rule's numbers, is spelt from
# HOOK_DIR, this hook's own folder, never taken from $SCRIPTS: that one starts from VR_SCRIPTS,
# which the environment may set, so the Slack drafts gate cannot tell which verification.py would be
# imported and refuses this hook, and since claude-config#2678 the suite that runs it, as an import
# it cannot place (measured through the gate's wrapper, 2026-11-10). Never cut from BASH_SOURCE
# with %/* here: that leaves a bare name whole, so run as `bash verification-tally-notice.sh` from
# this folder the folder was not found and the notice ended with nothing said.
reason="$(printf '%s' "$due" | python3 -B -c '
import json, sys
sys.path.insert(0, sys.argv[1])
import verification as v
import merge_check as mc
sys.stdout.reconfigure(errors="replace")
due = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
if not due:
    sys.exit(0)
pct = lambda r: "%d%%" % v._points(r)
parts = []
for d in due:
    kinds = ", ".join("%s %d" % (k, n) for k, n in sorted(d["kinds"].items(), key=lambda kv: -kv[1])) or "none"
    if d["why"] == "held":
        seen = ("the pass rate over the last %d pull requests judged in warn mode has held at %d%% or more for %d"
                " days, and is %s now" % (d["prs"], v.TALLY_HOLD_POINTS, v.TALLY_HOLD_DAYS, pct(d["rate"])))
    else:
        seen = ("the pass rate over the last %d pull requests judged in warn mode has moved from %s (when Dan was"
                " last asked, or when it was first measured) to %s" % (d["prs"], pct(d["last_rate"]), pct(d["rate"])))
    unseen = mc.unseen_said(d["unseen"])
    if d["kinds"].get(v.TALLY_UNSEEN):
        unseen = (" %s is a pull request merged with no merge check, %s: it counts as would have been refused"
                  " unless it could have merged as it was. It could not where it had no passing run and needed one,"
                  " had something no run settles (a file no area owns, a guide, a check only Dan can approve), or"
                  " could not be read.%s" % (v.TALLY_UNSEEN, mc.UNSEEN_HOW, unseen))
    if d["unseen"]["state"] == "uncounted":
        rec = ("Recommended: Keep warn, until those merges are counted: the count is tried again every %d minutes, and"
               " this is asked again once the rate that holds them moves." % (v.TALLY_UNSEEN_RETRY_S // 60))
    elif d["why"] == "held" or d["refused"] == 0:
        rec = "Recommended: Switch to block, since %d of the last %d would have passed." % (d["passed"], d["prs"])
    elif d["kinds"].get("egress-unmeasured"):
        rec = ("Recommended: Keep warn, since %d of them carried egress-unmeasured: the egress monitor could not"
               " see those runs (egress.why in each receipt says why), and block mode would refuse every merge like"
               " them until it can." % d["kinds"]["egress-unmeasured"])
    else:
        rec = "Recommended: Keep warn, since %d of the last %d would have been refused." % (d["refused"], d["prs"])
    parts.append("%s: %s. %d would have passed and %d would have been refused (by reason: %s).%s %s"
                 % (d["repo"], seen, d["passed"], d["refused"], kinds, unseen, rec))
print("The verification merge check asks about block mode. " + " ".join(parts) +
      " Ask Dan now with one AskUserQuestion picker per repository, before anything else, with the recommended option"
      " first and marked: \"Switch to block\" (merges in that repository are then refused until every area they"
      " touch has a passing verification run at the merge head; the switch is setting \"mode\" to \"block\" in"
      " .claude/verification/areas.json through a pull request in that repository) and \"Keep warn\" (asked again"
      " only when that pass rate moves %d points from where it is now, or holds at %d%% or more for %d days)."
      " Put the numbers above in the question. Make no change for Keep warn."
      % (v.TALLY_MOVE_POINTS, v.TALLY_HOLD_POINTS, v.TALLY_HOLD_DAYS))
' "$HOOK_DIR/../skills/verification-guides/scripts" 2>/dev/null)" || exit 0
[ -n "$reason" ] || exit 0

out="$(python3 -c 'import json, sys; print(json.dumps({"decision": "block", "reason": sys.argv[1]}))' "$reason" 2>/dev/null)" || exit 0
[ -n "$out" ] || exit 0
printf '%s\n' "$out"
python3 "$SCRIPTS/verification.py" tally due --mark >/dev/null 2>&1 || true
exit 0
