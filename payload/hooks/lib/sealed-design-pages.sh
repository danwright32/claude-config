#!/usr/bin/env bash
set -uo pipefail

TREE="${1:-}"
[ -n "$TREE" ] || { echo "usage: sealed-design-pages.sh <commit or tree> [<the folder of an open reading of the commits, from pg_open>], with the paths on its input" >&2; exit 2; }

LIB_DIR="${BASH_SOURCE[0]%/*}"; [ "$LIB_DIR" != "${BASH_SOURCE[0]}" ] || LIB_DIR=.
CHECK="$LIB_DIR/../../skills/design-rounds/design_file.py"
[ -f "$CHECK" ] || exit 0

page_of() { git cat-file blob "$TREE:$1"; }
if [ "$#" -ge 2 ]; then
  READING="$2"
  . "$LIB_DIR/push-git.sh" 2>/dev/null
  declare -F pg_ask >/dev/null || exit 0
  page_of() { pg_ask "$READING" cat-file blob "$TREE:$1"; }
fi

DESIGN_RECORD='^[Dd][Oo][Cc][Ss]/[Dd][Ee][Ss][Ii][Gg][Nn]/[^/].*\.[Hh][Tt][Mm][Ll]?$'
while IFS= read -r path; do
  [[ "$path" =~ $DESIGN_RECORD ]] && [[ "/$path/" != */../* ]] || continue
  answer="$(page_of "$path" 2>/dev/null | python3 -I "$CHECK" --sealed 2>/dev/null)" || continue
  [ "$answer" != sealed ] || printf '%s\n' "$path"
done
exit 0
