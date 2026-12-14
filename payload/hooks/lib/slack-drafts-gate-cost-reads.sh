#!/usr/bin/env bash
#
# slack-drafts-gate-cost-reads.sh: what the drafts gate's cost cases in test-slack-drafts-only-gate.sh
# judged, read from the judgements their caches kept, so a case can be shown to judge a frozen copy
# of its input (claude-config#4870, #4932). Sourced, never run, by that suite, after the harness: it
# uses check, T, HOOK, REPO, ref_tree and control_cache as the suite sets them. Kept out of the
# suite because the gate's shared shell reader reads a script of at most 256 KiB, and past that
# the payload write gate refuses the command that runs the suite from a session.

# reads_under <cache folder> <folder>: how many paths under the folder the judgements kept in that
# cache asked about, or "none kept" where the cache holds no judgement (#4870). Every question the
# kept record holds about a path counts: a read, its first bytes, whether it is there or is a
# file, folder or link, its real path, a folder's entries, and a pattern, taken as the folder
# before its first wildcard, as cost.py's untouched() takes it. A path written from the
# directory the judgement ran in is not counted: every judgement read here runs in /, never in the
# checkout (own-suite-folder alone runs in the checkout, and its cache is read by none of these).
# reads_under <cache folder> <folder> list: those paths themselves, for a failure to name.
# reads_under <cache folder> <folder> count|list <control cache folder>: leaving out every path the
# judgements kept in the control cache asked about. The gate asks whether files beside itself are
# there on any script it judges, whatever the script, so a control judgement of a script that
# touches nothing gives those questions, which belong to the gate's code and not to its input.
# reads_under <folder of caches> <folder> count|list <control cache folder> <gate folder>: the same
# over the caches inside the first folder that one gate filled, told apart by the gate asking
# about files beside itself. cost.py makes each later sample's cache, and the reference gate's,
# beside the one it was handed, so a case handed a cache alone in a folder of its own leaves all
# of its judgements, and the reference gate's, in that folder (#4932).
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

# The control: the checkout's gate judging, from an empty cache, a script outside the checkout that
# names nothing of it, so whatever of the checkout it asks about is the gate's own question.
cost_control() {
  control_cache=""
  if [ -n "$REPO" ]; then
    control_cache="$(mktemp -d "$T/control.XXXXXX")"
    printf '#!/bin/bash\nmkdir -p "$1"\nls "$1"\n' > "$T/control.sh"
    python3 -B -c 'import json, sys; print(json.dumps({"session_id": "s", "transcript_path": "/tmp/t.jsonl", "cwd": "/", "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": "bash " + sys.argv[1], "description": "d"}, "tool_use_id": "t"}))' "$T/control.sh" \
      | SLACK_GATE_CACHE_DIR="$control_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING -u SLACK_GATE_PHASE_LOG bash "$HOOK" > /dev/null 2>&1
  fi
}
# A row handed a cache alone in a folder of its own (row_cache) leaves every judgement it made in
# that folder. frozen_reads <the row> <that folder> <the folder of the gate it judged with>: the
# check that those judgements asked about the reference commit's copy and no path of this
# checkout, so a change that only grows claude-sync cannot move the row (#4932). With no gate
# folder named, the second is one cache, and every judgement in it is read.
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
