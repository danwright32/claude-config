#!/usr/bin/env bash
#
# lib/project-list.sh: the one reader of the Projects section of CLAUDE.md (claude-config#2112).
#
# Sourced by check-project-list.sh, which checks the list, and lib/write-project-list-local.sh,
# which writes a Mac's own projects.local.txt from an earlier version of that section. Both have to
# agree on what a machine's block is and what an entry is, or the writer would hand the check a
# file it reads differently, so the rules live here once.
#
# The shape it reads:
#   ## Projects
#   On <hostname> (any name a person calls it):
#   - `<path>`: anything
#   - A sentence naming projects.local.txt, which says this machine's entries are kept in that
#     Mac's own file rather than here. One such sentence in the section holds the import,
#     @projects.local.txt, which loads each Mac's own file from beside the CLAUDE.md.
#
# A machine's entries move to that file when they must not appear in the public CLAUDE.md, as the
# work MacBook's did (#2112). The import sits INSIDE a sentence on purpose: Claude Code loads an
# inline import, and skips one whose file is missing without a word (both measured headless on
# 2026-11-04), while claude-sync refuses a pull whose line start import is missing
# (verify_rule_imports). A Mac whose block names no such file has none, by design.
#
# The local file's own shape: a line "Mac: <short hostname>" saying which Mac it lists, then
# entries written as the section's are. Prose around them is for people.

# The local file's name, beside the CLAUDE.md it belongs to. *.local.txt is a shape the sync
# already keeps on the Mac that wrote it (LOCAL_FILE_GLOBS in claude-sync, and .gitignore).
PL_LOCAL_NAME="projects.local.txt"

# The start of the line by which a Mac's own file says which Mac it lists, "Mac: <short hostname>"
# (claude-config#4852). Each Mac keeps a file of this name, and lib/work-names.py reads its entries
# as work names only where the line names the work MacBook, by a reader of its own (list_mac). The
# case "both readers of the Mac line say ..." in test-write-project-list-local.sh hands both the
# same lists and holds them to one answer for each shape it lists, and names the shapes it leaves
# out because the two differ on them.
PL_MAC_KEY="Mac:"

# stdin: a Mac's own list. stdout: the Mac its "Mac:" line says it lists.
# Status 0 with the name. Status 1 with nothing where no line says. Status 2 with nothing where the
# lines there do not name one Mac: two that differ, or one holding no name or more than one word.
# The same line twice names one Mac.
pl_list_mac() {
  local line value found="" bad=0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$PL_MAC_KEY"*) ;; *) continue ;; esac
    value="${line#"$PL_MAC_KEY"}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    case "$value" in ''|*[[:space:]]*) bad=1; continue ;; esac
    if [ -z "$found" ]; then found="$value"; elif [ "$found" != "$value" ]; then bad=1; fi
  done
  [ "$bad" -eq 0 ] || return 2
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# Adds the line naming <host> above everything <file> holds, for a list that has no such line. The
# new copy is written beside the file and moved over it only once its entries are seen to be the
# ones the file held and its line reads back as <host>, so a run cut short, or two at once, leaves
# either the old list or the new one whole. Fails, with the file as it was, where that cannot be done.
pl_add_mac_line() { # <file> <host>
  local f="$1" host="$2" dir tmp before
  [ -f "$f" ] && [ -n "$host" ] || return 1
  case "$f" in */*) dir="${f%/*}" ;; *) dir=. ;; esac
  tmp="${dir:-/}/.${f##*/}.naming.$$"
  before="$(pl_entry_lines < "$f")" || return 1
  # Copied first so the new file keeps the old one's permissions, then written whole.
  if ! cp -p "$f" "$tmp" 2>/dev/null \
    || ! { printf '%s %s\n' "$PL_MAC_KEY" "$host" && cat "$f"; } > "$tmp" 2>/dev/null \
    || [ "$(pl_entry_lines < "$tmp")" != "$before" ] \
    || [ "$(pl_list_mac < "$tmp")" != "$host" ] \
    || ! mv "$tmp" "$f" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    return 1
  fi
  return 0
}

# stdin: a CLAUDE.md. stdout: the lines of its Projects section, heading excluded.
pl_section() {
  awk '/^## Projects[[:space:]]*$/ {inside=1; next} /^## / {inside=0} inside {print}'
}

# A block heading's hostname: the first word after "On ", any trailing colon dropped. The rest of
# the heading, like "(personal MacBook)", is for people. Prints nothing for a line that is not one.
pl_heading_host() { # <line>
  case "$1" in
    "On "*:) ;;
    *) return 0 ;;
  esac
  local h="${1#On }"
  h="${h%:}"
  h="${h%% *}"
  printf '%s' "$h"
}

# stdin: a Projects section. stdout: how many machine blocks it names.
pl_block_count() {
  local line n=0
  while IFS= read -r line; do
    [ -n "$(pl_heading_host "$line")" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}

# stdin: a Projects section. stdout: the lines of <host>'s block, its heading excluded.
pl_block() { # <host>
  local line h current=""
  while IFS= read -r line; do
    h="$(pl_heading_host "$line")"
    if [ -n "$h" ]; then current="$h"; continue; fi
    [ "$current" = "$1" ] && printf '%s\n' "$line"
  done
  return 0
}

# stdin: lines. stdout: the entry lines among them, whole. An entry is a list item whose path is
# in backticks; anything else is prose.
pl_entry_lines() {
  local line p
  while IFS= read -r line; do
    case "$line" in
      '- `'*) ;;
      *) continue ;;
    esac
    p="${line#- \`}"; p="${p%%\`*}"
    [ -n "$p" ] && printf '%s\n' "$line"
  done
  return 0
}

# stdin: lines. stdout: the path of each entry, one per line.
pl_entry_paths() {
  local line p lines
  lines="$(pl_entry_lines)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    p="${line#- \`}"; p="${p%%\`*}"
    printf '%s\n' "$p"
  done <<EOF
$lines
EOF
  return 0
}

# stdin: a machine's block. True when it says its entries are kept in the local file: a sentence
# naming it, with the import or without. One inline import anywhere in the section loads each Mac's
# own file, since Claude Code resolves it beside the CLAUDE.md, so a block need not repeat it; the
# check asks pl_imports_local of the section for that. An entry line is never a sentence naming it.
pl_names_local_file() {
  local line
  while IFS= read -r line; do
    case "$line" in
      '- `'*) continue ;;
      *[![:space:]]*[[:space:]]"$PL_LOCAL_NAME"*|*[![:space:]]*[[:space:]]"@$PL_LOCAL_NAME"*) return 0 ;;
    esac
  done
  return 1
}

# stdin: lines. True when one imports the local file inside a sentence, the only form claude-sync
# lets be missing; a line start import is refused by the sync wherever the file is absent.
pl_imports_local() {
  local line
  while IFS= read -r line; do
    case "$line" in
      *[![:space:]]*" @$PL_LOCAL_NAME"|*[![:space:]]*" @$PL_LOCAL_NAME"[[:space:]]*) return 0 ;;
    esac
  done
  return 1
}
