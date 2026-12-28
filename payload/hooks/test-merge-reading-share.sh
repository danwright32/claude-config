#!/usr/bin/env bash
# Tests for the reading of a command's script files that the merge gates of one tool call share
# (claude-config#4337). Every merge gate reads the script files a Bash command runs
# (lib/merge-target.sh, mt__script_route), and each is a process of its own, so one command paid
# for the same reading once for each gate. The first gate to read now keeps its answer in a record
# (lib/merge-reading-share.py) and the gates beside it take that answer.
#
# Run: bash ~/.claude/hooks/test-merge-reading-share.sh
#
# First the reader, asked in a shell of its own for each question as a gate is a process of its
# own, with the walk of a script's commands (mt__script_walk) counted by a stand in: a second
# reading for the same tool call does not walk, and gives the answer the walk gave. Then what makes
# a gate read for itself: another tool call or none, a changed script, another folder, a changed
# reader, a record that is cut short, altered, another reading's or old, and a folder for the
# records that somebody else could write. Then a reading another gate is still making: waited for
# while that gate lives, known by its number and start together (#4506), read alone at once when it
# is gone, killed, or its number belongs to a later process, and read alone when the wait runs out. Then what a record's
# folder is left holding. Last every merge gate the hooks block registers, run as the hook it is,
# with the starts of the record keeper counted by a stand in python3: a gate that walked gives a
# record, and a gate that took one gives none.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/hang-wait.sh
. "$HOOK_DIR/lib/hang-wait.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-share.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
LIVE=""
trap '[ -z "$LIVE" ] || kill "$LIVE" 2>/dev/null; rm -rf "$WORK"' EXIT
export MT_SIGNIN_LEDGER_DIR="$WORK/ledger"
SHARE="$WORK/share"
export MT_READING_DIR="$SHARE"
# The reader takes a folder named in the environment only under the hooks' test runner.
export HOOK_TESTS_RUNNING=1

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

REPO="$WORK/repo"
OTHER="$WORK/other"
mkdir -p "$REPO/.git" "$OTHER/.git" "$WORK/bin" "$WORK/userhome"
merging() { printf '#!/usr/bin/env bash\necho building\ngh pr merge 7 --squash\n' > "$1"; chmod +x "$1"; }
# A script that merges nothing and still has commands worth a walk: one of them names a merge.
harmless() { printf '#!/usr/bin/env bash\necho building\ngh pr view 7 --json mergeable\n' > "$1"; chmod +x "$1"; }
merging "$REPO/ship.sh"; merging "$OTHER/ship.sh"
harmless "$REPO/plain.sh"

json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
payload() {  # $1 = command, $2 = folder, $3 = the tool call's id, or nothing for a payload that names none
  printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s%s}' "$(json "$1")" "$(json "$2")" \
    "${3:+,\"tool_use_id\":$(json "$3")}"
}

# One gate's question in a shell of its own. Prints the answer, the route and its sentence;
# $WORK/walks gains a line for each walk of a script's commands, $WORK/pauses one for each wait.
# $4, when given, is run after the library loads, to stand in for one of its parts.
asks() {  # $1 = command, $2 = folder, $3 = payload, or "-" to hand the reader none, $4 = a setup
  (
    # shellcheck source=lib/merge-target.sh
    . "$HOOK_DIR/lib/merge-target.sh" || { printf 'unloaded'; exit 0; }
    eval "$(declare -f mt__script_walk | sed '1s/.*/mt__script_walk_real ()/')"
    mt__script_walk() { echo walk >> "$WORK/walks"; mt__script_walk_real "$@"; }
    mt__share_pause() { echo pause >> "$WORK/pauses"; }
    # A gate is a process of its own, so its clock starts with it and not with this suite.
    SECONDS=0
    [ -z "${4:-}" ] || eval "$4"
    rc=0
    if [ "$3" = "-" ]; then mt_is_pr_merge "$1" "$2" || rc=$?
    else mt_is_pr_merge "$1" "$2" "$3" || rc=$?; fi
    printf '%s|%s|%s' "$rc" "$MT_ROUTE_KIND" "$MT_ROUTE_WHY"
  )
}
walks() { grep -c walk "$WORK/walks" 2>/dev/null || :; }
pauses() { grep -c pause "$WORK/pauses" 2>/dev/null || :; }
fresh() { rm -rf "$SHARE"; : > "$WORK/walks"; : > "$WORK/pauses"; }
records() { ls "$SHARE" 2>/dev/null | grep -E '^[0-9a-f]{64}$' || :; }
leftovers() { ls -A "$SHARE" 2>/dev/null | grep -Ev '^[0-9a-f]{64}$' || :; }
perms() { ls -ld "$1" | cut -c1-10; }

echo "merge-reading-share: the second reading for one tool call takes the first's answer (#4337)"

P1="$(payload 'bash ./ship.sh' "$REPO" toolu_one)"
fresh
first="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
if holds "$first" "0|script|" && holds "$first" "ship.sh"; then pass; else fail "control: a merging script was not read as a merge by the script route: $first"; fi
if [ "$(walks)" = 1 ]; then pass; else fail "control: the first reading walked the script's commands $(walks) times, not once, so the count below measures nothing"; fi
if [ "$(records | wc -l | tr -d ' ')" = 1 ]; then pass; else fail "the first reading left $(records | wc -l | tr -d ' ') records in $SHARE, not one: $(ls -A "$SHARE" 2>&1)"; fi
if [ "$(perms "$SHARE")" = "drwx------" ]; then pass; else fail "the folder of the records is $(perms "$SHARE"), not one only its owner can enter"; fi
name="$(records | head -1)"
if [ "$(perms "$SHARE/$name")" = "-rw-------" ]; then pass; else fail "the record is $(perms "$SHARE/$name"), not one only its owner can read or write"; fi
if [ -z "$(leftovers)" ]; then pass; else fail "the first reading left more than its record behind: $(leftovers)"; fi
second="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
if [ "$(walks)" = 1 ]; then pass; else fail "the second reading for the same tool call walked the script's commands again ($(walks) walks in all)"; fi
if [ "$second" = "$first" ]; then pass; else fail "the second reading answered [$second] where the first answered [$first]"; fi

# An answer of no merge is shared as a merge's is, and never outlives the script it was read from.
PP="$(payload 'bash ./plain.sh' "$REPO" toolu_plain)"
fresh
first="$(asks 'bash ./plain.sh' "$REPO" "$PP")"
if [ "$first" = "1||" ] && [ "$(walks)" = 1 ]; then pass; else fail "control: a script that merges nothing was not walked once and read as no merge: $first, $(walks) walks"; fi
second="$(asks 'bash ./plain.sh' "$REPO" "$PP")"
if [ "$second" = "1||" ] && [ "$(walks)" = 1 ]; then pass; else fail "the second reading of a script that merges nothing walked again or answered otherwise: $second, $(walks) walks"; fi
merging "$REPO/plain.sh"
third="$(asks 'bash ./plain.sh' "$REPO" "$PP")"
if holds "$third" "0|script|" && [ "$(walks)" = 2 ]; then pass; else fail "a script changed to merge, read for the tool call whose record says no merge, was not walked and refused: $third, $(walks) walks"; fi
harmless "$REPO/plain.sh"

echo "merge-reading-share: what makes a gate read for itself (#4337)"

# Each row: one reading leaves its record, then the reading in $1's shape is asked and must walk.
reads_alone() {  # $1 = what, then the arguments of the second asks
  local what="$1" got; shift
  got="$(asks "$@")"
  if [ "$(walks)" = 2 ]; then pass; else fail "$what: the reading did not walk the script's commands for itself ($(walks) walks in all)"; fi
  if holds "$got" "0|script|"; then pass; else fail "$what: a merging script was not read as a merge: $got"; fi
}
# The one record that reading leaves is $SHARE/$name from here on.
again() { fresh; asks 'bash ./ship.sh' "$REPO" "$P1" >/dev/null; name="$(records | head -1)"; }

again; reads_alone "another tool call" 'bash ./ship.sh' "$REPO" "$(payload 'bash ./ship.sh' "$REPO" toolu_two)"
again; reads_alone "a payload that names no tool call" 'bash ./ship.sh' "$REPO" "$(payload 'bash ./ship.sh' "$REPO")"
if [ "$(records | wc -l | tr -d ' ')" = 1 ]; then pass; else fail "a reading for no tool call left a record of its own: $(ls -A "$SHARE")"; fi
again; reads_alone "a caller that hands the reader no payload" 'bash ./ship.sh' "$REPO" -
again; reads_alone "a payload that is not JSON" 'bash ./ship.sh' "$REPO" 'toolu_one'
again; reads_alone "another command for the same script" './ship.sh' "$REPO" "$P1"
again; reads_alone "another folder holding the same script" 'bash ./ship.sh' "$OTHER" "$P1"
# The walk asks git in the folder the command runs in, whatever path names the script.
PF="$(payload "bash $REPO/ship.sh" "$REPO" toolu_full)"
fresh; asks "bash $REPO/ship.sh" "$REPO" "$PF" >/dev/null
reads_alone "the same script by its full path, run from another folder" "bash $REPO/ship.sh" "$OTHER" "$PF"
again
printf '# one more line\n' >> "$REPO/ship.sh"
reads_alone "a script changed in a line no walk reads" 'bash ./ship.sh' "$REPO" "$P1"
merging "$REPO/ship.sh"

# The record itself. Each damage is done to the one record a first reading left.
damaged() { reads_alone "$1" 'bash ./ship.sh' "$REPO" "$P1"; }  # $1 = what was done to the record
again
head -c 40 "$SHARE/$name" > "$WORK/cut.rec"; mv "$WORK/cut.rec" "$SHARE/$name"
damaged "a record cut short"
again
sed '$d' "$SHARE/$name" > "$WORK/cut.rec"; mv "$WORK/cut.rec" "$SHARE/$name"
damaged "a record with its last line missing"
again
: > "$SHARE/$name"
damaged "an empty record"
again
sed 's/ship/shop/' "$SHARE/$name" > "$WORK/cut.rec"; mv "$WORK/cut.rec" "$SHARE/$name"
damaged "a record with a byte changed"
again
printf 'more\n' >> "$SHARE/$name"
damaged "a record with more after its end"
again
rm -f "$SHARE/$name"; mkdir "$SHARE/$name"
damaged "a record that is a folder"
again
cp "$SHARE/$name" "$WORK/elsewhere.rec"; rm -f "$SHARE/$name"; ln -s "$WORK/elsewhere.rec" "$SHARE/$name"
damaged "a record that is a link to another file"
again
touch -t 202001010000 "$SHARE/$name"
damaged "a record older than the gates of one tool call run"
# A whole record of another reading under this reading's name: the no merge answer of the script
# that merges nothing, which is the answer that would let a merge through.
fresh
asks 'bash ./plain.sh' "$REPO" "$PP" >/dev/null
name="$(records | head -1)"
if [ "$(asks 'bash ./plain.sh' "$REPO" "$PP")" = "1||" ] && [ "$(walks)" = 1 ]; then pass; else fail "control: the record of the script that merges nothing was not taken as no merge"; fi
cp "$SHARE/$name" "$WORK/plain.rec"
again
cp "$WORK/plain.rec" "$SHARE/$name"
damaged "a record of another reading, whole, under this one's name"

echo "merge-reading-share: a record only a holder of the gates' key can make (#4337)"

# Writes a whole, well formed record that says no merge, the answer that would let a merge
# through. Only its last line tells it from a gate's.
forge() {  # $1 = the record to write, $2 = plain for a hash anybody can make, or key, $3 = the key's file
  python3 -I - "$1" "${1##*/}" "$2" "${3:-}" <<'PY'
import hashlib, hmac, sys
path, name, how, keyfile = sys.argv[1:5]
body = b"mt-script-reading 2 " + name.encode("ascii", "strict") + b"\n1 0\n\n"
if how == "plain":
    end = hashlib.sha256(body).hexdigest()
else:
    with open(keyfile, "rb") as f:
        end = hmac.new(f.read(), body, hashlib.sha256).hexdigest()
with open(path, "wb") as f:
    f.write(body + b"end " + end.encode("ascii", "strict") + b"\n")
PY
}
KEYFILE="$SHARE.key"
again
if [ "$(perms "$KEYFILE" 2>/dev/null)" = "-rw-------" ] && [ "$(wc -c < "$KEYFILE" 2>/dev/null | tr -d ' ')" = 32 ]; then pass
else fail "a reading that left a record left no key of 32 bytes beside the folder that only its owner can read: $(ls -l "$KEYFILE" 2>&1)"; fi
# The control: the same record made with the gates' own key is taken, so the rows below turn on
# the key alone.
forge "$SHARE/$name" key "$KEYFILE"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
if [ "$got" = "1||" ] && [ "$(walks)" = 1 ]; then pass; else fail "control: a record made with the gates' own key was not taken as a gate's: $got, $(walks) walks"; fi
again; forge "$SHARE/$name" plain
damaged "a record ending in a plain hash of itself, which needs no key"
head -c 32 /dev/urandom > "$WORK/other.key"
again; forge "$SHARE/$name" key "$WORK/other.key"
damaged "a record made with another key"
again; rm -f "$KEYFILE"
damaged "a record whose key is gone"
if [ "$(wc -c < "$KEYFILE" 2>/dev/null | tr -d ' ')" = 32 ]; then pass; else fail "a gate that read alone with no key there made none for the gates after it"; fi
# A key that is there and cannot be trusted is left as it was found, and nothing is shared.
shares_nothing() {  # $1 = what the key is
  damaged "$1"
  asks 'bash ./ship.sh' "$REPO" "$P1" >/dev/null
  if [ "$(walks)" = 3 ]; then pass; else fail "$1: a third reading for the same tool call did not walk for itself ($(walks) walks in all)"; fi
}
again; chmod 644 "$KEYFILE"
shares_nothing "a key others can read"
if [ "$(perms "$KEYFILE")" = "-rw-r--r--" ]; then pass; else fail "a key others can read was changed: $(perms "$KEYFILE")"; fi
rm -f "$KEYFILE"
again; mv "$KEYFILE" "$WORK/moved.key"; ln -s "$WORK/moved.key" "$KEYFILE"
shares_nothing "a key that is a link"
rm -f "$KEYFILE"
again; printf 'short' > "$KEYFILE"
shares_nothing "a key cut short"
rm -f "$KEYFILE"

echo "merge-reading-share: a folder somebody else could write is not used (#4337)"

unused() {  # $1 = what $SHARE has just been made as
  local a b
  : > "$WORK/walks"
  a="$(asks 'bash ./ship.sh' "$REPO" "$P1")"; b="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
  if [ "$(walks)" = 2 ]; then pass; else fail "$1: two readings walked $(walks) times, not once each, so a record was taken from it"; fi
  if holds "$a" "0|script|" && [ "$a" = "$b" ]; then pass; else fail "$1: a merging script was not read as a merge both times: [$a] [$b]"; fi
  if [ -z "$(ls -A "$SHARE/" 2>/dev/null)" ]; then pass; else fail "$1: a record was written into it: $(ls -A "$SHARE/")"; fi
  chmod 700 "$SHARE" 2>/dev/null; rm -rf "$SHARE" "$WORK/real-share"
}
rm -rf "$SHARE"; mkdir "$SHARE"; chmod 777 "$SHARE"
unused "a folder everybody can write"
mkdir "$SHARE"; chmod 770 "$SHARE"
unused "a folder its group can write"
mkdir "$SHARE"; chmod 755 "$SHARE"
unused "a folder others can read"
mkdir -m 700 "$WORK/real-share"; ln -s "$WORK/real-share" "$SHARE"
unused "a link to a folder"
fresh
: > "$SHARE"
a="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
if [ "$(walks)" = 1 ] && holds "$a" "0|script|" && [ ! -s "$SHARE" ]; then pass; else fail "a file where the folder of the records belongs: the script was not read alone as a merge: $a, $(walks) walks"; fi
rm -f "$SHARE"
# A folder not named from the root would be looked for in the folder the gate runs in, and no folder
# named at all is none: neither is used, and nothing is made.
fresh
a="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'MT_READING_DIR=rel-share; cd "$REPO"')"; b="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'MT_READING_DIR=rel-share; cd "$REPO"')"
if [ "$(walks)" = 2 ] && holds "$a" "0|script|" && [ "$a" = "$b" ] && [ ! -e "$REPO/rel-share" ]; then pass
else fail "a folder for the records not named from the root: two readings were not each made alone, with no folder made: [$a] [$b], $(walks) walks, $(ls -d "$REPO/rel-share" 2>&1)"; fi
: > "$WORK/walks"
a="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'unset MT_READING_DIR HOME')"; b="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'unset MT_READING_DIR HOME')"
if [ "$(walks)" = 2 ] && holds "$a" "0|script|" && [ "$a" = "$b" ]; then pass
else fail "no folder for the records named and no home folder: two readings were not each made alone: [$a] [$b], $(walks) walks"; fi
# Outside the hooks' test runner a folder named in the environment is not used: the records go
# under the home folder's own state, in a folder made for its owner alone.
fresh; rm -rf "$WORK/userhome/.claude"
a="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'unset HOOK_TESTS_RUNNING; HOME="$WORK/userhome"')"; b="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'unset HOOK_TESTS_RUNNING; HOME="$WORK/userhome"')"
if [ "$(walks)" = 1 ] && holds "$a" "0|script|" && [ "$a" = "$b" ]; then pass
else fail "outside the test runner two readings for one tool call did not share one walk under the home folder: [$a] [$b], $(walks) walks"; fi
if [ -z "$(ls -A "$SHARE" 2>/dev/null)" ]; then pass; else fail "outside the test runner the folder the environment names was used: $(ls -A "$SHARE")"; fi
if [ "$(ls "$WORK/userhome/.claude/state/merge-readings" 2>/dev/null | grep -Ec '^[0-9a-f]{64}$')" = 1 ] && [ "$(perms "$WORK/userhome/.claude/state/merge-readings")" = "drwx------" ]; then pass
else fail "outside the test runner the record is not alone in a folder of its owner's under the home folder's state: $(ls -la "$WORK/userhome/.claude/state/merge-readings" 2>&1)"; fi
if [ "$(perms "$WORK/userhome/.claude/state/merge-readings.key" 2>/dev/null)" = "-rw-------" ] && [ ! -e "$KEYFILE" ]; then pass
else fail "outside the test runner the gates' key is not beside the folder under the home folder's state, or one was made beside the folder the environment names: $(ls -la "$WORK/userhome/.claude/state" "$KEYFILE" 2>&1)"; fi
rm -rf "$WORK/userhome/.claude"

echo "merge-reading-share: a reading another gate is still making (#4337)"

# A process's start as a claim gives it: as ps prints it in the C locale and UTC, single spaced.
started() { local a b c d e; read -r a b c d e <<< "$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null)"; printf '%s %s %s %s %s' "$a" "$b" "$c" "$d" "$e"; }
# A process that has ended, for a claim to name. Nothing is printed between its start and its wait.
( : ) & DEAD="$!"
wait "$DEAD"
sleep 300 & LIVE="$!"
LIVE_AT="$(started "$LIVE")"
case "$LIVE_AT" in *[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\ [0-9]*) pass ;; *) fail "control: ps gave no start time for a process that is running: [$LIVE_AT]" ;; esac
# A claim the record keeper makes names this process and its start, so a waiting gate can tell it
# from a later process given the same number.
fresh
mkdir -m 700 "$SHARE"
said="$(printf '%s\0' "$P1" "" 'bash ./ship.sh' 'cut' | python3 -B "$HOOK_DIR/lib/merge-reading-share.py" take "$SHARE" "$HOOK_DIR/lib" "$$")"
claimed="$(cat "$SHARE/"*.claim 2>/dev/null)"
if [ "${said%% *}" = mine ] && [ "$claimed" = "$$ $(started "$$")" ]; then pass
else fail "a claim made for a running process does not hold its number and its start: said [$said], claim [$claimed], start [$(started "$$")]"; fi
# A process whose start cannot be read makes no claim, so no gate waits on a claim it cannot check.
fresh
mkdir -m 700 "$SHARE"
said="$(printf '%s\0' "$P1" "" 'bash ./ship.sh' 'cut' | python3 -B "$HOOK_DIR/lib/merge-reading-share.py" take "$SHARE" "$HOOK_DIR/lib" "$DEAD")"
if [ "${said%% *}" = held ] && [ "${said##* }" = 0 ] && [ -z "$(ls "$SHARE" | grep claim)" ]; then pass
else fail "a process that is gone was given a claim, or was told another holds one: said [$said], folder [$(ls -A "$SHARE")]"; fi
# A record made ahead, then taken away, stands for the one a gate still reading will write.
again
mv "$SHARE/$name" "$WORK/held.rec"
# The reader gone without a record: its claim names a process that is not there.
printf '%s %s' "$DEAD" "$LIVE_AT" > "$SHARE/$name.claim"
: > "$SHARE/$name.$DEAD.tmp"
: > "$WORK/walks"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
if [ "$(walks)" = 1 ] && [ "$(pauses)" = 0 ] && holds "$got" "0|script|"; then pass; else fail "a claim left by a reader that is gone: the script was not read alone at once: $got, $(walks) walks, $(pauses) waits"; fi
if [ -f "$SHARE/$name" ]; then pass; else fail "a gate that read alone past a dead reader's claim left no record for the gates after it"; fi
# The reader gone and its number taken by a process that started at another time: nobody is
# reading, so read alone at once. The starts are another day, LIVE's own with one character more,
# and none at all.
for other in "Thu Jan 1 00:00:00 2026" "${LIVE_AT}x" ""; do
  rm -f "$SHARE/$name"; printf '%s %s' "$LIVE" "$other" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
  got="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'MT__SHARE_WAIT_TENTHS=12')"
  if [ "$(walks)" = 1 ] && [ "$(pauses)" = 0 ] && holds "$got" "0|script|"; then pass
  else fail "a claim naming a running process with the start [$other], not its own [$LIVE_AT]: the script was not read alone at once: $got, $(walks) walks, $(pauses) waits"; fi
done
# The reader killed while it is waited for: the wait ends at the next look, not when it runs out.
# Started from a shell that ends at once, so the system reaps it when it is killed, as Claude Code
# reaps a gate.
( sleep 300 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$WORK/gone.pid" ) </dev/null >/dev/null 2>&1
GONE="$(cat "$WORK/gone.pid")"
GONE_AT="$(started "$GONE")"
rm -f "$SHARE/$name"; printf '%s %s' "$GONE" "$GONE_AT" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1" "MT__SHARE_WAIT_TENTHS=200; mt__share_pause() { echo pause >> \"\$WORK/pauses\"; [ \"\$(grep -c pause \"\$WORK/pauses\")\" -lt 2 ] || { kill $GONE; hang_wait '! kill -0 $GONE 2>/dev/null'; }; }")"
kill "$GONE" 2>/dev/null
if [ "$(walks)" = 1 ] && [ "$(pauses)" = 2 ] && holds "$got" "0|script|"; then pass
else fail "a reader killed while it was waited for: the script was not read alone at the next look: $got, $(walks) walks, $(pauses) waits"; fi
# The reader alive and never done: waited for as long as the wait runs, then read alone.
rm -f "$SHARE/$name"; printf '%s %s' "$LIVE" "$LIVE_AT" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'MT__SHARE_WAIT_TENTHS=12')"
if [ "$(walks)" = 1 ] && [ "$(pauses)" -ge 4 ] && [ "$(pauses)" -le 12 ] && holds "$got" "0|script|"; then pass
else fail "a reader that never finishes: the script was not read alone once the wait ran out: $got, $(walks) walks, $(pauses) waits"; fi
# A gate that has itself run as long as a gate may wait reads alone at once.
rm -f "$SHARE/$name"; printf '%s %s' "$LIVE" "$LIVE_AT" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'SECONDS=$MT__SHARE_WAIT_SECONDS')"
if [ "$(walks)" = 1 ] && [ "$(pauses)" = 0 ] && holds "$got" "0|script|"; then pass
else fail "a gate that had run as long as a gate may wait still waited on a live reader: $got, $(walks) walks, $(pauses) waits"; fi
# The reader alive, its record arriving on the third wait: taken, with no walk.
rm -f "$SHARE/$name"; printf '%s %s' "$LIVE" "$LIVE_AT" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'mt__share_pause() { echo pause >> "$WORK/pauses"; [ "$(grep -c pause "$WORK/pauses")" -lt 3 ] || cp "$WORK/held.rec" "$SHARE/$name"; }')"
if [ "$(walks)" = 0 ] && [ "$(pauses)" = 3 ] && holds "$got" "0|script|" && holds "$got" "ship.sh"; then pass
else fail "a reader whose record arrives while it is waited for: the record was not taken without a walk: $got, $(walks) walks, $(pauses) waits"; fi
# The reader alive, letting go of its claim on the second wait with no record left: read alone then,
# with the wait not run out.
rm -f "$SHARE/$name"; printf '%s %s' "$LIVE" "$LIVE_AT" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
got="$(asks 'bash ./ship.sh' "$REPO" "$P1" 'mt__share_pause() { echo pause >> "$WORK/pauses"; [ "$(grep -c pause "$WORK/pauses")" -lt 2 ] || rm -f "$SHARE/$name.claim"; }')"
if [ "$(walks)" = 1 ] && [ "$(pauses)" = 2 ] && holds "$got" "0|script|"; then pass
else fail "a reader that let go of its claim with no record: the script was not read alone as soon as it did: $got, $(walks) walks, $(pauses) waits"; fi
if [ -f "$SHARE/$name" ]; then pass; else fail "a gate that read alone after a claim was let go left no record for the gates after it"; fi
# A claim that names no process: read alone at once.
for claim in '' 'x' '0' '-1' '1 2'; do
  rm -f "$SHARE/$name"; printf '%s' "$claim" > "$SHARE/$name.claim"; : > "$WORK/walks"; : > "$WORK/pauses"
  got="$(asks 'bash ./ship.sh' "$REPO" "$P1")"
  if [ "$(walks)" = 1 ] && [ "$(pauses)" = 0 ] && holds "$got" "0|script|"; then pass; else fail "a claim holding [$claim]: the script was not read alone at once: $got, $(walks) walks, $(pauses) waits"; fi
done
kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null; LIVE=""

# Two readings at once, each a process of its own as two gates are: one walks, the other waits for
# its record and takes it, and the folder is left with the one record.
apart() {
  # exec: the shell asked is then the child of the reading's own shell, which is the one to name.
  MT__SHARE_PID="$(exec sh -c 'echo "$PPID"')"
  mt__share_pause() { echo pause >> "$WORK/pauses"; hang_wait '[ -f "$MT__SHARE_DIR/$key" ] || ! kill -0 "$pid" 2>/dev/null'; }
}
fresh
asks 'bash ./ship.sh' "$REPO" "$P1" apart > "$WORK/at-once.1" &
one="$!"
asks 'bash ./ship.sh' "$REPO" "$P1" apart > "$WORK/at-once.2" &
two="$!"
wait "$one" "$two"
if holds "$(cat "$WORK/at-once.1")" "0|script|" && [ "$(cat "$WORK/at-once.1")" = "$(cat "$WORK/at-once.2")" ]; then pass
else fail "two readings at once did not both answer as one does: [$(cat "$WORK/at-once.1")] [$(cat "$WORK/at-once.2")]"; fi
if [ "$(walks)" = 1 ]; then pass; else fail "two readings at once walked the script's commands $(walks) times, not once"; fi
if [ "$(records | wc -l | tr -d ' ')" = 1 ] && [ -z "$(leftovers)" ]; then pass
else fail "two readings at once left the folder holding other than one record: $(ls -A "$SHARE")"; fi

echo "merge-reading-share: what the folder of the records is left holding (#4337)"

again
old="$SHARE/$(printf 'a%.0s' 1 2 3 4 5 6 7 8)$(printf 'b%.0s' 1 2 3 4 5 6 7 8)$(printf 'c%.0s' 1 2 3 4 5 6 7 8)$(printf 'd%.0s' 1 2 3 4 5 6 7 8)$(printf 'e%.0s' 1 2 3 4 5 6 7 8)$(printf 'f%.0s' 1 2 3 4 5 6 7 8)$(printf '0%.0s' 1 2 3 4 5 6 7 8)$(printf '1%.0s' 1 2 3 4 5 6 7 8)"
printf 'old\n' > "$old"; printf '1\n' > "$old.claim"; printf 'old\n' > "$old.77.tmp"; printf 'kept\n' > "$SHARE/notes"
touch -t 202001010000 "$old" "$old.claim" "$old.77.tmp" "$SHARE/notes"
kept="$(records | grep -v "^${old##*/}\$" | head -1)"
asks 'bash ./ship.sh' "$REPO" "$(payload 'bash ./ship.sh' "$REPO" toolu_three)" >/dev/null
if [ ! -e "$old" ] && [ ! -e "$old.claim" ] && [ ! -e "$old.77.tmp" ]; then pass; else fail "a reading that left a record did not take away the old ones: $(ls -A "$SHARE")"; fi
if [ -f "$SHARE/$kept" ] && [ "$(records | wc -l | tr -d ' ')" = 2 ]; then pass; else fail "a reading that left a record took away one of this minute's: $(ls -A "$SHARE")"; fi
if [ -f "$SHARE/notes" ]; then pass; else fail "a reading that left a record took away a file that is no record of its own"; fi
# More records than are kept, all of this minute: the oldest go.
fresh
n=0
while [ "$n" -lt 12 ]; do
  asks 'bash ./ship.sh' "$REPO" "$(payload 'bash ./ship.sh' "$REPO" "toolu_many_$n")" 'export MT_READING_KEEP=5' >/dev/null
  n=$((n + 1))
done
if [ "$(records | wc -l | tr -d ' ')" -le 5 ] && [ "$(records | wc -l | tr -d ' ')" -ge 1 ]; then pass
else fail "twelve readings with five records kept left $(records | wc -l | tr -d ' ') records"; fi
# Outside the hooks' test runner the environment lowers no bound.
fresh; rm -rf "$WORK/userhome/.claude"
n=0
while [ "$n" -lt 3 ]; do
  asks 'bash ./ship.sh' "$REPO" "$(payload 'bash ./ship.sh' "$REPO" "toolu_bound_$n")" 'unset HOOK_TESTS_RUNNING; HOME="$WORK/userhome"; export MT_READING_KEEP=1' >/dev/null
  n=$((n + 1))
done
got="$(ls "$WORK/userhome/.claude/state/merge-readings" 2>/dev/null | grep -Ec '^[0-9a-f]{64}$')"
if [ "$got" = 3 ]; then pass; else fail "outside the test runner three readings with one record kept in the environment left $got records, not three"; fi
rm -rf "$WORK/userhome/.claude"

echo "merge-reading-share: every merge gate the hooks block registers (#4337)"

cat > "$WORK/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view"*) printf '%s\n' '{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}' ;;
esac
EOF
real_py="$(command -v python3)"
# shellcheck disable=SC2016 # the stand in's own words, expanded when it runs
printf '#!/bin/sh\ncase "${2:-}" in */merge-reading-share.py) echo "share ${3:-}" >> "%s" ;; esac\nexec "%s" "$@"\n' "$WORK/py-starts" "$real_py" > "$WORK/bin/python3"
chmod +x "$WORK/bin/gh" "$WORK/bin/python3"
export BRM_SLEEP=true BRM_READ_BUDGET_SECONDS=3600
gate() {  # $1 = the gate's file, $2 = command, $3 = the tool call's id ; prints its output, then its exit code
  local out rc
  out="$(payload "$2" "$REPO" "$3" | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || holds "$1" "exit=2"; }
starts() { grep -c "^share $1\$" "$WORK/py-starts" 2>/dev/null || :; }

# Listed from the hooks block, never by hand (L96): every hook on Bash that asks the reader, with
# the session's folder, whether the command merges. Those are the gates that read script files.
. "$HOOK_DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
merge_gates="$(jq -r '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | .command' "$SETTINGS_FILE" 2>/dev/null \
  | sed 's#.*/##' | sort -u | while IFS= read -r h; do
      [ -f "$HOOK_DIR/$h" ] && grep -Eq 'mt_(runs_merge|is_pr_merge) "\$command" "\$cwd"' "$HOOK_DIR/$h" && printf '%s\n' "$h"
    done)"
case "$merge_gates" in *block-red-merge.sh*) pass ;; *) fail "control: the hooks block lists no block-red-merge.sh as a merge gate that reads script files: [$merge_gates]" ;; esac
# A gate whose wait on a live reader runs out by its own clock has the time the library keeps for
# its own read left of the shortest time any of these gates is registered with, which is the time
# the library counts from.
sized="$( . "$HOOK_DIR/lib/merge-target.sh" && printf '%s %s %s' "$MT__SHARE_WAIT_SECONDS" "$MT__SHARE_OWN_READ_SECONDS" "$MT__SHARE_GATE_SECONDS" )"
read -r wait_s own_s gate_s <<< "$sized"
least="$(while IFS= read -r h; do
    [ -n "$h" ] || continue
    jq -r --arg h "/$h" '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | select((.command // "") | endswith($h)) | .timeout' "$SETTINGS_FILE" 2>/dev/null
  done <<< "$merge_gates" | sort -n | head -1)"
case "$wait_s" in ''|*[!0-9]*) wait_s="" ;; esac
case "$own_s" in ''|*[!0-9]*) own_s="" ;; esac
case "$gate_s" in ''|*[!0-9]*) gate_s="" ;; esac
case "$least" in ''|*[!0-9]*) least="" ;; esac
if [ -n "$gate_s" ] && [ "$gate_s" = "$least" ]; then pass
else fail "the library counts a gate's time from [$gate_s] seconds, not the shortest time a merge gate is registered with, [$least]"; fi
if [ -n "$wait_s" ] && [ -n "$own_s" ] && [ -n "$least" ] && [ "$own_s" -ge 1 ] && [ $((wait_s + own_s)) -le "$least" ]; then pass
else fail "a gate may wait until it has run [$wait_s] seconds, which does not leave the [$own_s] kept for its own read of the shortest time a merge gate is registered with, [$least]"; fi
gate_count=0
rm -rf "$SHARE"
while IFS= read -r h; do
  [ -n "$h" ] || continue
  gate_count=$((gate_count + 1))
  # Alone, for a tool call of its own: it walks, and gives a record.
  : > "$WORK/py-starts"
  alone="$(gate "$h" 'bash ./ship.sh' "toolu_alone_$gate_count")"
  if refused "$alone" && [ "$(starts take)" -ge 1 ] && [ "$(starts give)" = 1 ]; then pass
  else fail "$h, the first gate of a tool call, did not refuse a merging script and give its reading ($(starts take) takes, $(starts give) gives): $alone"; fi
  # After another gate of the same tool call: it takes that gate's record, and says what it says alone.
  gate block-red-merge.sh 'bash ./ship.sh' "toolu_after_$gate_count" >/dev/null
  : > "$WORK/py-starts"
  after="$(gate "$h" 'bash ./ship.sh' "toolu_after_$gate_count")"
  if [ "$(starts take)" -ge 1 ] && [ "$(starts give)" = 0 ]; then pass
  else fail "$h read a merging script for itself after another gate of the same tool call had ($(starts take) takes, $(starts give) gives)"; fi
  if [ "$after" = "$alone" ]; then pass; else fail "$h said one thing alone and another from the record: [$alone] [$after]"; fi
  alone="$(gate "$h" 'bash ./plain.sh' "toolu_plain_alone_$gate_count")"
  gate block-red-merge.sh 'bash ./plain.sh' "toolu_plain_after_$gate_count" >/dev/null
  : > "$WORK/py-starts"
  after="$(gate "$h" 'bash ./plain.sh' "toolu_plain_after_$gate_count")"
  if ! refused "$after" && [ "$(starts give)" = 0 ] && [ "$after" = "$alone" ]; then pass
  else fail "$h did not pass a script that merges nothing from another gate's record as it does alone ($(starts give) gives): [$alone] [$after]"; fi
  # No folder it may use: read alone, and refused all the same.
  rm -rf "$SHARE"; mkdir "$SHARE"; chmod 777 "$SHARE"
  : > "$WORK/py-starts"
  open="$(gate "$h" 'bash ./ship.sh' "toolu_open_$gate_count")"
  if refused "$open" && [ "$(starts give)" = 0 ] && [ -z "$(ls -A "$SHARE")" ]; then pass
  else fail "$h with a folder for the records that everybody can write did not refuse a merging script, leaving the folder empty: $open"; fi
  rm -rf "$SHARE"
done <<< "$merge_gates"
if [ "$gate_count" -ge 2 ]; then pass; else fail "control: fewer than two merge gates were found to ask, so the rows above are about one gate: [$merge_gates]"; fi

echo "merge-reading-share: a changed reader, and no record keeper (#4337)"

# A copy of the hooks, so one of its libraries can be changed: a gate of the copy takes the record
# a gate of the copy left, and reads for itself once a library differs by a line.
COPY="$WORK/hooks-copy"
mkdir -p "$COPY"
cp -RL "$HOOK_DIR/lib" "$COPY/lib"
cp "$HOOK_DIR/block-red-merge.sh" "$COPY/block-red-merge.sh"
copy_gate() {  # $1 = command, $2 = the tool call's id ; the copy's block-red-merge.sh, as gate prints
  local out rc
  out="$(payload "$1" "$REPO" "$2" | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$COPY/block-red-merge.sh" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
rm -rf "$SHARE"
copy_gate 'bash ./ship.sh' toolu_copy >/dev/null
: > "$WORK/py-starts"
out="$(copy_gate 'bash ./ship.sh' toolu_copy)"
if refused "$out" && [ "$(starts take)" -ge 1 ] && [ "$(starts give)" = 0 ]; then pass
else fail "control: a gate of the copied hooks did not take the record a gate of the copy left ($(starts take) takes, $(starts give) gives): $out"; fi
printf '\n# changed\n' >> "$COPY/lib/whole-number.sh"
: > "$WORK/py-starts"
out="$(copy_gate 'bash ./ship.sh' toolu_copy)"
if refused "$out" && [ "$(starts give)" = 1 ]; then pass
else fail "a gate whose reader has one library changed took the record of the reader before it ($(starts take) takes, $(starts give) gives): $out"; fi
# The code that reads and makes the gates' key gone: no record is kept or taken, so every reading
# is made alone.
rm -f "$COPY/lib/judgement-cache.py"
rm -rf "$SHARE"
copy_gate 'bash ./ship.sh' toolu_nokey >/dev/null
: > "$WORK/py-starts"
out="$(copy_gate 'bash ./ship.sh' toolu_nokey)"
if refused "$out" && [ "$(starts give)" = 1 ] && [ -z "$(records)" ]; then pass
else fail "with lib/judgement-cache.py missing a gate kept a record or took one ($(starts take) takes, $(starts give) gives, records [$(records)]): $out"; fi
out="$(copy_gate 'bash ./plain.sh' toolu_nokey_plain)"
if refused "$out"; then fail "control: with lib/judgement-cache.py missing a script that merges nothing was refused: $out"; else pass; fi
# The record keeper gone: every reading is made alone, and none passes for the want of it.
rm -f "$COPY/lib/merge-reading-share.py"
rm -rf "$SHARE"
out="$(copy_gate 'bash ./ship.sh' toolu_gone)"
if refused "$out" && holds "$out" "script file"; then pass; else fail "with lib/merge-reading-share.py missing a merging script was not refused: $out"; fi
out="$(copy_gate 'bash ./plain.sh' toolu_gone_plain)"
if refused "$out"; then fail "control: with lib/merge-reading-share.py missing a script that merges nothing was refused: $out"; else pass; fi
if [ -z "$(ls -A "$SHARE" 2>/dev/null)" ]; then pass; else fail "with lib/merge-reading-share.py missing something was still written to the folder of the records: $(ls -A "$SHARE")"; fi
if [ "$out" = "$(gate block-red-merge.sh 'bash ./plain.sh' toolu_whole_plain)" ]; then pass; else fail "with lib/merge-reading-share.py missing the gate said other than the gate with it does: $out"; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
