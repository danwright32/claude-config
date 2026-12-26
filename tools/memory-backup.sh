#!/usr/bin/env bash
# The backup of this Mac's Claude memory notes (~/.claude/projects/*/memory) to a private
# repository of its own. claude-sync runs it: `memory-backup` every 5 minutes from a launch agent,
# `drill-if-due` daily from another, which drills once 6 days have passed since a drill passed, and
# `stuck` reads its records. Every time written here is a setting,
# in claude-sync's launch agents or the constants below, not measured.
#
#   memory-backup.sh setup <repository url>    start backing up to that repository, then back up
#   memory-backup.sh backup                    one pass: stage what changed, scan it, commit, push
#   memory-backup.sh restore <repository url>  bring the notes back on a new Mac, then set it up
#   memory-backup.sh drill                     back up, clone the repository fresh, compare
#   memory-backup.sh drill-if-due              the drill, when none has passed in 6 days
#   memory-backup.sh stuck-records             the records `claude-sync stuck` prints
#   memory-backup.sh status                    one line for `claude-sync status`
#   memory-backup.sh sweep [--strip]           list the keys in the notes on disk; --strip removes them
#   memory-backup.sh rebuild                   restart the repository's history from the notes on disk
#
# What callers can rely on:
# - Only files under projects/<key>/memory/ are ever staged. The session transcripts beside them
#   hold customer data and are outside every pathspec this script uses.
# - Nothing is committed that the secrets scanner and the key check in memory_secrets.py beside
#   this file have not both passed. A note either flags is held back and named in a record; the
#   other notes still go. With no scanner, nothing is committed.
# - No mode prints a key's value: the sweep, the records and every message name a note, a line and
#   the label beside the key.
# - rebuild pushes only over the commit this Mac last pushed, and only once no note on disk holds a
#   key.
# - No pass commits a tree with every note gone while the repository holds some.
# - setup and restore never overwrite a note already on disk, and both bring back every note the
#   repository holds that this Mac lacks. Both refuse a folder at the checkout path that is not a
#   repository, rather than clone into it.
# - setup, restore and a pass hold one lock, so none of them sees another half done.
# - The repository's git folder is $MEMORY_BACKUP_CHECKOUT and its work tree is the projects folder
#   itself, so no note is copied anywhere on this Mac.
#
# Records under $MEMORY_BACKUP_STATE, each one line:
#   last-run   <when> TAB <passed|held|failed> TAB <reason or -> TAB <failed in a row> TAB <first of them or ->
#   last-ok    <when the repository was last confirmed to hold every staged note>
#   held       the notes held back for a key, one path per line (absent when none)
#   rotate     keys a strip removed, as note:line: label, one per line (deleted once rotated)
#   removed    a salted SHA-256 digest of each value a strip removed, one per line, never a value;
#              a pass holds back a note holding one again (deleted, with its salt, to forget them)
#   removed.salt  the 16 random bytes those digests are salted with
#   set-up     <when this Mac was set up>
#   drill      <when> TAB <passed|failed|unreachable> TAB <reason or ->
#   drill-ok   <when a drill last passed>
set -uo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
PROJECTS="$CLAUDE_HOME/projects"
CHECKOUT="${MEMORY_BACKUP_CHECKOUT:-$HOME/.claude-memory-backup}"
STATE="${MEMORY_BACKUP_STATE:-$CLAUDE_HOME/state/memory-backup}"
SCANNER="${MEMORY_BACKUP_SCANNER:-gitleaks}"
SECRETS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/memory_secrets.py"
PATHSPEC=':(glob)*/memory/**'
NOT_DSSTORE=':(exclude,glob)**/.DS_Store'
PUSHED_REF="refs/memory-backup/pushed"
OVERDUE=7200          # no confirmed backup in 2 hours while awake
WAKE_GRACE=900        # a Mac that woke less than 15 minutes ago gets time to run first
DRILL_OVERDUE=691200  # 8 days with no drill passing is said
DRILL_EVERY=518400    # drill-if-due runs the drill once 6 days have passed since the last pass
RECENT=900            # the drill ignores notes changed in the last 15 minutes
FAIL_AFTER=3          # failed passes in a row before one is said: 15 minutes of failing
FAIL_GAP=1800         # a failure more than 30 minutes after the last one starts a new count
PUSH_LIMIT=120
LOCK_BIRTH=60         # a lock with no pid yet is still being taken for this many seconds

OS_CLOCK_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/payload/hooks/lib/os-clock.sh"
[ -f "$OS_CLOCK_LIB" ] || OS_CLOCK_LIB="${CLAUDE_HOME:-$HOME/.claude}/hooks/lib/os-clock.sh"
if [ -f "$OS_CLOCK_LIB" ]; then
  # shellcheck source=payload/hooks/lib/os-clock.sh
  . "$OS_CLOCK_LIB"
fi

now(){ printf '%s' "${MEMORY_BACKUP_NOW:-$(date +%s)}"; }
g(){ git --git-dir="$CHECKOUT" --work-tree="$PROJECTS" "$@"; }
is_set_up(){ [ -d "$CHECKOUT" ] && git --git-dir="$CHECKOUT" rev-parse --git-dir >/dev/null 2>&1; }
is_number(){ case "$1" in ''|*[!0-9]*) return 1 ;; esac; }

write_record(){   # name  line
  mkdir -p "$STATE" || return 1
  printf '%s\n' "$2" > "$STATE/$1.$$" && mv -f "$STATE/$1.$$" "$STATE/$1"
}
# Every record holding a reason is written through here: a reason is text from git or the scanner,
# which can hold tabs and line breaks, and either would split the record a reader takes apart by
# tabs. Records holding only a time this script writes need no flattening.
one_line(){ local v="$1"; v="${v//$'\t'/ }"; v="${v//$'\r'/ }"; v="${v//$'\n'/ }"; printf '%s' "$v"; }
write_fields(){   # name  field...
  local name="$1" line="" f; shift
  for f in "$@"; do line="${line:+$line$'\t'}$(one_line "$f")"; done
  write_record "$name" "$line"
}
record_run(){   # passed|held|failed  reason
  local count=0 first="-" pw po pr pc pf
  if [ "$1" = failed ]; then
    [ -f "$STATE/last-run" ] && IFS=$'\t' read -r pw po pr pc pf < "$STATE/last-run" || true
    # Passes run every 5 minutes while the Mac is awake, so a gap longer than FAIL_GAP is a sleep,
    # and a failure after it starts a new stretch rather than finishing one from before. The 5
    # minutes is the launch agent's setting, not measured.
    if [ "${po:-}" = failed ] && is_number "${pc:-}" && is_number "${pw:-}" && [ $(( $(now) - pw )) -le "$FAIL_GAP" ]; then
      count="$pc"; is_number "${pf:-}" && first="$pf"
    fi
    count=$((count + 1)); [ "$first" = "-" ] && first="$(now)"
  fi
  write_fields last-run "$(now)" "$1" "${2:--}" "$count" "$first"
}

take_lock(){
  mkdir -p "$STATE" || return 1
  if mkdir "$STATE/lock" 2>/dev/null; then printf '%s\n' "$$" > "$STATE/lock/pid"; return 0; fi
  local holder born; holder="$(cat "$STATE/lock/pid" 2>/dev/null)"
  if ! is_number "$holder"; then
    # The holder writes its pid just after making the folder, so a young folder with none is held.
    born="$(stat -c %Y "$STATE/lock" 2>/dev/null || stat -f %m "$STATE/lock" 2>/dev/null)"
    is_number "$born" && [ $(( $(date +%s) - born )) -lt "$LOCK_BIRTH" ] && return 1
  elif kill -0 "$holder" 2>/dev/null; then
    return 1
  fi
  rm -rf "$STATE/lock"
  mkdir "$STATE/lock" 2>/dev/null || return 1
  printf '%s\n' "$$" > "$STATE/lock/pid"
}
drop_lock(){ rm -rf "$STATE/lock"; }
# For a command a person runs: says so when a pass holds the lock, rather than skipping quietly.
with_lock(){
  take_lock || { echo "a memory backup pass is running right now, so run this again in a minute" >&2; return 1; }
  local rc; "$@"; rc=$?
  drop_lock
  return "$rc"
}

# A push bounded in time, with no prompt it could wait on.
bounded_push(){
  GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}" \
    perl -e 'alarm shift; exec @ARGV' "$PUSH_LIMIT" \
    git --git-dir="$CHECKOUT" -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 push -q "$@" 2>&1
}

# Scans every staged path that still exists, whatever kind of change brought it (a link that became
# a file is a type change, not an addition). Prints the paths the scanner flagged, one per line.
# Returns 0 clean, 1 flagged, 2 when the scan itself could not run.
scan_staged(){
  local tmp files report rc
  files="$(g diff --cached --no-renames --name-only --diff-filter=d -z | tr '\0' '\n')" \
    || { echo "could not list the staged notes, so none was scanned" >&2; return 2; }
  [ -n "$files" ] || return 0
  if ! command -v "$SCANNER" >/dev/null 2>&1 && [ ! -x "$SCANNER" ]; then
    echo "no secrets scanner: $SCANNER was not found" >&2; return 2
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/memory-backup-scan.XXXXXX")" || return 2
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    mkdir -p "$tmp/tree/$(dirname -- "$f")" && g show ":$f" > "$tmp/tree/$f" || { rm -rf "$tmp"; return 2; }
  done <<< "$files"
  report="$tmp/report.json"
  "$SCANNER" dir "$tmp/tree" --report-format json --report-path "$report" --exit-code 1 --no-banner >/dev/null 2>"$tmp/err"
  rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
    echo "the secrets scanner failed: $(head -c 300 "$tmp/err")" >&2; rm -rf "$tmp"; return 2
  fi
  if ! python3 -I -c '
import json, os, sys
root = os.path.realpath(sys.argv[2]) + os.sep
for item in json.load(open(sys.argv[1])) or []:
    f = os.path.realpath(item.get("File", ""))
    print(f[len(root):] if f.startswith(root) else item.get("File", ""))
' "$report" "$tmp/tree" | sort -u > "$tmp/flagged"; then
    echo "the secrets scanner wrote a report that could not be read" >&2; rm -rf "$tmp"; return 2
  fi
  if [ "$rc" -eq 1 ] && [ ! -s "$tmp/flagged" ]; then
    echo "the secrets scanner flagged something it did not name" >&2; rm -rf "$tmp"; return 2
  fi
  # gitleaks needs a word such as key beside a value; this catches one labeled any other way, and
  # a value a strip removed wherever it is written again.
  python3 -I "$SECRETS" scan "$tmp/tree" --removed "$STATE/removed" > "$tmp/lone" 2>"$tmp/lone.err"
  case $? in
    0) ;;
    1) rc=1 ;;
    *) echo "the key check failed: $(head -c 300 "$tmp/lone.err")" >&2; rm -rf "$tmp"; return 2 ;;
  esac
  sort -u "$tmp/flagged" "$tmp/lone"
  rm -rf "$tmp"
  [ "$rc" -eq 1 ] && return 1
  return 0
}

do_backup(){
  is_set_up || return 0
  take_lock || return 0
  local rc
  backup_pass; rc=$?
  drop_lock
  return "$rc"
}

backup_pass(){
  local flagged rc out held_note=""
  if ! g add -A -- "$PATHSPEC" "$NOT_DSSTORE" 2>"$STATE/add.err"; then
    record_run failed "git could not stage the notes: $(head -c 200 "$STATE/add.err")"; return 1
  fi
  # Every note gone at once is a moved or misread folder far more often than a choice, and the
  # repository is what would bring them back.
  if [ -z "${MEMORY_BACKUP_ALLOW_EMPTY:-}" ] && [ -z "$(g ls-files -- "$PATHSPEC")" ] \
    && g rev-parse -q --verify HEAD >/dev/null && [ -n "$(g ls-tree -r --name-only HEAD)" ]; then
    g reset -q -- "$PATHSPEC" >/dev/null 2>&1
    record_run failed "this Mac has no memory notes left in $PROJECTS although the backup holds some, so nothing was committed. To bring them back: claude-sync memory-restore $(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null). If they were removed on purpose: MEMORY_BACKUP_ALLOW_EMPTY=1 claude-sync memory-backup"
    return 1
  fi
  flagged="$(scan_staged 2>"$STATE/scan.err")"; rc=$?
  if [ "$rc" -eq 2 ]; then
    g reset -q -- "$PATHSPEC" >/dev/null 2>&1
    record_run failed "$(head -c 300 "$STATE/scan.err")"; return 1
  fi
  if [ "$rc" -eq 1 ]; then
    while IFS= read -r f; do [ -n "$f" ] && g reset -q -- "$f" >/dev/null 2>&1; done <<< "$flagged"
    # The scan again, over what is left: a reset that missed a path must not let it through.
    if ! scan_staged >/dev/null 2>&1; then
      g reset -q -- "$PATHSPEC" >/dev/null 2>&1
      record_run failed "notes the scanner flagged could not be held back, so nothing was committed"; return 1
    fi
    write_record held "$flagged"
    held_note="held back $(printf '%s\n' "$flagged" | grep -c .) note(s) holding a key"
  else
    rm -f "$STATE/held"
  fi
  if ! g diff --cached --quiet; then
    # A launch agent can run with no git name or email set, where git refuses to commit.
    if g config user.email >/dev/null 2>&1; then
      out="$(g commit -q -m "Back up memory notes" 2>&1)"
    else
      out="$(g -c user.name="Memory backup" -c user.email="memory-backup@localhost" commit -q -m "Back up memory notes" 2>&1)"
    fi
    if [ $? -ne 0 ]; then
      record_run failed "git could not commit: ${out:0:200}"; return 1
    fi
  fi
  if g rev-parse -q --verify HEAD >/dev/null && [ "$(g rev-parse HEAD)" != "$(g rev-parse -q --verify "$PUSHED_REF" 2>/dev/null)" ]; then
    if ! out="$(bounded_push origin HEAD:main)"; then
      record_run failed "the push to the private repository failed: ${out:0:300}"; return 1
    fi
    g update-ref "$PUSHED_REF" HEAD
  fi
  write_record last-ok "$(now)"
  if [ -n "$held_note" ]; then record_run held "$held_note"; return 1; fi
  record_run passed
  return 0
}

# Clones beside the checkout and writes back the missing notes from there, moving the clone into
# place only once every note is written. A restore that stops partway leaves this Mac not set up,
# because a checkout whose index never matched the backup would have its next pass read every note
# not yet written as deleted.
clone_and_restore(){   # url
  local final="$CHECKOUT" part="$CHECKOUT.partial.$$" rc
  # This runs under the lock, so any other temporary clone is one a killed run left behind.
  rm -rf -- "$CHECKOUT".partial.*
  git clone -q --bare "$1" "$part" || { echo "could not clone $1" >&2; rm -rf "$part"; return 1; }
  git --git-dir="$part" config core.bare false
  git --git-dir="$part" update-ref "$PUSHED_REF" HEAD 2>/dev/null
  CHECKOUT="$part"; restore_missing; rc=$?; CHECKOUT="$final"
  if [ "$rc" -ne 0 ]; then
    rm -rf "$part"
    echo "Not every note could be written, so this Mac is not set up yet. The notes written so far stay; run this again once the problem above is fixed, and it writes the rest." >&2
    return 1
  fi
  mv "$part" "$final" || { echo "could not move the clone into $final" >&2; rm -rf "$part"; return 1; }
  write_record set-up "$(now)"
}

# Writes every note the repository's newest backup holds that is missing on disk, never one that is
# there, then sets the index to that backup so the next pass sees only real differences.
restore_missing(){
  local path kept=0 restored=0 kept_list="" list
  if git --git-dir="$CHECKOUT" rev-parse -q --verify HEAD >/dev/null; then
    # Listed raw (-z), since a plain listing quotes any name holding an accented letter.
    list="$(mktemp "${TMPDIR:-/tmp}/memory-restore.XXXXXX")" || return 1
    git --git-dir="$CHECKOUT" ls-tree -r -z --name-only HEAD > "$list" \
      || { echo "could not list the backup in $CHECKOUT" >&2; rm -f "$list"; return 1; }
    while IFS= read -r -d '' path; do
      [ -n "$path" ] || continue
      case "${path#*/}" in memory/*) ;; *) continue ;; esac
      if [ -e "$PROJECTS/$path" ] || [ -L "$PROJECTS/$path" ]; then
        kept=$((kept + 1)); kept_list="$kept_list  $path"$'\n'; continue
      fi
      mkdir -p "$PROJECTS/$(dirname -- "$path")" && git --git-dir="$CHECKOUT" show "HEAD:$path" > "$PROJECTS/$path" || { echo "could not restore $path" >&2; rm -f "$list"; return 1; }
      restored=$((restored + 1))
    done < "$list"
    rm -f "$list"
    g reset -q
  fi
  echo "Restored $restored note(s) into $PROJECTS."
  if [ "$kept" -gt 0 ]; then
    echo "Left $kept note(s) alone because a copy was already on disk:"
    printf '%s' "$kept_list"
  fi
}

# A folder at the checkout path that is not a repository would have the clone moved inside it, and
# nothing would back up from there.
refuse_foreign_checkout(){
  is_set_up && return 0
  [ -e "$CHECKOUT" ] || [ -L "$CHECKOUT" ] || return 0
  echo "$CHECKOUT is already there and is not a backup repository, so nothing was set up or restored. Move it aside, then run this again." >&2
  return 1
}

setup_locked(){   # url
  local url="$1" refs="" current=""
  refuse_foreign_checkout || return 1
  is_set_up && current="$(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null)"
  if ! is_set_up || [ "$current" != "$url" ]; then
    # Nothing printed means an empty repository only when ls-remote succeeded: a wrong address or a
    # failed sign in prints nothing too, and starting a fresh history then would fork the backup.
    mkdir -p "$STATE" || return 1
    if ! refs="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" 2>"$STATE/ls-remote.err")"; then
      echo "could not reach $url, so nothing was set up: $(head -c 300 "$STATE/ls-remote.err" | tr '\n' ' ')" >&2
      rm -f "$STATE/ls-remote.err"; return 1
    fi
    rm -f "$STATE/ls-remote.err"
  fi
  if is_set_up; then
    if [ "$current" != "$url" ]; then
      if [ -n "$refs" ]; then
        echo "$url already holds a backup, so this Mac keeps backing up to ${current:-the repository it had}. Moving would start a second history beside that one. To bring its notes onto a Mac not yet set up: claude-sync memory-restore $url" >&2
        return 1
      fi
      git --git-dir="$CHECKOUT" remote set-url origin "$url" 2>/dev/null || git --git-dir="$CHECKOUT" remote add origin "$url"
      # The marker says what the OLD repository holds, so the next pass pushes everything here.
      git --git-dir="$CHECKOUT" update-ref -d "$PUSHED_REF" 2>/dev/null
    fi
  elif [ -n "$refs" ]; then
    # A repository that already holds notes: bring them here first, or the first pass would read
    # every note this Mac lacks as deleted and push a backup without them.
    clone_and_restore "$url" || return 1
  else
    git init -q --bare -b main "$CHECKOUT" || return 1
    git --git-dir="$CHECKOUT" config core.bare false
    git --git-dir="$CHECKOUT" remote add origin "$url"
    write_record set-up "$(now)"
  fi
  echo "Memory notes back up to $url from $CHECKOUT."
  backup_pass
}

do_setup(){   # url
  [ -n "${1:-}" ] || { echo "usage: memory-backup.sh setup <repository url>" >&2; return 2; }
  with_lock setup_locked "$1"
}

restore_locked(){   # url
  local url="$1" current
  refuse_foreign_checkout || return 1
  if is_set_up; then
    current="$(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null)"
    if [ "$current" != "$url" ]; then
      echo "This Mac already backs up to $current, so restore brings notes back only from there. To restore from it: claude-sync memory-restore $current" >&2
      return 1
    fi
    restore_missing || return 1
  else
    clone_and_restore "$url" || return 1
  fi
  echo "This Mac backs up to $url."
}

do_restore(){   # url
  [ -n "${1:-}" ] || { echo "usage: memory-backup.sh restore <repository url>" >&2; return 2; }
  with_lock restore_locked "$1"
}

do_drill(){
  local tmp missing="" changed="" path t cutoff reason notes=0 compared=0 held_in_repo
  is_set_up || { echo "memory backup is not set up on this Mac" >&2; return 1; }
  do_backup >/dev/null 2>&1
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/memory-drill.XXXXXX")" || return 1
  if ! GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 "$(git --git-dir="$CHECKOUT" remote get-url origin)" "$tmp/clone" 2>"$tmp/err"; then
    # Says nothing about the backup itself, so it is not a failed drill: drill-if-due tries again
    # the next day, and stuck speaks once no drill has passed in 8 days.
    # A failed drill stays on record until a drill passes, so it is not quieted by a try that
    # could not look.
    reason="could not reach the private repository: $(head -c 200 "$tmp/err" | tr '\n' ' ')"
    [ "$(cut -f2 "$STATE/drill" 2>/dev/null)" = failed ] || write_fields drill "$(now)" unreachable "$reason"
    echo "Drill not run: $reason" >&2
    rm -rf "$tmp"; return 1
  fi
  # Only the memory folders are read, so a session folder it cannot read is not a failed drill.
  if ! (cd "$PROJECTS" && find . -mindepth 2 -maxdepth 2 -name memory -type d) > "$tmp/dirs" 2>"$tmp/err" \
    || ! (cd "$PROJECTS" && while IFS= read -r d; do
          [ -n "$d" ] || continue
          find "$d" -type f ! -name .DS_Store || exit 1
        done < "$tmp/dirs") > "$tmp/list" 2>>"$tmp/err"; then
    reason="could not read every memory folder in $PROJECTS: $(head -c 200 "$tmp/err" | tr '\n' ' ')"
    write_fields drill "$(now)" failed "$reason"
    echo "Drill failed: $reason" >&2
    rm -rf "$tmp"; return 1
  fi
  cutoff=$(( $(now) - RECENT ))
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    path="${path#./}"
    notes=$((notes + 1))
    grep -qxF -- "$path" "$STATE/held" 2>/dev/null && continue
    t="$(stat -c %Y "$PROJECTS/$path" 2>/dev/null || stat -f %m "$PROJECTS/$path" 2>/dev/null)"
    [ -n "$t" ] && [ "$t" -gt "$cutoff" ] && continue
    compared=$((compared + 1))
    if [ ! -f "$tmp/clone/$path" ]; then missing="$missing $path"
    elif ! cmp -s "$PROJECTS/$path" "$tmp/clone/$path"; then changed="$changed $path"; fi
  done < "$tmp/list"
  held_in_repo="$(git -C "$tmp/clone" ls-files 2>/dev/null | awk -F/ '$2 == "memory"' | grep -c .)"
  rm -rf "$tmp"
  if [ "$notes" -eq 0 ] && [ "${held_in_repo:-0}" -gt 0 ]; then
    echo "Drill had nothing to compare: this Mac has no memory notes but the repository holds $held_in_repo. No pass is recorded. To bring them back: claude-sync memory-restore $(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null)" >&2
    return 1
  fi
  if [ -n "$missing$changed" ]; then
    reason=""
    [ -n "$missing" ] && reason="missing from the repository:$missing"
    [ -n "$changed" ] && reason="${reason:+$reason; }different in the repository:$changed"
    write_fields drill "$(now)" failed "${reason:0:600}"
    echo "Drill failed: $reason" >&2
    return 1
  fi
  if [ "$notes" -gt 0 ] && [ "$compared" -eq 0 ]; then
    echo "Drill had nothing to compare: every note changed in the last 15 minutes or is held back. No pass is recorded."
    return 0
  fi
  write_fields drill "$(now)" passed -
  write_record drill-ok "$(now)"
  echo "Drill passed: the private repository holds every note on this Mac ($compared compared)."
}

do_drill_if_due(){
  local ok; ok="$(cat "$STATE/drill-ok" 2>/dev/null)"
  is_number "$ok" && [ $(( $(now) - ok )) -lt "$DRILL_EVERY" ] && return 0
  do_drill
}

started(){
  local w="${MEMORY_BACKUP_WAKETIME-}" b="${MEMORY_BACKUP_BOOTTIME-}" since=""
  if [ -z "${MEMORY_BACKUP_WAKETIME+set}" ] || [ -z "${MEMORY_BACKUP_BOOTTIME+set}" ]; then
    declare -F os_clock_awake_since >/dev/null && since="$(os_clock_awake_since "${1:-}")"
  fi
  [ -n "${MEMORY_BACKUP_WAKETIME+set}" ] || w="$since"
  [ -n "${MEMORY_BACKUP_BOOTTIME+set}" ] || b="$since"
  is_number "$w" || w=0; is_number "$b" || b=0
  if [ "$w" -gt "$b" ]; then printf '%s' "$w"; else printf '%s' "$b"; fi
}

# Records in claude-sync's stuck format: kind TAB count TAB first TAB sentence.
do_stuck_records(){
  local n when outcome reason count first ok held drill_when drill_outcome drill_reason since last
  n="$(now)"
  if ! is_set_up; then
    printf 'memory-backup-not-set-up\t-\t-\t%s\n' "the memory notes on this Mac are not backed up anywhere, so losing this Mac loses them. Make a private GitHub repository for them, then run: claude-sync memory-backup-setup <its clone url> (on a new Mac, the repository the old one used brings its notes back)"
    return 0
  fi
  if [ -s "$STATE/held" ]; then
    held="$(tr '\n' ' ' < "$STATE/held" | sed 's/ $//')"
    printf 'memory-backup-key-held\t%s\t-\t%s\n' "$(grep -c . "$STATE/held")" "the memory backup is holding back note(s) that look like they hold a password or key, so they are not backed up: $held. Take the secret out of each note (it belongs in 1Password), or let claude-sync memory-secrets-sweep --strip replace it, and the next backup within 5 minutes sends it."
  fi
  if [ -s "$STATE/rotate" ]; then
    printf 'memory-backup-rotate\t%s\t-\t%s\n' "$(grep -c . "$STATE/rotate")" "key(s) were removed from memory notes where they sat in plain text, so each should be rotated. The list, by note, line and label, is in $STATE/rotate; delete that file once every key on it is rotated."
  fi
  [ -f "$STATE/last-run" ] && IFS=$'\t' read -r when outcome reason count first < "$STATE/last-run" || true
  if [ "${outcome:-}" = failed ] && is_number "${count:-}" && [ "$count" -ge "$FAIL_AFTER" ]; then
    printf 'memory-backup-failed\t%s\t%s\t%s\n' "$count" "${first:--}" "the last $count memory backups failed in a row: ${reason:-it gave no reason}. It tries again every 5 minutes; to run it now: claude-sync memory-backup"
  fi
  ok="$(cat "$STATE/last-ok" 2>/dev/null)"
  is_number "$ok" || ok="$(cat "$STATE/set-up" 2>/dev/null)"
  if is_number "$ok" && [ $(( n - ok )) -ge "$OVERDUE" ] && [ $(( n - $(started "$n") )) -ge "$WAKE_GRACE" ]; then
    last=""; [ "${outcome:-}" = failed ] && last=" The last pass said: ${reason:-nothing}."
    printf 'memory-backup-overdue\t-\t%s\t%s\n' "$ok" "no memory backup has finished in $(( (n - ok) / 3600 )) hour(s) although it runs every 5 minutes, so notes written since are not backed up.$last To run it now: claude-sync memory-backup"
  fi
  [ -f "$STATE/drill" ] && IFS=$'\t' read -r drill_when drill_outcome drill_reason < "$STATE/drill" || true
  if [ "${drill_outcome:-}" = failed ]; then
    printf 'memory-drill-failed\t1\t%s\t%s\n' "${drill_when:--}" "the memory restore drill failed, so the backup cannot be trusted to bring every note back: ${drill_reason:-it gave no reason}. To run it again: claude-sync memory-drill"
  else
    since="$(cat "$STATE/drill-ok" 2>/dev/null)"
    is_number "$since" || since="$(cat "$STATE/set-up" 2>/dev/null)"
    if is_number "$since" && [ $(( n - since )) -ge "$DRILL_OVERDUE" ]; then
      last=""; [ "${drill_outcome:-}" = unreachable ] && last=" The last try said: ${drill_reason:-nothing}."
      printf 'memory-drill-overdue\t-\t%s\t%s\n' "$since" "no memory restore drill has passed in $(( (n - since) / 86400 )) days, so nothing has checked lately that the backup brings every note back.$last To run it now: claude-sync memory-drill"
    fi
  fi
  return 0
}

today(){ local t; t="$(now)"; date -d "@$t" +%F 2>/dev/null || date -r "$t" +%F; }

# Runs the key check over every note on disk with gitleaks' findings added and the values earlier
# strips removed remembered, so it finds everything a pass would hold back for any of them.
# gitleaks reads a scratch copy of the memory folders alone, never the transcripts beside them. Takes the key check's mode and its arguments after the tree.
key_check_with_gitleaks(){   # report | strip <date>
  local mode="$1" tmp d key rc
  shift
  if ! command -v "$SCANNER" >/dev/null 2>&1 && [ ! -x "$SCANNER" ]; then
    echo "no secrets scanner: $SCANNER was not found" >&2; return 2
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/memory-backup-sweep.XXXXXX")" || return 2
  # The copy holds every note and the report holds every value gitleaks found, so neither outlives
  # a sweep that is stopped partway.
  trap "rm -rf '$tmp'; exit 130" INT TERM HUP
  mkdir -p "$tmp/tree" || { rm -rf "$tmp"; trap - INT TERM HUP; return 2; }
  for d in "$PROJECTS"/*/memory; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    key="${d%/memory}"; key="${key##*/}"
    if ! { mkdir -p "$tmp/tree/$key" && cp -R "$d" "$tmp/tree/$key/"; }; then
      echo "could not copy $d to scan it" >&2; rm -rf "$tmp"; trap - INT TERM HUP; return 2
    fi
  done
  "$SCANNER" dir "$tmp/tree" --report-format json --report-path "$tmp/report.json" --exit-code 1 --no-banner >/dev/null 2>"$tmp/err"
  rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
    echo "the secrets scanner failed: $(head -c 300 "$tmp/err")" >&2; rm -rf "$tmp"; trap - INT TERM HUP; return 2
  fi
  if [ "$rc" -eq 1 ] && ! grep -q '"File"' "$tmp/report.json" 2>/dev/null; then
    echo "the secrets scanner flagged something it did not name" >&2; rm -rf "$tmp"; trap - INT TERM HUP; return 2
  fi
  python3 -I "$SECRETS" "$mode" "$PROJECTS" "$@" --projects --gitleaks "$tmp/report.json" --gitleaks-root "$tmp/tree" \
    --removed "$STATE/removed"
  rc=$?
  rm -rf "$tmp"
  trap - INT TERM HUP
  return "$rc"
}

sweep_strip_locked(){
  local day out rc removed left
  day="$(today)" || { echo "could not read today's date" >&2; return 2; }
  mkdir -p "$STATE" || return 2
  # The key check remembers each removed value as a salted hash and adds each removal to the rotate
  # record before it changes the first note.
  out="$(key_check_with_gitleaks strip "$day" --rotate "$STATE/rotate" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then echo "the strip failed, so some notes may still hold a key: $out" >&2; return 2; fi
  if [ -s "$STATE/rotate" ]; then sort -u "$STATE/rotate" > "$STATE/rotate.new" && mv "$STATE/rotate.new" "$STATE/rotate"; fi
  if [ -z "$out" ]; then echo "No memory note on this Mac holds a key."; return 0; fi
  removed="$(grep -v -F "(edit by hand)" <<< "$out")"
  left="$(grep -F "(edit by hand)" <<< "$out")"
  if [ -n "$removed" ]; then
    echo "Removed $(grep -c . <<< "$removed") key(s) from memory notes, each now reading <secret removed $day>. They were stored in plain text, so rotate each one; the list, by note, line and label, is in $STATE/rotate. Each value of 6 or more characters is remembered as a salted hash, never the value, in $STATE/removed, so a note it is written in again is held back too:"
    printf '%s\n' "$removed"
  fi
  if [ -n "$left" ]; then
    echo "gitleaks flagged $(grep -c . <<< "$left") key(s) it could not place on one line (a key spread over several lines, or a value it decoded), so take each out of its note by hand:"
    printf '%s\n' "$left"
    return 1
  fi
  echo "If this Mac's backup already holds them, rebuild its history next: claude-sync memory-backup-rebuild"
}

# Lists, by note, line and label, every key the key check finds in the memory notes on disk; with
# --strip replaces each with a dated placeholder and adds it to the rotate record. Never prints a
# value, and never opens a session transcript.
do_sweep(){   # [--strip]
  case "${1:-}" in
    '')      key_check_with_gitleaks report ;;
    --strip) with_lock sweep_strip_locked ;;
    *) echo "usage: memory-backup.sh sweep [--strip]" >&2; return 2 ;;
  esac
}

# Replaces the backup repository's history with one commit of the notes on disk, so no earlier
# commit it holds still reaches a key. Refuses while a note on disk holds one, and when the
# repository's main is not the commit this Mac last pushed, since then something else wrote to it.
rebuild_locked(){
  local url refs remote_main pushed out rc tree commit n
  is_set_up || { echo "the memory backup is not set up on this Mac, so there is no history to rebuild" >&2; return 1; }
  out="$(key_check_with_gitleaks report 2>&1)"; rc=$?
  if [ "$rc" -eq 1 ]; then
    echo "a memory note on this Mac still holds a key ($(one_line "$out")), so a rebuilt history would hold it again. Run claude-sync memory-secrets-sweep --strip first" >&2; return 1
  elif [ "$rc" -ne 0 ]; then
    echo "the key check failed, so nothing was rebuilt: $(one_line "$out")" >&2; return 1
  fi
  url="$(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null)"
  if ! refs="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" refs/heads/main 2>&1)"; then
    echo "could not reach $url, so nothing was rebuilt: $(one_line "${refs:0:300}")" >&2; return 1
  fi
  remote_main="${refs%%[[:space:]]*}"
  pushed="$(g rev-parse -q --verify "$PUSHED_REF" 2>/dev/null)"
  if [ -n "$remote_main" ] && [ "$remote_main" != "$pushed" ]; then
    echo "the backup repository's main is ${remote_main:0:12}, not ${pushed:0:12}, the commit this Mac last pushed, so something else wrote to it. Nothing was rebuilt; see what is there first" >&2; return 1
  fi
  g read-tree --empty && g add -A -- "$PATHSPEC" "$NOT_DSSTORE" 2>"$STATE/add.err" \
    || { g read-tree HEAD 2>/dev/null; echo "git could not stage the notes, so nothing was rebuilt: $(head -c 200 "$STATE/add.err")" >&2; return 1; }
  # A note the backup holds that is not on disk would be lost for good by a history it is not in.
  # git ls-tree refuses this pathspec's glob magic, so the index of the notes on disk is compared
  # with HEAD instead: a path HEAD has and the index lacks reads as deleted.
  if ! out="$(g diff --cached --name-only --diff-filter=D HEAD -- "$PATHSPEC" 2>&1)"; then
    g read-tree HEAD 2>/dev/null
    echo "git could not compare the notes on disk with the backup, so nothing was rebuilt: $(one_line "${out:0:300}")" >&2; return 1
  fi
  if [ -n "$out" ]; then
    g read-tree HEAD 2>/dev/null
    echo "the backup holds $(grep -c . <<< "$out") note(s) that are not on disk (first: $(head -n 1 <<< "$out")), and a rebuilt history would lose them. Bring them back with claude-sync memory-restore $url, or let a pass record them as deleted with claude-sync memory-backup, then rebuild" >&2
    return 1
  fi
  out="$(scan_staged 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    g read-tree HEAD 2>/dev/null
    echo "the scan of the notes to rebuild from did not pass, so nothing was rebuilt: $(one_line "${out:0:300}")" >&2; return 1
  fi
  tree="$(g write-tree)" || { g read-tree HEAD 2>/dev/null; echo "git could not write the tree, so nothing was rebuilt" >&2; return 1; }
  if g config user.email >/dev/null 2>&1; then
    commit="$(g commit-tree "$tree" -m "Back up memory notes, history rebuilt without keys")"
  else
    commit="$(g -c user.name="Memory backup" -c user.email="memory-backup@localhost" commit-tree "$tree" -m "Back up memory notes, history rebuilt without keys")"
  fi
  [ -n "$commit" ] || { g read-tree HEAD 2>/dev/null; echo "git could not make the commit, so nothing was rebuilt" >&2; return 1; }
  if ! out="$(bounded_push --force-with-lease="main:$remote_main" origin "$commit:refs/heads/main")"; then
    # A push stopped at its time limit can still have landed, and this Mac must then follow it.
    refs="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" refs/heads/main 2>/dev/null)"
    if [ "${refs%%[[:space:]]*}" != "$commit" ]; then
      g read-tree HEAD 2>/dev/null
      echo "the push of the rebuilt history failed, and the repository's main is not the rebuilt commit, so it is as it was: ${out:0:300}" >&2; return 1
    fi
  fi
  if ! { g update-ref HEAD "$commit" && g update-ref "$PUSHED_REF" "$commit"; }; then
    # The old history is kept on this Mac, unpruned, so nothing is lost while this is put right.
    echo "the repository at $url now holds the rebuilt history ($commit), but git could not move this Mac's backup onto it, so passes here will fail until it does. Move it with: git --git-dir $CHECKOUT update-ref HEAD $commit && git --git-dir $CHECKOUT update-ref $PUSHED_REF $commit" >&2
    return 1
  fi
  # The old history's objects stay on disk until nothing names them and they are pruned.
  g for-each-ref --format='%(refname)' refs/remotes refs/original | while IFS= read -r r; do g update-ref -d "$r"; done
  g reflog expire --expire=now --all && g gc -q --prune=now \
    || echo "the history was rebuilt, but git could not prune the old one from $CHECKOUT, so its objects are still on this Mac" >&2
  rm -f "$STATE/held"
  write_record last-ok "$(now)"
  record_run passed
  n="$(g ls-tree -r --name-only HEAD | grep -c .)"
  echo "Rebuilt the backup at $url as one commit of the $n notes on this Mac, so no commit it holds reaches a removed key. GitHub can keep an old commit for a while where nothing links to it, so rotate the keys listed in $STATE/rotate either way."
}

do_status(){
  if ! is_set_up; then echo "memory backup: not set up, so this Mac's memory notes are backed up nowhere. Set it up with: claude-sync memory-backup-setup <private repository url>"; return 0; fi
  local when outcome reason ok drill
  [ -f "$STATE/last-run" ] && IFS=$'\t' read -r when outcome reason < "$STATE/last-run" || true
  ok="$(cat "$STATE/last-ok" 2>/dev/null)"
  drill="$(cut -f1,2 "$STATE/drill" 2>/dev/null | tr '\t' ' ')"
  echo "memory backup: to $(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null), last pass ${outcome:-not run yet}${reason:+ ($reason)}, last confirmed $( [ -n "$ok" ] && echo "$(( ($(date +%s) - ok) / 60 )) minute(s) ago" || echo never ), drill ${drill:-not run yet}"
}

case "${1:-}" in
  setup)         do_setup "${2:-}" ;;
  backup)        do_backup ;;
  restore)       do_restore "${2:-}" ;;
  drill)         do_drill ;;
  drill-if-due)  do_drill_if_due ;;
  stuck-records) do_stuck_records ;;
  status)        do_status ;;
  sweep)         do_sweep "${2:-}" ;;
  rebuild)       with_lock rebuild_locked ;;
  *) echo "usage: memory-backup.sh setup <url> | backup | restore <url> | drill | drill-if-due | stuck-records | status | sweep [--strip] | rebuild" >&2; exit 2 ;;
esac
