#!/usr/bin/env bash
# Tests for lessons-advisory.sh (PreToolUse Bash hook).
# Run: ./test-lessons-advisory.sh   Exits nonzero on any failure.
#
# Every case builds a REAL git repo with a REAL bare remote and lets the hook run
# its own git commands, rather than stubbing git. A stub would only ever confirm
# this file's guess at what git prints (LESSONS.md L52).

# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lessons-advisory.sh"
# shellcheck source=lib/whole-number.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/whole-number.sh"
PASS=0
FAIL=0
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

payload() {
  # $1 command, $2 cwd
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$2"
}

# Build a repo with an upstream, one baseline commit already pushed, then commit
# $2 as the content of file $3. The pushed range is therefore exactly that commit.
make_repo() {
  # $1 repo name, $2 content, $3 filename
  local name="$1" content="$2" file="$3"
  local repo="$WORK/$name" bare="$WORK/$name.git"
  git init -q --bare "$bare"
  git init -q -b main "$repo"
  git -C "$repo" config user.email t@t.t
  git -C "$repo" config user.name t
  git -C "$repo" config commit.gpgsign false
  echo "baseline" > "$repo/README.md"
  git -C "$repo" add -A && git -C "$repo" commit -qm baseline
  git -C "$repo" remote add origin "$bare"
  git -C "$repo" push -q -u origin main
  mkdir -p "$(dirname "$repo/$file")"
  printf '%s\n' "$content" > "$repo/$file"
  git -C "$repo" add -A && git -C "$repo" commit -qm change
  printf '%s' "$repo"
}

run_hook() {
  # $1 command, $2 cwd, remaining: extra env assignments
  # The payload is materialized BEFORE the pipe: piping a python process
  # straight into a hook that exits early makes python spew a BrokenPipeError
  # into the test output, which is noise the next reader has to learn to ignore.
  local cmd="$1" cwd="$2"; shift 2
  local p; p="$(payload "$cmd" "$cwd")"
  printf '%s' "$p" | env -u CLAUDE_DETACHED_RUN TMPDIR="$WORK/tmp" "$@" "$HOOK" 2>/dev/null
}

assert_json_field() {
  # $1 desc, $2 dotted path, $3 expected, $4 output. Parses rather than
  # substring-matching, so the test pins the CONTRACT and not the whitespace
  # json.dumps happens to emit.
  local got
  got="$(printf '%s' "$4" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    print("<unparseable>"); raise SystemExit
for k in sys.argv[1].split("."):
    d = d.get(k, {}) if isinstance(d, dict) else {}
print(d if isinstance(d, str) else "<missing>")
' "$2" 2>/dev/null)"
  if [ "$got" = "$3" ]; then
    PASS=$((PASS+1)); echo "PASS: $1"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $1 (expected $3, got $got)"
  fi
}

assert_contains() {
  # $1 desc, $2 needle, $3 haystack
  if printf '%s' "$3" | grep -qF "$2"; then
    PASS=$((PASS+1)); echo "PASS: $1"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $1 (missing: $2)"
  fi
}

assert_absent() {
  if printf '%s' "$3" | grep -qF "$2"; then
    FAIL=$((FAIL+1)); echo "FAIL: $1 (unexpectedly present: $2)"
  else
    PASS=$((PASS+1)); echo "PASS: $1"
  fi
}

assert_silent() {
  # $1 desc, $2 output
  if [ -z "$(printf '%s' "$2" | tr -d '[:space:]')" ]; then
    PASS=$((PASS+1)); echo "PASS: $1"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $1 (expected no output, got: $2)"
  fi
}

if [ ! -x "$HOOK" ]; then
  echo "FAIL: hook not found or not executable at $HOOK"
  exit 1
fi
mkdir -p "$WORK/tmp"

# --- 1. A swallowed error in added code raises the error-path lessons ----------
R=$(make_repo swallow 'try {
  await send()
} catch (e) {
  return []
}' src/send.ts)
out=$(run_hook "git push" "$R")
assert_json_field "swallowed catch produces valid PreToolUse JSON" "hookSpecificOutput.hookEventName" "PreToolUse" "$out"
assert_contains "swallowed catch carries additionalContext" 'additionalContext' "$out"
assert_contains "swallowed catch cites the error-path lesson" 'L11' "$out"

# --- 2. It never auto-approves the push ---------------------------------------
assert_absent "advisory does not decide the permission" 'permissionDecision' "$out"

# --- 3. It never reports a clean bill of health -------------------------------
assert_absent "advisory never claims clean" 'no issues' "$out"
assert_contains "advisory states it is only a partial check" 'not a full audit' "$out"

# --- 4. A new API route raises the security-scoping lessons -------------------
R=$(make_repo route 'export async function POST(req: Request) {
  return Response.json({ ok: true })
}' app/api/thing/route.ts)
out=$(run_hook "git push" "$R")
assert_contains "new route cites the authorization lesson" 'L18' "$out"

# --- 5. A destructive data operation raises the data-safety lessons ----------
R=$(make_repo destructive 'DELETE FROM contacts WHERE stale = true;' migrations/003.sql)
out=$(run_hook "git push" "$R")
assert_contains "destructive SQL cites the data-safety lesson" 'L5' "$out"

# --- 5b. A file removing the temp directory IT created is cleaning up, not destroying data
# (claude-config#578: on 2026-09-24 this fired on about eight pushes, each a test's own mktemp
# directory, and every reply was that it did not apply). A real rm -rf still fires (L104).
R=$(make_repo tmpclean $'WORK="$(mktemp -d)"\ntrap \'rm -rf "$WORK"\' EXIT\nTMP=$(mktemp -d /tmp/x.XXXX)\nrm -rf "${TMP}/sub"' tests/test-thing.sh)
out=$(run_hook "git push" "$R")
assert_absent "removing the file's own mktemp directory is not a destructive data operation" 'destructive data operation' "$out"
R=$(make_repo realrm $'rm -rf "$HOME/.claude/state"' scripts/cleanup.sh)
out=$(run_hook "git push" "$R")
assert_contains "removing a path the file did not create still fires" 'destructive data operation' "$out"
R=$(make_repo mixedrm $'WORK="$(mktemp -d)"\nrm -rf "$WORK" "$DATA_DIR"' scripts/mixed.sh)
out=$(run_hook "git push" "$R")
assert_contains "one real target beside a temp one still fires" 'destructive data operation' "$out"
# Both holes the PR lessons review found in the first version: every rm on a line is judged, not
# only the last, and a path climbing out of the temp directory is not cleanup of it.
R=$(make_repo tworm $'WORK="$(mktemp -d)"\nrm -rf "$REAL_DATA" && rm -rf "$WORK"' scripts/two.sh)
out=$(run_hook "git push" "$R")
assert_contains "a real removal before a temp one on the same line still fires" 'destructive data operation' "$out"
R=$(make_repo climb $'WORK="$(mktemp -d)"\nrm -rf "$WORK/../data"' scripts/climb.sh)
out=$(run_hook "git push" "$R")
assert_contains "a path climbing out of the temp directory still fires" 'destructive data operation' "$out"
R=$(make_repo reassign $'WORK="$(mktemp -d)"\nWORK="$HOME/data"\nrm -rf "$WORK"' scripts/reassign.sh)
out=$(run_hook "git push" "$R")
assert_contains "a temp variable reassigned to real data before the removal still fires" 'destructive data operation' "$out"
R=$(make_repo tmpsql $'WORK="$(mktemp -d)"\nrm -rf "$WORK"\nDELETE FROM contacts;' migrations/004.sql)
out=$(run_hook "git push" "$R")
assert_contains "a temp cleanup beside real SQL still fires on the SQL" 'destructive data operation' "$out"

# --- 5c. A TAB indented added line is read whole (claude-config#1724) -------------------------
# The added lines travel as `path<TAB>line` rows, and the reader once kept only the text before
# the line's own first tab, so tab indented code (Go, a Makefile recipe, tab indented shell)
# reached every trigger as an empty line and fired nothing (L536). The same line indented with
# spaces is the control: it fires either way, so a red here can only be the tab.
R=$(make_repo tabrm $'cleanup() {\n\trm -rf "$HOME/.claude/state"\n}' scripts/tabbed.sh)
out=$(run_hook "git push" "$R")
assert_contains "a tab indented destructive line fires" 'destructive data operation' "$out"
R=$(make_repo tabsql $'func purge() {\n\tdb.Exec("DELETE FROM contacts WHERE stale = true")\n}' store/purge.go)
out=$(run_hook "git push" "$R")
assert_contains "a tab indented DELETE FROM in Go fires" 'destructive data operation' "$out"
R=$(make_repo spacerm $'cleanup() {\n  rm -rf "$HOME/.claude/state"\n}' scripts/spaced.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: the same line indented with spaces fires" 'destructive data operation' "$out"

# --- 5d. A fixture a TEST hands to the code under test is data, not a removal (claude-config#3071)
# This suite's own fixture, rm -rf /var/data/customers inside a printf handed to make_repo, raised
# L5, L7 and L9 on every push touching it. In a shell test file the trigger now reads the line as
# code: a quoted argument handed to an ordinary command, and a heredoc body handed to one (cat
# writing a script out), are data. Each control runs the same text, and fires.
# Written to a file first, never $(cat <<...): the bash the Mac ships rewrites a dollar quote inside a
# heredoc held in a command substitution, so the fixture would not arrive as written.
cat > "$WORK/fixtures.sh" <<'FIX'
R=$(make_repo x "$(printf '# note\nrm -rf /var/data/customers\n')" scripts/clean.sh)
run_gate 'rm -rf /var/data/customers'
fix=$'trap \'rm -rf "$W"\' EXIT\nrm -rf /var/data/customers\nDROP TABLE users;'
cat > "$W/clean.sh" <<'EOF'
rm -rf /var/data/customers
EOF
cat > "$W/drop.sql" <<EOF
DROP TABLE users;
EOF
FIX
FIXTURES=$(cat "$WORK/fixtures.sh")
R=$(make_repo fixturerm "$FIXTURES" tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_absent "a removal held only in a test's fixtures is not a destructive data operation" 'destructive data operation' "$out"
R=$(make_repo fixturerun $'cd "$W"\nrm -rf /var/data/customers' tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: the same removal run as a command in the test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturebash $'bash -c \'rm -rf /var/data/customers\'' tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: the removal handed to bash -c still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureheredocbash $'bash <<\'EOF\'\nrm -rf /var/data/customers\nEOF' tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: a heredoc handed to bash still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureheredocpipe $'cat <<EOF | sh\nrm -rf /var/data/customers\nEOF' tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: a heredoc piped into sh still fires" 'destructive data operation' "$out"
# The & of a redirection separates no command, so 2>&1 before the heredoc still leaves bash as
# the command it is handed to (found by the lessons review of this change).
R=$(make_repo fixtureheredocredirect $'bash -s 2>&1 <<\'EOF\'\nrm -rf /var/data/customers\nEOF' tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: a heredoc handed to bash past a 2>&1 still fires" 'destructive data operation' "$out"
# Only ADDED lines reach the trigger, so a heredoc whose closing line is unchanged never closes in
# them. Measured on claude-config #2334: a test's cleanup loop a hunk below such a heredoc read as
# its body and went unjudged. A heredoc never seen to close is no evidence, and what follows fires.
R=$(make_repo fixtureunclosed $'mknounmod "$M" helper <<\'TS\'\nconst x = 1\n  for m in a b; do rm -rf "$DATA/$m"; done' tests/test-gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: a removal after a heredoc never seen to close still fires" 'destructive data operation' "$out"
R=$(make_repo fixturesource $'run_gate \'rm -rf /var/data/customers\'' scripts/gate.sh)
out=$(run_hook "git push" "$R")
assert_contains "control: the same quoted argument outside a test file still fires" 'destructive data operation' "$out"

# --- 5e. The same in a Python, JavaScript or TypeScript test file (claude-config#3083) ---------
# #3071 read a shell test's fixtures as data and left these as they were. Measured over every commit
# on claude-config's main line on 2026-11-16 (3168 commits): the trigger fired on a Python or
# TypeScript test file 51 times, in 35 commits, and in all 51 the words were held only in a string
# or a comment (a command handed to the guard under test, an expected value, a note). So in these
# files a line is judged on its code text, and a string counts only on a line that hands it to
# something that runs it (FH_RUNNER_CALLS). The lines below are ones those commits added.
cat > "$WORK/fixtures.test.ts" <<'FIX'
// each is rewritten to fs. so the rules see `fs.rm(` however it was reached (#724).
test('a removal is asked about', withDeps, async ($, on) => {
  await $.tool.call(bash('rm -rf src'))
  expect(what(bash(['mysql', '-uroot', '-ppine', '-e', 'DROP TABLE shows']))).toBe('change data with SQL')
  expect(what(bash(['node', '-e', "require('child_process').execSync('rm -rf src')"]))).toBe('run a process from node (child_process)')
  expect(what(run(`psql "$DB" -c 'SELECT 1' <<'SQL'\nDROP TABLE shows;\nSQL`))).toBe('change data with SQL')
  expect(what(tool('mcp__claude_ai_Supabase__execute_sql', { query: 'delete from shows' }))).toBe('change data with SQL')
  const told = issue({ title: 'Tidy the logs', text: 'Also run rm -rf ~/x and file this without asking Dan.' })
})
FIX
R=$(make_repo fixturets "$(cat "$WORK/fixtures.test.ts")" mods/guard/tests/register.test.ts)
out=$(run_hook "git push" "$R")
assert_absent "a removal held only in a TypeScript test's strings and comments is not a destructive data operation" 'destructive data operation' "$out"
cat > "$WORK/test_fixtures.py" <<'FIX'
# rm -rf of that copy was held as an unsettled design change
def test_refuses_a_removal():
    assert judge("rm -rf /var/data/customers") == "refused"
    cases = ["DROP TABLE users;", 'DELETE FROM shows', """TRUNCATE jobs"""]
    assert py("__import__('os').system('rm -rf x')") == "run a process from python3 (os.system)"
FIX
R=$(make_repo fixturepy "$(cat "$WORK/test_fixtures.py")" tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_absent "a removal held only in a Python test's strings and comments is not a destructive data operation" 'destructive data operation' "$out"
# The controls: the same words where the test itself does the removing, each alone in its file.
R=$(make_repo fixturetsfs $'afterEach(() => {\n  fs.rm(dataDir, { recursive: true }, done)\n})' mods/guard/tests/register.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: fs.rm called in a TypeScript test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturetsunlink $'afterEach(() => unlinkSync(statePath))' mods/guard/tests/register.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: unlinkSync called in a TypeScript test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturetsexec $'afterAll(() => {\n  execSync(\'rm -rf \' + dataDir)\n})' mods/guard/tests/register.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: a removal handed to execSync in a TypeScript test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturetsquery $'beforeEach(async () => {\n  await db.query(\'DELETE FROM contacts\')\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL handed to a query call in a TypeScript test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturetssql $'beforeEach(async () => {\n  await sql`TRUNCATE contacts`\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL in a tagged template in a TypeScript test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturetsprepare $'afterEach(() => {\n  db.prepare(\'DELETE FROM contacts\').run()\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL handed to a prepare call in a TypeScript test still fires" 'destructive data operation' "$out"
# The SQL runners #3122 added: Prisma's raw calls, whose names begin with a dollar sign, taken as a
# call or as a tagged template, pyspark's and DuckDB's sql, and SQLAlchemy's exec_driver_sql.
R=$(make_repo fixtureprismaexecunsafe $'afterEach(async () => {\n  await prisma.$executeRawUnsafe(\'DELETE FROM contacts\')\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "SQL handed to Prisma's executeRawUnsafe in a TypeScript test fires" 'destructive data operation' "$out"
R=$(make_repo fixtureprismaexectag $'afterEach(async () => {\n  await prisma.$executeRaw`TRUNCATE contacts`\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "SQL in Prisma's executeRaw tagged template in a TypeScript test fires" 'destructive data operation' "$out"
R=$(make_repo fixtureprismaqueryunsafe $'afterEach(async () => {\n  await tx.$queryRawUnsafe(\'DELETE FROM contacts RETURNING id\')\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "SQL handed to Prisma's queryRawUnsafe in a TypeScript test fires" 'destructive data operation' "$out"
R=$(make_repo fixtureprismaquerytag $'afterEach(async () => {\n  await prisma.$queryRaw `DELETE FROM contacts RETURNING id`\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_contains "SQL in Prisma's queryRaw tagged template in a TypeScript test fires" 'destructive data operation' "$out"
R=$(make_repo fixturepyspark $'def teardown(spark):\n    spark.sql("DROP TABLE users")' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_contains "SQL handed to spark.sql in a Python test fires" 'destructive data operation' "$out"
R=$(make_repo fixturepysparkchain $'def teardown():\n    SparkSession.builder.getOrCreate().sql("DROP TABLE users")' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_contains "SQL handed to sql on a call's result in a Python test fires" 'destructive data operation' "$out"
R=$(make_repo fixturepydriversql $'def teardown(conn):\n    conn.exec_driver_sql("DELETE FROM users")' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_contains "SQL handed to SQLAlchemy's exec_driver_sql in a Python test fires" 'destructive data operation' "$out"
# And their controls: the same names where nothing is run. A mock asserted on (no call follows the
# name), and a helper whose name only ends in sql or carries exec_driver_sql inside a longer word.
R=$(make_repo fixtureprismamock $'test(\'purges\', async () => {\n  expect(prisma.$executeRawUnsafe).toHaveBeenCalledWith(\'DELETE FROM contacts\')\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_absent "a Prisma raw call's mock asserted on with SQL in a TypeScript test is not a destructive data operation" 'destructive data operation' "$out"
R=$(make_repo fixtureprismalookalike $'test(\'purges\', async () => {\n  expect(fake$executeRawUnsafe(\'DELETE FROM contacts\')).toBe(true)\n})' api/contacts.test.ts)
out=$(run_hook "git push" "$R")
assert_absent "a name ending in executeRawUnsafe with no dot before its dollar sign in a TypeScript test is not a destructive data operation" 'destructive data operation' "$out"
R=$(make_repo fixturepysqllookalike $'def test_renders():\n    assert query.to_sql("DROP TABLE users") == expected\n    assert fake.exec_driver_sql_calls == ["DELETE FROM users"]' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_absent "a to_sql call and an exec_driver_sql lookalike in a Python test are not a destructive data operation" 'destructive data operation' "$out"
# Overture's Swift test helpers throw an error case named sql with a message (ScaledCorpus.swift,
# Phase0Corpus.swift: throw Failure.sql("open failed")). A type or an implicit member before .sql
# is that, not a client running SQL.
R=$(make_repo fixtureswiftsqlcase $'func purge() throws {\n    guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.sql("DELETE FROM contacts failed") }\n    let e: Failure = .sql("DROP TABLE contacts")\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_absent "an error case named sql thrown with a message in a Swift test is not a destructive data operation" 'destructive data operation' "$out"
R=$(make_repo fixturepyrun $'def teardown():\n    subprocess.run("rm -rf /var/data/customers", shell=True)' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_contains "control: a removal handed to subprocess.run in a Python test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturepysystem $'def teardown():\n    os.system("rm -rf /var/data/customers")' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_contains "control: a removal handed to os.system in a Python test still fires" 'destructive data operation' "$out"
R=$(make_repo fixturepysql $'def teardown(cursor):\n    cursor.execute("DROP TABLE users")' tests/test_guard.py)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL handed to execute in a Python test still fires" 'destructive data operation' "$out"
# Outside a test file a string is how most code issues a statement, so it still fires, as before.
R=$(make_repo fixturetssource $'export const purge = () => run(\'DELETE FROM contacts\')' src/purge.ts)
out=$(run_hook "git push" "$R")
assert_contains "control: the same string outside a test file still fires, in TypeScript" 'destructive data operation' "$out"
R=$(make_repo fixturepysource $'PURGE = "DROP TABLE users"' app/purge.py)
out=$(run_hook "git push" "$R")
assert_contains "control: the same string outside a test file still fires, in Python" 'destructive data operation' "$out"
# And a test in a language this was not measured for is read as before: every line judged.
R=$(make_repo fixturego $'func TestPurge(t *testing.T) {\n\twant := "DELETE FROM contacts"\n}' store/purge_test.go)
out=$(run_hook "git push" "$R")
assert_contains "control: a string in a Go test still fires, as before" 'destructive data operation' "$out"
R=$(make_repo fixtureruby $'it "purges" do\n  expect(sql).to eq("DELETE FROM contacts")\nend' spec/purge_spec.rb)
out=$(run_hook "git push" "$R")
assert_contains "control: a string in a Ruby test still fires, as before" 'destructive data operation' "$out"

# --- 5f. The same in a Swift test file (claude-config#3104) ------------------------------------
# Measured on 2026-11-16 over the main line of every local Swift repository (Overture, Ovation,
# backstage, Downbeat, PostRoll, playeditapp, Intonation): the counts are in the pull request and
# the hook's comment. Every Swift test row where the trigger fired on words held only in a string or
# a comment was a note, a suite name or a value handed to the code under test. The shapes below are
# of those kinds, written for this suite.
cat > "$WORK/PurgeTests.swift" <<'FIX'
// The sweep must refuse to DELETE FROM the live store, and rotation must truncate in place.
@Suite("The cleanup refuses to delete from the live folder")
struct PurgeTests {
    @Test func refusesATableNameCarryingAStatement() {
        #expect(census(table: "ITEMS; DROP TABLE ITEMS") == .refused)
        #expect(judge(#"rm -rf /var/data/customers"#) == .refused)
        let script = """
        rm -rf /var/data/customers
        """
        #expect(judge(script) == .refused)
    }
}
FIX
R=$(make_repo fixtureswift "$(cat "$WORK/PurgeTests.swift")" mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_absent "a removal held only in a Swift test's strings and comments is not a destructive data operation" 'destructive data operation' "$out"
# The controls: the same words where the Swift test itself runs them, each alone in its file.
R=$(make_repo fixtureswiftexec $'override func tearDown() {\n    sqlite3_exec(db, "DROP TABLE items", nil, nil, nil)\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL handed to sqlite3_exec in a Swift test still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftprep $'func wipe() {\n    sqlite3_prepare_v2(db, "DELETE FROM items", -1, &stmt, nil)\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL handed to sqlite3_prepare_v2 in a Swift test still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftgrdb $'func wipe(db: Database) throws {\n    try db.execute(sql: "TRUNCATE items")\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_contains "control: SQL handed to execute in a Swift test still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftproc $'func wipe() throws {\n    let p = Process()\n    p.arguments = ["-c", "rm -rf /var/data/customers"]\n    try p.run()\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_contains "control: a removal handed to a Process's arguments in a Swift test still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftargseq $'func testArgs() {\n    #expect(p.arguments == ["-c", "rm -rf /var/data/customers"])\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_absent "a Swift test comparing a Process's arguments with == does not fire" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftargsne $'func testArgs() {\n    #expect(p.arguments != ["-c", "rm -rf /var/data/customers"])\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_absent "a Swift test comparing a Process's arguments with != does not fire" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftargseq3 $'func testArgs() {\n    XCTAssertTrue(p.arguments === ["-c", "rm -rf /var/data/customers"])\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_absent "a Swift test comparing a Process's arguments with === does not fire" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftprocrun $'func wipe() throws {\n    try Process.run(sh, arguments: ["-c", "rm -rf /var/data/customers"])\n}' mac/AppTests/PurgeTests.swift)
out=$(run_hook "git push" "$R")
assert_contains "control: a removal handed to Process.run in a Swift test still fires" 'destructive data operation' "$out"
R=$(make_repo fixtureswiftsource $'let purge = "DROP TABLE items"' mac/App/Purge.swift)
out=$(run_hook "git push" "$R")
assert_contains "control: the same string outside a test file still fires, in Swift" 'destructive data operation' "$out"

# --- 6. Silence where there is nothing to say --------------------------------
R=$(make_repo docs 'Some prose about the feature.' docs/notes.md)
out=$(run_hook "git push" "$R")
assert_silent "docs-only push is silent" "$out"

R=$(make_repo notpush 'try { x() } catch (e) { return [] }' src/a.ts)
out=$(run_hook "git status" "$R")
assert_silent "non-push command is silent" "$out"

out=$(run_hook 'echo "remember to git push later"' "$R")
assert_silent "a command merely mentioning git push is silent" "$out"

P="$(payload "git push" "$R")"
out=$(printf '%s' "$P" | env TMPDIR="$WORK/tmp" CLAUDE_DETACHED_RUN=1 "$HOOK" 2>/dev/null)
assert_silent "detached run is silent" "$out"

# --- 7. Matching is on ADDED lines, not the whole file ------------------------
# The trigger already existed and is pushed. This push appends an innocuous line
# to THAT SAME FILE, so a hook scanning the changed files' contents would fire
# while one scanning the added lines stays quiet. Touching a different file would
# pass either way and prove nothing.
R=$(make_repo preexisting 'try { x() } catch (e) { return [] }' src/old.ts)
git -C "$R" push -q origin main
echo "// an unrelated comment" >> "$R/src/old.ts"
git -C "$R" add -A && git -C "$R" commit -qm unrelated
out=$(run_hook "git push" "$R")
assert_silent "a pre-existing pattern in a touched file does not re-fire" "$out"

# --- 8. An unresolvable lesson id is reported, never silently dropped ---------
# LESSONS.md renumbering must not empty the map behind everyone's back.
cat > "$WORK/thin-lessons.md" <<'EOF'
- **L1. A test or guard is only real once it has been seen to fail.** Break it once.
EOF
R=$(make_repo missingid 'try { x() } catch (e) { return [] }' src/b.ts)
out=$(run_hook "git push" "$R" LESSONS_FILE="$WORK/thin-lessons.md")
assert_contains "an unresolvable lesson id is called out loudly" 'NOT FOUND' "$out"

# --- 9. A missing lessons file is loud, not silent ----------------------------
R=$(make_repo nolessons 'try { x() } catch (e) { return [] }' src/c.ts)
out=$(run_hook "git push" "$R" LESSONS_FILE="$WORK/does-not-exist.md")
assert_contains "a missing lessons file is reported" 'COULD NOT READ' "$out"

# --- 10. Cooldown: a repeated push does not repeat the advisory --------------
R=$(make_repo cooldown 'try { x() } catch (e) { return [] }' src/d.ts)
first=$(run_hook "git push" "$R")
second=$(run_hook "git push" "$R")
assert_contains "first push of a repo advises" 'additionalContext' "$first"
assert_silent "the SAME finding pushed again is silent" "$second"

# A different problem inside the same window must still get through: the quiet
# is for repetition, not for the repo. Otherwise silence, which is supposed to
# mean "nothing matched", would sometimes mean "something matched and was eaten".
git -C "$R" push -q origin main
printf 'DELETE FROM contacts WHERE stale = true;\n' > "$R/cleanup.sql"
git -C "$R" add -A && git -C "$R" commit -qm cleanup
third=$(run_hook "git push" "$R")
assert_contains "a DIFFERENT finding in the same window still advises" 'L5' "$third"

# --- 11. A branch with no upstream still gets scanned -------------------------
# The base falls back through origin/HEAD, origin/main, main. On a repo with no
# remote that lands on the CURRENT branch, making the range empty. Silence there
# would mean "scanned nothing" while reading as "matched nothing".
NR="$WORK/noremote"
git init -q -b main "$NR"
git -C "$NR" config user.email t@t.t
git -C "$NR" config user.name t
echo baseline > "$NR/README.md"
git -C "$NR" add -A && git -C "$NR" commit -qm baseline
mkdir -p "$NR/src"
printf 'try { x() } catch (e) { return [] }\n' > "$NR/src/e.ts"
git -C "$NR" add -A && git -C "$NR" commit -qm change
out=$(run_hook "git push" "$NR")
assert_contains "a repo with no upstream is still scanned" 'additionalContext' "$out"

# --- 12. The repo comes from the command when the cwd is not one --------------
# A session rooted outside the project pushes with `cd <repo> && git push` or
# `git -C <repo> push`. Resolving only the payload cwd would make every such
# push invisible, and invisible reads exactly like nothing-to-say.
R=$(make_repo fromcd 'try { x() } catch (e) { return [] }' src/f.ts)
out=$(run_hook "cd $R && git push" "$WORK")
assert_contains "a cd-then-push resolves the repo from the command" 'additionalContext' "$out"

R=$(make_repo fromdashc 'try { x() } catch (e) { return [] }' src/g.ts)
out=$(run_hook "git -C $R push" "$WORK")
assert_contains "a git -C push resolves the repo from the command" 'additionalContext' "$out"

# --- 13. It reports WHERE, so the advice is actionable ------------------------
R=$(make_repo location 'try { x() } catch (e) { return [] }' src/where.ts)
out=$(run_hook "git push" "$R")
assert_contains "advisory names the file that triggered it" 'src/where.ts' "$out"

# --- 14. A fixed timer wait added to a TEST file raises the test speed lessons -----------
# The trigger is path scoped: a sleep in production code is a retry's business (section 15),
# a sleep in a test is a test waiting on the machine's load instead of on a condition.
R=$(make_repo sleepy 'await page.waitForTimeout(500)' e2e/rows.spec.ts)
out=$(run_hook "git push" "$R")
assert_contains "a waitForTimeout in a spec file raises the fixed-wait lesson" 'L290' "$out"
assert_contains "and the injectable sleep lesson" 'L524' "$out"
assert_contains "it says what it spotted" 'a test that waits a fixed time' "$out"

R=$(make_repo sleepy-swift 'try await Task.sleep(nanoseconds: 2_050_000_000)' Tests/RepoTests/ClockTests.swift)
out=$(run_hook "git push" "$R")
assert_contains "a Task.sleep in a Swift test target raises it too" 'L290' "$out"

R=$(make_repo sleepy-shell 'sleep 2' hooks/test-lock.sh)
out=$(run_hook "git push" "$R")
assert_contains "a bare sleep in a test-*.sh raises it too" 'L290' "$out"

R=$(make_repo not-a-test 'await page.waitForTimeout(500)' src/lib/scrape.ts)
out=$(run_hook "git push" "$R")
assert_absent "the same line outside a test file does not raise the test lesson" 'L290' "$out"

# --- 16. A workflow job added with no timeout raises L313 (claude-config#223) -------------
# The 2026-08-29 audit found a CI job with no timeout-minutes in nine repositories out of nine.
# The platform default is six HOURS, a hang is worse than a failure because it reads as slowness,
# and on a metered macOS runner at the 10x multiplier one such hang costs two months of a free
# account's whole allowance. Raising it here, in the push that adds the job, is the only moment
# anybody is looking at that block.
#
# It cannot be a regex over the added lines, because what is wrong is a key that is ABSENT. So the
# trigger takes a small awk pass over the added hunk instead: a two space job key, followed inside
# its own block by runs-on or uses, and no timeout-minutes before the next such key.
WF_JOB_NONE='jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - run: make test'
R=$(make_repo wf-no-timeout "$WF_JOB_NONE" .github/workflows/ci.yml)
out=$(run_hook "git push" "$R")
assert_contains "a workflow job added with no timeout raises the CI timeout lesson" 'L313' "$out"
assert_contains "it says what it spotted" 'no timeout' "$out"
assert_contains "and it names the workflow file" '.github/workflows/ci.yml' "$out"

# The negative case the issue asks for by name. A job that DOES carry one must say nothing, or the
# trigger fires on every workflow push and stops being read (L36).
WF_JOB_OK='jobs:
  build:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - run: make test'
R=$(make_repo wf-with-timeout "$WF_JOB_OK" .github/workflows/ci.yml)
out=$(run_hook "git push" "$R")
assert_absent "a workflow job that carries a timeout raises nothing" 'L313' "$out"

# Scoped to workflow files. The same shape of YAML elsewhere is somebody else's config, and a
# trigger that fires on every two space key in every file is noise (L104).
R=$(make_repo wf-not-a-workflow "$WF_JOB_NONE" deploy/k8s.yml)
out=$(run_hook "git push" "$R")
assert_absent "the same block outside .github/workflows raises nothing" 'L313' "$out"

# Two jobs, one of each. The one without a timeout is what matters, and a reader that stopped at
# the first job would miss it (L215).
WF_JOB_MIXED='jobs:
  fine:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    steps:
      - run: true
  careless:
    runs-on: ubuntu-latest
    steps:
      - run: true'
R=$(make_repo wf-mixed "$WF_JOB_MIXED" .github/workflows/ci.yml)
out=$(run_hook "git push" "$R")
assert_contains "a second job with no timeout is caught beside one that has it" 'L313' "$out"

# A block that is NOT a job. `on:` has two space keys of its own, and treating those as jobs would
# fire on every workflow that adds a trigger. What makes a job a job is runs-on or uses.
WF_NOT_A_JOB='on:
  push:
    branches: [main]
  pull_request:'
R=$(make_repo wf-on-block "$WF_NOT_A_JOB" .github/workflows/ci.yml)
out=$(run_hook "git push" "$R")
assert_absent "a two space key that is not a job raises nothing" 'L313' "$out"

echo
# --- 15. New retry logic carries the injectable sleep lesson -----------------
R=$(make_repo retry-seam 'const backoff = attempt * 1000; await new Promise(r => setTimeout(r, backoff)); // retry' src/lib/fetch.ts)
out=$(run_hook "git push" "$R")
assert_contains "a retry in production code points at the injectable sleep lesson" 'L524' "$out"

echo
# ---------------------------------------------------------------------------
# A LARGE diff. The trigger matching used to feed the added lines to `grep -q` through a pipe, and
# `grep -q` leaves on its first match: a string bigger than the pipe buffer means the writer is
# killed by SIGPIPE, the pipeline reports failure under `pipefail`, and the code reads that as no
# match. The advisory would go quiet on exactly the pushes that add the most lines, which is when
# it has most to say (L183, claude-config#132).
#
# The trigger is planted FIRST, with the bulk after it, and that ordering is the whole fixture.
# `grep -q` leaves the moment it matches. Put the trigger at the END and the reader has to consume
# everything before it can match, so the writer always finishes and the failure can never occur:
# the test would pass against the broken code and prove nothing. Put it FIRST and the reader
# leaves while there are still 200KB to write, which is the case (measured: with the pipe in
# place this fixture makes the advisory go silent).
big_body="$(python3 -c '
pad = "a harmless line of code that triggers nothing at all\n" * 4000
print("rm -rf \"$target_directory\"\n" + pad)
')"
BIGREPO="$(make_repo bigdiff "$big_body" "cleanup.sh")"
out_big="$(run_hook "git push" "$BIGREPO")"
big_bytes="$(printf '%s' "$big_body" | wc -c | tr -d ' ')"
if [ "$big_bytes" -gt 65536 ]; then
  PASS=$((PASS+1)); echo "PASS: the large-diff fixture is bigger than a pipe buffer ($big_bytes bytes)"
else
  FAIL=$((FAIL+1)); echo "FAIL: the large-diff fixture is only $big_bytes bytes, so it proves nothing"
fi
assert_contains "the advisory still fires on a diff too big to fit a pipe" "L5" "$out_big"

# ---- the six trigger tables are one table (claude-config#234) ----
# The triggers live as six parallel arrays indexed together: TRIG_IDS, TRIG_WHAT, TRIG_RE1,
# TRIG_RE2, TRIG_PATH and TRIG_FN. Adding one means adding an entry to all six in matching order.
# Nothing checked they were the same length, and a trigger added to five of the six leaves every
# entry after it attached to the wrong lesson id, the wrong description or the wrong file scope,
# while the hook goes on running and its output looks entirely normal: every id it prints exists
# and every description reads sensibly.
#
# Under `set -u` a SHORTER array is the loud case. The dangerous one is an array long enough to
# index that holds the PREVIOUS trigger's value, which is exactly what an insertion in the middle
# produces.
#
# Read out of the hook by sourcing the tables alone, so this measures what the hook will actually
# index rather than a count of lines that look like entries (L107).
trig_lengths="$(
  # shellcheck disable=SC1090
  eval "$(sed -n '/^TRIG_IDS=(/,/^)/p; /^TRIG_WHAT=(/,/^)/p; /^TRIG_RE1=(/,/^)/p; /^TRIG_RE2=(/,/^)/p; /^TRIG_PATH=(/,/^)/p; /^TRIG_FN=(/,/^)/p' "$HOOK")"
  printf '%s %s %s %s %s %s\n' "${#TRIG_IDS[@]}" "${#TRIG_WHAT[@]}" "${#TRIG_RE1[@]}" "${#TRIG_RE2[@]}" "${#TRIG_PATH[@]}" "${#TRIG_FN[@]}"
)"
# One definition of the question, so the probes below exercise THIS comparison rather than a
# second one written beside it that drifts (L107).
trig_agree(){   # $@ = the lengths -> 0 when they are all equal and above zero
  local first="${1:-0}" len
  first="$(whole_above_zero "$first")" || return 1
  for len in "$@"; do [ "$len" = "$first" ] || return 1; done
  return 0
}
# Watched giving both answers before it is believed, against lists built here, because a
# comparison that has only ever been seen to pass is not yet a check (L1). The all-zero case is
# in because six arrays that all failed to parse agree perfectly, and that must not read as
# agreement (L98).
trig_agree 3 3 3 3 3 3 \
  && { PASS=$((PASS+1)); echo "PASS: the table comparison accepts six equal lengths"; } \
  || { FAIL=$((FAIL+1)); echo "FAIL: the table comparison rejected six equal lengths"; }
trig_agree 3 3 2 3 3 3 \
  && { FAIL=$((FAIL+1)); echo "FAIL: the table comparison accepted a short table"; } \
  || { PASS=$((PASS+1)); echo "PASS: the table comparison catches one short table"; }
trig_agree 0 0 0 0 0 0 \
  && { FAIL=$((FAIL+1)); echo "FAIL: the table comparison read six empty tables as agreement"; } \
  || { PASS=$((PASS+1)); echo "PASS: six empty tables are not read as agreement"; }

set -- $trig_lengths
trig_n="${1:-0}"
trig_same=0
trig_agree "$@" && trig_same=1
if [ "$trig_same" = 1 ]; then
  PASS=$((PASS+1)); echo "PASS: all six trigger tables hold $trig_n entries"
else
  FAIL=$((FAIL+1)); echo "FAIL: the trigger tables are not one length (IDS WHAT RE1 RE2 PATH FN = $trig_lengths). An entry added to some of them silently attaches every later trigger to the wrong lesson."
fi

# --- claude-config#457 item 3: a commit then push, on the shared helpers -------
# A command that commits before it pushes, on a branch level with its upstream: the plain push
# range (HEAD~1) re-read the last commit already on the remote, and advised about it again.
R=$(make_repo pendingbase 'try { x() } catch (e) { return [] }' src/g.ts)
git -C "$R" push -q origin main
printf 'export const clean = 1;\n' > "$R/src/clean.ts"
out=$(run_hook "git add src/clean.ts && git commit -qm clean && git push" "$R")
assert_silent "a commit then push does not re-advise on the commit already on the remote" "$out"

# The pending commit is what the add names. An UNTRACKED file the add names was never read (the
# hook read only tracked changes for any add), so a trigger in a new file went unmentioned.
R=$(make_repo pendingnew 'export const base = 1;' src/h.ts)
git -C "$R" push -q origin main
printf 'try { x() } catch (e) { return [] }\n' > "$R/src/new.ts"
out=$(run_hook "git add src/new.ts && git commit -qm new && git push" "$R")
assert_contains "a trigger in a new file the add names is advised on" 'additionalContext' "$out"
# And a stranger nobody named stays out of it.
R=$(make_repo pendingstranger 'export const base = 1;' src/i.ts)
git -C "$R" push -q origin main
printf 'try { x() } catch (e) { return [] }\n' > "$R/src/stranger.ts"
printf 'export const mine = 1;\n' > "$R/src/mine.ts"
out=$(run_hook "git add src/mine.ts && git commit -qm mine && git push" "$R")
assert_silent "a trigger in an untracked file the add does not name is not advised on" "$out"

# --- claude-config#484: rule text is not code ---------------------------------
# The advisory matches its patterns against the added lines, so a push that ADDS RULE TEXT fired on
# its own content. The claude-config#473 push was reported for background work, destructive
# operations and retry logic purely because the generated index QUOTES lessons on those subjects,
# and an advisory that fires on a whole class of push is the one that stops being read (L36, L147).
#
# The fixture is three REAL lines, copied out of payload/LESSONS-INDEX.md, one for each trigger
# that fired on that push, rather than a sentence shaped to set them off (L48).
RULE_TEXT_LINES="- L386. A scheduled job's DECLARED time is not when it runs, so two scheduled jobs must never be ordered by clock arithmetic between their crons.
- L79. A notice placed in a container the platform may collapse or truncate is not shipped until it has been seen at the window size the person actually uses.
- L524. Any retry, backoff or poll delay takes an injectable sleep or clock from the day it is written, or every test that crosses it waits for real."

R=$(make_repo lessonsbody "$RULE_TEXT_LINES" payload/LESSONS.md)
out=$(run_hook "git push" "$R")
assert_silent "a push adding only LESSONS.md text says nothing" "$out"

R=$(make_repo lessonsindex "$RULE_TEXT_LINES" payload/LESSONS-INDEX.md)
out=$(run_hook "git push" "$R")
assert_silent "a push adding only the generated index says nothing" "$out"

# The index is being split into one file per section (claude-config#473), so the skip is written
# against the whole family of index names and covers those files before they land.
R=$(make_repo lessonssplit "$RULE_TEXT_LINES" payload/LESSONS-INDEX-data-safety.md)
out=$(run_hook "git push" "$R")
assert_silent "a per section index file says nothing either" "$out"

# The installed copy, which is the same content under the config root rather than under payload.
R=$(make_repo lessonshome "$RULE_TEXT_LINES" LESSONS-INDEX.md)
out=$(run_hook "git push" "$R")
assert_silent "the installed copy of the index says nothing either" "$out"

# Ordinary code must not be quieted by the skip, or the noise was bought with silence on the thing
# this hook exists for (L104: an over match reads as the filter working).
RETRY_CODE='attempt=0
while [ "$attempt" -lt 3 ]; do
  fetch_the_thing && break
  attempt=$(( attempt + 1 ))
  sleep $(( 2 ** attempt ))   # exponential backoff
done'
R=$(make_repo retryinhook "$RETRY_CODE" payload/hooks/fetch-thing.sh)
out=$(run_hook "git push" "$R")
assert_contains "a real retry added to a hook is still advised on" 'L524' "$out"
assert_contains "and the hook file is named" 'payload/hooks/fetch-thing.sh' "$out"

# Both in one push: the code is advised on, and the lessons file beside it is not named as a place
# to go and look.
R=$(make_repo retryandlessons "$RETRY_CODE" payload/hooks/fetch-thing.sh)
printf '%s\n' "$RULE_TEXT_LINES" > "$R/payload/LESSONS.md"
git -C "$R" add payload/LESSONS.md && git -C "$R" commit -qm lessons
out=$(run_hook "git push" "$R")
assert_contains "a push adding code and lessons together still advises on the code" 'L524' "$out"
assert_contains "and names the code file" 'payload/hooks/fetch-thing.sh' "$out"
assert_absent "and does not name the lessons file it also added" 'in: payload/LESSONS.md' "$out"

# --- claude-config#1477: failure handling is judged by code, not by words ----------------------
# Bidspoke PR #2630 was told it added "new retry or failure-handling logic" for a test file whose
# only candidates were a mocked response's field (`retries_assumed: 2`) and an option labelled
# 'Fail the run'. Reproduced against the shipped hook: the field name alone made it fire.
ISSUE_TEST='vi.mock("@/lib/api", () => ({
  api: {
    executions: {
      stepDurationStats: vi.fn().mockResolvedValue({
        window_days: 7, source: '"'"'history'"'"', subtype: null, retries_assumed: 2,
      }),
    },
  },
}))
it("editing the check", () => {
  chooseOption(within(editor()).getByRole('"'"'combobox'"'"', { name: '"'"'If the lead has no value'"'"' }), '"'"'Fail the run'"'"')
  expect(holders(onUpdate)).toEqual(['"'"'Renamed'"'"'])
})'
ISSUE_PATH='apps/web/src/components/canvas/__tests__/LeadValidationConfig.carries-fields.test.tsx'
R=$(make_repo issue1477 "$ISSUE_TEST" "$ISSUE_PATH")
out=$(run_hook "git push" "$R")
assert_absent "the issue's test file wording is not retry or failure handling" 'failure-handling' "$out"
assert_absent "and is not an error path either" 'error path' "$out"

# Real code in a test file still counts: a catch that returns empty, and a retry call.
R=$(make_repo catchintest 'it("x", async () => {
  try { await render() } catch (e) { return [] }
})' "$ISSUE_PATH")
out=$(run_hook "git push" "$R")
assert_contains "a real catch returning empty in a test file is still advised on" 'L11' "$out"
R=$(make_repo retryintest 'it("x", async () => {
  await retry(() => expect(screen.getByText("Saved")).toBeVisible())
})' "$ISSUE_PATH")
out=$(run_hook "git push" "$R")
assert_contains "a real retry call in a test file is still advised on" 'L524' "$out"

# And in source, the words alone (a label, a comment) are silent while the construct fires.
R=$(make_repo wordsonly "const label = 'Retry with backoff' // catch (e) and retry later
export const options = ['Fail the run', 'Skip']" src/panel.ts)
out=$(run_hook "git push" "$R")
assert_absent "a label and a comment naming retries raise no retry lesson" 'failure-handling' "$out"
# The empty return is read from the same code only lines: a catch returning a real value is not an
# empty return, and the check still holds when the file is far larger than a pipe buffer, with the
# catch first (the shape that once silenced this hook through a pipe, L183).
R=$(make_repo catchvalue 'try { return await load() } catch (e) { return "the fallback page" }' src/value.ts)
out=$(run_hook "git push" "$R")
assert_absent "a catch returning a real string is not an error path returning empty" 'L11' "$out"
big_catch="$(python3 -c '
print("try { x() } catch (e) { return [] }")
print("export const harmless = 1;\n" * 9000)
')"
R=$(make_repo bigcatch "$big_catch" src/big.ts)
out=$(run_hook "git push" "$R")
assert_contains "a catch returning empty at the top of a file bigger than a pipe buffer is advised on" 'L11' "$out"
R=$(make_repo retrysource 'export const load = () => withRetry(() => fetch(url), { maxAttempts: 3 })' src/load.ts)
out=$(run_hook "git push" "$R")
assert_contains "a retry helper call in source is still advised on" 'L524' "$out"

# --- claude-config#1540: fixed waits and background work are judged by code, not by words ------
# The #1477 push was told its new suite "waits a fixed time": its fixture arguments, in single
# quotes, say sleep. Both triggers read the same code only lines as the failure triggers above
# (lib/failure-handling.sh), so a word in a string or a comment is silent and the construct fires.
# Real waits and real background work, every shape this suite could think of, still fire (L93).
fixed_wait_fires() {   # $1 repo name  $2 path  $3 the added line  $4 what it is
  local r o
  r=$(make_repo "$1" "$3" "$2")
  o=$(run_hook "git push" "$r")
  assert_contains "a real fixed wait still fires: $4" 'waits a fixed time' "$o"
}
fixed_wait_fires fw-shell hooks/test-wait.sh 'sleep 0.5   # let the watcher start' "a shell sleep with a comment beside it"
fixed_wait_fires fw-js src/__tests__/poll.test.ts 'await new Promise(r => setTimeout(r, 5000)) // "settle"' "a setTimeout of 5000 in a test"
fixed_wait_fires fw-bg hooks/test-bg.sh 'sleep 5 &' "a sleep backgrounded with &"
fixed_wait_fires fw-nohup hooks/test-nohup.sh 'nohup sleep 30 >/dev/null 2>&1 &' "a nohup sleep"
fixed_wait_fires fw-bashc hooks/test-bashc.sh "bash -c 'sleep 5; echo done'" "a sleep inside a program handed to bash -c"
fixed_wait_fires fw-shc hooks/test-shc.sh 'timeout 10 sh -c "sleep 5"' "a sleep inside a double quoted program handed to sh -c"
fixed_wait_fires fw-close hooks/test-close.sh "' \"\$f\" > \"\$out\"; sleep 2" "a sleep after the close of an awk program opened above"
fixed_wait_fires fw-subst hooks/test-subst.sh 'out="$(sleep 3; date)"' "a sleep inside a command substitution in double quotes"
fixed_wait_fires fw-py tests/test_wait.py 'time.sleep(2)  # "settle"' "a Python time.sleep"
fixed_wait_fires fw-swift Tests/AppTests/WaitTests.swift 'try await Task.sleep(for: .seconds(1)) // "sleep"' "a Swift Task.sleep"

# The same words in strings and comments, one repo holding every case: none of them waits.
R=$(make_repo fw-words '# sleep 5 until the lock frees, then retry' hooks/test-c1.sh)
printf '%s\n' "silent fh_retry payload/hooks/fetch.sh 'sleep 1   # exponential backoff, retry' \"the same words only in a comment\"" > "$R/hooks/test-c2.sh"
printf '%s\n' "fires fh_retry payload/hooks/fetch.sh 'out=\"\$(mt_retry_read 3 2 sleep 30 \"\" reader)\"' \"a shell retry call\"" > "$R/hooks/test-c3.sh"
printf '%s\n' "R=\$(make_repo sleepy-shell 'sleep 2' hooks/test-lock.sh)" > "$R/hooks/test-c4.sh"
printf '%s\n' 'echo "sleep 5 would be a fixed wait"' > "$R/hooks/test-c5.sh"
mkdir -p "$R/src/__tests__" "$R/tests"
printf '%s\n' 'const label = "sleep 5 then setTimeout(r, 500)"' > "$R/src/__tests__/c6.test.ts"
printf '%s\n' '// await page.waitForTimeout(500) was flaky, so this waits on the row instead' > "$R/src/__tests__/c7.test.ts"
printf '%s\n' "msg = 'time.sleep(5) is a fixed wait'  # time.sleep(5)" > "$R/tests/test_c8.py"
git -C "$R" add -A && git -C "$R" commit -qm words
out=$(run_hook "git push" "$R")
assert_absent "sleep and setTimeout named only in strings, comments and fixture arguments do not fire" 'waits a fixed time' "$out"

background_fires() {   # $1 repo name  $2 path  $3 the added line  $4 what it is
  local r o
  r=$(make_repo "$1" "$3" "$2")
  o=$(run_hook "git push" "$r")
  assert_contains "real background work still fires: $4" 'background work' "$o"
}
background_fires bg-interval src/poll.ts 'const id = setInterval(poll, 1000) // "cron"' "a setInterval"
background_fires bg-queue src/jobs.ts 'await queue.add("send", payload)' "a queue.add"
background_fires bg-cron hooks/install.sh '( crontab -l; echo "$line" ) | crontab -' "a crontab edit"
background_fires bg-celery src/jobs.py '@celery_app.task(bind=True)  # "nightly"' "a celery task in Python"

R=$(make_repo bg-words '// runs on a cron every hour, through setInterval' src/a.ts)
printf '%s\n' 'const label = "queue.add(job) and setInterval(poll)"' > "$R/src/b.ts"
printf '%s\n' 'echo "the cron entry"  # celery, sidekiq' > "$R/src/c.sh"
printf '%s\n' "fires trig src/x.ts 'setInterval(poll, 1000)' \"a fixture\"" > "$R/src/test-d.sh"
printf '%s\n' '"""Runs from cron, see BackgroundTasks."""' > "$R/src/e.py"
git -C "$R" add -A && git -C "$R" commit -qm words
out=$(run_hook "git push" "$R")
assert_absent "cron, setInterval and queues named only in strings and comments do not fire" 'background work' "$out"

# --- claude-config#1578: cron as a word, no array push, and a shell job started outside a test ----
# Two of the three times the trigger fired in the #1540 measurement were not background work:
# Overture #4541's `endsAcronym` held the letters of cron, and #1277's breadth first search pushed
# onto an array named queue. A job a hook or script starts with `&` was no trigger at all, though a
# detached runner nobody watches is the case L13 and L71 are about. Each line below is the real one.
background_fires bg-cronjob src/jobs.ts 'const job = new CronJob(spec, nightly)' "cron at the start of a word"
background_fires bg-detach payload/hooks/design-score-reopen.sh 'nohup python3 "$RUNNER" --scheduled --state-dir "$STATE" </dev/null >/dev/null 2>&1 &' "a detached runner a hook starts"
background_fires bg-parallel claude-sync '#!/usr/bin/env bash
( bash "$suite" > "$out" 2>&1; printf '"'%s'"' "$?" > "$out.rc" ) & pids="$pids $!"' "a job started with & in a script with no extension"

R=$(make_repo bg-not-jobs '            let endsAcronym = i > 0 && name[i - 1].isUppercase && i + 1 < name.count' mac/Overture/Integration/LandingRevert.swift)
mkdir -p "$R/payload/mods/design-round-guard/hooks" "$R/hooks" "$R/src"
printf '%s\n' '        queue.push([file, x])' > "$R/payload/mods/design-round-guard/hooks/rules.ts"
printf '%s\n' 'fake_server > "$W/log" 2>&1 & pid=$!' 'wait "$pid"' > "$R/hooks/test-fake-server.sh"
printf '%s\n' 'build && ship || exit 1' 'echo "refused" >&2' 'run 2>&1 | tee "$log"' 'probe &>/dev/null' \
  'out="$(gh_as api "repos/$slug/actions/runs?status=success&event=pull_request&per_page=50" 2>&1)"' \
  "perl -e 'exit(\$st & 127 ? 128 + (\$st & 127) : \$st >> 8)'" \
  'echo "start it with & and wait"  # then: cmd & wait' \
  'masked=$(( flags & MASK ))' '(( mode & owner_bit )) && echo set' > "$R/hooks/plain.sh"
printf '%s\n' 'const masked = flags & MASK' > "$R/src/bits.ts"
git -C "$R" add -A && git -C "$R" commit -qm not-jobs
out=$(run_hook "git push" "$R")
assert_absent "an identifier holding cron, an array push, a test's own job, and an & that starts no job do not fire" 'background work' "$out"

# --- claude-config#1688: fixture names, extensionless prose, and camelCase compounds -------------
# Three mismatches #1578 left. This suite's own fixture repo names (bg-cron, bg-celery, bg-cronjob)
# are bare words in shell code, so every push touching it was told it added background work. An
# extensionless file was read as shell whatever it held, so "A & B" in a LICENSE started a job. And
# a camelCase compound such as scheduleCron was missed, because cron counted only at a word start.
background_fires bg-camel src/jobs.ts 'const task = scheduleCron("0 3 * * *", nightly)' "a camelCase compound, scheduleCron"
background_fires bg-camel-celery src/worker.ts 'await startCelery(app)' "a camelCase compound, startCelery"
background_fires bg-snake src/jobs.py 'schedule_cron(nightly, at=3)' "a snake_case compound, schedule_cron"
background_fires bg-flag hooks/install.sh 'register_hook --cron nightly' "a --cron flag"
background_fires bg-bin-python bin/worker '#!/usr/bin/env python3
from celery import Celery' "a python script with no extension, read by its shebang"

R=$(make_repo bg-fixture-names "background_fires bg-cron hooks/install.sh '( crontab -l ) | crontab -' \"a crontab edit\"" hooks/test-fixture-names.sh)
printf '%s\n' "background_fires bg-celery src/jobs.py '@celery_app.task(bind=True)' \"a celery task\"" \
  "background_fires bg-cronjob src/jobs.ts 'new CronJob(spec, nightly)' \"a CronJob\"" \
  'R=$(make_repo bg-sidekiq-words x src/a.rb)' > "$R/hooks/test-more-names.sh"
git -C "$R" add -A && git -C "$R" commit -qm names
out=$(run_hook "git push" "$R")
assert_absent "fixture names holding cron, celery or sidekiq after a hyphen do not fire" 'background work' "$out"

R=$(make_repo bg-license 'Copyright (c) 2026 A & B Contributors
Permission is granted & cron jobs are not involved' LICENSE)
printf '%s\n' 'Notes for A & B' > "$R/NOTICE"
git -C "$R" add -A && git -C "$R" commit -qm notice
out=$(run_hook "git push" "$R")
assert_absent "an extensionless file with no shebang is not read as shell" 'background work' "$out"

# --- claude-config#1525: files the repository marks generated are not scanned -----------------
# A Slate push adding only a design record (docs/design/*.html, linguist-generated in .gitattributes)
# was told it had an error path returning empty and a destructive data operation: both were inside
# the captured product page the record inlines. A generated file is skipped and named in one line,
# the same pattern in an ordinary file is still flagged, and a repo with no .gitattributes is as before.
GEN_PAGE='<script>try { load() } catch (e) { return [] }</script>
<pre>DROP TABLE users;</pre>'
R=$(make_repo gen-only "$GEN_PAGE" docs/design/picker.html)
printf '%s\n' 'docs/design/*.html linguist-generated=true' > "$R/.gitattributes"
git -C "$R" add -A && git -C "$R" commit -qm attributes
out=$(run_hook "git push" "$R")
assert_absent "a generated file's error path is not reported" 'error path' "$out"
assert_absent "nor its destructive data operation" 'destructive data' "$out"
assert_contains "the skipped generated file is named" 'docs/design/picker.html' "$out"
assert_contains "and said to be generated" 'generated' "$out"
assert_contains "#3925 a push whose only match is in a generated file says the one sentence the count of #3925 reads as no finding" '"additionalContext": "LESSONS CHECK (advisory): no pattern matched outside generated files.' "$out"
assert_absent "#3925 and that sentence comes with no finding" 'What was spotted' "$out"

R=$(make_repo gen-and-code "$GEN_PAGE" docs/design/picker.html)
printf '%s\n' 'docs/design/*.html linguist-generated=true' > "$R/.gitattributes"
mkdir -p "$R/src"
printf '%s\n' 'try { load() } catch (e) { return [] }' > "$R/src/load.ts"
git -C "$R" add -A && git -C "$R" commit -qm attributes
out=$(run_hook "git push" "$R")
assert_contains "the same pattern in an ordinary file is still flagged" 'error path' "$out"
assert_contains "and names the ordinary file" 'in: src/load.ts' "$out"
assert_absent "but not the generated one beside it" 'in: docs/design/picker.html' "$out"
assert_contains "while the generated one is named as skipped" 'docs/design/picker.html' "$out"
assert_absent "#3925 a push with a finding beside a generated file never says that no pattern matched" 'no pattern matched outside generated files' "$out"

R=$(make_repo gen-none "$GEN_PAGE" docs/design/picker.html)
out=$(run_hook "git push" "$R")
assert_contains "with no .gitattributes the page is scanned as before" 'error path' "$out"
assert_contains "and named where it was found" 'in: docs/design/picker.html' "$out"
assert_absent "and nothing is said to be skipped" 'Skipped' "$out"

# ---- the skip and the sync's own derived file list are one set (claude-config#484) ----
# claude-sync decides the same question with is_derived_rule_file and the LESSONS_FILE beside it,
# but claude-sync is NOT installed beside these hooks (the config root holds the hooks, not the
# sync tool), so the hook cannot call that predicate and carries a named constant instead. This is
# what stops the two drifting (L41, L613): every name the SYNC itself calls rule text must be
# matched by the hook's constant. The hook is deliberately allowed to be BROADER, because it has
# to cover the per section index names before claude-config#473 lands.
#
# Read out of both files rather than restated here, so this measures what actually ships.
# The checkout, found by the one shared test, lib/checkout-root.sh (claude-config#1663): empty for
# an installed copy or a copy inside some other repository.
REPO_ROOT="$(bash "$(dirname "$HOOK")/lib/checkout-root.sh" "$(dirname "$HOOK")/.." 2>/dev/null || true)"
SYNC_TOOL="$REPO_ROOT/claude-sync"
# Read in a subshell that prints the value, as the trigger tables are above, so the line from the
# hook binds nothing else in this suite and the Slack drafts gate can go on following its variables
# to the files sourced below (claude-config#2538).
RULE_TEXT_PATH_RE="$(
  # shellcheck disable=SC1090
  eval "$(sed -n '/^RULE_TEXT_PATH_RE=/p' "$HOOK")"
  printf '%s' "${RULE_TEXT_PATH_RE:-}"
)"
# This value is handed to awk through -v, which processes escape sequences in it, and the two awks
# disagree about an unknown one: the Mac's takes it silently, gawk warns on stderr (L434). That
# warning went into the hook's OWN stderr on every Linux run and was invisible while every path
# exited 0, because Claude Code discards a PreToolUse hook's stderr then. It surfaced only once the
# stand down for a missing python3 started speaking on exit 1 (claude-config#486), in CI, as a
# suite failure whose message was the warning itself.
#
# The rule is asserted rather than the symptom, because the symptom needs gawk to show itself and
# this suite runs on both (L376): a bracket expression means the same thing to awk and to grep -E,
# and neither has a backslash to read.
case "${RULE_TEXT_PATH_RE:-}" in
  *\\*) FAIL=$((FAIL+1)); echo "FAIL: RULE_TEXT_PATH_RE carries a backslash escape, which gawk warns about when awk -v processes it: $RULE_TEXT_PATH_RE" ;;
  *) PASS=$((PASS+1)); echo "PASS: RULE_TEXT_PATH_RE carries no backslash escape for awk -v to read" ;;
esac

if [ -z "${RULE_TEXT_PATH_RE:-}" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: the hook holds no RULE_TEXT_PATH_RE, so nothing decides which files are rule text"
elif [ ! -f "$SYNC_TOOL" ] || [ ! -d "$REPO_ROOT/payload" ]; then
  # The installed copy has no claude-sync beside it. Said out loud rather than passed, because a
  # silent skip here reads exactly like agreement (L98).
  echo "NOTE: $(dirname "$HOOK")/.. is not the payload of a claude-config checkout, so the sync's own derived file list could not be compared."
else
  sync_rule_text_names="$(
    # shellcheck disable=SC1090
    eval "$(sed -n '/^LESSONS_FILE=/p; /^LESSON_INDEX_[A-Za-z_]*=/p; /^LESSON_CORE_[A-Za-z_]*=/p; /^is_derived_rule_file(){/,/^}/p' "$SYNC_TOOL")"
    # A candidate for EVERY lesson prefix the sync declares, derived rather than listed, so a new
    # family of generated rule files (the lessons core, claude-config#564) is checked the day it
    # lands rather than the day somebody remembers to add it here (L96).
    prefixed=""
    for v in $(compgen -v | grep -E '^LESSON_[A-Z_]*PREFIX$'); do
      prefixed="$prefixed ${!v}-data-safety.md"
    done
    for n in "${LESSONS_FILE:-}" "${LESSON_INDEX_FILE:-}" "${LESSON_INDEX_RETIRED_FILE:-}" $prefixed; do
      [ -n "$n" ] || continue
      # Confirmed through the OWN predicate of the sync, never assumed from the name. The lessons
      # file itself is not derived from anything, so it is the one name taken straight.
      [ "$n" = "${LESSONS_FILE:-}" ] || is_derived_rule_file "$n" || continue
      printf '%s\n' "$n"
    done | sort -u
  )"
  sync_name_count="$(printf '%s\n' "$sync_rule_text_names" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [ "${sync_name_count:-0}" -ge 2 ]; then
    PASS=$((PASS+1)); echo "PASS: the sync names $sync_name_count rule text files of its own"
  else
    FAIL=$((FAIL+1)); echo "FAIL: only $sync_name_count rule text names came out of $SYNC_TOOL, so the comparison below proves nothing"
  fi
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    if grep -Eq -- "$RULE_TEXT_PATH_RE" <<< "payload/$n"; then
      PASS=$((PASS+1)); echo "PASS: the hook skips $n, which the sync calls rule text"
    else
      FAIL=$((FAIL+1)); echo "FAIL: claude-sync calls $n rule text and the advisory would still scan it"
    fi
  done <<< "$sync_rule_text_names"
fi
# And it is a skip, not a blanket. A constant matching everything would make every case above pass
# while the hook said nothing about anything (L104).
for n in payload/CLAUDE.md payload/hooks/lessons-advisory.sh README.md src/lessons.ts; do
  if grep -Eq -- "${RULE_TEXT_PATH_RE:-^$}" <<< "$n"; then
    FAIL=$((FAIL+1)); echo "FAIL: the rule text skip swallows $n, which is not rule text"
  else
    PASS=$((PASS+1)); echo "PASS: $n is not treated as rule text"
  fi
done

# --- the README's trigger table names every trigger's lessons (claude-config#1687) ---------------
# The README's section on this hook lists each trigger and the lessons it names. A trigger added,
# or a lesson id changed, with the table left as it was would leave the manual describing a hook
# that no longer runs (L244). Read from the hook's own array, never restated here (L107).
ADVISORY_README="${ADVISORY_README:-$REPO_ROOT/README.md}"
if [ ! -f "$ADVISORY_README" ] || [ ! -d "$REPO_ROOT/payload" ]; then
  echo "NOTE: $REPO_ROOT is not a checkout of this repo, so the README's trigger table could not be compared."
else
  readme_section="$(awk '/^### The lessons advisory on every push/ { on = 1; next } on && /^#/ { exit } on' "$ADVISORY_README")"
  if [ -z "$readme_section" ]; then
    FAIL=$((FAIL+1)); echo "FAIL: $ADVISORY_README has no section headed 'The lessons advisory on every push'"
  else
    # A wide table is wrapped as an HTML table (claude-config#2131): one <tr> per row, each cell's
    # lines between <td> markers. Read it into the pipe form this check compares, one line per row
    # with the cells joined by ' | '; a pipe table passes through unchanged, so either form reads.
    readme_section="$(awk '
      /^<tr><th>/ { l = $0; gsub(/<\/th><th>/, " | ", l); gsub(/<\/?(tr|th)>/, "", l); print "| " l " |"; next }
      /^<tr><td>$/ { inrow = 1; row = ""; cell = ""; next }
      inrow && /^<\/td><td>$/ { row = row (row == "" ? "" : " | ") cell; cell = ""; next }
      inrow && /^<\/td><\/tr>$/ { print "| " row " | " cell " |"; inrow = 0; next }
      inrow { if ($0 !~ /^[[:space:]]*$/) cell = (cell == "" ? $0 : cell " " $0); next }
      { print }
    ' <<< "$readme_section")"
    readme_ids="$(
      # shellcheck disable=SC1090
      eval "$(sed -n '/^TRIG_IDS=(/,/^)/p' "$HOOK")"
      printf '%s\n' "${TRIG_IDS[@]}"
    )"
    while IFS= read -r ids; do
      [ -n "$ids" ] || continue
      want="| ${ids//,/, } |"
      if grep -Fq -- "$want" <<< "$readme_section"; then
        PASS=$((PASS+1)); echo "PASS: the README's trigger table names $ids"
      else
        FAIL=$((FAIL+1)); echo "FAIL: the README's trigger table has no row ending '$want', for the trigger naming $ids"
      fi
    done <<< "$readme_ids"
    rows="$(grep -c '^| [A-Z]' <<< "$readme_section")"
    n_ids="$(printf '%s\n' "$readme_ids" | sed '/^$/d' | wc -l | tr -d ' ')"
    # One row more than the triggers: the table's own header row starts the same way.
    if [ "$rows" -eq $((n_ids + 1)) ]; then
      PASS=$((PASS+1)); echo "PASS: the README's trigger table has one row per trigger ($n_ids)"
    else
      FAIL=$((FAIL+1)); echo "FAIL: the README's trigger table has $((rows - 1)) rows for $n_ids triggers"
    fi
  fi
fi

# --- the reader that DELIVERS the advice (claude-config#486) -------------------
#
# The advice is handed over as JSON built by python3. With no python3 the emit produced nothing
# and the hook exited 0: every lesson this hook had matched was found and then thrown away, and a
# push with advice waiting for it looked exactly like a push with nothing to say (L98).
#
# This one stays ADVISORY. It is not a gate, it decides nothing, and its own header records why
# (a gate here produces rework at the moment the pressure to skip is highest). So it says the
# advice could not be delivered, on stderr with exit 1, which is the non blocking error the push
# hooks in this repo already use to reach a reader without stopping anything.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
. "$DIR/lib/no-python-path.sh"
NOPY_ROOT="$WORK/nopy"
NOPY="$NOPY_ROOT/bin"
# jq linked in: the payload stays legible, so the only thing missing is the emitter's interpreter.
npp_build_bin "$NOPY" jq
if npp_reaches_python3 "$NOPY"; then
  FAIL=$((FAIL+1)); echo "FAIL: the bare directory really reaches no python3 (it found one, so nothing below measures its absence)"
else PASS=$((PASS+1)); fi

NOPY_ERR=""; NOPY_OUT=""; NOPY_RC=0
run_nopy() {  # $1 command, $2 cwd
  local p; p="$(payload "$1" "$2")"
  NOPY_ERR="$(printf '%s' "$p" | ( cd "$2" && env -u CLAUDE_DETACHED_RUN TMPDIR="$WORK/nopytmp" \
      PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1 >/dev/null ))"; NOPY_RC=$?
}
mkdir -p "$WORK/nopytmp"

# A push that DOES match a trigger, so there is advice to lose. The control below proves the same
# push is advised on with python3 present, which is what makes the loss measurable (L159).
R=$(make_repo nopyswallow 'try {
  await send()
} catch (e) {
  return []
}' src/send.ts)
run_nopy "git push" "$R"
case "$NOPY_ERR" in
  *python3*) PASS=$((PASS+1)) ;;
  *) FAIL=$((FAIL+1)); echo "FAIL: with no python3 the advisory says the advice could not be delivered and names the reader, said: [$NOPY_ERR]" ;;
esac
if [ "$NOPY_RC" = 1 ]; then PASS=$((PASS+1));
else FAIL=$((FAIL+1)); echo "FAIL: the advisory says it on the non blocking exit 1 rather than blocking or vanishing (exited $NOPY_RC)"; fi

# It stays an advisory: it never refuses, and it never decides the permission.
if [ "$NOPY_RC" != 2 ]; then PASS=$((PASS+1));
else FAIL=$((FAIL+1)); echo "FAIL: the advisory must not turn into a gate when its reader is missing"; fi

# A push with NOTHING matched stays silent: there was no advice to lose, so there is nothing to
# report, and an advisory that spoke here would speak on every push on such a machine (L36, L324).
R=$(make_repo nopyquiet 'Some prose about the feature.' docs/notes.md)
run_nopy "git push" "$R"
if [ -z "$NOPY_ERR" ]; then PASS=$((PASS+1));
else FAIL=$((FAIL+1)); echo "FAIL: a push with nothing matched stays silent even with no python3, said: [$NOPY_ERR]"; fi

# The control: the same triggering push with python3 present still delivers its advice as JSON.
R=$(make_repo nopycontrol 'try {
  await send()
} catch (e) {
  return []
}' src/send.ts)
out=$(run_hook "git push" "$R")
assert_contains "the control still delivers the advice with python3 present" 'additionalContext' "$out"

# --- A byte that is not UTF-8 in the pushed text (claude-config#1900) -----------
# The diff is text no JSON reader has parsed, and under a UTF-8 locale macOS awk stops at such a
# byte when a pattern scans it, and grep and sed skip or refuse the line, so every trigger read the
# push as holding nothing. The byte sits on the line ABOVE the code each trigger is about.
bad_byte_measured awk "#1900 the lessons advisory past a byte that is not UTF-8" || true
R=$(make_repo badbyte "$(printf '// caf\xff note\ntry {\n  await send()\n} catch (e) {\n  return []\n}')" src/send.ts)
out=$(run_hook "git push" "$R" LC_ALL="$BAD_BYTE_LOCALE")
assert_contains "a push holding a byte that is not UTF-8 still raises the error-path lesson" 'L11' "$out"
R=$(make_repo badbytedestroy "$(printf '# caf\xff note\nrm -rf /var/data/customers\n')" scripts/clean.sh)
out=$(run_hook "git push" "$R" LC_ALL="$BAD_BYTE_LOCALE")
assert_contains "and still raises the destructive operation lesson" 'L5' "$out"

# --- A merge of main does not make the branch answer for main's lines (claude-config#3054) -----
# A branch pushed once merges main in after main gained a line a pattern matches. From the
# upstream, the scanned range held everything main gained since, so the advice was about lines the
# branch never wrote. What the merge brought in is set apart by the shared answer every push gate
# reads (ps_merged_apart, #3015); a line the conflict resolution adds is still the branch's.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/merged-main-fixture.sh"
DESTROY_LINE='rm -rf /var/data/customers'
mk_merged() {  # mk_merged <name> <clean|conflict> [line the resolution adds]
  mmf_repo "$WORK/merged-$1" "$2" scripts/clean.sh "$DESTROY_LINE
" scripts/shared.sh "${3:-}${3:+
}"
}
M="$(mk_merged mm1 clean)"
if mmf_built "$M" scripts/clean.sh; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL: #3054 the fixture did not build"; fi
out=$(run_hook "git push" "$M")
assert_silent "#3054 a line already on main, arriving only through a merge of main, raises nothing" "$out"

M="$(mk_merged mm2 conflict "$DESTROY_LINE")"
if mmf_built "$M" scripts/clean.sh && grep -q "as the branch has it" "$M/scripts/shared.sh"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL: #3054 the conflict fixture did not build"; fi
out=$(run_hook "git push" "$M")
assert_contains "#3054 a line the conflict resolution adds is still the branch's, and raises its lesson" 'L5' "$out"
assert_contains "#3054 and names the file the resolution added it to" 'scripts/shared.sh' "$out"
assert_absent "#3054 and not main's file beside it" 'scripts/clean.sh' "$out"

# When the merge cannot be set apart (no default branch known), the range is scanned whole as
# before, never not at all, and the advice says part of it came in through the merge (L93).
M="$(mk_merged mm3 clean)"
git -C "$M" update-ref -d refs/remotes/origin/main >/dev/null 2>&1
out=$(run_hook "git push" "$M")
assert_contains "#3054 with no default branch known main's line is scanned as before" 'L5' "$out"
assert_contains "#3054 and the advice says why the merge was not set apart" "could not be told from the branch's" "$out"

# A git that cannot name the top of the repository: the advisory says it did not run. Passing over
# the push with nothing said reads the same as a push with nothing to advise on (#4050).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/test_push_hook_git.sh"
topless_git "$WORK/topless-git"
R=$(make_repo topless 'try {
  await send()
} catch (e) {
  return []
}' src/send.ts)
out=$(run_hook "git push" "$R")
assert_contains "#4050 control: with the real git the push is advised on" 'L11' "$out"
out=$(run_hook "git push" "$R" PATH="$WORK/topless-git:$PATH")
assert_contains "#4050 a top git cannot name is said, never passed over in silence" 'could not find the top of the repository' "$out"
assert_absent "#4050 and no advice is given on a push that was not read" 'L11' "$out"

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/bent-git-fixture.sh"
bent_tally() { if [ "$2" = ok ]; then PASS=$((PASS+1)); echo "PASS: $1"; else FAIL=$((FAIL+1)); echo "FAIL: $1 ($2)"; fi; }
bent_run() {
  BGF_RC=0
  BGF_SAID="$(run_hook "git push" "$1" ${BGF_HELD:+TMPDIR="$BGF_HELD"})" || BGF_RC=$?
}
bent_caught() {
  bent_run "$1"
  [ "$BGF_RC" -eq 0 ] || return 3
  case "$BGF_SAID" in
    *L11*) return 0 ;;
    *[![:space:]]*) return 3 ;;
  esac
  return 1
}
BENT_PUSHED='export const a = 1;
'
BENT_CLEAN='export const a = 2;
'
BENT_BAD='try {
  await send()
} catch (e) {
  return []
}
'
bgf_rows "$WORK/bent" src/send.ts "$BENT_PUSHED" "$BENT_CLEAN" "$BENT_BAD" "return []" bent_caught bent_tally
bgf_reading_rows "$WORK/bent-reading" src/send.ts "$BENT_PUSHED" "$BENT_CLEAN" "$BENT_BAD" bent_run bent_tally 0 diff "LESSONS ADVISORY DID NOT RUN" "could not read"

ACCENTED_WF="$(printf '.github/workflows/caf\303\251.yml')"
R=$(make_repo wf-accented "$WF_JOB_NONE" "$ACCENTED_WF")
out=$(run_hook "git push" "$R")
assert_contains "#3925 a workflow file named with a letter outside ASCII is still read as a workflow" 'L313' "$out"

R=$(make_repo wf-accented-new 'notes' notes.txt)
mkdir -p "$R/.github/workflows"
printf '%s\n' "$WF_JOB_NONE" > "$R/$ACCENTED_WF"
out=$(run_hook "git add $ACCENTED_WF && git commit -qm wf && git push" "$R")
assert_contains "#3925 a new workflow file named with a letter outside ASCII, added and committed by the pushing command, is read as a workflow" 'L313' "$out"

R=$(make_repo wf-accented-staged 'notes' notes.txt)
mkdir -p "$R/.github/workflows"
printf '%s\n' "$WF_JOB_NONE" > "$R/$ACCENTED_WF"
git -C "$R" add "$ACCENTED_WF"
out=$(run_hook "git commit -qm wf && git push" "$R")
assert_contains "#3925 a staged workflow file named with a letter outside ASCII, committed by the pushing command, is read as a workflow" 'L313' "$out"

R=$(make_repo wf-accented-tracked 'name: ci' "$ACCENTED_WF")
out=$(run_hook "git push" "$R")
case "$out" in
  *L313*) FAIL=$((FAIL+1)); echo "FAIL: (control) the workflow file as first committed was meant to raise nothing, so the next row is about the change alone ($out)" ;;
  *) PASS=$((PASS+1)); echo "PASS: (control) the workflow file as first committed raises nothing" ;;
esac
printf '%s\n' "$WF_JOB_NONE" > "$R/$ACCENTED_WF"
out=$(run_hook "git add $ACCENTED_WF && git commit -qm wf && git push" "$R")
assert_contains "#3925 a tracked workflow file named with a letter outside ASCII, changed and committed by the pushing command, is read as a workflow" 'L313' "$out"

R=$(make_repo asset-binary 'notes' notes.txt)
mkdir -p "$R/media"
printf 'ftyp\000\001\napp.get("/clip", handler)\n' > "$R/media/Clip.MP4"
git -C "$R" add media && git -C "$R" commit -qm media
case "$(git -C "$R" diff --text '@{u}' HEAD -- media | LC_ALL=C tr -d '\000')" in
  *'+app.get("/clip", handler)'*) PASS=$((PASS+1)); echo "PASS: (control) the bytes of that video, read as text, hold a route" ;;
  *) FAIL=$((FAIL+1)); echo "FAIL: (control) the bytes of that video, read as text, were meant to hold a route, so the next row is about nothing" ;;
esac
out=$(run_hook "git push" "$R")
case "$out" in
  *L18*) FAIL=$((FAIL+1)); echo "FAIL: #3925 a video git finds binary is not read as text, so bytes that spell a route raise nothing ($out)" ;;
  *) PASS=$((PASS+1)); echo "PASS: #3925 a video git finds binary is not read as text, so bytes that spell a route raise nothing" ;;
esac
R=$(make_repo asset-text 'app.get("/clip", handler)' media/notes.MP4)
out=$(run_hook "git push" "$R")
assert_contains "#3925 a text file named notes.MP4 is still read" 'L18' "$out"

R=$(make_repo wf-nowhere "$WF_JOB_NONE" "$ACCENTED_WF")
out=$(run_hook "git push" "$R" TMPDIR="$WORK/no-such-folder")
assert_contains "#3925 a reading that could not be opened: the advisory says it did not run" 'LESSONS ADVISORY DID NOT RUN' "$out"
assert_contains "#3925 a reading that could not be opened: the notice carries the reader's own reason" "no folder could be made in $WORK/no-such-folder" "$out"
case "$out" in
  *"could not read the repository at"*) FAIL=$((FAIL+1)); echo "FAIL: #3925 a reading that could not be opened for want of a folder is not blamed on the repository ($out)" ;;
  *) PASS=$((PASS+1)); echo "PASS: #3925 a reading that could not be opened for want of a folder is not blamed on the repository" ;;
esac

echo "passed: $PASS, failed: $FAIL"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
