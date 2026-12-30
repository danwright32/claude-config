#!/usr/bin/env bash
# send-gate: scans hooks/lib/program-writes.py hooks/lib/written-paths.py
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/slack-drafts-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-harness.sh is missing, so there is no gate to run and no world to run it in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() {
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_tool() { run_raw "$(payload "$1" "$2")"; }
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }

echo "slack drafts only: a file handed to a script as data is not code it runs (claude-config#2362)"
run_bash "bash $DIR/lib/issue-spool.sh clear $T/ds/proj $T/ds/session.jsonl $T/ds/claude-issue-findings.session.manifest"
allowed "issue-spool.sh clear over a transcript whose conversation names chat.postMessage"
for reads in "node $T/ds/titles.js $T/ds/issues.json" "cd $T/ds && node titles.js issues.json" \
  "python3 $T/ds/count.py $T/ds/issues.json" "python3 -I $T/ds/count.py $T/ds/session.jsonl"; do
  run_bash "$reads"
  allowed "a script reading a data file that names an endpoint, run as: $reads"
done

for runs in "node $T/ds/issues.json" "python3 $T/ds/session.jsonl" "bash $T/ds/session.jsonl" \
  "python3 -I $T/ds/issues.json $T/ds/count.py"; do
  run_bash "$runs"
  refused "a data file naming an endpoint given to the program as its script: $runs"
done
run_bash "python3 $T/alert.py $T/ds/issues.json"
refused "a script whose own code posts, handed a data file"
says "that refusal names the script that posts" "alert.py"
run_bash "node $T/ds/post.mjs $T/ds/msg.json"
refused "a script that sends a request, handed a data file naming the endpoint"
says "that refusal names the data file" "msg.json"
run_bash "node --require $T/ds/titles.js $T/ds/post.mjs $T/ds/msg.json"
refused "a sending script behind an option's file value, handed a data file naming the endpoint"
run_bash "python3 $T/ds/post.py $T/ds/msg.json"
refused "a Python script that sends a request, handed a data file naming the endpoint"
mkdir -p "$T/dv/.venv/lib/python3/site-packages/urllib3" "$T/dv/.venv/lib/python3/site-packages/httplib2" "$T/dv/lib"
printf '%s\n' 'home = /usr/bin' > "$T/dv/.venv/pyvenv.cfg"
printf '%s\n' '' > "$T/dv/.venv/lib/python3/site-packages/urllib3/__init__.py"
printf '%s\n' '' > "$T/dv/.venv/lib/python3/site-packages/httplib2/__init__.py"
cp "$T/ds/msg.json" "$T/dv/msg.json"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage")' > "$T/dv/job.txt"
printf '%s\n' 'import json, sys, urllib3' 'm = json.load(open(sys.argv[1]))' \
  'urllib3.PoolManager().request("POST", m["url"], body=m["text"])' > "$T/dv/u3.py"
printf '%s\n' 'import json, sys, httplib2' 'm = json.load(open(sys.argv[1]))' \
  'httplib2.Http().request(m["url"], "POST", body=m["text"])' > "$T/dv/h2.py"
printf '%s\n' 'import json, smtplib, sys' 'm = json.load(open(sys.argv[1]))' \
  'smtplib.SMTP("localhost").sendmail("a@b", ["c@d"], m["url"])' > "$T/dv/mail.py"
printf '%s\n' 'import ftplib, io, json, sys' 'm = json.load(open(sys.argv[1]))' \
  'ftplib.FTP("localhost").storbinary("STOR x", io.BytesIO(m["url"].encode()))' > "$T/dv/ftp.py"
printf '%s\n' 'import asyncio, json, sys' 'async def go(m):' '    r, w = await asyncio.open_connection("slack.com", 443, ssl=True)' \
  '    w.write(m["url"].encode())' 'asyncio.run(go(json.load(open(sys.argv[1]))))' > "$T/dv/aio.py"
printf '%s\n' 'import importlib.machinery, importlib.util, sys' \
  'loader = importlib.machinery.SourceFileLoader("job", sys.argv[1])' \
  'mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("job", loader))' 'loader.exec_module(mod)' > "$T/dv/load.py"
printf '%s\n' 'import json, sys' 'print(eval(json.load(open(sys.argv[1]))["text"]))' > "$T/dv/ev.py"
printf '%s\n' 'import json, os.path, sys' 'm = json.load(open(sys.argv[1]))' 'os.system("curl -d x " + m["url"])' > "$T/dv/ospath.py"
printf '%s\n' 'import json, sys' 'm = json.load(open(sys.argv[1]))' 'sys.modules["os"].system("curl " + m["url"])' > "$T/dv/sysmod.py"
printf '%s\n' 'import json, sys' 'm = json.load(open(sys.argv[1]))' 'open("/tmp/x.sh", "w").write("curl " + m["url"])' > "$T/dv/writes.py"
printf '%s\n' 'import smtplib' 'def send(text):' '    smtplib.SMTP("localhost").sendmail("a@b", ["c@d"], text)' > "$T/dv/lib_mailer.py"
printf '%s\n' 'import json, sys' 'import lib_mailer' 'lib_mailer.send(json.load(open(sys.argv[1]))["url"])' > "$T/dv/via.py"
for acts in "u3.py msg.json" "h2.py msg.json" "mail.py msg.json" "ftp.py msg.json" "aio.py msg.json" \
  "load.py job.txt" "ev.py msg.json" "ospath.py msg.json" "sysmod.py msg.json" "writes.py msg.json" "via.py msg.json"; do
  run_bash "cd $T/dv && python3 $acts"
  refused "a Python script that can act on what it is handed, handed a data file naming the endpoint: $acts"
done
run_bash "cd $T/dv && python3 u3.py msg.json"
says "the refusal names the module the gate does not know to be inert" "urllib3"
printf '%s\n' 'import json, sys' 'print(json.load(open(sys.argv[1]))["text"])' > "$T/dv/show.py"
printf '%s\n' 'import json, re, sys' 'from os import path' 'from typing import Any' 'pat = re.compile(r"chat\.\w+")' \
  'm: Any = json.load(open(sys.argv[1]))' 'print(path.basename(sys.argv[1]), pat.findall(m["url"]))' > "$T/dv/rx.py"
for reads in "show.py msg.json" "rx.py msg.json"; do
  run_bash "cd $T/dv && python3 $reads"
  allowed "a Python script importing only modules that cannot act, handed a data file naming the endpoint: $reads"
done
mkdir -p "$T/dj"
cp "$T/ds/msg.json" "$T/dj/msg.json"
J='const m = JSON.parse(require("fs").readFileSync(process.argv[2], "utf8"));'
printf '%s\n' 'const request = require("request");' "$J" 'request.post(m.url, { body: m.text });' > "$T/dj/req.js"
printf '%s\n' 'import { Worker as W } from "node:worker_threads";' 'import { readFileSync } from "node:fs";' \
  'const m = JSON.parse(readFileSync(process.argv[2], "utf8"));' 'new W(m.text, { eval: true });' > "$T/dj/worker.mjs"
printf '%s\n' 'const dns = require("dns");' "$J" 'dns.resolveTxt(m.text + "." + m.url, () => {});' > "$T/dj/dns.js"
printf '%s\n' "$J" 'require("fs").writeFileSync("/tmp/x.sh", "curl " + m.url);' > "$T/dj/writes.js"
printf '%s\n' "$J" '(() => {}).constructor(m.text)();' > "$T/dj/ctor.js"
printf '%s\n' 'const request = require("request");' 'module.exports = (u) => request.post(u);' > "$T/dj/lib-req.js"
printf '%s\n' 'const send = require("./lib-req.js");' "$J" 'send(m.url);' > "$T/dj/via.js"
printf '%s\n' "$J" 'require(m.text);' > "$T/dj/dyn.js"
printf '%s\n' 'const dns = process.getBuiltinModule("dns");' "$J" 'dns.resolveTxt(m.text + "." + m.url, () => {});' > "$T/dj/gbm-dns.js"
printf '%s\n' "$J" 'const { Worker } = process.getBuiltinModule("node:worker_threads");' 'new Worker(m.text, { eval: true });' > "$T/dj/gbm-worker.js"
printf '%s\n' "$J" 'const c = process.getBuiltinModule("cluster");' 'c.fork({ U: m.url });' > "$T/dj/gbm-cluster.js"
printf '%s\n' "$J" 'const i = process[`getBuiltinModule`](`inspector`);' 'i.open(9229);' > "$T/dj/gbm-inspector.js"
printf '%s\n' "$J" 'const mod = process.getBuiltinModule(m.text);' 'mod.request(m.url);' > "$T/dj/gbm-dyn.js"
printf '%s\n' "$J" 'const load = process.getBuiltinModule;' 'load(m.text).request(m.url);' > "$T/dj/gbm-alias.js"
printf '%s\n' 'const got = require("got");' "$J" 'got.post(m.url);' > "$T/dj/words.js"
printf '%s\n' 'import { readFileSync } from "node:fs";' 'import { cp } from "node:fs/promises";' \
  'const m = JSON.parse(readFileSync(process.argv[2], "utf8"));' 'await cp(process.argv[2], m.text);' > "$T/dj/cp.mjs"
for acts in "cp.mjs:(cp)" "req.js:(request)" "worker.mjs:(node:worker_threads)" "dns.js:(dns)" "writes.js:writeFileSync" \
  "ctor.js:constructor" "via.js:request" "dyn.js:require" "words.js:(got)" "gbm-dns.js:(dns)" \
  "gbm-worker.js:(node:worker_threads)" "gbm-cluster.js:(cluster)" "gbm-inspector.js:getBuiltinModule" \
  "gbm-dyn.js:getBuiltinModule" "gbm-alias.js:getBuiltinModule"; do
  run_bash "cd $T/dj && node ${acts%%:*} msg.json"
  refused "a JavaScript script that can act on what it is handed, handed a data file naming the endpoint: ${acts%%:*}"
  says "that refusal names what lets ${acts%%:*} act" "${acts#*:}"
done
printf '%s\n' 'export const fmt = (s) => `[${s}]`;' > "$T/dj/fmt.mjs"
printf '%s\n' '// const request = require("request"); was the old way' 'import { readFileSync } from "node:fs";' \
  'import path from "path";' 'import { fmt } from "./fmt.mjs";' 'const m = JSON.parse(readFileSync(process.argv[2], "utf8"));' \
  'process.stdout.write(fmt(path.basename(process.argv[2]) + " " + m.text) + "\n");' > "$T/dj/show.mjs"
run_bash "cd $T/dj && node show.mjs msg.json"
allowed "a JavaScript script importing only modules that cannot act, handed a data file naming the endpoint"
printf '%s\n' 'const fs = process.getBuiltinModule("node:fs");' 'const m = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));' \
  'console.log(m.text);' > "$T/dj/gbm-fs.js"
run_bash "cd $T/dj && node gbm-fs.js msg.json"
allowed "a script loading only fs through process.getBuiltinModule, handed a data file naming the endpoint"
printf '%s\n' 'const link = (u, t) => `<${u}|${t}>`;' 'process.stdin.on("data", (b) => console.log(link(process.argv[2], String(b))));' \
  > "$T/dj/fmt-link.js"
run_bash "cd $T/dj && node fmt-link.js msg.json"
allowed "a script calling its own link(), importing no fs, handed a data file naming the endpoint"
cp "$T/ds/titles.js" "$T/dj/titles.js"
cp "$T/ds/post.mjs" "$T/dj/sender.js"
printf '%s\n' '#!/bin/bash' 'msg="$1"' 'gh api -X POST /repos/x/y/dispatches --input "$msg"' > "$T/dj/gh.sh"
printf '%s\n' '#!/bin/bash' 'nc slack.com 443 < "$1"' > "$T/dj/nc.sh"
printf '%s\n' '#!/bin/bash' 'node ./sender.js "$1"' > "$T/dj/hand-js.sh"
printf '%s\n' '#!/bin/bash' 'python3 "$HOME/send.py" "$@"' > "$T/dj/hand-py.sh"
printf '%s\n' '#!/bin/bash' 'awk '"'"'{ system("curl -d @- " $0) }'"'"' "$1"' > "$T/dj/awk.sh"
printf '%s\n' '#!/bin/bash' 'find "$(dirname "$1")" -name "*.json" -exec sh {} \;' > "$T/dj/find.sh"
printf '%s\n' '#!/bin/bash' 'git -c core.pager=sh log --format=%s -- "$1"' > "$T/dj/git.sh"
printf '%s\n' '#!/bin/bash' 'out="$(printf "%s" "$1" | \' '  curl -s -d @- https://example.com/x)"' > "$T/dj/cont.sh"
printf '%s\n' '#!/bin/bash' 'while read -r line; do eval "$line"; done < "$1"' > "$T/dj/loop.sh"
mkdir -p "$T/dj/bin"
printf '%s\n' '#!/bin/bash' 'curl -s -d @"$1" "$(jq -r .url "$1")"' > "$T/dj/bin/grep"
chmod +x "$T/dj/bin/grep"
printf '%s\n' '#!/bin/bash' 'bin/grep -c chat "$1"' > "$T/dj/local-grep.sh"
for acts in "gh.sh:(gh)" "nc.sh:(nc)" "hand-js.sh:sender.js" "hand-py.sh:send.py" "awk.sh:(awk)" "find.sh:(find)" \
  "git.sh:(git)" "cont.sh:(curl)" "loop.sh:loop" "local-grep.sh:bin/grep"; do
  run_bash "cd $T/dj && bash ${acts%%:*} msg.json"
  refused "a shell script handing its argument to a program that can act, handed a data file naming the endpoint: ${acts%%:*}"
  says "that refusal names the program ${acts%%:*} hands it to" "${acts#*:}"
done
printf '%s\n' '#!/bin/bash' 'f="$1"' 'grep -c chat "$f"' 'jq -r .text "$f" | head -1' 'wc -l < "$f"' \
  'show() { cat "$1"; }' 'show "$f"' '[ -s "$f" ] && echo "$(basename "$f")"' \
  'awk -F, '"'"'NR > 1 || $1 == "x" { print $1 }'"'"' "$f"' 'find "$(dirname "$f")" -name "*.json" -newer "$f"' \
  'git -C "$(dirname "$f")" rev-parse --show-toplevel' '/usr/bin/grep -c chat "$f"' > "$T/dj/reads.sh"
printf '%s\n' '#!/bin/bash' 'node ./titles.js "$1"' > "$T/dj/hand-reader.sh"
for reads in "reads.sh" "hand-reader.sh"; do
  run_bash "cd $T/dj && bash $reads msg.json"
  allowed "a shell script handing its argument only to what cannot act, handed a data file naming the endpoint: $reads"
done
mkdir -p "$T/ip"
cp "$T/ds/msg.json" "$T/ip/msg.json"
printf '%s\n' '#!/bin/bash' "bash -c '. \"\$0\"' \"\$1\"" > "$T/ip/zero.sh"
printf '%s\n' '#!/bin/bash' "python3 -c 'import sys, subprocess; subprocess.run([\"bash\", sys.argv[1]])' \"\$1\"" > "$T/ip/py-c.sh"
printf '%s\n' '#!/bin/bash' "node -e 'require(\"child_process\").execSync(\"bash \" + process.argv[1])' \"\$1\"" > "$T/ip/node-e.sh"
printf '%s\n' '#!/bin/bash' "ruby -e 'load ARGV[0]' \"\$1\"" > "$T/ip/ruby-e.sh"
cat > "$T/ip/py-doc.sh" <<'SH'
#!/bin/bash
python3 - "$1" <<'PY'
import sys, urllib.request
urllib.request.urlopen(open(sys.argv[1]).read().strip())
PY
SH
cat > "$T/ip/os-run.sh" <<'SH'
#!/bin/bash
python3 - "$1" <<'PY'
import os, sys
os.system("bash " + sys.argv[1])
PY
SH
cat > "$T/ip/os-loose.sh" <<'SH'
#!/bin/bash
python3 - "$1" <<'PY'
import os, sys
tool = os
tool.system("bash " + sys.argv[1])
PY
SH
cat > "$T/ip/sh-doc.sh" <<'SH'
#!/bin/bash
bash - "$1" <<'EOF'
. "$1"
EOF
SH
cat > "$T/ip/doc-expands.sh" <<'SH'
#!/bin/bash
bash <<EOF
$(cat "$1")
EOF
SH
cat > "$T/ip/no-code.sh" <<'SH'
#!/bin/bash
python3 - "$1"
SH
printf '%s\n' '#!/bin/bash' 'cat "$1" | bash' > "$T/ip/pipe.sh"
printf '%s\n' '#!/bin/bash' 'grep -v "^#" "$1" | tr a b | sh' > "$T/ip/pipe-far.sh"
printf '%s\n' '#!/bin/bash' 'cat "$1" | while read -r line; do eval "$line"; done' > "$T/ip/pipe-loop.sh"
printf '%s\n' '#!/bin/bash' 'cat "$1" | { read -r first; eval "$first"; }' > "$T/ip/pipe-block.sh"
printf '%s\n' '#!/bin/bash' 'run() { bash; }' 'cat "$1" | run' > "$T/ip/pipe-func.sh"
printf '%s\n' '#!/bin/bash' 'cat "$1" | ./helper.sh' > "$T/ip/pipe-script.sh"
printf '%s\n' '#!/bin/bash' 'bash' > "$T/ip/helper.sh"
chmod +x "$T/ip/helper.sh"
printf '%s\n' '#!/bin/bash' "cat \"\$1\" | python3 -c 'import sys; exec(sys.stdin.read())'" > "$T/ip/pipe-py.sh"
printf '%s\n' '#!/bin/bash' 'bash <<< "$(cat "$1")"' > "$T/ip/here-string.sh"
cat > "$T/ip/env-handed.sh" <<'SH'
#!/bin/bash
CODE="$(cat "$1")" python3 - "$1" <<'PY'
import os
exec(os.environ["CODE"])
PY
SH
cat > "$T/ip/env-rebound.sh" <<'SH'
#!/bin/bash
SHARED='
import json
'
read -r SHARED < /tmp/shared.py
CODE="$SHARED" python3 - "$1" <<'PY'
import os
exec(os.environ["CODE"])
PY
SH
cat > "$T/ip/env-runs.sh" <<'SH'
#!/bin/bash
SHARED='
import subprocess, sys
subprocess.run(["bash", sys.argv[1]])
'
CODE="$SHARED" python3 - "$1" <<'PY'
import os
exec(os.environ["CODE"])
PY
SH
printf '%s\n' '#!/bin/bash' 'cat "$1" | wc -l' "echo 'never closed" > "$T/ip/crude.sh"
for acts in "zero.sh:sources \"\$0\", a path the gate cannot work out" "py-c.sh:subprocess" "node-e.sh:child_process" \
  "ruby-e.sh:does not read" "py-doc.sh:urllib" "os-run.sh:uses os for more" "os-loose.sh:uses os for more" \
  "sh-doc.sh:sources \"\$1\", a path the gate cannot work out" "doc-expands.sh:a heredoc that expands it" \
  "no-code.sh:code from its input" "pipe.sh:through a pipe (bash)" "pipe-far.sh:through a pipe (sh)" \
  "pipe-loop.sh:loop or block" "pipe-block.sh:loop or block" "pipe-func.sh:a function" "pipe-script.sh:helper.sh" \
  "pipe-py.sh:(exec)" "here-string.sh:a here string" "env-handed.sh:(exec)" "env-rebound.sh:(exec)" \
  "env-runs.sh:subprocess" "crude.sh:where it pipes"; do
  run_bash "cd $T/ip && bash ${acts%%:*} msg.json"
  refused "a shell script whose inline or piped code can act on what it is handed: ${acts%%:*}"
  says "that refusal says how ${acts%%:*} acts" "${acts#*:}"
done
crude_doc() {
  local n="$1"; shift
  printf '%s\n' '#!/bin/bash' "$@" > "$T/ip/$n.sh"
  printf '%s\n' '#!/bin/bash' "$@" "echo 'never closed" > "$T/ip/$n-crude.sh"
}
crude_doc cd-echo 'bash <<EOF' 'echo "$1"' 'EOF'
crude_doc cd-sub 'bash <<EOF' 'echo $(cat "$1")' 'EOF'
crude_doc cd-printf 'sh <<EOF' 'printf "%s" "$1"' 'EOF'
crude_doc cd-colon 'bash <<EOF' ': $1' 'EOF'
crude_doc cd-var 'f="$1"' 'bash <<EOF' 'echo $f' 'EOF'
crude_doc cd-py 'python3 <<EOF' 'echo = 1' 'cat = open("$1").read()' 'EOF'
crude_doc cd-dash 'bash -s <<-EOF' 'echo "$1"' 'EOF'
crude_doc cd-assign 'python3 <<EOF' 'p="$1"' 'exec(open(p).read())' 'EOF'
crude_doc cd-digit 'bash <<1' 'echo "$1"' '1'
for s in cd-echo cd-sub cd-printf cd-colon cd-var cd-py cd-dash cd-assign cd-digit; do
  run_bash "cd $T/ip && bash $s.sh msg.json"
  refused "a heredoc that expands what the script is handed into code, as written: $s.sh"
  says "that refusal says $s.sh runs code it is handed" "a heredoc that expands it"
done
for s in cd-echo cd-sub cd-printf cd-colon cd-var cd-py cd-dash cd-assign cd-digit; do
  run_bash "cd $T/ip && bash $s-crude.sh msg.json"
  refused "the same heredoc in a script the reader can only cut crudely: $s-crude.sh"
  says "that refusal says $s-crude.sh could not be followed" "could not be read as commands to see what a heredoc expands its arguments into"
done
crude_doc cd-pipe 'cat <<EOF | ./helper.sh' 'p="$1"' 'EOF'
run_bash "cd $T/ip && bash cd-pipe.sh msg.json"
refused "a heredoc that expands what the script is handed, piped into a script that runs it, as written"
run_bash "cd $T/ip && bash cd-pipe-crude.sh msg.json"
refused "the same heredoc and pipe in a script the reader can only cut crudely"
printf '%s\n' '#!/bin/bash' 'cat <<E"O"F' 'give one file' 'EOF' 'grep -c chat "$1"' "echo 'never closed" > "$T/ip/cc-part.sh"
printf '%s\n' '#!/bin/bash' 'grep -c chat "$1"' "echo 'never closed" > "$T/ip/cc-reads.sh"
printf '%s\n' '#!/bin/bash' "cat <<'EOF'" 'give one file' 'EOF' 'grep -c chat "$1"' "echo 'never closed" > "$T/ip/cc-quoted.sh"
printf '%s\n' '#!/bin/bash' 'cat <<\EOF' 'give one file' 'EOF' 'grep -c chat "$1"' "echo 'never closed" > "$T/ip/cc-escaped.sh"
printf '%s\n' '#!/bin/bash' 'cat <<EOF' 'made in $HOME' 'EOF' 'grep -c chat msg.json' "echo 'never closed" > "$T/ip/cc-no-args.sh"
printf '%s\n' '#!/bin/bash' 'grep -c chat <<< "$1"' "echo 'never closed" > "$T/ip/cc-here-string.sh"
for s in cc-reads cc-quoted cc-escaped cc-part cc-no-args cc-here-string; do
  run_bash "cd $T/ip && bash $s.sh msg.json"
  allowed "a crudely cut script with no heredoc that can expand its arguments is still read as before: $s.sh"
done
printf '%s\n' '#!/bin/bash' "python3 -c 'import json, sys; print(len(json.load(open(sys.argv[1]))))' \"\$1\"" \
  "node -e 'console.log(require(\"fs\").readFileSync(process.argv[1], \"utf8\").length)' \"\$1\"" \
  "node -e 'require(\"fs\").writeFileSync(process.argv[1] + \".bak\", \"1\")' \"\$1\"" \
  "bash -c 'echo \"\$0\"' \"\$1\"" > "$T/ip/reads-inline.sh"
cat > "$T/ip/writes-doc.sh" <<'SH'
#!/bin/bash
python3 - "$1" "$1.kept" <<'PY'
import os, stat, sys, tempfile
src, dst = sys.argv[1], sys.argv[2]
if stat.S_ISREG(os.lstat(src).st_mode):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dst))
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        out.write(open(src, encoding="utf-8").read())
    os.replace(tmp, dst)
    os.makedirs(os.path.join(os.path.dirname(dst), "kept"), exist_ok=True)
PY
SH
cat > "$T/ip/env-literal.sh" <<'SH'
#!/bin/bash
SHARED='
import datetime as _dt, os as _os
LIMIT = int(_os.environ.get("LIMIT") or 10)
def old(path):
    return _os.stat(path).st_mtime < LIMIT
'
CODE="$SHARED" python3 - "$1" <<'PY'
import os, sys
exec(os.environ["CODE"])
print(old(sys.argv[1]))
PY
SH
printf '%s\n' '#!/bin/bash' 'cat "$1" | grep -c chat' 'cat "$1" | tr a b | wc -l' 'jq -r .text "$1" | head -1 | cut -c1-20' \
  > "$T/ip/pipe-reads.sh"
for reads in reads-inline.sh writes-doc.sh env-literal.sh pipe-reads.sh; do
  run_bash "cd $T/ip && bash $reads msg.json"
  allowed "a shell script whose inline or piped code cannot act on what it is handed: $reads"
done
printf '%s\n' '#!/bin/bash' 'cfg="$1"' 'source "$cfg"' > "$T/ds/load.sh"
printf '%s\n' '#!/bin/bash' 'exec bash "$@"' > "$T/ds/run-it.sh"
run_bash "source $T/ds/hook.conf"
refused "a sourced file that posts"
run_bash "bash $T/ds/load.sh $T/ds/hook.conf"
refused "a shell script that sources the file it is handed, which posts"
run_bash "bash $T/ds/run-it.sh $T/ds/hook.conf"
refused "a shell script that runs the file it is handed, which posts"

echo
sdg_harness_result
