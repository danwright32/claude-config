#!/usr/bin/env bash
set -uo pipefail

TREE="${1:-}"
[ -n "$TREE" ] || { echo "usage: sealed-design-pages.sh <commit or tree>, with the paths on its input" >&2; exit 2; }

LIB_DIR="${BASH_SOURCE[0]%/*}"; [ "$LIB_DIR" != "${BASH_SOURCE[0]}" ] || LIB_DIR=.
CHECK="$LIB_DIR/../../skills/design-rounds/design_file.py"
[ -f "$CHECK" ] || exit 0

DESIGN_RECORD='^[Dd][Oo][Cc][Ss]/[Dd][Ee][Ss][Ii][Gg][Nn]/[^/].*\.[Hh][Tt][Mm][Ll]?$'
while IFS= read -r path; do
  [[ "$path" =~ $DESIGN_RECORD ]] && [[ "/$path/" != */../* ]] || continue
  answer="$(git cat-file blob "$TREE:$path" 2>/dev/null | python3 -I "$CHECK" --sealed 2>/dev/null)" || continue
  [ "$answer" != sealed ] || printf '%s\n' "$path"
done
exit 0
