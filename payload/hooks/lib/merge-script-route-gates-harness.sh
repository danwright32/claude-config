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
json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
gate() {  # $1 = the gate's file, $2 = command ; prints its output, then a line with its exit code
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$REPO")" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
gate_bare() {  # $1 = the gate's file, $2 = command, $3 = what the payload holds for cwd, or nothing
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s}%s}' "$(json "$2")" "$3" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || holds "$1" "exit=2"; }
mkdir -p "$WORK/userhome"

# Listed from the hooks block, never by hand (L96): every hook on Bash that asks the reader whether
# the command merges.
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
# The changelog gate asks for this Mac's dev update registry before it asks which pull request a
# merge names, and the scratch home holds none, so its refusal of a merge is the registry's. It is
# a refusal only a merge reaches, as the script that merges nothing shows on the row after.
as_merge() { refused "$1" && { holds "$1" "script file" || holds "$1" "dev update registry"; }; }
