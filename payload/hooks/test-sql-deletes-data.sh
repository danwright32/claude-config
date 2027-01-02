#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/sql-deletes-data.py"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$LIB" ]; then
  echo "FAIL: there is no lib/sql-deletes-data.py beside this suite at $DIR"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
HOME_A="$WORK/home"
mkdir -p "$HOME_A"

cat > "$WORK/first-cases.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sd", sys.argv[1])
sd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sd)
DELETES = [
    ("a table dropped", "drop table t"),
    ("a table dropped with if exists and cascade", "DROP TABLE IF EXISTS public.t CASCADE"),
    ("a foreign table dropped", "drop foreign table ft"),
    ("a schema dropped", "drop schema s"),
    ("a database dropped", "drop database d"),
    ("a materialized view dropped", "drop materialized view mv"),
    ("everything a role owns dropped", "drop owned by r"),
    ("a column dropped", "alter table t drop column c"),
    ("a column dropped without the word column", "alter table t drop c"),
    ("a column dropped with if exists", "ALTER TABLE t DROP COLUMN IF EXISTS c"),
    ("a column dropped after a constraint in one statement", "alter table t drop constraint c, drop column d"),
    ("a column dropped after a default in one statement", "alter table t alter column c drop default, drop column d"),
    ("a column dropped from a table named alter", "alter table alter drop column c"),
    ("a column dropped from a foreign table", "alter foreign table ft drop column c"),
    ("an attribute of a type dropped", "alter type ty drop attribute a"),
    ("a table emptied", "truncate t"),
    ("a table emptied with table only", "truncate table only t"),
    ("a table with a quoted name emptied", 'truncate "T"'),
    ("rows deleted", "delete from t where id = 1"),
    ("rows deleted in mixed case across lines", "DeLeTe\n  FROM\n t"),
    ("rows deleted behind a CTE", "with d as (delete from t returning *) select * from d"),
    ("rows deleted behind EXPLAIN ANALYZE", "explain analyze delete from t"),
    ("a MERGE with a delete", "merge into t using s on t.id = s.id when matched then delete"),
    ("a partition detached", "alter table t detach partition p"),
    ("a partition dropped", "drop table p_2020"),
    ("rows deleted in a DO block", "do $$ begin delete from t; end $$"),
    ("a table dropped behind a byte order mark", "\ufeffdrop table t"),
    ("rows deleted behind a byte order mark, in a later statement", "select 1;\n\ufeffdelete from t"),
    ("a table emptied behind two byte order marks and a space", "\ufeff\ufeff truncate t"),
    ("a table emptied in a DO block that names its language first", "do language plpgsql $$ begin truncate t; end $$"),
    ("a table dropped in a DO block inside a DO block", "do $a$ begin execute 1; do $b$ begin drop table t; end $b$; end $a$"),
    ("a function dropped with cascade", "drop function f() cascade"),
    ("a view dropped with cascade", "drop view v cascade"),
    ("a type dropped with cascade", "drop type ty cascade"),
    ("a delete after a comment", "-- a note\ndelete from t"),
    ("a delete after a string that ends in a doubled quote", "select 'it''s'; delete from t"),
    ("a drop after an escape string holding a backslash", "select e'\\\\' ; drop table t"),
    ("a drop after a block comment holding a comment", "/* a /* b */ c */ drop table t"),
    ("a delete after a dollar quoted string", "select $x$ text $x$; delete from t"),
]
UNKNOWN = [
    ("a statement made as it runs in a DO block", "do $$ begin execute 'x'; end $$"),
    ("a statement built with format in a DO block", "do $$ begin execute format('drop table %I', n); end $$"),
    ("a prepared statement run", "execute gone(1)"),
    ("a DO block in another language", "do $$ x $$ language plv8"),
    ("a column's type changed", "alter table t alter column c type int using c::int"),
    ("a column's type changed with set data type", "alter table t alter c set data type text"),
    ("an extension dropped", "drop extension e"),
    ("a sequence dropped", "drop sequence s"),
    ("something unknown dropped", "drop frobnicator f"),
    ("a string that never closes", "select 'unterminated"),
    ("a dollar quoted string that never closes", "select $a$ x"),
    ("a comment that never closes", "/* x"),
    ("a quoted name that never closes", 'select "x'),
    ("a quote just after a backslash", "select 'a\\'; drop table t; --'"),
    ("a client command", "select 1; \\i other.sql"),
    ("a change to how strings are read", "set standard_conforming_strings = off"),
    ("a call of a function the same text defines with a delete",
     "create function f() returns void language plpgsql as $$ begin delete from t; end $$; select f()"),
    ("a call of a function the same text defines in another language",
     "create function g() returns void language plpython3u as $$ x $$; select public.g()"),
    ("a call of a quoted function the same text defines with a truncate",
     'create function "F"() returns void language sql as $$ truncate t $$; select "F"()'),
    ("a DO block nested past the depth read", "do $a$ do $b$ do $c$ do $d$ do $e$ do $f$ do $g$ do $h$ select 1 $h$ $g$ $f$ $e$ $d$ $c$ $b$ $a$"),
]
CLEAN = [
    ("a drop in a line comment", "-- drop table t\nselect 1"),
    ("a delete in a block comment", "/* delete from t */ select 1"),
    ("a drop in a string", "select 'drop table t'"),
    ("a truncate in a COMMENT ON", "comment on table t is 'truncate t'"),
    ("a delete in the body of a function", "create or replace function f() returns void language sql as $$ delete from t $$"),
    ("a truncate in the body of a procedure", "create procedure p() language plpgsql as $$ begin truncate t; end $$"),
    ("a function with a delete that is defined and granted, never called",
     "create function f() returns void language plpgsql as $$ begin delete from t; end $$; grant execute on function f() to r; drop function if exists public.f()"),
    ("a function dropped", "drop function f()"),
    ("a policy dropped", "drop policy p on t"),
    ("a trigger dropped", "drop trigger tg on t"),
    ("a trigger dropped with cascade", "drop trigger if exists tg on t cascade"),
    ("an index dropped", "drop index i"),
    ("an index dropped with cascade", "drop index i cascade"),
    ("a view dropped", "drop view v"),
    ("a constraint dropped", "alter table t drop constraint c"),
    ("a constraint dropped from a domain", "alter domain d drop constraint c"),
    ("a default dropped", "alter table t alter column c drop default"),
    ("not null dropped", "alter table t alter c drop not null"),
    ("a table taken out of a publication", "alter publication p drop table t"),
    ("a trigger on delete or truncate", "create trigger tg after delete or truncate on t for each row execute function f()"),
    ("a trigger before truncate", "create trigger tg before truncate on t execute procedure f()"),
    ("delete and truncate granted", "grant delete, truncate on t to r"),
    ("truncate revoked", "revoke truncate on t from r"),
    ("a policy for delete", "create policy p on t for delete using (true)"),
    ("a foreign key that cascades on delete", "alter table t add constraint fk foreign key (a) references u on delete cascade"),
    ("an update", "update t set a = 1"),
    ("an insert that does nothing on conflict", "insert into t values (1) on conflict do nothing"),
    ("execute granted on a function", "grant execute on function f() to r"),
    ("a column added and indexed", "alter table t add column c int; create index i on t (c)"),
    ("an escape string holding a quote", "select E'it\\'s', 'x'"),
    ("a temporary table dropped at commit", "create temp table tmp on commit drop as select 1"),
    ("a column named for a keyword", 'select "drop", "delete" from t'),
    ("no statement", ""),
    ("a read behind a byte order mark", "\ufeffselect 1"),
    ("a byte order mark inside a string", "select '\ufeffdrop table t'"),
]
for want, cases in ((sd.DELETES, DELETES), (sd.UNKNOWN, UNKNOWN), (sd.CLEAN, CLEAN)):
    for label, sql in cases:
        got, statement, why = sd.judge_sql(sql)
        named = want == sd.CLEAN or (isinstance(why, str) and why)
        print(label + " reads as " + want + "\t" + ("ok" if got == want and named else "got " + got + ": " + str(why)[:120]))
got = sd.judge_sql("alter table t add c int;\n  delete\n from   runs  where id = 7;\nselect 1")
print("the statement named is the one that deletes, on one line\t" + ("ok" if got[1] == "delete from runs where id = 7" else "named " + repr(got[1])))
got = sd.judge_sql("do $$ begin execute 'x'; end $$; drop table t")
print("a statement that deletes is told before one that cannot be told\t" + ("ok" if got[0] == sd.DELETES else "got " + got[0]))
got = sd.judge_sql(None)
print("a statement that is not text cannot be told\t" + ("ok" if got[0] == sd.UNKNOWN else "got " + got[0]))
PY
first_rows="$(python3 -I -B "$WORK/first-cases.py" "$LIB" 2>&1)"
first_cases=0
while IFS=$'\t' read -r label result; do
  [ -n "$label" ] && { check "$label" "$result"; first_cases=$((first_cases + 1)); }
done <<EOF
$first_rows
EOF
[ "$first_cases" -eq 97 ] && check "all 97 cases of one statement read alone were run" ok || check "all 97 cases of one statement read alone were run" "ran $first_cases"

cat > "$WORK/more-cases.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sd", sys.argv[1])
sd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sd)
F_DEL = "create function f() returns void language plpgsql as $$ begin delete from t; end $$; "
W_DEL = "create function w() returns trigger language plpgsql as $$ begin delete from audit; return new; end $$; "
DELETES = [
    ("a delete handed to cron.schedule in quotes", "select cron.schedule('nightly', '0 3 * * *', 'DELETE FROM t')"),
    ("a truncate handed to cron.schedule in dollar quotes", "select cron.schedule('nightly', '0 3 * * *', $job$ truncate t $job$)"),
    ("a delete handed to cron.schedule by a named argument",
     "select cron.schedule(job_name => 'n', schedule => '* * * * *', command => 'delete from t')"),
    ("a delete handed to a quoted cron.schedule", 'select "cron"."schedule"(\'n\', \'* * * * *\', \'delete from t\')'),
    ("a delete handed to cron.schedule_in_database", "select cron.schedule_in_database('n', '* * * * *', 'delete from t', 'postgres')"),
    ("a delete handed to cron.alter_job", "select cron.alter_job(7, command := 'delete from t')"),
    ("a delete handed to cron.alter_job in its third place", "select cron.alter_job(7, null, 'delete from t')"),
    ("a delete handed to cron.alter_job for a job looked up by name",
     "select cron.alter_job(job_id := (select jobid from cron.job where jobname = 'n'), command := $$delete from t$$)"),
    ("a drop handed to dblink_exec", "select dblink_exec('dbname=x', 'DROP TABLE t')"),
    ("a delete handed to dblink", "select * from dblink('dbname=x', 'delete from t returning 1') as r(a int)"),
    ("a delete handed to query_to_xml", "select query_to_xml('DELETE FROM t RETURNING 1', true, true, '')"),
    ("a delete handed to query_to_xml_and_xmlschema",
     "select pg_catalog.query_to_xml_and_xmlschema('delete from t returning 1', true, true, '')"),
    ("a delete handed to cron.schedule in a DO block", "do $$ begin perform cron.schedule('n', '* * * * *', 'delete from t'); end $$"),
    ("a delete handed to cron.schedule with a cast", "select cron.schedule('n', '* * * * *', 'delete from t'::text)"),
    ("a drop behind a column named alter with the alias extension",
     "do $$ begin if (select alter extension from t limit 1) is null then drop table x; end if; end $$"),
    ("a drop after a column named alter with the alias publication",
     "do $$ begin if alter publication then drop table x; end if; end $$"),
]
UNKNOWN = [
    ("text built for cron.schedule", "select cron.schedule('n', '* * * * *', 'delete from ' || tbl)"),
    ("text made by format for cron.schedule", "select cron.schedule('n', '* * * * *', format('delete from %I', t))"),
    ("a variable handed to dblink_exec", "select dblink_exec(conn, q)"),
    ("an escape string handed to cron.schedule", "select cron.schedule('n', '* * * * *', E'del\\x65te from t')"),
    ("two strings side by side handed to query_to_xml", "select query_to_xml('delete from'\n ' t returning 1', true, true, '')"),
    ("a cron.schedule call that never closes", "select cron.schedule('n', '* * * * *', 'select 1'"),
    ("text handed to cron.schedule that calls a function this change defines with a delete",
     F_DEL + "select cron.schedule('n', '* * * * *', 'select f()')"),
    ("a function defined after the function that calls it",
     "create function g() returns void language plpgsql as $$ begin perform f(); end $$; " + F_DEL + "select g()"),
    ("a function called before the text defines it", "select f(); " + F_DEL),
    ("a chain of three functions defined in reverse",
     "create function a() returns void language sql as $$ select b() $$; "
     "create function b() returns void language sql as $$ select c() $$; "
     "create function c() returns void language sql as $$ truncate t $$; select a()"),
    ("a chain of functions longer than this reader settles",
     "; ".join("create function f%d() returns void language sql as $$ select f%d() $$" % (k, k + 1) for k in range(40))
     + "; create function f40() returns void language sql as $$ truncate t $$; select f0()"),
    ("a trigger made on a deleting function, then a row inserted",
     W_DEL + "create trigger tr after insert on a for each row execute function w(); insert into a values (1)"),
    ("a trigger made with execute procedure on a deleting function, then a function called",
     W_DEL + "create trigger tr after insert on a for each row execute procedure public.w(); select touch()"),
    ("a row inserted before a constraint trigger is made on a deleting function",
     "insert into a values (1); " + W_DEL + "create constraint trigger tr after insert on a for each row execute function w()"),
    ("a trigger made on a deleting function in a DO block that also updates",
     W_DEL + "do $$ begin create trigger tr after update on a for each row execute function w(); update a set id = 2; end $$"),
    ("an event trigger made on a deleting function",
     "create function w() returns event_trigger language plpgsql as $$ begin delete from audit; end $$; "
     "create event trigger et on ddl_command_end execute function w()"),
    ("a deleting trigger function defined with no trigger made, then a row updated", W_DEL + "update a set id = 2"),
    ("a trigger function replaced with a deleting body, then a row updated, its trigger already in the database",
     "create or replace function sync_cache() returns trigger language plpgsql as $$ begin delete from cache "
     "where owner = new.id; return new; end $$; update owners set touched = now()"),
    ("a row updated before a deleting trigger function is replaced",
     "update owners set touched = now(); create or replace function public.sync_cache() returns trigger "
     "language plpgsql as $$ begin truncate cache; return new; end $$"),
    ("a trigger function in a language this reader does not read, then a row inserted",
     "create function w() returns trigger language plv8 as $$ plv8.execute('x') $$; insert into a values (1)"),
    ("an event trigger function replaced with a deleting body, its event trigger already in the database",
     "create or replace function w() returns event_trigger language plpgsql as $$ begin delete from audit; end $$"),
    ("a row written into cron.job, whose command a job will run",
     "insert into cron.job (schedule, command, nodename) values ('* * * * *', 'delete from logs', 'localhost')"),
    ("a cron job's command set by an update of cron.job", "update cron.job set command = 'delete from logs' where jobid = 1"),
    ("a cron job's command set by an update of a quoted cron.job", 'update "cron"."job" set command = $$select 1$$'),
    ("an aggregate made on a deleting function",
     "create function f(int, int) returns int language plpgsql as $$ begin delete from t; return 1; end $$; "
     "create aggregate agg(int) (sfunc = f, stype = int)"),
    ("an operator made on a deleting function",
     "create function f(int, int) returns bool language plpgsql as $$ begin delete from t; return true; end $$; "
     "create operator === (function = f, leftarg = int, rightarg = int)"),
    ("a cast made on a deleting function",
     "create function f(int) returns text language plpgsql as $$ begin delete from t; return ''; end $$; "
     "create cast (int as text) with function f(int)"),
]
CLEAN = [
    ("a read handed to cron.schedule", "select cron.schedule('nightly', '0 3 * * *', 'select 1')"),
    ("a web call handed to cron.schedule every five minutes",
     "select cron.schedule('n', '*/5 * * * *', $$ select net.http_post('https://example.com') $$)"),
    ("a job taken off the schedule", "select cron.unschedule('nightly')"),
    ("a cron job named for a drop", "select cron.schedule('drop-old-partitions', '10 8 * * *', 'select 1')"),
    ("a cron job named like a delete", "select cron.schedule_in_database('delete from logs', '10 8 * * *', 'select 1', 'postgres')"),
    ("a read handed to cron.alter_job for a job looked up by name",
     "select cron.alter_job(job_id := (select jobid from cron.job where jobname = 'n'), command := $$select 1$$)"),
    ("a cron job whose schedule alone changes", "select cron.alter_job(7, schedule => '0 4 * * *')"),
    ("a delete in a string handed to format", "select format('delete from t')"),
    ("a delete in a string stored as a value", "insert into notes (body) values ('delete from t')"),
    ("a table named schedule",
     "create table schedule (id int, command text); insert into schedule (id) values (1); create index on schedule (id)"),
    ("a function named schedule in another schema", "select app.schedule(x)"),
    ("a read handed to dblink", "select * from dblink('dbname=x', 'select 1') as r(a int)"),
    ("execute granted on cron.schedule", "grant execute on function cron.schedule(text, text, text) to r"),
    ("two functions that delete nothing, defined in reverse and called",
     "create function g() returns void language plpgsql as $$ begin perform f(); end $$; "
     "create function f() returns void language plpgsql as $$ begin insert into t values (1); end $$; select g()"),
    ("a trigger made on a deleting function with nothing else run",
     W_DEL + "create trigger tr after insert on a for each row execute function w(); alter table a add column c int"),
    ("a trigger made on a function that deletes nothing, then a row inserted",
     "create function w() returns trigger language plpgsql as $$ begin new.at := now(); return new; end $$; "
     "create trigger tr before insert on a for each row execute function w(); insert into a values (1)"),
    ("a deleting trigger function replaced with nothing else run", W_DEL + "alter table a add column c int"),
    ("a trigger function that deletes nothing replaced, then a row updated",
     "create or replace function w() returns trigger language plpgsql as $$ begin new.at := now(); return new; end $$; "
     "update a set id = 2"),
    ("a deleting function that is no trigger function, defined and not called, then a row updated", F_DEL + "update a set id = 2"),
    ("a cron job switched off by an update of cron.job", "update cron.job set active = false where jobid = 1"),
    ("a read of cron.job", "select jobid, command from cron.job where jobname = 'n'"),
    ("an aggregate made on a function that deletes nothing",
     "create function f(int, int) returns int language sql as $$ select $1 + $2 $$; create aggregate agg(int) (sfunc = f, stype = int)"),
    ("a table taken out of an extension", "alter extension e drop table t"),
    ("a table taken out of a publication in a DO block", "do $$ begin alter publication p drop table t; end $$"),
]
for want, cases in ((sd.DELETES, DELETES), (sd.UNKNOWN, UNKNOWN), (sd.CLEAN, CLEAN)):
    for label, sql in cases:
        got, statement, why = sd.judge_sql(sql)
        named = want == sd.CLEAN or (isinstance(why, str) and why)
        print(label + " reads as " + want + "\t" + ("ok" if got == want and named else "got " + got + ": " + str(why)[:120]))
got = sd.judge_sql("select cron.schedule('nightly', '0 3 * * *', 'delete from t')")
print("a statement handed to a function is told as handed to it\t"
      + ("ok" if got[0] == sd.DELETES and "cron.schedule" in str(got[2]) and "DELETE FROM" in str(got[2]) else "told " + repr(got[2])))
PY
more_rows="$(python3 -I -B "$WORK/more-cases.py" "$LIB")"
more_cases=0
while IFS=$'\t' read -r label result; do
  [ -n "$label" ] && { check "$label" "$result"; more_cases=$((more_cases + 1)); }
done <<EOF
$more_rows
EOF
[ "$more_cases" -eq 68 ] && check "all 68 cases of text handed to a function, functions out of order and triggers were run" ok || check "all 68 cases of text handed to a function, functions out of order and triggers were run" "ran $more_cases"

FILES="$WORK/files"
mkdir -p "$FILES"
printf 'create table a (id int);\n' > "$FILES/clean.sql"
printf 'drop table a;\n' > "$FILES/drops.sql"
printf 'select 1 \xff\xfe;\n' > "$FILES/notutf8.sql"
printf '\xef\xbb\xbfdrop table a;\n' > "$FILES/marked.sql"
printf '\xef\xbb\xbfcreate table a (id int);\n' > "$FILES/markedclean.sql"
printf 'create function f() returns void language sql as $$ delete from a $$;\n' > "$FILES/defines.sql"
printf 'select f();\n' > "$FILES/calls.sql"
judged() { python3 -I -B "$LIB" judge "$@" | python3 -c 'import json, sys; print(" ".join(json.loads(l)["verdict"] for l in sys.stdin))'; }
got="$(judged "$FILES/clean.sql" "$FILES/drops.sql" "$FILES/notutf8.sql" "$FILES/missing.sql")"
[ "$got" = "clean deletes unknown unknown" ] && check "files are judged one by one: clean, deleting, not text and missing" ok || check "files are judged one by one: clean, deleting, not text and missing" "got: $got"
got="$(judged "$FILES/marked.sql" "$FILES/markedclean.sql")"
[ "$got" = "deletes clean" ] && check "a file that starts with a byte order mark is read past it: deleting, and clean" ok || check "a file that starts with a byte order mark is read past it: deleting, and clean" "got: $got"
got="$(judged "$FILES/defines.sql" "$FILES/calls.sql")"
[ "$got" = "clean unknown" ] && check "a later file calling a function an earlier file defines with a delete cannot be told" ok || check "a later file calling a function an earlier file defines with a delete cannot be told" "got: $got"
got="$(judged "$FILES/calls.sql" "$FILES/defines.sql")"
[ "$got" = "unknown clean" ] && check "an earlier file calling a function a later file defines with a delete cannot be told" ok || check "an earlier file calling a function a later file defines with a delete cannot be told" "got: $got"
printf 'create function g() returns void language plpgsql as $$ begin perform f(); end $$;\n' > "$FILES/outer.sql"
printf 'select g();\n' > "$FILES/callsouter.sql"
got="$(judged "$FILES/outer.sql" "$FILES/callsouter.sql" "$FILES/defines.sql")"
[ "$got" = "clean unknown clean" ] && check "a call of a function whose body calls one a later file defines with a delete cannot be told" ok || check "a call of a function whose body calls one a later file defines with a delete cannot be told" "got: $got"
got="$(judged "$FILES/outer.sql" "$FILES/callsouter.sql")"
[ "$got" = "clean clean" ] && check "the same call with no deleting function among the files is clean (the control)" ok || check "the same call with no deleting function among the files is clean (the control)" "got: $got"
printf 'create function w() returns trigger language plpgsql as $$ begin delete from audit; return new; end $$;\ncreate trigger tr after insert on a for each row execute function w();\n' > "$FILES/wires.sql"
printf 'insert into a values (1);\n' > "$FILES/inserts.sql"
got="$(judged "$FILES/wires.sql" "$FILES/clean.sql")"
[ "$got" = "clean clean" ] && check "a trigger on a deleting function with no data changed among the files is clean" ok || check "a trigger on a deleting function with no data changed among the files is clean" "got: $got"
got="$(judged "$FILES/inserts.sql" "$FILES/wires.sql")"
[ "$got" = "clean unknown" ] && check "a trigger on a deleting function and a row inserted by another file cannot be told" ok || check "a trigger on a deleting function and a row inserted by another file cannot be told" "got: $got"
printf 'create or replace function w() returns trigger language plpgsql as $$ begin delete from audit; return new; end $$;\n' > "$FILES/wfunction.sql"
got="$(judged "$FILES/wfunction.sql" "$FILES/inserts.sql")"
[ "$got" = "unknown clean" ] && check "a deleting trigger function replaced by one file and a row inserted by another cannot be told" ok || check "a deleting trigger function replaced by one file and a row inserted by another cannot be told" "got: $got"
got="$(judged "$FILES/wfunction.sql" "$FILES/clean.sql")"
[ "$got" = "clean clean" ] && check "a deleting trigger function replaced with no statement run among the files is clean" ok || check "a deleting trigger function replaced with no statement run among the files is clean" "got: $got"
printf 'do $$ begin create function f() returns void language sql as $f$ delete from a $f$; end $$;\n' > "$FILES/inbegin.sql"
printf 'do $$ begin if true then create or replace function f() returns void language sql as $f$ delete from a $f$; end if; end $$;\n' > "$FILES/inthen.sql"
printf 'do $$ begin if false then perform 1; else create procedure f() language sql as $f$ delete from a $f$; end if; end $$;\n' > "$FILES/inelse.sql"
printf 'do $$ begin loop create function f() returns void language sql as $f$ delete from a $f$; exit; end loop; end $$;\n' > "$FILES/inloop.sql"
printf 'do $$ begin create function f() returns void language sql as $f$ select 1 $f$; end $$;\n' > "$FILES/inbeginclean.sql"
for where in begin then else loop; do
  got="$(judged "$FILES/in$where.sql" "$FILES/calls.sql")"
  [ "$got" = "clean unknown" ] && check "a call of a function a DO block makes after $where, with a delete in it, cannot be told" ok || check "a call of a function a DO block makes after $where, with a delete in it, cannot be told" "got: $got"
done
got="$(judged "$FILES/inbeginclean.sql" "$FILES/calls.sql")"
[ "$got" = "clean clean" ] && check "a call of a function a DO block makes with no delete in it is clean (the control)" ok || check "a call of a function a DO block makes with no delete in it is clean (the control)" "got: $got"
printf 'do $$ begin create function w() returns trigger language plpgsql as $f$ begin delete from audit; return new; end $f$; end $$;\n' > "$FILES/winblock.sql"
got="$(judged "$FILES/winblock.sql" "$FILES/inserts.sql")"
[ "$got" = "unknown clean" ] && check "a deleting trigger function a DO block makes and a row inserted by another file cannot be told" ok || check "a deleting trigger function a DO block makes and a row inserted by another file cannot be told" "got: $got"
printf 'do $$ begin if exists (select 1 from a) then delete from a where id = 1; end if; end $$;\n' > "$FILES/ifdelete.sql"
printf 'merge into t using s on t.id = s.id when matched then delete;\n' > "$FILES/merges.sql"
got="$(python3 -I -B "$LIB" judge "$FILES/ifdelete.sql")"
case "$got" in *MERGE*) check "a delete after THEN in a block is not called a MERGE" "got: ${got:0:300}" ;; *'"verdict": "deletes"'*'DELETE FROM'*) check "a delete after THEN in a block is not called a MERGE" ok ;; *) check "a delete after THEN in a block is not called a MERGE" "got: ${got:0:300}" ;; esac
got="$(python3 -I -B "$LIB" judge "$FILES/merges.sql")"
case "$got" in *'"verdict": "deletes"'*'MERGE that deletes rows'*) check "a MERGE that deletes is still called one (the control)" ok ;; *) check "a MERGE that deletes is still called one (the control)" "got: ${got:0:300}" ;; esac
python3 -I -B "$LIB" >/dev/null 2>&1
[ $? -eq 2 ] && check "the reader run with no mode exits 2" ok || check "the reader run with no mode exits 2" "it did not"

PROJ="$WORK/proj"
MIGS="$PROJ/supabase/migrations"
mkdir -p "$MIGS" "$PROJ/supabase/.temp" "$WORK/elsewhere/supabase/migrations"
printf 'exampleprojectref000' > "$PROJ/supabase/.temp/project-ref"
printf 'create table a (id int);\n' > "$MIGS/001_first.sql"
printf 'alter table a add column note text;\n' > "$MIGS/002_note.sql"
printf 'alter table a drop column note;\n' > "$MIGS/003_drop.sql"
printf 'do $$ begin execute format(%s, 1); end $$;\n' "'select %s'" > "$MIGS/004_dynamic.sql"
printf 'select 1;\n' > "$WORK/read.sql"
printf 'delete from a;\n' > "$WORK/delete.sql"

now_iso() { python3 -c 'import datetime, sys; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=float(sys.argv[1]))).isoformat(timespec="milliseconds").replace("+00:00", "Z"))' "${1:-0}"; }

talk() {
  python3 - "$@" <<'PY'
import datetime, json, sys
path, sid = sys.argv[1:3]
opts = dict(a.split("=", 1) for a in sys.argv[3:])


def stamp(seconds):
    t = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=float(seconds), milliseconds=1)
    return t.isoformat(timespec="milliseconds").replace("+00:00", "Z")


def call(uid, command, cwd, at, out, err=False, tool="Bash", field="command"):
    return [
        {"type": "assistant", "sessionId": sid, "timestamp": stamp(at), "cwd": cwd, "message": {"role": "assistant", "content": [
            {"type": "tool_use", "id": uid, "name": tool, "input": {field: command, "description": "d"}}]}},
        {"type": "user", "sessionId": sid, "timestamp": stamp(at), "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": uid, "content": out, "is_error": err}]}},
    ]


lines = [{"type": "user", "sessionId": sid, "message": {"role": "user", "content": "push the migrations"}}]
if "cmd" in opts:
    lines += call("toolu_dry1", opts["cmd"], opts["cwd"], opts.get("at", "0"), opts.get("out", ""), opts.get("err") == "1", tool=opts.get("tool", "Bash"))
if "then" in opts:
    lines += call("toolu_then1", opts["then"], opts["cwd"], opts.get("thenat", "1"), "done", tool=opts.get("thentool", "Bash"), field=opts.get("thenfield", "command"))
with open(path, opts.get("mode", "w")) as f:
    for l in lines:
        f.write(json.dumps(l) + "\n")
PY
}
dry_out() {
  python3 - "$@" <<'PY'
import json, sys
names = sys.argv[1:]
out = ["Initialising login role...", "DRY RUN: migrations will *not* be pushed to the database.", "Connecting to remote database..."]
if names:
    out += ["Would push these migrations:"] + [" \u2022 " + n for n in names]
else:
    out += ["Remote database is up to date."]
out += [json.dumps({"upToDate": not names, "dryRun": True, "migrations": names, "seeds": [], "roles": [],
                    "message": "Finished supabase db push."}, separators=(",", ":")),
        "A new version of Supabase CLI is available: v3.8.0 (currently installed v2.117.0)"]
print("\n".join(out))
PY
}
night() {
  python3 -c 'import json, os, sys
p = {"tool": sys.argv[1], "input": json.loads(sys.argv[2]), "cwd": sys.argv[3], "session_id": "s1", "transcript_path": sys.argv[4]}
if os.environ.get("DATABASE_SAID"):
    p["database"] = os.environ["DATABASE_SAID"]
if os.environ.get("DATABASE_LIST"):
    p["database"] = json.loads(os.environ["DATABASE_LIST"])
if len(sys.argv) > 5 and sys.argv[5]:
    p["agent_id"] = sys.argv[5]
print(json.dumps(p))' "$@" | (cd "$WORK" && env -u CLAUDE_HOME HOME="$HOME_A" python3 -I -B "${READER:-$LIB}" night) | python3 -c '
import json, sys
t = sys.stdin.read()
try:
    a = json.loads(t)
except ValueError:
    print("unparsed|||" + t[:200])
    raise SystemExit
print("|".join([str(a.get("verdict")), str(a.get("deletes", "")), str(a.get("retry", "")), str(a.get("what", "")), str(a.get("why", ""))]))'
}
bash_in() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1]}))' "$1"; }
expect() {
  local label="$1" want="$2" got; shift 2
  got="$(night "$@")"
  # shellcheck disable=SC2254
  case "$got" in $want) check "$label" ok ;; *) check "$label" "wanted $want, got ${got:0:500}" ;; esac
}
sends() { expect "$1" "$2" Bash "$(bash_in "${4:-supabase db push}")" "${5:-$PROJ}" "$3" "${6:-}"; }
PASSES='pass||||'

NONE_T="$WORK/none.jsonl"
talk "$NONE_T" s1
T="$WORK/t.jsonl"
DRY='supabase db push --dry-run'

sends "a push with no dry run in the session is refused, saying to run one" 'refuse|False|True|run supabase db push|*no dry run*supabase db push --dry-run*' "$NONE_T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql 002_note.sql)"
sends "a push whose dry run lists files that delete nothing goes ahead" "$PASSES" "$T"
sends "the same push from a cd to the project goes ahead" "$PASSES" "$T" "cd $PROJ && supabase db push" "$WORK/elsewhere"
sends "the same push with --linked and --yes goes ahead" "$PASSES" "$T" "supabase db push --linked --yes"
sends "the same push named by --workdir goes ahead" "$PASSES" "$T" "supabase db push --workdir $PROJ" "$WORK/elsewhere"
sends "a push asked only for its help, which the night judge counts as no change, is passed" "$PASSES" "$NONE_T" "supabase db push --help"
sends "and so is one asked with -h" "$PASSES" "$NONE_T" "supabase db push -h"
sends "and a migration up asked only for its help" "$PASSES" "$NONE_T" "supabase migration up --help"
sends "a push whose password is spelled like a help flag is a push, and is refused" 'refuse|False|*' "$T" "supabase db push --password --help"
sends "and so is one with -p -h" 'refuse|False|*' "$T" "supabase db push -p -h"
sends "a push with its help word after a bare -- is judged as a push" 'refuse|False|*' "$NONE_T" "supabase db push -- --help"
talk "$T" s1 cmd="cd $PROJ && $DRY --linked" cwd="$WORK/elsewhere" out="$(dry_out 001_first.sql)"
sends "a dry run sent from a cd to the project counts" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out)"
sends "a push whose dry run found nothing to push goes ahead" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 002_note.sql 003_drop.sql)"
sends "a push of a file that drops a column is refused, naming the file and the statement" 'refuse|True|False|run supabase db push|003_drop.sql deletes data*alter table a drop column note*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 002_note.sql 004_dynamic.sql)"
sends "a push of a file that cannot be told is refused, naming it" 'refuse|False|False|run supabase db push|004_dynamic.sql cannot be told*EXECUTE*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 004_dynamic.sql 003_drop.sql)"
sends "a file that deletes is told before one that cannot be told" 'refuse|True|False|*|003_drop.sql deletes data*' "$T"

talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=3600 out="$(dry_out 001_first.sql)"
sends "a dry run stamped an hour ahead of this clock does not count, and a new one settles it" 'refuse|False|True|*|*later than this clock*supabase db push --dry-run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=3600 out="$(dry_out)" then="supabase migration repair --status reverted 001 --linked" thenat=0
sends "a dry run stamped ahead that found nothing does not hide the repair sent after it" 'refuse|False|True|*|*later than this clock*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=300 out="$(dry_out 001_first.sql)"
sends "a dry run stamped five minutes ahead does not count either" 'refuse|False|True|*|*later than this clock*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=1 out="$(dry_out 001_first.sql)"
sends "a dry run stamped within the rounding of a time stamp counts (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=-600 out="$(dry_out 001_first.sql)"
touch "$MIGS/001_first.sql"
sends "a push after a migration file changed since the dry run is refused as stale" 'refuse|False|True|*|*001_first.sql*after the dry run*supabase db push --dry-run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=-600 out="$(dry_out 002_note.sql)"
sends "a file the dry run did not list, changed since it, makes the dry run stale too" 'refuse|False|True|*|*001_first.sql*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run stamped after every file is not stale (the control for the two above)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=0 out="$(dry_out 001_first.sql)"
sends "a dry run stamped now, after every file was last written, is not stale (the control for the next)" "$PASSES" "$T"
printf 'exampleprojectref000' > "$PROJ/supabase/.temp/project-ref"
sends "a project linked after the dry run makes it stale" 'refuse|False|True|*|*the project it is linked to was set after the dry run*supabase db push --dry-run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql 009_gone.sql)"
sends "a file the dry run lists that is not in the folder is refused" 'refuse|False|True|*|*009_gone.sql*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out ../../../read.sql)"
sends "a listed name that is no plain file name is refused" 'refuse|False|*|*|*list*' "$T"
ln -s "$WORK/read.sql" "$MIGS/005_link.sql"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 005_link.sql)"
sends "a listed file that is a link is refused" 'refuse|False|*|*|*005_link.sql*link*' "$T"
rm -f "$MIGS/005_link.sql"

talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="Would push these migrations:
 001_first.sql"
sends "a dry run whose list cannot be read is refused" 'refuse|False|True|*|*list*could not be read*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql | sed 's/001_first.sql"/002_note.sql"/')"
sends "a dry run whose two lists disagree is refused" 'refuse|False|True|*|*list*could not be read*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql | sed 's/"seeds":\[\]/"seeds":["seed.sql"]/')"
sends "a dry run that lists a seed is refused" 'refuse|False|True|*|*list*could not be read*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" err=1
sends "a dry run that failed is no dry run" 'refuse|False|True|*|*no dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$WORK/elsewhere" out="$(dry_out 001_first.sql)"
sends "a dry run of another directory is no dry run of this one" 'refuse|False|True|*|*no dry run*' "$T"
talk "$T" s2 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run of another session is no dry run of this one" 'refuse|False|True|*|*no dry run*' "$T"
talk "$T" s1 cmd="$DRY 2>&1 | tail -15" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run piped into another command is not the whole of its command, so it does not count" 'refuse|False|True|*|*no dry run*' "$T"
talk "$T" s1 cmd="$DRY --db-url postgresql://u:p@db.other-host.example/app" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run of another database by its address does not count" 'refuse|False|True|*|*no dry run*' "$T"
talk "$T" s1 cmd="$DRY --include-all" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run with --include-all does not cover a push without it" 'refuse|False|True|*|*--include-all*' "$T"
sends "a dry run with --include-all covers a push with it" "$PASSES" "$T" "supabase db push --include-all"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run without --include-all does not cover a push with it" 'refuse|False|True|*|*--include-all*' "$T" "supabase db push --include-all"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase migration repair --status reverted 003"
sends "a migration repair sent after the dry run makes it stale" 'refuse|False|True|*|*repair*after*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase migration list"
sends "a migration list sent after the dry run does not (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase migration --linked repair --status reverted 003"
sends "a migration repair with a flag between its two words makes it stale" 'refuse|False|True|*|*repair*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db --debug reset"
sends "and so does a db reset with a flag between its two words" 'refuse|False|True|*|*reset*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="npx supabase@latest migrations --db-url postgresql://u:p@db.other-host.example/app down --last 1"
sends "and a migration down behind a flag that takes a value, through npx at a named version" 'refuse|False|True|*|*down*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="cd app && supabase --workdir . migration --debug repair --status applied 001"
sends "and a repair with a flag between its words, beside a cd" 'refuse|False|True|*|*repair*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase migration --linked list"
sends "a migration list with a flag between its words does not (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db --debug lint"
sends "nor does a db lint with a flag between its words (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase migration repair --status reverted 003" thentool=Monitor
sends "a migration repair sent through the Monitor tool after the dry run makes it stale" 'refuse|False|True|*|*repair*after*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db reset --linked" thentool=Monitor
sends "and so does a reset sent through it" 'refuse|False|True|*|*db reset*after*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="tail -f build.log" thentool=Monitor
sends "a command sent through the Monitor tool that repairs nothing does not (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase migration repair --status reverted 003" thentool=Read
sends "a tool that carries no shell command is not read as one" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" tool=Monitor
sends "a dry run sent through the Monitor tool is no dry run" 'refuse|False|True|*|*no dry run*' "$T"
cat > "$WORK/same-lists.py" <<'PY'
import importlib.util, os, re, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("ap", sys.argv[1])
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)
if not os.path.isfile(sys.argv[2]):
    print("no mod")
    raise SystemExit
with open(sys.argv[2], encoding="utf-8", errors="replace") as f:
    line = re.search(r"COMMAND_TOOLS[^=]*=\s*\{([^}]*)\}", f.read())
mod = dict(re.findall(r"(\w+):\s*'(\w+)'", line.group(1))) if line else None
if not mod or mod != dict(ap.COMMAND_TOOLS):
    print("the mod lists " + repr(mod) + ", the hooks " + repr(dict(ap.COMMAND_TOOLS)))
    raise SystemExit
spec = importlib.util.spec_from_file_location("sd", sys.argv[3])
sd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sd)
with open(sys.argv[4], encoding="utf-8", errors="replace") as f:
    block = re.search(r"const UNREAD_TOOLS[^=]*=\s*\{(.*?)\n\}", f.read(), re.S)
unread = dict(re.findall(r"(\w+): \{ what: '([^']*)'", block.group(1))) if block else None
ours = {name: what for name, (what, _) in sd.NIGHT_UNREAD.items()}
if not unread or unread != ours:
    print("the mod refuses unread " + repr(unread) + ", the reader " + repr(ours))
    raise SystemExit
spec = importlib.util.spec_from_file_location("calls", sys.argv[5])
calls = importlib.util.module_from_spec(spec)
spec.loader.exec_module(calls)
with open(sys.argv[6], encoding="utf-8", errors="replace") as f:
    line = re.search(r"SUPABASE_VALUED[^=]*=\s*new Set\(\[([^\]]*)\]\)", f.read())
valued = set(re.findall(r"'([^']+)'", line.group(1))) if line else set()
ours = set(calls.SUPABASE_VALUED)
print("same" if valued == ours else "the mod's Supabase flags that take a value are " + repr(sorted(valued)) + ", the hooks' " + repr(sorted(ours)))
PY
cat > "$WORK/same-changes.py" <<'PY'
import importlib.util, os, re, sys
sys.dont_write_bytecode = True


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    return lib


if not os.path.isfile(sys.argv[1]):
    print("no mod")
    raise SystemExit
with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
    block = re.search(r"DATABASE_CHANGE_CASES[^=]*=\s*\[(.*?)\n\]", f.read(), re.S)
cases = re.findall(r"'([^']+)'", block.group(1)) if block else []
if len(cases) < 10:
    print("only " + str(len(cases)) + " cases could be read from the mod's list")
    raise SystemExit
sd, calls, sw = load("sd", sys.argv[2]), load("calls", sys.argv[3]), load("sw", sys.argv[4])
for command in cases:
    found = calls.bash_findings(command, lambda q: None, sw, "/proj")
    counted = [f for f in found if calls.night_client(f) in sd.COUNTED_AS_A_CHANGE]
    if len(counted) != 1:
        print("the reader finds " + str(len(counted)) + " database changes in: " + command)
        raise SystemExit
print("same " + str(len(cases)))
PY
got="$(python3 -I -B "$WORK/same-changes.py" "$DIR/../mods/scope-modes/tests/database-change-cases.ts" "$LIB" "$DIR/lib/db-write-calls.py" "$DIR/lib/shell-words.py")"
SAME_CHANGES="the reader finds one database change in every command the sleep guard's tests hold it to count as one"
case "$got" in
  "same "*) check "$SAME_CHANGES" ok ;;
  "no mod") echo "unmeasured: $SAME_CHANGES: no mods/scope-modes/tests/database-change-cases.ts beside this suite's folder" ;;
  *) check "$SAME_CHANGES" "${got:0:400}" ;;
esac
got="$(python3 -I -B "$WORK/same-lists.py" "$DIR/lib/db-apply-approval.py" "$DIR/../mods/scope-modes/hooks/commandtools.ts" "$LIB" "$DIR/../mods/scope-modes/hooks/nightdatabase.ts" "$DIR/lib/db-write-calls.py" "$DIR/../mods/scope-modes/hooks/nobuild.ts")"
SAME_LISTS="the tools read for a shell command, the connector tools refused unread and the Supabase flags that take a value are the ones the sleep guard lists"
case "$got" in
  same) check "$SAME_LISTS" ok ;;
  "no mod") echo "unmeasured: the tools read for a shell command, the connector tools refused unread and the Supabase flags that take a value, against the sleep guard's lists: no mods/scope-modes/hooks/commandtools.ts beside this suite's folder" ;;
  *) check "$SAME_LISTS" "${got:0:400}" ;;
esac

talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a push to another database by its address is refused" 'refuse|False|False|*|*--db-url*' "$T" "supabase db push --db-url postgresql://u:p@db.other-host.example/app"
sends "a push that includes the seed is refused" 'refuse|False|False|*|*--include-seed*' "$T" "supabase db push --include-seed"
sends "a push that includes roles is refused" 'refuse|False|False|*|*--include-roles*' "$T" "supabase db push --include-roles"
sends "a push with --linked written as off is refused" 'refuse|False|False|*|*--linked*' "$T" "supabase db push --linked=false"
sends "a push to the database on this Mac goes ahead" "$PASSES" "$NONE_T" "supabase db push --local"
sends "a push naming both --local and --linked is not local" 'refuse|*' "$NONE_T" "supabase db push --local --linked"
sends "a dry run goes ahead" "$PASSES" "$NONE_T" "supabase db push --dry-run"
sends "a push beside another command is refused as not the whole of its command" 'refuse|False|True|run supabase db push|*not the whole*' "$T" "supabase db push && echo done"
sends "a push piped into another command is refused as not the whole of its command" 'refuse|False|True|run supabase db push|*not the whole*' "$T" "supabase db push 2>&1 | tail -5"
sends "a push in a command the reader cannot read is refused" 'refuse|False|*' "$T" 'eval "$RUNNER supabase db push"'
lacks() {
  local label="$1" phrase="$2" got; shift 2
  got="$(night "$@")"
  case "$got" in *"$phrase"*) check "$label" "it says: ${got:0:400}" ;; refuse*) check "$label" ok ;; *) check "$label" "wanted a refusal, got ${got:0:300}" ;; esac
}
sends "a lone push run by a path to the CLI is refused, naming the path and the CLI by its name alone" 'refuse|False|True|run supabase db push|*./node_modules/.bin/supabase*by its name alone*' "$T" "./node_modules/.bin/supabase db push"
lacks "and it is not called part of a longer command" "not the whole" Bash "$(bash_in "./node_modules/.bin/supabase db push")" "$PROJ" "$T"
sends "a lone push whose --workdir starts with ~ is refused, naming the value and a way without the flag" 'refuse|False|True|run supabase db push|*--workdir (~/app)*cd to that folder*with no --workdir*' "$T" "supabase db push --workdir ~/app"
lacks "and it is not called part of a longer command either" "not the whole" Bash "$(bash_in "supabase db push --workdir ~/app")" "$PROJ" "$T"
lacks "nor is it told to send the push with only cd before it and the same flag" "the push's own flags" Bash "$(bash_in "supabase db push --workdir ~/app")" "$PROJ" "$T"
sends "a lone push whose --workdir names no folder is refused the same way" 'refuse|False|True|run supabase db push|*--workdir*names no folder*with no --workdir*' "$T" "supabase db push --workdir="
sends "a push started through npx is refused as not the whole of its command, which names a program that starts it" 'refuse|False|True|run supabase db push|*not the whole*a program that starts*' "$T" "npx supabase db push"
for fetched in "npx supabase@latest db push" "npx --yes supabase@latest db push" "bunx supabase@2.1.0 db push" "pnpm dlx supabase@latest db push" "pnpm dlx supabase db push"; do
  sends "a push started as '$fetched' is read as a push, and refused as not the whole of its command" 'refuse|False|True|run supabase db push|*not the whole*a program that starts*' "$T" "$fetched"
done

AGENT_DIR="$WORK/t/subagents"
mkdir -p "$AGENT_DIR"
talk "$AGENT_DIR/agent-a1b2c3.jsonl" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
cp "$NONE_T" "$WORK/t.jsonl"
sends "a subagent's push is judged by the dry run in its own transcript, beside the session's" "$PASSES" "$WORK/t.jsonl" "supabase db push" "$PROJ" a1b2c3
sends "the session's own push is not judged by a subagent's dry run" 'refuse|False|True|*|*no dry run*' "$WORK/t.jsonl"
sends "an agent id that is no plain name reads no file and is refused" 'refuse|False|False|*|*agent*' "$WORK/t.jsonl" "supabase db push" "$PROJ" "../t/subagents/agent-a1b2c3"
talk "$WORK/t.jsonl" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a subagent's push after the session's dry run goes ahead when its own transcript is read (the control)" "$PASSES" "$WORK/t.jsonl" "supabase db push" "$PROJ" a1b2c3
sends "a subagent's push is refused when its own transcript is not there" 'refuse|False|False|*|*transcript of the agent that sends it could not be found*' "$WORK/t.jsonl" "supabase db push" "$PROJ" nosuchagent
chmod 000 "$AGENT_DIR/agent-a1b2c3.jsonl"
sends "a subagent's push is refused when its own transcript cannot be read" 'refuse|False|False|*|*transcript of the agent that sends it could not be read*' "$WORK/t.jsonl" "supabase db push" "$PROJ" a1b2c3
chmod 644 "$AGENT_DIR/agent-a1b2c3.jsonl"
mkdir -p "$WORK/outside"
talk "$WORK/outside/agent-linked1.jsonl" s1 cmd="echo hello" cwd="$PROJ" at=-100 out="hello"
ln -s "$WORK/outside/agent-linked1.jsonl" "$AGENT_DIR/agent-linked1.jsonl"
sends "a subagent's push is refused when its own transcript is a link" 'refuse|False|False|*|*transcript of the agent that sends it is a link*' "$WORK/t.jsonl" "supabase db push" "$PROJ" linked1
rm -f "$AGENT_DIR/agent-linked1.jsonl"
mkdir -p "$AGENT_DIR/workflows/run1"
talk "$AGENT_DIR/workflows/run1/agent-wfpush.jsonl" s1 cmd="echo hello" cwd="$PROJ" at=-100 out="hello"
sends "a workflow agent's push finds its own transcript below the agents folder" "$PASSES" "$WORK/t.jsonl" "supabase db push" "$PROJ" wfpush
cp "$NONE_T" "$WORK/t.jsonl"
talk "$AGENT_DIR/workflows/run1/agent-wfpush.jsonl" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a workflow agent's push is judged by the dry run in its own transcript" "$PASSES" "$WORK/t.jsonl" "supabase db push" "$PROJ" wfpush
rm -rf "$AGENT_DIR/workflows"
sends "a transcript that is not there is refused" 'refuse|False|*' "$WORK/absent.jsonl"

run() { expect "$1" "$2" Bash "$(bash_in "$3")" "${4:-$PROJ}" "$NONE_T"; }
run "supabase migration up, which goes to the database on this Mac, goes ahead" "$PASSES" "supabase migration up"
run "supabase migration up --local goes ahead" "$PASSES" "supabase migration up --local"
run "supabase migration up of the linked project is refused, naming supabase db push" 'refuse|False|True|run supabase migration up|*supabase db push*' "supabase migration up --linked"
run "supabase migration up of a database by its address is refused" 'refuse|False|True|run supabase migration up|*' "supabase migration up --db-url postgresql://u:p@db.other-host.example/app"
run "supabase migration down of the linked project is refused as deleting" 'refuse|True|False|run supabase migration down|*' "supabase migration down --linked --last 1 --yes"
run "supabase migration down --local goes ahead" "$PASSES" "supabase migration down --local --last 1"
run "supabase migration list goes ahead" "$PASSES" "supabase migration list"
run "supabase migration repair keeps its answer: this reader refuses nothing" "$PASSES" "supabase migration repair --status applied 001"
run "supabase db reset keeps its answer: this reader refuses nothing" "$PASSES" "supabase db reset --linked"
run "a function deploy keeps its answer: this reader refuses nothing" "$PASSES" "supabase functions deploy f --no-verify-jwt"

run "a delete sent with supabase db query is refused" 'refuse|True|False|run a statement with db query|*deletes data*delete from runs*' "supabase db query --linked 'delete from runs'"
run "an update sent with supabase db query goes ahead" "$PASSES" "supabase db query --linked 'update runs set a = 1'"
run "a read sent with supabase db query goes ahead" "$PASSES" "supabase db query --linked 'select 1'"
run "a delete sent to the database on this Mac goes ahead" "$PASSES" "supabase db query --local 'delete from runs'"
run "a delete sent with no word on where is refused" 'refuse|True|*' "supabase db query 'delete from runs'"
run "a delete in a file sent with supabase db query is refused" 'refuse|True|False|*|*delete from a*' "supabase db query --linked -f $WORK/delete.sql"
run "a read in a file sent with supabase db query goes ahead" "$PASSES" "supabase db query --linked -f $WORK/read.sql"
run "a file sent with supabase db query beside another command cannot be told" 'refuse|False|False|*' "supabase db query --linked -f $WORK/read.sql && echo done"
run "a statement held in a variable cannot be told" 'refuse|False|False|*' 'supabase db query --linked "$SQL"'
run "a delete beside a local one is still refused" 'refuse|True|*' "supabase db query --local 'select 1' && supabase db query --linked 'delete from runs'"
run "a subcommand of supabase db the reader does not know cannot be told" 'refuse|False|False|*' "supabase db frobnicate --linked"

run "a delete sent with psql is refused" 'refuse|True|False|run a statement with psql|*deletes data*' "psql \"\$DATABASE_URL\" -c 'delete from runs'"
run "a truncate sent with psql to an address on this Mac is refused: the address does not say where it goes" 'refuse|True|*' "psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -c 'truncate runs'"
run "an update sent with psql goes ahead" "$PASSES" "psql \"\$DATABASE_URL\" -c 'update runs set a = 1'"
run "a read sent with psql goes ahead" "$PASSES" "psql -c 'select 1'"
run "a file sent with psql cannot be told" 'refuse|False|False|*' "psql -f $WORK/read.sql"
run "psql reading its input cannot be told" 'refuse|False|False|*' "psql"
run "a psql statement held in a variable cannot be told" 'refuse|False|False|*' 'psql -c "$SQL"'
run "a psql the reader cannot read cannot be told" 'refuse|False|*' 'eval "$RUNNER psql -c x"'
run "a delete sent through another client is not this reader's to refuse" "$PASSES" "sqlite3 app.db 'delete from runs'"
run "a command that only names psql in a message goes ahead" "$PASSES" "git commit -m 'psql was slow, supabase too'"
run "a command naming no database client goes ahead" "$PASSES" "ls -la && rm -rf build"
run "a quoted program name is read as the shell runs it" 'refuse|True|*' "'psql' -c 'delete from runs'"

talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 002_note.sql 003_drop.sql)"
sends "a push by a path to the CLI in node_modules is refused, saying to send it by its name alone" 'refuse|False|True|run supabase db push|*by a path to the CLI*by its name alone*' "$T" "./node_modules/.bin/supabase db push"
sends "a push by a path with no dot before it is refused the same way" 'refuse|False|True|run supabase db push|*by a path to the CLI*by its name alone*' "$T" "node_modules/.bin/supabase db push"
sends "a push by a CLI in the folder is refused the same way" 'refuse|False|True|run supabase db push|*by a path to the CLI*by its name alone*' "$T" "./supabase db push"
sends "a push by a CLI under the home folder is refused the same way" 'refuse|False|True|run supabase db push|*by a path to the CLI*by its name alone*' "$T" "~/bin/supabase db push"
sends "a push by a CLI in a Cellar folder is refused the same way" 'refuse|False|True|run supabase db push|*by a path to the CLI*by its name alone*' "$T" "/opt/homebrew/Cellar/supabase/2.50.0/bin/supabase db push"
run "a delete sent with supabase db query by a path to the CLI is refused" 'refuse|True|False|run a statement with db query|*deletes data*' "./node_modules/.bin/supabase db query 'delete from runs' --linked"
run "supabase migration down by a path to the CLI is refused as deleting" 'refuse|True|False|run supabase migration down|*' "node_modules/.bin/supabase migration down --linked"
run "a delete sent with psql by its full path is refused" 'refuse|True|False|run a statement with psql|*deletes data*' "/opt/homebrew/opt/libpq/bin/psql -c 'delete from runs'"
run "a delete sent with a psql in the folder is refused" 'refuse|True|*' "./psql -c 'delete from runs'"
run "a migration up run by a path to the CLI is refused, naming the path and the CLI by its name alone" 'refuse|False|True|run supabase migration up|*./node_modules/.bin/supabase*by its name alone*' "./node_modules/.bin/supabase migration up"
lacks "and it is not said to go to a database that is not on this Mac" "not on this Mac" Bash "$(bash_in "./node_modules/.bin/supabase migration up")" "$PROJ" "$NONE_T"
run "a read sent with psql by its full path goes ahead" "$PASSES" "/opt/homebrew/opt/libpq/bin/psql -c 'select 1'"
run "a dry run by a path to the CLI goes ahead, being no push" "$PASSES" "./node_modules/.bin/supabase db push --dry-run"
run "a script handed a client's name as an argument goes ahead" "$PASSES" "bash ./notes.sh psql 'was slow'"
run "a script whose name only ends in a client's name is not read as the client" "$PASSES" "./run-psql -c 'delete from runs'"
talk "$T" s1 cmd="./node_modules/.bin/supabase db push --dry-run" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run by a path to the CLI is no dry run" 'refuse|False|True|*|*no dry run*' "$T"

SAID='apply database changes with supabase db push'
DATABASE_SAID="$SAID" run "a call the guard counts as a database change, in which the reader finds nothing to judge, is refused" 'refuse|False|False|run a database command|*found no*' "ls -la"
DATABASE_SAID="$SAID" run "the same where a client is only named in an argument" 'refuse|False|False|run a database command|*found no*' "echo supabase db push"
DATABASE_SAID="$SAID" run "a push the guard counts and the reader judges as going to this Mac goes ahead" "$PASSES" "supabase db push --local"
DATABASE_SAID="$SAID" run "a migration up the guard counts and the reader judges goes ahead" "$PASSES" "supabase migration up"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
DATABASE_SAID="$SAID" sends "a push the guard counts and the reader reads as deleting nothing goes ahead" "$PASSES" "$T"
ONE="[\"$SAID\"]"
TWO="[\"$SAID\", \"$SAID\"]"
UP_TOO="[\"$SAID\", \"apply database changes with supabase migration up\"]"
DATABASE_LIST="$ONE" sends "a push the guard counts in a list and the reader reads as deleting nothing goes ahead" "$PASSES" "$T"
DATABASE_LIST="$ONE" run "a push the guard counts behind a word the reader does not read through is refused" 'refuse|False|False|run a database command|*found no*' "chronic supabase db push --local"
DATABASE_LIST="$ONE" run "one the guard counts behind a launcher is refused the same way" 'refuse|False|False|run a database command|*found no*' "pnpm supabase db push --local"
DATABASE_LIST="$TWO" run "two changes the guard counts, of which the reader finds one, are refused" 'refuse|False|False|run a database command|*counts 2 database changes*found only 1*' "supabase db push --local"
DATABASE_LIST="$UP_TOO" run "two changes the guard counts, both of which the reader judges, go ahead" "$PASSES" "supabase db push --local && supabase migration up --local"
DATABASE_LIST="$ONE" run "a push with a word cut by a quote, which the reader reads twice, is found once and goes ahead" "$PASSES" 'supabase db pu"sh" --local'
DATABASE_LIST="$TWO" run "and its two readings are never counted as two changes" 'refuse|False|False|run a database command|*found only 1*' 'supabase db pu"sh" --local'
DATABASE_LIST="$ONE" run "a push beside a word cut by a quote, which both readings find, goes ahead" "$PASSES" 'echo x"y" && supabase db push --local'
DATABASE_LIST="$TWO" run "and the one push both readings find is never two changes" 'refuse|False|False|run a database command|*found only 1*' 'echo x"y" && supabase db push --local'
DATABASE_LIST='[]' run "an empty list counts nothing" "$PASSES" "ls -la"
run "a migration up through npx, which goes to the database on this Mac, goes ahead" "$PASSES" "npx supabase migration up"
run "and one through npx with a flag of its own" "$PASSES" "npx -y supabase migration up"
DATABASE_LIST="$ONE" run "a push through bunx to the database on this Mac goes ahead" "$PASSES" "bunx supabase db push --local"
run "a migration up through pnpx, which goes to the database on this Mac, goes ahead as through npx" "$PASSES" "pnpx supabase migration up"
run "and one through pnpx with a flag of its own" "$PASSES" "pnpx -y supabase migration up"
run "and one through pnpx at a named version" "$PASSES" "pnpx supabase@latest migration up"
DATABASE_LIST="$ONE" run "a push through pnpx to the database on this Mac goes ahead" "$PASSES" "pnpx supabase db push --local"
run "a migration up through pnpx to the linked database is still refused" 'refuse|False|True|run supabase migration up|*not on this Mac (it carries --linked)*' "pnpx supabase migration up --linked"
run "and so is one through pnpx to a database by its address" 'refuse|False|True|run supabase migration up|*not on this Mac (it carries --db-url)*' "pnpx supabase migration up --db-url postgresql://u:p@db.other-host.example/app"
run "a migration up behind a pnpx flag that takes a value is not read as local" 'refuse|False|*' "pnpx --package x supabase migration up"
run "nor is one behind a package pnpx is told to fetch by -p" 'refuse|False|*' "pnpx -p x supabase migration up"
for fetcher in npx pnpx bunx "pnpm dlx"; do
  run "a migration up through $fetcher at a version written as a number goes ahead" "$PASSES" "$fetcher supabase@2.1.0 migration up"
  for flag in -y --yes --no --no-install -q --quiet -s --silent --verbose --offline --prefer-offline --bun; do
    run "a migration up through $fetcher behind a flag known to take no value goes ahead: $flag" "$PASSES" "$fetcher $flag supabase migration up"
  done
  for flag in --package=x -p=x --call=x -c --shell-mode -p --package --call -C --dir --filter --reporter -w --workspace --cwd --registry --not-a-flag-we-know \
    --registry=https://example.com/supabase --prefix=apps/supabase --workspace=packages/supabase -C/supabase; do
    run "a migration up behind a flag that has $fetcher fetch another package, hands its words to a shell, or may take the next word as its value, is not read as local: $flag" 'refuse|False|True|run supabase migration up|*not sent as its own command*' "$fetcher $flag supabase migration up"
  done
done
run "a push through pnpx to the linked database is refused as not the whole of its command, as through npx" 'refuse|False|True|run supabase db push|*not the whole*' "pnpx supabase db push --linked"
run "and so is one through pnpx that names no database" 'refuse|False|True|run supabase db push|*not the whole*' "pnpx supabase db push"
run "a delete sent by db query through pnpx to the linked database is refused" 'refuse|True|False|run a statement with db query|*' "pnpx supabase db query --linked 'delete from runs'"
run "a delete sent by psql through pnpx is refused" 'refuse|True|False|run a statement with psql|*' "pnpx psql -c 'delete from runs'"
run "a shell that pnpx starts to run a push to the linked database is refused" 'refuse|False|*' "pnpx -c 'supabase db push --linked'"
run "a migration up through npx to the linked database is still refused" 'refuse|False|True|run supabase migration up|*not on this Mac*' "npx supabase migration up --linked"
run "a migration up behind an npx flag that takes a value is not read as local" 'refuse|False|*' "npx --package x supabase migration up"
run "a migration up of the linked database through npx at a named version is refused" 'refuse|False|True|run supabase migration up|*not on this Mac*' "npx supabase@latest migration up --linked"
run "and so is one through pnpm dlx" 'refuse|False|True|run supabase migration up|*not on this Mac*' "pnpm dlx supabase@latest migration up --linked"
run "a migration up through npx at a named version, which goes to the database on this Mac, goes ahead" "$PASSES" "npx supabase@latest migration up"
run "a migration up to a database by its address is said to go to one that is not on this Mac, naming the flag" 'refuse|False|True|run supabase migration up|*not on this Mac (it carries --db-url)*' "supabase migration up --db-url postgresql://u:p@db.other-host.example/app"
while IFS= read -r beside; do
  run "a migration up beside another command that names a client is still refused, as beside it: $beside" 'refuse|False|True|run supabase migration up|*another command in the call names a database client*send `supabase migration up` alone*' "$beside"
  lacks "and it is not said to go to a database that is not on this Mac: $beside" "not on this Mac" Bash "$(bash_in "$beside")" "$PROJ" "$NONE_T"
done <<'BESIDE'
psql -c 'select 1' && supabase migration up
supabase migration up && supabase db push
BESIDE
while IFS= read -r through; do
  run "a migration up another program runs is still refused, as one not sent as its own command: $through" 'refuse|False|True|run supabase migration up|*not sent as its own command*send `supabase migration up` alone*' "$through"
  lacks "and it is not said to go to a database that is not on this Mac: $through" "not on this Mac" Bash "$(bash_in "$through")" "$PROJ" "$NONE_T"
  lacks "nor to have another command beside it: $through" "another command in the call" Bash "$(bash_in "$through")" "$PROJ" "$NONE_T"
done <<'THROUGH'
bash -c 'supabase migration up'
doppler run -- supabase migration up
THROUGH
while IFS= read -r filled; do
  run "a run whose words the shell fills in from the names of files, which may be a target flag, is not read as local: $filled" 'refuse|False|True|run supabase migration up|*its words are filled in as it runs*' "$filled"
done <<'FILLED'
supabase migration up --linke?
supabase migration up --linke[d]
mkdir -p -- --linked && supabase migration up --linke?
npx supabase migration up *
supabase start && supabase migration up "--linke"?
git add supabase && supabase migration up --linke{d..d}
supabase migration up --linke{d..d}
pnpx supabase migration up --linke{d..d}
supabase migration up {--linked,}
supabase migration up --linked(N)
supabase migration up apps(N)
supabase migration up --linke^x
supabase migration up --linkedd#
supabase migration up --workdir apps/[ab]
FILLED
run "a run in braces is still read as the run it holds" "$PASSES" "{ supabase migration up; }"
run "and so is one in a subshell" "$PASSES" "(supabase migration up)"
run "and one whose output goes to a file" "$PASSES" "supabase migration up > out.txt"
run "and one with a comment after it" "$PASSES" "supabase migration up # apply it here"
run "and one with a pattern that starts with a plain folder name, which cannot become a flag" "$PASSES" "supabase migration up --workdir apps/*"
run "and one with a pattern inside quotes" "$PASSES" "supabase migration up --workdir 'apps/{a}'"
run "a migration up through npx behind a double dash goes ahead" "$PASSES" "npx -- supabase migration up"
run "a harmless command with a variable in it is said to make the call more than plain words, and the run is not said to be another program's" 'refuse|False|True|run supabase migration up|*holds more than plain words*send `supabase migration up` alone*' 'echo "supabase $TARGET" && supabase migration up'
run "a run handed to a shell in one quoted word is said to be run by another program, not to be beside one" 'refuse|False|True|run supabase migration up|*not sent as its own command*' "pnpx -c 'supabase migration up --linked'"
run "a migration up of the linked project beside another command is said to go to one that is not on this Mac" 'refuse|False|True|run supabase migration up|*not on this Mac (it carries --linked)*' "supabase start && supabase migration up --linked"
while IFS= read -r beside; do
  [ -n "$beside" ] || continue
  run "a run on this Mac beside commands that reach no database goes ahead: $beside" "$PASSES" "$beside"
done <<'RUNS'
supabase start && supabase migration up
cd ~/code/supabase && supabase migration up
echo supabase; supabase migration up
supabase db push --local && git add supabase/migrations
cd supabase && supabase migration up
supabase migration up && echo "supabase done"
supabase status && supabase db push --local && git status && git commit -m "supabase migrations"
mkdir -p supabase/migrations && supabase migration up
make build && supabase migration up
supabase db push --local && rm -rf build
pnpx supabase start && pnpx supabase migration up && git add supabase/migrations/*.sql
echo "psql is not run here" && sleep 1 && ls supabase && pwd && true && supabase migration up
supabase start -x studio && supabase migration up
supabase start --exclude studio,imgproxy && supabase migration up
supabase status --override-name api.url=API_URL && supabase migration up
git diff supabase/migrations && supabase migration up
git diff --stat supabase/migrations/*.sql && supabase migration up
ls supabase/* && supabase migration up
git commit -m "*** supabase? ***" && supabase migration up
cd supabase && supabase migration up 2>&1
cd supabase || true; supabase migration up
pnpx supabase migration up --workdir apps/*
pnpx supabase migration up --workdir "my apps/one" 2>&1
RUNS
while IFS= read -r beside; do
  [ -n "$beside" ] || continue
  run "a run on this Mac beside a command that reaches a live database, or that cannot be read, is still refused: $beside" 'refuse|*' "$beside"
done <<'REFUSED'
supabase start && supabase migration up --linked
supabase start && supabase db push
supabase start && supabase db push --linked
echo supabase && supabase db push --db-url postgresql://u:p@db.other-host.example/app
cd supabase && supabase migration up --project-ref abcdefghijklmnopqrst
supabase link --project-ref abcdefghijklmnopqrst && supabase migration up
git add supabase/migrations && psql -c "delete from runs"
supabase start && supabase db query --linked "delete from runs"
echo() { "$@"; }; echo supabase db push --linked && supabase migration up
alias go='supabase db push --linked'; supabase migration up
trap 'supabase db push --linked' EXIT; supabase migration up
python3 -c 'import os; os.system("psql -c \"delete from t\"")' && supabase migration up
echo "supabase db push --linked" | sh; supabase migration up
git -c alias.x='!supabase db push --linked' x && supabase migration up
echo "supabase $TARGET" && supabase migration up
./echo supabase db push --linked && supabase migration up
npm run supabase:deploy && supabase migration up
make deploy && echo supabase && supabase migration up
supabase start && ./node_modules/.bin/supabase migration up
supabase start && cat list.txt | xargs supabase migration up
supabase migration up && bash supabase/deploy.sh
supabase functions deploy f && supabase migration up
supabase db reset --linked && supabase migration up
echo supabase > >(psql -c "delete from runs") && supabase migration up
FOO=1 echo supabase && supabase migration up
git grep -Opsql supabase && supabase migration up
supabase stop --no-backup && supabase migration up
echo "supabase db push --linked" > .git/hooks/pre-commit && git commit -m x && supabase migration up
printf 'psql -c "delete from runs"\n' >> .husky/pre-commit; git commit -m x; supabase migration up
echo *(e:'supabase db push --linked':) && supabase migration up
echo =(supabase db push --linked) && supabase migration up
echo `supabase db push --linked` && supabase migration up
echo <(supabase db push --linked) && supabase migration up
/bin/echo supabase && supabase migration up
command echo supabase && supabase migration up
git -C ../supabase commit -m x && supabase migration up
git --exec-path=./supabase status && supabase migration up
git push supabase main && supabase migration up
alias echo='sh -c'; echo "supabase db push --linked"; supabase migration up
alias -g start='db push --linked'; supabase start; supabase migration up
make build && supabase start && supabase migration up
export GIT_EXTERNAL_DIFF=./deploy.sh; git diff supabase; supabase migration up
supabase start --linked && supabase migration up
supabase status --project-ref abcdefghijklmnopqrst && supabase migration up
supabase start && pnpx supabase migration up --linked
pnpx supabase start && pnpx -p x supabase migration up
cd supabase && pnpx supabase db push
if true; then echo supabase; fi; make deploy; supabase migration up
git diff --output=.husky/pre-commit supabase && git commit -m x && supabase migration up
git diff --ext-diff supabase && supabase migration up
cd supabase && SUPABASE_DB_URL=postgres://h/d supabase migration up
echo supabase && env SUPABASE_DB_URL=postgres://h/d supabase migration up
supabase start && PGHOST=db.other-host.example supabase migration up
echo supabase && command supabase migration up
printf -v PATH '%s' ./supabase/bin && supabase migration up
git diff --out=.husky/pre-commit supabase && git commit -m x && supabase migration up
FOO=1 supabase start && supabase migration up
mkdir -p -- --output=.husky/pre-commit && git diff --outpu?=.husky/pre-commi? supabase && git commit -m x && supabase migration up
git diff */* supabase && git commit -m x && supabase migration up
git diff ?-output=x supabase && supabase migration up
git diff "--out"*/pre-commit supabase && supabase migration up
git diff \--out*/pre-commit supabase && supabase migration up
printf -? PATH supabase && supabase migration up
printf -: -v PATH /tmp/evil && echo supabase && supabase migration up
printf -:v PATH /tmp/evil && git add supabase && supabase migration up
printf %d PATH=0 && echo supabase && supabase migration up
printf %d HOME=0 && supabase start && supabase migration up
printf supabase && supabase migration up
supabase status -o env --override-name "api.url=true; psql -h prod -c 'delete from runs'; y" > .husky/pre-commit && git commit -m x && supabase migration up
supabase start >> .git/hooks/pre-commit && supabase migration up
supabase status &> .git/hooks/pre-commit && supabase migration up
echo {psql,a} && supabase migration up
echo psql[a] && supabase migration up
echo psql^a && supabase migration up
echo psql# && supabase migration up
echo psql <<< x && supabase migration up
echo psql < x && supabase migration up
pnpx supabase migration up >| f --linked
pnpx supabase migration up <-> --linked
pnpx supabase migration up > out.txt
git add supabase && supabase migration up <-> --linked
git add supabase && supabase migration up >| f --linked
git add supabase && supabase migration up >! f --linked
git add supabase && supabase migration up > .git/hooks/pre-commit
git add supabase && supabase migration up =ls
git add supabase && supabase migration up ~name
git add supabase && supabase migration up \--workdir x
git add supabase && supabase migration up "$X"
cd supabase & supabase migration up
echo supabase | supabase migration up
supabase start && supabase config push migration up
supabase start && supabase functions deploy migration up
supabase start && supabase secrets set migration up
supabase config push migration up && supabase migration up
supabase migration up >| f --linked
supabase migration up >! f --linked
supabase migration up <-> --linked
supabase migration up >&| f --linked
supabase migration up >>&| f --linked
npx supabase migration up >&| f --linked
npx --registry=https://example.com/supabase migration up
pnpx --prefix=apps/supabase migration up
bunx --cwd=apps/supabase migration up
pnpm dlx --workspace=packages/supabase migration up
npx --registry=https://example.com/supabase db push --local
supabase start -x studio --linked && supabase migration up
supabase start -x studio db push && supabase migration up
supabase -x start db push && supabase migration up
env git add supabase/migrations && supabase migration up
FOO=1 git add supabase/migrations && supabase migration up
./git add supabase/migrations && supabase migration up
git && supabase start && supabase migration up
git commit -m 'use `supabase`' && supabase migration up
echo supabase! && supabase migration up
REFUSED
UNKNOWN_BESIDE='make deploy && echo supabase && supabase migration up'
run "a migration up beside a command the reader does not know, in a call that names a client outside the run, is refused in words that are true of it" 'refuse|False|True|run supabase migration up|*does not know to reach no database (make deploy)*names a database client outside the run*send `supabase migration up` alone*' "$UNKNOWN_BESIDE"
lacks "and no other command is said to name a database client, since make deploy names none" "another command in the call names a database client" Bash "$(bash_in "$UNKNOWN_BESIDE")" "$PROJ" "$NONE_T"
lacks "nor is it said to go to a database that is not on this Mac" "not on this Mac" Bash "$(bash_in "$UNKNOWN_BESIDE")" "$PROJ" "$NONE_T"
run "the same is said of one beside supabase start and a command the reader does not know" 'refuse|False|True|run supabase migration up|*does not know to reach no database (make build)*names a database client outside the run*' "make build && supabase start && supabase migration up"
while IFS= read -r OPERATOR; do
  run "a migration up in a call that holds a redirection the shell reads another way is refused in words that are true of it: supabase migration up $OPERATOR f" 'refuse|False|True|run supabase migration up|*holds `'"$OPERATOR"'`, which the shell and this reader take in different ways*send `supabase migration up` alone*' "supabase migration up $OPERATOR f"
  lacks "and it is not said that another program or a shell runs it: $OPERATOR" "another program or a shell runs it" Bash "$(bash_in "supabase migration up $OPERATOR f")" "$PROJ" "$NONE_T"
done <<'OPERATORS'
>|
>&|
>!
<->
OPERATORS
SET_IN_FRONT='cd supabase && SUPABASE_DB_URL=postgres://h/d supabase migration up'
run "a migration up with a setting in front, in a call that names a client outside the run, is refused in words that are true of it" 'refuse|False|True|run supabase migration up|*a setting or another program in front of it (SUPABASE_DB_URL=postgres://h/d supabase migration up)*names a database client outside the run*send `supabase migration up` alone*' "$SET_IN_FRONT"
lacks "and it is not said to be beside a command the reader does not know" "does not know to reach no database" Bash "$(bash_in "$SET_IN_FRONT")" "$PROJ" "$NONE_T"
run "a migration up with a setting in front and nothing else in the call goes ahead, as it did" "$PASSES" "SUPABASE_X=1 supabase migration up"
run "a migration up beside an echo that writes a file is refused, as a call that holds more than plain words" 'refuse|False|True|run supabase migration up|*names a database client outside the run*holds more than plain words*redirection*' "echo supabase > out.txt && supabase migration up"
run "a delete sent by db query through bunx at a named version is refused" 'refuse|True|False|run a statement with db query|*' "bunx supabase@latest db query --linked 'delete from runs'"
run "a package that only starts with a client's name is not read as the client" "$PASSES" "npx supabase-to-zod@latest --input types.ts"
run "a host that ssh is given a client's name as the user of is not read as the client, and the command line after it is" 'refuse|True|False|run a statement with psql|*' "ssh supabase@db.example.com \"psql -c 'delete from runs'\""
for fed in 'cat list.txt | xargs -I{} docker exec testdb psql -c {}' 'cat list.txt | xargs -I{} psql -c {}' 'cat list.txt | xargs -I @ psql -c @' 'cat list.txt | xargs -I{} supabase db query --linked {}' 'cat list.txt | xargs -I{} psql -c "select {}"' 'cat list.txt | xargs psql -c "select 1"' 'cat flags.txt | xargs supabase db push --dry-run' 'cat flags.txt | xargs npx supabase@latest migration up'; do
  run "a database client that xargs hands words to cannot be told: $fed" 'refuse|False|False|run a database command|*cannot be told*xargs*' "$fed"
done
while IFS= read -r fed; do
  run "nor can one inside a shell that xargs starts: $fed" 'refuse|False|False|run a database command|*cannot be told*xargs*' "$fed"
done <<'FED'
cat list.txt | xargs -I{} sh -c 'psql -c "{}"'
cat list.txt | xargs -I{} bash -c 'supabase db query --linked "{}"'
cat list.txt | xargs -I{} sh -c 'cd app && docker exec testdb psql -c "{}"'
FED
run "a shell that xargs starts to run a program that is no database client goes ahead" "$PASSES" "cat list.txt | xargs -I{} sh -c 'echo psql {}'"
run "and a database client in a shell after one that xargs started is read as any other" "$PASSES" "cat list.txt | xargs -I{} sh -c 'echo {}'; bash -c 'psql -c \"select 1\"'"
run "xargs handing words to a program that is no database client goes ahead" "$PASSES" "cat list.txt | xargs grep -l supabase"
run "and so does xargs running echo with a client's name in its words" "$PASSES" "cat list.txt | xargs -I{} echo psql {}"
while IFS= read -r fed; do
  run "a database client that parallel hands words to cannot be told: $fed" 'refuse|False|False|run a database command|*cannot be told: parallel hands*' "$fed"
done <<'FED'
parallel psql -c {} ::: 'delete from runs'
cat list.txt | parallel psql -c '{}'
cat list.txt | parallel psql -c
cat list.txt | parallel 'psql -c {}'
cat list.txt | parallel "psql -c '{}'"
cat list.txt | parallel sh -c 'psql -c "{}"'
cat list.txt | parallel -j4 docker exec testdb psql -c {}
cat list.txt | parallel supabase db query --linked {}
parallel supabase db query --linked ::: 'delete from runs'
cat list.txt | parallel bash -c 'supabase db query --linked "{}"'
cat list.txt | parallel npx supabase db query --linked {}
cat list.txt | /opt/homebrew/bin/parallel psql -c {}
parallel -a list.txt psql -c
parallel psql -c 'select 1' ::: one two
FED
lacks "and the refusal for parallel does not name xargs" "xargs" Bash "$(bash_in "cat list.txt | parallel psql -c '{}'")" "$PROJ" "$NONE_T"
run "and the refusal for xargs names xargs" 'refuse|False|False|run a database command|*cannot be told: xargs hands*' "cat list.txt | xargs -I{} psql -c {}"
run "parallel running a program that is no database client goes ahead" "$PASSES" "cat list.txt | parallel echo {}"
run "and so does parallel running another program with a client's name in its words" "$PASSES" "cat list.txt | parallel grep -c supabase {}"
run "and parallel running echo with a client's name in its words" "$PASSES" "cat list.txt | parallel echo psql {}"
run "whole commands given to parallel as its arguments are in the command, and are read as any other" "$PASSES" "parallel ::: 'psql -c \"select 1\"' 'psql -c \"select 2\"'"
run "and a delete among them is refused as the delete it is" 'refuse|True|False|run a statement with psql|*deletes data*' "parallel ::: 'psql -c \"delete from runs\"'"
run "a database client after a parallel that handed words to none is read as any other" "$PASSES" "cat list.txt | parallel echo {}; psql -c 'select 1'"

run "a push with --dry-run after a bare -- is a push" 'refuse|False|True|run supabase db push|*no dry run*' "supabase db push -- --dry-run"
talk "$T" s1 cmd="supabase db push -- --dry-run" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a dry run with --dry-run after a bare -- is no dry run" 'refuse|False|True|*|*no dry run*' "$T"
run "a push with --local after a bare -- does not go to this Mac" 'refuse|False|*' "supabase db push -- --local"
run "a delete with --local after a bare -- does not go to this Mac" 'refuse|*' "supabase db query 'delete from runs' -- --local"

run "supabase inspect db, which only reads, goes ahead" "$PASSES" "supabase inspect db bloat --linked"
run "supabase inspect db table-stats goes ahead" "$PASSES" "supabase inspect db table-stats --linked"
run "supabase inspect db after a --workdir goes ahead" "$PASSES" "supabase --workdir $PROJ inspect db locks --linked"

MONO="$WORK/mono"
mkdir -p "$MONO/supabase/migrations" "$MONO/supabase/.temp" "$MONO/apps/web" "$WORK/noproject/deep"
printf 'project_id = "mono"\n' > "$MONO/supabase/config.toml"
printf 'exampleprojectref000' > "$MONO/supabase/.temp/project-ref"
printf 'create table a (id int);\n' > "$MONO/supabase/migrations/001_first.sql"
talk "$T" s1 cmd="$DRY" cwd="$MONO/apps/web" out="$(dry_out 001_first.sql)"
sends "a push from a folder under the project is judged in the project the CLI walks up to" "$PASSES" "$T" "supabase db push" "$MONO/apps/web"
sends "and so is the same push sent from the project's own folder" "$PASSES" "$T" "supabase db push" "$MONO"
talk "$T" s1 cmd="$DRY" cwd="$MONO/apps/web" at=-600 out="$(dry_out)"
printf 'drop table a;\n' > "$MONO/supabase/migrations/003_drop.sql"
sends "a file added after an empty dry run is seen from a folder under the project" 'refuse|False|True|*|*003_drop.sql*after the dry run*' "$T" "supabase db push" "$MONO/apps/web"
talk "$T" s1 cmd="$DRY" cwd="$WORK/noproject/deep" out="$(dry_out)"
sends "a push whose migrations folder cannot be found cannot be told, even after an empty dry run" 'refuse|False|*|*|*supabase/migrations could not be read*' "$T" "supabase db push" "$WORK/noproject/deep"
talk "$T" s1 cmd="$DRY" cwd="$MONO" out="$(dry_out 003_drop.sql)"
(cd "$WORK" && printf '%s' "$(python3 -c 'import json, sys; print(json.dumps({"tool": "Bash", "input": {"command": "supabase db push"}, "cwd": sys.argv[1], "session_id": "s1", "transcript_path": sys.argv[2]}))' "$PROJ" "$T")" | env -u CLAUDE_HOME HOME="$HOME_A" SUPABASE_WORKDIR="$MONO" python3 -I -B "$LIB" night) > "$WORK/env.out"
case "$(cat "$WORK/env.out")" in *'"verdict": "refuse"'*003_drop.sql*"Statement: drop table a"*) check "a push is judged in the folder SUPABASE_WORKDIR names" ok ;; *) check "a push is judged in the folder SUPABASE_WORKDIR names" "got: $(head -c 300 "$WORK/env.out")" ;; esac
run "a file named relative to a folder under the project cannot be told" 'refuse|False|False|*' "supabase db query --linked -f read.sql" "$MONO/apps/web"

talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db query \"delete from supabase_migrations.schema_migrations where version = '003'\" --linked"
sends "a statement on the table of applied migrations sent after the dry run makes it stale" 'refuse|False|True|*|*schema_migrations*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db query \"DELETE FROM supabase_migrations.SCHEMA_MIGRATIONS where version = '003'\" --linked"
sends "the same statement naming the table in capitals makes it stale" 'refuse|False|True|*|*schema_migrations*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="DELETE FROM Supabase_Migrations.Schema_Migrations where version = '003'" thentool=mcp__claude_ai_Supabase__execute_sql thenfield=query
sends "a connector statement naming the table in mixed case, sent after the dry run, makes it stale" 'refuse|False|True|*|*schema_migrations*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="delete from supabase_migrations.schema_migrations where version = '003'" thentool=mcp__claude_ai_Supabase__execute_sql thenfield=query
sends "and so does the same connector statement in small letters (the control)" 'refuse|False|True|*|*schema_migrations*after the dry run*' "$T"
printf "DELETE FROM supabase_migrations.SCHEMA_MIGRATIONS where version = '003';\n" > "$WORK/unrecordcaps.sql"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="psql -f $WORK/unrecordcaps.sql"
sends "a psql file that deletes from that table named in capitals, sent after the dry run, makes it stale" 'refuse|False|True|*|*schema_migrations*unrecordcaps.sql*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="bash -c 'psql -c \"DELETE FROM SCHEMA_MIGRATIONS\"'"
sends "a statement on that table in capitals that a shell is handed, sent after the dry run, makes it stale" 'refuse|False|True|*|*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="psql -c 'select 1 from runs'"
sends "another statement sent after the dry run does not (the control)" "$PASSES" "$T"
printf "delete from supabase_migrations.schema_migrations where version = '003';\n" > "$WORK/unrecord.sql"
printf 'select version from supabase_migrations.schema_migrations;\n' > "$WORK/versions.sql"
printf 'update runs set a = 1;\n' > "$WORK/other.sql"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db query --linked -f $WORK/unrecord.sql"
sends "a db query file that deletes from the table of applied migrations, sent after the dry run, makes it stale" 'refuse|False|True|*|*schema_migrations*unrecord.sql*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="cd $WORK && supabase db query --file=unrecord.sql --linked"
sends "the same file named after a cd, with --file=, makes it stale too" 'refuse|False|True|*|*schema_migrations*unrecord.sql*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="psql -f $WORK/unrecord.sql"
sends "a psql file that deletes from that table, sent after the dry run, makes it stale" 'refuse|False|True|*|*schema_migrations*unrecord.sql*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="npx supabase db query --linked -f $WORK/unrecord.sql && ls"
sends "the same file sent through npx beside another command makes it stale" 'refuse|False|True|*|*schema_migrations*unrecord.sql*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="pnpx supabase db query --linked -f $WORK/read.sql"
sends "a file sent through pnpx after the dry run still makes it stale, since the reader does not follow pnpx to the file" 'refuse|False|True|*|*read.sql*where pnpx runs the client*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="npx --package=x supabase db query --linked -f $WORK/unrecord.sql"
sends "a file sent through npx behind a flag that fetches another package makes it stale, as one the reader does not follow" 'refuse|False|True|*|*unrecord.sql*where npx runs the client*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="npx -p x supabase db query --linked -f $WORK/unrecord.sql"
sends "and so does one behind that flag with its package as the next word" 'refuse|False|True|*|*unrecord.sql*where npx runs the client*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db query --linked -f $WORK/gone.sql"
sends "a db query file that cannot be read, sent after the dry run, makes it stale" 'refuse|False|True|*|*gone.sql*could not be read*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="psql --file $WORK/gone.sql"
sends "a psql file that cannot be read, sent after the dry run, makes it stale" 'refuse|False|True|*|*gone.sql*could not be read*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then='psql -f "$UNRECORD"'
sends "a psql file named by a shell variable, sent after the dry run, makes it stale" 'refuse|False|True|*|*could not be read*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="supabase db query --linked -f $WORK/versions.sql"
sends "a db query file that only reads that table does not (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="psql -f $WORK/other.sql"
sends "a psql file of another statement does not (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="supabase db query --linked -f $WORK/unrecord.sql" cwd="$PROJ" at=-10 out="done"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" mode=a
sends "such a file sent before the dry run does not make it stale" "$PASSES" "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" at=-10 out="$(dry_out 001_first.sql)" then="supabase db query --linked -f $WORK/unrecord.sql" thenat=-5
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" mode=a
sends "and a new dry run after such a file counts again" "$PASSES" "$T"
mkdir -p "$PROJ/scripts"
printf '#!/bin/bash\nsupabase migration repair --status reverted "$1"\n' > "$PROJ/scripts/unapply.sh"
printf '#!/bin/bash\necho hello\n' > "$PROJ/scripts/hello.sh"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="bash scripts/unapply.sh 003"
sends "a script that repairs the applied migrations, run after the dry run, makes it stale" 'refuse|False|True|*|*scripts/unapply.sh*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="cd scripts && ./unapply.sh 003"
sends "the same script run after a cd makes it stale too" 'refuse|False|True|*|*unapply.sh*after the dry run*' "$T"
printf '#!/bin/bash\nset -e\nsupabase db --debug reset\n' > "$PROJ/scripts/again.sh"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="bash scripts/again.sh"
sends "a script that resets with a flag between the two words makes it stale" 'refuse|False|True|*|*supabase db reset*scripts/again.sh*after the dry run*' "$T"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" then="bash scripts/hello.sh"
sends "a script that repairs nothing does not (the control)" "$PASSES" "$T"
talk "$T" s1 cmd="bash scripts/unapply.sh 003" cwd="$PROJ" at=-10 out="done"
talk "$T" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)" mode=a
sends "a repairing script run before the dry run does not make it stale" "$PASSES" "$T"
OTHER_AGENT="$WORK/t/subagents"
talk "$WORK/t.jsonl" s1 cmd="$DRY" cwd="$PROJ" out="$(dry_out 001_first.sql)"
sends "a push after a dry run with no repair by any agent goes ahead (the control for the next)" "$PASSES" "$WORK/t.jsonl"
talk "$OTHER_AGENT/agent-repairs.jsonl" s1 cmd="supabase migration repair --status reverted 003 --linked" cwd="$PROJ" at=-100 out="ok"
sends "a repair sent by a subagent before the session's dry run does not make it stale" "$PASSES" "$WORK/t.jsonl"
talk "$OTHER_AGENT/agent-repairs.jsonl" s1 cmd="supabase migration repair --status reverted 003 --linked" cwd="$PROJ" at=1 out="ok"
sends "a repair sent by a subagent after the session's dry run makes it stale" 'refuse|False|True|*|*repair*after the dry run*' "$WORK/t.jsonl"
rm -f "$OTHER_AGENT/agent-repairs.jsonl"
mkdir -p "$OTHER_AGENT/workflows/run1"
talk "$OTHER_AGENT/workflows/run1/agent-wf1.jsonl" s1 cmd="supabase migration repair --status reverted 003 --linked" cwd="$PROJ" at=-100 out="ok"
sends "a repair sent by a workflow agent before the session's dry run does not make it stale" "$PASSES" "$WORK/t.jsonl"
talk "$OTHER_AGENT/workflows/run1/agent-wf1.jsonl" s1 cmd="supabase migration repair --status reverted 003 --linked" cwd="$PROJ" at=1 out="ok"
sends "a repair sent by a workflow agent after the session's dry run makes it stale" 'refuse|False|True|*|*repair*after the dry run*' "$WORK/t.jsonl"
sends "and it makes a subagent's push stale too" 'refuse|False|True|*|*repair*after the dry run*' "$WORK/t.jsonl" "supabase db push" "$PROJ" a1b2c3
chmod 000 "$OTHER_AGENT/workflows/run1"
sends "a folder of agent transcripts that cannot be listed refuses the push" 'refuse|False|False|*|*agents could not be listed*' "$WORK/t.jsonl"
chmod 755 "$OTHER_AGENT/workflows/run1"
rm -rf "$OTHER_AGENT/workflows"
mkdir -p "$WORK/outside/run2"
talk "$WORK/outside/run2/agent-far.jsonl" s1 cmd="supabase migration repair --status reverted 003 --linked" cwd="$PROJ" at=1 out="ok"
ln -s "$WORK/outside/run2" "$OTHER_AGENT/linkedrun"
sends "a linked folder among the agent transcripts is not followed, and the push is refused" 'refuse|False|False|*|*is a link*' "$WORK/t.jsonl"
rm -f "$OTHER_AGENT/linkedrun"
ln -s "$WORK/outside/run2/agent-far.jsonl" "$OTHER_AGENT/agent-far.jsonl"
sends "a linked agent transcript changed after the dry run is not followed, and a new dry run settles it" 'refuse|False|True|*|*is a link*changed after the dry run*supabase db push --dry-run*' "$WORK/t.jsonl"
python3 -c 'import os, sys, time; os.utime(sys.argv[1], (time.time() - 7200,) * 2)' "$WORK/outside/run2/agent-far.jsonl"
sends "a linked agent transcript last changed before the dry run is passed over, as an earlier session's is" "$PASSES" "$WORK/t.jsonl"
rm -f "$OTHER_AGENT/agent-far.jsonl"
cp "$NONE_T" "$WORK/t.jsonl"

cat > "$WORK/age-cases.py" <<'PY'
import datetime
import importlib.util
import json
import sys
spec = importlib.util.spec_from_file_location("sd", sys.argv[1])
sd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sd)
calls, sw, ap = sd._load("c", "db-write-calls.py"), sd._load("s", "shell-words.py"), sd._load("a", "db-apply-approval.py")
proj, transcript = sys.argv[2:4]
read = lambda c, w: calls.dry_push_run(c, sw, w)
stamp = datetime.datetime.now(datetime.timezone.utc)
out = "\n".join(["Would push these migrations:", " \u2022 001_first.sql", json.dumps({"upToDate": False, "dryRun": True, "migrations": ["001_first.sql"], "seeds": [], "roles": [], "message": "Finished supabase db push."})])
with open(transcript, "w") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": "s1", "timestamp": stamp.isoformat(timespec="milliseconds").replace("+00:00", "Z"), "cwd": proj, "message": {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_dry1", "name": "Bash", "input": {"command": "supabase db push --dry-run"}}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": "s1", "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_dry1", "content": out, "is_error": False}]}}) + "\n")
sent = int(stamp.timestamp() * 1e9)
minute = 60 * 10 ** 9
files, why, settles = ap.pending_push(proj, False, "s1", transcript, None, read, now_ns=sent + 29 * minute)
print("a dry run 29 minutes old still counts\t" + ("ok" if files is not None else "refused: " + str(why)))
files, why, settles = ap.pending_push(proj, False, "s1", transcript, None, read, now_ns=sent + 31 * minute)
print("a dry run 31 minutes old no longer counts, and a new one settles it\t" + ("ok" if files is None and "older than 30 minutes" in str(why) and settles else "got: " + str((files, why, settles))))
second = 10 ** 9
files, why, settles = ap.pending_push(proj, False, "s1", transcript, None, read, now_ns=sent - 2 * second)
print("a dry run stamped two seconds ahead of the clock still counts\t" + ("ok" if files is not None else "refused: " + str(why)))
files, why, settles = ap.pending_push(proj, False, "s1", transcript, None, read, now_ns=sent - 3 * second)
print("a dry run stamped three seconds ahead of the clock does not count, and a new one settles it\t" + ("ok" if files is None and "later than this clock" in str(why) and settles else "got: " + str((files, why, settles))))
PY
age_rows="$(cd "$WORK" && env -u CLAUDE_HOME HOME="$HOME_A" python3 -I -B "$WORK/age-cases.py" "$LIB" "$PROJ" "$T" 2>&1)"
age_cases=0
while IFS=$'\t' read -r label result; do
  [ -n "$label" ] && { check "$label" "$result"; age_cases=$((age_cases + 1)); }
done <<EOF
$age_rows
EOF
[ "$age_cases" -eq 4 ] && check "all four cases of a dry run's age were run" ok || check "all four cases of a dry run's age were run" "ran $age_cases"

SQL=mcp__claude_ai_Supabase__execute_sql
MIG=mcp__claude_ai_Supabase__apply_migration
tool() { expect "$1" "$2" "$3" "$4" "${5:-$PROJ}" "$NONE_T"; }
tool "a delete through the connector is refused" 'refuse|True|False|run a statement with execute_sql|*deletes data*delete from runs*' "$SQL" '{"project_id": "exampleprojectref000", "query": "delete from runs"}'
tool "an update through the connector goes ahead" "$PASSES" "$SQL" '{"project_id": "exampleprojectref000", "query": "update runs set a = 1"}'
tool "a read through the connector goes ahead" "$PASSES" "$SQL" '{"project_id": "exampleprojectref000", "query": "select 1"}'
tool "a migration that drops a table is refused" 'refuse|True|False|run a statement with apply_migration|*' "$MIG" '{"project_id": "exampleprojectref000", "name": "m", "query": "drop table runs"}'
tool "a migration that creates a table goes ahead" "$PASSES" "$MIG" '{"project_id": "exampleprojectref000", "name": "m", "query": "create table t (id int)"}'
tool "a migration that changes a column type cannot be told" 'refuse|False|False|*' "$MIG" '{"project_id": "exampleprojectref000", "name": "m", "query": "alter table t alter c type int"}'
tool "a delete through another Supabase server is refused" 'refuse|True|*' mcp__supabase__execute_sql '{"query": "delete from runs"}'
tool "a delete through a Supabase server whose name also holds another database is refused" 'refuse|True|*' mcp__supabase_snowflake_bridge__execute_sql '{"query": "delete from runs"}'
tool "a statement that is a list cannot be told" 'refuse|False|False|*' "$SQL" '{"project_id": "exampleprojectref000", "query": ["delete", "from", "runs"]}'
tool "a call with no statement cannot be told" 'refuse|False|False|*' "$MIG" '{"project_id": "exampleprojectref000", "name": "m"}'
tool "a delete on a Snowflake server is not this reader's to refuse" "$PASSES" mcp__claude_ai_Snowflake__sql_exec_tool '{"sql": "delete from t"}'
tool "another tool of a Supabase server goes ahead" "$PASSES" mcp__claude_ai_Supabase__list_tables '{"project_id": "exampleprojectref000"}'
tool "a branch merged through the connector cannot be told, since its migrations are not in the call" 'refuse|False|False|merge a database branch with merge_branch|*applies the migrations of a branch*not in the call*' mcp__claude_ai_Supabase__merge_branch '{"branch_id": "b1"}'
tool "a branch rebased through the connector cannot be told" 'refuse|False|False|rebase a database branch with rebase_branch|*newer migrations*not in the call*' mcp__claude_ai_Supabase__rebase_branch '{"branch_id": "b1"}'
tool "a saved notebook run through the connector cannot be told" 'refuse|False|False|run a saved notebook with run_notebook|*saved in a notebook*not in the call*' mcp__claude_ai_Supabase__run_notebook '{"notebook_id": "n1"}'
tool "a branch merged through another Supabase server cannot be told" 'refuse|False|False|merge a database branch with merge_branch|*' mcp__supabase__merge_branch '{"branch_id": "b1"}'
tool "a branch merged on a server that is not Supabase is not this reader's to refuse" "$PASSES" mcp__neon__merge_branch '{"branch_id": "b1"}'
tool "a branch listed through the connector goes ahead" "$PASSES" mcp__claude_ai_Supabase__list_branches '{"project_id": "exampleprojectref000"}'
tool "a tool that is neither goes ahead" "$PASSES" Read '{"file_path": "/tmp/x"}'

TEST_R="$WORK/testproj"
mkdir -p "$TEST_R/supabase/.temp" "$TEST_R/supabase/migrations" "$TEST_R/.claude"
printf 'testprojectref000001' > "$TEST_R/supabase/.temp/project-ref"
printf 'drop table a;\n' > "$TEST_R/supabase/migrations/001_drop.sql"
printf 'testprojectref000001\n' > "$TEST_R/.claude/supabase-test-projects"
git -C "$TEST_R" init -q -b main
git -C "$TEST_R" add -f .claude/supabase-test-projects
git -C "$TEST_R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m list
TRUST_T="$WORK/trust.jsonl"
talk "$TRUST_T" s1 cmd="$DRY" cwd="$TEST_R" out="$(dry_out 001_drop.sql)"
sends "a deleting push to a project whose list line Dan has not approved is refused" 'refuse|True|*' "$TRUST_T" "supabase db push" "$TEST_R"
expect "a delete through the connector on such a project is refused" 'refuse|True|*' "$SQL" '{"project_id": "testprojectref000001", "query": "delete from runs"}' "$TEST_R" "$TRUST_T"
expect "and so is a delete typed into supabase db query there" 'refuse|True|*' Bash "$(bash_in "supabase db query --linked 'delete from runs'")" "$TEST_R" "$TRUST_T"
python3 - "$TRUST_T" "$TEST_R/.claude/supabase-test-projects" testprojectref000001 <<'PY'
import json, sys
path, listed, ref = sys.argv[1:4]
q = "Trust " + ref + " as a test project?"
ask = {"questions": [{"question": q, "header": "Test project", "multiSelect": False,
                      "options": [{"label": "Trust", "description": "d"}, {"label": "Cancel", "description": "d"}]}],
       "metadata": {"source": "db-test-project", "list": listed, "project_ref": ref}}
with open(path, "a") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": "s1", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_trust1", "name": "AskUserQuestion", "input": ask}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": "s1", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_trust1", "content": "answered", "is_error": False}]},
        "toolUseResult": {"questions": ask["questions"], "answers": {q: "Trust"}, "annotations": {}}}) + "\n")
PY
sends "a deleting push to a project on the approved test project list goes ahead" "$PASSES" "$TRUST_T" "supabase db push" "$TEST_R"
expect "a delete through the connector on an approved test project goes ahead" "$PASSES" "$SQL" '{"project_id": "testprojectref000001", "query": "delete from runs"}' "$TEST_R" "$TRUST_T"
expect "a delete through the connector on another project is still refused there" 'refuse|True|*' "$SQL" '{"project_id": "exampleprojectref000", "query": "delete from runs"}' "$TEST_R" "$TRUST_T"
expect "a delete with supabase db query on an approved test project goes ahead" "$PASSES" Bash "$(bash_in "supabase db query --linked -f $WORK/delete.sql")" "$TEST_R" "$TRUST_T"
expect "a delete typed into supabase db query on an approved test project goes ahead" "$PASSES" Bash "$(bash_in "supabase db query --linked 'delete from runs'")" "$TEST_R" "$TRUST_T"
expect "the same from a cd to the project goes ahead" "$PASSES" Bash "$(bash_in "cd $TEST_R && supabase db query --linked 'delete from runs'")" "$WORK/elsewhere" "$TRUST_T"
expect "one beside another command there is still refused" 'refuse|True|*' Bash "$(bash_in "supabase db query --linked 'delete from runs' && ls")" "$TEST_R" "$TRUST_T"
expect "one sent to another database by --db-url there is still refused" 'refuse|True|*' Bash "$(bash_in "supabase db query --db-url postgres://h/d 'delete from runs'")" "$TEST_R" "$TRUST_T"
expect "one typed into supabase db query in a project not on the list is still refused" 'refuse|True|*' Bash "$(bash_in "supabase db query --linked 'delete from runs'")" "$PROJ" "$TRUST_T"
mkdir -p "$TEST_R/apps/web"
: > "$TEST_R/supabase/config.toml"
expect "a delete through the connector on an approved test project, sent from a folder under the project, goes ahead" "$PASSES" "$SQL" '{"project_id": "testprojectref000001", "query": "delete from runs"}' "$TEST_R/apps/web" "$TRUST_T"
expect "a delete through the connector on another project from that folder is still refused" 'refuse|True|*' "$SQL" '{"project_id": "exampleprojectref000", "query": "delete from runs"}' "$TEST_R/apps/web" "$TRUST_T"
sends "a deleting push from that folder goes ahead, as it did before the connector matched it" "$PASSES" "$TRUST_T" "supabase db push" "$TEST_R/apps/web"
expect "a delete typed into supabase db query from that folder goes ahead, as it did too" "$PASSES" Bash "$(bash_in "supabase db query --linked 'delete from runs'")" "$TEST_R/apps/web" "$TRUST_T"
[ -e "$HOME_A/.claude/state/supabase-test-projects/approved" ] && check "the night reader writes nothing on the record of approved lines" "it wrote one" || check "the night reader writes nothing on the record of approved lines" ok

got="$(printf 'not json' | python3 -I -B "$LIB" night)"
case "$got" in *'"verdict": "refuse"'*failed*) check "a payload that is not JSON is refused, saying the reader failed" ok ;; *) check "a payload that is not JSON is refused, saying the reader failed" "got: ${got:0:300}" ;; esac
got="$(printf '[1]' | python3 -I -B "$LIB" night)"
case "$got" in *'"verdict": "refuse"'*) check "a payload that is no object is refused" ok ;; *) check "a payload that is no object is refused" "got: ${got:0:300}" ;; esac
mkdir -p "$WORK/stub-docker"
cat > "$WORK/stub-docker/docker" <<'STUB'
#!/bin/sh
if [ "$1" = context ]; then echo unix:///var/run/docker.sock; exit 0; fi
[ "$1" = inspect ] && echo '[{"Config": {"Image": "postgres:16", "Env": []}, "HostConfig": {"NetworkMode": "bridge", "Privileged": false}, "Mounts": []}]' && exit 0
exit 1
STUB
chmod +x "$WORK/stub-docker/docker"
in_a_local_test_database() {
  local label="$1" want="$2"
  (unset DOCKER_HOST DOCKER_CONTEXT; PATH="$WORK/stub-docker:$PATH" night Bash "$(bash_in "$3")" "$WORK/elsewhere" "$NONE_T") > "$WORK/local-night.out"
  got="$(cat "$WORK/local-night.out")"
  # shellcheck disable=SC2254
  case "$got" in $want) check "$label" ok ;; *) check "$label" "wanted $want, got ${got:0:500}" ;; esac
}
in_a_local_test_database "a delete read whole in a local test database goes ahead at night" "$PASSES" "docker exec testdb psql -c 'delete from t'"
in_a_local_test_database "a run with a part unread in a local test database is refused at night, saying only what could not be read" \
  'refuse|False|False|run a statement with psql|whether it deletes data cannot be told: psql is not provably read only (*known only as it runs)' 'docker exec testdb psql -c "$SQL"'

ALONE="$WORK/alone"
mkdir -p "$ALONE"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$ALONE" sql-deletes-data.py >/dev/null 2>&1 \
  || check "the reader was installed alone in a scratch folder" "lib/install-hook-libs.py failed"
READER="$ALONE/sql-deletes-data.py" expect "a reader whose shared libraries are missing refuses, saying it failed" 'refuse|False|*|*|*failed*' Bash "$(bash_in "supabase db push")" "$PROJ" "$NONE_T"
READER="$ALONE/sql-deletes-data.py" expect "and it refuses a call naming no client the same way" 'refuse|False|*|*|*failed*' Bash "$(bash_in "ls")" "$PROJ" "$NONE_T"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$ALONE" db-write-calls.py shell-words.py local-test-db.py >/dev/null 2>&1 \
  || check "the reader's shared libraries were installed beside it" "lib/install-hook-libs.py failed"
printf 'raise RuntimeError("broken")\n' > "$ALONE/db-apply-approval.py"
READER="$ALONE/sql-deletes-data.py" expect "a reader whose approval library is broken refuses" 'refuse|False|*|*|*failed*' Bash "$(bash_in "supabase db push")" "$PROJ" "$NONE_T"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
