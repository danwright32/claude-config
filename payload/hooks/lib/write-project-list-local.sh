#!/usr/bin/env bash
#
# lib/write-project-list-local.sh: write this Mac's own projects.local.txt from the last version
# of payload/CLAUDE.md that still listed this Mac's projects (claude-config#2112).
#
# The work MacBook's projects are work repositories, and the synced CLAUDE.md is public, so they
# left it for a file kept on that Mac only, which the sync never carries. The pull that delivers
# the new CLAUDE.md replaces that Mac's copy, so the list it held is gone from the file it used to
# be read from. It is not gone: every version of payload/CLAUDE.md is in the sync clone's history.
# This takes it from there, so nothing has to be typed out again by hand and nothing is lost in
# between (L5). Each Mac keeps such a file, the personal MacBook too, so that no session reads the
# other Mac's projects.
#
# The file's first line says which Mac it lists, "Mac: <short hostname>" (claude-config#4852).
# lib/work-names.py reads a list's entries as work names only where that line names the work
# MacBook, so the personal MacBook's own projects, the repository its posts go to among them, are
# never taken for work names. A file already there that has no such line gets it, above everything
# it held and with nothing else changed.
#
# A Mac whose projects the public CLAUDE.md lists today keeps no file of its own, so it is refused
# there and nothing is written.
#
# Which version: the NEWEST commit touching payload/CLAUDE.md whose block for this host still has
# entries. The newest commit outright is the one that removed them, so it would yield nothing.
#
# It never writes over the entries of a file that is already there: a file this Mac holds is that
# Mac's own record, possibly edited since, and the run is safe to repeat (it says so and exits 0).
# It writes to a temporary name and moves it into place, so a run cut short leaves no half written
# list for the check to read as complete. What it prints is counts, paths and a commit, never the
# entries: on the work MacBook they are work repository names, and this output lands in session
# transcripts.
#
# Run:  bash ~/.claude/hooks/lib/write-project-list-local.sh
#
# Exit 0 = written, or already there and left alone but for the line naming its Mac.
# Exit 2 = the repository to read history from is not a git repository here.
# Exit 3 = no version of payload/CLAUDE.md in that history lists any project for this host, so
#          there is nothing to write, and no empty file is written in its place.
# Exit 4 = the file could not be written, or the line naming its Mac could not be added to one
#          already there, which is left whole.
# Exit 5 = the public CLAUDE.md lists this Mac's projects today, so it keeps no list of its own.
# Exit 6 = the file already there says it lists another Mac's projects, or its lines do not name
#          one Mac. It is left exactly as it is.
# Exit 7 = the file already there cannot be read, so whose list it is could not be told. It is
#          left exactly as it is.
#
# Environment:
#   PROJECT_LIST_HOST        write for this machine instead of the real hostname
#   PROJECT_LIST_LOCAL_FILE  write here instead of ~/.claude/projects.local.txt
#   PROJECT_LIST_REPO        read history from here instead of ~/claude-config-sync

set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac
DIR="$(cd "${DIR:-/}" && pwd)"
if ! . "$DIR/project-list.sh" 2>/dev/null; then
  echo "write-project-list-local: $DIR/project-list.sh is missing, so the list could not be read." >&2
  exit 2
fi

if ! . "$DIR/this-mac.sh" 2>/dev/null; then
  echo "write-project-list-local: $DIR/this-mac.sh is missing, so which Mac this is could not be read." >&2
  exit 2
fi
HOST="$(this_mac_name ${PROJECT_LIST_HOST:+"$PROJECT_LIST_HOST"})"
OUT="${PROJECT_LIST_LOCAL_FILE:-${CLAUDE_HOME:-$HOME/.claude}/$PL_LOCAL_NAME}"
REPO="${PROJECT_LIST_REPO:-$HOME/claude-config-sync}"

if [ -z "$HOST" ]; then
  echo "write-project-list-local: this machine has no readable hostname, so which block of the list to take could not be decided." >&2
  exit 2
fi

if [ -e "$OUT" ]; then
  # A file that cannot be opened answers a read as one with no line would, so it is asked first.
  if [ ! -r "$OUT" ]; then
    echo "write-project-list-local: $OUT is already there and cannot be read, so whose list it is could not be told and it was left exactly as it is. Nothing was written. Let this user read it with: chmod u+r \"$OUT\"" >&2
    exit 7
  fi
  list_mac="$(pl_list_mac < "$OUT" 2>/dev/null)"; mac_rc=$?
  case "$mac_rc" in
    0)
      if [ "$list_mac" != "$HOST" ]; then
        echo "write-project-list-local: $OUT is already there and says it lists the projects of $list_mac, not of $HOST, so it was left exactly as it is. If its entries are this Mac's projects, change that line to \"$PL_MAC_KEY $HOST\"; if they are another Mac's, move the file away and run this again." >&2
        exit 6
      fi
      echo "write-project-list-local: $OUT is already there, so it was left exactly as it is. Nothing was written."
      exit 0 ;;
    1)
      if ! pl_add_mac_line "$OUT" "$HOST"; then
        echo "write-project-list-local: $OUT is already there and does not say which Mac it lists, and the line \"$PL_MAC_KEY $HOST\" could not be added to it (the file or its folder could not be written). It was left exactly as it is." >&2
        exit 4
      fi
      n="$(pl_entry_lines < "$OUT" | grep -c '^- `')"
      echo "write-project-list-local: $OUT is already there and did not say which Mac it lists, so the line \"$PL_MAC_KEY $HOST\" was added above everything it held. Its $n entries are unchanged."
      exit 0 ;;
    *)
      echo "write-project-list-local: $OUT is already there and its \"$PL_MAC_KEY\" lines do not name one Mac, so it was left exactly as it is. Keep one such line: \"$PL_MAC_KEY $HOST\" where its entries are this Mac's projects." >&2
      exit 6 ;;
  esac
fi

if ! git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  echo "write-project-list-local: $REPO is not a git repository on this Mac, so there is no history to take the list from. Nothing was written." >&2
  exit 2
fi

# A Mac the public CLAUDE.md lists projects for today reads them from that file, so a list of its
# own would be a second copy, and one the work name guard has no business reading.
public_n="$(git -C "$REPO" show HEAD:payload/CLAUDE.md 2>/dev/null | pl_section | pl_block "$HOST" | pl_entry_lines | grep -c '^- `')"
if [ "${public_n:-0}" -gt 0 ]; then
  echo "write-project-list-local: the public CLAUDE.md in $REPO lists $public_n project(s) under $HOST itself, so this Mac keeps no list of its own. Nothing was written." >&2
  exit 5
fi

found_sha=""
found_lines=""
shas="$(git -C "$REPO" log --format=%H HEAD -- payload/CLAUDE.md 2>/dev/null)"
while IFS= read -r sha; do
  [ -n "$sha" ] || continue
  lines="$(git -C "$REPO" show "$sha:payload/CLAUDE.md" 2>/dev/null | pl_section | pl_block "$HOST" | pl_entry_lines)"
  case "$lines" in
    *[![:space:]]*) found_sha="$sha"; found_lines="$lines"; break ;;
  esac
done <<EOF
$shas
EOF

if [ -z "$found_sha" ]; then
  echo "write-project-list-local: no version of payload/CLAUDE.md in $REPO lists a project under $HOST, so there is nothing to write. Nothing was written." >&2
  exit 3
fi

short="$(git -C "$REPO" rev-parse --short "$found_sha" 2>/dev/null)"
n="$(printf '%s\n' "$found_lines" | grep -c '^- `')"

case "$OUT" in */*) out_dir="${OUT%/*}" ;; *) out_dir=. ;; esac
tmp="$out_dir/.$PL_LOCAL_NAME.writing.$$"
if ! mkdir -p "${out_dir:-/}" 2>/dev/null \
  || ! printf '%s\n' \
    "$PL_MAC_KEY $HOST" \
    "The projects on the Mac named above, kept in that Mac's own file so that no session on another Mac" \
    "reads them (claude-config#2112). The sync never carries this file, and hooks/check-project-list.sh" \
    "checks each entry is here. Written $(date '+%Y-%m-%d') from commit $short." \
    "" \
    "$found_lines" > "$tmp" 2>/dev/null \
  || ! mv "$tmp" "$OUT" 2>/dev/null; then
  rm -f "$tmp" 2>/dev/null
  echo "write-project-list-local: $OUT could not be written. Nothing was left in its place." >&2
  exit 4
fi

echo "write-project-list-local: wrote $n entries for $HOST to $OUT, taken from commit $short, the last version of payload/CLAUDE.md that listed them."
exit 0
