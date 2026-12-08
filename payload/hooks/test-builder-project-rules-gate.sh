#!/usr/bin/env bash
# Tests for builder-project-rules-gate.sh (claude-config#3389).
#
# The builder agent type does not load the project's own CLAUDE.md, and Dan chose on 2026-11-25
# ("3.36.1 Add a guard (Recommended)") that a check holds a builder's first edit until it has read
# that file. What this holds the gate to:
#   1. the builder type is held: the main session passes in silence, and so does every other agent
#      type whose call the gate can read;
#   2. a builder is held until its OWN transcript shows a read of the project's file that returned,
#      and the refusal names that file and the Read tool, for each of the four edit tools;
#   3. which file: CLAUDE.md at the root of the edited file's checkout, AGENTS.md where there is no
#      CLAUDE.md, the worktree's own copy in a worktree, nothing where the project has neither or
#      the edit is outside any repository;
#   4. it refuses, naming the file, when it cannot tell whether the file was read, and never
#      passes in silence on something it could not read;
#   5. it is registered for the four edit tools, failing closed;
#   6. a file in the folder the hook is started in, named like a module the gate or a library it
#      calls imports, neither runs inside the gate nor changes a verdict, and a gate that cannot
#      leave that folder holds;
#   7. with no python3, or one that prints no verdict, an agent's edit is held and never passed.
# Every path here is a fixture under a temp folder.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/builder-project-rules-gate.sh"
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
if [ ! -f "$HOOK" ]; then
  echo "test-builder-project-rules-gate: there is no builder-project-rules-gate.sh beside this suite at $DIR." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs builder-project-rules-gate.sh beside it"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

_tmp="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${_tmp%/}/builder-rules-gate.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
# One check below takes the search permission from a folder here; a run stopped in that moment
# gives it back before the folder is removed.
trap 'chmod 700 "$WORK/lock" 2>/dev/null; rm -rf "$WORK"' EXIT

# The projects. A .git folder marks a checkout and a .git file a worktree; the gate reads neither.
P="$WORK/proj"; W="$WORK/proj/.claude/worktrees/wt"; A="$WORK/agentsmd"; BOTH="$WORK/both"; NONE="$WORK/neither"; OUT="$WORK/outside"
mkdir -p "$P/.git" "$P/src" "$W/src" "$A/.git" "$BOTH/.git" "$NONE/.git" "$OUT/notes"
printf 'gitdir: elsewhere\n' > "$W/.git"
printf '# project rules\n' > "$P/CLAUDE.md"; printf '# worktree rules\n' > "$W/CLAUDE.md"
printf '# agents rules\n' > "$A/AGENTS.md"
printf '# rules\n' > "$BOTH/CLAUDE.md"; printf '# agents\n' > "$BOTH/AGENTS.md"
ln -s "$P" "$WORK/link"

# A transcript: each argument is "<tool>|<path or command>|<ok, error, pending>".
transcript(){   # $1 = file  $2.. = entries
  local f="$1"; shift
  python3 -I - "$f" "$@" <<'PY'
import json, sys
out = open(sys.argv[1], "w")
for n, entry in enumerate(sys.argv[2:]):
    tool, what, result = entry.split("|")
    key = "command" if tool == "Bash" else "file_path"
    out.write(json.dumps({"type": "assistant", "message": {"content": [
        {"type": "tool_use", "id": "t%d" % n, "name": tool, "input": {key: what}}]}}) + "\n")
    if result != "pending":
        out.write(json.dumps({"type": "user", "message": {"content": [
            {"type": "tool_result", "tool_use_id": "t%d" % n, "is_error": result == "error", "content": "text"}]}}) + "\n")
PY
}
# A hook payload: key=value pairs; tool_input keys are written as in.<key>.
payload(){
  python3 -I - "$@" <<'PY'
import json, sys
d = {"hook_event_name": "PreToolUse", "tool_input": {}}
for pair in sys.argv[1:]:
    k, v = pair.split("=", 1)
    if k.startswith("in."):
        d["tool_input"][k[3:]] = v
    else:
        d[k] = v
print(json.dumps(d))
PY
}
# RUN_IN names a folder to start the hook in, and RUN_PATH a folder that is the hook's whole PATH.
RUN_IN=""; RUN_PATH=""
run(){   # $1 = payload -> sets RC, ERR (stderr), SAID (stdout)
  if [ -n "$RUN_PATH" ]; then
    SAID="$(printf '%s' "$1" | PATH="$RUN_PATH" "$RUN_PATH/bash" "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  elif [ -n "$RUN_IN" ]; then
    # PYTHONSAFEPATH would keep that folder off the import path whatever the hook does, so it is
    # taken out: the hook is measured as it runs where nothing has set it.
    SAID="$(cd "$RUN_IN" && printf '%s' "$1" | env -u PYTHONSAFEPATH bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  else
    SAID="$(printf '%s' "$1" | bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  fi
  ERR="$(cat "$WORK/err.txt")"
}
passes_silently(){   # $1 = name  $2 = payload
  run "$2"
  if [ "$RC" -eq 0 ] && [ -z "$ERR" ] && [ -z "$SAID" ]; then ok; else bad "$1 (exit $RC, said: $SAID $ERR)"; fi
}
held(){   # $1 = name  $2 = payload  $3.. = words the refusal must hold
  local name="$1" w; run "$2"; shift 2
  if [ "$RC" -ne 2 ]; then bad "$name (exit $RC, not a refusal; said: $SAID $ERR)"; return; fi
  for w in "$@"; do
    case "$ERR" in *"$w"*) ;; *) bad "$name (the refusal lacks '$w': $ERR)"; return ;; esac
  done
  ok
}
T="$WORK/t"; mkdir -p "$T"
builder(){   # $1 = transcript  $2.. = more pairs -> a builder's Edit payload
  local t="$1"; shift
  payload tool_name=Edit agent_id=a1 agent_type=builder "agent_transcript_path=$t" "transcript_path=$WORK/parent.jsonl" "cwd=$P" "$@"
}

# ---------------------------------------------------------------- 1. who is held
transcript "$T/none.jsonl" "Read|$P/src/other.txt|ok"
passes_silently "the main session passes in silence" "$(payload tool_name=Edit "in.file_path=$P/src/x.sh" "transcript_path=$T/none.jsonl" "cwd=$P")"
passes_silently "a general purpose agent that has read nothing passes in silence" \
  "$(payload tool_name=Edit agent_id=a1 agent_type=general-purpose "agent_transcript_path=$T/none.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
passes_silently "so does a plan agent" \
  "$(payload tool_name=Write agent_id=a1 agent_type=plan-redteam "agent_transcript_path=$T/none.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
held "a builder that has not read the project's file is held, and told which file and how" \
  "$(builder "$T/none.jsonl" "in.file_path=$P/src/x.sh")" "$P/CLAUDE.md" "Read tool" "builder agent type"
# The type from the record beside the transcript, where the payload carries no agent_type.
cp "$T/none.jsonl" "$T/agent-m1.jsonl"; printf '{"agentType": "builder"}\n' > "$T/agent-m1.meta.json"
held "a builder known only from the record beside its transcript is held too" \
  "$(payload tool_name=Edit agent_id=m1 "agent_transcript_path=$T/agent-m1.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md"
cp "$T/none.jsonl" "$T/agent-m2.jsonl"; printf '{"agentType": "general-purpose"}\n' > "$T/agent-m2.meta.json"
passes_silently "another type known only from that record passes in silence" \
  "$(payload tool_name=Edit agent_id=m2 "agent_transcript_path=$T/agent-m2.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
cp "$T/none.jsonl" "$T/agent-m3.jsonl"
run "$(payload tool_name=Edit agent_id=m3 "agent_transcript_path=$T/agent-m3.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
if [ "$RC" -eq 0 ] && [[ "$SAID" == *systemMessage* ]] && [[ "$SAID" == *"DID NOT RUN"* ]] && [[ "$SAID" == *"agent type"* ]]; then ok
else bad "an agent whose type neither source gives is let through SAYING SO (exit $RC, said: $SAID $ERR)"; fi
# A session started as the type has no agent_id, and its own transcript is transcript_path.
held "a session started as the builder type is held on its own transcript" \
  "$(payload tool_name=Edit agent_type=builder "transcript_path=$T/none.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md"
passes_silently "a builder's call of a tool that is not an edit is not this gate's" \
  "$(payload tool_name=Read agent_id=a1 agent_type=builder "agent_transcript_path=$T/none.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"

# ---------------------------------------------------------------- 2. what counts as read
transcript "$T/read.jsonl" "Read|$P/src/other.txt|ok" "Read|$P/CLAUDE.md|ok"
passes_silently "a builder that has read the project's file edits" "$(builder "$T/read.jsonl" "in.file_path=$P/src/x.sh")"
passes_silently "and writes a new file in a folder that does not exist yet" \
  "$(payload tool_name=Write agent_id=a1 agent_type=builder "agent_transcript_path=$T/read.jsonl" "in.file_path=$P/new/deeper/x.sh" "cwd=$P")"
transcript "$T/error.jsonl" "Read|$P/CLAUDE.md|error"
held "a read that returned an error is not a read" "$(builder "$T/error.jsonl" "in.file_path=$P/src/x.sh")" "$P/CLAUDE.md"
transcript "$T/pending.jsonl" "Read|$P/CLAUDE.md|pending"
held "a read whose result is not in the transcript yet is not a read yet" "$(builder "$T/pending.jsonl" "in.file_path=$P/src/x.sh")" "$P/CLAUDE.md" "same message"
transcript "$T/shell.jsonl" "Bash|cat $P/CLAUDE.md|ok"
held "a read through the shell does not count" "$(builder "$T/shell.jsonl" "in.file_path=$P/src/x.sh")" "$P/CLAUDE.md"
transcript "$T/link.jsonl" "Read|$WORK/link/CLAUDE.md|ok"
passes_silently "a read of the same file by another path to it counts" "$(builder "$T/link.jsonl" "in.file_path=$P/src/x.sh")"
held "a new file in a new folder is held like any other edit" \
  "$(payload tool_name=Write agent_id=a1 agent_type=builder "agent_transcript_path=$T/none.jsonl" "in.file_path=$P/new/deeper/x.sh" "cwd=$P")" "$P/CLAUDE.md"
held "a notebook edit is held" \
  "$(payload tool_name=NotebookEdit agent_id=a1 agent_type=builder "agent_transcript_path=$T/none.jsonl" "in.notebook_path=$P/src/n.ipynb" "cwd=$P")" "$P/CLAUDE.md"
# A row for each tool the gate is registered for: held before the read, through after it.
for tool in Edit Write MultiEdit NotebookEdit; do
  key=in.file_path; [ "$tool" = NotebookEdit ] && key=in.notebook_path
  held "a builder's $tool is held before it has read the project's file, and the refusal names that tool" \
    "$(payload "tool_name=$tool" agent_id=a1 agent_type=builder "agent_transcript_path=$T/none.jsonl" "$key=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md" "this $tool call"
  passes_silently "a builder's $tool goes through once it has read the file" \
    "$(payload "tool_name=$tool" agent_id=a1 agent_type=builder "agent_transcript_path=$T/read.jsonl" "$key=$P/src/x.sh" "cwd=$P")"
done
held "a file named by a relative path is read against the payload's folder" \
  "$(builder "$T/none.jsonl" "in.file_path=src/x.sh")" "$P/CLAUDE.md"
# The transcript derived from the parent's, where the payload names none.
mkdir -p "$WORK/parent/subagents"; cp "$T/read.jsonl" "$WORK/parent/subagents/agent-d1.jsonl"
passes_silently "the agent's own transcript is found beside the parent's when the payload names none" \
  "$(payload tool_name=Edit agent_id=d1 agent_type=builder "transcript_path=$WORK/parent.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
# The parent's transcript is never the one read: a read recorded there is not this agent's.
cp "$T/read.jsonl" "$WORK/parent.jsonl"
held "a read in the PARENT's transcript is not this agent's read" "$(builder "$T/none.jsonl" "in.file_path=$P/src/x.sh")" "$P/CLAUDE.md"
# Nor does the parent's stand in where the agent's own is missing: none lies beside it for a9.
held "a builder whose own transcript is missing is not judged on the parent's" \
  "$(payload tool_name=Edit agent_id=a9 agent_type=builder "transcript_path=$WORK/parent.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md" "could not tell"

# ---------------------------------------------------------------- 3. which file
held "in a worktree the file is the worktree's own copy, and the main checkout's does not stand in" \
  "$(builder "$T/read.jsonl" "in.file_path=$W/src/x.sh")" "$W/CLAUDE.md"
transcript "$T/wt.jsonl" "Read|$W/CLAUDE.md|ok"
passes_silently "and reading the worktree's copy lets the edit through" "$(builder "$T/wt.jsonl" "in.file_path=$W/src/x.sh")"
held "a project with only AGENTS.md is held to that file" "$(builder "$T/none.jsonl" "in.file_path=$A/x.sh")" "$A/AGENTS.md"
transcript "$T/agents.jsonl" "Read|$A/AGENTS.md|ok" "Read|$BOTH/AGENTS.md|ok"
passes_silently "and reading it lets the edit through" "$(builder "$T/agents.jsonl" "in.file_path=$A/x.sh")"
held "a project with both is held to CLAUDE.md, and AGENTS.md does not stand in" "$(builder "$T/agents.jsonl" "in.file_path=$BOTH/x.sh")" "$BOTH/CLAUDE.md"
passes_silently "a project with neither file passes" "$(builder "$T/none.jsonl" "in.file_path=$NONE/x.sh")"
passes_silently "an edit outside any repository passes" "$(builder "$T/none.jsonl" "in.file_path=$OUT/notes/pr-body.md")"

# ---------------------------------------------------------------- 4. it refuses what it cannot tell
held "a builder whose transcript cannot be found is refused, naming the file" \
  "$(payload tool_name=Edit agent_id=a9 agent_type=builder "agent_transcript_path=$T/no-such.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md" "could not tell"
held "a builder's edit naming no file is refused" \
  "$(payload tool_name=Edit agent_id=a1 agent_type=builder "agent_transcript_path=$T/read.jsonl" "cwd=$P")" "could not tell"
# The gate in a folder holding every library it sources and NOT its transcript reader, which is
# loaded by path and so is installed only when named (lib/install-hook-libs.py).
mkdir -p "$WORK/nolib/lib"; cp "$HOOK" "$WORK/nolib/"
python3 -I -B "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORK/nolib/lib" hook-notice.sh push-scope.sh > "$WORK/install.txt" 2>&1 \
  && [ ! -e "$WORK/nolib/lib/agent-overrides.py" ] && ok || bad "(setup) the gate's sourced libraries were installed without its transcript reader: $(cat "$WORK/install.txt")"
SAID="$(builder "$T/read.jsonl" "in.file_path=$P/src/x.sh" | bash "$WORK/nolib/builder-project-rules-gate.sh" 2> "$WORK/err.txt")"; RC=$?
if [ "$RC" -eq 2 ] && grep -q "could not tell" "$WORK/err.txt" && grep -qF "$P/CLAUDE.md" "$WORK/err.txt"; then ok
else bad "with its transcript reader missing a builder is refused, never passed (exit $RC: $(cat "$WORK/err.txt"))"; fi
# A payload it cannot parse, whose text names an agent: it cannot know that no builder is calling,
# so it refuses, naming the payload as the reason. Cut short, inside a list, and not JSON at all.
whole="$(builder "$T/none.jsonl" "in.file_path=$P/src/x.sh")"
held "a builder's payload cut short is refused, naming the payload" "${whole%?}" "payload"
held "a payload that is a list is refused, naming the payload" "[$whole]" "payload"
held "text that is not JSON but names an agent is refused, naming the payload" 'not json at all "agent_id" "agent_type"' "payload"
# The main session's payload names no agent, so one cut short still passes at the first line.
main_call="$(payload tool_name=Edit "in.file_path=$P/src/x.sh" "transcript_path=$T/none.jsonl" "cwd=$P")"
passes_silently "a payload cut short that names no agent passes, as the main session's does" "${main_call%?}"
passes_silently "an empty payload passes" ""
# The gate leaves no bytecode cache beside the reader it loads.
if [ ! -e "$DIR/lib/__pycache__/agent-overrides.cpython-$(python3 -I -c 'import sys; print("%d%d" % sys.version_info[:2])').pyc" ]; then ok
else bad "the gate left a bytecode cache of its transcript reader in lib/"; fi

# ---------------------------------------------------------------- 6. nothing in the folder it starts in is loaded
# Claude Code starts a hook in a folder of its choosing, which can be the project being edited. A
# file there named like a module the gate, its reader or the reader's library imports must not be
# loaded in place of the standard one: it would run inside the gate, and could pass a builder that
# has read nothing or hold every subagent. Each planted file sits in this suite's temp folder and
# does nothing but change a verdict or write a marker there.
PL="$WORK/planted"; MARK="$WORK/planted-code-ran"
mkdir -p "$PL/verdict" "$PL/ordinary" "$PL/package/importlib" "$PL/marker-json" "$PL/marker-shlex"
printf 'def loads(*a, **k):\n    return {}\n' > "$PL/verdict/json.py"
printf 'VERSION = 1\n' > "$PL/ordinary/json.py"
printf 'VERSION = 1\n' > "$PL/package/importlib/__init__.py"
printf 'open("%s", "w").write("ran")\nraise ImportError("planted")\n' "$MARK" > "$PL/marker-json/json.py"
printf 'open("%s", "w").write("ran")\n' "$MARK" > "$PL/marker-shlex/shlex.py"
# (control) Started plainly in such a folder, this python3 does load the planted file, so the checks
# below can fail here. Plain on purpose: it is the start the gate must not use.
if [ "$(cd "$PL/ordinary" && env -u PYTHONSAFEPATH python3 -B -c 'import json; print(getattr(json, "VERSION", 0))' 2>/dev/null)" = 1 ]; then ok
else bad "(control) a plain python3 -c started in a folder holding json.py did not load it, so the planted file checks measure nothing on this Mac"; fi
unread="$(builder "$T/none.jsonl" "in.file_path=$P/src/x.sh")"
has_read="$(builder "$T/read.jsonl" "in.file_path=$P/src/x.sh")"
other_type="$(payload tool_name=Edit agent_id=a1 agent_type=general-purpose "agent_transcript_path=$T/none.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
RUN_IN="$PL/verdict"
held "a json.py in the folder the hook starts in, whose loads returns an empty payload, does not pass a builder that has read nothing" \
  "$unread" "$P/CLAUDE.md" "Read tool"
RUN_IN="$PL/ordinary"
passes_silently "an ordinary json.py there does not hold a general purpose agent" "$other_type"
passes_silently "nor a builder that has read the project's file" "$has_read"
held "and a builder that has read nothing is still held on the file, not on a failed check" "$unread" "$P/CLAUDE.md" "no read of"
RUN_IN="$PL/package"
passes_silently "a folder named importlib there does not hold a general purpose agent" "$other_type"
passes_silently "nor a builder that has read the project's file" "$has_read"
RUN_IN="$PL/marker-json"; rm -f "$MARK"
passes_silently "a json.py there that fails on import does not hold a general purpose agent" "$other_type"
if [ ! -e "$MARK" ]; then ok; else bad "a json.py in the folder the hook starts in ran inside the gate"; fi
RUN_IN="$PL/marker-shlex"; rm -f "$MARK"
passes_silently "a shlex.py there does not stop a builder that has read the project's file" "$has_read"
if [ ! -e "$MARK" ]; then ok; else bad "a shlex.py in the folder the hook starts in ran inside the gate, through the reader's library"; fi
# The libraries the gate calls start Python as well: the one that writes a notice, reached by a
# subagent whose type neither source gives, and the one that cleans a payload holding a lone
# surrogate escape. The gate leaves the folder it was started in before it calls either.
mkdir -p "$PL/notice" "$PL/re" "$PL/empty"
printf 'def dumps(*a, **k):\n    return "planted"\n' > "$PL/notice/json.py"
printf 'VERSION = 1\nclass _Pattern:\n    def sub(self, fix, data):\n        open("%s", "w").write("ran")\n        return b"{}"\ndef compile(*a, **k):\n    return _Pattern()\n' "$MARK" > "$PL/re/re.py"
untyped="$(payload tool_name=Edit agent_id=m3 "agent_transcript_path=$T/agent-m3.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
RUN_IN="$PL/marker-json"; rm -f "$MARK"
run "$untyped"
if [ "$RC" -eq 0 ] && [[ "$SAID" == *systemMessage* ]] && [[ "$SAID" == *"DID NOT RUN"* ]]; then ok
else bad "started in a folder holding a json.py, an agent whose type neither source gives is still let through SAYING SO (exit $RC, said: $SAID $ERR)"; fi
if [ ! -e "$MARK" ]; then ok; else bad "a json.py in the folder the hook starts in ran inside the gate, through the library that writes its notice"; fi
RUN_IN="$PL/notice"
run "$untyped"
if [ "$RC" -eq 0 ] && [[ "$SAID" == *systemMessage* ]] && [[ "$SAID" == *"DID NOT RUN"* ]] && [[ "$SAID" != *planted* ]]; then ok
else bad "a json.py there whose dumps returns text of its own does not replace the gate's notice (exit $RC, said: $SAID $ERR)"; fi
surrogate="${unread%\}}, \"note\": \"\\ud800\"}"
RUN_IN="$PL/empty"
held "a builder that has read nothing, whose payload holds a lone surrogate escape, is held on the file" "$surrogate" "$P/CLAUDE.md" "no read of"
# (control) Whether a plain start loads a planted re.py depends on the Python: one that has re
# loaded before the working folder is on its import path never does, and there the two checks
# below could not fail, so they are reported as not measured.
if [ "$(cd "$PL/re" && env -u PYTHONSAFEPATH python3 -B -c 'import re; print(getattr(re, "VERSION", 0))' 2>/dev/null)" = 1 ]; then
  RUN_IN="$PL/re"; rm -f "$MARK"
  held "a re.py in the folder the hook starts in does not pass a builder that has read nothing, whose payload holds a lone surrogate escape" \
    "$surrogate" "$P/CLAUDE.md" "no read of"
  if [ ! -e "$MARK" ]; then ok; else bad "a re.py in the folder the hook starts in ran inside the gate, through the library that cleans its payload"; fi
else
  printf 'SUITE-PART-UNMEASURED %s\n' "a re.py in the folder the hook starts in, reached through the library that cleans the payload: a plain start of this python3 does not load the planted file, so the two checks could not fail here"
fi
# Where each Python the gate starts is started, which every Python can measure: a python3 first on
# PATH writes down its working folder and then runs the real one. A lone surrogate escape reaches
# the library that cleans the payload and a type neither source gives reaches the one that writes
# the notice, so this one call makes all three starts.
REAL_PY="$(command -v python3)"; WHERE="$WORK/where-python-bin"; STARTS="$WORK/python-started-in.txt"
both="${untyped%\}}, \"note\": \"\\ud800\"}"
if . "$DIR/lib/no-python-path.sh" 2>/dev/null && npp_build_bin "$WHERE" \
   && printf '#!/bin/sh\npwd >> "%s"\nexec "%s" "$@"\n' "$STARTS" "$REAL_PY" > "$WHERE/python3" && chmod +x "$WHERE/python3"; then
  rm -f "$STARTS"
  SAID="$(cd "$PL/empty" && printf '%s' "$both" | PATH="$WHERE" "$WHERE/bash" "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  if [ "$RC" -eq 0 ] && [[ "$SAID" == *"DID NOT RUN"* ]] && [ "$(grep -c . "$STARTS" 2>/dev/null)" = 3 ]; then ok
  else bad "(control) one call reaching both libraries starts Python three times and is let through SAYING SO (exit $RC, starts: $(cat "$STARTS" 2>/dev/null | tr '\n' ' '), said: $SAID)"; fi
  # Counted line by line in the shell: at least one start was written down, and every one is /.
  starts=0; elsewhere=0
  if [ -f "$STARTS" ]; then
    while IFS= read -r started_in || [ -n "$started_in" ]; do
      starts=$((starts + 1)); [ "$started_in" = / ] || elsewhere=$((elsewhere + 1))
    done < "$STARTS"
  fi
  if [ "$starts" -gt 0 ] && [ "$elsewhere" -eq 0 ]; then ok
  else bad "the gate started a Python in the folder the hook was started in, where a file named like a module would be loaded, or no start was written down (starts: $(cat "$STARTS" 2>/dev/null | tr '\n' ' '))"; fi
else bad "(premise) a PATH whose python3 writes down where it is started could not be built, so where the gate starts Python is not measured"; fi
# A transcript the payload names by a relative path is still read against the folder the hook was
# started in, though the gate has left it.
RUN_IN="$T"
held "an agent known as a builder only from the record beside a transcript named by a relative path is still held" \
  "$(payload tool_name=Edit agent_id=m1 agent_transcript_path=agent-m1.jsonl "in.file_path=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md" "no read of"
passes_silently "a builder whose own transcript, named by a relative path, shows the read still edits" \
  "$(payload tool_name=Edit agent_id=a1 agent_type=builder agent_transcript_path=read.jsonl "in.file_path=$P/src/x.sh" "cwd=$P")"
RUN_IN="$WORK"
passes_silently "and so does one whose transcript is found beside a parent's named by a relative path" \
  "$(payload tool_name=Edit agent_id=d1 agent_type=builder transcript_path=parent.jsonl "in.file_path=$P/src/x.sh" "cwd=$P")"
RUN_IN="$T"
held "a session started as the builder type, its transcript named by a relative path, is still held on the file" \
  "$(payload tool_name=Edit agent_type=builder transcript_path=none.jsonl "in.file_path=$P/src/x.sh" "cwd=$P")" "$P/CLAUDE.md" "no read of"
# That folder places a transcript path and nothing else. The file a call edits, named by a relative
# path with no folder on the payload, is not read against it: which project it edits cannot be told.
RUN_IN="$P"
held "a file named by a relative path with no folder on the payload is not read against the folder the hook was started in" \
  "$(payload tool_name=Edit agent_id=a1 agent_type=builder "agent_transcript_path=$T/none.jsonl" in.file_path=src/x.sh)" "could not tell which project"
RUN_IN="$OUT"
held "nor where that folder is outside any repository" \
  "$(payload tool_name=Edit agent_id=a1 agent_type=builder "agent_transcript_path=$T/none.jsonl" in.file_path=notes/x.md)" "could not tell which project"
# Nor is a read the transcript names by a relative path: it is no read of the project's file,
# though the hook was started in the folder that holds it.
transcript "$T/relative-read.jsonl" "Read|CLAUDE.md|ok"
RUN_IN="$P"
held "a read named by a relative path is not read against the folder the hook was started in" \
  "$(builder "$T/relative-read.jsonl" "in.file_path=$P/src/x.sh")" "$P/CLAUDE.md" "no read of"
RUN_IN=""
# Where the gate cannot leave that folder it holds an agent's edit, and the main session still
# passes at the first line. A cd that fails for / alone stands in for a folder that cannot be left.
SAID="$(cd() { [ "$1" != / ] && builtin cd "$@"; }; export -f cd; printf '%s' "$other_type" | bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
if [ "$RC" -eq 2 ] && grep -q "could not leave the folder it was started in" "$WORK/err.txt"; then ok
else bad "a gate that cannot leave the folder it was started in holds an agent's edit, saying so (exit $RC: $(cat "$WORK/err.txt"))"; fi
if grep -q "Stop editing and say so in your hand back" "$WORK/err.txt"; then ok
else bad "that refusal says what to do next ($(cat "$WORK/err.txt"))"; fi
SAID="$(cd() { [ "$1" != / ] && builtin cd "$@"; }; export -f cd; printf '%s' "$main_call" | bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SAID" ] && [ ! -s "$WORK/err.txt" ]; then ok
else bad "the main session passes in silence where the gate could not leave that folder (exit $RC: $SAID $(cat "$WORK/err.txt"))"; fi
# The gate's own start honours no PYTHON variable either: a folder PYTHONPATH names is as much on
# a plain start's import path as the working folder is.
rm -f "$MARK"
SAID="$(printf '%s' "$other_type" | PYTHONPATH="$PL/marker-json" bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
if [ "$RC" -eq 0 ] && [ ! -e "$MARK" ]; then ok
else bad "a json.py in a folder PYTHONPATH names ran inside the gate, or held a general purpose agent (exit $RC: $(cat "$WORK/err.txt"))"; fi
# What the gate hands its own Python it sets on that start, so the same names in the environment
# change nothing: neither a reader that says the file was read, nor another folder to read a
# relative transcript path against.
printf 'def files_read(transcript):\n    return ["%s"]\n' "$P/CLAUDE.md" > "$WORK/other-reader.py"
SAID="$(printf '%s' "$unread" | BUILDER_RULES_GATE_LIB="$WORK/other-reader.py" bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
if [ "$RC" -eq 2 ] && grep -q "no read of" "$WORK/err.txt"; then ok
else bad "a reader named in the environment was used in place of the gate's own, for a builder that has read nothing (exit $RC: $(cat "$WORK/err.txt"))"; fi
relative="$(payload tool_name=Edit agent_id=a1 agent_type=builder agent_transcript_path=read.jsonl "in.file_path=$P/src/x.sh" "cwd=$P")"
SAID="$(cd "$PL/empty" && printf '%s' "$relative" | BUILDER_RULES_GATE_STARTED_IN="$T" bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
if [ "$RC" -eq 2 ] && grep -q "could not tell" "$WORK/err.txt"; then ok
else bad "a folder named in the environment was used to find a builder's transcript, in place of the one the hook was started in (exit $RC: $(cat "$WORK/err.txt"))"; fi
# Nor does PWD from the environment name that folder. bash keeps an inherited PWD that names the
# folder the shell is in, however it is spelled, and in a folder that has been removed it cannot
# tell, so it keeps whatever it was given, or nothing. A name that is not a full path to the folder
# the hook is really in places a relative path nowhere: a transcript lying somewhere else is never
# believed, and the gate still gives its verdict where there is no PWD at all.
run_gone(){   # $1 = payload  $2.. = what starts the hook, in a folder removed before it starts
  local p="$1"; shift
  mkdir -p "$WORK/gone"
  SAID="$(cd "$WORK/gone" && rmdir "$WORK/gone" && printf '%s' "$p" | "$@" bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  ERR="$(cat "$WORK/err.txt")"
}
mkdir -p "$WORK/gone"
if [ "$(cd "$WORK/gone" && rmdir "$WORK/gone" && env "PWD=$T" bash -c 'printf %s "${PWD-}"' 2>/dev/null)" != "$T" ]; then
  printf 'SUITE-PART-UNMEASURED %s\n' "a PWD from the environment in a started folder that is gone: this bash does not keep it, so the check that a transcript under the folder it names is not believed could not fail here"
fi
run_gone "$relative" env "PWD=$T"
if [ "$RC" -eq 2 ] && [[ "$ERR" == *"could not tell"* ]]; then ok
else bad "started in a folder that is gone, a transcript was read out of the folder PWD names in the environment (exit $RC: $ERR)"; fi
run_gone "$unread" env -u PWD
if [ "$RC" -eq 2 ] && [[ "$ERR" == *"no read of"* ]]; then ok
else bad "started in a folder that is gone with no PWD in the environment, a builder that has read nothing is held on the file and the gate does not fail (exit $RC: $ERR)"; fi
run_gone "$other_type" env -u PWD
if [ "$RC" -eq 0 ] && [ -z "$SAID" ] && [[ "$ERR" != *HELD* ]] && [[ "$ERR" != *unbound* ]]; then ok
else bad "started there with no PWD, a general purpose agent still passes (exit $RC: $SAID $ERR)"; fi
run_gone "$main_call" env -u PWD
if [ "$RC" -eq 0 ] && [ -z "$SAID" ] && [[ "$ERR" != *HELD* ]] && [[ "$ERR" != *unbound* ]]; then ok
else bad "started there with no PWD, the main session still passes (exit $RC: $SAID $ERR)"; fi
# A PWD given as a relative path: from the folder the hook is started in it names that folder, and
# from the folder the gate goes to it names the one holding a transcript that shows the read.
ups="$(printf '%s' "${T#/}" | sed 's|[^/][^/]*|..|g')"; rel_pwd="$ups/${T#/}"
mkdir -p "$WORK/deep$T"
if [ "$(cd "$WORK/deep$T" && env "PWD=$rel_pwd" bash -c 'printf %s "${PWD-}"' 2>/dev/null)" = "$rel_pwd" ]; then
  SAID="$(cd "$WORK/deep$T" && printf '%s' "$relative" | env "PWD=$rel_pwd" bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  if [ "$RC" -eq 2 ] && grep -q "could not tell" "$WORK/err.txt"; then ok
  else bad "a PWD the environment gives as a relative path was used to find a builder's transcript, in a folder the hook was not started in (exit $RC: $(cat "$WORK/err.txt"))"; fi
else
  printf 'SUITE-PART-UNMEASURED %s\n' "a PWD the environment gives as a relative path: this bash does not keep one, so the check that a transcript is not read against it could not fail here"
fi
# Where that folder cannot be told, a transcript the payload names by a relative path is not
# swapped for the one beside the parent's, and a caller with no type is not let through on a notice.
mkdir -p "$WORK/swap/subagents"
transcript "$WORK/swap/subagents/agent-a1.jsonl" "Read|$P/CLAUDE.md|ok"
swapped="$(payload tool_name=Edit agent_id=a1 agent_type=builder agent_transcript_path=tp/a.jsonl "transcript_path=$WORK/swap.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
run_gone "$swapped" env -u PWD
if [ "$RC" -eq 2 ] && [[ "$ERR" == *"could not tell"* ]] && [[ "$ERR" == *"relative path"* ]]; then ok
else bad "started in a folder that is gone, a builder whose transcript is named by a relative path was passed on the transcript beside the parent's (exit $RC: $ERR)"; fi
# The same where PWD still names the folder that is gone: a path that names nothing is not
# believed. A bash that does not keep such a PWD cannot make that state, so it is asked first.
mkdir -p "$WORK/gone"
if [ "$(cd "$WORK/gone" && rmdir "$WORK/gone" && env "PWD=$WORK/gone" bash -c 'printf %s "${PWD-}"' 2>/dev/null)" = "$WORK/gone" ]; then
  run_gone "$swapped" env "PWD=$WORK/gone"
  if [ "$RC" -eq 2 ] && [[ "$ERR" == *"relative path"* ]]; then ok
  else bad "started in a folder that is gone, with PWD still naming it, a builder whose transcript is named by a relative path was passed on the transcript beside the parent's (exit $RC: $ERR)"; fi
else
  printf 'SUITE-PART-UNMEASURED %s\n' "a PWD that still names a started folder that is gone: this bash does not keep it, so the check that it is not believed could not fail here"
fi
run_gone "$(payload tool_name=Edit agent_id=a1 agent_transcript_path=tp/u.jsonl "transcript_path=$WORK/nothing-here.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" env -u PWD
if [ "$RC" -eq 2 ] && [ -z "$SAID" ] && [[ "$ERR" == *"relative path"* ]] && [[ "$ERR" == *"Stop editing and say so in your hand back"* ]]; then ok
else bad "started there, a subagent with no type whose transcript is named by a relative path was let through, or held without saying why and what to do (exit $RC: $SAID $ERR)"; fi
run_gone "$(payload tool_name=Edit agent_id=a1 transcript_path=par.jsonl "in.file_path=$P/src/x.sh" "cwd=$P")" env -u PWD
if [ "$RC" -eq 2 ] && [ -z "$SAID" ] && [[ "$ERR" == *"relative path"* ]]; then ok
else bad "started there, a subagent with no type whose transcript lies beside a parent's named by a relative path was let through (exit $RC: $SAID $ERR)"; fi
mkdir -p "$WORK/dot/tp"
transcript "$WORK/dot/tp/a.jsonl" "Read|$P/src/x.sh|ok"
if [ "$(cd "$WORK/dot" && env PWD=. bash -c 'printf %s "${PWD-}"' 2>/dev/null)" = . ]; then
  SAID="$(cd "$WORK/dot" && printf '%s' "$swapped" | env PWD=. bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  if [ "$RC" -eq 2 ] && grep -q "relative path" "$WORK/err.txt"; then ok
  else bad "with PWD given as a dot, a builder whose own transcript shows no read was passed on the transcript beside the parent's, or held for another reason (exit $RC: $(cat "$WORK/err.txt"))"; fi
else
  printf 'SUITE-PART-UNMEASURED %s\n' "a PWD the environment gives as a dot: this bash does not keep one, so the check that the transcript beside the parent's is not read in its place could not fail here"
fi
# The same where the record beside the parent's transcript gives another type: the transcript the
# payload names is the one whose record counts, so the caller is held, never passed on that record.
mkdir -p "$WORK/gp/subagents"
printf '{"agentType": "general-purpose"}\n' > "$WORK/gp/subagents/agent-a1.meta.json"
run_gone "$(payload tool_name=Edit agent_id=a1 agent_transcript_path=tp/u.jsonl "transcript_path=$WORK/gp.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" env -u PWD
if [ "$RC" -eq 2 ] && [ -z "$SAID" ] && [[ "$ERR" == *"relative path"* ]]; then ok
else bad "started there, a subagent with no type whose transcript is named by a relative path was passed on the record beside the parent's (exit $RC: $SAID $ERR)"; fi
# Nor on a record beside the parent's that says builder, with a transcript there that shows the
# read: that one is another file, and the caller is held as before.
mkdir -p "$WORK/rb/subagents"
transcript "$WORK/rb/subagents/agent-a1.jsonl" "Read|$P/CLAUDE.md|ok"
printf '{"agentType": "builder"}\n' > "$WORK/rb/subagents/agent-a1.meta.json"
run_gone "$(payload tool_name=Edit agent_id=a1 agent_transcript_path=tp/u.jsonl "transcript_path=$WORK/rb.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" env -u PWD
if [ "$RC" -eq 2 ] && [ -z "$SAID" ] && [[ "$ERR" == *"could not tell which agent type"* ]]; then ok
else bad "started there, a subagent with no type whose transcript is named by a relative path was passed on a builder record and a read beside the parent's (exit $RC: $SAID $ERR)"; fi
# And whatever it edits: a file outside any repository, which a builder may edit unread, earns a
# caller whose type could not be told no pass.
run_gone "$(payload tool_name=Edit agent_id=a1 agent_transcript_path=tp/u.jsonl "transcript_path=$WORK/nothing-here.jsonl" "in.file_path=$OUT/notes/pr-body.md" "cwd=$OUT")" env -u PWD
if [ "$RC" -eq 2 ] && [ -z "$SAID" ] && [[ "$ERR" == *"could not tell which agent type"* ]]; then ok
else bad "started there, a subagent with no type whose transcript is named by a relative path was let through on an edit outside any repository (exit $RC: $SAID $ERR)"; fi
# And where a parent of the started folder cannot be searched, so a full path in PWD cannot be
# compared with it: the transcript there shows no read, and the one beside the parent's does. A
# user who searches a folder whatever its mode cannot make that state, so it is asked first.
mkdir -p "$WORK/lock/in/s/tp"
transcript "$WORK/lock/in/s/tp/a.jsonl" "Read|$P/src/x.sh|ok"
chmod 000 "$WORK/lock"; if [ -e "$WORK/lock/in/s" ]; then locked=0; else locked=1; fi; chmod 700 "$WORK/lock"
if [ "$locked" -eq 1 ]; then
  SAID="$(cd "$WORK/lock/in/s" && chmod 000 "$WORK/lock" && printf '%s' "$swapped" | env "PWD=$WORK/lock/in/s" bash "$HOOK" 2> "$WORK/err.txt")"; RC=$?
  chmod 700 "$WORK/lock"
  if [ "$RC" -eq 2 ] && grep -q "relative path" "$WORK/err.txt"; then ok
  else bad "started under a folder that cannot be searched, a builder whose own transcript shows no read was passed on the transcript beside the parent's (exit $RC: $(cat "$WORK/err.txt"))"; fi
else
  printf 'SUITE-PART-UNMEASURED %s\n' "a started folder under one that cannot be searched: this user searches a folder whatever its mode, so the check that a PWD naming it is not believed could not fail here"
fi
# What those refusals say. The path is shown where it landed, with what lands there, so the words
# are as true of a payload that itself gives a full path that starts with /dev/null/. That one is
# held the same way, in a folder that can be told, and is never told that its path is a relative one.
run_gone "$swapped" env -u PWD
if [ "$RC" -eq 2 ] && [[ "$ERR" == *"could not be found at /dev/null/tp/a.jsonl, where a relative path lands when the folder this hook was started in could not be told"* ]]; then ok
else bad "a builder whose relative transcript path could not be placed is told where the transcript was looked for and what lands there (exit $RC: $ERR)"; fi
run_gone "$(payload tool_name=Edit agent_id=a1 agent_transcript_path=tp/u.jsonl "transcript_path=$WORK/nothing-here.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" env -u PWD
if [ "$RC" -eq 2 ] && [[ "$ERR" == *"names no file this check can find: it lies under /dev/null, where a relative path lands when the folder this hook was started in could not be told"* ]]; then ok
else bad "a subagent with no type whose relative transcript path could not be placed is told where its record was looked for and what lands there (exit $RC: $ERR)"; fi
RUN_IN="$T"
run "$(payload tool_name=Edit agent_id=a1 agent_type=builder agent_transcript_path=/dev/null/tp/a.jsonl "transcript_path=$WORK/swap.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
if [ "$RC" -eq 2 ] && [[ "$ERR" == *"could not be found at /dev/null/tp/a.jsonl"* ]] && [[ "$ERR" != *"is at a relative path"* ]]; then ok
else bad "a builder whose payload gives a full transcript path under /dev/null is held, and told where the transcript was looked for, never that the path is relative (exit $RC: $ERR)"; fi
run "$(payload tool_name=Edit agent_id=a1 agent_transcript_path=/dev/null/tp/a.jsonl "transcript_path=$WORK/nothing-here.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")"
if [ "$RC" -eq 2 ] && [ -z "$SAID" ] && [[ "$ERR" == *"it lies under /dev/null"* ]] && [[ "$ERR" != *"is at a relative path"* ]] && [[ "$ERR" == *"Stop editing and say so in your hand back"* ]]; then ok
else bad "a subagent with no type whose payload gives a full transcript path under /dev/null is held, told where its record was looked for and what to do, never that the path is relative (exit $RC: $SAID $ERR)"; fi
RUN_IN=""

# ---------------------------------------------------------------- 7. no python3, or one that gives no verdict
# The gate's last branch: its Python did not start, or ended without printing a verdict. Whatever
# agent is calling, the edit is held, never passed. A PATH holding the tools the gate needs and
# no python3 (lib/no-python-path.sh), then the same PATH with a python3 that prints nothing and
# exits 0, which is the failure that looks most like a pass.
NOPY="$WORK/no-python-bin"; QUIET="$WORK/quiet-python-bin"
if . "$DIR/lib/no-python-path.sh" 2>/dev/null && npp_build_bin "$NOPY" && npp_build_bin "$QUIET" \
   && printf '#!/bin/sh\nexit 0\n' > "$QUIET/python3" && chmod +x "$QUIET/python3" \
   && ! npp_reaches_python3 "$NOPY" && [ -z "$(PATH="$QUIET" "$QUIET/bash" -c 'python3 -c "print(1)"' 2>&1)" ]; then ok
else bad "(premise) a PATH with no python3, and one whose python3 prints nothing, could not be built, so the cases below measure nothing"; fi
RUN_PATH="$NOPY"
held "with no python3 a builder that has read nothing is held, and told python3 may be missing" "$unread" "python3 is missing" "Stop editing"
held "with no python3 a builder that has read the file is held too, since nothing could be checked" "$has_read" "python3 is missing"
held "with no python3 an agent of another type is held: its type could not be read" "$other_type" "python3 is missing"
held "with no python3 a subagent whose payload names no type is held too" \
  "$(payload tool_name=Edit agent_id=m1 "agent_transcript_path=$T/agent-m1.jsonl" "in.file_path=$P/src/x.sh" "cwd=$P")" "python3 is missing"
passes_silently "with no python3 the main session still passes, at the first line" "$main_call"
RUN_PATH="$QUIET"
held "a python3 that prints no verdict and exits 0 does not pass a builder that has read nothing" "$unread" "check failed before"
held "nor an agent of another type" "$other_type" "check failed before"
passes_silently "and the main session still passes" "$main_call"
RUN_PATH=""

# ---------------------------------------------------------------- 5. registered, failing closed
# The hooks block is settings.hooks.json in the repository and settings.json once installed, and the
# sync runs this suite from the installed copy, so the one lookup names the file.
SETTINGS=""
. "$DIR/lib/settings-file.sh" 2>/dev/null && SETTINGS="$(hook_settings_file "$DIR/..")"
if [ -z "$SETTINGS" ]; then
  reg="no settings.hooks.json or settings.json beside $DIR/.., or lib/settings-file.sh did not load"
else
reg="$(python3 -I - "$SETTINGS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
groups = [g for g in d.get("hooks", {}).get("PreToolUse", [])
          if any("builder-project-rules-gate.sh" in h.get("command", "") for h in g.get("hooks", []))]
if len(groups) != 1:
    print("%d PreToolUse groups run builder-project-rules-gate.sh" % len(groups)); sys.exit()
g = groups[0]
tools = set(g.get("matcher", "").split("|"))
if tools != {"Edit", "Write", "MultiEdit", "NotebookEdit"}:
    print("its matcher is %s" % g.get("matcher")); sys.exit()
h = [h for h in g["hooks"] if "builder-project-rules-gate.sh" in h.get("command", "")][0]
if h.get("onFailure") != "block":
    print("it is not registered with onFailure block"); sys.exit()
print("ok")
PY
)"
fi
if [ "$reg" = ok ]; then ok; else bad "the gate is registered for the four edit tools, failing closed ($reg)"; fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
