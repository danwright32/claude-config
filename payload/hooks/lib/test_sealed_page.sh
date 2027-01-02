#!/usr/bin/env bash
_SEALED_PAGE_LIB="${BASH_SOURCE[0]%/*}"; [ "$_SEALED_PAGE_LIB" != "${BASH_SOURCE[0]}" ] || _SEALED_PAGE_LIB=.
_SEALED_PAGE_SKILL="$(cd "${_SEALED_PAGE_LIB:-/}/../../skills/design-rounds" && pwd)"

seal_page(){
  python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import design_file
page = "<html><body><p>" + sys.argv[2] + "</p>\n" + "<p>filler of a captured page</p>\n" * int(sys.argv[3]) \
  + "<script type=\"application/json\" id=\"decision-map\">{\"decisions\": []}</script>\n" \
  + "<script type=\"application/json\" id=\"design-frames\">{\"frames\": []}</script>\n" \
  + "<script>try { load() } catch (e) { return [] }</script></body></html>\n"
sys.stdout.write(design_file.seal(page))' "$_SEALED_PAGE_SKILL" "$1" "${2:-0}"
}
