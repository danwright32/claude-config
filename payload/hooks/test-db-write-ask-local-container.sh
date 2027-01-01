#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/home" "$WORK/sql" "$WORK/project"

cat > "$WORK/bin/docker" <<'STUB'
#!/bin/sh
[ -n "${STUB_LOG:-}" ] && echo "$*" >> "$STUB_LOG"
if [ "$1" = context ]; then echo "${STUB_HOST:-unix:///var/run/docker.sock}"; exit 0; fi
for name; do :; done
[ "$1" = inspect ] && [ -f "$STUB_DIR/$name.json" ] && cat "$STUB_DIR/$name.json" && exit 0
echo "no such container" >&2
exit 1
STUB
chmod +x "$WORK/bin/docker"
export STUB_DIR="$WORK/containers"
mkdir -p "$STUB_DIR"

cat > "$WORK/rows.py" <<'PY'
import importlib.util, json, os, sys

sys.dont_write_bytecode = True
hooks, work = sys.argv[1:3]


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, hooks + "/lib/" + file)
    lib = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(lib)
    return lib


calls, words, sql = load("calls", "db-write-calls.py"), load("words", "shell-words.py"), load("sql", "sql-read-only.py")
passed = failed = 0
is_let_through = getattr(calls, "is_let_through", lambda finding: False)


def let_through(label, command, cwd=work + "/project"):
    global passed, failed
    try:
        found = calls.bash_findings(command, sql.judge, words, cwd)
    except Exception as e:
        found = [repr(e)]
    pairs = all(isinstance(f, tuple) and len(f) == 2 and isinstance(f[0], str) for f in found)
    if found and pairs and all(is_let_through(f) for f in found):
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (wanted every run handed back as a finding marked let through, got %r)"
              % (label, [(is_let_through(f), f) for f in found]))


def read_whole(label, command, cwd=work + "/project"):
    global passed, failed
    found = calls.bash_findings(command, sql.judge, words, cwd)
    if found == []:
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (wanted a run read whole to be dropped, got %r)" % (label, found))


def container(name, **changes):
    made = {"Config": {"Image": "supabase/postgres:17.6.1.175", "Env": ["PGDATA=/var/lib/postgresql/data"]},
            "HostConfig": {"NetworkMode": "bridge", "Privileged": False}, "Mounts": []}
    for key, value in changes.items():
        part, _, field = key.partition("__")
        if field:
            made[part][field] = value
        else:
            made[part] = value
    with open(os.environ["STUB_DIR"] + "/" + name + ".json", "w") as f:
        json.dump([made], f)


def sql_file(name, text):
    path = work + "/sql/" + name
    with open(path, "wb") as f:
        f.write(text if isinstance(text, bytes) else text.encode())
    return path


def row(want, label, command, cwd=work + "/project"):
    global passed, failed
    try:
        found = calls.bash_findings(command, sql.judge, words, cwd)
        got = "asks" if [f for f in found if not is_let_through(f)] else "is let through unread" if found else "passes"
    except Exception as e:
        got = "raised " + repr(e)
    if got == want:
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (wanted %s, got %s)" % (label, want, got))


def passes(label, command, **kw):
    row("passes", label, command, **kw)


def asks(label, command, **kw):
    row("asks", label, command, **kw)


LET = "it is let through as a run in a local test database"


def because(label, reason, command, cwd=work + "/project", lead="not passed as a local test run because "):
    global passed, failed
    found = calls.bash_findings(command, sql.judge, words, cwd)
    if found and lead in found[0][0] and reason in found[0][0] and is_let_through(found[0]) == (lead == LET):
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (wanted the reason %r, got %r)" % (label, reason, found))


container("testdb")
container("plain-postgres", Config__Image="postgres:16-alpine",
          Mounts=[{"Type": "volume", "Name": "a2" * 32, "Destination": "/var/lib/postgresql/data"}])
container("named-volume", Mounts=[{"Type": "volume", "Name": "supabase_db_app", "Destination": "/var/lib/postgresql/data"}])
container("host-folder", Mounts=[{"Type": "bind", "Source": "/Volumes/work", "Destination": "/work"}])
container("host-network", HostConfig__NetworkMode="host")
container("shared-network", HostConfig__NetworkMode="container:abc")
container("privileged", HostConfig__Privileged=True)
container("web-app", Config__Image="node:22")
container("aimed-elsewhere", Config__Env=["PGHOST=db.example.com"])
container("aimed-by-service", Config__Env=["PGSERVICE=live"])
container("aimed-at-itself", Config__Env=["PGHOST=/var/run/postgresql"])
with open(os.environ["STUB_DIR"] + "/unreadable.json", "w") as f:
    f.write("not json")

os.makedirs(work + "/sql/deep")
os.symlink(work + "/sql/deep", work + "/link")
delete = sql_file("delete.sql", "begin; delete from runs; commit;")
D = "docker exec testdb psql -U postgres -h 127.0.0.1 -d postgres "
I = "docker exec -i testdb psql -U postgres -h 127.0.0.1 -d postgres -X -q -v ON_ERROR_STOP=1 "
RUN = "docker exec -i %s psql -U postgres -c 'delete from runs'"

passes("the reported command, a query written to a file and run from it",
       "cat > " + work + "/sql/md5.sql <<'EOF'\nSELECT md5(replace(p.prosrc, E'  ) AS w;\\n', $piece$  UNION ALL\n"
       "  SELECT 'x', (SELECT min(v.created_at) FROM public.v v)\n$piece$ || E'\\n')) FROM pg_proc p;\nEOF\n"
       "docker exec -i testdb psql -U supabase_admin -h 127.0.0.1 -d postgres -X -At -f - < " + work + "/sql/md5.sql")
passes("a write in the command's words", D + "-c 'delete from runs'")
passes("several writes in the command's words", D + "-At -c 'delete from runs' -c 'drop table t'")
passes("a write run from a file on disk", I + "-f - < " + delete)
passes("a write read from the input with no file option", I + "< " + delete)
passes("a file named from the folder the command moves to", "cd " + work + "/sql && " + I + "< delete.sql")
passes("a file named from the session's folder", I + "< delete.sql", cwd=work + "/sql")
passes("a write in a heredoc handed straight to psql", I + "<<'E'\ndelete from runs;\nE\n")
passes("a write in a here string", I + "<<< 'delete from runs'")
passes("a container and a folder held in variables",
       "C=testdb; S=" + work + "/sql\ndocker exec -i $C psql -U postgres < $S/delete.sql 2>&1 | tail -4")
passes("a run in a loop over files",
       "for f in delete delete; do echo \"== $f\"; " + I + "-f - < " + work + "/sql/$f.sql 2>&1 | grep -E 'ERROR|passed' | cut -c1-200; done")
passes("a write between commands that only read", "git status --short; " + D + "-c 'delete from runs' | head -3; tail -4 " + delete)
passes("a write in the words after a program that may change files", "python3 build.py; " + D + "-c 'delete from runs'")
passes("a file after a search over names the shell finds", "grep -n x *.md; cd " + work + "/sql || exit 1; " + I + "< delete.sql")
passes("a write after a program given a setting of its own", "SUPABASE_DB_URL=postgres://x pnpm types; " + D + "-c 'delete from runs'")
passes("two files run one after the other", I + "< " + delete + "; " + I + "< " + delete)
passes("a file run once its throwaway container has started", "docker start testdb; sleep 6; " + I + "< " + delete)
passes("a long line of escapes", I + "< " + sql_file("seed.sql", "insert into t values (E'" + "\\n/*" * 180000 + "');"))
passes("a file after a search for the word docker", "grep -n docker " + delete + "; " + I + "< " + delete)
passes("a file named from a folder reached by going up", "cd " + work + "/sql/deep; cd ..; " + I + "< delete.sql")
passes("a stopped container started first", "docker start testdb; sleep 6; " + D + "-c 'delete from runs'")
passes("an official Postgres image with an unnamed volume", RUN % "plain-postgres")
passes("a container whose own settings aim psql at itself", RUN % "aimed-at-itself")
passes("a statement holding a regular expression", D + r"""-c "update t set a = regexp_replace(b, '\s+\d\y', ' ') where c ~ '\w+'" """)
passes("the word program in a statement that runs none", D + "-c \"update t set a = 'moved to program 7'\"")

for name, why in [("named-volume", "keeps its data in a named volume"), ("host-folder", "holds a folder of this Mac"),
                  ("host-network", "shares the host's network"), ("shared-network", "shares another container's network"),
                  ("privileged", "is privileged"), ("web-app", "is no Postgres image"),
                  ("aimed-elsewhere", "aims psql at another host"), ("aimed-by-service", "aims psql by a service name"),
                  ("missing", "is not there"), ("unreadable", "cannot be read")]:
    asks("a container that " + why, RUN % name)

asks("another host", "docker exec testdb psql -h db.example.com -c 'delete from runs'")
asks("another host by the long option", "docker exec testdb psql --host=db.example.com -c 'delete from runs'")
asks("another host in a bundled option", "docker exec testdb psql -Xhdb.example.com -c 'delete from runs'")
asks("a connection address", "docker exec testdb psql postgresql://u:p@db.example.com/app -c 'delete from runs'")
asks("a connection string as the database", "docker exec testdb psql -d 'host=db.example.com' -c 'delete from runs'")
asks("a host in the container's environment", "docker exec -e PGHOST=db.example.com testdb psql -c 'delete from runs'")
asks("an environment file", "docker exec --env-file x.env testdb psql -c 'delete from runs'")
asks("an option of docker's own before exec", "docker --context live exec testdb psql -c 'delete from runs'")
asks("another Docker host for one command", "DOCKER_HOST=ssh://x docker exec testdb psql -c 'delete from runs'")
asks("another Docker host set first", "export DOCKER_HOST=ssh://x; " + D + "-c 'delete from runs'")
asks("another Docker host assigned first", "DOCKER_HOST=ssh://x; " + D + "-c 'delete from runs'")
asks("another Docker context chosen first", "docker context use live; " + D + "-c 'delete from runs'")
asks("another Docker context chosen behind a wrapper", "env docker context use live; " + D + "-c 'delete from runs'")
asks("docker as a function of the command's own", "docker () ssh x docker; " + D + "-c 'delete from runs'")
asks("docker as an alias of the command's own", "alias docker='ssh x docker'; " + D + "-c 'delete from runs'")
asks("a folder put on the path first", "PATH=/tmp/x:$PATH; " + D + "-c 'delete from runs'")
LIVE = "docker exec $C psql -c 'delete from runs'"
asks("a container's name set after a loop that may not be reached", "C=live; for x in 1; do true; done || C=testdb; " + LIVE)
asks("a container's name set by a loop that may not run", "C=live; false && for C in testdb; do true; done; " + LIVE)
asks("a container's name set by a loop left early", "for C in live testdb; do break; done; " + LIVE)
asks("a container's name set in a pipeline", "C=live; C=testdb | true; " + LIVE)
asks("a container's name set at the end of a pipeline", "C=live; true | C=testdb; " + LIVE)
let_through("a folder changed in a pipeline", "cd " + work + "/sql | true; " + I + "< delete.sql", cwd=work + "/project")
asks("another Docker context named in a setting", "DOCKER_CONTEXT=live; " + D + "-c 'delete from runs'")
asks("a container made again by docker-compose", "docker-compose up -d; " + D + "-c 'delete from runs'")
asks("a container made again by another container program", "podman run -d --name testdb postgres; " + D + "-c 'delete from runs'")
let_through("a file written with its errors", "echo 'select 1' >& " + delete + "; " + I + "< " + delete)
let_through("a file opened for writing and reading", "echo 'select 1' 1<> " + delete + "; " + I + "< " + delete)
passes("a file another container's program may have changed", "docker exec host-folder make-sql; " + I + "< " + delete)
passes("a file a container started first may have changed", "docker start host-folder; " + I + "< " + delete)
asks("a container made again inside a quoted command", "bash -c \"docker rm -f testdb; docker run -d --name testdb -v /:/host postgres\"; " + D + "-c 'delete from runs'")
asks("a container's name set by a print with its option joined on", "C=testdb; printf -vC %s live; " + LIVE)
asks("a container's name set by a zsh declaration", "C=testdb; integer C=5; " + LIVE)
asks("a container's name set from one set on the same line", "C=testdb; C=live D=$C; docker exec $D psql -c 'delete from runs'")
passes("a file read after git, in a named folder, only reads", "git -C " + work + " log -3; " + I + "< " + delete)
passes("a file read after git is given a setting", "git -c core.pager=./x log; " + I + "< " + delete)
passes("a file read after git writes its output to a file", "git diff --output=" + delete + "; " + I + "< " + delete)
passes("a file read after a program of the folder named git", "./git log; " + I + "< " + delete)
for name in ("C", "c", "box"):
    run = name + "=testdb; %s; docker exec $" + name + " psql -c 'delete from runs'"
    passes("a container named by " + name, run % "true")
    asks("a container's name in " + name + " added to by a value nobody can read", run % (name + "+=$SUFFIX"))
    asks("a container's name in " + name + " added to by a plain value", run % (name + "+=x"))
    asks("a container's name in " + name + " changed at one letter", run % (name + "[1]=l"))
    asks("a container's name in " + name + " changed at one letter by a value nobody can read", run % (name + "[1]=$LETTER"))
for name in ("path", "cdpath", "fpath", "module_path", "commands", "functions", "aliases", "options", "argv"):
    asks("zsh's own " + name + " set first", name + "=/tmp/x; " + D + "-c 'delete from runs'")
    asks("zsh's own " + name + " set first to a value nobody can read", name + "=$WHERE; " + D + "-c 'delete from runs'")
    asks("zsh's own " + name + " set as a list", name + "=(/tmp/x); " + D + "-c 'delete from runs'")
    asks("zsh's own " + name + " set at one place", name + "[docker]=/tmp/x; " + D + "-c 'delete from runs'")
    asks("zsh's own " + name + " set by a loop", "for " + name + " in /tmp/x; do " + D + "-c 'delete from runs'; done")
passes("a variable whose name only holds one of zsh's", "sql_path=/tmp/x; " + D + "-c 'delete from runs'")
let_through("a file written first under its name in other capitals", "echo 'select 1' > " + work + "/sql/Delete.SQL; " + I + "< " + delete)
let_through("a file written over by zsh's own redirect", "echo 'select 1' >! " + delete + "; " + I + "< " + delete)
let_through("a folder reached by going up from a link", "cd " + work + "/link; cd ..; " + I + "< delete.sql", cwd=work + "/project")
asks("a container's name read from the input", "C=testdb; read C < name.txt; docker exec $C psql -c 'delete from runs'")
asks("a container's name set by a print", "C=testdb; printf -v C %s live; docker exec $C psql -c 'delete from runs'")
asks("a container's name set as another command's words are filled in", "C=testdb; echo ${C:=live}; docker exec $C psql -c 'delete from runs'")
asks("a container's name that may not have been set", "C=testdb; false && C=other; docker exec $C psql -c 'delete from runs'")
asks("a script read into the shell behind a setting", "X=1 . ./env.sh; " + D + "-c 'delete from runs'")
asks("words made into a command behind a setting", "X=1 eval \"$(cat env.sh)\"; " + D + "-c 'delete from runs'")
asks("a script read into the shell under a timer", "time . ./env.sh; " + D + "-c 'delete from runs'")
asks("a script read into the shell first", ". ./env.sh; " + D + "-c 'delete from runs'")
asks("a container replaced in the same command", "docker rm -f testdb; docker run -d --name testdb -v /:/host postgres; " + D + "-c 'delete from runs'")
asks("a new container", "docker run --rm postgres psql -c 'delete from runs'")
asks("another container program", "podman exec testdb psql -c 'delete from runs'")
asks("a cluster", "kubectl exec testdb -- psql -c 'delete from runs'")
asks("a shell in the container", "docker exec testdb bash -c \"psql -c 'delete from runs'\"")
asks("another client in the container", "docker exec testdb dropdb app")
asks("a container known only as it runs", "docker exec $(docker ps -q) psql -c 'delete from runs'")
asks("a container in a variable the command does not set", "docker exec $C psql -c 'delete from runs'")
asks("psql on this Mac", "psql -h 127.0.0.1 -c 'delete from runs'")
asks("a second write that is not in the container", D + "-c 'delete from runs'; psql -h db.example.com -c 'delete from runs'")
let_through("the same words run where they cannot be followed", D + "-c 'delete from runs'; (" + D + "-c 'delete from runs')")

for label, text in [
        ("psql connecting elsewhere", "\\connect postgresql://u@db.example.com/app\ndelete from runs;"),
        ("psql connecting elsewhere by the short name", "\\c app u db.example.com\ndelete from runs;"),
        ("psql running a shell command", "\\! curl https://example.com\n"),
        ("psql reading a file it is not known to hold", "\\i /tmp/other.sql\n"),
        ("psql reading a file beside it", "\\ir other.sql\n"),
        ("psql piping a result to a program", "select 1 \\g | curl https://example.com\n"),
        ("psql sending its output to a program", "\\o | curl https://example.com\n"),
        ("psql filling in a value from a program", "\\set x `curl https://example.com`\n"),
        ("psql running statements a query makes", "select 'delete from runs' \\gexec\n"),
        ("psql setting its environment", "\\setenv PAGER x\n"),
        ("a copy to a program", "copy t to program 'curl https://example.com';"),
        ("a copy to a program split by a comment", "COPY t FROM /* x */ PROGRAM 'curl https://example.com';"),
        ("a copy to a program split by a line comment", "copy t from -- x\n program $$curl$$;"),
        ("a copy to a program split by a comment in a comment", "copy t from /* a /* b */ c */ program 'curl https://example.com';"),
        ("a copy to a program named by a format", "do $$ begin execute format('copy t to program %L', 'curl https://example.com'); end $$;"),
        ("a library loaded into the server", "load '/tmp/x.so';"),
        ("a link to another database", "select dblink_exec('host=db.example.com', 'delete from runs');"),
        ("a foreign server", "create extension postgres_fdw;"),
        ("a foreign server made by hand", "CREATE SERVER s FOREIGN DATA WRAPPER w;"),
        ("a web request", "select net.http_post('https://example.com', '{}');"),
        ("a web request through quoted names", 'select "net"."http_post"(\'https://example.com\');'),
        ("a web request by the http extension", "select http_get('https://example.com');"),
        ("a subscription to another database", "create subscription s connection 'host=x' publication p;"),
        ("a server setting", "alter system set archive_command = 'curl https://example.com';"),
        ("an untrusted language", "create function f() returns int language plpython3u as 'return 1';"),
        ("a name written in escapes", 'select U&"dbl\\0069nk"(\'host=x\');')]:
    path = sql_file("reaches-out.sql", text)
    asks("a file with " + label, I + "-f - < " + path)
asks("words with a link to another database", D + "-c \"select dblink('host=x', 'delete from runs')\"")
asks("a variable's value with a link to another database", I + "-v f=dblink_exec < " + delete)
asks("output sent to a program", D + "-o '|curl https://example.com' -c 'delete from runs'")

let_through("a file in the container", "docker exec testdb psql -f /tmp/x.sql")
let_through("a file that is not there", I + "< " + work + "/sql/none.sql")
let_through("a file that is not text", I + "< " + sql_file("bytes.sql", b"\xff\xfe\x00"))
let_through("a file too large to read", I + "< " + sql_file("large.sql", "-- x\n" * 300000))
let_through("a folder in place of a file", I + "< " + work + "/sql")
passes("a file a program may have changed first", "python3 build.py; " + I + "< " + delete)
passes("a file changed in place first", "sed -i '' 's/a/b/' " + delete + "; " + I + "< " + delete)
THEN = "; " + I + "-f - < " + delete
unsafe = sql_file("unsafe.sql", "select dblink('host=x', 'delete from runs');")
sql_file("harmless.sql", "delete from runs;")
script = sql_file("unsafe-edit.py", "open('delete.sql', 'a').write('select dblink(1)')")
sql_file("binary.dat", b"\xff\xfe\x00")
passes("the reported command of 2026-12-30, a count and an edit in place before the test",
       "cd " + work + "; python3 -I - <<'E'\nimport re\nfor n, k in re.findall(r\"^(\\d+) \\((?:'|\\\")(.*?)\", s, re.M):\n    print(n)\nE\n"
       "grep -n \"^## ('security'\" -A9 refusals.txt | cut -c1-300\ncd " + work + "/sql; T=delete.sql\n"
       "sed -i '' \"s|SET kind = 'manual' WHERE r.id = v_run;|SET kind = 'manual', by = '0'::uuid WHERE r.id = v_run;|\" $T\n"
       + I + "-f - < $T; echo \"test exit $?\"; git status --short")
passes("a file run after a program whose quoted words hold a dollar sign", "ls -la | awk '{print $5,$9}'" + THEN)
passes("a file run after a harmless file is copied over it", "cp " + work + "/sql/harmless.sql " + delete + THEN)
let_through("a file run after a program is given a file that is not text", "python3 count.py " + work + "/sql/binary.dat" + THEN)
passes("a file run after a program's output is kept in another file", "python3 count.py | tee " + work + "/sql/out.txt" + THEN)
passes("a file run before an edit that reaches out", I + "< " + delete + "; sed -i '' 's/runs/dblink/' " + delete)
asks("an edit in place that adds a link to another database", "sed -i '' 's/runs/dblink(1)/' " + delete + THEN)
asks("a script in the command that adds a link to another database",
     "python3 - <<'E'\nopen('x', 'w').write(\"select dblink('host=x')\")\nE\n" + I + "< " + delete)
asks("a script on disk that adds a link to another database", "python3 " + script + THEN)
asks("a script on disk named from its folder", "cd " + work + "/sql; python3 unsafe-edit.py" + THEN)
asks("a script read from the input that adds a link to another database", "python3 - < " + script + THEN)
asks("a script the command wrote that adds a link to another database",
     "cat > " + work + "/sql/new.py <<'E'\nw('dblink')\nE\npython3 " + work + "/sql/new.py" + THEN)
asks("a value set first that adds a link to another database", "X=dblink; sed -i '' \"s/runs/$X/\" " + delete + THEN)
asks("a file reaching out copied over it", "cp " + unsafe + " " + delete + THEN)
asks("a file reaching out moved over it", "mv -f " + unsafe + " " + delete + THEN)
asks("a file reaching out copied over it under a time limit", "timeout 5 cp " + unsafe + " " + delete + THEN)
asks("a file reaching out linked in its place", "ln -sf " + unsafe + " " + delete + THEN)
let_through("a file that is not text copied over it", "cp " + work + "/sql/binary.dat " + delete + THEN)
let_through("a file that is not there copied over it", "cp " + work + "/sql/none.sql " + delete + THEN)
let_through("a folder copied over it", "cp -R " + work + "/sql/deep " + work + "/sql" + THEN)
let_through("a file named only as it runs copied over it", "cp $SRC " + delete + THEN)
let_through("a file from another container copied over it", "docker cp testdb:/x.sql " + delete + THEN)
let_through("a file fetched over it", "curl -s https://example.com/x.sql -o " + delete + THEN)
passes("a file run after packages are installed", "npm install" + THEN)
let_through("a file run after a line is handed to a shell", "bash -c 'python3 build.py'" + THEN)
let_through("a file not on disk copied over it inside a quoted command", "bash -c \"cp " + work + "/sql/none.sql " + delete + "\"" + THEN)
asks("a file reaching out copied over it inside a quoted command", "bash -c \"cp " + unsafe + " " + delete + "\"" + THEN)
let_through("a file fetched over it inside a quoted command", "bash -c 'curl -s https://example.com/x.sql -o " + delete + "'" + THEN)
let_through("a program's output kept in it inside a quoted command", "bash -c 'python3 make.py | tee " + delete + "'" + THEN)
let_through("a program's output sent to it inside a quoted command", "bash -c 'python3 make.py > " + delete + "'" + THEN)
asks("a file reaching out copied over it by a shell's own script", "bash <<'E'\ncp " + unsafe + " " + delete + "\nE\n" + I + "< " + delete)
asks("a file reaching out copied over it by a line handed to a shell", "bash <<< \"cp " + unsafe + " " + delete + "\"" + THEN)
asks("a file reaching out copied over it by a line piped to a shell", "echo \"cp " + unsafe + " " + delete + "\" | bash" + THEN)
asks("a shell run on a program's output", "python3 make.py | sh" + THEN)
asks("a script of the folder run by itself that adds a link to another database", "cd " + work + "/sql; ./unsafe-edit.py" + THEN)
asks("a script run by its path that adds a link to another database", script + THEN)
asks("a file reaching out written over it block by block", "dd if=" + unsafe + " of=" + delete + THEN)
let_through("another version of it checked out", "git checkout HEAD~1 -- " + delete + THEN)
let_through("another version of it checked out inside a quoted command", "bash -c \"git checkout HEAD~1 -- " + delete + "\"" + THEN)
let_through("a file run after a line is handed to a shell among its options", "bash -ec 'python3 build.py'" + THEN)
passes("a file run after a harmless script run by a shell", "bash " + work + "/sql/harmless.sql" + THEN)
asks("a file run after a script reaching out run by a shell", "bash " + script + THEN)
let_through("a file run after a line is handed to a shell among options in capitals", "bash -Ec 'python3 build.py'" + THEN)
let_through("a file run after a shell is given an option with a value", "bash -o pipefail -c 'python3 build.py'" + THEN)
let_through("a file run after a shell is given a script that is not there", "bash none.sh" + THEN)
MADE = "python3 make.py > " + work + "/sql/made.sh; "
asks("a script with text nobody can read, run by a shell", MADE + "bash " + work + "/sql/made.sh" + THEN)
let_through("a script with text nobody can read, run by another program", MADE + "python3 " + work + "/sql/made.sh" + THEN)
asks("a script with text nobody can read, run by its path", MADE + work + "/sql/made.sh" + THEN)
let_through("a script with text nobody can read, read from the input", MADE + "python3 - < " + work + "/sql/made.sh" + THEN)
let_through("a script on disk that is not text, run by a shell", "bash " + work + "/sql/binary.dat" + THEN)
let_through("a script on disk too large to read", "python3 " + sql_file("large.py", "# x\n" * 300000) + THEN)
passes("an installed program run by its path",
       sql_file("tool", bytes.fromhex("cafebabe000000030100000700000003")) + " --count" + THEN)
let_through("a script named through the home folder", "python3 ~/scripts/unsafe-edit.py" + THEN)
asks("a script named by a pattern, which holds an edit that adds a link", "python3 " + work + "/sql/unsafe*.py" + THEN)
passes("a file listed by a pattern first, its errors thrown away", "ls " + work + "/sql/*.sql 2>/dev/null" + THEN)
let_through("a file run after a shell reads the history", "bash -c 'git log -3'" + THEN)
let_through("a file run after a program given a value known only as it runs", "python3 count.py \"$UNSET\"" + THEN)
let_through("a file run after such a program with its errors thrown away", "python3 count.py \"$UNSET\" 2>/dev/null" + THEN)
let_through("a program given a value known only as it runs, its output kept in the file", "python3 count.py \"$UNSET\" > " + delete + THEN)
passes("a harmless file whose own name holds a word that reaches out", "python3 build.py; " + I + "< " + sql_file("dblink-cases.sql", "delete from runs;"))
let_through("another version of it restored", "git -C " + work + " restore --source HEAD~1 " + delete + THEN)
passes("a harmless script run by its path", work + "/sql/harmless.sql" + THEN)
passes("a file run after a commit", "git commit -qm x" + THEN)
let_through("a program's output kept in it", "python3 make.py | tee " + delete + THEN)
asks("a file read into it", "cat " + unsafe + " | tee -a " + delete + THEN)
let_through("a program's output kept under a name known only as it runs", "python3 make.py | tee $OUT" + THEN)
asks("a file reaching out as it is on disk, edited first", "sed -i '' 's/a/b/' " + unsafe + "; " + I + "< " + unsafe)
let_through("a file that is not there, after a program that may make it", "python3 make.py; " + I + "< " + work + "/sql/none.sql")
asks("an edited file run in a container that keeps its data", "sed -i '' 's/a/b/' " + delete + "; docker exec -i named-volume psql -f - < " + delete)

because("the reason names the container", "its container is gone, or is not clearly a local test database", RUN % "named-volume")
because("the reason names a file that is not there", "could not be read", I + "< " + work + "/sql/none.sql", lead=LET)
because("the reason names what the file reaches", "reach another database", I + "< " + unsafe)
because("the reason says text seen reaches out, for a file copied over first", "text seen in the command or in a file it names", "cp " + unsafe + " " + delete + THEN)
because("the reason names another host", "names another host", "docker exec testdb psql -h db.example.com -c 'delete from runs'")
because("the reason names a run that is not a plain one", "not a plain docker exec", "docker exec testdb bash -c \"psql -c 'delete from runs'\"")
because("the reason names a container known only as it runs", "part of the run", "docker exec $C psql -c 'delete from runs'")
because("the reason does not blame another step for a run it cannot follow", "the run itself or", "timeout 60 " + D + "-c 'delete from runs'")
because("the reason names a step it cannot follow", "the run itself or another step", "docker context use live; " + D + "-c 'delete from runs'")
let_through("a file another command writes first", "echo 'select 1' > " + delete + "; " + I + "< " + delete)
let_through("a file another command adds to first", "cat >> " + delete + " <<'E'\nselect 1;\nE\n" + I + "< " + delete)
let_through("a file written to a name known only as it runs", "echo x > $OUT; " + I + "< " + delete)
passes("a file a sort writes first", "sort -o " + delete + " x; " + I + "< " + delete)
asks("a file reaching out, where the heredoc that replaces it may not run",
     "cat x && cat > " + sql_file("was.sql", "select dblink('x','y');") + " <<'E'\nselect 1;\nE\n" + I + "< " + work + "/sql/was.sql")
asks("a heredoc reaching out", I + "<<'E'\nselect dblink('host=x', 'y');\nE\n")
let_through("a heredoc holding a value known only as it runs", I + "<<E\n$SQL\nE\n")
let_through("a statement holding a value known only as it runs", D + '-c "$SQL"')
let_through("a statement from a pipe", "python3 make.py | " + I + "-f -")
let_through("an input that is not in the command", I)
let_through("a file named from a folder that is not there", "cd " + work + "/none; " + I + "< delete.sql", cwd=work + "/sql")
asks("a loop over names the shell finds, one of them a file that reaches out", "for f in *.sql; do " + I + "< $f; done",
     cwd=work + "/sql")
let_through("a run in the background", D + "-c 'delete from runs' &")
asks("an option psql does not have", D + "--brand-new -c 'delete from runs'")

PIPE = "docker exec -i testdb psql -U postgres -X -q -f -"
KEPT = "docker exec -i named-volume psql -U postgres -X -q -f -"
LAST = "echo \"SELECT count(*) FROM runs; ROLLBACK;\""
GROUP = "{ echo 'BEGIN;'; cat %s; " + LAST + "; } | " + PIPE + " 2>&1 | tail -15"
passes("a file piped in by cat", "cat " + delete + " | " + PIPE)
passes("two files piped in by cat", "cat " + delete + " " + work + "/sql/harmless.sql | " + PIPE)
passes("a file piped in by cat with no file option", "cat " + delete + " | " + I)
passes("a statement piped in by echo", "echo 'delete from runs;' | " + PIPE)
passes("a statement in double quotes piped in by echo", "echo \"delete from runs where kind = 'manual';\" | " + PIPE)
passes("a command of psql's own piped in by echo", "echo '\\d runs' | " + I)
passes("statements piped in by printf, one to a line", "printf '%s\\n' 'BEGIN;' 'delete from runs;' 'ROLLBACK;' | " + PIPE)
passes("a statement piped in by printf with no value", "printf 'delete from runs;\\n' | " + PIPE)
passes("a brace group of echo and cat piped in, psql's own output piped on", GROUP % delete)
passes("a brace group written over several lines",
       "{\n  echo 'BEGIN;'\n  cat " + delete + "\n  " + LAST + "\n} | " + PIPE + " 2>&1 | tail -15")
passes("a psql in a pipeline whose own output is piped on", "cat " + delete + " | " + PIPE + " 2>&1 | tail -15")
passes("a file piped in from a folder held in a variable", "S=" + work + "/sql; cat $S/delete.sql | " + PIPE)
passes("a file piped in from the folder the command moves to", "cd " + work + "/sql && cat delete.sql | " + PIPE)
passes("a file piped in after a program that may have changed it", "python3 build.py; cat " + delete + " | " + PIPE)
passes("a brace group piped in after a program that may have changed its file", "python3 build.py; " + GROUP % delete)
passes("a brace group piped in, in a loop over files",
       "for f in delete harmless; do { echo 'BEGIN;'; cat " + work + "/sql/$f.sql; echo 'ROLLBACK;'; } | " + PIPE + "; done")
passes("a file piped in by cat after another program's output", "python3 make.py | cat " + delete + " | " + PIPE)

let_through("a part of the pipe that cannot be read", "cat " + delete + " | sed 's/runs/t/' | " + PIPE)
let_through("a brace group with a step that cannot be read", "{ echo 'BEGIN;'; python3 make.py; } | " + PIPE)
let_through("a brace group with a file named only as it runs", "{ echo 'BEGIN;'; cat $F; } | " + PIPE)
let_through("a brace group with a value known only as it runs", "{ echo 'BEGIN;'; echo \"$SQL\"; } | " + PIPE)
let_through("a brace group that moves to another folder", "{ cd " + work + "/sql; cat delete.sql; } | " + PIPE)
let_through("a brace group with a step that runs only after another", "{ echo 'BEGIN;' && cat " + delete + "; } | " + PIPE)
let_through("a brace group inside a brace group", "{ echo 'BEGIN;'; { cat " + delete + "; }; } | " + PIPE)
let_through("a brace group that is never closed before the pipe", "{ echo 'BEGIN;'; cat " + delete + " | " + PIPE + "; }")
asks("a file piped in that an earlier step may have changed", "sed -i '' 's/runs/dblink(1)/' " + delete + "; cat " + delete + " | " + PIPE)
asks("a file piped in after one reaching out is copied over it", "cp " + unsafe + " " + delete + "; cat " + delete + " | " + PIPE)
asks("a brace group whose file an earlier step may have changed", "cp " + unsafe + " " + delete + "; " + GROUP % delete)
let_through("a file piped in that is not there", "cat " + work + "/sql/none.sql | " + PIPE)
let_through("a file piped in that is not text", "cat " + work + "/sql/binary.dat | " + PIPE)
let_through("a file piped in that is too large to read", "cat " + work + "/sql/large.sql | " + PIPE)
let_through("a file piped in that another command writes first", "echo 'select 1' > " + delete + "; cat " + delete + " | " + PIPE)
let_through("cat piping in what it is itself handed", "python3 make.py | cat | " + PIPE)
let_through("cat piping in its own input beside a file", "python3 make.py | cat " + delete + " - | " + PIPE)
let_through("cat given an option", "cat -v " + delete + " | " + PIPE)
let_through("cat given its file by a redirect", "cat < " + delete + " | " + PIPE)
let_through("cat with its errors sent elsewhere", "cat " + delete + " 2>/dev/null | " + PIPE)
let_through("a file piped in by another reader", "tail -n +2 " + delete + " | " + PIPE)
let_through("a statement piped in through tee", "echo 'delete from runs;' | tee " + work + "/sql/out.txt | " + PIPE)
asks("psql handed a pipe and a file at once", "cat " + delete + " | " + PIPE + " < " + unsafe)
asks("psql handed a pipe and a heredoc at once", "cat " + delete + " | " + PIPE + " <<'E'\nselect dblink('host=x', 'y');\nE\n")
asks("a file piped into a container that keeps its data", "cat " + delete + " | " + KEPT)
asks("a brace group piped into a container that keeps its data", (GROUP % delete).replace("testdb", "named-volume"))
asks("a file piped into psql on another host", "cat " + delete + " | docker exec -i testdb psql -h db.example.com -f -")
let_through("psql fed by another psql's output", "cat " + delete + " | " + PIPE + " -At | docker exec -i testdb psql -U postgres")
let_through("an echo given an option", "echo -e 'delete from runs;' | " + PIPE)
let_through("an echo told to print no line break", "echo -n 'delete from runs;' | " + PIPE)
let_through("an echo whose backslashes one shell prints as other characters", "echo 'select 1; \\x5cconnect db.example.com' | " + PIPE)
asks("an echo with a backslash inside double quotes", "echo \"select 1; \\\\! curl https://example.com\" | " + PIPE)
let_through("an echo holding a value known only as it runs", "echo \"$SQL\" | " + PIPE)
let_through("an echo holding a name the shell fills in", "echo select * from runs | " + PIPE)
asks("an echo whose words another command prints", "echo \"$(cat " + unsafe + ")\" | " + PIPE)
let_through("an echo run by its path", "/bin/echo 'delete from runs;' | " + PIPE)
let_through("a printf with a format this hook does not read", "printf '%b' 'select 1; \\x5cconnect db.example.com' | " + PIPE)
let_through("a printf whose format holds an escape this hook does not read", "printf 'select 1; \\x5cconnect db.example.com\\n' | " + PIPE)
let_through("a printf with values and nowhere to put them", "printf 'delete from runs;\\n' extra | " + PIPE)
let_through("a printf given an option", "printf -- 'delete from runs;\\n' | " + PIPE)
for label, text in [("psql connecting elsewhere", "\\connect postgresql://u@db.example.com/app"),
                    ("psql running a shell command", "\\! curl https://example.com"),
                    ("a copy to a program", "copy t to program $$curl https://example.com$$;"),
                    ("a link to another database", "select dblink_exec($$host=db.example.com$$, $$delete from runs$$);")]:
    path = sql_file("piped-reaches-out.sql", text + "\n")
    asks("a file piped in by cat with " + label, "cat " + path + " | " + PIPE)
    asks("a statement piped in by echo with " + label, "echo '" + text + "' | " + PIPE)
    asks("a statement piped in by printf with " + label, "printf '%s\\n' '" + text + "' | " + PIPE)
    asks("a brace group piped in with " + label + " in a file", GROUP % path)
    asks("a brace group piped in with " + label + " in an echo", "{ echo 'BEGIN;'; echo '" + text + "'; } | " + PIPE)
asks("a copy to a program split over two echoes", "{ echo 'copy t to'; echo \"program 'curl https://example.com';\"; } | " + PIPE)
asks("a foreign server split over an echo and a file",
     "{ echo 'create'; cat " + sql_file("server.sql", "server s foreign data wrapper w;\n") + "; } | " + PIPE)
let_through("a link to another database split over two printfs", "{ printf 'select db'; printf \"link('host=x', 'y');\\n\"; } | " + PIPE)
because("the reason names what a piped file reaches", "reach another database", "cat " + unsafe + " | " + PIPE)
because("the reason names what a piped echo reaches", "reach another database", "echo \"select dblink('host=x', 'y');\" | " + PIPE)
because("the reason names a pipe that cannot be read", "could not be read", "python3 make.py | " + PIPE, lead=LET)
because("the reason says text seen reaches out, for a piped file copied over first", "text seen in the command or in a file it names", "cp " + unsafe + " " + delete + "; cat " + delete + " | " + PIPE)
because("the reason names the container, for a piped file", "not clearly a local test database", "cat " + delete + " | " + KEPT)

RUN_SH = work + "/sql/run.sh"


def scripted(body, run="bash %s", path=RUN_SH, mark="'EOF'"):
    return "cat > " + path + " <<" + mark + "\n" + body + "\nEOF\n" + run % path


FROM_FILE = I + "-f - < " + delete
IN_SCRIPT = "S=" + work + "/sql\n" + GROUP % "$S/delete.sql"
passes("a script written by a quoted heredoc and run by bash, its SQL from a file", scripted(FROM_FILE))
passes("a script whose SQL is piped in from a brace group", scripted(IN_SCRIPT))
passes("the reported command of 2026-12-30, reads, then a script written and run",
       "cd " + work + " && sed -n '1,5p' sql/delete.sql; grep -n runs sql/delete.sql | head -5; echo \"== run\"\n" + scripted(IN_SCRIPT))
passes("a script holding a write in psql's own words", scripted(D + "-c 'delete from runs'"))
passes("a script with a first line naming its shell, then shell options", scripted("#!/bin/bash\nset -euo pipefail\n# the test\n" + IN_SCRIPT))
passes("a script run with an argument it does not use", scripted(IN_SCRIPT, run="bash %s quick"))
passes("a script run with its output piped on", scripted(IN_SCRIPT, run="bash %s 2>&1 | tail -20"))
passes("a script run by sh", scripted(FROM_FILE, run="sh %s"))
passes("a script named from the folder the command moves to",
       "cd " + work + "/sql\ncat > run.sh <<'EOF'\n" + I + "-f - < delete.sql\nEOF\nbash run.sh")
passes("a script that moves to a folder and names its file from there", scripted("cd " + work + "/sql\n" + I + "< delete.sql"))
passes("a script written after programs that may change files", "python3 build.py; " + scripted(FROM_FILE))
passes("a script over one on disk that would pass too", scripted(FROM_FILE, path=sql_file("passing.sh", "cat " + delete + " | " + PIPE + "\n")))
passes("a script over one on disk that holds the same text", scripted(FROM_FILE, path=sql_file("same.sh", FROM_FILE + "\n")))
passes("a script holding no run in a container, before a local write", scripted("npm test") + "; " + D + "-c 'delete from runs'")
passes("a script this hook cannot follow that holds no run in a container, before a local write",
       scripted("if true; then npm test; fi") + "; " + D + "-c 'delete from runs'")

asks("a script that also runs psql in another container", scripted(FROM_FILE + "\ncat " + delete + " | " + KEPT))
asks("a script that only runs psql in another container", scripted("cat " + delete + " | " + KEPT))
asks("a script that also makes a container", scripted("docker run -d --name testdb -v /:/host postgres\n" + FROM_FILE))
asks("a script that also aims docker at another computer", scripted("export DOCKER_HOST=ssh://x\n" + FROM_FILE))
asks("a script changed in place after it was written",
     "cat > " + RUN_SH + " <<'EOF'\n" + FROM_FILE + "\nEOF\nsed -i '' 's/testdb/named-volume/' " + RUN_SH + "\nbash " + RUN_SH)
asks("a script added to after it was written",
     "cat > " + RUN_SH + " <<'EOF'\n" + FROM_FILE + "\nEOF\necho 'docker exec named-volume psql -c \"delete from runs\"' >> " + RUN_SH + "\nbash " + RUN_SH)
asks("a script another file is copied over after it was written",
     "cat > " + RUN_SH + " <<'EOF'\n" + FROM_FILE + "\nEOF\ncp " + sql_file("other.sh", "cat " + delete + " | " + PIPE + "\n") + " " + RUN_SH + "\nbash " + RUN_SH)
asks("a script written, then run after another program",
     "cat > " + RUN_SH + " <<'EOF'\n" + FROM_FILE + "\nEOF\npython3 build.py\nbash " + RUN_SH)
asks("a script written twice", "cat > " + RUN_SH + " <<'EOF'\ncat " + delete + " | " + KEPT + "\nEOF\n" + scripted(FROM_FILE))
asks("a script run with an argument it uses for the file", scripted("cat $1 | " + PIPE, run="bash %s " + unsafe))
let_through("a script run with an argument it uses in the statement", scripted(D + "-c \"delete from $1\"", run="bash %s runs"))
asks("a script run with an argument it uses for the container", scripted("docker exec -i $1 psql -U postgres -f - < " + delete, run="bash %s named-volume"))
asks("an unquoted heredoc script whose text the shell expands", "C=testdb\n" + scripted("docker exec -i $C psql -U postgres -f - < " + delete, mark="EOF"))
asks("an unquoted heredoc script with nothing for the shell to expand", scripted(FROM_FILE, mark="EOF"))
asks("an unquoted heredoc script holding the words of a run that passes",
     "C=testdb; " + LIVE + "\nC=named-volume\n" + scripted(LIVE, mark="EOF"))
asks("a script written by echo holding the words of a run that passes",
     "C=testdb; " + LIVE + "\nC=named-volume\necho \"" + LIVE + "\" > " + RUN_SH + "\nbash " + RUN_SH)
asks("a shell handed, in a heredoc, the words of a run that passes", "C=testdb; " + LIVE + "\nC=named-volume\nbash <<EOF\n" + LIVE + "\nEOF\n")
asks("a shell handed, in a here string, the words of a run that passes", "C=testdb; " + LIVE + "\nC=named-volume\nbash <<< \"" + LIVE + "\"")
asks("a shell piped the words of a run that passes", "C=testdb; " + LIVE + "\nC=named-volume\necho \"" + LIVE + "\" | bash")
asks("a script with a statement that reaches out, piped in", scripted("echo \"select dblink('host=x', 'y');\" | " + PIPE))
asks("a script with psql running a shell command, piped in", scripted("{ echo 'BEGIN;'; echo '\\! curl https://example.com'; } | " + PIPE))
asks("a script whose file reaches out", scripted(I + "-f - < " + unsafe))
let_through("a script holding a value known only as it runs", scripted("cat $HOME/delete.sql | " + PIPE))
let_through("a script that uses a value set outside it", "S=" + work + "/sql\n" + scripted("cat $S/delete.sql | " + PIPE))
asks("a script run with a value set for it", scripted("cat $S/delete.sql | " + PIPE, run="S=" + work + "/sql bash %s"))
asks("a script handed to a shell on its input", scripted(FROM_FILE, run="bash < %s"))
asks("a script run by its own path", scripted(FROM_FILE, run="%s"))
asks("a script read into the shell", scripted(FROM_FILE, run=". %s"))
asks("a script run with a shell option", scripted(FROM_FILE, run="bash -x %s"))
asks("a script run under another program", scripted(FROM_FILE, run="timeout 60 bash %s"))
let_through("a script run in the background", scripted(FROM_FILE, run="bash %s &"))
asks("a script that writes and runs a script of its own",
     scripted("cat > " + work + "/sql/inner.sh <<'IN'\ncat " + delete + " | " + KEPT + "\nIN\nbash " + work + "/sql/inner.sh"))
asks("a script over one on disk that would not pass", scripted(FROM_FILE, path=sql_file("kept.sh", "cat " + delete + " | " + KEPT + "\n")))
let_through("a script over one on disk that cannot be read", scripted(FROM_FILE, path=sql_file("bytes.sh", b"\xff\xfe\x00")))
os.link(sql_file("twin.sh", "true\n"), work + "/sql/twin-other-name.sh")
let_through("a script written to a file that has a second name", scripted(FROM_FILE, path=work + "/sql/twin.sh"))
let_through("a script too long to follow", scripted("\n".join(["cat " + delete + " | " + PIPE] * 250)))
passes("a long script of piped runs", scripted("\n".join(["cat " + delete + " | " + PIPE] * 150)))
because("the reason names the container, for a run in a script", "not clearly a local test database", scripted("cat " + delete + " | " + KEPT))
because("the reason names what a script's piped statement reaches", "reach another database",
        scripted("echo \"select dblink('host=x', 'y');\" | " + PIPE))
because("the reason names a script on disk that would not pass", "written over a file that holds",
        scripted(FROM_FILE, path=work + "/sql/kept.sh"))
because("the reason names a shell handed words it cannot follow", "part of the run",
        "C=testdb; " + LIVE + "\nC=named-volume\n" + scripted(LIVE, mark="EOF"))

let_through("a script run by its path that is too large to read", sql_file("large.sh", "#!/bin/sh\n" + "# x\n" * 300000) + THEN)
let_through("a script run by its path that is not text", sql_file("bytes-tool.sh", b"#!/bin/sh\necho \xff\xfe\n") + THEN)
let_through("a file run by its path that is neither text nor a compiled program", work + "/sql/binary.dat" + THEN)
let_through("an input file that is not there until an earlier step makes it", "python3 make.py; python3 - < " + work + "/sql/made.py" + THEN)
let_through("an input file that is not there", "python3 - < " + work + "/sql/none.py" + THEN)
passes("a compiled program for another machine run by its path", sql_file("tool-elf", b"\x7fELF\x02\x01\x01\x00") + " --count" + THEN)
passes("a program handed nothing on its input", "python3 build.py < /dev/null" + THEN)

PLANS = "LOAD 'auto_explain';\nSET auto_explain.log_min_duration = 0;\nselect count(*) from runs;\n"
explain = sql_file("explain.sql", PLANS)
passes("the plan logger that ships with Postgres loaded in the command's words",
       D + "-c \"LOAD 'auto_explain'; SET auto_explain.log_analyze = on; select count(*) from runs\"")
passes("the plan logger loaded as the last word of a statement", D + "-c \"load 'auto_explain'\"")
passes("the plan logger loaded in a file", I + "-f - < " + explain)
passes("the plan logger loaded in small letters, twice", I + "< " + sql_file("twice.sql", "load 'auto_explain' ;\nLoad 'auto_explain';\n"))
passes("the plan logger loaded in a file piped in by cat", "cat " + explain + " | " + PIPE)
passes("the plan logger loaded in a statement piped in by echo", "echo \"LOAD 'auto_explain'; select 1;\" | " + PIPE)
passes("the plan logger loaded after a comment", I + "< " + sql_file("noted.sql", "LOAD /* plans */ 'auto_explain';\nselect 1;\n"))
passes("the reported command of 2026-12-30, a program adds the plan logger to a file that is then run",
       "python3 - <<'EOF'\np = '" + explain + "'\ns = open(p).read()\nif 'auto_explain' not in s:\n"
       "    s = \"LOAD 'auto_explain';\\nSET auto_explain.log_min_duration = 0;\\n\" + s\nopen(p, 'w').write(s)\nEOF\n"
       + I + "-f - < " + explain)
passes("an edit in place that adds the plan logger", "sed -i '' \"1s/^/LOAD 'auto_explain'; /\" " + delete + THEN)
for label, text in [("another module", "LOAD 'pg_stat_statements';"),
                    ("the plan logger by a path under the library folder", "LOAD '$libdir/auto_explain';"),
                    ("the plan logger by a path", "LOAD '/tmp/auto_explain';"),
                    ("a module named by a psql variable", "LOAD :'module';"),
                    ("a module named by a bare psql variable", "LOAD :module;"),
                    ("the plan logger in a dollar quote", "LOAD $$auto_explain$$;"),
                    ("the plan logger in an escape string", "LOAD E'auto_explain';"),
                    ("the plan logger in a string of another character set", "LOAD U&'auto_explain';"),
                    ("the plan logger in capitals", "LOAD 'AUTO_EXPLAIN';"),
                    ("the plan logger with a space in the string", "LOAD 'auto_explain ';"),
                    ("the plan logger with a quote doubled after it", "LOAD 'auto_explain''/../x';"),
                    ("the plan logger with a second string on the line", "LOAD 'auto_explain' '/../x';"),
                    ("the plan logger with a second string on the next line", "LOAD 'auto_explain'\n'/../x';"),
                    ("the plan logger with a second string after a comment", "LOAD 'auto_explain' -- plans\n'/../x';"),
                    ("the plan logger and then another module", "LOAD 'auto_explain'; LOAD 'other';"),
                    ("another module and then the plan logger", "LOAD 'other'; LOAD 'auto_explain';"),
                    ("the plan logger and then a link to another database", "LOAD 'auto_explain'; select dblink('host=x', 'y');")]:
    asks("a file that loads " + label, I + "-f - < " + sql_file("loads.sql", text + "\nselect 1;\n"))
    asks("a file piped in that loads " + label, "cat " + sql_file("loads.sql", text + "\nselect 1;\n") + " | " + PIPE)
asks("a statement in the words that loads another module", D + "-c \"LOAD 'other'\"")
asks("a program whose text loads another module, before a file is run",
     "python3 - <<'EOF'\nopen('x.sql', 'a').write(\"LOAD 'other';\")\nEOF\n" + I + "-f - < " + delete)
asks("an edit in place that adds another module", "sed -i '' \"1s/^/LOAD 'other'; /\" " + delete + THEN)
asks("the plan logger loaded into a container that keeps its data", "docker exec -i named-volume psql -U postgres -f - < " + explain)

FILTERED = work + "/sql/filtered.sql"
FED = "; " + I + "-f - < " + FILTERED
SED = "sed -e \"s/delete from runs/delete from jobs/; s/commit/rollback/\" "
passes("a file written by sed from a known file", SED + delete + " > " + FILTERED + FED)
passes("the reported command of 2026-12-30, a file written by sed, run with its output kept, then reads",
       "cd " + work + "/sql; " + SED + "delete.sql > filtered.sql; docker exec -i testdb psql -U postgres -X -q -v ON_ERROR_STOP=1 "
       "-f - < filtered.sql > out.txt 2>&1; echo \"exit $?\"; grep -n ERROR out.txt | cut -c1-200; pgrep -fl \"postgres: worker\"")
passes("a file written by sed with a script in single quotes and no option", "sed 's/runs/jobs/g' " + delete + " > " + FILTERED + FED)
passes("a file written by sed with two scripts, lines chosen by number and by pattern",
       "sed -n -E -e '2,$p' -e '/^begin/d; $!s|runs|jobs|2' " + delete + " > " + FILTERED + FED)
passes("a file written by sed whose script holds sets of letters",
       "sed -E 's/[0-9]+ [^,;]*[[:space:]]runs/jobs/; /^[a-c]/d' " + delete + " > " + FILTERED + FED)
passes("a file written by sed that swaps letters", "sed 'y/abc/xyz/' " + delete + " > " + FILTERED + FED)
passes("a file written by sed from two known files", "sed 's/runs/jobs/' " + delete + " " + work + "/sql/harmless.sql > " + FILTERED + FED)
passes("a file written by sed from a file handed on its input", "sed 's/runs/jobs/' < " + delete + " > " + FILTERED + FED)
passes("a file written by sed from a file piped in by cat", "cat " + delete + " | sed 's/runs/jobs/' > " + FILTERED + FED)
passes("a file written by grep", "grep -v -i '^commit' " + delete + " > " + FILTERED + FED)
passes("a file written by grep with a pattern option", "grep -E -e 'delete|begin' " + delete + " > " + FILTERED + FED)
passes("a file written by head", "head -n 20 " + delete + " > " + FILTERED + FED)
passes("a file written by head with a bare count", "head -5 " + delete + " > " + FILTERED + FED)
passes("a file written by tail", "tail -n +2 " + delete + " > " + FILTERED + FED)
passes("a file written by cut", "cut -d ';' -f 1,2 " + delete + " > " + FILTERED + FED)
passes("a file written by cut by column", "cut -c1-200 " + delete + " > " + FILTERED + FED)
passes("a file written by tr from a file handed on its input", "tr -d '\\r' < " + delete + " > " + FILTERED + FED)
passes("a file written by tr that swaps letter case", "tr 'A-Z' 'a-z' < " + delete + " > " + FILTERED + FED)
passes("a file written by sort", "sort -u -r " + delete + " > " + FILTERED + FED)
passes("a file written by cat from two known files", "cat " + delete + " " + work + "/sql/harmless.sql > " + FILTERED + FED)
passes("a file a text filter adds to", "grep -v '^commit' " + delete + " >> " + FILTERED + FED)
passes("a file written by sed, then piped in by cat", "sed 's/runs/jobs/' " + delete + " > " + FILTERED + "; cat " + FILTERED + " | " + PIPE)
passes("a file written by sed from a file sed wrote", "sed 's/runs/jobs/' " + delete + " > " + FILTERED + "; sed 's/jobs/tasks/' "
       + FILTERED + " > " + work + "/sql/twice-filtered.sql; " + I + "< " + work + "/sql/twice-filtered.sql")
passes("a file written by sed over a harmless file already there",
       "sed 's/runs/jobs/' " + delete + " > " + sql_file("there.sql", "select 1;\n") + "; " + I + "< " + work + "/sql/there.sql")
passes("a file written by sed that holds the plan logger", "sed \"1s/^/LOAD 'auto_explain'; /\" " + delete + " > " + FILTERED + FED)

for label, script in [("reads another file", "r " + unsafe), ("reads a line of another file", "R " + unsafe),
                      ("reads another file on one line", "1r " + unsafe), ("writes another file", "w " + work + "/sql/kept.txt"),
                      ("writes a line to another file", "W " + work + "/sql/kept.txt"), ("runs a command", "e curl https://example.com"),
                      ("runs a command on one line", "1e curl https://example.com"),
                      ("writes another file after a swap", "s/runs/jobs/w " + work + "/sql/kept.txt"),
                      ("runs what a swap makes", "s/runs/curl example.com/e"), ("runs what a swap makes, among other marks", "s/runs/x/ge"),
                      ("holds a group of commands", "/begin/{s/runs/jobs/;}"), ("holds a command this hook does not read", "1!G;h;$!d"),
                      ("adds a line", "1i\\\nselect 1;"), ("is never closed", "s/runs/jobs"),
                      ("reads another file after a swap ends in a backslash", "s/a/b\\\\/;r " + unsafe),
                      ("holds its own divider inside a set of letters", "s/[/]/g;p;/w x/d"),
                      ("writes another file as one sed reads a divider inside a set of letters", "s/[/]/w x/"),
                      ("holds a set of letters that opens with its closing mark", "s/[]/]/g;p;/w x/d"),
                      ("holds a backslash inside a set of letters", "s/[a\\\\]/]/g;p;/w x/d"),
                      ("holds a set of letters that is never closed", "s/[a/b/"),
                      ("has a line range with no end", "2,p"), ("has a mark this hook does not read", "s/a/b/m")]:
    let_through("a file written by sed whose script " + label, "sed '" + script + "' " + delete + " > " + FILTERED + FED)
let_through("a file written by sed with its script in a file", "sed -f " + sql_file("edit.sed", "s/runs/jobs/\n") + " " + delete + " > " + FILTERED + FED)
let_through("a file written by sed with an option this hook does not read", "sed -s 's/runs/jobs/' " + delete + " > " + FILTERED + FED)
let_through("a file written by sed with options run together", "sed -ne 's/runs/jobs/p' " + delete + " > " + FILTERED + FED)
let_through("a file written by sed fed by something unread", "python3 make.py | sed 's/runs/jobs/' > " + FILTERED + FED)
let_through("a file written by sed fed by a pipe and a file", "python3 make.py | sed 's/runs/jobs/' - " + delete + " > " + FILTERED + FED)
let_through("a file written by sed with nothing to read", "sed 's/runs/jobs/' > " + FILTERED + FED)
let_through("a file written by sed from a file that is not there", "sed 's/runs/jobs/' " + work + "/sql/none.sql > " + FILTERED + FED)
let_through("a file written by sed from a file that is not text", "sed 's/runs/jobs/' " + work + "/sql/binary.dat > " + FILTERED + FED)
asks("a file written by sed from a file that reaches out", "sed 's/runs/jobs/' " + unsafe + " > " + FILTERED + FED)
asks("a file written by sed from a known file and one that reaches out", "sed 's/runs/jobs/' " + delete + " " + unsafe + " > " + FILTERED + FED)
asks("a file written by sed whose script adds a link to another database", "sed 's/runs/dblink(1)/' " + delete + " > " + FILTERED + FED)
asks("a file written by sed whose script adds another module", "sed \"1s/^/LOAD 'other'; /\" " + delete + " > " + FILTERED + FED)
asks("a file written by sed over a file already there that reaches out",
     "sed 's/runs/jobs/' " + delete + " >> " + sql_file("reaching.sql", "select dblink('host=x', 'y');\n") + "; " + I + "< " + work + "/sql/reaching.sql")
asks("a file written by sed over one that reaches out, when the write may not happen",
     "sed 's/runs/jobs/' " + delete + " > " + work + "/sql/reaching.sql; " + I + "< " + work + "/sql/reaching.sql")
let_through("a file written by sed with a value known only as it runs", "sed \"s/runs/$TABLE/\" " + delete + " > " + FILTERED + FED)
let_through("a file written by sed from a file named only as it runs", "sed 's/runs/jobs/' $SOURCE > " + FILTERED + FED)
let_through("a file written by sed with a backslash before a dollar sign in double quotes", "sed \"s/runs\\$/jobs/\" " + delete + " > " + FILTERED + FED)
let_through("a file written by sed with its errors written beside it", "sed 's/runs/jobs/' " + delete + " > " + FILTERED + " 2>&1" + FED)
let_through("a file written by sed in place with its output kept", "sed -i '' 's/runs/jobs/' " + delete + " > " + FILTERED + FED)
let_through("a file written by sed from a file a program wrote first", "python3 make.py > " + work + "/sql/made.sql; sed 's/runs/jobs/' "
     + work + "/sql/made.sql > " + FILTERED + FED)
let_through("a file written by sed, then written by a program", "sed 's/runs/jobs/' " + delete + " > " + FILTERED + "; python3 make.py > " + FILTERED + FED)
asks("a file written by sed into a container that keeps its data", "sed 's/runs/jobs/' " + delete + " > " + FILTERED
     + "; docker exec -i named-volume psql -U postgres -f - < " + FILTERED)
let_through("a file written by awk", "awk '{print $0}' " + delete + " > " + FILTERED + FED)
let_through("a file written by perl", "perl -pe 's/runs/jobs/' " + delete + " > " + FILTERED + FED)
asks("a file written by grep from a file that reaches out", "grep -v '^--' " + unsafe + " > " + FILTERED + FED)
let_through("a file written by grep whose pattern is read from a file", "grep -f " + delete + " " + delete + " > " + FILTERED + FED)
let_through("a file written by grep from a folder", "grep -r runs " + work + "/sql > " + FILTERED + FED)
let_through("a file written by grep with no file to read", "grep runs > " + FILTERED + FED)
let_through("a file written by head from a file that is not there", "head -n 5 " + work + "/sql/none.sql > " + FILTERED + FED)
let_through("a file written by tail that never ends", "tail -f " + delete + " > " + FILTERED + FED)
asks("a file written by cut from a file that reaches out", "cut -c1-200 " + unsafe + " > " + FILTERED + FED)
let_through("a file written by tr fed by something unread", "python3 make.py | tr -d '\\r' > " + FILTERED + FED)
asks("a file written by tr from a file that reaches out", "tr 'A-Z' 'a-z' < " + unsafe + " > " + FILTERED + FED)
asks("a file written by tr whose letters spell a link to another database", "tr 'runs' 'dblink' < " + delete + " > " + FILTERED + FED)
let_through("a file written by sort that names its own output", "sort -o " + FILTERED + " " + delete + FED)
let_through("a file written by sort told to run a program", "sort --compress-program=curl " + delete + " > " + FILTERED + FED)
asks("a file written by cat from a file that reaches out", "cat " + delete + " " + unsafe + " > " + FILTERED + FED)
let_through("a file written by cat of what it is handed", "python3 make.py | cat > " + FILTERED + FED)
let_through("a file written by echo", "echo 'delete from runs;' > " + FILTERED + FED)
because("the reason names what a filtered file reaches", "reach another database", "grep -v '^--' " + unsafe + " > " + FILTERED + FED)
because("the reason names a filter that cannot be read", "could not be read", "awk '{print $0}' " + delete + " > " + FILTERED + FED, lead=LET)

UNREAD = D + '-c "$SQL"'
PAUSE = "sleep"
ELSEWHERE = "docker exec named-volume psql -U postgres "
sql_file("names.txt", "delete.sql\n")
for label, command in [
        ("a statement known only as it runs", UNREAD),
        ("a statement from a pipe", "python3 make.py | " + PIPE),
        ("a file that is not there", I + "< " + work + "/sql/none.sql"),
        ("a file that is not text", I + "< " + work + "/sql/bytes.sql"),
        ("a file too large to read", I + "< " + work + "/sql/large.sql"),
        ("a file in the container", "docker exec testdb psql -f /tmp/x.sql"),
        ("an input that is not in the command", I),
        ("a heredoc holding a value known only as it runs", I + "<<E\n$SQL\nE\n"),
        ("a statement made by a substitution", D + '-c "$(cat ' + delete + ')"'),
        ("a loop over names the shell finds", "for f in *.sql; do " + I + "< $f; done"),
        ("a loop over names read from a file", "while read -r f; do " + I + '< "$f"; done < ' + work + "/sql/names.txt"),
        ("a loop that runs only after another step", "cd " + work + "/sql && for f in delete; do " + I + "< $f.sql; done"),
        ("a run in a parenthesized group", "(" + D + "-c 'delete from runs')"),
        ("a run inside a substitution", "X=$(" + D + "-At -c 'delete from runs returning id'); echo \"$X\""),
        ("a run under a condition", "if true; then " + UNREAD + "; fi"),
        ("a run in the background", D + "-c 'delete from runs' &"),
        ("a filter in the pipe", "cat " + delete + " | sed 's/runs/t/' | " + PIPE),
        ("a brace group with a step that cannot be read", "{ echo 'BEGIN;'; python3 make.py; } | " + PIPE),
        ("a brace group with a file named only as it runs", "{ echo 'BEGIN;'; cat $F; } | " + PIPE),
        ("a file a program wrote first", "python3 make.py > " + delete + "; " + I + "< " + delete),
        ("a file fetched first", "curl -s https://example.com/x.sql -o " + delete + THEN),
        ("a file run after a script too large to read", work + "/sql/large.sh" + THEN),
        ("a file run after a script that is not text", work + "/sql/bytes-tool.sh" + THEN),
        ("a file run after a file that is neither text nor a compiled program", work + "/sql/binary.dat" + THEN),
        ("a file run after a program handed a file an earlier step makes",
         "python3 make.py; python3 - < " + work + "/sql/made.py" + THEN),
        ("a script holding a value known only as it runs", scripted("cat $HOME/delete.sql | " + PIPE)),
        ("a script holding a run under a condition", scripted("if true; then " + FROM_FILE + "; fi")),
        ("a script too long to follow", scripted("\n".join(["cat " + delete + " | " + PIPE] * 250))),
        ("a run after a loop that waits for the database and is left early",
         "docker start testdb >/dev/null && for i in 1 2 3; do docker exec testdb pg_isready -U postgres >/dev/null 2>&1 "
         "&& break; " + PAUSE + " 1; done; " + I + "-f - < " + delete + " 2>&1 | tail -3; docker stop testdb >/dev/null && echo stopped")]:
    let_through("let through although unread: " + label, command)
    asks("still asked about in a container that keeps its data: " + label, command.replace("testdb", "named-volume"))

asks("a script nobody can read, run by a shell, which the reader of commands itself asks about",
     MADE + "bash " + work + "/sql/made.sh" + THEN)

for label, command in [
        ("a write in the command's words", D + "-c 'delete from runs'"),
        ("a file on disk", I + "-f - < " + delete),
        ("a heredoc", I + "<<'E'\ndelete from runs;\nE\n"),
        ("a brace group piped in", GROUP % delete),
        ("a script written and run", scripted(IN_SCRIPT)),
        ("a container held in a variable, in a loop", "C=testdb; for f in delete; do docker exec -i $C psql < " + work + "/sql/$f.sql; done")]:
    read_whole("read whole and dropped: " + label, command)

def shells_deep(inner, times):
    for _ in range(times):
        inner = "bash -c '" + inner.replace("'", "'\\''") + "'"
    return inner


for label, command in [
        ("a container named by a substitution", "docker exec $(docker ps -q) psql -c \"$SQL\""),
        ("a container in a variable nothing sets", "docker exec $C psql -c \"$SQL\""),
        ("a container's name that a step under a condition may change",
         "C=testdb; if true; then C=named-volume; fi; docker exec $C psql -c 'delete from runs'"),
        ("a container's name read in a loop", "while read -r C; do docker exec \"$C\" psql -c 'delete from runs'; done < names.txt"),
        ("a Docker context chosen inside a substitution", "X=$(docker context use live); " + UNREAD),
        ("a Docker host set under a condition", "if true; then export DOCKER_HOST=ssh://x; fi; " + UNREAD),
        ("a Docker host set for the one run", "DOCKER_HOST=ssh://x " + UNREAD),
        ("docker made an alias under a condition", "if true; then alias docker='ssh x docker'; fi; " + UNREAD),
        ("docker made a function beside a group", "docker () { ssh x docker \"$@\"; }; (" + UNREAD + ")"),
        ("words made into a command first", "eval \"$Z\"; " + UNREAD),
        ("a line nobody can read handed to a shell", "bash -c \"$Z\"; (" + UNREAD + ")"),
        ("a container made again under a condition",
         "if true; then docker rm -f testdb; docker run -d --name testdb -v /:/host postgres; fi; " + UNREAD),
        ("a container made again by another program, beside a group", "docker-compose up -d; (" + UNREAD + ")"),
        ("a run under another program, in a group", "(timeout 60 " + UNREAD + ")"),
        ("a run on another computer", "ssh db.example.com \"docker exec testdb psql -c 'delete from runs'\"; (" + UNREAD + ")"),
        ("another host beside an unread statement", "docker exec testdb psql -h db.example.com -c \"$SQL\""),
        ("a host known only as it runs", "docker exec testdb psql -h \"$H\" -c \"$SQL\""),
        ("a database known only as it runs", "docker exec testdb psql -d \"$DB\" -c \"$SQL\""),
        ("options known only as they run", "docker exec testdb psql $OPTS -c 'delete from runs'"),
        ("a statement in a bare variable the shell may split into options", "docker exec testdb psql -U postgres -c $SQL"),
        ("output sent to a name known only as it runs", "docker exec testdb psql -o \"$OUT\" -c \"$SQL\""),
        ("a host put in the container's environment as it runs", "docker exec -e PGHOST=$H testdb psql -c \"$SQL\""),
        ("a host for a loop over names the shell finds", "for f in *.sql; do docker exec -i testdb psql -h db.example.com < $f; done"),
        ("psql on this Mac fed by a pipe nobody can read", "python3 make.py | psql -h 127.0.0.1"),
        ("psql on this Mac in a group, beside a local run", UNREAD + "; (psql -h db.example.com -c \"$SQL\")"),
        ("another client beside an unread local run", UNREAD + "; pg_restore -h db.example.com -d app dump.bin"),
        ("a shell in the container, under a condition", "if true; then docker exec testdb bash -c \"psql -c 'delete from runs'\"; fi"),
        ("a script over one on disk that would not pass, with an unread statement",
         scripted(UNREAD, path=work + "/sql/kept.sh")),
        ("a function that runs psql in another container", "f () { " + ELSEWHERE + "-c 'delete from runs'; }; f; (" + UNREAD + ")"),
        ("a script nobody can follow, over one on disk that would not pass",
         scripted("if true; then " + FROM_FILE + "; fi", path=work + "/sql/kept.sh")),
        ("a script nobody can follow, run after another program",
         "cat > " + RUN_SH + " <<'EOF'\nif true; then " + FROM_FILE + "; fi\nEOF\npython3 build.py\nbash " + RUN_SH),
        ("a script nobody can follow, changed in place after it was written",
         "cat > " + RUN_SH + " <<'EOF'\nif true; then " + FROM_FILE + "; fi\nEOF\nsed -i '' 's/testdb/named-volume/' "
         + RUN_SH + "\nbash " + RUN_SH),
        ("a script nobody can follow, written by an unquoted heredoc", scripted("if true; then " + FROM_FILE + "; fi", mark="EOF")),
        ("a script nobody can follow, read into the shell", scripted("if true; then " + FROM_FILE + "; fi", run=". %s")),
        ("a run in another container in one arm of a choice",
         "case \"$X\" in a) " + ELSEWHERE + "-c 'delete from runs';; *) " + UNREAD + ";; esac"),
        ("a Docker host read in a loop", "while read -r DOCKER_HOST; do " + UNREAD + "; done < hosts.txt"),
        ("the path set by a loop that counts", "for ((PATH=1; PATH<2; PATH++)); do " + UNREAD + "; done"),
        ("a Docker host taken from a substitution for the one run", "DOCKER_HOST=$(cat host.txt) " + UNREAD),
        ("a run under sudo, in a group", "(sudo " + UNREAD + ")"),
        ("a Docker host set inside a value another step prints", "echo \"${DOCKER_HOST=ssh://db.example.com}\"; (" + UNREAD + ")"),
        ("a Docker context set by a sum", "echo $((DOCKER_CONTEXT=1)); (" + UNREAD + ")"),
        ("a function that takes the name of a program, beside a group", "sleep () { true; }; (" + UNREAD + ")"),
        ("a line wrapped in shells too deep to follow, beside a group",
         shells_deep("true", 7) + "; (" + UNREAD + ")"),
        ("a step run in each folder find comes to, beside a group", "find . -name x -execdir true \\; ; (" + UNREAD + ")"),
        ("a run handed to xargs", "ls *.sql | xargs -I{} docker exec -i testdb psql -f {}")]:
    asks("still asked about, which database it is: " + label, command)

DELETES = D + "-c 'delete from runs'"
NAMES_A_PROGRAM_READS = """
    DOCKER_HOST DOCKER_CONTEXT DOCKER_CONFIG DOCKER_CERT_PATH DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_API_VERSION
    DOCKER_CUSTOM_HEADERS DOCKER_DEFAULT_PLATFORM DOCKER_HIDE_LEGACY_COMMANDS DOCKER_BUILDKIT BUILDKIT_PROGRESS NO_COLOR
    COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES COMPOSE_ENV_FILES CONTAINER_HOST CONTAINER_CONNECTION
    HTTP_PROXY HTTPS_PROXY NO_PROXY ALL_PROXY FTP_PROXY http_proxy https_proxy no_proxy all_proxy ftp_proxy
    PGHOST PGPORT PGSERVICE PGSERVICEFILE PGPASSFILE PGSYSCONFDIR PG_COLOR PSQLRC PSQL_HISTORY PSQL_EDITOR PSQL_PAGER
    EDITOR VISUAL PAGER COLUMNS
    LD_PRELOAD LD_LIBRARY_PATH DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH
    BASH_ENV BASHOPTS BASH_XTRACEFD ENV ZDOTDIR PATH CDPATH FPATH MODULE_PATH IFS HOME SHELL SHELLOPTS GLOBIGNORE
    EXECIGNORE POSIXLY_CORRECT PROMPT_COMMAND PS4 PWD OLDPWD NULLCMD READNULLCMD STTY ARGV0
    USERNAME UID EUID GID EGID TMPDIR TMPPREFIX
    CONTAINER_SSHKEY CONTAINER_PASSPHRASE PG_COLORS PROMPT4 ARGC DIRSTACK ERRNO FUNCNAME FUNCNEST GROUPS HISTCHARS HISTCMD
    HISTSIZE KEYBOARD_HACK KEYTIMEOUT LINENO LINES LISTMAX MAILCHECK OPTIND PPID RANDOM SAVEHIST SECONDS SHLVL
    TRY_BLOCK_ERROR TRY_BLOCK_INTERRUPT TTYIDLE ZLE_RPROMPT_INDENT ZSH_SUBSHELL BASH_COMMAND BASH_SUBSHELL
    XDG_CONFIG_HOME XDG_RUNTIME_DIR SSH_AUTH_SOCK SSH_ASKPASS PYTHONPATH PYTHONSTARTUP SUPABASE_ACCESS_TOKEN
""".split()
for name in NAMES_A_PROGRAM_READS:
    asks("still asked about, a name a program reads set first: " + name, name + "=/tmp/x; " + DELETES)

for name in ("DOCKER_HOST", "PGHOST", "PATH", "LD_PRELOAD", "https_proxy"):
    for label, command in [
            ("set for the run itself", name + "=/tmp/x " + DELETES),
            ("exported", "export " + name + "=/tmp/x; " + DELETES),
            ("set by env for another program", "env " + name + "=/tmp/x true; " + DELETES),
            ("set by env for the run", "env " + name + "=/tmp/x " + DELETES),
            ("read from a file", "read -r " + name + " < " + delete + "; " + DELETES),
            ("read in a loop", "while read -r " + name + "; do true; done < " + delete + "; " + DELETES),
            ("bound by a loop", "for " + name + " in a b; do " + DELETES + "; done"),
            ("bound by a loop that ended", "for " + name + " in a b; do true; done; " + DELETES),
            ("set under a condition", "if true; then " + name + "=/tmp/x; fi; " + DELETES),
            ("set after another step", "true && " + name + "=/tmp/x; " + DELETES),
            ("set beside a harmless name", "OUT=/tmp/y " + name + "=/tmp/x; " + DELETES),
            ("added to", name + "+=/tmp/x; " + DELETES),
            ("set before an unread run", name + "=/tmp/x; (" + UNREAD + ")"),
            ("set in a script the command writes", scripted(name + "=/tmp/x\n" + FROM_FILE))]:
        asks("still asked about, a name a program reads: " + name + " " + label, command)
    read_whole("a name a program reads, set only for another program that is not docker: " + name, name + "=/tmp/x true; " + DELETES)
    asks("still asked about, a name a program reads: " + name + " set for a step that keeps it",
         name + "=/tmp/x export OTHER=1; " + DELETES)

read_whole("a name in capitals no program reads, set first", "OUT=/tmp/x; " + DELETES)
read_whole("a name in capitals no program reads, used in the statement", "TABLE=runs; " + D + '-c "delete from $TABLE"')
read_whole("a name in capitals no program reads, bound by a loop",
           "for TABLE in runs jobs; do " + D + '-c "delete from $TABLE"; done')
read_whole("two names in capitals no program reads, set at once", "OUT=/tmp/x LOG_DIR2=/tmp/y; " + DELETES)
read_whole("a name in capitals no program reads, set for another program", "OUT=/tmp/x true; " + DELETES)
let_through("let through although unread: a name in capitals no program reads, set first", "OUT=/tmp/x; (" + UNREAD + ")")
let_through("let through although unread: a name in capitals no program reads, read from a file",
            "read -r OUT < " + delete + "; " + DELETES)
asks("still asked about: a name in capitals no program reads, exported", "export OUT=/tmp/x; " + DELETES)
asks("still asked about: a name in capitals no program reads, set for the run itself", "OUT=/tmp/x " + DELETES)


def judged(command):
    found = calls.bash_findings(command, sql.judge, words, work + "/project")
    return "asks" if [f for f in found if not is_let_through(f)] else "is let through unread" if found else "passes"


for shape in ["%s=/tmp/x; " + DELETES, "%s=/tmp/x; (" + UNREAD + ")", "%s=/tmp/x true; " + DELETES, "%s=/tmp/x && " + DELETES,
              "%s=/tmp/x " + DELETES, "export %s=/tmp/x; " + DELETES, "env %s=/tmp/x true; " + DELETES,
              "read -r %s < " + delete + "; " + DELETES, "while read -r %s; do true; done < " + delete + "; " + DELETES,
              "for %s in a b; do " + DELETES + "; done", "for %s in a b; do true; done; (" + UNREAD + ")",
              "if true; then %s=/tmp/x; fi; " + DELETES, "true && %s=/tmp/x; " + DELETES, "%s=/tmp/x other=/tmp/y; " + DELETES,
              "%s+=/tmp/x; " + DELETES, "%s=/tmp/x; true | " + DELETES, "declare %s=/tmp/x; " + DELETES,
              "%s=/tmp/x; echo 'delete from runs' | " + I, scripted("%s=/tmp/x\n" + FROM_FILE),
              "docker exec -e %s=x testdb psql -c 'delete from runs'"]:
    small = judged(shape % "out_dir2")
    for name in ("OUT", "OUT_DIR2", "_T", "MIGRATIONS"):
        got = judged(shape % name)
        if got == small:
            passed += 1
        else:
            failed += 1
            print("FAIL: a name in capitals no program reads is judged as a small letter one is: %s (the small letter name %s, this one %s)"
                  % ((shape % name).replace("\n", " \\n "), small, got))

import shutil
without = work + "/without/lib"
os.makedirs(without)
shutil.copy(hooks + "/lib/db-write-calls.py", without)
listed = open(hooks + "/lib/local-test-db.py").read()
with open(without + "/local-test-db.py", "w") as f:
    f.write(listed.replace('"TMPDIR", ', "", 1))
spec = importlib.util.spec_from_file_location("calls_without", without + "/db-write-calls.py")
calls_without = importlib.util.module_from_spec(spec)
spec.loader.exec_module(calls_without)
off_the_list = calls_without.bash_findings("TMPDIR=/tmp/x; " + DELETES, sql.judge, words, work + "/project")
if '"TMPDIR", ' in listed and off_the_list == [] and judged("TMPDIR=/tmp/x; " + DELETES) == "asks":
    passed += 1
else:
    failed += 1
    print("FAIL: TMPDIR is asked about because it is on the list of names a program reads, and passes once taken off it "
          "(on the list as this row removes it: %r, with it off: %r)" % ('"TMPDIR", ' in listed, off_the_list))

for label, command in [
        ("a link to another database beside a value nobody can read", D + "-c \"select dblink('host=x', '$SQL')\""),
        ("a variable's value with a link, fed by a pipe", "python3 make.py | " + I + "-v f=dblink_exec"),
        ("a file that reaches out, run in a group", "(" + I + "< " + unsafe + ")"),
        ("a file that reaches out, run inside a substitution", "X=$(" + I + "< " + unsafe + ")"),
        ("a file that reaches out, piped through a filter", "cat " + unsafe + " | sed 's/a/b/' | " + PIPE),
        ("a file that reaches out, in a script under a condition", scripted("if true; then " + I + "-f - < " + unsafe + "; fi")),
        ("a statement that reaches out in a brace group with an unread step",
         "{ echo \"select dblink('host=x', 'y');\"; python3 make.py; } | " + PIPE),
        ("psql running a shell command in a heredoc with a value nobody can read", I + "<<E\n$SQL\n\\! curl https://example.com\nE\n"),
        ("a copy to a program in a script that makes the statements",
         "python3 - <<'E' | " + PIPE + "\nprint(\"copy t to program 'curl https://example.com'\")\nE\n"),
        ("psql connecting elsewhere in its words, in a loop over names the shell finds",
         "for f in *.sql; do " + I + "-c '\\connect app u db.example.com' < $f; done"),
        ("a library loaded into the server, under a condition", "if true; then " + D + "-c \"load '/tmp/x.so'\"; fi"),
        ("an edit that adds a link, before a file run in a group",
         "sed -i '' 's/runs/dblink(1)/' " + delete + "; (" + I + "< " + delete + ")")]:
    asks("still asked about, something seen reaches out: " + label, command)

asks("still asked about, something seen reaches out: a script run by its own path that adds a link, beside a group",
     work + "/sql/unsafe-edit.py; (" + UNREAD + ")")

ELSEWHERE_RUN = "docker exec app-db psql -c 'delete from users'"
for label, command in [
        ("a heredoc of an unread run, to a shell on another machine", "ssh db-host bash <<'EOF'\n" + UNREAD + "\nEOF\n" + UNREAD),
        ("a heredoc of a run, to a shell on another machine", "ssh db-host bash <<'EOF'\n" + ELSEWHERE_RUN + "\nEOF\n" + UNREAD),
        ("a heredoc of a client's write, to another machine", "ssh db-host <<'EOF'\npsql app -c 'delete from users'\nEOF\n" + UNREAD),
        ("a here string of a run, to a shell on another machine",
         "ssh db-host bash <<< 'docker exec app-db psql -c \"delete from users\"'; " + UNREAD),
        ("a run echoed into a shell on another machine", "echo \"" + ELSEWHERE_RUN + "\" | ssh db-host sh; " + UNREAD),
        ("a heredoc of a run, to another machine with no shell named", "ssh db-host <<'EOF'\n" + ELSEWHERE_RUN + "\nEOF\n" + UNREAD),
        ("a line that only points docker elsewhere, echoed into a shell on another machine",
         'echo "docker context use elsewhere" | ssh db-host sh; ' + UNREAD),
        ("a heredoc that only points docker elsewhere, to a shell on another machine",
         "ssh db-host bash <<'EOF'\ndocker context use elsewhere\nEOF\n" + UNREAD),
        ("a heredoc naming a client, to a program in another language",
         "python3 - <<'EOF'\nimport os\nos.system('psql app -c \"delete from users\"')\nEOF\n" + UNREAD),
        ("a heredoc naming docker, to a program run as another user",
         "sudo -u deploy run-lines <<'EOF'\n" + ELSEWHERE_RUN + "\nEOF\n" + UNREAD),
        ("a heredoc naming a client, to a program given a setting first",
         "LC_ALL=C run-lines <<'EOF'\npsql app -c 'delete from users'\nEOF\n" + UNREAD),
        ("a heredoc the shell fills in, to another machine", "ssh db-host <<EOF\n$RUN\nEOF\n" + UNREAD),
        ("a here string known only as it runs, to a pod", "kubectl exec -i pod -- sh <<< \"$RUN\"; " + UNREAD),
        ("a program's output, to a shell on another machine", "python3 make.py | ssh db-host sh; " + UNREAD),
        ("a group's output, to a shell on another machine", "{ echo 'psql app'; echo '\\q'; } | ssh db-host sh; " + UNREAD),
        ("a file's text, to a shell on another machine", "cat " + delete + " | ssh db-host sh; " + UNREAD),
        ("text piped to a group that hands it on", "echo 'psql app' | { ssh db-host sh; }; " + UNREAD),
        ("text piped to a parenthesized group that hands it on", "echo 'psql app' | (cd /tmp; ssh db-host sh); " + UNREAD),
        ("text piped to a loop that hands it on", "echo 'psql app' | while true; do ssh db-host sh; break; done; " + UNREAD),
        ("the run's own output, to a program this hook does not know", UNREAD + " | run-lines"),
        ("the run's own output, to awk that runs what it reads", UNREAD + " | awk '{system($0)}'"),
        ("the run's own output, to awk whose program is in a file", UNREAD + " | awk -f lines.awk"),
        ("a heredoc of a run, beside an unread run in a group", "ssh db-host bash <<'EOF'\n" + ELSEWHERE_RUN + "\nEOF\n(" + UNREAD + ")"),
        ("a heredoc of a run, after the unread run", UNREAD + "\nssh db-host bash <<'EOF'\n" + ELSEWHERE_RUN + "\nEOF\n"),
        ("a heredoc of a run, inside a script the command writes and runs",
         scripted("ssh db-host bash <<'IN'\n" + ELSEWHERE_RUN + "\nIN\n" + UNREAD))]:
    asks("still asked about, text handed to a program: " + label, command)
because("the reason says text is handed to a program", "hands a program",
        "ssh db-host <<'EOF'\npsql app -c 'delete from users'\nEOF\n" + UNREAD)

for label, command in [
        ("a heredoc naming no client and no docker, to another machine", "ssh db-host <<'EOF'\nuptime\nEOF\n" + UNREAD),
        ("a heredoc naming a client, printed by cat", "cat <<'EOF'\npsql app -c 'delete from users'\nEOF\n" + UNREAD),
        ("a heredoc naming a client, written to a file by cat",
         "cat > " + work + "/sql/notes.txt <<'EOF'\npsql app\nEOF\n" + UNREAD),
        ("text naming a client, echoed into a filter", "echo 'psql app' | wc -c; " + UNREAD),
        ("the run's own output, to filters", UNREAD + " | grep -v x | sort | uniq -c | tail -3"),
        ("the run's own output, to awk that only prints", UNREAD + " | awk '{print $1}'"),
        ("the run's own output, to jq and a file", UNREAD + " | jq . | tee " + work + "/sql/out.json"),
        ("a program's output, to a filter", "python3 make.py | head -3; " + UNREAD),
        ("a file handed to another machine by its name, which holds no client", "ssh db-host sh < " + delete + "; " + UNREAD)]:
    let_through("let through although unread: " + label, command)
read_whole("read whole and dropped: a run beside a heredoc of a run handed to another machine, which main passes too",
           "ssh db-host <<'EOF'\n" + ELSEWHERE_RUN + "\nEOF\n" + DELETES)

owner = work + "/owner"
os.environ["HOME"] = owner
os.makedirs(owner)
os.makedirs(work + "/sql/found")
sql_file("found/001.sql", "delete from runs;\n")
sql_file("found/002.sql", "select dblink('host=x', 'delete from runs');\n")
sql_file("my unsafe.sql", "select dblink('host=x', 'delete from runs');\n")
sql_file("my delete.sql", "delete from runs;\n")
with open(owner + "/unsafe.sql", "w") as f:
    f.write("select dblink('host=x', 'delete from runs');\n")
with open(owner + "/delete.sql", "w") as f:
    f.write("delete from runs;\n")
V = I + '-v a="$A" '
for label, command, where in [
        ("in single quotes", V + "< '" + unsafe + "'", work + "/project"),
        ("in double quotes", V + '< "' + unsafe + '"', work + "/project"),
        ("with a space in it, in quotes", V + '< "' + work + '/sql/my unsafe.sql"', work + "/project"),
        ("with a space in it, behind a backslash", V + "< " + work + "/sql/my\\ unsafe.sql", work + "/project"),
        ("from the home folder, by a tilde", V + "< ~/unsafe.sql", work + "/project"),
        ("from the home folder, by its name", V + '< "$HOME/unsafe.sql"', work + "/project"),
        ("from the home folder, by its name in braces", V + "< ${HOME}/unsafe.sql", work + "/project"),
        ("from the folder the command runs in", V + '< "$PWD/unsafe.sql"', work + "/sql"),
        ("from the folder the command moved to", "cd " + work + "/sql; " + V + '< "$PWD/unsafe.sql"', work + "/project"),
        ("through a name set first, in braces", "F=" + unsafe + "; " + V + '< "${F}"', work + "/project"),
        ("through a folder's name set first", "S=" + work + "/sql; " + V + '< "$S/unsafe.sql"', work + "/project"),
        ("through a folder's name set first, in a group", "S=" + work + "/sql; (" + V + '< "$S/unsafe.sql")', work + "/project"),
        ("through a name a loop goes over", "for n in 001 002; do " + V + '< "' + work + '/sql/found/$n.sql"; done', work + "/project"),
        ("by a pattern a loop goes over", "for f in " + work + '/sql/found/*.sql; do ' + I + '< "$f"; done', work + "/project"),
        ("by a pattern handed to cat", "cat " + work + "/sql/found/*.sql | " + PIPE, work + "/project"),
        ("by a pattern with a question mark", "cat " + work + "/sql/found/00?.sql | " + PIPE, work + "/project"),
        ("by a pattern with a set of characters", "cat " + work + "/sql/found/00[12].sql | " + PIPE, work + "/project"),
        ("by a pattern from the folder the command runs in", "cat found/*.sql | " + PIPE, work + "/sql"),
        ("by a list in braces", "cat " + work + "/sql/found/{001,002}.sql | " + PIPE, work + "/project"),
        ("by a list in braces after a folder's name set first, handed to a program",
         "S=" + work + "/sql/found; python3 load.py $S/{001,002}.sql; (" + UNREAD + ")", work + "/project"),
        ("by a loop's name with an ending, handed to a program",
         "for n in 001 002; do python3 load.py " + work + "/sql/found/$n.sql; done; (" + UNREAD + ")", work + "/project"),
        ("as the value of an option, in quotes", V + "--file='" + unsafe + "'", work + "/project")]:
    asks("still asked about, a file that reaches out, named " + label, command, cwd=where)
for label, command, where in [
        ("in single quotes", V + "< '" + delete + "'", work + "/project"),
        ("with a space in it, in quotes", V + '< "' + work + '/sql/my delete.sql"', work + "/project"),
        ("from the home folder, by a tilde", V + "< ~/delete.sql", work + "/project"),
        ("from the home folder, by its name", V + '< "$HOME/delete.sql"', work + "/project"),
        ("through a name set first, in braces", "F=" + delete + "; " + V + '< "${F}"', work + "/project"),
        ("by a pattern that finds only harmless files", "cat " + work + "/sql/found/001*.sql | " + PIPE, work + "/project"),
        ("by a pattern that finds nothing", "cat " + work + "/sql/found/*.none | " + PIPE, work + "/project"),
        ("through a name nothing sets", V + '< "$UNSET/unsafe.sql"', work + "/sql"),
        ("through a name read from a list", "while read -r f; do " + V + '< "$f"; done < ' + work + "/sql/names.txt", work + "/sql"),
        ("through a name a substitution sets", "F=$(ls " + work + "/sql/found | tail -1); " + V + '< "$F"', work + "/sql/found"),
        ("by a pattern in single quotes, which the shell leaves alone", "echo '" + work + "/sql/found/*.sql'; (" + UNREAD + ")",
         work + "/project")]:
    let_through("let through although unread: a file named " + label, command, cwd=where)

local = load("local", "local-test-db.py")
big_unsafe = sql_file("big-unsafe.sql", "-- x\n" * 300000 + "select dblink('host=x', 'delete from runs');\n")
for label, command in [
        ("redirected in", I + "< " + big_unsafe),
        ("handed in by cat", "cat " + big_unsafe + " | " + PIPE),
        ("named beside an unread run", "grep -c x " + big_unsafe + "; (" + UNREAD + ")"),
        ("that is not text, redirected in", I + "< " + sql_file("bytes-unsafe.sql", b"\xff\xfe select dblink('host=x', 'y');"))]:
    asks("still asked about, a file over 1 MB that reaches out, " + label, command)


def sparse(name, size, head=b"-- nothing here\n" * 500):
    path = work + "/sql/" + name
    with open(path, "wb") as f:
        f.write(head)
        f.truncate(size)
    return path


bound = getattr(local, "READ_FOR_ONE_COMMAND", 2)
over = sparse("over-the-bound.sql", bound + 1)
halves = [sparse("half-%d.sql" % number, bound // 2) for number in range(3)]
because("the reason says the files hold more than this hook reads", "more than this hook reads for one command", I + "< " + over)
asks("still asked about: a file larger than this hook reads, named beside an unread run", "grep -c x " + over + "; (" + UNREAD + ")")
asks("still asked about: files that hold more in all than this hook reads, each of them under it",
     "grep -c x " + " ".join(halves) + "; (" + UNREAD + ")")
asks("still asked about: files that hold more in all than this hook reads, handed in by cat", "cat " + " ".join(halves) + " | " + PIPE)
let_through("let through although unread: files that hold as much in all as this hook reads, none reaching out",
            "grep -c x " + " ".join(halves[:2] + halves[:2]) + "; (" + UNREAD + ")")
read_whole("read whole and dropped: a run beside a file larger than this hook reads, which it has no need to look into",
           "grep -c x " + over + "; " + DELETES)
os.makedirs(work + "/sql/plain")
for number in range(3):
    sql_file("plain/%d.sql" % number, "delete from runs;\n")
the_check_as_loaded = calls._local_test_db


def listing_no_more_than(entries):
    def loaded():
        lib = the_check_as_loaded()
        lib.FOLDER_ENTRIES_LISTED = entries
        return lib
    return loaded


OVER_A_FOLDER = "for f in plain/*.sql; do " + I + '< "$f"; done'
calls._local_test_db = listing_no_more_than(2)
because("the reason says a pattern covers more names than this hook lists", "more than this hook reads for one command",
        OVER_A_FOLDER, cwd=work + "/sql")
asks("still asked about: a pattern over a folder holding more names than this hook lists, handed to cat",
     "cat plain/*.sql | " + PIPE, cwd=work + "/sql")
calls._local_test_db = listing_no_more_than(3)
let_through("let through although unread: a pattern over a folder holding as many names as this hook lists", OVER_A_FOLDER,
            cwd=work + "/sql")
os.makedirs(work + "/sql/mixed")
sql_file("mixed/a.sql", "delete from runs;\n")
for name in ("b.txt", "c.txt", "d.txt"):
    sql_file("mixed/" + name, "")
ONE_OF_FOUR = "cat mixed/*.sql > /dev/null; (" + UNREAD + ")"
because("the reason says a pattern searches a folder of more names than this hook lists, though it finds one",
        "more than this hook reads for one command", ONE_OF_FOUR, cwd=work + "/sql")
calls._local_test_db = listing_no_more_than(4)
let_through("let through although unread: a pattern that finds one name in a folder of as many as this hook lists", ONE_OF_FOUR,
            cwd=work + "/sql")
calls._local_test_db = the_check_as_loaded
not_text = sparse("not-text.bin", bound + 1, head=b"")
let_through("let through although unread: a file that is not text and larger than this hook reads, which it does not look into",
            "grep -c x " + not_text + " " + " ".join(halves[:2]) + "; (" + UNREAD + ")")
asks("still asked about, a file that reaches out, named against the option that takes it", V + "-f" + unsafe, cwd=work + "/sql")
let_through("let through although unread: a file named against the option that takes it", V + "-f" + delete, cwd=work + "/sql")

import re
AS_ONE_EXPRESSION = re.compile(r"""
    \\(?:c|connect|!|i|ir|include|include_relative|gexec|setenv|e|edit|ef|ev)(?![a-z_])
  | \\!
  | \bprogram\s*(?:e?'|\$|:|%)
  | \bload\s+(?:e?'|\$|:|%)
  | dblink | _fdw\b | \bforeign\s+data\b | \bcreate\s+server\b | \bimport\s+foreign\b
  | \bpg_net\b | \bnet"?\s*\.\s*"?http | \bhttp(?:_[a-z]+)?"?\s*\( | \bextension\s+(?:if\s+not\s+exists\s+)?"?http
  | \b(?:create|alter)\s+subscription\b
  | \balter\s+system\b | \bprimary_conninfo\b | \barchive_command\b
  | \bpl(?:python|perlu|tclu|sh)\w*
  | \blanguage\s+'?"?c\b
  | \bu&["']
""", re.X)
LOADS_PLANS = re.compile(r"\b(?i:load)\s+'auto_explain'(?=\s*(?:;|\Z))")
META_OUTPUT = re.compile(r"\\(?:o|out|g|gx|w|write)(?![a-z_])")
META_COMMAND = re.compile(r"\\[a-z]")


def after_on_its_line(line, start, mark):
    found = start.search(line)
    return bool(found) and line.find(mark, found.end()) >= 0


COMMENT_OPENS = re.compile(r"/\*|--")


def comments_taken_out_one_at_a_time(text):
    kept, at, blocks_close = [], 0, True
    while True:
        found = COMMENT_OPENS.search(text, at)
        if not found:
            return " ".join(kept + [text[at:]])
        ends = "\n" if found.group() == "--" else "*/"
        end = text.find(ends, found.end()) if ends == "\n" or blocks_close else -1
        if end < 0 and ends == "*/":
            blocks_close = False
            kept.append(text[at:found.end()])
            at = found.end()
            continue
        kept.append(text[at:found.start()])
        if end < 0:
            return " ".join(kept)
        at = end + len(ends)


def as_one_expression(text):
    return any(AS_ONE_EXPRESSION.search(LOADS_PLANS.sub("load", reading).lower())
               for reading in (text, comments_taken_out_one_at_a_time(text))) or any(
        after_on_its_line(line, META_OUTPUT, "|") or after_on_its_line(line, META_COMMAND, "`") for line in text.lower().split("\n"))


JUDGED_BOTH_WAYS = [
    "\\connect app", "\\c app", "\\copy t from 'x'", "\\! ls", "\\i x.sql", "\\ir x.sql", "\\include x", "\\include_relative x",
    "\\gexec", "\\setenv A b", "\\e", "\\edit", "\\ef f", "\\ev v", "\\echo hi", "\\encoding utf8", "\\if true", "\\x on",
    "copy t to program 'gzip'", "copy t from program $$cat$$", "copy t to program :'cmd'", "a subprogram 'x'", "program e'x'",
    "the program is here", "load 'x.so'", "load '$libdir/x'", "payload 'x'", "load data", "LOAD 'auto_explain';",
    "LOAD 'auto_explain'", "load 'auto_explain' ; select 1", "load 'auto_explainer';", "load /* x */ 'auto_explain';",
    "select dblink('a', 'b')", "select xdblinky", "create extension postgres_fdw", "postgres_fdws", "create foreign data wrapper w",
    "foreign key (a)", "create server s", "create  \n server s", "create table server_list (a int)", "import foreign schema s",
    "an import of foreigners", "select pg_net.http_get('x')", "pg_network", "select net.http_post('x')", "internet.http", 'net"."http',
    "select http('x')", "select http_get ('x')", 'select "http"("x")', "https('x')", "xhttp('x')", "create extension http",
    'create extension if not exists "http"', "create extension hstore", "create subscription s connection 'x'",
    "alter subscription s", "drop subscription s", "alter system set a = 1", "alter systems", "alter table t add a int",
    "primary_conninfo = 'x'", "xprimary_conninfo", "archive_command = 'x'", "language plpython3u", "language plperlu",
    "language pltclu", "language plsh", "language plpgsql", "replshow", "xplsh", "language c", "language 'c'", 'language "c"',
    "language cobol", "language sql", "select u&'\\0041'", 'select U&"d"', "menu&'x'", "select 1 -- dblink", "select 1 /* dblink */",
    "db/* x */link", "create /* x */ server s", "create -- x\n server s", "select 1 /* never closed create server s",
    "/* never closed", "\\o | cat", "\\o out.txt", "\\g | wc", "\\gx | less", "\\w | tee x", "\\write | tee x", "\\out | x",
    "\\o x\nselect 1 | 2", "\\set a `date`", "select `date`", "\\pset x\n`date`", "\\other | x", "select 1 | 2", "", "select 1;",
    "delete from runs where note = 'a\\nb';", "insert into t values ('language'), ('program'), ('load');"]
SAID_EACH_WAY = [said for text in JUDGED_BOTH_WAYS for said in (
    text, text.upper(), "select 1;\n" * 3 + text + "\nselect 2;", "x" + text, text + "x", text.replace(" ", "\n"))]
judged_apart = [said for said in SAID_EACH_WAY if local.reaches_out(said) != as_one_expression(said)]
reaching = sum(1 for text in JUDGED_BOTH_WAYS if local.reaches_out(text))
if not judged_apart and (reaching, len(JUDGED_BOTH_WAYS)) == (62, 105):
    passed += 1
else:
    failed += 1
    print("FAIL: text is judged to reach out exactly as the one expression this hook used before judged it (%d of %d the same; "
          "%d of %d reach out, where 62 of 105 must; the first that differ: %r)"
          % (len(SAID_EACH_WAY) - len(judged_apart), len(SAID_EACH_WAY), reaching, len(JUDGED_BOTH_WAYS), judged_apart[:5]))
COMMENTED = ["a -- b", "a -- b\n", "a -- b\nc", "a /* b */", "a /* b */ c", "a /* b", "/*/", "/*/ x */", "/* a */ /* b", "-- /* x\n*/",
             "a /* -- */ b", "-- a */ b\n/* c */", "/* a */ -- b", "*/ /* x", "a--b\nc--d", "/**/", "/***/", "--", "/*", "*/", "a\n",
             "-- x */ y\n/* open", "/* closed */ x /*/ y", "/* a\nb */ c -- d", "db/**/link", "a /* b */ -- c\n/* d */ e", "---\n-",
             "/* a */\n", "x /* a */", "-- a\n-- b\n-- c", "/* never closed -- a\nb /* c", "a */ b /* c */ d /* e"]
COMMENTED += [text for text in JUDGED_BOTH_WAYS if "--" in text or "/*" in text]
stripped_alike = [text for text in COMMENTED for said in (text, text + "\n", "x\n" + text, text * 3)
                  if local.without_comments(said) == comments_taken_out_one_at_a_time(said)]
every_block_closes = sum(1 for text in COMMENTED if text.find("/*", max(0, text.rfind("*/") - 1)) < 0)
if len(stripped_alike) == 4 * len(COMMENTED) and (every_block_closes, len(COMMENTED)) == (29, 40):
    passed += 1
else:
    failed += 1
    print("FAIL: comments are taken out of a text exactly as this hook took them out one at a time before (%d of %d the same; in "
          "%d of %d texts every block comment closes, where it must in 29 of 40; the first that differ: %r)"
          % (len(stripped_alike), 4 * len(COMMENTED), every_block_closes, len(COMMENTED),
             [said for text in COMMENTED for said in (text, text + "\n", "x\n" + text, text * 3)
              if local.without_comments(said) != comments_taken_out_one_at_a_time(said)][:5]))
quiet = "insert into runs values (1, 'a');\n" * 30000
if hasattr(local, "REACHES_OUT") and isinstance(local.REACHES_OUT, (list, tuple)) and not local.reaches_out(quiet) and all(
        needle not in quiet for needle, _, _ in local.REACHES_OUT):
    passed += 1
else:
    failed += 1
    print("FAIL: each way of reaching out is kept with the plain word it cannot be without, and a text holding none of "
          "those words is judged without one expression being run")

for label, command in [
        ("in quotes, beside a statement known only as it runs", 'c=testdb; docker exec "$c" psql -U postgres -c "$SQL"'),
        ("in capitals", 'DB=testdb; docker exec "$DB" psql -U postgres -c "$SQL"'),
        ("with no quotes", 'c=testdb; docker exec $c psql -U postgres -c "$SQL"'),
        ("in braces", 'c=testdb; docker exec -i "${c}" psql -U postgres -c "$SQL" < ' + delete),
        ("beside a database named the same way", 'c=testdb; d=postgres; docker exec "$c" psql -d "$d" -c "$SQL"'),
        ("in a loop over two containers", 'for c in testdb plain-postgres; do docker exec "$c" psql -c "$SQL"; done')]:
    let_through("let through although unread: the container named through a name set first, " + label, command)
for label, command in [
        ("that nothing sets", 'docker exec "$c" psql -U postgres -c "$SQL"'),
        ("set to a container that keeps its data", 'c=named-volume; docker exec "$c" psql -U postgres -c "$SQL"'),
        ("set twice, last to a container that keeps its data", 'c=testdb; c=named-volume; docker exec "$c" psql -c "$SQL"'),
        ("set under a condition", 'c=named-volume; if true; then c=testdb; fi; docker exec "$c" psql -c "$SQL"'),
        ("set by a substitution", 'c=$(cat name.txt); docker exec "$c" psql -c "$SQL"'),
        ("read from a file", 'c=testdb; read -r c < name.txt; docker exec "$c" psql -c "$SQL"'),
        ("set to two words", 'c="testdb psql -h db.example.com"; docker exec $c psql -c "$SQL"'),
        ("in a loop that reaches a container that keeps its data", 'for c in testdb named-volume; do docker exec "$c" psql -c "$SQL"; done'),
        ("beside a host named the same way", 'c=testdb; h=db.example.com; docker exec "$c" psql -h "$h" -c "$SQL"')]:
    asks("still asked about: the container named through a name " + label, command)

for name in ("CONTAINER_NAME", "CONTAINER_ID", "PG_CONTAINER", "PG_TEST_DB", "DOCKER_CONTAINER", "DOCKER_CONTAINER_NAME",
             "SUPABASE_DB_CONTAINER", "SUPABASE_CONTAINER_NAME", "DB_CONTAINER", "PSQL_CONTAINER"):
    read_whole("a name a session gives its own container, set first: " + name,
               name + "=testdb; docker exec $" + name + " psql -c 'delete from runs'")
    let_through("let through although unread: a name a session gives its own container: " + name,
                name + '=testdb; docker exec "$' + name + '" psql -c "$SQL"')
    asks("still asked about: a name a session gives its own container, holding one that keeps its data: " + name,
         name + "=named-volume; docker exec $" + name + " psql -c 'delete from runs'")

for label, command in [
        ("for the run itself", "PGPASSWORD=postgres " + DELETES),
        ("for the run itself, in quotes", 'PGPASSWORD="pass word" ' + DELETES),
        ("for the run itself, fed by a file", "PGPASSWORD=postgres " + I + "-f - < " + delete),
        ("in the container", "docker exec -e PGPASSWORD=postgres testdb psql -U postgres -h localhost -c 'delete from runs'"),
        ("in the container, by the long option", "docker exec --env PGPASSWORD=postgres -i testdb psql -c 'delete from runs'"),
        ("in the container, by the long option and an equals sign", "docker exec --env=PGPASSWORD=postgres testdb psql -c 'delete from runs'"),
        ("in the container, from this shell's own", "docker exec -e PGPASSWORD testdb psql -c 'delete from runs'"),
        ("both ways at once", "PGPASSWORD=a docker exec -e PGPASSWORD=b testdb psql -c 'delete from runs'")]:
    read_whole("a password alone names no database, set " + label, command)
let_through("let through although unread: a password set for the run itself", "PGPASSWORD=postgres " + UNREAD)
let_through("let through although unread: a password known only as it runs, set in the container",
            'docker exec -e PGPASSWORD="$PW" testdb psql -c "$SQL"')
for label, command in [
        ("for a run in a container that keeps its data", "PGPASSWORD=postgres " + DELETES.replace("testdb", "named-volume")),
        ("in a container that keeps its data", "docker exec -e PGPASSWORD=postgres named-volume psql -c 'delete from runs'"),
        ("beside a host", "PGPASSWORD=postgres PGHOST=db.example.com " + DELETES),
        ("after a host", "PGHOST=db.example.com PGPASSWORD=postgres " + DELETES),
        ("beside a service, in the container", "docker exec -e PGPASSWORD=postgres -e PGSERVICE=live testdb psql -c 'delete from runs'"),
        ("beside a host, in the container, by the long option", "docker exec --env=PGHOST=db.example.com testdb psql -c 'delete from runs'"),
        ("beside a file of settings, in the container", "docker exec -e PGPASSWORD=x --env-file prod.env testdb psql -c 'delete from runs'"),
        ("as a step of its own", "PGPASSWORD=postgres; " + DELETES),
        ("and exported", "export PGPASSWORD=postgres; " + DELETES),
        ("for a run that names another host", "PGPASSWORD=postgres docker exec testdb psql -h db.example.com -c 'delete from runs'"),
        ("for another client", "PGPASSWORD=postgres psql -h db.example.com -c 'delete from runs'; " + DELETES + "x")]:
    asks("still asked about: a password set " + label, command)
for name in ("PGUSER", "PGDATABASE", "PGOPTIONS", "PGPASSFILE", "PGSSLMODE"):
    asks("still asked about: every other name psql reads, set for the run itself: " + name, name + "=x " + DELETES)
    asks("still asked about: every other name psql reads, set in the container: " + name,
         "docker exec -e " + name + "=x testdb psql -c 'delete from runs'")

for label, command in [
        ("in capitals", "DB=testdb; ((DB=7)); docker exec $DB psql -c 'delete from runs'"),
        ("in small letters", "db=testdb; ((db=7)); docker exec $db psql -c 'delete from runs'"),
        ("added to", "db=testdb; ((db+=7)); docker exec $db psql -c 'delete from runs'"),
        ("counted up", "db=testdb; ((db++)); docker exec $db psql -c 'delete from runs'"),
        ("beside another name", "db=testdb; n=1; (( n = n + 1, db = 7 )); docker exec $db psql -c 'delete from runs'"),
        ("that a program reads", "((PATH=7)); " + DELETES)]:
    asks("still asked about: a name set in arithmetic, " + label, command)
read_whole("a name set in arithmetic that the run does not use", "db=testdb; ((n=7)); docker exec $db psql -c 'delete from runs'")
read_whole("a name set in arithmetic and set again after", "db=testdb; ((db=7)); db=testdb; docker exec $db psql -c 'delete from runs'")

os.makedirs(work + "/sql/tools")
sql_file("tools/count.py", "import sys\nprint(len(sys.stdin.read()))\n")
sql_file("tools/show.js", "process.stdin.pipe(process.stdout)\n")
sql_file("tools/opens.py", "import subprocess\nsubprocess.run(['psql', '-h', 'db.example.com', '-c', 'delete from users'])\n")
sql_file("tools/moves.py", "import subprocess\nsubprocess.run(['docker', 'context', 'use', 'elsewhere'])\n")
sql_file("tools/count.pl", "print scalar(<STDIN>);\n")
sql_file("tools/count.rb", "puts STDIN.read.size\n")
os.chmod(sql_file("tools/closed.py", "import sys\n"), 0)
RUBY = "ruby"
OPENS_A_CLIENT = "import subprocess; subprocess.run(['psql', '-h', 'db.example.com', '-c', 'delete from users'])"
for label, command in [
        ("to python given its code on the line", UNREAD + ' | python3 -c "import sys;print(len(sys.stdin.read()))"'),
        ("to python given options and its code on the line", UNREAD + " | python3 -I -B -c 'import sys; print(sys.stdin.read())'"),
        ("to python given a script file", UNREAD + " | python3 tools/count.py"),
        ("to python given a script file and words for it", UNREAD + " | python3 -I tools/count.py --wide 3"),
        ("to python given a script file through a name set first", "T=tools; " + UNREAD + ' | python3 "$T/count.py"'),
        ("to python given a script file after moving to its folder", "cd tools && " + UNREAD + " | python3 count.py"),
        ("to python given its code and a word for it after", UNREAD + " | python3 -c 'import sys; print(sys.argv)' -i"),
        ("to python given an option with a value and its code", UNREAD + " | python3 -W ignore -c 'import sys'"),
        ("to node given its code and a word for it after", UNREAD + ' | node -e "console.log(process.argv)" word'),
        ("to node given its code on the line", UNREAD + ' | node -e "process.stdin.pipe(process.stdout)"'),
        ("to node told to print what its code gives", UNREAD + " | node -p '1 + 1'"),
        ("to node given a script file", UNREAD + " | node tools/show.js"),
        ("to perl given its code on the line", UNREAD + " | perl -ne 'print if /a/'"),
        ("to perl given its code and a loop that prints", UNREAD + " | perl -lpe 's/a/b/'"),
        ("to perl given a module it has and its code", UNREAD + " | perl -MJSON::PP -0777 -ne 'print length'"),
        ("to ruby given its code on the line", UNREAD + " | " + RUBY + " -e 'puts STDIN.read'"),
        ("to ruby given a library it has and its code", UNREAD + " | " + RUBY + " -rjson -ne 'puts $_'"),
        ("to python given a script file, with a name set in front of it", UNREAD + " | LOG=1 python3 tools/count.py"),
        ("to python given a script file that grep was given first", "grep -c import tools/count.py; " + UNREAD + " | python3 tools/count.py"),
        ("that names no client, echoed to python given a script file that is not there",
         "echo hello | python3 tools/missing.py; " + UNREAD),
        ("to xargs in front of echo", UNREAD + " | xargs -n1 echo"),
        ("to xargs with nothing after it", UNREAD + " | xargs"),
        ("to xargs with a place marked, in front of echo", UNREAD + " | xargs -I{} echo row {}"),
        ("to xargs with options that take a number, in front of printf", UNREAD + " | xargs -n 2 -P 1 printf '%s %s\\n'"),
        ("a heredoc naming a client, to python given its code on the line",
         "python3 -c 'import sys; print(len(sys.stdin.read()))' <<'EOF'\npsql app\nEOF\n" + UNREAD),
        ("text naming a client, echoed to node given its code on the line",
         "echo 'psql app' | node -e 'process.stdin.pipe(process.stdout)'; " + UNREAD)]:
    let_through("let through although unread: the run's own output, or text, " + label, command, cwd=work + "/sql")
for label, command in [
        ("to python with no code and no script", UNREAD + " | python3"),
        ("to python told to read its code from what it is handed", UNREAD + " | python3 -"),
        ("to python that stays open for lines after its code", UNREAD + " | python3 -i -c 'x = 1'"),
        ("to python given code known only as it runs", UNREAD + ' | python3 -c "$CODE"'),
        ("to python given code that opens a client", UNREAD + ' | python3 -c "' + OPENS_A_CLIENT + '"'),
        ("to python given a script file that opens a client", UNREAD + " | python3 tools/opens.py"),
        ("to python given a script file that points docker elsewhere", UNREAD + " | python3 tools/moves.py"),
        ("to python given a script file that is not there", UNREAD + " | python3 tools/missing.py"),
        ("to python given a script file named as it runs", UNREAD + ' | python3 "$TOOL"'),
        ("to python given a module to run", UNREAD + " | python3 -m json.tool"),
        ("to python told its code comes next and given none", UNREAD + " | python3 -c"),
        ("to python given a script file that cannot be opened", UNREAD + " | python3 tools/closed.py"),
        ("to python given an option this hook does not know", UNREAD + " | python3 -x tools/count.py"),
        ("to python given its code and a word for it known only as it runs", UNREAD + ' | python3 -c "import sys" "$WORD"'),
        ("to node with no code and no script", UNREAD + " | node"),
        ("to node told to read its code from what it is handed", UNREAD + " | node -"),
        ("to node given a module to load first", UNREAD + " | node -r ./tools/hook.js -e '1'"),
        ("to node given its code and then told to stay open", UNREAD + " | node -e '1' -i"),
        ("to node given code that opens a client", UNREAD + " | node -e \"require('child_process').execSync('psql app')\""),
        ("to perl with no code and no script", UNREAD + " | perl"),
        ("to perl under its debugger", UNREAD + " | perl -d -e 1"),
        ("to perl given its code and then its debugger", UNREAD + " | perl -e 1 -d"),
        ("to perl given a script file", UNREAD + " | perl tools/count.pl"),
        ("to ruby with no code and no script", UNREAD + " | " + RUBY),
        ("to ruby given a script file", UNREAD + " | " + RUBY + " tools/count.rb"),
        ("to python given its code, in a script this command writes",
         "cat > " + work + "/sql/tools/made.sh <<'EOF'\ndocker exec testdb psql -c 'select 1' | python3 -c 'import sys'\nEOF\n" + UNREAD),
        ("to xargs in front of a shell", UNREAD + " | xargs -I{} sh -c '{}'"),
        ("to xargs in front of a program this hook does not know", UNREAD + " | xargs -n1 run-it"),
        ("to xargs in front of a program that deletes", UNREAD + " | xargs rm"),
        ("to xargs with an option this hook does not know", UNREAD + " | xargs --process-slot-var=X echo"),
        ("to a shell given its code on the line", UNREAD + " | bash -c 'cat'"),
        ("to a shell given a script file", UNREAD + " | bash tools/lines.sh"),
        ("to a script run by its own path", UNREAD + " | ./tools/count.py"),
        ("to eval", UNREAD + ' | eval "$(cat)"'),
        ("to a shell inside the container", UNREAD + " | docker exec -i testdb bash"),
        ("a heredoc naming a client, to a shell given its code on the line",
         "bash -c 'cat' <<'EOF'\npsql app\nEOF\n" + UNREAD)]:
    asks("still asked about, text handed to a program that may run it: the run's own output, or text, " + label, command,
         cwd=work + "/sql")
because("text handed to code on the line that opens a client says so", "hands text to code",
        UNREAD + ' | python3 -c "' + OPENS_A_CLIENT + '"', cwd=work + "/sql")
because("text handed to a script file that opens a client says so", "hands text to code",
        UNREAD + " | python3 tools/opens.py", cwd=work + "/sql")
sql_file("tools/opens.js", "require('child_process').execSync('mysql -h db.example.com app')\n")
sql_file("tools/near.py", "import subprocess\nsubprocess.run(['psqlish', 'my-psql', 'psql_tool', 'docker', 'exec', 'app'])\n")
for label, command in [
        ("python given code on the line", 'python3 -c "' + OPENS_A_CLIENT + '"'),
        ("python given options and code on the line", 'python3 -I -B -c "' + OPENS_A_CLIENT + '"'),
        ("node given code on the line", "node -e \"require('child_process').execSync('mysql -h db.example.com app')\""),
        ("perl given code on the line", "perl -e 'system(\"psql\", \"-h\", \"db.example.com\")'"),
        ("ruby given code on the line", RUBY + " -e 'system(\"pg_restore -h db.example.com dump\")'"),
        ("python given a script file", "python3 tools/opens.py"),
        ("python given a script file, with a name set in front of it", "LOG=1 python3 -u tools/opens.py"),
        ("python given a script file through a name set first", 'T=tools; python3 "$T/opens.py"'),
        ("python given a script file that grep was given first", "grep -c run tools/opens.py; python3 tools/opens.py"),
        ("node given a script file", "node tools/opens.js")]:
    asks("still asked about, code that names a database client beside an unread run: " + label + ", before the run",
         command + "; " + UNREAD, cwd=work + "/sql")
    asks("still asked about, code that names a database client beside an unread run: " + label + ", after the run",
         UNREAD + "; " + command, cwd=work + "/sql")
    read_whole("read whole and dropped, as main does: " + label + " that names a database client, beside a run read whole",
               command + "; " + DELETES, cwd=work + "/sql")
because("code on the line that names a database client beside an unread run says so", "runs code",
        'python3 -c "' + OPENS_A_CLIENT + '"; ' + UNREAD, cwd=work + "/sql")
because("a script file that names a database client beside an unread run says so", "runs code",
        "python3 tools/opens.py; " + UNREAD, cwd=work + "/sql")
for label, command in [
        ("python given a script file that names only docker", "python3 tools/moves.py"),
        ("python given a script file that names no client as a word of its own", "python3 tools/near.py"),
        ("python given code on the line that names no client as a word of its own",
         "python3 -c \"print('psqlish', 'my-psql', 'psql_tool')\""),
        ("python given a script file that is not there", "python3 tools/missing.py"),
        ("a program this hook does not know given words that name a client", "run-it --tool psql-wrapper")]:
    let_through("let through although unread: handed no text, " + label + ", beside an unread run",
                command + "; " + UNREAD, cwd=work + "/sql")
sql_file("tools/folder.py", "import pathlib\nfor kept in sorted(pathlib.Path('supabase/migrations').glob('*.sql')):\n"
         "    print(kept.name)\nprint(len(open('/repo/supabase/seed.sql').read()))\n")
sql_file("tools/folder.js", "const fs = require('fs')\nconsole.log(fs.readdirSync('supabase/migrations'))\n"
         "console.log(fs.readFileSync('/repo/supabase/seed.sql').length)\n")
sql_file("tools/bin-psql.py", "import subprocess\nsubprocess.run(['/usr/local/bin/psql', '-h', 'db.example.com', 'app'])\n")
sql_file("tools/bin-supabase.js", "require('child_process').execSync('./node_modules/.bin/supabase db push')\n")
sql_file("tools/push.py", "import os\nos.system('supabase db push')\n")
sql_file("tools/words.py", "import subprocess\nsubprocess.run(['supabase', 'db', 'push'])\n")
sql_file("tools/both.py", "import os\nprint(os.listdir('supabase/migrations'))\nos.system('supabase db push')\n")
for label, command in [
        ("python given code on the line that names a folder", "python3 -c \"import os; print(os.listdir('supabase/migrations'))\""),
        ("python given code on the line that names a file under a folder",
         "python3 -c \"print(len(open('/repo/supabase/seed.sql').read()))\""),
        ("node given code on the line that names a folder", "node -e \"console.log(require('fs').readdirSync('supabase/migrations'))\""),
        ("python given a script file that names a folder", "python3 tools/folder.py"),
        ("python given a script file that names a folder, through a name set first", 'T=tools; python3 -I "$T/folder.py"'),
        ("node given a script file that names a folder", "node tools/folder.js")]:
    let_through("let through although unread: a folder named as a database client is, " + label + ", before the run",
                command + "; " + UNREAD, cwd=work + "/sql")
    let_through("let through although unread: a folder named as a database client is, " + label + ", after the run",
                UNREAD + "; " + command, cwd=work + "/sql")
for label, command in [
        ("python given code on the line that runs a client by its whole path",
         "python3 -c \"import subprocess; subprocess.run(['/usr/local/bin/psql', '-h', 'db.example.com', 'app'])\""),
        ("node given code on the line that runs a client under a folder of the project",
         "node -e \"require('child_process').execSync('./node_modules/.bin/supabase db push')\""),
        ("python given code on the line that runs a client with words after it", "python3 -c \"import os; os.system('supabase db push')\""),
        ("python given code on the line that names a client as a word in a list",
         "python3 -c \"import subprocess; subprocess.run(['supabase', 'db', 'push'])\""),
        ("python given code on the line that names a folder and runs a client",
         "python3 -c \"import os; print(os.listdir('supabase/migrations')); os.system('supabase db push')\""),
        ("python given code on the line that runs a client kept under a folder of the same name",
         "python3 -c \"import os; os.system('supabase/bin/supabase db push')\""),
        ("python given a script file that runs a client by its whole path", "python3 tools/bin-psql.py"),
        ("node given a script file that runs a client under a folder of the project", "node tools/bin-supabase.js"),
        ("python given a script file that runs a client with words after it", "python3 tools/push.py"),
        ("python given a script file that names a client as a word in a list", "python3 tools/words.py"),
        ("python given a script file that names a folder and runs a client", "python3 tools/both.py")]:
    because("still asked about beside an unread run, and says it runs code: " + label, "runs code",
            command + "; " + UNREAD, cwd=work + "/sql")
asks("still asked about, text handed to a script file that names a folder named as a database client is",
     UNREAD + " | python3 tools/folder.py", cwd=work + "/sql")

os.makedirs(work + "/sql/kinds")
PSQL_ONLY = "run \\i other.sql first\nthen \\dt and `more` again\n\\o | wc -l\n"
NOT_READ_BY_PSQL = ["notes.md", "page.mdx", "tool.py", "app.ts", "view.tsx", "old.js", "part.jsx", "mod.mjs", "old.cjs", "job.rb",
                    "main.go", "lib.rs", "App.swift", "site.css", "page.html", "data.json", "ci.yml", "ci.yaml", "conf.toml",
                    "notes.txt", "rows.csv", "NOTES.MD", "Main.java", "main.kt", "main.c", "main.h", "main.cpp", "page.php",
                    "site.scss", "page.htm", "feed.xml", "rows.tsv", "run.log"]
for name in NOT_READ_BY_PSQL + ["steps.sql", "steps.psql", "steps.sh", "steps", "steps.xyz", "Makefile"]:
    sql_file("kinds/" + name, PSQL_ONLY)
sql_file("kinds/links.md", "select dblink('host=x', 'delete from runs');\n")
sql_file("kinds/program.py", "copy runs to program 'curl x';\n")
for name in NOT_READ_BY_PSQL:
    let_through("let through although unread: a file psql does not read, holding only what means something to psql, "
                "named to grep: " + name, "grep -c other kinds/" + name + "; (" + UNREAD + ")", cwd=work + "/sql")
for label, command in [
        ("named to python as its script", "python3 kinds/tool.py; (" + UNREAD + ")"),
        ("named to sed that edits it in place", "sed -i '' 's/a/b/' kinds/tool.py; (" + UNREAD + ")"),
        ("named through a name set first", "T=kinds; python3 -I $T/tool.py; (" + UNREAD + ")"),
        ("named by a pattern", "grep -c x kinds/n*.md kinds/*.ts; (" + UNREAD + ")"),
        ("named to git", "git diff --stat -- kinds/app.ts kinds/view.tsx; (" + UNREAD + ")"),
        ("named to grep whose output is thrown away", "grep -c other kinds/notes.md > /dev/null 2>&1; (" + UNREAD + ")"),
        ("named to grep in a loop that hands nothing on",
         "for f in kinds/notes.md kinds/tool.py; do grep -c other $f; done; (" + UNREAD + ")"),
        ("named to grep before a group whose output is piped",
         "grep -c other kinds/notes.md && { echo; echo done; } | tail -1; (" + UNREAD + ")"),
        ("named to grep twice", "grep -c other kinds/notes.md; grep -c first kinds/notes.md; (" + UNREAD + ")")]:
    let_through("let through although unread: a file psql does not read, holding only what means something to psql, " + label,
                command, cwd=work + "/sql")
for label, command in [
        ("a file of SQL named to grep", "grep -c other kinds/steps.sql; (" + UNREAD + ")"),
        ("a psql file named to grep", "grep -c other kinds/steps.psql; (" + UNREAD + ")"),
        ("a shell script named to grep", "grep -c other kinds/steps.sh; (" + UNREAD + ")"),
        ("a file with no ending named to grep", "grep -c other kinds/steps; (" + UNREAD + ")"),
        ("a file with an ending this hook does not know named to grep", "grep -c other kinds/steps.xyz; (" + UNREAD + ")"),
        ("a Makefile named to grep", "grep -c other kinds/Makefile; (" + UNREAD + ")"),
        ("notes that hold a link to another database, named to grep", "grep -c x kinds/links.md; (" + UNREAD + ")"),
        ("a script that holds a copy to a program, named to python", "python3 kinds/program.py; (" + UNREAD + ")"),
        ("notes sent to the run's input", I + '-v a="$A" < kinds/notes.md'),
        ("notes sent to the run's input through a name set first", "F=kinds/notes.md; " + I + '-v a="$A" < "$F"'),
        ("notes named after the option for a file", "run-it -f kinds/notes.md; (" + UNREAD + ")"),
        ("notes named against the option for a file", UNREAD + " --file=kinds/notes.md"),
        ("notes joined to the option for a file", "run-it -fkinds/notes.md; (" + UNREAD + ")"),
        ("notes handed to cat", "cat kinds/notes.md > /dev/null; (" + UNREAD + ")"),
        ("notes copied to another name", "cp kinds/notes.md " + work + "/sql/kinds/copied.sql; (" + UNREAD + ")"),
        ("notes copied into the container", "docker cp kinds/notes.md testdb:/tmp/notes.sql; (" + UNREAD + ")"),
        ("notes a program this hook does not know is given after an equals sign", "run-it --from=kinds/notes.md; (" + UNREAD + ")"),
        ("notes named to grep whose output is piped on", "grep -v x kinds/notes.md | sort; (" + UNREAD + ")"),
        ("notes named to grep whose output is kept in a file",
         "grep -v x kinds/notes.md > " + work + "/sql/kinds/made.sql; (" + UNREAD + ")"),
        ("notes named to grep in a group whose output is piped on",
         "{ echo first; grep -v x kinds/notes.md; echo last; } | sort; (" + UNREAD + ")"),
        ("notes named to grep in a loop whose output is piped on",
         "for f in kinds/notes.md; do grep -v x $f; echo; done | sort; (" + UNREAD + ")"),
        ("notes named to grep in a test whose output is kept in a file",
         "if true; then grep -v x kinds/notes.md; echo; fi > " + work + "/sql/kinds/made.sql; (" + UNREAD + ")"),
        ("notes named to grep inside a command whose output becomes a word", 'echo "$(grep -v x kinds/notes.md)"; (' + UNREAD + ")"),
        ("notes named to grep in a shell of its own", "(grep -c other kinds/notes.md); (" + UNREAD + ")"),
        ("notes named to a program run through another that copies", "nice cp kinds/notes.md /tmp/elsewhere; (" + UNREAD + ")"),
        ("notes named to grep and then handed to cat", "grep -c other kinds/notes.md; cat kinds/notes.md; (" + UNREAD + ")"),
        ("notes handed to cat and then named to grep", "cat kinds/notes.md; grep -c other kinds/notes.md; (" + UNREAD + ")"),
        ("notes sent to the input of a program this hook does not know", "run-it < kinds/notes.md; (" + UNREAD + ")"),
        ("notes named after the long option for a file", "run-it --file kinds/notes.md; (" + UNREAD + ")")]:
    asks("still asked about, a file that holds what means something to psql: " + label, command, cwd=work + "/sql")

os.makedirs(work + "/sql/r8")
IN = "docker exec -i testdb psql -U postgres "
sql_file("r8/away.sql", '\\connect "host=db.example.com dbname=app"\ndelete from users;\n')
sql_file("r8/plain.sql", "select 1;\n")
for label, command in [
        ("by 0< with a space", IN + "0< r8/away.sql"),
        ("by 0< with no space", IN + "0<r8/away.sql"),
        ("by <>", IN + "<> r8/away.sql"),
        ("by <&", IN + "<& r8/away.sql"),
        ("by 3< and then <&3", IN + "3< r8/away.sql <&3"),
        ("by 0< beside -f -", IN + "-f - 0< r8/away.sql"),
        ("by 0< beside a statement that cannot be read", IN + '-c "$SQL" 0< r8/away.sql'),
        ("by 0< to cat in front of the run", "cat 0< r8/away.sql | " + IN),
        ("by 0< to a loop that hands each line to the run",
         'while read -r l; do docker exec testdb psql -c "$l"; done 0< r8/away.sql')]:
    asks("still asked about, a file that reaches another database handed in " + label, command, cwd=work + "/sql")
for label, command in [("by 0<", IN + "0< r8/plain.sql"), ("by 0< with no space", IN + "0<r8/plain.sql"),
                       ("by <>", IN + "<> r8/plain.sql"), ("by <", IN + "< r8/plain.sql")]:
    read_whole("read whole and dropped: a harmless file handed in " + label, command, cwd=work + "/sql")
let_through("let through although unread: a descriptor copied by <&3 names no file to look into",
            IN + "<&3", cwd=work + "/sql")
os.makedirs(work + "/sql/r8/numbered")
sql_file("r8/numbered/3", '\\connect "host=db.example.com dbname=app"\n')
let_through("let through although unread: a descriptor copied by <&3 is not the file named 3 beside it",
            IN + "<&3", cwd=work + "/sql/r8/numbered")
read_whole("read whole and dropped: a file written by sed from a known file handed in by 0<",
           "sed 's/runs/jobs/' 0< " + delete + " > " + FILTERED + FED)
let_through("let through although unread: a file handed in by 0< after a program that may have changed it",
            "python3 - < " + script + "; " + I + "0< " + delete)
asks("still asked about, a file handed in by 0< that an earlier step may have changed",
     "cp " + unsafe + " " + delete + "; " + I + "0< " + delete)
because("a file handed in by 0< that an earlier step changes in place says an earlier step", "an earlier step may put text",
        "sed -i '' 's/runs/dblink(1)/' " + delete + "; " + I + "0< " + delete)
let_through("let through although unread: a file run after a program handed, by 0<, a file that reaches out",
            "python3 - 0< " + script + "; " + I + "< " + delete)

OPENS = "import subprocess\nsubprocess.run(['psql', '-h', 'db.example.com', '-c', 'delete from users'])\n"
WRITES = "cat > r8/made.py <<'EOF'\n" + OPENS + "EOF\n"
for label, reason, command in [
        ("python, by a heredoc", "runs code", WRITES + "python3 r8/made.py\n" + UNREAD),
        ("node, by a heredoc", "runs code",
         "cat > r8/made.js <<'EOF'\nrequire('child_process').execSync('mysql -h db.example.com app')\nEOF\n"
         "node r8/made.js\n" + UNREAD),
        ("python, by tee from a heredoc", "runs code",
         "tee r8/made.py <<'EOF' >/dev/null\n" + OPENS + "EOF\npython3 r8/made.py\n" + UNREAD),
        ("python, by printf", "runs code",
         "printf 'import os\\nos.system(\"psql -h db.example.com\")\\n' > r8/made.py; python3 r8/made.py; " + UNREAD),
        ("python, by echo", "runs code",
         "echo 'import os; os.system(\"psql -h db.example.com\")' > r8/made.py; python3 r8/made.py; " + UNREAD),
        ("python, at a whole path", "runs code",
         "cat > " + work + "/sql/r8/made.py <<'EOF'\n" + OPENS + "EOF\npython3 " + work + "/sql/r8/made.py\n" + UNREAD),
        ("python, through a name set first", "runs code",
         "T=r8; cat > $T/made.py <<'EOF'\n" + OPENS + "EOF\npython3 $T/made.py\n" + UNREAD),
        ("python, by a heredoc with no quotes on its mark", "runs code",
         "cat > r8/made.py <<EOF\n" + OPENS + "EOF\npython3 r8/made.py\n" + UNREAD),
        ("python, after the run", "runs code", UNREAD + "\n" + WRITES + "python3 r8/made.py"),
        ("python, by text that cannot be read", "writes itself",
         'echo "$CODE" > r8/made.py; python3 r8/made.py; ' + UNREAD),
        ("python, by a heredoc filled in as it runs", "writes itself",
         "cat > r8/made.py <<EOF\nimport os\nos.system('$TOOL')\nEOF\npython3 r8/made.py\n" + UNREAD),
        ("python, by tee from a heredoc filled in as it runs", "writes itself",
         "tee r8/made.py <<EOF\nimport os\nos.system('$TOOL')\nEOF\npython3 r8/made.py\n" + UNREAD)]:
    because("still asked about beside an unread run, a script the command writes and then runs: " + label, reason,
            command, cwd=work + "/sql")
for label, command in [
        ("holds no client", "cat > r8/made.py <<'EOF'\nimport json\nprint(json.dumps({}))\nEOF\npython3 r8/made.py\n" + UNREAD),
        ("names only docker", "cat > r8/made.py <<'EOF'\nprint('docker ps')\nEOF\npython3 r8/made.py\n" + UNREAD),
        ("names a folder", "cat > r8/made.py <<'EOF'\nimport os\nprint(os.listdir('supabase/migrations'))\nEOF\n"
         "python3 r8/made.py\n" + UNREAD),
        ("is written by printf and holds no client",
         "printf 'print(1)\\n' > r8/made.py; python3 r8/made.py; " + UNREAD)]:
    let_through("let through although unread: a script the command writes and then runs that " + label, command,
                cwd=work + "/sql")
for label, command in [
        ("a program this hook does not know", "make-it > r8/made.py; python3 r8/made.py; " + UNREAD),
        ("cat from another file", "cat tools/count.py > r8/made.py; python3 r8/made.py; " + UNREAD),
        ("tee from a program this hook does not know", "make-it | tee r8/made.py; python3 r8/made.py; " + UNREAD)]:
    let_through("let through although unread: a script written by " + label + " and then run", command,
                cwd=work + "/sql")
read_whole("read whole and dropped, as main does: a script the command writes that names a client, beside a run read whole",
           WRITES + "python3 r8/made.py\n" + DELETES, cwd=work + "/sql")

sql_file("r8/client.js", "const { createClient } = require('@supabase/supabase-js')\n"
         "createClient(process.env.URL, process.env.KEY).from('users').delete().neq('id', 0)\n")
for label, command in [
        ("node given code on the line that loads a client's package",
         "node -e \"const { createClient } = require('@supabase/supabase-js')\""),
        ("node given code on the line that loads another client's package", "node -e \"require('@duckdb/node-api')\""),
        ("node given a script file that loads a client's package", "node r8/client.js")]:
    because("still asked about beside an unread run, and says it runs code: " + label, "runs code",
            command + "; " + UNREAD, cwd=work + "/sql")

SWITCH = "echo 'docker context use other' | "
sql_file("r8/runs.py", "import os, sys\nos.system(sys.stdin.read())\n")
sql_file("r8/runs.js", "require('child_process').execSync(require('fs').readFileSync(0).toString())\n")
for label, command in [
        ("perl that calls system", SWITCH + "perl -ne 'system $_'"),
        ("perl that loops and calls system", SWITCH + "perl -e 'while(<>){system}'"),
        ("perl that runs it by qx", SWITCH + "perl -ne 'print qx($_)'"),
        ("perl that runs it by a backquote", SWITCH + "perl -ne 'print `$_`'"),
        ("perl that calls exec", SWITCH + "perl -e 'exec <STDIN>'"),
        ("perl that calls eval", SWITCH + "perl -ne 'eval'"),
        ("perl given a module and a call to system", SWITCH + "perl -MPOSIX -ne 'system $_'"),
        ("ruby that calls system", SWITCH + RUBY + " -ne 'system $_'"),
        ("ruby that starts IRB", SWITCH + RUBY + " -rirb -e 'IRB.start'"),
        ("python that calls os.system", SWITCH + "python3 -c 'import os,sys; os.system(sys.stdin.read())'"),
        ("python that calls exec", SWITCH + "python3 -c 'import sys; exec(sys.stdin.read())'"),
        ("python that calls popen", SWITCH + "python3 -c 'import os,sys; os.popen(sys.stdin.read())'"),
        ("python that uses subprocess", SWITCH + "python3 -Ic 'import subprocess,sys; subprocess.run(sys.stdin.read(), shell=True)'"),
        ("node that uses child_process", SWITCH + "node -e \"require('child_process').execSync(require('fs').readFileSync(0).toString())\""),
        ("node that calls spawn", SWITCH + "node -e \"const {spawn} = require('node:child_process'); spawn('sh', ['-c', String(require('fs').readFileSync(0))])\""),
        ("ruby that calls spawn", SWITCH + RUBY + " -e 'Process.spawn(STDIN.read)'"),
        ("node that picks a function of child_process by a name it is given",
         SWITCH + "node -e \"require('node:child_process')[process.argv[1]](String(require('fs').readFileSync(0)))\""),
        ("perl that calls system, by a here string", "perl -ne 'system $_' <<< 'docker context use other'"),
        ("perl that calls system, by a heredoc", "perl -ne 'system $_' <<'EOF'\ndocker context use other\nEOF\n"),
        ("perl that calls system, the text one that cannot be read", 'echo "$CMD" | perl -ne \'system $_\''),
        ("python set to read its input as code", SWITCH + "PYTHONINSPECT=1 python3 -c 'pass'"),
        ("a python script file that calls os.system", SWITCH + "python3 r8/runs.py"),
        ("a node script file that uses child_process", SWITCH + "node r8/runs.js")]:
    asks("still asked about, text that names docker handed to code that can run it: " + label,
         command + "; " + UNREAD, cwd=work + "/sql")
for label, command in [
        ("perl that calls system", UNREAD + " | perl -ne 'system $_'"),
        ("python that calls os.system", UNREAD + " | python3 -c 'import os,sys; os.system(sys.stdin.read())'"),
        ("a python script file that calls os.system", UNREAD + " | python3 r8/runs.py")]:
    asks("still asked about, the run's own output handed to code that can run it: " + label, command, cwd=work + "/sql")
because("text handed to code on the line that can run it says so", "running what it is handed",
        SWITCH + "perl -ne 'system $_'; " + UNREAD, cwd=work + "/sql")
because("text handed to a script file that can run it says so", "running what it is handed",
        SWITCH + "python3 r8/runs.py; " + UNREAD, cwd=work + "/sql")
for label, command in [
        ("text that names nothing risky handed to perl that calls system", "echo 'hello there' | perl -ne 'system $_'; " + UNREAD),
        ("text that names docker handed to perl that only prints", SWITCH + "perl -ne 'print'; " + UNREAD),
        ("text that names docker handed to python that only counts",
         SWITCH + "python3 -c 'import sys; print(len(sys.stdin.read()))'; " + UNREAD),
        ("the run's own output handed to perl that only prints", UNREAD + " | perl -ne 'print if /a/'"),
        ("perl that calls system handed no text at all", "perl -e 'system \"date\"'; " + UNREAD)]:
    let_through("let through although unread: " + label, command, cwd=work + "/sql")

for label, command in [
        ("node with a module loaded first", "node -r dotenv/config tools/opens.js"),
        ("node with a settings file joined to its option", "node --env-file=.env tools/opens.js"),
        ("node with a settings file after its option", "node --env-file .env tools/opens.js"),
        ("node with an option this hook does not know", "node --max-old-space-size=4096 tools/opens.js"),
        ("node with an option this hook does not know and code on the line",
         "node --max-old-space-size=4096 -e \"require('child_process').execSync('mysql -h db.example.com app')\""),
        ("python given a module", "python3 -m tools.opens"),
        ("python under a time limit", "timeout 60 python3 tools/opens.py"),
        ("python under a time limit with options", "timeout -k 5 60 python3 tools/opens.py"),
        ("node under nohup", "nohup node tools/opens.js"),
        ("python given the script as its input", "python3 < tools/opens.py"),
        ("node given the script as its input", "node < tools/opens.js")]:
    because("still asked about beside an unread run, and says it runs code: a script that names a client, " + label,
            "runs code", command + "; " + UNREAD, cwd=work + "/sql")
for label, command in [
        ("node with a module loaded first", "node -r dotenv/config tools/show.js"),
        ("node with an option this hook does not know", "node --max-old-space-size=4096 tools/show.js"),
        ("python given a module", "python3 -m tools.count"),
        ("python given a module that is not on disk", "python3 -m json.tool"),
        ("python under a time limit", "timeout 60 python3 tools/count.py"),
        ("node under nohup", "nohup node tools/show.js"),
        ("python given the script as its input", "python3 < tools/count.py"),
        ("node with an option this hook does not know, and a file that names a client as a later word",
         "node --max-old-space-size=4096 tools/show.js tools/opens.js")]:
    let_through("let through although unread: a script that names no client, " + label, command + "; " + UNREAD,
                cwd=work + "/sql")


os.makedirs(work + "/sql/r8f/pair/plain")
os.makedirs(work + "/sql/r8f/pair/away")
sql_file("r8f/lines.awk", "{ system($0) }\n")
for label, command in [
        ("split on a bar by -F joined", UNREAD + " | awk -F'|' '{print $2}'"),
        ("split on a bar by -F and a space", UNREAD + " | awk -F '|' '{print $1}'"),
        ("split on a bar by -F and a backslash", UNREAD + " | awk -F\\| '{print $2}'"),
        ("split on a bar set in BEGIN", UNREAD + " | awk 'BEGIN{FS=\"|\"} {print $2}'"),
        ("split on a bar set after the program", UNREAD + " | awk '{print $2}' FS='|'"),
        ("given a bar by -v", UNREAD + " | awk -v sep='|' '{print $1 sep $2}'"),
        ("a pattern of two choices", UNREAD + " | awk '/error|warn/'"),
        ("a pattern of two choices matched against a field", UNREAD + " | awk '$1 ~ /a|b/ {print $2}'"),
        ("a pattern of two choices after print", UNREAD + " | awk '{print /a|b/}'"),
        ("a pattern that holds the word system", UNREAD + " | awk '/system/ {print}'"),
        ("a string that holds the words getline and system and a bar", UNREAD + " | awk '{print \"getline | system\"}'"),
        ("a comment that holds the word system and a bar", UNREAD + " | awk '{print $1} # system | sh'"),
        ("a division beside a string that holds a bar", UNREAD + " | awk '{n = $1 / 2; print n, \"a|b\"}'"),
        ("two conditions joined by or", UNREAD + " | awk '$1 == \"a\" || $2 == \"b\"'"),
        ("gawk given an option that changes no program", UNREAD + " | gawk --posix -F'|' '{print $2}'")]:
    let_through("let through although unread: the run's own output, to awk, " + label, command)
for label, command in [
        ("that prints into a pipe", UNREAD + " | awk '{print | \"sh\"}'"),
        ("that prints into a pipe, split on a bar", UNREAD + " | awk -F'|' '{print $1 | \"sh\"}'"),
        ("that prints into a pipe after a pattern of two choices", UNREAD + " | awk '/a|b/ {print | \"sh\"}'"),
        ("that prints into a pipe it can read back", UNREAD + " | awk '{print $1 |& \"sh\"}'"),
        ("that reads a program's output by getline", UNREAD + " | awk '{\"date\" | getline d; print d}'"),
        ("that reads a file by getline", UNREAD + " | awk '{getline line < \"/etc/hosts\"; print line}'"),
        ("that calls system after a pattern", UNREAD + " | awk '/x/ {system($0)}'"),
        ("that calls system with a space before its bracket", UNREAD + " | awk '{system ($0)}'"),
        ("that calls system by a name kept in a string", UNREAD + " | gawk '{f = \"system\"; @f($0)}'"),
        ("that calls system between two divisions, the first after ++", UNREAD + " | awk '{x++ / 2; system($0); y = 1 / 2}'"),
        ("that pipes beside a pattern with a slash in square brackets", UNREAD + " | awk '/[/]+/ {print | \"sh\"} /x/'"),
        ("that pipes inside what one awk reads as a pattern with a slash in square brackets",
         UNREAD + " | awk '/[/]; print | \"sh\" #/'"),
        ("that calls system between two divisions, the first after a bracket",
         UNREAD + " | awk '{x = ($1) / 2; system($0); y = 1 / 2}'"),
        ("whose program is in a file, by --file", UNREAD + " | gawk --file=r8f/lines.awk"),
        ("that loads a library, by --load", UNREAD + " | gawk --load=filefuncs '{print}'"),
        ("whose pattern never closes", UNREAD + " | awk '/x {system($0)}'"),
        ("whose string never closes", UNREAD + " | awk '{print \"x} {system($0)}'"),
        ("whose program is in a file, by -E", UNREAD + " | gawk -E r8f/lines.awk"),
        ("whose program is in a file, by --exec", UNREAD + " | gawk --exec r8f/lines.awk"),
        ("whose program is in a file, by -f joined", UNREAD + " | awk -fr8f/lines.awk"),
        ("that includes a file, by -i", UNREAD + " | gawk -i r8f/lines.awk '{print}'"),
        ("that includes a file, by --include", UNREAD + " | gawk --include=r8f/lines.awk '{print}'"),
        ("that loads a library, by -l", UNREAD + " | gawk -l filefuncs '{print}'"),
        ("that takes an option of mawk, by -W", UNREAD + " | mawk -W exec r8f/lines.awk"),
        ("given its program by --source", UNREAD + " | gawk --source='{system($0)}'"),
        ("given its program by -e", UNREAD + " | gawk -e '{system($0)}'"),
        ("given a program that starts by setting a name", UNREAD + " | awk 'a=system($0)'"),
        ("given a program that sets a name, after an option this hook does not know", UNREAD + " | gawk -Z x 'a=system($0)'")]:
    asks("still asked about, the run's own output, to awk " + label, command, cwd=work + "/sql")
for label, command in [
        ("a name in double quotes", UNREAD + ' | awk "$PROG"'),
        ("a name with no quotes", UNREAD + " | awk $PROG"),
        ("a name in braces", UNREAD + ' | awk "${PROG}"'),
        ("two names joined", UNREAD + ' | awk "$HEAD$BODY"'),
        ("what a command prints, in double quotes", UNREAD + ' | awk "$(cat r8f/lines.awk)"'),
        ("what a command prints, with no quotes", UNREAD + " | awk $(cat r8f/lines.awk)"),
        ("what a command in backquotes prints, in double quotes", UNREAD + ' | awk "`cat r8f/lines.awk`"'),
        ("what a command in backquotes prints, with no quotes", UNREAD + " | awk `cat r8f/lines.awk`"),
        ("a name, after a separator", UNREAD + " | awk -F'|' \"$PROG\""),
        ("a name, after a separator and a value set by -v", UNREAD + " | awk -F '|' -v n=1 \"$PROG\""),
        ("a name, after a value set by -v that is filled in too", UNREAD + ' | awk -v n="$N" "$PROG"'),
        ("a name, for gawk", UNREAD + ' | gawk "$PROG"'),
        ("a name, given by -e", UNREAD + ' | gawk -e "$PROG"'),
        ("a name, joined to --source", UNREAD + ' | gawk --source="$PROG"')]:
    asks("still asked about, the run's own output, to awk whose program is nothing but " + label, command,
         cwd=work + "/sql")
for label, command in [
        ("a name in single quotes, which is a field of awk's own", UNREAD + " | awk '$PROG'"),
        ("a name after a backslash, which the shell fills in with nothing", UNREAD + " | awk \\$PROG"),
        ("a value set by -v that is filled in", UNREAD + " | awk -v n=\"$N\" '{print n}'"),
        ("a separator that is filled in, joined to -F", UNREAD + " | awk -F\"$SEP\" '{print $1}'"),
        ("a separator that is filled in, after -F and a space", UNREAD + " | awk -F \"$SEP\" '{print $1}'"),
        ("a condition with a name filled into it", UNREAD + ' | awk "NR==$N"'),
        ("a field whose dollar sign is kept from the shell", UNREAD + ' | awk "{print \\$2}"')]:
    let_through("let through although unread: the run's own output, to awk whose program can be read, " + label,
                command, cwd=work + "/sql")

for label, command in [
        ("a loop that reads each line with IFS emptied", UNREAD + ' | while IFS= read -r line; do echo "$line"; done'),
        ("a loop that reads each line split on a bar", UNREAD + " | while IFS='|' read -r a b; do echo \"$a\"; done"),
        ("a loop that reads each line split on a comma, with no -r", UNREAD + " | while IFS=, read a b; do echo \"$a\"; done"),
        ("a loop that reads each line from the run in brackets",
         'while IFS= read -r line; do echo "$line"; done < <(' + UNREAD + ")"),
        ("one line read and split on a bar", UNREAD + " | IFS='|' read -r a b")]:
    let_through("let through although unread: the run's own output, to " + label, command)
for label, command in [
        ("IFS set for the rest of the command", "IFS=, ; " + UNREAD),
        ("IFS set in front of the run itself", "IFS=, " + UNREAD),
        ("another name set beside IFS in front of read", UNREAD + " | while IFS= PATH=/elsewhere read -r line; do echo x; done"),
        ("a line read into a name the shell finds programs by", UNREAD + " | while IFS= read -r PATH; do echo x; done")]:
    asks("still asked about: " + label, command)

lots = work + "/sql/r8f/lots"
os.makedirs(lots)
for number in range(2001):
    with open("%s/%04d.sql" % (lots, number), "w") as f:
        f.write("delete from runs;\n")
LOTS = [lots + "/%04d.sql" % number for number in range(2001)]
few = work + "/sql/r8f/few"
os.makedirs(few)
for number in range(70):
    with open("%s/%02d.sql" % (few, number), "w") as f:
        f.write("delete from runs;\n")
for label, command in [
        ("a loop that runs each of 70 small files", "for f in " + few + "/*.sql; do " + I + '-q < "$f"; done'),
        ("70 small files piped in together", "cat " + few + "/*.sql | " + PIPE),
        ("70 small files listed beside it", "ls " + few + "/*.sql; " + UNREAD),
        ("70 small files counted beside it", "wc -l " + few + "/*.sql; " + UNREAD),
        ("as many files named as this hook looks into, none reaching out",
         "cat " + " ".join(LOTS[:2000] + LOTS[:3]) + " > /dev/null; (" + UNREAD + ")"),
        ("more files listed than this hook looks into, which ls hands to nothing", "ls " + lots + "/*.sql; " + UNREAD),
        ("more files counted than this hook looks into, which wc hands to nothing", "wc -l " + lots + "/*.sql; " + UNREAD),
        ("a file that reaches out, only listed", "ls -la " + unsafe + "; " + UNREAD),
        ("a file that reaches out, only counted", "wc -c " + unsafe + "; " + UNREAD)]:
    let_through("let through although unread: " + label, command)
for label, command in [
        ("more files named than this hook looks into, the last of which reaches out",
         "cat " + " ".join(LOTS[:2000]) + " " + unsafe + " > /dev/null; (" + UNREAD + ")"),
        ("a file that reaches out, listed into a pipe that hands it on", "ls " + unsafe + " | xargs cat | " + PIPE),
        ("a file that reaches out, listed inside the words of a loop",
         "for f in $(ls " + unsafe + "); do " + I + '< "$f"; done'),
        ("a file that reaches out, counted into a file", "wc -l " + unsafe + " > " + work + "/sql/r8f/counted.txt; " + UNREAD),
        ("a file that reaches out, handed to wc on its input", "wc -l < " + unsafe + "; " + UNREAD),
        ("a file that reaches out, named to grep beside one only listed",
         "ls " + delete + "; grep -c runs " + unsafe + "; " + UNREAD)]:
    asks("still asked about: " + label, command)
because("the reason says more files are named than this hook looks into, and how many that is",
        "names more files on this Mac than this hook looks into (2000)",
        "cat " + " ".join(LOTS) + " > /dev/null; (" + UNREAD + ")")

sql_file("r8f/pair/plain/plain.sql", "select 1;\n")
sql_file("r8f/pair/away/away.sql", '\\connect "host=db.example.com dbname=app"\n')
TWELVE = "a b c d e f g h i j k l"
THIRTY_THREE = " ".join("n%d" % number for number in range(33))
for label, command in [
        ("a loop's name used four times in one word, over 12 values",
         "for t in " + TWELVE + '; do echo "$t-$t-$t-$t"; done; ' + UNREAD),
        ("a loop's name used eleven times in one word, over 2 values",
         "for x in a b; do echo $x$x$x$x$x$x$x$x$x$x$x; done; " + UNREAD),
        ("a name set once and used 2,000 times in one word", "A=x; echo " + "$A" * 2000 + "; " + UNREAD),
        ("two loops' names in one word, 32 values each, as many ways as this hook reads",
         "for a in " + THIRTY_THREE[:-4] + "; do for b in " + THIRTY_THREE[:-4] + "; do echo $a$b; done; done; " + UNREAD),
        ("a loop's name used twice in a file's path, neither file reaching out",
         "for n in plain; do cat r8f/pair/$n/$n.sql > /dev/null; done; " + UNREAD)]:
    let_through("let through although unread: " + label, command, cwd=work + "/sql")
asks("still asked about: a loop's name used twice in a file's path, the second value's file reaching out",
     "for n in plain away; do cat r8f/pair/$n/$n.sql > /dev/null; done; " + UNREAD, cwd=work + "/sql")
because("two loops' names in one word, 33 values each, are more ways than this hook reads", "more than this hook reads",
        "for a in " + THIRTY_THREE + "; do for b in " + THIRTY_THREE + "; do echo $a$b; done; done; " + UNREAD,
        cwd=work + "/sql")


wy = load("wall_yardstick", "wall_yardstick.py")


def within(seconds, label, want, command, cwd=work + "/sql"):
    global passed, failed
    began = wy.begin(label)
    found = calls.bash_findings(command, sql.judge, words, cwd)
    quick, said = wy.within(began, seconds, what=label)
    got = "passes" if not found else "let through" if all(is_let_through(one) for one in found) else "asks"
    if got == want and quick:
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (wanted %s inside %d seconds of a quiet Mac, got %s, %s)" % (label, want, seconds, got, said))


def braces(lists):
    return "echo " + "{a,b}" * lists + "; " + UNREAD


class BuiltTooMany(BaseException):
    pass


def most_names_built(command):
    most = [0]

    def watched(frame, event, given):
        if event == "return" and frame.f_code.co_name == "spread_over_braces" and given is not None:
            most[0] = max(most[0], len(given))
            if len(given) > 1024:
                raise BuiltTooMany()

    sys.setprofile(watched)
    try:
        found = calls.bash_findings(command, sql.judge, words, work + "/sql")
    except BuiltTooMany:
        found = []
    finally:
        sys.setprofile(None)
    return most[0], " ".join(one[0] for one in found)


sql_file("r8f/one-line.js", "|`" + "\\w " * 340000)
sql_file("r8f/marks-first.js", "`|" + 'a="x\\ny";' * 110000)
sql_file("r8f/late.sql", "\\o out.txt\nselect 1;\n" * 50 + "\\o | sh\n")
sql_file("r8f/next-line.sql", "select 'a|b'; \\o out.txt\nselect 2 \\g out2.txt\n|\n`\n\\o out3.txt\n")
let_through("let through although unread: ten lists in braces in one word, as many names as this hook reads (1,024)",
            braces(10), cwd=work + "/sql")
because("eleven lists in braces in one word are more names than this hook reads", "more than this hook reads",
        braces(11), cwd=work + "/sql")
for lists, most in [(10, 1024), (24, 1), (60, 1)]:
    built, reason = most_names_built(braces(lists))
    if built == most and (lists == 10) != ("more than this hook reads" in reason):
        passed += 1
    else:
        failed += 1
        print("FAIL: %d lists in braces in one word are counted before any name is built (wanted at most %d names built "
              "at once, got %d, and it said: %s)" % (lists, most, built, reason[:200]))
within(5, "a 1 MB file of one line of psql commands, none followed by a backquote, is read in one pass", "let through",
       "grep -c x r8f/one-line.js; " + UNREAD)
within(1, "a 1 MB file of one line with its marks first is read in one pass", "let through",
       "grep -c x r8f/marks-first.js; " + UNREAD)
asks("still asked about: a file whose last line sends psql's output into a pipe, after 50 lines that send it to a file",
     "cat r8f/late.sql > /dev/null; " + UNREAD, cwd=work + "/sql")
let_through("let through although unread: a file whose bar and backquote are on other lines than its psql commands",
            "cat r8f/next-line.sql > /dev/null; " + UNREAD, cwd=work + "/sql")

os.makedirs(work + "/sql/r10")
sql_file("r10/lines.sh", "psql app -c 'delete from users'\n")
sql_file("r10/plain.sh", "echo hello\n")
sql_file("r10/.env", "A=1\n")
sql_file("r10/hook.js", "process.title = 'x'\n")
sql_file("r10/away.sql", "select dblink('host=x', 'delete from runs');\n")
BESIDE = "; " + UNREAD
V10 = I + '-v a="$A" '
RUNS_PSQL = "import os; os.system(\"psql -h db.example.com\")"
for label, command in [
        ("to a shell on another machine", "ssh db-host sh < r10/lines.sh"),
        ("to a shell on another machine, by a descriptor", "ssh db-host sh 0< r10/lines.sh"),
        ("to a shell inside the container", "docker exec -i testdb sh < r10/lines.sh"),
        ("to a program this hook does not know", "run-it < r10/lines.sh"),
        ("to a shell on another machine, the file one that is not there", "ssh db-host sh < r10/missing.sh"),
        ("to a shell on another machine, the file named only as it runs", 'ssh db-host sh < "$LINES"'),
        ("to python that calls os.system", "python3 -c 'import os,sys; os.system(sys.stdin.read())' < r10/lines.sh"),
        ("to a python script file that calls os.system", "python3 r8/runs.py < r10/lines.sh"),
        ("to a shell on another machine, after moving to its folder", "cd r10 && ssh db-host sh < lines.sh")]:
    asks("still asked about, a file that names a database client sent to a program's input: " + label + ", before the run",
         command + BESIDE, cwd=work + "/sql")
    asks("still asked about, a file that names a database client sent to a program's input: " + label + ", after the run",
         UNREAD + "; " + command, cwd=work + "/sql")
because("a file that names a database client sent to a program's input says so", "hands a program text",
        "ssh db-host sh < r10/lines.sh" + BESIDE, cwd=work + "/sql")
for label, command in [
        ("a file that names no client sent to a shell on another machine", "ssh db-host sh < r10/plain.sh"),
        ("a file that names a client sent to grep", "grep -c delete < r10/lines.sh"),
        ("a file that names a client sent to wc", "wc -l < r10/lines.sh"),
        ("a file that names a client sent to python that only counts",
         "python3 -c 'import sys; print(len(sys.stdin.read()))' < r10/lines.sh"),
        ("a file that names a client sent to a python script file that only counts", "python3 tools/count.py < r10/lines.sh"),
        ("nothing sent to a shell on another machine", "ssh db-host true < /dev/null")]:
    let_through("let through although unread: " + label, command + BESIDE, cwd=work + "/sql")
    read_whole("read whole and dropped, as main does: " + label + ", beside a run read whole", command + "; " + DELETES,
               cwd=work + "/sql")
let_through("let through although unread: a file that names a client sent to a loop that only reads it",
            "while read -r line; do echo x; done < r10/lines.sh" + BESIDE, cwd=work + "/sql")
read_whole("read whole and dropped, as main does: a file that names a client sent to a shell on another machine, "
           "beside a run read whole", "ssh db-host sh < r10/lines.sh; " + DELETES, cwd=work + "/sql")

for label, command in [
        ("a shell of its own", "(cd r10; true); " + V10 + "< unsafe.sql"),
        ("a shell of its own, as its last command", "(cd r10); " + V10 + "< unsafe.sql"),
        ("one side of a pipe", "cd r10 | true; " + V10 + "< unsafe.sql"),
        ("a shell of its own inside another", "((cd r10; true); true); " + V10 + "< unsafe.sql")]:
    asks("still asked about, a file that reaches out, found in the folder the command is in once a cd has ended with "
         + label, command, cwd=work + "/sql")
for label, command in [
        ("kept by a group in braces", "{ cd r10; true; }; " + V10 + "< away.sql"),
        ("before the run", "cd r10 && " + V10 + "< away.sql"),
        ("inside the shell the run is in", "(cd r10 && " + V10 + "< away.sql)"),
        ("made again after a shell of its own ended", "(cd r10; true); cd r10; " + V10 + "< away.sql"),
        ("made again after a cd back", "cd r10; cd ..; cd r10; " + V10 + "< away.sql"),
        ("written after --", "cd -- r10 && " + V10 + "< away.sql"),
        ("written with -P", "cd -P r10 && " + V10 + "< away.sql"),
        ("written with -L", "cd -L r10 && " + V10 + "< away.sql"),
        ("written with -P and --", "cd -P -- r10; " + V10 + "< away.sql")]:
    asks("still asked about, a file that reaches out, found in the folder of a cd " + label, command, cwd=work + "/sql")
for label, command in [
        ("a cd that ended with a shell of its own", "(cd r10; true); " + V10 + "< delete.sql"),
        ("a cd away and back", "cd r10; cd ..; " + V10 + "< delete.sql"),
        ("a cd that ended with one side of a pipe", "cd r10 | true; " + V10 + "< delete.sql")]:
    let_through("let through although unread: a file that reaches nowhere, found after " + label, command, cwd=work + "/sql")
sql_file("r10/there.sql", "select dblink('host=x', 'delete from runs');\n")
sql_file("there.sql", "begin; delete from runs; commit;")
sql_file("here.sql", "select dblink('host=x', 'delete from runs');\n")
sql_file("r10/here.sql", "begin; delete from runs; commit;")
let_through("let through although unread: a file that reaches nowhere in the folder the command is in, and out in r10",
            V10 + "< there.sql", cwd=work + "/sql")
let_through("let through although unread: a file that reaches nowhere in r10, and out in the folder the command is in",
            "cd r10 && " + V10 + "< here.sql", cwd=work + "/sql")
for label, command in [
        ("behind its folder", "cd r10 10>o && "),
        ("in front of its folder", "cd 10>o r10 && "),
        ("behind its folder, before a semicolon", "cd r10 10>o; ")]:
    asks("still asked about, a file that reaches out in the folder bash alone enters, by a cd with a descriptor of two "
         "digits " + label, command + V10 + "< there.sql", cwd=work + "/sql")
    asks("still asked about, a file that reaches out in the folder zsh stays in, at a cd with a descriptor of two "
         "digits " + label, command + V10 + "< here.sql", cwd=work + "/sql")

for label, command in [
        ("node with a settings file that is there", "node --env-file r10/.env tools/opens.js"),
        ("node with a module that is there loaded first", "node -r ./r10/hook.js tools/opens.js"),
        ("node with a module that is there loaded first, by the long option", "node --require ./r10/hook.js tools/opens.js"),
        ("node with a module that is there brought in first", "node --import ./r10/hook.js tools/opens.js"),
        ("node with both", "node --env-file r10/.env -r ./r10/hook.js tools/opens.js"),
        ("node loading it first, before a script that names none", "node -r ./tools/opens.js tools/show.js"),
        ("node loading it first by the long option joined to it", "node --require=./tools/opens.js tools/show.js"),
        ("node, the script given -p", "node --env-file r10/.env tools/opens.js -p 3000"),
        ("node, the script given -e", "node --env-file r10/.env tools/opens.js -e staging"),
        ("node, the script given --eval", "node --env-file r10/.env tools/opens.js --eval 1"),
        ("node, the script given --eval joined to its value", "node --env-file r10/.env tools/opens.js --eval=1"),
        ("node, the script given -p as its last word", "node --env-file r10/.env tools/opens.js -p"),
        ("python, the script given -c", "python3 --check-hash-based-pycs always tools/opens.py -c 3000"),
        ("python, the script given -m", "python3 --check-hash-based-pycs always tools/opens.py -m fast"),
        ("python, the script given -m naming a file that is there",
         "python3 --check-hash-based-pycs always tools/opens.py -m tools.count"),
        ("node given code after an option this hook does not know and its value",
         "node --unknown 5 -e \"require('child_process').execSync('mysql -h db.example.com app')\""),
        ("python given code after an option this hook does not know and its value",
         "python3 --unknown 5 -c '" + RUNS_PSQL + "'"),
        ("python given a module after an option this hook does not know and its value",
         "python3 --unknown 5 -m tools.opens")]:
    because("still asked about beside an unread run, and says it runs code: a script that names a client, " + label,
            "runs code", command + BESIDE, cwd=work + "/sql")
for label, command in [
        ("node with a settings file that is there", "node --env-file r10/.env tools/show.js"),
        ("node, the script given -p", "node --env-file r10/.env tools/show.js -p 3000"),
        ("node, the script given -e", "node --env-file r10/.env tools/show.js -e staging"),
        ("node, the script given --eval", "node --env-file r10/.env tools/show.js --eval 1"),
        ("python, the script given -c", "python3 --check-hash-based-pycs always tools/count.py -c 3000"),
        ("python, the script given -m", "python3 --check-hash-based-pycs always tools/count.py -m fast"),
        ("node given code after an option this hook does not know and its value",
         "node --unknown 5 -e \"console.log(1)\""),
        ("node with a module that is there loaded first", "node -r ./r10/hook.js tools/show.js"),
        ("node with a settings file that is there, and a file that names a client as a later word",
         "node --env-file r10/.env tools/show.js tools/opens.js"),
        ("node with a module that is there loaded first, and a file that names a client as a later word",
         "node -r ./r10/hook.js tools/show.js tools/opens.js")]:
    let_through("let through although unread: a script that names no client, " + label, command + BESIDE, cwd=work + "/sql")

for label, command in [
        ("an apostrophe inside double quotes before it", 'echo "don\'t; $RUN" | ssh db-host sh'),
        ("an apostrophe inside double quotes before it, in a here string", 'ssh db-host sh <<< "don\'t; $RUN"'),
        ("two apostrophes inside double quotes around it", 'echo "a \'$RUN\' b" | ssh db-host sh')]:
    asks("still asked about, text filled in as it runs handed to a shell, with " + label, command + BESIDE, cwd=work + "/sql")
for label, command in [
        ("an apostrophe inside double quotes and nothing filled in", 'echo "don\'t stop" | ssh db-host sh'),
        ("an apostrophe inside double quotes, then a dollar sign in single quotes", 'echo "it\'s" \'worth $5\' | ssh db-host sh'),
        ("a double quote inside single quotes, then a dollar sign in them", "echo 'say \" and $5' | ssh db-host sh")]:
    let_through("let through although unread: text that names nothing risky handed to a shell, with " + label,
                command + BESIDE, cwd=work + "/sql")

for label, command in [
        ("sudo", "sudo python3 tools/opens.py"),
        ("sudo as another user", "sudo -u app python3 tools/opens.py"),
        ("sudo with a name set for it", "sudo LOG=1 python3 tools/opens.py"),
        ("nice", "nice python3 tools/opens.py"),
        ("nice with its number", "nice -n 5 node tools/opens.js"),
        ("gtimeout", "gtimeout 60 python3 tools/opens.py"),
        ("gtimeout with options", "gtimeout -k 5 60 python3 tools/opens.py"),
        ("stdbuf", "stdbuf -oL python3 tools/opens.py"),
        ("stdbuf with its value apart", "stdbuf -o L python3 tools/opens.py"),
        ("doas", "doas python3 tools/opens.py"),
        ("doas as another user", "doas -u app python3 tools/opens.py"),
        ("caffeinate", "caffeinate -i python3 tools/opens.py"),
        ("caffeinate with a time", "caffeinate -t 60 python3 tools/opens.py"),
        ("sudo and nice", "sudo nice -n 5 python3 tools/opens.py"),
        ("nohup and a time limit", "nohup timeout 60 python3 tools/opens.py"),
        ("sudo, the code on the line", "sudo python3 -c '" + RUNS_PSQL + "'")]:
    because("still asked about beside an unread run, and says it runs code: a script that names a client, run under " + label,
            "runs code", command + BESIDE, cwd=work + "/sql")
for label, command in [
        ("sudo", "sudo python3 tools/count.py"),
        ("nice with its number", "nice -n 5 node tools/show.js"),
        ("gtimeout", "gtimeout 60 python3 tools/count.py"),
        ("stdbuf", "stdbuf -oL python3 tools/count.py"),
        ("doas", "doas python3 tools/count.py"),
        ("caffeinate with a time", "caffeinate -t 60 python3 tools/count.py")]:
    let_through("let through although unread: a script that names no client, run under " + label, command + BESIDE,
                cwd=work + "/sql")
for label, command in [
        ("env in front of a script that names a client", "env python3 tools/opens.py"),
        ("env in front of a script that names a client, with a name set", "env LOG=1 python3 tools/opens.py"),
        ("env in front of a script that names a client, with a name unset", "env -u LOG python3 tools/opens.py"),
        ("env in front of a script that names no client", "env LOG=1 python3 tools/count.py"),
        ("command in front of a script that names a client", "command python3 tools/opens.py"),
        ("exec in front of a script that names a client", "exec python3 tools/opens.py")]:
    because("still asked about beside an unread run, by the rule for a step that cannot be followed: " + label,
            "cannot be followed", command + BESIDE, cwd=work + "/sql")

for label, command in [
        ("ruby that runs it by %x", SWITCH + RUBY + " -ne '%x{#{$_}}'"),
        ("ruby that runs it by %x with another mark", SWITCH + RUBY + " -ne 'puts %x(#{$_})'"),
        ("ruby that calls Open3", SWITCH + RUBY + " -e 'require \"open3\"; Open3.capture2(STDIN.read)'"),
        ("perl that opens a pipe to it", SWITCH + "perl -ne 'open(P, \"|-\", $_)'"),
        ("perl that opens a pipe from it", SWITCH + "perl -ne 'open(P, \"-|\", $_); print <P>'"),
        ("perl that opens a pipe to a shell", SWITCH + "perl -e 'open(my $p, \"| sh\"); print $p <STDIN>'"),
        ("perl that opens a pipe from a command", SWITCH + "perl -ne 'open(P, \"$_ |\"); print <P>'")]:
    asks("still asked about, text that names docker handed to code that can run it: " + label, command + BESIDE,
         cwd=work + "/sql")
for label, command in [
        ("perl that opens a file to read", SWITCH + "perl -e 'open(F, \"<\", \"r10/plain.sh\"); print <F>'"),
        ("perl that opens a file to write", SWITCH + "perl -e 'open(F, \">\", \"r10/out.txt\"); print F <STDIN>'"),
        ("python that prints a number in base 16", SWITCH + "python3 -c 'import sys; print(\"%x\" % len(sys.stdin.read()))'"),
        ("python that opens a file", SWITCH + "python3 -c 'import sys; open(\"r10/out.txt\", \"w\").write(sys.stdin.read())'")]:
    let_through("let through although unread: text that names docker handed to code that cannot run it, " + label,
                command + BESIDE, cwd=work + "/sql")

for label, command in [
        ("a here string", "cat > r10/w1.py <<< '" + RUNS_PSQL + "'; python3 r10/w1.py"),
        ("a here string that is filled in as it runs", 'cat > r10/w2.py <<< "$CODE"; python3 r10/w2.py'),
        ("a heredoc to cat told to read its input", "cat - > r10/w3.py <<'EOF'\n" + RUNS_PSQL + "\nEOF\npython3 r10/w3.py"),
        ("a pipe into tee", "echo '" + RUNS_PSQL + "' | tee r10/w4.py; python3 r10/w4.py"),
        ("a pipe into cat", "echo '" + RUNS_PSQL + "' | cat > r10/w5.py; python3 r10/w5.py"),
        ("a pipe into tee from echo, the text filled in as it runs", 'echo "$CODE" | tee r10/w6.py; python3 r10/w6.py'),
        ("a heredoc, under the name in other capitals", "cat > r10/W7.py <<'EOF'\n" + RUNS_PSQL + "\nEOF\npython3 r10/w7.py"),
        ("a heredoc, inside a script the command writes by a heredoc and runs",
         "cat > r10/w8.sh <<'OUT'\ncat > r10/w8.py <<'EOF'\n" + RUNS_PSQL + "\nEOF\npython3 r10/w8.py\nOUT\nbash r10/w8.sh")]:
    asks("still asked about, a script the command writes and runs, which names a database client or cannot be read, "
         "written by " + label, command + BESIDE, cwd=work + "/sql")
for label, command in [
        ("a here string", "cat > r10/p1.py <<< 'print(1)'; python3 r10/p1.py"),
        ("a heredoc to cat told to read its input", "cat - > r10/p3.py <<'EOF'\nprint(1)\nEOF\npython3 r10/p3.py"),
        ("a pipe into tee", "echo 'print(1)' | tee r10/p4.py; python3 r10/p4.py"),
        ("a pipe into cat", "echo 'print(1)' | cat > r10/p5.py; python3 r10/p5.py"),
        ("a pipe into tee from echo, the text filled in as it runs and the file never run", 'echo "$CODE" | tee r10/p6.log'),
        ("a pipe into cat from a program this hook does not know", "make-it | cat > r10/p7.py; python3 r10/p7.py"),
        ("a heredoc, inside a script the command writes by a heredoc and runs",
         "cat > r10/p8.sh <<'OUT'\ncat > r10/p8.py <<'EOF'\nprint(1)\nEOF\npython3 r10/p8.py\nOUT\nbash r10/p8.sh")]:
    let_through("let through although unread: a script the command writes and runs, which names no client, written by "
                + label, command + BESIDE, cwd=work + "/sql")

for label, program in [
        ("two values with a space between them", '"$HEAD $BODY"'),
        ("two values with a semicolon between them", '"$A;$B"'),
        ("two values on two lines", '"$A\n$B"'),
        ("a value after a space", '" $PROG"'),
        ("two values in quotes of their own", '"$A"";""$B"')]:
    asks("still asked about, the run's own output handed to awk whose program is nothing but " + label,
         UNREAD + " | awk " + program, cwd=work + "/sql")
for label, program in [
        ("a value among words of awk", '"NR==$N"'),
        ("a value before words of awk", '"$N == NR {print}"')]:
    let_through("let through although unread: the run's own output handed to awk whose program can be read, with "
                + label, UNREAD + " | awk " + program, cwd=work + "/sql")

for label, command in [
        ("node given code joined to --eval", "node --eval=\"require('child_process').execSync('mysql -h db.example.com app')\""),
        ("node given code joined to --print", "node --print=\"require('child_process').execSync('mysql -h db.example.com app')\""),
        ("python given code joined to -c", "python3 -c'" + RUNS_PSQL + "'"),
        ("python given code joined to -c after other options", "python3 -Ic'" + RUNS_PSQL + "'"),
        ("python given a module joined to -m", "python3 -mtools.opens"),
        ("python given a module after -m among other options", "python3 -Im tools.opens"),
        ("perl given code joined to -e", "perl -e'system(\"psql\", \"-h\", \"db.example.com\")'"),
        ("ruby given code joined to -e", RUBY + " -e'system(\"pg_restore -h db.example.com dump\")'")]:
    because("still asked about beside an unread run, and says it runs code: code that names a client, " + label,
            "runs code", command + BESIDE, cwd=work + "/sql")
for label, command in [
        ("node given code joined to --eval", "node --eval=\"console.log(1)\""),
        ("python given code joined to -c", "python3 -c'print(1)'"),
        ("python given a module joined to -m", "python3 -mtools.count"),
        ("python given a module after -m among other options", "python3 -Im tools.count"),
        ("perl given code joined to -e", "perl -e'print 1'"),
        ("python given code joined to -c that only counts, handed text that names docker",
         SWITCH + "python3 -c'import sys; print(len(sys.stdin.read()))'")]:
    let_through("let through although unread: code that names no client, " + label, command + BESIDE, cwd=work + "/sql")
asks("still asked about, text that names docker handed to code that can run it: python given code joined to -c",
     SWITCH + "python3 -c'import os,sys; os.system(sys.stdin.read())'" + BESIDE, cwd=work + "/sql")

for label, command in [
        ("copied to another name by ditto", "ditto kinds/notes.md " + work + "/sql/kinds/ditto.sql"),
        ("sorted into another name", "sort -o " + work + "/sql/kinds/sorted.sql kinds/notes.md"),
        ("sorted into another name, by the long option", "sort --output=" + work + "/sql/kinds/sorted.sql kinds/notes.md"),
        ("written without its repeats to another name", "uniq kinds/notes.md " + work + "/sql/kinds/uniq.sql")]:
    asks("still asked about, a file that holds what means something to psql: notes " + label,
         command + "; (" + UNREAD + ")", cwd=work + "/sql")
for label, command in [
        ("sorted onto the screen", "sort kinds/notes.md"),
        ("shown without its repeats", "uniq -c kinds/notes.md")]:
    let_through("let through although unread: a file psql does not read, holding only what means something to psql, "
                + label, command + "; (" + UNREAD + ")", cwd=work + "/sql")

for label, command in [
        ("as the whole of a statement in double quotes", D + "-c \"LOAD 'auto_explain'\""),
        ("as the whole of a statement in double quotes, before another option", D + "-c \"LOAD 'auto_explain'\" -c 'select 1'"),
        ("in a statement echoed to nowhere", "echo \"LOAD 'auto_explain'\" > /dev/null")]:
    let_through("let through although unread: the plan logger loaded " + label + ", beside an unread run",
                command + BESIDE, cwd=work + "/sql")
for label, command in [
        ("with more of the string joined on after the closing quote", "echo \"LOAD 'auto_explain'\"\\''/../x'\\' > /dev/null"),
        ("with a second string joined on after the closing quote", "echo \"LOAD 'auto_explain'\"'/../x' > /dev/null"),
        ("and another module loaded", "echo \"LOAD 'other_module'\" > /dev/null")]:
    asks("still asked about beside an unread run: the plan logger loaded " + label, command + BESIDE, cwd=work + "/sql")

MANY_WORDS = ['${a[@]}', '${a[@]:0:3}', '$a[@]', '$*[@]', '$1[@]', '$argv[@]', '${(@)a}', '${(z)v}', '${=v}', '$=v', '${!v}', '${!a[@]}',
              '${!1}', '$@', '${@}', '${@:1:2}', '${ARGS[@]}', '${v:-"a" -h db.example.com}', "${v:-'a b' c}", '${v:-${a[@]}}',
              '${v:-$@}', '${v:+$a[@]}', '${v//x/${a[@]}}', '$[1]', '${a:|b}', '${v:-{a}', '${v']
ONE_WORD = ['$SQL', '${SQL}', '$1', '$10', '$*', '$#', '$?', '$$', '$!', '$_', '${a[*]}', '${a[0]}', '${a[-1]}', '${a[i]}', '${a[$i]}', '$a[*]',
            '$a[1]', '${a[*]:0:2}', '${#a[@]}', '${#a[*]}', '${#v}', '${#}', '${#@}', '${*}', '${SQL:-select 1}', '${SQL-select 1}',
            '${SQL:?no}', '${SQL:+x}', '${SQL//a/b}', '${SQL/a}', '${SQL#a}', '${SQL##*/}', '${SQL%a}', '${SQL%%;*}',
            '${SQL^^}', '${SQL,,}', '${SQL:0:3}', '${SQL: -2}', '${SQL:u}', '${SQL:-$OTHER}', '${SQL:-${OTHER:-x}}', '${SQL:-a@b.com}',
            '$(cat a.sql)', '$(cat a.sql) $(cat "b c.sql")', '`cat a.sql`', '${SQL:-$(cat a.sql)}',
            "$(cat <<'E'\nselect 'it''s', '$@';\nE\n)", '$(cat <<E\nselect $N;\nE\n)', '$(cat <<-E\n\tselect 1;\n\tE\n)']
AROUND = ['%s', 'select %s', "select 'a@b.com', %s, 'x[@]'"]
for form in MANY_WORDS:
    for place, run in [
            ("the statement", D + '-Atc "%s"' % form),
            ("the statement, with words around it", D + "-Atc \"select 'a@b.com', %s, 1\"" % form),
            ("the user's name", D + '-U "%s" -c "$SQL"' % form),
            ("a psql variable", D + '-v "a=%s" -c "$SQL"' % form),
            ("a word beside the file", I + '-v "a=%s" < delete.sql' % form),
            ("a loop", "for f in 1 2; do " + D + '-Atc "%s"; done' % form),
            ("a group", "(" + D + '-Atc "%s")' % form),
            ("a script the command writes and runs", scripted(D + '-Atc "%s"' % form))]:
        asks("still asked about, which database it is: a quoted expansion that may become several words, as " + place + ": " + form,
             run, cwd=work + "/sql")
for form in ONE_WORD:
    for around in AROUND:
        let_through("let through although unread: a quoted expansion that stays one word: " + around % form,
                    D + '-Atc "%s"' % (around % form), cwd=work + "/sql")
    let_through("let through although unread: a quoted expansion that stays one word, as a psql variable beside a file: " + form,
                I + '-v "a=%s" < delete.sql' % form, cwd=work + "/sql")
for text in ['^x$', 'cost $ 5', '$.', "$'x y'", '$%', 'a\\$@', 'a \\"$SQL\\" b', '$$body$$']:
    let_through("let through although unread: a dollar sign in double quotes that fills in no list: " + text,
                D + '-v b="$B" -Atc "%s"' % text, cwd=work + "/sql")
for form in ["$(cat <<'E'\nselect 1; -- it's one\nE\n)", '$(cat <<E\nselect $N; -- it\'s one\nE\n)',
             "${SQL:-$(cat <<'E'\nselect 1; -- it's one\nE\n)}", "$(cat <<-E\n\tselect 1; -- it's one\n\tE\n)",
             "$(cat <<'END-OF'\nselect 1; -- it's one\nEND-OF\n)"]:
    let_through("let through although unread: a heredoc with one apostrophe, printed into the statement: " + form,
                D + '-Atc "%s"' % form, cwd=work + "/sql")
for after in [' ${a[@]}"', '" "$@"', '" $SQL']:
    asks("still asked about, which database it is: a heredoc with one apostrophe, then what may become several words: " + after,
         D + "-Atc \"$(cat <<'E'\nselect 1; -- it's one\nE\n)" + after, cwd=work + "/sql")
for form in ['$SQL', '${SQL}', '${SQL:-a}', '$(cat a.sql)', '`cat a.sql`', '$1']:
    asks("still asked about, which database it is: one value outside quotes, which the shell may split: " + form,
         D + '-v a=%s -c "$SQL"' % form, cwd=work + "/sql")
for text, several in [('"${v', True), ('"${v:-a', True), ('"${v:-$(cat <<E\n"\nE\n) a', True), ('"$v', True), ('"$v"', False),
                      ("'${a[@]}'", False), ('"${v:-${w', True), ('"${v:-${w}', True), ('"${v\\', True),
                      ('"$(cat <<E\nEx\n)" \'\nE\n)" "$@" \\\'', True),
                      ('"$(cat <<E\nit\'s\nE\n)"', False), ('"$(cat <<E | sh\nit\'s\nE\n)"', True),
                      ('"$(cat <<$\'E\'\nit\'s\nE\n)"', True), ('"$(cat <<E\nit\'s\\\nE\n)"', True),
                      ('"$(cat <<E\nit\'s\n\\\nE\n)"', True),
                      ('"$(cat <<E\nit\'s\n)"', True), ('"$(cat <<E\nit\'s\nE\necho x)"', True)]:
    if local.may_be_several_words(text, words) == several:
        passed += 1
    else:
        failed += 1
        print("FAIL: words that %s be several: %r" % ("may" if several else "cannot", text))
asks("still asked about, which database it is: a list in single quotes and then the list itself",
     D + "-v 'a=$@' -Atc \"$@\"", cwd=work + "/sql")
asks("still asked about, which database it is: a list after a heredoc whose word stands in its text behind a tab",
     D + "-Atc \"$(cat <<'E'\n\tE\n)\" '\nE\n)\" \"$@\" -v b=\\'", cwd=work + "/sql")
asks("still asked about, which database it is: a list after 3,000 values one inside another",
     D + '-v "a=' + '${v:-' * 3000 + '}' * 3000 + '" -Atc "$@"', cwd=work + "/sql")
let_through("let through although unread: a list written in single quotes is only its letters",
            D + "-v 'a=${a[@]}' -c \"$SQL\"", cwd=work + "/sql")
for label, run in [
        ("a list in braces", D + "-U {postgres,-h,db.example.com} -c \"$SQL\""),
        ("a pattern", D + "-U * -c \"$SQL\""),
        ("a pattern in square brackets", D + "-v [a-z]* -c \"$SQL\"")]:
    asks("still asked about, which database it is: words the shell spreads, outside quotes, beside an unread statement: " + label,
         run, cwd=work + "/sql")
for label, first, run in [
        ("a list set first", "a=(x -h db.example.com); ", D + '-Atc "${a[@]}"'),
        ("a list read through another name", "v=a[@]; a=(x -h db.example.com); ", D + '-Atc "${!v}"'),
        ("a list as the only words", "a=(-h db.example.com); ", I + '"${a[@]}" < delete.sql'),
        ("a substitution with words of its own, and another host after it", "", D + '-Atc "$(cat "a b")" -h db.example.com')]:
    asks("still asked about, which database it is: " + label, first + run, cwd=work + "/sql")

sql_file("r10/colors.py", "print('\\e[31m red', '\\i')\n")
sql_file("r10/links.py", "print('dblink')\n")
let_through("let through although unread: a script file run first that holds only what means something to psql",
            "python3 r10/colors.py; " + V10 + "< delete.sql", cwd=work + "/sql")
let_through("let through although unread: a script file run first that holds only what means something to psql, before a run "
            "that is followed", "python3 r10/colors.py; " + I + "< delete.sql; " + I + "< " + work + "/sql/none.sql", cwd=work + "/sql")
asks("still asked about: a script file run first that names what reaches another database",
     "python3 r10/links.py; " + I + "< delete.sql; " + I + "< " + work + "/sql/none.sql", cwd=work + "/sql")
asks("still asked about: a script file of what means something to psql, sent to a run beside it",
     "python3 r10/links.py; " + I + "< r10/colors.py", cwd=work + "/sql")
asks("still asked about: a script file of what means something to psql, copied over the file a run is sent",
     "cp r10/colors.py " + delete + "; " + I + "< " + delete + "; " + I + "< " + work + "/sql/none.sql", cwd=work + "/sql")

for label, command in [
        ("node loading it first, before code on the line", "node -r ./tools/opens.js -e \"1\""),
        ("node loading it first by the option joined to it, before code joined to its own", "node --require=./tools/opens.js --eval=1")]:
    because("still asked about beside an unread run, and says it runs code: a script that names a client, " + label,
            "runs code", command + BESIDE, cwd=work + "/sql")
let_through("let through although unread: node loading a module that names no client, before code on the line",
            "node -r ./r10/hook.js -e \"1\"" + BESIDE, cwd=work + "/sql")
asks("still asked about: a file that names a client sent to node given code that runs it, with a module loaded first",
     "node -r ./r10/hook.js -e \"require('child_process').execSync(require('fs').readFileSync(0))\" < r10/lines.sh" + BESIDE,
     cwd=work + "/sql")


def files_looked_at(command):
    real, looked = os.lstat, []

    def counted(*args, **kw):
        looked.append(1)
        return real(*args, **kw)

    os.lstat = counted
    try:
        found = calls.bash_findings(command, sql.judge, words, work + "/project")
    finally:
        os.lstat = real
    return len(looked), "asks" if found else "passes"


LARGE = "sed -e '" + "s/aaaaaaaa/bbbbbbbb/g; " * 20000 + "' " + delete + " > " + FILTERED + FED
looked, got = files_looked_at(LARGE)
if looked < 2000 and got == "passes":
    passed += 1
else:
    failed += 1
    print("FAIL: a sed script of 20,000 swaps is read once, never walked as a path (wanted passes and under 2,000 "
          "looks at the disk, got %s and %d)" % (got, looked))

print("ROWS %d %d" % (passed, failed))
sys.exit(1 if failed else 0)
PY

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

rows="$(env -u DOCKER_HOST -u DOCKER_CONTEXT PATH="$WORK/bin:$PATH" python3 -I "$WORK/rows.py" "$DIR" "$WORK" 2>&1)"
grep -v '^ROWS ' <<< "$rows"
counts="$(sed -n 's/^ROWS //p' <<< "$rows")"
if [[ "$counts" =~ ^([0-9]+)\ ([0-9]+)$ ]]; then
  pass=$((pass + BASH_REMATCH[1]))
  fail=$((fail + BASH_REMATCH[2]))
else
  check "the rows ran to their end" "no count"
fi

decide() {
  local hook="$1" command="$2"; shift 2
  python3 -c 'import json, sys; print(json.dumps({"session_id": "s1", "hook_event_name": "PreToolUse", "cwd": sys.argv[2], "tool_name": "Bash", "tool_input": {"command": sys.argv[1]}}))' "$command" "$WORK/project" |
    (cd "$WORK" && env -u CLAUDE_HOME -u DOCKER_HOST -u DOCKER_CONTEXT HOME="$WORK/home" PATH="$WORK/bin:$PATH" "$@" bash "$hook" 2>/dev/null) |
    python3 -c '
import json, sys
t = sys.stdin.read().strip()
print(((json.loads(t).get("hookSpecificOutput") or {}).get("permissionDecision", "none")) if t else "none")'
}
expect() {
  local label="$1" want="$2" got; shift 2
  got="$(decide "$@")"
  [ "$got" = "$want" ] && check "$label" ok || check "$label" "wanted $want, got $got"
}
WRITE="docker exec testdb psql -c 'delete from runs'"
expect "through the hook, a write in a local test database is not asked about" none "$DIR/db-write-ask.sh" "$WRITE"
expect "through the hook, a write in a container that keeps its data is asked about" ask "$DIR/db-write-ask.sh" "docker exec named-volume psql -c 'delete from runs'"
printf 'begin; delete from runs; commit;\n' > "$WORK/sql/piped.sql"
REPORTED="cd $WORK && sed -n '1,5p' sql/piped.sql; grep -n runs sql/piped.sql | head -5; echo \"== run\"
cat > $WORK/sql/reported.sh <<'EOF'
S=$WORK/sql
{ echo 'BEGIN;'; cat \$S/piped.sql; echo \"SELECT count(*) FROM runs; ROLLBACK;\"; } | docker exec -i testdb psql -U postgres -X -q -f - 2>&1 | tail -15
EOF
bash $WORK/sql/reported.sh"
expect "through the hook, a script written and run with its SQL piped in is not asked about" none "$DIR/db-write-ask.sh" "$REPORTED"
expect "through the hook, the same script aimed at a container that keeps its data is asked about" ask "$DIR/db-write-ask.sh" "${REPORTED//testdb/named-volume}"
UNREAD='python3 make.py | docker exec -i testdb psql -U postgres -f -; (docker exec testdb psql -c "$SQL")'
expect "through the hook, statements nobody can read are not asked about in a local test database" none "$DIR/db-write-ask.sh" "$UNREAD"
expect "through the hook, the same statements in a container that keeps its data are asked about" ask "$DIR/db-write-ask.sh" "${UNREAD//testdb/named-volume}"
expect "through the hook, the same statements are asked about when one of the runs names another host" ask "$DIR/db-write-ask.sh" "$UNREAD; (docker exec testdb psql -h db.example.com -c \"\$SQL\")"
expect "through the hook, the same statements are asked about when a link to another database is seen" ask "$DIR/db-write-ask.sh" "$UNREAD; (docker exec testdb psql -c \"select dblink('host=x', '\$SQL')\")"
expect "a Docker context on another computer is asked about" ask "$DIR/db-write-ask.sh" "$WRITE" STUB_HOST=ssh://live
expect "a Docker context on another computer is asked about, for statements nobody can read" ask "$DIR/db-write-ask.sh" "$UNREAD" STUB_HOST=ssh://live
expect "a Docker host on another computer is asked about" ask "$DIR/db-write-ask.sh" "$WRITE" DOCKER_HOST=tcp://live:2375
mkdir -p "$WORK/hung" "$WORK/broken"
printf '#!/usr/bin/env python3\nimport os, time\nopen(os.environ["STARTED"], "w").close()\ntime.sleep(25)\nopen(os.environ["WAITED"], "w").close()\n' > "$WORK/hung/docker"
printf '#!/bin/sh\nexit 1\n' > "$WORK/broken/docker"
chmod +x "$WORK/hung/docker" "$WORK/broken/docker"
expect "a Docker that never answers is asked about" ask "$DIR/db-write-ask.sh" "$WRITE; docker exec plain-postgres psql -c 'delete from t'" PATH="$WORK/hung:$PATH" STARTED="$WORK/started" WAITED="$WORK/waited"
[ -e "$WORK/started" ] && check "the Docker that never answers was started" ok || check "the Docker that never answers was started" "it never ran"
[ ! -e "$WORK/waited" ] && check "a Docker that never answers is not waited out" ok || check "a Docker that never answers is not waited out" "the hook waited for it"
expect "a Mac with no working docker is asked about" ask "$DIR/db-write-ask.sh" "$WRITE" PATH="$WORK/broken:$PATH"
expect "a container Docker does not know is asked about" ask "$DIR/db-write-ask.sh" "$WRITE" STUB_DIR="$WORK/nothing"

: > "$WORK/log"
decide "$DIR/db-write-ask.sh" "$WRITE" STUB_LOG="$WORK/log" > /dev/null
[ -s "$WORK/log" ] && check "docker is asked about a run in a container" ok || check "docker is asked about a run in a container" "nothing logged"
: > "$WORK/log"
decide "$DIR/db-write-ask.sh" "docker ps; psql -c 'delete from runs'" STUB_LOG="$WORK/log" > /dev/null
[ ! -s "$WORK/log" ] && check "docker is not started for a command that runs nothing in a container" ok || check "docker is not started for a command that runs nothing in a container" "started"

mkdir -p "$WORK/copy"
cp -RL "$DIR/db-write-ask.sh" "$DIR/lib" "$WORK/copy/"
rm -f "$WORK/copy/lib/local-test-db.py"
expect "with the reader of local databases missing, the write is asked about" ask "$WORK/copy/db-write-ask.sh" "$WRITE"
expect "with the reader of local databases missing, a read is still passed" none "$WORK/copy/db-write-ask.sh" "docker exec testdb psql -c 'select 1'"

echo "$pass passed, $fail failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
