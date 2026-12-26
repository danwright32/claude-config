#!/usr/bin/env bash

reads_under() {
  python3 -B - "$@" <<'PY' 2>&1
import json, os, re, sys
sys.stdout.reconfigure(errors="replace")
under = os.path.realpath(sys.argv[2]).rstrip(os.sep) + os.sep
PATHS = ("read", "head", "isfile", "isdir", "exists", "lexists", "islink", "realpath", "listdir", "dirsplit", "glob")
def asked_in(d, root=under):
    kept, asked = 0, set()
    for name in sorted(os.listdir(d)):
        if not name.endswith(".json") or name.startswith("parse-"):
            continue
        with open(os.path.join(d, name), encoding="utf-8", errors="replace") as f:
            entry = json.load(f)
        kept += 1
        for q in entry["reads"]:
            if not (isinstance(q, list) and len(q) >= 2 and q[0] in PATHS and isinstance(q[1], list) and q[1] and isinstance(q[1][0], str)):
                continue
            p = q[1][0]
            if q[0] == "glob":
                fixed = re.split(r"[*?\[]", p, maxsplit=1)[0]
                p = fixed[:fixed.rfind(os.sep)] or os.sep
            if os.path.isabs(p) and (os.path.realpath(p) + os.sep).startswith(root):
                asked.add(os.path.realpath(p))
    return kept, asked
if len(sys.argv) > 5:
    gate = os.path.realpath(sys.argv[5]).rstrip(os.sep) + os.sep
    kept, asked = 0, set()
    for name in sorted(os.listdir(sys.argv[1])):
        d = os.path.join(sys.argv[1], name)
        if os.path.isdir(d) and asked_in(d, gate)[1]:
            k, a = asked_in(d)
            kept, asked = kept + k, asked | a
else:
    kept, asked = asked_in(sys.argv[1])
if len(sys.argv) > 4:
    control_kept, control = asked_in(sys.argv[4])
    if not control_kept:
        print("the control cache %s holds no judgement, so the gate's own questions are not known" % sys.argv[4]); sys.exit()
    asked -= control
if len(sys.argv) > 3 and sys.argv[3] == "list":
    print(", ".join(sorted(asked)))
else:
    print(len(asked) if kept else "none kept")
PY
}

cost_control() {
  control_cache=""
  if [ -n "$REPO" ]; then
    control_cache="$(mktemp -d "$T/control.XXXXXX")"
    printf '#!/bin/bash\nmkdir -p "$1"\nls "$1"\n' > "$T/control.sh"
    python3 -B -c 'import json, sys; print(json.dumps({"session_id": "s", "transcript_path": "/tmp/t.jsonl", "cwd": "/", "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": "bash " + sys.argv[1], "description": "d"}, "tool_use_id": "t"}))' "$T/control.sh" \
      | SLACK_GATE_CACHE_DIR="$control_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING -u SLACK_GATE_PHASE_LOG bash "$HOOK" > /dev/null 2>&1
  fi
}
row_cache() { local d; d="$(mktemp -d "$T/row.XXXXXX")" && mktemp -d "$d/cold.XXXXXX"; }
frozen_reads() {
  [ -n "$ref_tree" ] && [ -n "$control_cache" ] || return 0
  local got name="the $1 row's judgements ask about the reference commit's copy and no path of this checkout, so a change that only grows claude-sync cannot move it (#4932)"
  got="$(reads_under "$2" "$REPO" count "$control_cache" ${3:+"$3"})/$(reads_under "$2" "$ref_tree" count "$control_cache" ${3:+"$3"})"
  case "$got" in
    0/[1-9]*) check "$name" ok ;;
    *"none kept"*) echo "SUITE-PART-UNMEASURED #4932: the $1 row kept no judgement of its gate in $2, every one having run out of the gate's seconds, so which claude-sync it judged is not known" ;;
    *) check "$name" "it asked about ${got%%/*} path(s) of this checkout ($(reads_under "$2" "$REPO" list "$control_cache" ${3:+"$3"})) and ${got#*/} of the reference commit's copy ($ref_tree)" ;;
  esac
}
