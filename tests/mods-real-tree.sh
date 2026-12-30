#!/bin/bash
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "mods-real-tree.sh is sourced by the real tree parts (tests/test-mods.sh and its siblings), never run on its own." >&2
  exit 2
fi
MODS_REAL_TREE_PARTS=7
REAL_BIN="${MODS_CLAUDE:-$(command -v claude 2>/dev/null || true)}"
[ -n "$REAL_BIN" ] || { [ -x "$HOME/.local/bin/claude" ] && REAL_BIN="$HOME/.local/bin/claude"; }

mods_real_tree_part(){
  local part="$1" parts="$2" names=() n dealt out code real_note opening routes_note round=""
  local real_env=(env)
  if [ "$REAL_KEPT_SET" = set ]; then real_env+=(CHECK_MODS_FAILURE_OUTPUT="$REAL_KEPT"); else real_env+=(-u CHECK_MODS_FAILURE_OUTPUT); fi
  if [ "$REAL_LAST_SET" = set ]; then real_env+=(CHECK_MODS_LAST_PASSED="$REAL_LAST"); else real_env+=(-u CHECK_MODS_LAST_PASSED); fi
  [ -z "${MODS_CLAUDE:-}" ] || real_env+=(CHECK_MODS_REQUIRE_CLAUDE=1)
  if [ "$part" != 1 ] || [ "${CHECK_MODS_REQUIRE_ROUTES:-}" != 1 ]; then
    real_env+=(CHECK_MODS_REQUIRE_ROUTES= CHECK_MODS_PUBLISHED=off)
  fi
  if [ ! -d "$ROOT/payload/mods" ]; then
    echo "SUITE-PART-UNMEASURED the real mods, because payload/mods does not exist yet (no Mac has sent a mod), so there is nothing to check"
    return 0
  fi
  dealt="$(mods_real_part_names "$part" "$parts")"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    names+=("$n")
  done <<EOF
$dealt
EOF
  if [ "${#names[@]}" -eq 0 ] || [ "${names[0]#SUITE-PART-UNMEASURED }" != "${names[0]}" ]; then
    if [ "${#names[@]}" -gt 0 ]; then echo "${names[0]}"; else check "the real mods of part $part of $parts were dealt" "the deal could not be made (the reason is above)"; fi
    return 0
  fi
  if [ -n "${CLAUDE_SUITE_RUN_ID:-}" ]; then
    round="mods-real-tree.$(printf '%s' "$CLAUDE_SUITE_RUN_ID" | tr -c 'A-Za-z0-9._-' '_').of$parts"
    round="${round#.}"
    real_env+=(CHECK_MODS_ROUND="$round")
  fi
  out="$("${real_env[@]}" CLAUDE_BIN="${REAL_BIN:-$TMPROOT/no-such-claude}" bash "$CHECK" "$ROOT/payload/mods" "${names[@]}" 2>&1)"; code=$?
  real_note="$(printf '%s\n' "$out" | sed -n 's/^check-mods: \(Claude Code changed since the mods last passed .*\)$/\1/p' | head -n 1)"
  [ -z "$real_note" ] || [ "$part" != 1 ] || echo "SUITE-NOTE $real_note"
  opening="$(printf '%s\n' "$out" | sed -n 's/^check-mods: \(TIMED OUT: .*\)$/\1/p' | head -n 1)"
  opening="${opening:-$real_note}"
  routes_note="$(printf '%s\n' "$out" | sed -n 's/^check-mods: UNMEASURED: \(no security default route was found .*\)$/\1/p' | head -n 1)"
  [ -z "$routes_note" ] || [ "$part" != 1 ] \
    || echo "SUITE-PART-UNMEASURED the events Claude Code's built-in security default bypasses, against tools/check-mods.sh's lists: $routes_note"
  if [ "$code" -eq 3 ]; then
    echo "SUITE-PART-UNMEASURED the real mods of part $part of $parts against Claude Code's own checks, because there is no claude command on this machine"
    if [ -x "$ROOT/tools/typescript/node_modules/.bin/tsc" ]; then
      printf '%s\n' "$out" | grep -q "^check-mods: ${#names[@]} of ${#names[@]} mods type checked against" \
        && check "but every real mod's types were checked, with no claude" ok \
        || check "but every real mod's types were checked, with no claude" "$out"
    fi
  elif [ "$code" -eq 4 ]; then
    echo "SUITE-PART-UNMEASURED the real mods of part $part of $parts against Claude Code's own checks, because Claude Code has hooks modules switched off on this machine. check-mods said: $(printf '%s\n' "$out" | grep UNMEASURED | sed 's/^check-mods: //' | tr '\n' ' ')"
  else
    [ "$code" -eq 0 ] && check "every mod of part $part of $parts in payload/mods passes Claude Code's own checks" ok \
      || check "every mod of part $part of $parts in payload/mods passes Claude Code's own checks" "${opening:+$opening }exit=$code out=$out"
  fi
}
