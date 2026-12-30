#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/count-script-notice.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/count-script-notice.XXXXXX")" || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
out=""; rc=0
yes() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; echo "  output: ${out:0:1500}"; }
says() { if [[ "$out" == *"$2"* ]]; then yes; else no "$1"; fi; }
quiet() { if [ "$rc" -eq 0 ] && [ -z "$out" ]; then yes; else no "$1 (exit $rc)"; fi; }
exits() { if [ "$rc" -eq "$2" ]; then yes; else no "$1 (exit $rc)"; fi; }

READER_LINE="transcript_records.read(days="
COMMAND_LINE="transcript_records.py paths --days"

cat > "$WORK/payload.py" <<'PY'
import json, sys
kind, path = sys.argv[1], sys.argv[2]
if kind == "write":
    given = {"file_path": path, "content": open(path).read()}
elif kind == "edit":
    given = {"file_path": path, "old_string": "x", "new_string": sys.argv[3]}
elif kind == "multi":
    given = {"file_path": path, "edits": [{"old_string": "x", "new_string": t} for t in sys.argv[3:]]}
else:
    given = {"command": open(path).read()}
name = {"write": "Write", "edit": "Edit", "multi": "MultiEdit", "bash": "Bash"}[kind]
print(json.dumps({"session_id": "s", "transcript_path": "/invented/.claude/projects/-x/s.jsonl", "cwd": "/invented",
                  "hook_event_name": "PostToolUse", "tool_name": name, "tool_input": given, "tool_response": {"stdout": ""}}))
PY

tell() { out="$(python3 -I "$WORK/payload.py" "$@" | bash "$HOOK" 2>&1)"; rc=$?; }
wrote() { cat > "$WORK/$1"; tell write "$WORK/$1"; }
ran() { cat > "$WORK/command.txt"; tell bash "$WORK/command.txt"; }

wrote glob.py <<'PY'
import glob, os
paths = glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))
print(len(paths))
PY
exits "python, glob over every project: goes ahead" 0
says "python, glob over every project: names the shared reader's line" "$READER_LINE"
says "and the command for any other language" "$COMMAND_LINE"
says "and the line of the script" "line 2"
says "and hands it to the session after the call" '"hookEventName": "PostToolUse"'
if [[ "$out" == *systemMessage* ]]; then no "it is said to the session alone"; else yes; fi

wrote pathlib.py <<'PY'
from pathlib import Path
root = Path.home() / ".claude" / "projects"
for f in root.rglob("*.jsonl"):
    print(f.stat().st_size)
PY
says "python, a path built in pieces and listed by a variable" "$READER_LINE"

wrote walk.py <<'PY'
import argparse, os
ap = argparse.ArgumentParser()
ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
a = ap.parse_args()
for folder, _, names in os.walk(a.root):
    print(folder, len(names))
PY
says "python, a folder that is an option's default" "$READER_LINE"

wrote count.ts <<'TS'
import { readdirSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
const root = join(homedir(), '.claude', 'projects')
for (const p of readdirSync(root)) console.log(p.endsWith('.jsonl'))
TS
says "typescript that reads the folder" "$COMMAND_LINE"

wrote count.sh <<'SH'
#!/bin/bash
ROOT="$HOME/.claude/projects"
find "$ROOT" -name '*.jsonl' -mtime -30 | wc -l
SH
says "a shell script that lists it by a variable" "$COMMAND_LINE"

ran <<'CMD'
cat > /invented/tally.py <<'EOF'
import os
print(sum(len(f) for _, _, f in os.walk(os.path.expanduser("~/.claude/projects"))))
EOF
python3 /invented/tally.py
CMD
says "a script written by a heredoc" "$READER_LINE"
says "and which file it is" "/invented/tally.py"

ran <<'CMD'
cat <<'EOF' > /invented/tally.sh
find ~/.claude/projects -name '*.jsonl' | wc -l
EOF
CMD
says "a heredoc whose file is named after its marker" "$COMMAND_LINE"

ran <<'CMD'
cd /invented && python3 - <<'PY'
import glob, os
print(len(glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))))
PY
CMD
says "a script fed straight to python3" "$READER_LINE"

wrote reader.py <<'PY'
import os, sys
sys.path.insert(0, os.path.expanduser("~/.claude/hooks/lib"))
import transcript_records
root = os.path.expanduser("~/.claude/projects")
print(len(transcript_records.read(root=root, days=30).paths()))
PY
quiet "a count that takes its files from the reader is told nothing"

wrote reader-command.sh <<'SH'
python3 ~/.claude/hooks/lib/transcript_records.py paths --root ~/.claude/projects --days 30 | wc -l
ls ~/.claude/projects | tail -1
SH
quiet "nor one that uses its command"

wrote one-session.py <<'PY'
import glob, os, sys
session = sys.argv[1]
print(glob.glob(os.path.expanduser("~/.claude/projects/*/" + session + "/subagents/*.jsonl")))
PY
quiet "a script that looks at one session is told nothing"

wrote named-only.py <<'PY'
import os
print(os.path.expanduser("~/.claude/projects"), os.listdir("/invented"))
PY
quiet "a script that names the folder and lists another is told nothing"

wrote comment.sh <<'SH'
# find ~/.claude/projects would list every session
echo done
SH
quiet "a listing in a comment is told nothing"

wrote deep.ts <<'TS'
import { globSync } from 'node:fs'
console.log(globSync(process.env.HOME + '/.claude/projects/**/*.jsonl').length)
TS
says "typescript, a glob over every folder, whose stars look like a comment" "$COMMAND_LINE"

wrote pattern.ts <<'TS'
import { globSync } from 'node:fs'
const pattern = '*/*.jsonl'
const root = process.env.HOME + '/.claude/projects'
console.log(globSync(pattern, { cwd: root }).length)
/* the end */
TS
says "typescript, a pattern whose stars open no comment before a later one closes" "$COMMAND_LINE"

wrote template.ts <<'TS'
import { globSync } from 'node:fs'
console.log(globSync(`${process.env.HOME}/.claude/projects/**/*.jsonl`).length)
TS
says "typescript, the same glob in a template" "$COMMAND_LINE"

wrote comment.ts <<'TS'
import { readdirSync } from 'node:fs'
// it doesn't read '.claude/projects', whose files are .jsonl
/* nor '.claude/projects' here */
console.log(readdirSync('/invented'))
TS
quiet "typescript that names the folder only in comments is told nothing"

wrote helper.py <<'PY'
import os
ROOT = os.path.expanduser("~/.claude/projects")
def walk(root):
    for folder, _, names in os.walk(root):
        yield from (os.path.join(folder, n) for n in names)
print(len(list(walk(ROOT))))
PY
says "python, a helper named like the call it wraps" "$READER_LINE"
says "and the line is the real listing's" "line 4"

wrote helper-glob.py <<'PY'
from pathlib import Path
def rglob(root):
    return list(root.rglob("*.jsonl"))
print(len(rglob(Path.home() / ".claude" / "projects")))
PY
says "python, a helper named rglob" "$READER_LINE"

wrote suffix.py <<'PY'
import glob, os
SUFFIX = ".jsonl"
print(len(glob.glob(os.path.expanduser(f"~/.claude/projects/*/*{SUFFIX}"))))
PY
says "python, stars over every session with an ending this cannot spell" "$READER_LINE"

wrote pattern.py <<'PY'
import glob, os
ROOT = os.path.expanduser("~/.claude/projects")
PATTERN = "*/*.jsonl"
print(len(glob.glob(os.path.join(ROOT, PATTERN))))
PY
says "python, a pattern kept in a name of its own" "$READER_LINE"

wrote pattern-handed-in.py <<'PY'
from pathlib import Path
def every(root, pattern):
    return list(root.rglob(pattern))
print(len(every(Path.home() / ".claude" / "projects", "*.jsonl")))
PY
says "python, a pattern handed to a helper" "$READER_LINE"

wrote pattern-loop.py <<'PY'
import glob, os
ROOT = os.path.expanduser("~/.claude/projects")
for pat in ("*/*.jsonl", "*/*/subagents/*.jsonl"):
    print(len(glob.glob(os.path.join(ROOT, pat))))
PY
says "python, patterns looped over" "$READER_LINE"

wrote pattern-comprehension.py <<'PY'
import glob, os
ROOT = os.path.expanduser("~/.claude/projects")
PATTERNS = [("own", "*/*.jsonl"), ("agents", "*/*/subagents/*.jsonl")]
print({kind: len(glob.glob(os.path.join(ROOT, pat))) for kind, pat in PATTERNS})
PY
says "python, pairs looped over in a comprehension" "$READER_LINE"

wrote pattern-dict.py <<'PY'
import glob, os
ROOT = os.path.expanduser("~/.claude/projects")
PATTERNS = {"own": "*/*.jsonl", "agents": "*/*/subagents/*.jsonl"}
for kind, pat in PATTERNS.items():
    print(kind, len(glob.glob(os.path.join(ROOT, pat))))
PY
says "python, patterns kept in a table and looped over" "$READER_LINE"

wrote pattern-picked.py <<'PY'
import glob, os
ROOT = os.path.expanduser("~/.claude/projects")
PATTERNS = {"own": "*/*.jsonl"}
print(len(glob.glob(os.path.join(ROOT, PATTERNS["own"]))))
PY
says "python, a pattern picked from a table" "$READER_LINE"

for filled in '"%s/*/*.jsonl" % ROOT' '"{}/*/*.jsonl".format(ROOT)' '"%s/%s" % (ROOT, "*/*.jsonl")'; do
  wrote pattern-filled.py <<< "import glob, os
ROOT = os.path.expanduser('~/.claude/projects')
print(len(glob.glob($filled)))"
  says "python, the folder filled into a pattern by $filled" "$READER_LINE"
done
wrote pattern-filled-one.py <<'PY'
import glob, os, sys
ROOT = os.path.expanduser("~/.claude/projects")
print(glob.glob("%s/*/%s.jsonl" % (ROOT, sys.argv[1])))
PY
quiet "python, one session's id filled into a pattern is told nothing"

wrote pattern-session.py <<'PY'
import glob, os
ROOT = os.path.expanduser("~/.claude/projects")
SESSION = "11111111-1111-4111-8111-111111111111"
for part in (SESSION + ".jsonl", SESSION + "/subagents/*.jsonl"):
    print(glob.glob(os.path.join(ROOT, "*", part)))
PY
quiet "python, one session's id kept in a name is told nothing"

wrote pattern-const.ts <<'TS'
import { globSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
const PATTERN = '*/*.jsonl'
console.log(globSync(join(homedir(), '.claude', 'projects', PATTERN)).length)
TS
says "typescript, a pattern kept in a name of its own" "$COMMAND_LINE"

wrote pattern-loop.ts <<'TS'
import { globSync } from 'node:fs'
import { homedir } from 'node:os'
for (const pat of ['*/*.jsonl', '*/*/subagents/*.jsonl']) console.log(globSync(`${homedir()}/.claude/projects/${pat}`).length)
TS
says "typescript, patterns looped over" "$COMMAND_LINE"

wrote pattern.sh <<'SH'
PATTERN='*/*.jsonl'
ls ~/.claude/projects/$PATTERN | wc -l
SH
says "a shell script with its pattern in a name of its own" "$COMMAND_LINE"

wrote pattern-loop.sh <<'SH'
for pat in '*/*.jsonl' '*/*/subagents/*.jsonl'; do
  ls ~/.claude/projects/$pat | wc -l
done
SH
says "a shell script that loops over patterns" "$COMMAND_LINE"

for grep_call in "grep -n -r invented" "grep -l -R invented" "grep --recursive invented" "grep --dereference-recursive -c invented" "grep -A3 -rn invented"; do
  wrote search.sh <<< "$grep_call ~/.claude/projects | wc -l"
  says "a shell script with $grep_call" "$COMMAND_LINE"
done
wrote search.sh <<< "grep -rlE 'one|two' ~/.claude/projects | wc -l"
says "a shell script whose search holds a bar in quotes" "$COMMAND_LINE"
wrote search.sh <<'SH'
find \
  ~/.claude/projects -name '*.jsonl' | wc -l
SH
says "a shell script whose command goes on over two lines" "$COMMAND_LINE"
wrote search.sh <<'SH'
for sid in "$@"; do
  sid="${sid%.jsonl}"
  ls ~/.claude/projects/*/"$sid".jsonl
done
SH
quiet "a shell script that looks up the sessions it is given is told nothing"
wrote search.sh <<< "grep -c invented ~/.claude/projects | sort -r"
quiet "a grep of no folder beside a sort -r is told nothing"

wrote session-prefix.py <<'PY'
import glob, os, sys
print(glob.glob(os.path.expanduser(f"~/.claude/projects/*/{sys.argv[1]}*.jsonl")))
PY
quiet "python, the start of one session's id is told nothing"

wrote session-anywhere.py <<'PY'
import glob, os, sys
print(glob.glob(os.path.expanduser(f"~/.claude/projects/**/{sys.argv[1]}/subagents/*.jsonl"), recursive=True))
PY
quiet "python, one session's folder at any depth is told nothing"

wrote one-agent.py <<'PY'
import glob, os, sys
print(glob.glob(os.path.expanduser(f"~/.claude/projects/*/*/subagents/agent-{sys.argv[1]}*.jsonl")))
PY
quiet "python, one agent's record in any session is told nothing"

wrote one-session.sh <<'SH'
SID="$1"
find "$HOME/.claude/projects/-Users-x-proj/$SID" -name '*.jsonl'
ls ~/.claude/projects/-Users-x-proj/11111111-1111-4111-8111-111111111111/subagents
SH
quiet "a shell script that looks at one session is told nothing"

wrote every-project.sh <<'SH'
ENDING=jsonl
ls ~/.claude/projects/*/*."$ENDING" | wc -l
SH
says "a shell script whose stars span every session" "$COMMAND_LINE"

wrote one-session.ts <<'TS'
import { readdirSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
const [project, session] = process.argv.slice(2)
const agents = join(homedir(), '.claude', 'projects', project, session, 'subagents')
const same = `${homedir()}/.claude/projects/${project}/${session}/subagents`
console.log(readdirSync(agents).concat(readdirSync(same)).filter((n) => n.endsWith('.jsonl')))
TS
quiet "typescript that looks at one session is told nothing"

wrote callback.ts <<'TS'
import { glob } from 'node:fs'
const done = (err: unknown, files: string[]) => console.log(files.length)
glob(process.env.HOME + '/.claude/projects/*/*.jsonl', done)
TS
says "typescript, a listing handed something after the path" "$COMMAND_LINE"

ran <<'CMD'
tee /invented/tally.py <<'EOF' > /dev/null
import glob, os
print(len(glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))))
EOF
CMD
says "a script written by tee" "/invented/tally.py"

ran <<'CMD'
cat <<'EOF' 2>/dev/null > /invented/second.py
import glob, os
print(len(glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))))
EOF
CMD
says "a script written by the second redirect of its line" "/invented/second.py"

ran <<'CMD'
python3 /invented/other.py && cat > /invented/notes.txt <<'EOF'
It lists ~/.claude/projects for every session.
EOF
CMD
quiet "a page of words beside a command that runs python is no script"

wrote notes.md <<'MD'
Run find ~/.claude/projects -name '*.jsonl' to see them all.
MD
quiet "a page of words is no script"

wrote other.py <<'PY'
import os
print(os.listdir(os.path.expanduser("~/projects")))
PY
quiet "another projects folder is told nothing"

ran <<'CMD'
ls ~/.claude/projects | tail -3
CMD
quiet "a listing typed at the prompt is no script"

ran <<'CMD'
git commit -F - <<'EOF'
Count the records under ~/.claude/projects with find ~/.claude/projects
EOF
CMD
quiet "a commit message that names the folder is no script"

cat > "$WORK/kept.py" <<'PY'
import glob, os
DAYS = 30
paths = glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))
print(len(paths), DAYS)
PY
tell edit "$WORK/kept.py" "DAYS = 30"
quiet "an edit elsewhere in a script that lists the folder says nothing again"
tell edit "$WORK/kept.py" 'paths = glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))'
says "an edit that writes the listing line is met" "$READER_LINE"
tell multi "$WORK/kept.py" "DAYS = 30" 'paths = glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl"))'
says "and so is one of several edits" "$READER_LINE"

wrote broken.py <<'PY'
import glob
paths = glob.glob("~/.claude/projects/*/*.jsonl"
print(len(paths)
PY
exits "a script it cannot read goes ahead" 0
says "a script it cannot read is said to be unread" "COULD NOT BE READ"
says "and the reader is named all the same" "$READER_LINE"
wrote broken-other.py <<'PY'
print("nothing about sessions"
PY
quiet "a script it cannot read that never names the folder is told nothing"

mkdir -p "$WORK/counted"
printf '#!/bin/sh\necho started >> "%s"\nexit 1\n' "$WORK/started" > "$WORK/counted/python3"
chmod +x "$WORK/counted/python3"
printf 'git status\n' > "$WORK/command.txt"
python3 -I "$WORK/payload.py" bash "$WORK/command.txt" > "$WORK/ordinary.json"
out="$(PATH="$WORK/counted:$PATH" bash "$HOOK" < "$WORK/ordinary.json" 2>&1)"; rc=$?
quiet "an ordinary command, in a session whose own transcript is under the folder, is told nothing"
if [ -e "$WORK/started" ]; then no "and starts no python"; else yes; fi

out="$(printf 'not json, naming .claude and projects' | bash "$HOOK" 2>&1)"; rc=$?
quiet "a call it cannot read: nothing to say"

mkdir -p "$WORK/bin"
for tool in bash cat sed grep tr dirname; do ln -s "$(command -v "$tool")" "$WORK/bin/$tool"; done
python3 -I "$WORK/payload.py" write "$WORK/glob.py" > "$WORK/given.json"
out="$(PATH="$WORK/bin" "$WORK/bin/bash" "$HOOK" < "$WORK/given.json" 2>/dev/null)"; rc=$?
exits "without python3: goes ahead" 0
says "without python3: says it did not run" "COUNT SCRIPT CHECK DID NOT RUN"

mkdir -p "$WORK/alone"; cp "$HOOK" "$WORK/alone/"
out="$(bash "$WORK/alone/count-script-notice.sh" < "$WORK/given.json" 2>/dev/null)"; rc=$?
exits "without its libraries: goes ahead" 0
says "without its libraries: says it did not run, and which one is missing" "COUNT SCRIPT CHECK DID NOT RUN: lib/count_scripts.py is missing"
says "without its libraries: names the reader where it is" " ~/.claude/hooks/lib/transcript_records.py "
says "without its libraries: and the folder where it is" " ~/.claude/projects."

. "$DIR/lib/settings-file.sh"
wired="$(python3 -I - "$(hook_settings_file "$DIR/..")" <<'PY'
import json, sys
groups = json.load(open(sys.argv[1]))["hooks"]["PostToolUse"]
print(" ".join(sorted(g["matcher"] for g in groups for h in g["hooks"] if h["command"].endswith("/count-script-notice.sh"))))
PY
)"
out="$wired"
if [ "$wired" = "Bash Edit|Write|MultiEdit" ]; then yes; else no "it is registered after a write and after a command"; fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
