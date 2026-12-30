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
        got = "asks" if found else "passes"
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


def because(label, reason, command, cwd=work + "/project"):
    global passed, failed
    found = calls.bash_findings(command, sql.judge, words, cwd)
    if found and "not passed as a local test run because " in found[0][0] and reason in found[0][0]:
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
asks("a folder changed in a pipeline", "cd " + work + "/sql | true; " + I + "< delete.sql", cwd=work + "/project")
asks("another Docker context named in a setting", "DOCKER_CONTEXT=live; " + D + "-c 'delete from runs'")
asks("a container made again by docker-compose", "docker-compose up -d; " + D + "-c 'delete from runs'")
asks("a container made again by another container program", "podman run -d --name testdb postgres; " + D + "-c 'delete from runs'")
asks("a file written with its errors", "echo 'select 1' >& " + delete + "; " + I + "< " + delete)
asks("a file opened for writing and reading", "echo 'select 1' 1<> " + delete + "; " + I + "< " + delete)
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
asks("a file written first under its name in other capitals", "echo 'select 1' > " + work + "/sql/Delete.SQL; " + I + "< " + delete)
asks("a file written over by zsh's own redirect", "echo 'select 1' >! " + delete + "; " + I + "< " + delete)
asks("a folder reached by going up from a link", "cd " + work + "/link; cd ..; " + I + "< delete.sql", cwd=work + "/project")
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
asks("the same words run where they cannot be followed", D + "-c 'delete from runs'; (" + D + "-c 'delete from runs')")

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

asks("a file in the container", "docker exec testdb psql -f /tmp/x.sql")
asks("a file that is not there", I + "< " + work + "/sql/none.sql")
asks("a file that is not text", I + "< " + sql_file("bytes.sql", b"\xff\xfe\x00"))
asks("a file too large to read", I + "< " + sql_file("large.sql", "-- x\n" * 300000))
asks("a folder in place of a file", I + "< " + work + "/sql")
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
asks("a file run after a program is given a file that is not text", "python3 count.py " + work + "/sql/binary.dat" + THEN)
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
asks("a file that is not text copied over it", "cp " + work + "/sql/binary.dat " + delete + THEN)
asks("a file that is not there copied over it", "cp " + work + "/sql/none.sql " + delete + THEN)
asks("a folder copied over it", "cp -R " + work + "/sql/deep " + work + "/sql" + THEN)
asks("a file named only as it runs copied over it", "cp $SRC " + delete + THEN)
asks("a file from another container copied over it", "docker cp testdb:/x.sql " + delete + THEN)
asks("a file fetched over it", "curl -s https://example.com/x.sql -o " + delete + THEN)
passes("a file run after packages are installed", "npm install" + THEN)
asks("a file run after a line is handed to a shell", "bash -c 'python3 build.py'" + THEN)
asks("a file not on disk copied over it inside a quoted command", "bash -c \"cp " + work + "/sql/none.sql " + delete + "\"" + THEN)
asks("a file reaching out copied over it inside a quoted command", "bash -c \"cp " + unsafe + " " + delete + "\"" + THEN)
asks("a file fetched over it inside a quoted command", "bash -c 'curl -s https://example.com/x.sql -o " + delete + "'" + THEN)
asks("a program's output kept in it inside a quoted command", "bash -c 'python3 make.py | tee " + delete + "'" + THEN)
asks("a program's output sent to it inside a quoted command", "bash -c 'python3 make.py > " + delete + "'" + THEN)
asks("a file reaching out copied over it by a shell's own script", "bash <<'E'\ncp " + unsafe + " " + delete + "\nE\n" + I + "< " + delete)
asks("a file reaching out copied over it by a line handed to a shell", "bash <<< \"cp " + unsafe + " " + delete + "\"" + THEN)
asks("a file reaching out copied over it by a line piped to a shell", "echo \"cp " + unsafe + " " + delete + "\" | bash" + THEN)
asks("a shell run on a program's output", "python3 make.py | sh" + THEN)
asks("a script of the folder run by itself that adds a link to another database", "cd " + work + "/sql; ./unsafe-edit.py" + THEN)
asks("a script run by its path that adds a link to another database", script + THEN)
asks("a file reaching out written over it block by block", "dd if=" + unsafe + " of=" + delete + THEN)
asks("another version of it checked out", "git checkout HEAD~1 -- " + delete + THEN)
asks("another version of it checked out inside a quoted command", "bash -c \"git checkout HEAD~1 -- " + delete + "\"" + THEN)
asks("a file run after a line is handed to a shell among its options", "bash -ec 'python3 build.py'" + THEN)
passes("a file run after a harmless script run by a shell", "bash " + work + "/sql/harmless.sql" + THEN)
asks("a file run after a script reaching out run by a shell", "bash " + script + THEN)
asks("a file run after a line is handed to a shell among options in capitals", "bash -Ec 'python3 build.py'" + THEN)
asks("a file run after a shell is given an option with a value", "bash -o pipefail -c 'python3 build.py'" + THEN)
asks("a file run after a shell is given a script that is not there", "bash none.sh" + THEN)
MADE = "python3 make.py > " + work + "/sql/made.sh; "
asks("a script with text nobody can read, run by a shell", MADE + "bash " + work + "/sql/made.sh" + THEN)
asks("a script with text nobody can read, run by another program", MADE + "python3 " + work + "/sql/made.sh" + THEN)
asks("a script with text nobody can read, run by its path", MADE + work + "/sql/made.sh" + THEN)
asks("a script with text nobody can read, read from the input", MADE + "python3 - < " + work + "/sql/made.sh" + THEN)
asks("a script on disk that is not text, run by a shell", "bash " + work + "/sql/binary.dat" + THEN)
asks("a script on disk too large to read", "python3 " + sql_file("large.py", "# x\n" * 300000) + THEN)
passes("an installed program run by its path", sql_file("tool", b"\xcf\xfa\xed\xfe") + " --count" + THEN)
asks("a script named through the home folder", "python3 ~/scripts/unsafe-edit.py" + THEN)
asks("a script named by a pattern", "python3 " + work + "/sql/unsafe*.py" + THEN)
passes("a file listed by a pattern first, its errors thrown away", "ls " + work + "/sql/*.sql 2>/dev/null" + THEN)
asks("a file run after a shell reads the history", "bash -c 'git log -3'" + THEN)
asks("a file run after a program given a value known only as it runs", "python3 count.py \"$UNSET\"" + THEN)
asks("a file run after such a program with its errors thrown away", "python3 count.py \"$UNSET\" 2>/dev/null" + THEN)
asks("a program given a value known only as it runs, its output kept in the file", "python3 count.py \"$UNSET\" > " + delete + THEN)
passes("a harmless file whose own name holds a word that reaches out", "python3 build.py; " + I + "< " + sql_file("dblink-cases.sql", "delete from runs;"))
asks("another version of it restored", "git -C " + work + " restore --source HEAD~1 " + delete + THEN)
passes("a harmless script run by its path", work + "/sql/harmless.sql" + THEN)
passes("a file run after a commit", "git commit -qm x" + THEN)
asks("a program's output kept in it", "python3 make.py | tee " + delete + THEN)
asks("a file read into it", "cat " + unsafe + " | tee -a " + delete + THEN)
asks("a program's output kept under a name known only as it runs", "python3 make.py | tee $OUT" + THEN)
asks("a file reaching out as it is on disk, edited first", "sed -i '' 's/a/b/' " + unsafe + "; " + I + "< " + unsafe)
asks("a file that is not there, after a program that may make it", "python3 make.py; " + I + "< " + work + "/sql/none.sql")
asks("an edited file run in a container that keeps its data", "sed -i '' 's/a/b/' " + delete + "; docker exec -i named-volume psql -f - < " + delete)

because("the reason names the container", "its container is gone, or is not clearly a local test database", RUN % "named-volume")
because("the reason names a file that is not there", "could not be read", I + "< " + work + "/sql/none.sql")
because("the reason names what the file reaches", "reach another database", I + "< " + unsafe)
because("the reason names an earlier step", "an earlier step", "cp " + unsafe + " " + delete + THEN)
because("the reason names another host", "names another host", "docker exec testdb psql -h db.example.com -c 'delete from runs'")
because("the reason names a run that is not a plain one", "not a plain docker exec", "docker exec testdb bash -c \"psql -c 'delete from runs'\"")
because("the reason names a container known only as it runs", "part of the run", "docker exec $C psql -c 'delete from runs'")
because("the reason does not blame another step for a run it cannot follow", "the run itself or", "timeout 60 " + D + "-c 'delete from runs'")
because("the reason names a step it cannot follow", "the run itself or another step", "docker context use live; " + D + "-c 'delete from runs'")
asks("a file another command writes first", "echo 'select 1' > " + delete + "; " + I + "< " + delete)
asks("a file another command adds to first", "cat >> " + delete + " <<'E'\nselect 1;\nE\n" + I + "< " + delete)
asks("a file written to a name known only as it runs", "echo x > $OUT; " + I + "< " + delete)
passes("a file a sort writes first", "sort -o " + delete + " x; " + I + "< " + delete)
asks("a file reaching out, where the heredoc that replaces it may not run",
     "cat x && cat > " + sql_file("was.sql", "select dblink('x','y');") + " <<'E'\nselect 1;\nE\n" + I + "< " + work + "/sql/was.sql")
asks("a heredoc reaching out", I + "<<'E'\nselect dblink('host=x', 'y');\nE\n")
asks("a heredoc holding a value known only as it runs", I + "<<E\n$SQL\nE\n")
asks("a statement holding a value known only as it runs", D + '-c "$SQL"')
asks("a statement from a pipe", "python3 make.py | " + I + "-f -")
asks("an input that is not in the command", I)
asks("a file named from a folder that is not there", "cd " + work + "/none; " + I + "< delete.sql", cwd=work + "/sql")
asks("a loop over names the shell finds", "for f in *.sql; do " + I + "< $f; done", cwd=work + "/sql")
asks("a run in the background", D + "-c 'delete from runs' &")
asks("an option psql does not have", D + "--brand-new -c 'delete from runs'")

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
expect "a Docker context on another computer is asked about" ask "$DIR/db-write-ask.sh" "$WRITE" STUB_HOST=ssh://live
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
