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
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export DB_APPLY_PICKER_CHECK_SECONDS="$HANG_S"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$HOOK" ] || [ ! -f "$DIR/lib/sql-deletes-data.py" ]; then
  echo "FAIL: db-write-ask.sh or lib/sql-deletes-data.py is not beside this suite at $DIR"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
HOME_A="$WORK/home"
PROJ="$WORK/proj"
MIGS="$PROJ/supabase/migrations"
mkdir -p "$HOME_A" "$MIGS" "$PROJ/supabase/.temp"
printf 'exampleprojectref000' > "$PROJ/supabase/.temp/project-ref"
printf 'create table a (id int);\n' > "$MIGS/001_first.sql"
printf 'alter table a add column note text;\n' > "$MIGS/002_note.sql"
printf 'alter table a drop column note;\n' > "$MIGS/003_drop.sql"
printf 'do $$ begin execute format(%s, 1); end $$;\n' "'select %s'" > "$MIGS/004_dynamic.sql"

talk() {
  python3 - "$@" <<'PY'
import datetime, json, sys
path, cwd, at, command = sys.argv[1:5]
names = sys.argv[5:]
t = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=float(at), milliseconds=1)
stamp = t.isoformat(timespec="milliseconds").replace("+00:00", "Z")
out = ["DRY RUN: migrations will *not* be pushed to the database.", "Would push these migrations:"]
out += [" \u2022 " + n for n in names]
out += [json.dumps({"upToDate": not names, "dryRun": True, "migrations": names, "seeds": [], "roles": [],
                    "message": "Finished supabase db push."}, separators=(",", ":"))]
lines = [
    {"type": "user", "sessionId": "s1", "message": {"role": "user", "content": "push"}},
    {"type": "assistant", "sessionId": "s1", "timestamp": stamp, "cwd": cwd, "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_dry1", "name": "Bash", "input": {"command": command, "description": "d"}}]}},
    {"type": "user", "sessionId": "s1", "timestamp": stamp, "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_dry1", "content": "\n".join(out), "is_error": False}]}},
]
with open(path, "w") as f:
    for l in lines:
        f.write(json.dumps(l) + "\n")
PY
}
decide() {
  local hook="$1" tool="$2" input="$3" transcript="$4"; shift 4
  python3 -c 'import json, sys; print(json.dumps({"session_id": "s1", "transcript_path": sys.argv[4], "hook_event_name": "PreToolUse", "cwd": sys.argv[3], "tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2])}))' "$tool" "$input" "$PROJ" "$transcript" |
    (cd "$WORK" && env -u CLAUDE_HOME -u DB_STANDING_OFF HOME="$HOME_A" "$@" bash "$hook" 2>/dev/null) |
    python3 -c '
import json, sys
t = sys.stdin.read().strip()
h = (json.loads(t).get("hookSpecificOutput") or {}) if t else {}
print(h.get("permissionDecision", "none") + "|" + h.get("permissionDecisionReason", ""))'
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1]}))' "$1"; }
expect() {
  local label="$1" want="$2" got; shift 2
  got="$(decide "${HOOK_UNDER_TEST:-$HOOK}" "$@")"
  # shellcheck disable=SC2254
  case "$got" in $want) check "$label" ok ;; *) check "$label" "wanted $want, got ${got:0:600}" ;; esac
}
sends() { expect "$1" "$2" Bash "$(bash_input "${4:-supabase db push}")" "$3"; }

NONE_T="$WORK/none.jsonl"
printf '{"type": "user", "sessionId": "s1", "message": {"role": "user", "content": "hi"}}\n' > "$NONE_T"
T="$WORK/t.jsonl"
DRY='supabase db push --dry-run'

talk "$T" "$PROJ" 0 "$DRY" 001_first.sql 002_note.sql
sends "a lone push whose files delete nothing is allowed, naming them" 'allow|*001_first.sql*002_note.sql*delete nothing*5964*' "$T"
sends "the same push with --linked and --yes is allowed" 'allow|*' "$T" "supabase db push --linked --yes"
talk "$T" "$PROJ" 0 "$DRY"
sends "a lone push whose dry run found nothing to push is allowed" 'allow|*nothing to push*' "$T"
talk "$T" "$PROJ" 0 "$DRY" 002_note.sql 003_drop.sql
sends "a lone push of a file that drops a column is asked about, naming the file and the statement" 'ask|*003_drop.sql deletes data*alter table a drop column note*' "$T"
talk "$T" "$PROJ" 0 "$DRY" 004_dynamic.sql
sends "a lone push of a file that cannot be told is asked about, naming it" 'ask|*004_dynamic.sql cannot be told*' "$T"
sends "a lone push with no dry run in the session is asked about, saying to run one" 'ask|*no dry run*supabase db push --dry-run*' "$NONE_T"
talk "$T" "$PROJ" 3600 "$DRY" 001_first.sql
sends "a lone push whose dry run is stamped ahead of this clock is asked about, saying to run one" 'ask|*later than this clock*supabase db push --dry-run*' "$T"
talk "$T" "$PROJ" -600 "$DRY" 001_first.sql
sends "a lone push after its dry run went stale is asked about" 'ask|*001_first.sql*after the dry run*' "$T"
talk "$T" "$PROJ" 0 "$DRY" 001_first.sql
sends "a push beside another command is asked about, as not the whole of its command" 'ask|*not the whole of its command*' "$T" "supabase db push && rm -rf build"
sends "a push that includes the seed is asked about" 'ask|*--include-seed*' "$T" "supabase db push --include-seed"
sends "a push to the database on this Mac stays with auto mode's check" 'none|' "$T" "supabase db push --local"
sends "a push to the database on this Mac whose output is piped on stays with auto mode's check too" 'none|' "$T" "supabase db push --local 2>&1 | tail -5"
sends "a push to the linked database whose output is piped on is asked about, as not the whole of its command" 'ask|*not the whole of its command*' "$T" "supabase db push 2>&1 | tail -5"
sends "a push to the database on this Mac beside a git add that names the migrations folder stays with auto mode's check" 'none|' "$T" "supabase db push --local && git add supabase/migrations"
sends "and so does one after supabase start and before an echo that names the CLI" 'none|' "$T" "supabase start && supabase db push --local && echo \"supabase done\""
sends "and so does one through pnpx, as through npx" 'none|' "$T" "pnpx supabase db push --local"
sends "a push through pnpx to the linked database is asked about, as through npx" 'ask|*not the whole of its command*a program that starts*' "$T" "pnpx supabase db push"
sends "a push to the database on this Mac beside a program that is handed a client's command line is asked about" 'ask|*not the whole of its command*' "$T" "python3 -c 'import os; os.system(\"supabase db push --linked\")' && supabase db push --local"
sends "and so is one beside an echo that a function in the command has replaced" 'ask|*not the whole of its command*' "$T" 'echo() { "$@"; }; echo supabase db push --linked && supabase db push --local'
sends "and one beside an unknown command and an echo that names the CLI" 'ask|*not the whole of its command*' "$T" "make deploy && echo supabase && supabase db push --local"
sends "and one with a setting in front of it, beside a cd that names the CLI" 'ask|*not the whole of its command*' "$T" "cd supabase && SUPABASE_DB_URL=postgres://h/d supabase db push --local"
sends "and one beside a git diff that writes a file" 'ask|*not the whole of its command*' "$T" "git diff --output=.husky/pre-commit supabase && git commit -m x && supabase db push --local"
sends "and one beside an echo that writes its words into a file" 'ask|*not the whole of its command*' "$T" "echo \"supabase db push --linked\" > .git/hooks/pre-commit && git commit -m x && supabase db push --local"
says_not() {
  local label="$1" phrase="$2" got
  got="$(decide "${HOOK_UNDER_TEST:-$HOOK}" Bash "$(bash_input "$4")" "$3")"
  case "$got" in *"$phrase"*) check "$label" "it says: ${got:0:500}" ;; ask*) check "$label" ok ;; *) check "$label" "wanted a question, got ${got:0:300}" ;; esac
}
sends "a lone push run by a path to the CLI is asked about, naming the path and the CLI by its name alone" 'ask|*./node_modules/.bin/supabase*by its name alone*' "$T" "./node_modules/.bin/supabase db push"
says_not "and the question does not call it part of a longer command" "not the whole" "$T" "./node_modules/.bin/supabase db push"
sends "a lone push whose --workdir starts with ~ is asked about, naming the value and a way without the flag" 'ask|*--workdir (~/app)*cd to that folder*with no --workdir*' "$T" "supabase db push --workdir ~/app"
says_not "and that question does not call it part of a longer command either" "not the whole" "$T" "supabase db push --workdir ~/app"
sends "a push started through npx is asked about as not the whole of its command, which names a program that starts it" 'ask|*not the whole of its command*a program that starts*' "$T" "npx supabase db push"
sends "a dry run is not asked about" 'none|' "$NONE_T" "$DRY"

sends "a lone supabase db query delete is still approved by the standing answer" 'allow|*' "$NONE_T" "supabase db query --linked --yes 'delete from runs'"
sends "a lone supabase migration repair is still approved by the standing answer" 'allow|*' "$NONE_T" "supabase migration repair --status applied 001"
sends "a psql write is still asked about" 'ask|*' "$NONE_T" "psql -c 'update t set a = 1'"
expect "a delete through the connector is still approved by the standing answer" 'allow|*' mcp__claude_ai_Supabase__execute_sql '{"project_id": "exampleproject", "query": "delete from runs"}' "$NONE_T"
expect "a migration through the connector that drops a table is still approved by the standing answer" 'allow|*' mcp__claude_ai_Supabase__apply_migration '{"project_id": "exampleproject", "name": "m", "query": "drop table runs"}' "$NONE_T"

talk "$T" "$PROJ" 0 "$DRY" 001_first.sql
BARE="$WORK/bare"
mkdir -p "$BARE"
cp "$HOOK" "$BARE/db-write-ask.sh"
cp -RL "$DIR/lib" "$BARE/lib"
rm -f "$BARE/lib/sql-deletes-data.py"
HOOK_UNDER_TEST="$BARE/db-write-ask.sh" sends "with the reader of deletes missing, a clean push is asked about, naming the missing file" 'ask|*lib/sql-deletes-data.py could not be loaded*' "$T"
printf 'raise RuntimeError("broken")\n' > "$BARE/lib/sql-deletes-data.py"
HOOK_UNDER_TEST="$BARE/db-write-ask.sh" sends "with the reader of deletes broken, a clean push is asked about" 'ask|*lib/sql-deletes-data.py could not be loaded*' "$T"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$BARE/lib" sql-deletes-data.py >/dev/null 2>&1 \
  || check "the reader of deletes was put back" "lib/install-hook-libs.py failed"
HOOK_UNDER_TEST="$BARE/db-write-ask.sh" sends "with the reader put back, the same push is allowed (the control)" 'allow|*' "$T"

. "$DIR/lib/no-python-path.sh"
NOPY="$WORK/nopy/bin"
npp_build_bin "$NOPY"
if npp_reaches_python3 "$NOPY"; then
  check "the bare directory reaches no python3" "it found one, so nothing below measures its absence"
else
  got="$(python3 -c 'import json, sys; print(json.dumps({"session_id": "s1", "transcript_path": sys.argv[2], "hook_event_name": "PreToolUse", "cwd": sys.argv[1], "tool_name": "Bash", "tool_input": {"command": "supabase db push"}}))' "$PROJ" "$T" |
    (cd "$WORK" && env -u CLAUDE_HOME -u DB_STANDING_OFF HOME="$HOME_A" PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>/dev/null))"
  case "$got" in *'"permissionDecision": "ask"'*|*'"permissionDecision":"ask"'*) check "with no python3, a clean push is asked about" ok ;; *) check "with no python3, a clean push is asked about" "got: ${got:0:300}" ;; esac
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
