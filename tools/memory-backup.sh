#!/usr/bin/env bash
# The backup of this Mac's Claude memory notes (~/.claude/projects/*/memory) to a private
# repository of its own. claude-sync runs it: `memory-backup` every 5 minutes from a launch agent,
# `memory-drill` once a week, and `stuck` reads its records.
#
#   memory-backup.sh setup <repository url>    start backing up to that repository, then back up
#   memory-backup.sh backup                    one pass: stage what changed, scan it, commit, push
#   memory-backup.sh restore <repository url>  bring the notes back on a new Mac, then set it up
#   memory-backup.sh drill                     back up, clone the repository fresh, compare
#   memory-backup.sh stuck-records             the records `claude-sync stuck` prints
#   memory-backup.sh status                    one line for `claude-sync status`
#
# What callers can rely on:
# - Only files under projects/<key>/memory/ are ever staged. The session transcripts beside them
#   hold customer data and are outside every pathspec this script uses.
# - Nothing is committed that the secrets scanner has not passed. A note it flags is held back and
#   named in a record; the other notes still go. With no scanner, nothing is committed.
# - restore never overwrites a note already on disk.
# - The repository's git folder is $MEMORY_BACKUP_CHECKOUT and its work tree is the projects folder
#   itself, so no note is copied anywhere on this Mac.
#
# Records under $MEMORY_BACKUP_STATE, each one line:
#   last-run   <when> TAB <passed|failed> TAB <reason or ->
#   last-ok    <when the repository was last confirmed to hold every staged note>
#   held       the notes held back for a key, one path per line (absent when none)
#   drill      <when> TAB <passed|failed> TAB <reason or ->
set -uo pipefail

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
PROJECTS="$CLAUDE_HOME/projects"
CHECKOUT="${MEMORY_BACKUP_CHECKOUT:-$HOME/.claude-memory-backup}"
STATE="${MEMORY_BACKUP_STATE:-$CLAUDE_HOME/state/memory-backup}"
SCANNER="${MEMORY_BACKUP_SCANNER:-gitleaks}"
PATHSPEC=':(glob)*/memory/**'
NOT_DSSTORE=':(exclude,glob)**/.DS_Store'
PUSHED_REF="refs/memory-backup/pushed"
OVERDUE=7200          # no confirmed backup in 2 hours while awake
WAKE_GRACE=900        # a Mac that woke less than 15 minutes ago gets time to run first
DRILL_OVERDUE=691200  # 8 days: the drill runs weekly
RECENT=900            # the drill ignores notes changed in the last 15 minutes
PUSH_LIMIT=120

now(){ printf '%s' "${MEMORY_BACKUP_NOW:-$(date +%s)}"; }
g(){ git --git-dir="$CHECKOUT" --work-tree="$PROJECTS" "$@"; }
is_set_up(){ [ -d "$CHECKOUT" ] && git --git-dir="$CHECKOUT" rev-parse --git-dir >/dev/null 2>&1; }

write_record(){   # name  line
  mkdir -p "$STATE" || return 1
  printf '%s\n' "$2" > "$STATE/$1.$$" && mv -f "$STATE/$1.$$" "$STATE/$1"
}
record_run(){ write_record last-run "$(now)	$1	${2:--}"; }

take_lock(){
  mkdir -p "$STATE" || return 1
  if mkdir "$STATE/lock" 2>/dev/null; then printf '%s\n' "$$" > "$STATE/lock/pid"; return 0; fi
  local holder; holder="$(cat "$STATE/lock/pid" 2>/dev/null)"
  case "$holder" in ''|*[!0-9]*) holder="" ;; esac
  if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then return 1; fi
  rm -rf "$STATE/lock"
  mkdir "$STATE/lock" 2>/dev/null || return 1
  printf '%s\n' "$$" > "$STATE/lock/pid"
}
drop_lock(){ rm -rf "$STATE/lock"; }

# A push bounded in time, with no prompt it could wait on.
bounded_push(){
  GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}" \
    perl -e 'alarm shift; exec @ARGV' "$PUSH_LIMIT" \
    git --git-dir="$CHECKOUT" -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 push -q origin HEAD:main 2>&1
}

# Scans the staged additions and changes. Prints the paths the scanner flagged, one per line.
# Returns 0 clean, 1 flagged, 2 when the scan itself could not run.
scan_staged(){
  local tmp files report rc
  files="$(g diff --cached --no-renames --name-only --diff-filter=AM -z | tr '\0' '\n')"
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
  cat "$tmp/flagged"
  if [ "$rc" -eq 1 ]; then
    [ -s "$tmp/flagged" ] || { echo "the secrets scanner flagged something it did not name" >&2; rm -rf "$tmp"; return 2; }
    rm -rf "$tmp"; return 1
  fi
  rm -rf "$tmp"; return 0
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
    if ! out="$(g commit -q -m "Back up memory notes" 2>&1)"; then
      record_run failed "git could not commit: $(printf '%s' "$out" | head -c 200)"; return 1
    fi
  fi
  if g rev-parse -q --verify HEAD >/dev/null && [ "$(g rev-parse HEAD)" != "$(g rev-parse -q --verify "$PUSHED_REF" 2>/dev/null)" ]; then
    if ! out="$(bounded_push)"; then
      record_run failed "the push to the private repository failed: $(printf '%s' "$out" | tr '\n' ' ' | head -c 300)"; return 1
    fi
    g update-ref "$PUSHED_REF" HEAD
  fi
  write_record last-ok "$(now)"
  if [ -n "$held_note" ]; then record_run failed "$held_note"; return 1; fi
  record_run passed
  return 0
}

do_setup(){   # url
  local url="$1"
  [ -n "$url" ] || { echo "usage: memory-backup.sh setup <repository url>" >&2; return 2; }
  if is_set_up; then
    git --git-dir="$CHECKOUT" remote set-url origin "$url" 2>/dev/null || git --git-dir="$CHECKOUT" remote add origin "$url"
  elif [ -n "$(GIT_TERMINAL_PROMPT=0 git ls-remote "$url" 2>/dev/null)" ]; then
    git clone -q --bare "$url" "$CHECKOUT" || { echo "could not clone $url" >&2; return 1; }
    git --git-dir="$CHECKOUT" config core.bare false
    git --git-dir="$CHECKOUT" update-ref "$PUSHED_REF" HEAD
    # The index from the clone's HEAD, so the first pass sees only real differences.
    g reset -q
  else
    git init -q --bare -b main "$CHECKOUT" || return 1
    git --git-dir="$CHECKOUT" config core.bare false
    git --git-dir="$CHECKOUT" remote add origin "$url"
  fi
  mkdir -p "$STATE"
  echo "Memory notes back up to $url from $CHECKOUT."
  do_backup
}

do_restore(){   # url
  local url="$1" path kept=0 restored=0 kept_list=""
  [ -n "$url" ] || { echo "usage: memory-backup.sh restore <repository url>" >&2; return 2; }
  if ! is_set_up; then
    git clone -q --bare "$url" "$CHECKOUT" || { echo "could not clone $url" >&2; return 1; }
    git --git-dir="$CHECKOUT" config core.bare false
    git --git-dir="$CHECKOUT" update-ref "$PUSHED_REF" HEAD
  fi
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    if [ -e "$PROJECTS/$path" ]; then
      kept=$((kept + 1)); kept_list="$kept_list  $path"$'\n'; continue
    fi
    mkdir -p "$PROJECTS/$(dirname -- "$path")" && git --git-dir="$CHECKOUT" show "HEAD:$path" > "$PROJECTS/$path" || { echo "could not restore $path" >&2; return 1; }
    restored=$((restored + 1))
  done < <(git --git-dir="$CHECKOUT" ls-tree -r --name-only HEAD | awk -F/ '$2 == "memory"')
  g reset -q
  mkdir -p "$STATE"
  echo "Restored $restored note(s) into $PROJECTS."
  if [ "$kept" -gt 0 ]; then
    echo "Left $kept note(s) alone because a copy was already on disk:"
    printf '%s' "$kept_list"
  fi
  echo "This Mac now backs up to $url."
}

do_drill(){
  local tmp missing="" changed="" path t cutoff reason
  is_set_up || { echo "memory backup is not set up on this Mac" >&2; return 1; }
  do_backup >/dev/null 2>&1
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/memory-drill.XXXXXX")" || return 1
  if ! GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 "$(git --git-dir="$CHECKOUT" remote get-url origin)" "$tmp/clone" 2>"$tmp/err"; then
    write_record drill "$(now)	failed	could not clone the private repository: $(head -c 200 "$tmp/err" | tr '\n' ' ')"
    rm -rf "$tmp"; return 1
  fi
  cutoff=$(( $(now) - RECENT ))
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    grep -qxF -- "$path" "$STATE/held" 2>/dev/null && continue
    t="$(stat -f %m "$PROJECTS/$path" 2>/dev/null || stat -c %Y "$PROJECTS/$path" 2>/dev/null)"
    [ -n "$t" ] && [ "$t" -gt "$cutoff" ] && continue
    if [ ! -f "$tmp/clone/$path" ]; then missing="$missing $path"
    elif ! cmp -s "$PROJECTS/$path" "$tmp/clone/$path"; then changed="$changed $path"; fi
  done < <(cd "$PROJECTS" && find . -mindepth 3 -path './*/memory/*' -type f ! -name .DS_Store | sed 's|^\./||' | awk -F/ '$2 == "memory"')
  rm -rf "$tmp"
  if [ -n "$missing$changed" ]; then
    reason=""
    [ -n "$missing" ] && reason="missing from the repository:$missing"
    [ -n "$changed" ] && reason="${reason:+$reason; }different in the repository:$changed"
    write_record drill "$(now)	failed	$(printf '%s' "$reason" | head -c 600)"
    echo "Drill failed: $reason" >&2
    return 1
  fi
  write_record drill "$(now)	passed	-"
  echo "Drill passed: the private repository holds every note on this Mac."
}

waketime(){
  if [ -n "${MEMORY_BACKUP_WAKETIME:-}" ]; then printf '%s' "$MEMORY_BACKUP_WAKETIME"; return; fi
  sysctl -n kern.waketime 2>/dev/null | sed -n 's/.*sec = \([0-9]*\).*/\1/p'
}

# Records in claude-sync's stuck format: kind TAB count TAB first TAB sentence.
do_stuck_records(){
  local n when outcome reason ok wake held drill_when drill_outcome drill_reason
  n="$(now)"
  if ! is_set_up; then
    printf 'memory-backup-not-set-up\t-\t-\t%s\n' "the memory notes on this Mac are not backed up anywhere, so losing this Mac loses them. Make a private GitHub repository for them, then run: claude-sync memory-backup-setup <its clone url>"
    return 0
  fi
  if [ -s "$STATE/held" ]; then
    held="$(tr '\n' ' ' < "$STATE/held" | sed 's/ $//')"
    printf 'memory-backup-key-held\t%s\t-\t%s\n' "$(grep -c . "$STATE/held")" "the memory backup is holding back note(s) that look like they hold a password or key, so they are not backed up: $held. Take the secret out of each note (it belongs in 1Password), and the next backup within 5 minutes sends it."
  fi
  if [ -f "$STATE/last-run" ]; then
    IFS=$'\t' read -r when outcome reason < "$STATE/last-run" 2>/dev/null || true
    if [ "$outcome" = failed ] && ! { [ -s "$STATE/held" ] && case "$reason" in "held back "*) true ;; *) false ;; esac; }; then
      printf 'memory-backup-failed\t1\t%s\t%s\n' "${when:--}" "the last memory backup failed: ${reason:-it gave no reason}. It tries again every 5 minutes; to run it now: claude-sync memory-backup"
    fi
  fi
  ok="$(cat "$STATE/last-ok" 2>/dev/null)"
  case "$ok" in ''|*[!0-9]*) ok="$(stat -f %m "$CHECKOUT" 2>/dev/null || stat -c %Y "$CHECKOUT" 2>/dev/null)" ;; esac
  wake="$(waketime)"; case "$wake" in ''|*[!0-9]*) wake=0 ;; esac
  if [ -n "$ok" ] && [ $(( n - ok )) -ge "$OVERDUE" ] && [ $(( n - wake )) -ge "$WAKE_GRACE" ]; then
    printf 'memory-backup-overdue\t-\t%s\t%s\n' "$ok" "no memory backup has finished in $(( (n - ok) / 3600 )) hour(s) although it runs every 5 minutes, so notes written since are not backed up. Its output is in ~/.claude-sync.log; to run it now: claude-sync memory-backup"
  fi
  if [ -f "$STATE/drill" ]; then
    IFS=$'\t' read -r drill_when drill_outcome drill_reason < "$STATE/drill" 2>/dev/null || true
    if [ "$drill_outcome" = failed ]; then
      printf 'memory-drill-failed\t1\t%s\t%s\n' "${drill_when:--}" "the weekly memory restore drill failed, so the backup cannot be trusted to bring every note back: ${drill_reason:-it gave no reason}. To run it again: claude-sync memory-drill"
    elif case "$drill_when" in ''|*[!0-9]*) false ;; *) [ $(( n - drill_when )) -ge "$DRILL_OVERDUE" ] ;; esac; then
      printf 'memory-drill-overdue\t-\t%s\t%s\n' "$drill_when" "the weekly memory restore drill last ran more than 8 days ago. To run it now: claude-sync memory-drill"
    fi
  fi
  return 0
}

do_status(){
  if ! is_set_up; then echo "memory backup: not set up, so this Mac's memory notes are backed up nowhere. Set it up with: claude-sync memory-backup-setup <private repository url>"; return 0; fi
  local when outcome reason ok drill
  IFS=$'\t' read -r when outcome reason < "$STATE/last-run" 2>/dev/null || true
  ok="$(cat "$STATE/last-ok" 2>/dev/null)"
  drill="$(cut -f1,2 "$STATE/drill" 2>/dev/null | tr '\t' ' ')"
  echo "memory backup: to $(git --git-dir="$CHECKOUT" remote get-url origin 2>/dev/null), last pass ${outcome:-not run yet}${reason:+ ($reason)}, last confirmed $( [ -n "$ok" ] && echo "$(( ($(date +%s) - ok) / 60 )) minute(s) ago" || echo never ), drill ${drill:-not run yet}"
}

case "${1:-}" in
  setup)         do_setup "${2:-}" ;;
  backup)        do_backup ;;
  restore)       do_restore "${2:-}" ;;
  drill)         do_drill ;;
  stuck-records) do_stuck_records ;;
  status)        do_status ;;
  *) echo "usage: memory-backup.sh setup <url> | backup | restore <url> | drill | stuck-records | status" >&2; exit 2 ;;
esac
