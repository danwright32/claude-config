#!/bin/bash
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE_REF="${1:-}"
NEW_HOOKS="${2:-$REPO/payload/hooks}"
ONLY="${3:-}"
if [ -z "$BASE_REF" ]; then
  echo "usage: tools/merge-gate-diff.sh <base ref> [hooks folder to compare, default payload/hooks] [case label to run alone]" >&2
  exit 2
fi
T="$(mktemp -d "${TMPDIR:-/tmp}/merge-gate-diff.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/base" "$T/home" "$T/repo"
git -C "$REPO" archive "$BASE_REF" payload | tar -x -C "$T/base" || { echo "could not export $BASE_REF" >&2; exit 2; }
BASE_HOOKS="$T/base/payload/hooks"

GATES=()
while IFS= read -r g; do
  [ -f "$NEW_HOOKS/$g" ] && grep -q 'lib/merge-target.sh' "$NEW_HOOKS/$g" && GATES+=("$g")
done < <(jq -r '.hooks.PreToolUse[] | select(.matcher as $m | "Bash" | test("^(" + $m + ")$")) | .hooks[] | select(has("if") | not) | .command | sub(".*/"; "")' "$REPO/payload/settings.hooks.json" | awk '!seen[$0]++')
[ "${#GATES[@]}" -gt 0 ] || { echo "no merge gate found among the hooks registered for Bash" >&2; exit 2; }

M="gh pr me""rge"
P="git pu""sh"
LONG=""
for i in $(seq 1 300); do LONG+="echo line $i"$'\n'; done
git -C "$T/repo" init -q
printf '%s\n' '#!/bin/bash' "$M 7 --squash" > "$T/repo/ship.sh"
printf '%s\n' '#!/bin/bash' 'echo kept' > "$T/repo/kept.sh"
printf '%s' "alias echo='sh -c'"$'\n'"${LONG}echo $M 7"$'\n' > "$T/repo/long-alias.sh"
printf '%s' "echo() { \"\$@\"; }"$'\n'"${LONG}echo $M 7"$'\n' > "$T/repo/long-func.sh"
printf '%s' "${LONG}echo $M 7"$'\n' > "$T/repo/long-plain.sh"
printf '%s' "${LONG}printf '%s\\n' $M 7"$'\n'"printf() { \"\$@\"; }"$'\n'"printf $M 8"$'\n' > "$T/repo/long-printf.sh"

CASES="$T/cases"
{
  printf '%s\t%s\n' opening-check "PR_OPENING_CHECK_DEADLINE_SECONDS=4800 bash @HOOKS@/lib/pr-opening-check.sh --dir $REPO --base main > $T/out.txt 2>&1; echo \"exit=\$?\""
  printf '%s\t%s\n' drafts-suite "bash @HOOKS@/test-slack-drafts-only-gate.sh > $T/out.txt 2>&1; echo \"exit=\$?\""
  printf '%s\t%s\n' merge-when-ready "bash @HOOKS@/lib/merge-when-ready.sh 4321 --repo octo/widget --squash"
  printf '%s\t%s\n' git-status "git status --short"
  printf '%s\t%s\n' plain-merge "$M 7 --squash"
  printf '%s\t%s\n' echo-function "echo() { \"\$@\"; }; echo $M 7"
  printf '%s\t%s\n' echo-alias "alias echo='sh -c'; echo $M 7"
  printf '%s\t%s\n' echo-bare "echo $M 7"
  printf '%s\t%s\n' printf-bare "printf '%s\\n' $M 7"
  printf '%s\t%s\n' printf-path "/usr/bin/printf '%s\\n' $M 7"
  printf '%s\t%s\n' variable-twice "X=echo; X=arch; \$X $P origin HEAD:main"
  printf '%s\t%s\n' arch "arch -arm64 $M 7"
  printf '%s\t%s\n' op-run "op run -- $M 7"
  printf '%s\t%s\n' function-runs-args "g() { \"\$@\"; }; g $M 7 --squash"
  printf '%s\t%s\n' tool-in-folder "./tool $M 7"
  printf '%s\t%s\n' script-merges "bash ship.sh"
  printf '%s\t%s\n' script-kept "bash kept.sh"
  printf '%s\t%s\n' long-alias "bash long-alias.sh"
  printf '%s\t%s\n' long-func "bash long-func.sh"
  printf '%s\t%s\n' long-plain "bash long-plain.sh"
  printf '%s\t%s\n' long-printf "bash long-printf.sh"
} > "$CASES"

run_gate() {
  local hooks="$1" gate="$2" cmd="${3//@HOOKS@/$1}" out="$4"
  jq -n --arg c "$cmd" --arg d "$T/repo" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, session_id: "merge-gate-diff"}' > "$T/in.json"
  ( cd "$T/repo" && env HOOK_TIME_OFF=1 HOME="$T/home" bash "$hooks/$gate" < "$T/in.json" > "$out.stdout" 2> "$out.stderr" ); echo "$?" > "$out.rc"
  sed -i '' -e "s#$BASE_HOOKS#<hooks>#g" -e "s#$NEW_HOOKS#<hooks>#g" "$out.stdout" "$out.stderr"
}

compared=0; differ=0; refused=0
while IFS=$'\t' read -r label cmd; do
  [ -z "$ONLY" ] || [ "$ONLY" = "$label" ] || continue
  for g in "${GATES[@]}"; do
    run_gate "$BASE_HOOKS" "$g" "$cmd" "$T/b"
    run_gate "$NEW_HOOKS" "$g" "$cmd" "$T/n"
    compared=$((compared + 1))
    if [ "$(cat "$T/b.rc")" != 0 ] || grep -q '"permissionDecision" *: *"deny"\|"decision" *: *"block"' "$T/b.stdout"; then refused=$((refused + 1)); fi
    if cmp -s "$T/b.rc" "$T/n.rc" && cmp -s "$T/b.stdout" "$T/n.stdout" && cmp -s "$T/b.stderr" "$T/n.stderr"; then
      printf 'same\t%s\t%s\texit %s\n' "$label" "$g" "$(cat "$T/b.rc")"
    else
      differ=$((differ + 1))
      printf 'DIFFERENT\t%s\t%s\texit %s against %s\n' "$label" "$g" "$(cat "$T/b.rc")" "$(cat "$T/n.rc")"
      diff "$T/b.stdout" "$T/n.stdout" | head -6
      diff "$T/b.stderr" "$T/n.stderr" | head -6
    fi
  done
done < "$CASES"
printf 'compared %d gate runs (%d gates), %d refused on the base, %d different\n' "$compared" "${#GATES[@]}" "$refused" "$differ"
[ "$compared" -gt 0 ] && [ "$differ" = 0 ]
