#!/usr/bin/env bash
#
# dated-corrections-notice.sh
# Claude Code SessionStart hook.
#
# Says, at most once a day on this Mac, that the re-test of the dated corrections in the global
# rules is due, and how to run it (claude-config#5334). A correction of a mistake one model made
# may be dead weight on the next, and nothing else looks again when the model changes.
#
# IT ONLY SAYS SO. It runs nothing and reads no session's content beyond which model answered: the
# re-test is dated-corrections-retest.py, which takes minutes and is run when Dan asks.
#
# WHEN IT IS DUE. Each session start notes the model the session runs on, the first time it is
# seen. A model first seen two weeks ago or more (RETEST_AFTER_SECONDS), with no re-test finished
# since those two weeks were up, makes the re-test due: before that the model has too few sessions
# for a count over them to mean anything. It is said once a day (OFFER_EVERY_SECONDS) until a run
# finishes, which the re-test records for every model it saw.
#
# WHICH MODEL. The payload's own model, a name or an object with an id, where it carries one.
# Otherwise the model of the last turn in the newest transcript in this session's folder, read from
# the transcript's records and never from text inside them. A session that offers neither notes
# nothing, and after a week in which no session's model could be told (UNLEARNED_AFTER_SECONDS) it
# says so at every start, since by then a new model would arrive unseen.
#
# WHERE ITS STATE IS: ~/.claude/state/dated-corrections/, which a restart does not empty and the
# config sync does not carry, so each Mac re-tests against its own sessions. Each file holds one
# whole number of seconds since 1970:
#   seen/<model>   the first time a session on that model started here      (written here, once)
#   runs/<model>   the last time a re-test that saw that model finished     (written by the re-test)
#   last-learned   the last time a session's model could be told            (written here)
#   installed      the first time this ran here                             (written here, once)
#   last-offered   the last time this said the re-test was due              (written here)
#
# WHAT IT SAYS WHEN IT CANNOT TELL. One line naming the file or folder, and the re-test is NOT
# offered: an offer made whenever the state cannot be read is an offer at every session start.
#
# Two sessions starting in the same second can both say it; the cost is one line said twice. The
# first second a model was seen is written only where no file is there, so neither moves it.
#
# DATED_CORRECTIONS_NOW (the clock) and DATED_CORRECTIONS_STATE_DIR are read only under
# HOOK_TESTS_RUNNING=1, so nothing in a real session's environment moves the day or the folder.
#
# stdout on exit 0 is added to the session's context. It never blocks: every path exits 0.

RETEST_AFTER_SECONDS=1209600
OFFER_EVERY_SECONDS=86400
UNLEARNED_AFTER_SECONDS=604800
NAME="Dated corrections"

input="$(cat 2>/dev/null || true)"
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
# A lone surrogate escape cleaned, where the library is, as every hook takes its payload
# (claude-config#1944); without the library the payload is read as it came.
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

read_out="$(printf '%s' "$input" | python3 -c '
import glob, json, os, re, sys
sys.stdout.reconfigure(errors="replace")
PLAIN = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,80}\Z")

def last_model(path):
    """The model of the last turn in a transcript, from the records at its end."""
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - 262144))
            lines = f.read().decode("utf-8", "replace").split("\n")
    except OSError:
        return ""
    # The first line of a tail starts mid record unless the whole file was read.
    for line in reversed(lines[1:] if size > 262144 else lines):
        try:
            record = json.loads(line)
        except ValueError:
            continue
        if isinstance(record, dict) and record.get("type") == "assistant":
            message = record.get("message")
            model = message.get("model") if isinstance(message, dict) else None
            if isinstance(model, str) and PLAIN.match(model):
                return model
    return ""

try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    d = d if isinstance(d, dict) else {}
    event = str(d.get("hook_event_name") or "")
    model = d.get("model")
    if isinstance(model, dict):
        model = model.get("id")
    model = model if isinstance(model, str) and PLAIN.match(model) else ""
    path = d.get("transcript_path")
    if event == "SessionStart" and not model and isinstance(path, str) and path:
        others = glob.glob(os.path.join(os.path.dirname(path), "*.jsonl"))
        others.sort(key=lambda p: os.path.getmtime(p) if os.path.exists(p) else 0, reverse=True)
        for other in others[:3]:
            model = last_model(other)
            if model:
                break
    print(event)
    print(model)
except Exception:
    print("")
    print("")
' 2>/dev/null)"
{ IFS= read -r event; IFS= read -r model; } <<EOF
$read_out
EOF

[ "$event" = "SessionStart" ] || exit 0
# A detached run has nobody to tell, and its model is whatever the job was given.
[ -n "${CLAUDE_DETACHED_RUN:-}" ] && exit 0

STATE="${CLAUDE_HOME:-$HOME/.claude}/state/dated-corrections"
if [ "${HOOK_TESTS_RUNNING:-}" = "1" ]; then
  STATE="${DATED_CORRECTIONS_STATE_DIR:-$STATE}"
fi
clock() {
  if [ "${HOOK_TESTS_RUNNING:-}" = "1" ] && [ -n "${DATED_CORRECTIONS_NOW:-}" ]; then
    printf '%s' "$DATED_CORRECTIONS_NOW"
  else
    date +%s
  fi
}

# put <file> <seconds>: the whole file replaced in one move, so a reader never finds half a number.
put() {
  local tmp="$1.tmp.$$"
  { printf '%s\n' "$2" > "$tmp"; } 2>/dev/null && mv -f "$tmp" "$1" 2>/dev/null && return 0
  rm -f "$tmp" 2>/dev/null
  return 1
}
# put_once <file> <seconds>: written only where no file is there, so the first writer's second stays.
put_once() {
  [ -e "$1" ] && return 0
  ( set -o noclobber; printf '%s\n' "$2" > "$1" ) 2>/dev/null
  [ -e "$1" ]
}

cannot_tell() {   # $1 = why
  printf '[%s] could not tell whether the re-test of the dated corrections in the global rules is due on this Mac: %s. It was not offered, and it will not be until that is put right. Tell Dan.\n' "$NAME" "$1"
  exit 0
}

if ! mkdir -p "$STATE/seen" 2>/dev/null; then
  printf '[%s] could not make %s, where this Mac keeps when each model was first seen. Until it can, a new model arrives unnoticed and the re-test of the dated corrections in the global rules never comes due. Tell Dan.\n' "$NAME" "$STATE"
  exit 0
fi
if ! [ -w "$STATE" ] || ! [ -x "$STATE" ] || ! [ -w "$STATE/seen" ]; then
  printf '[%s] could not record anything in %s, which cannot be written: no model is noted there and no offer of the re-test of the dated corrections can be recorded, so that re-test is not being offered. Tell Dan.\n' "$NAME" "$STATE"
  exit 0
fi

# seconds_in <file>: sets VALUE to the number in it, or to nothing when the file is not there.
seconds_in() {
  VALUE=""
  [ -e "$1" ] || return 0
  [ -r "$1" ] || cannot_tell "$1 is there and could not be opened"
  VALUE="$(tr -d '[:space:]' < "$1" 2>/dev/null)"
  case "$VALUE" in
    ''|*[!0-9]*) cannot_tell "$1 does not hold a time this can read" ;;
  esac
  [ "${#VALUE}" -le 12 ] || cannot_tell "$1 does not hold a time this can read"
  # Read as base ten whatever zeros lead it: bash reads 0900 in arithmetic as octal and stops on the 9.
  VALUE=$((10#$VALUE))
}

NOW="$(clock)"
if [ -n "$model" ]; then
  put_once "$STATE/seen/$model" "$NOW" || cannot_tell "$STATE/seen/$model could not be written"
  put "$STATE/last-learned" "$NOW" || cannot_tell "$STATE/last-learned could not be written"
else
  put_once "$STATE/installed" "$NOW" || cannot_tell "$STATE/installed could not be written"
  seconds_in "$STATE/last-learned"; learned="$VALUE"
  seconds_in "$STATE/installed"
  since="${learned:-$VALUE}"
  if [ $((NOW - since)) -gt "$UNLEARNED_AFTER_SECONDS" ]; then
    printf '[%s] could not tell which model any session on this Mac has run on for a week: the session start payload names none, and no earlier transcript beside the session gave one. A new model would arrive unnoticed, so the re-test of the dated corrections would never come due for it. Tell Dan.\n' "$NAME"
  fi
fi

due=""
for seen_file in "$STATE"/seen/*; do
  [ -e "$seen_file" ] || continue
  name="${seen_file##*/}"
  seconds_in "$seen_file"; seen="$VALUE"
  [ -n "$seen" ] || continue
  ripe=$((seen + RETEST_AFTER_SECONDS))
  [ "$ripe" -le "$NOW" ] || continue
  seconds_in "$STATE/runs/$name"
  if [ -z "$VALUE" ] || [ "$VALUE" -lt "$ripe" ]; then
    due="${due:+$due, }$name"
  fi
done
[ -n "$due" ] || exit 0

seconds_in "$STATE/last-offered"; offered="$VALUE"
if [ -n "$offered" ] && [ "$offered" -le "$NOW" ] && [ $((NOW - offered)) -lt "$OFFER_EVERY_SECONDS" ]; then
  exit 0
fi

# Recorded BEFORE it is said, so an offer that cannot be recorded is never made at every start.
if ! put "$STATE/last-offered" "$NOW"; then
  printf '[%s] could not record, in %s, that the re-test of the dated corrections was offered, so it is not being offered: it would be offered again at every session start. Tell Dan the folder cannot be written.\n' "$NAME" "$STATE"
  exit 0
fi
printf '[%s] The re-test of the dated corrections in the global rules is due on this Mac, for %s: in use here for two weeks or more, with no re-test finished since. A newer model may no longer make the mistakes some of those lines correct. Tell Dan in one line, and run it only when he asks: python3 ~/.claude/hooks/dated-corrections-retest.py (a few minutes; it reads this Mac'"'"'s session transcripts, changes no rule, and lists the corrections that no longer show up). This will not say so again for a day.\n' "$NAME" "$due"
exit 0
