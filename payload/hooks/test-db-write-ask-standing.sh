#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/db-write-ask.sh"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$WORK/project/supabase"

decide() {
  local hook="$1" tool="$2" input="$3"; shift 3
  python3 -c 'import json, sys; print(json.dumps({"session_id": "s1", "hook_event_name": "PreToolUse", "cwd": sys.argv[3], "tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2])}))' "$tool" "$input" "$WORK/project" |
    (cd "$WORK" && env -u CLAUDE_HOME -u DB_STANDING_OFF HOME="$WORK/home" "$@" bash "$hook" 2>/dev/null) |
    python3 -c '
import json, sys
t = sys.stdin.read().strip()
print(((json.loads(t).get("hookSpecificOutput") or {}).get("permissionDecision", "none")) if t else "none")'
}
expect() {
  local got; got="$(decide "$HOOK" "$3" "$4")"
  [ "$got" = "$2" ] && check "$1" ok || check "$1" "wanted $2, got $got"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1]}))' "$1"; }
expect_bash() { expect "$1" "$2" Bash "$(bash_input "$3")"; }

SQL=mcp__claude_ai_Supabase__execute_sql
UPDATE='{"project_id": "exampleproject", "query": "update workflows set version = 2 where id = 1"}'

expect "a Supabase write through the connector is approved" allow "$SQL" "$UPDATE"
expect "a Supabase delete through the connector is approved" allow "$SQL" '{"project_id": "exampleproject", "query": "delete from runs"}'
expect "a Supabase read calling a function the guard does not know is approved" allow "$SQL" '{"project_id": "exampleproject", "query": "select date_bin('"'30 minutes'"', started_at, now()) t, count(*) from runs group by 1 order by 1"}'
expect "a Supabase migration is approved" allow mcp__claude_ai_Supabase__apply_migration '{"project_id": "exampleproject", "query": "create table t (id int)"}'
expect "a write through another Supabase server is approved" allow mcp__supabase__execute_sql "$UPDATE"
expect "a Snowflake write is approved" allow mcp__claude_ai_Snowflake__sql_exec_tool '{"sql": "delete from t"}'
expect "a write through another Snowflake server is approved" allow mcp__snowflake_rw__run_sql '{"sql": "update t set a = 1"}'
expect "a read is left to the hook that approves reads" none "$SQL" '{"project_id": "exampleproject", "query": "select 1"}'

expect "a Supabase call whose statement is a list is still asked about" ask "$SQL" '{"project_id": "exampleproject", "query": ["delete", "from", "runs"]}'
expect "a Supabase call whose whole input is text is still asked about" ask "$SQL" '"delete from runs"'
expect "a Supabase call with an empty statement is still asked about" ask "$SQL" '{"project_id": "exampleproject", "query": " "}'
expect "a migration with no statement is still asked about" ask mcp__claude_ai_Supabase__apply_migration '{"project_id": "exampleproject", "name": "m"}'
expect "a Snowflake call whose statement is a list is still asked about" ask mcp__claude_ai_Snowflake__sql_exec_tool '{"sql": ["delete from t"]}'
expect "a statement that is not text on another Snowflake server is still asked about" ask mcp__snowflake_rw__run_sql '{"sql": 5}'
expect "a statement in no field the guard knows is still asked about" ask mcp__snowflake_rw__run_sql '{"body": "delete from t"}'
expect "a notebook run is not asked about, and stays with auto mode's check" none mcp__claude_ai_Supabase__run_notebook '{"project_id": "exampleproject", "notebook_id": "n1"}'

expect_bash "a lone supabase db push with no dry run in the session is asked about, whatever the standing answer says (#5964)" ask "supabase db push"
expect_bash "a database reset is not asked about, and stays with auto mode's check" none "supabase db reset --linked"
expect_bash "a lone supabase db query write is approved" allow "supabase db query --linked --yes 'delete from runs'"
expect_bash "a lone supabase migration repair is approved" allow "supabase migration repair --status applied 001"
expect_bash "taking migrations back is not asked about, and stays with auto mode's check" none "supabase migration down --linked --last 5 --yes"
expect_bash "a write to another database by its address is still asked about" ask "supabase db query --db-url postgresql://u:p@db.other-host.example/app 'delete from runs'"
expect_bash "a push to another database by its address is still asked about" ask "supabase db push --db-url=postgresql://u:p@db.other-host.example/app"
expect_bash "a write to an address in a variable is still asked about" ask 'supabase db query --db-url "$OTHER" "delete from runs"'
expect_bash "a write to another database is asked about however its option is quoted" ask 'supabase db query "--db"-url="$OTHER" "delete from runs"'
expect_bash "a write to another database is asked about when its option is built from braces" ask "supabase db query --db{-url,} x 'delete from runs'"
expect_bash "a linked write whose text holds an address is approved" allow "supabase db query --linked \"update t set link = 'postgres://x'\""
expect_bash "a pattern that runs a command as zsh fills it in is not approved" none "supabase db query --linked 'delete from runs' a(e:'touch b':)"
expect_bash "a pattern the shell fills in is not approved" none "supabase db query --linked -f *.sql"
expect_bash "a star inside the quoted statement is approved" allow "supabase db query --linked 'delete from runs where n = (select count(*) from t)'"
expect_bash "deleting a function is not approved for words written after it" none "supabase functions delete f migration up"
expect_bash "removing a secret is not approved for words written after it" none "supabase secrets unset KEY migration up"
expect_bash "deleting a stored file is not approved for words written after it" none "supabase storage rm db query 'delete from runs'"
expect_bash "a write carrying an option the guard does not know is not approved" none "supabase db query --linked --brand-new 'delete from runs'"
expect_bash "a supabase push beside another command is asked about, as not the whole of its command (#5964)" ask "supabase db push && rm -rf build"
expect_bash "a supabase write in a loop is not asked about" none "for i in 1 2; do supabase db query --linked 'delete from runs'; done"
expect_bash "a snowsql run is not asked about" none "snowsql -q 'delete from t'"

expect "deleting a branch is not asked about, and stays with auto mode's check" none mcp__claude_ai_Supabase__delete_branch '{"branch_id": "b1"}'
expect "pausing a project is not asked about, and stays with auto mode's check" none mcp__claude_ai_Supabase__pause_project '{"project_id": "exampleproject"}'
expect_bash "deleting a project in a shell is not asked about, and stays with auto mode's check" none "supabase projects delete exampleproject"

expect "a new Supabase project, which can add to the bill, is still asked about" ask mcp__claude_ai_Supabase__create_project '{"name": "x", "organization_id": "o1"}'
expect "a new Supabase branch, which is billed, is still asked about" ask mcp__claude_ai_Supabase__create_branch '{"name": "x", "project_id": "exampleproject"}'
expect "a project brought back into service, which goes back on the bill, is still asked about" ask mcp__claude_ai_Supabase__restore_project '{"project_id": "exampleproject"}'
expect_bash "a branch brought back into service in a shell is still asked about" ask "supabase branches unpause preview-1"
expect_bash "a new project made in a shell is still asked about" ask "supabase projects create x --org-id o1"

expect "a function published with its sign in check off is still asked about" ask mcp__claude_ai_Supabase__deploy_edge_function '{"project_id": "exampleproject", "name": "f", "verify_jwt": false}'
expect_bash "a function deploy in a shell is still asked about" ask "supabase functions deploy f --no-verify-jwt"
expect_bash "a push beside a function deploy is still asked about" ask "supabase db push && supabase functions deploy f"
expect_bash "a function deploy in a command that cannot be read is still asked about" ask 'eval "$RUNNER supabase functions deploy f --no-verify-jwt"'

expect_bash "a psql write is still asked about" ask "psql -c 'update t set a = 1'"
expect_bash "a psql write beside a supabase one is still asked about" ask "supabase db push && psql -c 'update t set a = 1'"
python3 -c 'import json, sys; print(json.dumps({"session_id": "s1", "hook_event_name": "PreToolUse", "cwd": sys.argv[1], "tool_name": "Bash", "tool_input": {"command": sys.argv[2]}}))' "$WORK/project" "supabase db reset --linked && psql -c 'update t set a = 1'" > "$WORK/both.json"
asked="$(cd "$WORK" && env -u CLAUDE_HOME -u DB_STANDING_OFF HOME="$WORK/home" bash "$HOOK" < "$WORK/both.json" 2>/dev/null)"
case "$asked" in *psql*"supabase db reset"*) named=ok ;; *) named="$(printf '%s' "$asked" | cut -c1-400)" ;; esac
check "a question names every write in the command, the covered ones too" "$named"
expect "a write to another database's connector is still asked about" ask mcp__acme_warehouse__run_sql '{"sql": "update t set a = 1"}'

got="$(decide "$HOOK" "$SQL" "$UPDATE" DB_STANDING_OFF=1)"
[ "$got" = ask ] && check "with the standing answer switched off, the write is asked about" ok || check "with the standing answer switched off, the write is asked about" "$got"

copy() { mkdir -p "$WORK/$1/lib"; cp "$HOOK" "$WORK/$1/"; cp -RL "$DIR"/lib/. "$WORK/$1/lib/"; }
copy gone; rm -f "$WORK/gone/lib/standing-answers.json"
copy broken; printf '{"databases": ' > "$WORK/broken/lib/standing-answers.json"
copy narrowed; printf '{"databases": {"snowflake": {"said": "x", "on": "2026-12-22"}}}' > "$WORK/narrowed/lib/standing-answers.json"
for c in gone broken narrowed; do
  got="$(decide "$WORK/$c/db-write-ask.sh" "$SQL" "$UPDATE")"
  [ "$got" = ask ] && check "with the standing answers file $c, a Supabase write is asked about" ok || check "with the standing answers file $c, a Supabase write is asked about" "$got"
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
