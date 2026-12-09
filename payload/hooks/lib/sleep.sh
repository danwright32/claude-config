# sleep.sh: the shell's reader of the machine wide sleep record (claude-config#840).
#
# Sourced, never run. Sleep mode keeps one record for the whole Mac, ~/.claude/state/sleep/current.json,
# written by the scope modes mod at /sleep. While it holds, the Mac is asleep: every session is kept
# quiet and only the sessions it names in `workers` work on. This answers the same question as the
# mod's readSleep (mods/scope-modes/hooks/sleep.ts), checked in the same order, and the two are held
# to one committed fixture set (mods/scope-modes/tests/sleep-fixtures.ts, test-sleep-state.sh, L26).
# It reads the file every time it is asked; nothing here caches whether the Mac is asleep (L175).
#
#   . "$HOME/.claude/hooks/lib/sleep.sh"
#   if sleep_active; then ...stay quiet...; fi
#   state="$(sleep_state)"        # asleep, awake-here, none, expired, other-boot or unreadable
#   why="$(sleep_why)"            # why it reads as unreadable; empty otherwise
#
# Only asleep is asleep. A record past its `until` (noon ET the day after the night) or written in
# another boot reads as awake, and so does one that cannot be read, since a mute that cannot say when
# it ends must never hold (L523): a page that should not have come beats a silence nobody can see.
#
# One session can leave the night (claude-config#4437): /wake-here, typed in it, leaves a mark for
# it beside the record, awake/<night>/<session>.json, and the night goes on for every other session.
# A hook that runs for one session names it first, and is then answered for that session:
#
#   if sleep_active --payload "$input"; then ...stay quiet...; fi    # the hook's own payload
#   if sleep_active --session "$session_id"; then ...; fi            # its session id, already read
#
# For the session that left, sleep_state says awake-here and sleep_active says no. Naming no session,
# or one that cannot be read from the payload, asks about the Mac, as before. The mark is named by
# the night, so it stops counting when the night ends. The mod's readingFor answers the same way,
# held to the same cases (AWAKE_FIXTURES).
#
# Arguments after that, each optional, for a caller that already has them and for the tests: the
# record's path, now in ms since the epoch, this boot's start in seconds and this boot's session (each `none` when
# it is not known; with neither known only the record's end decides). Every answer comes back on
# stdout, never through a variable, since a caller reads it in a subshell.
#
# A caller naming no path reads CLAUDE_SLEEP_RECORD when it is set, else the real record. The test
# runner sets it for every suite to a record that does not exist, so a suite driving a sleep aware
# hook is never silenced by the Mac really being asleep (2026-10-13). Nothing else sets it.
#
# Which boot a record belongs to is decided by its `bootSession` (kern.bootsessionuuid), which only a
# restart changes, whenever the record carries one and this boot's session could be read. Only
# otherwise by `bootTime`, and then within 300 seconds, never exactly: macOS derives kern.boottime
# from the wall clock minus uptime, so a clock correction moves it by seconds with no restart (2 s on
# 2026-10-08, which ended the night here while the mod still said asleep). A real restart moves it
# by the whole time the Mac had been up. The mod's readSleep keeps the same rule and the same
# tolerance (BOOT_TIME_TOLERANCE_S), held to the shared fixtures at both edges of it.

# This boot's start in seconds, from what `sysctl -n kern.boottime` prints ("{ sec = N, usec = M }
# ..."): the number after the first `sec =`, as the mod's bootOf reads it, never the microseconds
# after it. Nothing when the text names none. Held to the mod's cases in BOOT_FIXTURES (#838).
sleep_boot_of() {
  printf '%s\n' "${1:-}" | sed -n '1s/^[^0-9]*sec *= *\([0-9][0-9]*\).*/\1/p'
}

# This boot's session from what `sysctl -n kern.bootsessionuuid` prints: its first line when that is
# a UUID, in upper case, as the mod's bootSessionOf reads it. Nothing otherwise. Held to the mod's
# cases in SESSION_FIXTURES.
sleep_boot_session_of() {
  printf '%s\n' "${1:-}" | sed -n '1{s/^[[:space:]]*//;s/[[:space:]]*$//;/^[0-9A-Fa-f]\{8\}-[0-9A-Fa-f]\{4\}-[0-9A-Fa-f]\{4\}-[0-9A-Fa-f]\{4\}-[0-9A-Fa-f]\{12\}$/{y/abcdef/ABCDEF/;p;};}'
}

# The session a hook payload is from: its own top level session_id when that is text, read by jq as
# every hook reads its payload. Nothing otherwise, a payload jq cannot read and a Mac with no jq
# included, which leaves the caller with the Mac's own reading.
_sleep_session_of() {
  command -v jq >/dev/null 2>&1 || return 0
  printf '%s' "${1:-}" | jq -r '.session_id // empty | strings' 2>/dev/null
}

# The state on the first line and why on the second (empty but for unreadable).
_sleep_read() {
  local who="" payload="" named=""
  case "${1:-}" in
    --session) named=session; who="${2:-}"; shift; [ "$#" -gt 0 ] && shift ;;
    --payload) named=payload; payload="${2:-}"; shift; [ "$#" -gt 0 ] && shift ;;
  esac
  local file="${1:-${CLAUDE_SLEEP_RECORD:-$HOME/.claude/state/sleep/current.json}}" now="${2:-}" boot="${3:-}" session="${4:-}" out
  if [ ! -e "$file" ]; then
    printf 'none\n\n'
    return 0
  fi
  [ -n "$now" ] || now="$(date +%s)000"
  [ -n "$boot" ] || boot="$(sleep_boot_of "$(sysctl -n kern.boottime 2>/dev/null)")"
  [ -n "$session" ] || session="$(sleep_boot_session_of "$(sysctl -n kern.bootsessionuuid 2>/dev/null)")"
  [ "$session" = none ] && session=""
  if ! command -v python3 >/dev/null 2>&1; then
    printf 'unreadable\npython3 is not installed, so the sleep record cannot be read\n'
    return 0
  fi
  # Read only now that there is a record to judge, so a hook on a Mac that is awake pays nothing for it.
  [ "$named" = payload ] && who="$(_sleep_session_of "$payload")"
  out="$(python3 - "$file" "$now" "$boot" "$session" "$who" <<'PY' 2>&1
import json, math, os, re, sys
sys.stdout.reconfigure(errors="replace")

def num(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)

def say(state, why=""):
    print(state)
    print(why)
    sys.exit(0)

# How far this boot start may sit from the record one and still be the same boot, when no boot
# session decides (the mod: BOOT_TIME_TOLERANCE_S).
TOLERANCE_S = 300

path, now, boot, session, who = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]

# A name as it is spelled on disk, as the mod spells it (onDisk in sleep.ts).
def on_disk(s):
    return re.sub(r"[^A-Za-z0-9_.-]", "_", s)

try:
    with open(path, errors="replace") as fh:
        text = fh.read()
except Exception as e:
    say("unreadable", "the sleep record could not be read (%s)" % e)
try:
    r = json.loads(text)
except Exception:
    say("unreadable", "the sleep record is not JSON")
if not isinstance(r, dict):
    say("unreadable", "the sleep record is not a record")
if not num(r.get("v")) or r["v"] < 1:
    say("unreadable", "the sleep record has no version this reader knows")
if not num(r.get("until")):
    say("unreadable", "the sleep record names no end")
if not num(r.get("bootTime")):
    say("unreadable", "the sleep record names no boot")
if "bootSession" in r and not (isinstance(r["bootSession"], str) and r["bootSession"]):
    say("unreadable", "the sleep record names a boot session this reader cannot read")
# The session decides when both sides have one; else the start, within the tolerance. This boot
# unknown both ways (sysctl failed) only skips the boot check: the end of the record still bounds it.
# (No apostrophe in this program: macOS bash 3.2 reads quotes inside a heredoc in a command substitution.)
if "bootSession" in r and session:
    same = r["bootSession"].upper() == session.upper()
elif boot.isdigit():
    same = abs(r["bootTime"] - int(boot)) <= TOLERANCE_S
else:
    same = True
if not same:
    say("other-boot")
if now >= r["until"]:
    say("expired")
# One session out of the night (#4437): asked by a session whose mark for this night is beside the
# record, the answer is awake-here. A record naming no night can be left by nobody, and a mark that
# cannot be looked for leaves the session asleep, as the mod reads it (readingFor in sleep.ts).
night = r.get("generation")
if who and isinstance(night, str) and night:
    mark = os.path.join(os.path.dirname(path) or ".", "awake", on_disk(night), on_disk(who) + ".json")
    try:
        left = os.path.exists(mark)
    except Exception:
        left = False
    if left:
        say("awake-here")
say("asleep")
PY
)"
  case "${out%%$'\n'*}" in
    asleep|awake-here|expired|other-boot|unreadable)
      local why="${out#*$'\n'}"
      [ "$why" = "$out" ] && why=""
      printf '%s\n%s\n' "${out%%$'\n'*}" "$why" ;;
    *)
      local flat="${out//$'\n'/ }"
      printf 'unreadable\n%s\n' "the sleep record's reader failed: ${flat:0:200}" ;;
  esac
}

# asleep, none, expired, other-boot or unreadable; awake-here when a session was named and it has left the night.
sleep_state() {
  local r
  r="$(_sleep_read "$@")"
  printf '%s\n' "${r%%$'\n'*}"
}

# Why the record reads as it does, for the caller that reports it: empty unless unreadable.
sleep_why() {
  local r
  r="$(_sleep_read "$@")"
  [ "$r" = "${r#*$'\n'}" ] || printf '%s\n' "${r#*$'\n'}"
}

# Exit 0 only while the Mac is asleep and, when a session was named, that session has not left the night.
sleep_active() {
  [ "$(sleep_state "$@")" = asleep ]
}

# The one writer of the night's notes (claude-config#835), for every phase that has something for
# the morning report: a question, a finding, a proposed issue or lesson, done, parked or failed
# work, a heartbeat, a rate limit wait. Never write the notes file or the report yourself.
#
#   sleep_note '{"kind":"done","by":"<session id>","repo":"owner/name","issue":12,"pr":34,"text":"..."}'
#
# The argument is one JSON object with a `kind`; the kinds the report knows and the fields each
# reads are listed in lib/sleep-report.py. It is written only while the Mac is asleep (this file's
# own predicate, asked first), appended as one line to notes/<generation>.jsonl, and the night's
# reports under reports/<generation>/ are rendered again. Exit 0 once the note is written, even when the report could not be
# rendered after it (said on stderr: the note is the record, and the report is rendered again at
# wake); 1 when the note was refused or not written, with why on stderr. The record, now, this
# boot's start and its session may follow, as for sleep_state, for the tests. A done note naming an
# issue also ends, as done, the claim the writing session holds on it (sleep-queue.sh done-noted,
# #3330), and says so on stderr.
# The script beside this file when bash sourced it; under a shell with no BASH_SOURCE (zsh) this
# file cannot know where it is, so the installed copy is used, never one in the caller's folder.
# Found by parameter expansion, with only builtins after it (claude-config#1098): dirname is an
# external command, and under a PATH without it `cd ""` stayed in the CALLER's folder, so the
# report script there, or the installed one, ran in place of the copy beside this file.
_SLEEP_LIB_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ]; then
  case "${BASH_SOURCE[0]}" in
    */*) _SLEEP_LIB_DIR="${BASH_SOURCE[0]%/*}"; [ -n "$_SLEEP_LIB_DIR" ] || _SLEEP_LIB_DIR=/ ;;
    *) _SLEEP_LIB_DIR=. ;;
  esac
  _SLEEP_LIB_DIR="$(cd "$_SLEEP_LIB_DIR" 2>/dev/null && pwd)"
fi
sleep_note() {
  local line="${1:-}" file="${2:-${CLAUDE_SLEEP_RECORD:-$HOME/.claude/state/sleep/current.json}}" state script
  state="$(sleep_state "$file" "${3:-}" "${4:-}" "${5:-}")"
  if [ "$state" != asleep ]; then
    printf 'sleep_note: not written, since the Mac is not asleep (the sleep record reads as %s)\n' "$state" >&2
    return 1
  fi
  script="$HOME/.claude/hooks/lib/sleep-report.py"
  [ -n "$_SLEEP_LIB_DIR" ] && [ -f "$_SLEEP_LIB_DIR/sleep-report.py" ] && script="$_SLEEP_LIB_DIR/sleep-report.py"
  if [ ! -f "$script" ]; then
    printf 'sleep_note: not written, since sleep-report.py is neither beside sleep.sh (%s) nor installed (%s)\n' "${_SLEEP_LIB_DIR:-not known}" "$script" >&2
    return 1
  fi
  python3 "$script" note --record "$file" --line "$line" || return 1
  # A done note naming an issue also ends the writer's own claim on it (#3330), in this same step,
  # so the watchdog stops timing finished work. The queue's own done note follows an end it has
  # already written, so it is not looked at again. Never changes what this returns: the note is
  # written, and a claim left held is said on stderr with what to run.
  case "$line" in *done*) [ -n "${_SQ_NOTING:-}" ] || _sleep_note_ends_claim "$line" ;; esac
  return 0
}

_sleep_note_ends_claim() {
  local queue out rc
  queue="$HOME/.claude/hooks/lib/sleep-queue.sh"
  [ -n "$_SLEEP_LIB_DIR" ] && [ -f "$_SLEEP_LIB_DIR/sleep-queue.sh" ] && queue="$_SLEEP_LIB_DIR/sleep-queue.sh"
  if [ ! -f "$queue" ]; then
    printf 'sleep_note: noted, but any claim it names is still held, since sleep-queue.sh is not there (%s); end it with sleep-queue.sh release\n' "$queue" >&2
    return 0
  fi
  # The status is taken in a form `set -e` cannot act on. A caller that sourced this under set -e
  # would otherwise be ended by the ordinary "nothing to end" answer (exit 1) before the case ran.
  out="$(bash "$queue" done-noted "$1" 2>&1)" && rc=0 || rc=$?
  case "$rc" in
    0) printf 'sleep_note: noted, and the claim on #%s is ended as done\n' "$(printf '%s\n' "$out" | awk -F'\t' '$1 == "released" { print $2 }')" >&2 ;;
    1) ;; # nothing this session holds was named: nothing to end
    *) printf 'sleep_note: noted, but the claim it names could not be ended (%s); end it with sleep-queue.sh release\n' "${out:-sleep-queue.sh gave no reason}" >&2 ;;
  esac
  return 0
}
