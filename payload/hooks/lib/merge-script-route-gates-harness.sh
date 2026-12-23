#!/usr/bin/env bash
MSRG_LIB="${BASH_SOURCE[0]%/*}"; [ "$MSRG_LIB" != "${BASH_SOURCE[0]}" ] || MSRG_LIB=.; MSRG_LIB="$(cd "${MSRG_LIB:-/}" && pwd)"
cat > "$WORK/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view"*) printf '%s\n' '{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}' ;;
esac
EOF
chmod +x "$WORK/bin/gh"
export BRM_SLEEP=true BRM_READ_BUDGET_SECONDS=3600
json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.buffer.read().decode("utf-8", "replace")))'; }
gate() {
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$REPO")" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
gate_bare() {
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s}%s}' "$(json "$2")" "$3" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || holds "$1" "exit=2"; }
mkdir -p "$WORK/userhome"

. "$MSRG_LIB/settings-file.sh" || {
  echo "FAIL: $(basename "$0"): lib/settings-file.sh did not load, so the hooks block cannot be found. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
. "$MSRG_LIB/merge-gates.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-gates.sh did not load, so no merge gate can be listed. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
as_merge() { refused "$1" && { holds "$1" "script file" || holds "$1" "dev update registry"; }; }
