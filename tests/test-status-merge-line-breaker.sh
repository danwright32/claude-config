#!/usr/bin/env bash
# `claude-sync status` says which repositories the merge line is off for on this Mac by its breaker,
# and until when (claude-config#4839).
#
# The merge helper keeps a breaker file in a repository's folder under the line's folder
# (payload/hooks/lib/merge-ahead-call.sh) and says so only to whoever runs a merge there. Status
# reads the same files by the same rule the helper reads them by and changes none of them: a
# repository with no breaker file is not mentioned, a breaker past its end is not open, a breaker
# file that cannot be read is said as that, with no end made up for it, and of why a breaker stands
# only the reason its file records is said. Every case is a
# scratch home and a clock the suite sets; nothing is read from this Mac's own state.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
WORK="$(mktemp -d "${TMPDIR:-/tmp}/status-merge-line.XXXXXX")"
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude"
export SYNC_GH="$WORK/no-such-gh"
export SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
unset MWR_LINE_DIR
REPO="$WORK/repo"; mkdir -p "$REPO"

NOW=1000000
DAY=86400
# The end the standing cases use, an hour on, as the helper and status both say it.
END=$(( NOW + 3600 ))
END_SAID="1970-01-12 9:46 AM ET"

home(){ mkdir -p "$1"; printf '{"hooks": {}}\n' > "$1/settings.json"; }
# breaker <home> <owner/repo> <the file's text>
breaker(){ mkdir -p "$1/state/merge-line/$2"; printf '%s' "$3" > "$1/state/merge-line/$2/breaker"; }
status(){ CLAUDE_HOME="$1" SYNC_CLAUDE_JSON="$1/claude.json" SYNC_REPO="$REPO" SYNC_MERGE_LINE_NOW="$NOW" bash "$SCRIPT" status 2>&1 || true; }
# The section's own lines: the indented lines under its heading, up to the first that is not.
section(){ printf '%s\n' "$1" | awk '/^--- the merge line is off by its breaker/ { on = 1; next } on && /^  / { print; next } { on = 0 }'; }
said(){   # $1 = name  $2 = text  $3 = phrase it must hold
  case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "${2:-<nothing>}" ;; esac
}
unsaid(){ case "$2" in *"$3"*) check "$1" "$2" ;; *) check "$1" ok ;; esac; }
silent(){ [ -z "$2" ] && check "$1" ok || check "$1" "$2"; }
lines(){ printf '%s\n' "$1" | grep -c . || true; }
# Every file and folder under the line's folder, with each file's sum, so a write of any kind shows.
snapshot(){ (cd "$1/state/merge-line" 2>/dev/null && find . -print | sort && find . -type f -exec cksum {} + 2>/dev/null | sort) ; }

# ---- 1. no breaker: nothing is said ----
H="$WORK/h1"; home "$H"
out="$(status "$H")"
silent "a Mac with no merge line folder says nothing of a breaker" "$(section "$out")"
unsaid "and prints no heading for one" "$out" "breaker"
said "control: status ran to its end in this home" "$out" "local config vs repo payload"
mkdir -p "$H/state/merge-line/acme/widget"
printf 'last-clean on\nfailed 0\nlast-read clean 999000\n' > "$H/state/merge-line/acme/widget/switch"
printf '{"v":1,"repo":"acme/widget","pr":7}\n' > "$H/state/merge-line/acme/widget/merged.jsonl"
: > "$H/state/merge-line/OFF"
out="$(status "$H")"
silent "a repository with a switch record and a ledger and no breaker file says nothing" "$(section "$out")"
unsaid "and no breaker is made up for it" "$out" "breaker"

# ---- 2. a standing breaker: the repository, until when in Eastern time, why, and how to end it ----
H="$WORK/h2"; home "$H"
breaker "$H" acme/widget "$(printf 'until %s\nsince %s\nwhy enabled exited 7: boom\n' "$END" "$NOW")"
before="$(snapshot "$H")"
sec="$(section "$(status "$H")")"
said "a standing breaker names its repository" "$sec" "  acme/widget: "
said "and says until when, in Eastern time" "$sec" "until $END_SAID"
said "and the reason the file records, as the file's and nothing more" "$sec" "Its breaker file records this reason: enabled exited 7: boom."
unsaid "and no count of faults, which the file does not record" "$sec" "times"
unsaid "nor that anything faulted, which the file does not say either" "$sec" "faulted"
said "and the file whose removal ends it sooner" "$sec" "$H/state/merge-line/acme/widget/breaker"
[ "$(lines "$sec")" = 1 ] && check "one repository is one line" ok || check "one repository is one line" "$sec"
[ "$(snapshot "$H")" = "$before" ] && check "status changes nothing under the line's folder" ok || check "status changes nothing under the line's folder" "$(snapshot "$H")"
# A breaker with no reason recorded still says until when.
breaker "$H" acme/widget "$(printf 'until %s\n' "$END")"
sec="$(section "$(status "$H")")"
said "a breaker with no reason in it still says until when" "$sec" "acme/widget: the merge line is off there until $END_SAID"
said "and says the file records no reason, never one made up" "$sec" "Its breaker file records no reason."
# A breaker the helper wrote again from one it could not read was written by no fault of the script.
breaker "$H" acme/widget "$(printf 'until %s\nsince %s\nwhy the breaker found there could not be read\n' "$END" "$NOW")"
sec="$(section "$(status "$H")")"
said "a breaker written again from one that could not be read says that reason" "$sec" "Its breaker file records this reason: the breaker found there could not be read."
unsaid "and is not said as the script having faulted" "$sec" "faulted"

# ---- 2b. a repository whose name starts with a dot ----
H="$WORK/h2b"; home "$H"
breaker "$H" acme/.github "$(printf 'until %s\nsince %s\nwhy sweep exited 3\n' "$END" "$NOW")"
sec="$(section "$(status "$H")")"
said "a standing breaker of a repository named with a leading dot is said, alone on the Mac" "$sec" "  acme/.github: the merge line is off there until $END_SAID"
breaker "$H" acme/widget "$(printf 'until %s\nsince %s\nwhy sweep exited 3\n' "$END" "$NOW")"
breaker "$H" .dots/..more "$(printf 'until %s\nsince %s\nwhy sweep exited 3\n' "$END" "$NOW")"
sec="$(section "$(status "$H")")"
said "and beside another repository's" "$sec" "  acme/.github: the merge line is off there until $END_SAID"
said "as is one whose owner and name both start with dots" "$sec" "  .dots/..more: the merge line is off there until $END_SAID"
[ "$(lines "$sec")" = 3 ] && check "three open breakers are three lines" ok || check "three open breakers are three lines" "$sec"

# ---- 3. two repositories: a line each, and only for the ones whose breaker stands ----
H="$WORK/h3"; home "$H"
breaker "$H" acme/widget "$(printf 'until %s\nsince %s\nwhy sweep exited 3\n' "$END" "$NOW")"
breaker "$H" other-org/gadget.js "$(printf 'until %s\nsince %s\nwhy record-merge exited 3\n' "$(( NOW + DAY ))" "$NOW")"
breaker "$H" acme/ended "$(printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$NOW" "$(( NOW - DAY ))")"
before="$(snapshot "$H")"
sec="$(section "$(status "$H")")"
said "the first repository's breaker is said" "$sec" "  acme/widget: the merge line is off there until $END_SAID"
said "and the second's, ending a day on" "$sec" "  other-org/gadget.js: the merge line is off there until 1970-01-13 8:46 AM ET"
unsaid "a breaker at its end is not an open one, so it is not said" "$sec" "acme/ended"
[ "$(lines "$sec")" = 2 ] && check "two open breakers are two lines" ok || check "two open breakers are two lines" "$sec"
[ "$(snapshot "$H")" = "$before" ] && check "the ended breaker is left for the helper to remove: status removes nothing" ok || check "the ended breaker is left for the helper to remove: status removes nothing" "$(snapshot "$H")"
# Only ended ones: nothing at all.
H="$WORK/h3b"; home "$H"
breaker "$H" acme/ended "$(printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$(( NOW - 1 ))" "$(( NOW - DAY ))")"
out="$(status "$H")"
silent "with only a breaker past its end nothing is said" "$(section "$out")"
unsaid "and no heading is printed" "$out" "the merge line is off by its breaker"

# ---- 4. a breaker file that cannot be read: said as that, with no end made up ----
n=0
for broken in 'garbage' 'until soon' "until $(( NOW + DAY + 1 ))" ''; do
  n=$(( n + 1 ))
  H="$WORK/h4-$n"; home "$H"
  breaker "$H" acme/widget "$(printf '%s\n' "$broken")"
  before="$(snapshot "$H")"
  sec="$(section "$(status "$H")")"
  said "a breaker file that cannot be believed ($broken) is said as one that could not be read" "$sec" "  acme/widget: a breaker file is there and could not be read"
  said "naming the file ($broken)" "$sec" "$H/state/merge-line/acme/widget/breaker"
  unsaid "with no end made up for it ($broken)" "$sec" " ET"
  unsaid "and never said as the line being off until a time ($broken)" "$sec" "is off there until"
  [ "$(snapshot "$H")" = "$before" ] && check "and it is not written again by status ($broken)" ok || check "and it is not written again by status ($broken)" "$(snapshot "$H")"
done
# A breaker that is no file at all.
H="$WORK/h4-folder"; home "$H"; mkdir -p "$H/state/merge-line/acme/widget/breaker"
sec="$(section "$(status "$H")")"
said "a breaker that is a folder is said as one that could not be read" "$sec" "  acme/widget: a breaker file is there and could not be read"
# A breaker file this account may not open. Whether the mode stops the read is asked first, since an
# account that reads past it (root) would measure nothing here.
H="$WORK/h4-closed"; home "$H"
breaker "$H" acme/widget "$(printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$END" "$NOW")"
chmod 000 "$H/state/merge-line/acme/widget/breaker"
if cat "$H/state/merge-line/acme/widget/breaker" >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED this account reads a file of mode 000, so the case of a breaker file that may not be opened was not run."
else
  sec="$(section "$(status "$H")")"
  said "a breaker file that may not be opened is said as one that could not be read" "$sec" "  acme/widget: a breaker file is there and could not be read"
  unsaid "and the end it holds, which nothing read, is not said" "$sec" "$END_SAID"
fi
# A standing breaker beside one that cannot be read: each said as what it is.
H="$WORK/h4-both"; home "$H"
breaker "$H" acme/widget "$(printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$END" "$NOW")"
breaker "$H" acme/gadget "$(printf 'garbage\n')"
sec="$(section "$(status "$H")")"
said "beside one that cannot be read, a standing breaker is still said" "$sec" "  acme/widget: the merge line is off there until $END_SAID"
said "and the other is said as unread" "$sec" "  acme/gadget: a breaker file is there and could not be read"
# How long a breaker may stand is said in the words status says every length of time in.
said "the unread line says the longest a breaker may stand, in words" "$sec" "it holds no end that is a whole number of seconds at most 24 hours from now"
said "and how long the file written again would stand" "$sec" "tries to write the file again to end 24 hours later"

# ---- 5. the line's folder moved: read where MWR_LINE_DIR says, as the helper does ----
H="$WORK/h5"; home "$H"
mkdir -p "$WORK/moved/acme/widget"
printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$END" "$NOW" > "$WORK/moved/acme/widget/breaker"
sec="$(section "$(MWR_LINE_DIR="$WORK/moved" status "$H")")"
said "with MWR_LINE_DIR set the breaker is read from that folder" "$sec" "$WORK/moved/acme/widget/breaker"

# ---- 6. a folder that is no repository's is not read as one ----
H="$WORK/h6"; home "$H"
breaker "$H" "acme/wid get" "$(printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$END" "$NOW")"
silent "a breaker under a folder the helper would never keep state in is not said" "$(section "$(status "$H")")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
