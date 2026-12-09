#!/usr/bin/env bash
# The end of turn issue review with 600 other projects' spool files and transcript folders
# (claude-config#4478): the spool keys and the open issue list are cached between reviews, never at
# the cost of a finding or an issue, and a review with both caches warm ends in under 3 seconds.
#
# The cases on the caches assert counts (files parsed, gh calls), which do not depend on how busy
# the Mac is. The one timing case judges the review against 3 seconds only where the one minute load
# is at most LOAD_CEILING; a slower review on a busier Mac is reported as not measured (L411).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/feature-issue-review.sh"
LIB="$DIR/lib/issue-spool.sh"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-issue-review-scale.XXXXXX")" || exit 2
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

# Everything the review and the library write goes under this run's own folder (L2).
export TMPDIR="$WORK/tmp"
export CLAUDE_ISSUE_SPOOL_DIR="$WORK/spool"
export CLAUDE_TRANSCRIPT_ROOT="$WORK/projects"
export CLAUDE_AREA_CHECK_DIR="$WORK/area"
mkdir -p "$TMPDIR" "$CLAUDE_ISSUE_SPOOL_DIR" "$CLAUDE_TRANSCRIPT_ROOT" "$CLAUDE_AREA_CHECK_DIR" "$WORK/bin"
printf '%s' "$(( $(date +%s) * 1000 ))" > "$CLAUDE_AREA_CHECK_DIR/weekly-line.stamp"
export CLAUDE_ISSUE_REVIEW_TIMING=1
TIMING_LOG="$TMPDIR/claude-issue-review-timing.log"

FOLDERS=600
LOAD_CEILING=220
BUDGET_MS=3000

pass=0
fail=0
check() { # check <description> <ok|why-not>
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

# --- the fixture: 600 other projects, each with a transcript folder and a pending spool file ---
# Every record is stamped with its own project, as every record written since #294 is, so none of
# them is this project's. Built in one pass, because 600 shasum processes would be the slowest part
# of the suite; the keys are the same SHA-1 cut to twelve characters that shasum gives.
python3 - "$CLAUDE_TRANSCRIPT_ROOT" "$CLAUDE_ISSUE_SPOOL_DIR" "$FOLDERS" <<'PY'
import hashlib, json, os, sys, time
troot, spool, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 3600))
def sha12(s):
    return hashlib.sha1(s.encode()).hexdigest()[:12]
for i in range(n):
    folder = os.path.join(troot, "-Users-someone-project-%03d" % i)
    os.makedirs(folder, exist_ok=True)
    sess = "%08d-0000-4000-8000-%012d" % (i, i)
    with open(os.path.join(folder, sess + ".jsonl"), "w") as fh:
        fh.write('{"type":"user"}\n')
    with open(os.path.join(spool, sha12(os.path.realpath(folder)) + ".jsonl"), "w") as fh:
        for j in range(5):
            fh.write(json.dumps({"ts": ts, "status": "found", "agent": "builder %d" % j,
                                 "cwd": "/Users/someone/project-%03d" % i,
                                 "findings": ["project %d finding %d about lib/thing%d.py" % (i, j, j)],
                                 "session": sess, "project": sha12("/Users/someone/project-%03d" % i)}) + "\n")
PY

# This project: a git checkout, and a session transcript in a folder of its own under the root.
PROJ="$WORK/me"
mkdir -p "$PROJ"
git -C "$PROJ" init -q 2>/dev/null
TDIR="$CLAUDE_TRANSCRIPT_ROOT/-Users-someone-me"
mkdir -p "$TDIR"
TRANSCRIPT="$TDIR/me-session-0000.jsonl"
{
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"do the thing"}}'
  printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Edit","id":"t1","input":{}}]}}'
  printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}'
} > "$TRANSCRIPT"
MY_KEY="$(bash "$LIB" key "$PROJ" "$TRANSCRIPT" 2>/dev/null)"
MY_DIR_KEY="$(bash "$LIB" key "$PROJ" 2>/dev/null)"
OTHER_FILE="$(ls "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl | head -n 1)"
OTHER_KEY="$(basename "$OTHER_FILE" .jsonl)"

# --- gh: 300 open issues, one call logged per line, a delay like the real call's, and a failure on request ---
GH_ISSUES="$WORK/issues.json"
GH_CALLS="$WORK/gh-calls.log"; : > "$GH_CALLS"
GH_FAIL="$WORK/gh-fail"
export GH_ISSUES GH_CALLS GH_FAIL
python3 - "$GH_ISSUES" <<'PY'
import json, sys
json.dump([{"number": 1000 + i, "title": "Issue %d about lib/area%d.py" % (i, i), "body": "x " * 400}
           for i in range(300)], open(sys.argv[1], "w"))
PY
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALLS"
[ -f "$GH_FAIL" ] && { echo "gh: could not reach github.com" >&2; exit 1; }
sleep "${GH_DELAY:-0}"
cat "$GH_ISSUES"
STUB
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH"

gh_calls() { grep -c . "$GH_CALLS" 2>/dev/null || true; }
add_issue() { # add_issue <number> <title>
  python3 - "$GH_ISSUES" "$1" "$2" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
rows.insert(0, {"number": int(sys.argv[2]), "title": sys.argv[3], "body": sys.argv[3]})
json.dump(rows, open(sys.argv[1], "w"))
PY
}
note() { bash "$LIB" note "$PROJ" "$1" "scale-suite" "$TRANSCRIPT" >/dev/null 2>&1; }
read_keys() { bash "$LIB" read-keys "$PROJ" "$TRANSCRIPT" 2>/dev/null | sort | tr '\n' ' '; }
review() { # review: one review of this project, its output on stdout
  printf '{"transcript_path":"%s","stop_hook_active":false,"session_id":"me-session-0000"}' "$TRANSCRIPT" \
    | CLAUDE_PROJECT_DIR="$PROJ" bash "$HOOK" 2>/dev/null
}
findings_file() { ls "$TMPDIR"/claude-issue-findings-*.me-session-0000.txt 2>/dev/null | head -n 1; }
clear_line() {
  awk 'f { sub(/^  /, ""); print; exit } /^TO FILE THESE/ { f = 1 }' "$(findings_file)" 2>/dev/null
}
KEYS_TRACE="$WORK/keys-trace.log"
export CLAUDE_ISSUE_SPOOL_KEYS_TRACE="$KEYS_TRACE"
last_trace() { tail -n 1 "$KEYS_TRACE" 2>/dev/null; }

note "my finding one about lib/mine1.py"
note "my finding two about lib/mine2.py"

# ---------------------------------------------------------------------------
# The spool keys.
# ---------------------------------------------------------------------------
# The transcript's key and the folder's own key, which read-keys always names.
EXPECTED="$(printf '%s\n%s\n' "$MY_KEY" "$MY_DIR_KEY" | sort -u | tr '\n' ' ')"
cold="$(read_keys)"
[ "$cold" = "$EXPECTED" ] \
  && check "#4478 with 600 other projects pending, the keys read are this project's only" ok \
  || check "#4478 with 600 other projects pending, the keys read are this project's only" "got [$cold] wanted [$EXPECTED]"

warm="$(read_keys)"
[ "$warm" = "$cold" ] \
  && check "#4478 a second read of the keys gives the same keys" ok \
  || check "#4478 a second read of the keys gives the same keys" "cold [$cold] warm [$warm]"
case "$(last_trace)" in
  "parsed=0 "*) check "#4478 a second read of the keys parses no spool file that has not changed" ok ;;
  *) check "#4478 a second read of the keys parses no spool file that has not changed" "trace [$(last_trace)]" ;;
esac

# A record stamped with THIS project appended to another project's file: the folder's listing, its
# modification time and its entry count do not change, only the file does.
printf '%s\n' "{\"ts\": \"2026-12-01T00:00:00Z\", \"status\": \"found\", \"cwd\": \"$PROJ\", \"findings\": [\"one of mine in another file\"], \"session\": \"me-session-0000\", \"project\": \"$MY_DIR_KEY\"}" >> "$OTHER_FILE"
appended="$(read_keys)"
case " $appended" in
  *" $OTHER_KEY "*) check "#4478 a record of this project's appended to another project's file is read at once" ok ;;
  *) check "#4478 a record of this project's appended to another project's file is read at once" "keys [$appended] lack $OTHER_KEY" ;;
esac
case "$(last_trace)" in
  "parsed=1 "*) check "#4478 and only the file that changed is parsed again" ok ;;
  *) check "#4478 and only the file that changed is parsed again" "trace [$(last_trace)]" ;;
esac

# The same file rewritten without it, as a clear or a compaction rewrites a file: no longer read.
grep -v "one of mine in another file" "$OTHER_FILE" > "$OTHER_FILE.new" && mv -f "$OTHER_FILE.new" "$OTHER_FILE"
rewritten="$(read_keys)"
case " $rewritten" in
  *" $OTHER_KEY "*) check "#4478 once that file is rewritten without it, it is no longer read" "keys [$rewritten]" ;;
  *) check "#4478 once that file is rewritten without it, it is no longer read" ok ;;
esac

# A new project's file holding a record of this project's.
NEW_KEY="abcdef012345"
printf '%s\n' "{\"ts\": \"2026-12-01T00:00:00Z\", \"status\": \"found\", \"cwd\": \"$PROJ\", \"findings\": [\"one of mine in a new file\"], \"session\": \"me-session-0000\", \"project\": \"$MY_DIR_KEY\"}" > "$CLAUDE_ISSUE_SPOOL_DIR/$NEW_KEY.jsonl"
newfile="$(read_keys)"
case " $newfile" in
  *" $NEW_KEY "*) check "#4478 a new spool file holding a record of this project's is read at once" ok ;;
  *) check "#4478 a new spool file holding a record of this project's is read at once" "keys [$newfile]" ;;
esac
rm -f "$CLAUDE_ISSUE_SPOOL_DIR/$NEW_KEY.jsonl"

# An unstamped record (written before #294) from this project, in a file the cache already holds as
# another project's, is still resolved through its folder.
printf '%s\n' "{\"ts\": \"2026-12-01T00:00:00Z\", \"status\": \"found\", \"cwd\": \"$PROJ\", \"findings\": [\"an old unstamped one\"]}" >> "$OTHER_FILE"
unstamped="$(read_keys)"
case " $unstamped" in
  *" $OTHER_KEY "*) check "#4478 an unstamped record of this project's is still read" ok ;;
  *) check "#4478 an unstamped record of this project's is still read" "keys [$unstamped]" ;;
esac
grep -v "an old unstamped one" "$OTHER_FILE" > "$OTHER_FILE.new" && mv -f "$OTHER_FILE.new" "$OTHER_FILE"

# A cache that cannot be read is a full read, never an empty answer: with a record of this project's
# in another project's file, the full answer names that file too.
KEYS_CACHE="$(ls -a "$CLAUDE_ISSUE_SPOOL_DIR" | grep -i 'cache' | head -n 1)"
if [ -n "$KEYS_CACHE" ] && [ -f "$CLAUDE_ISSUE_SPOOL_DIR/$KEYS_CACHE" ]; then
  printf '%s\n' "{\"ts\": \"2026-12-01T00:00:00Z\", \"status\": \"found\", \"cwd\": \"$PROJ\", \"findings\": [\"one of mine kept\"], \"session\": \"me-session-0000\", \"project\": \"$MY_DIR_KEY\"}" >> "$OTHER_FILE"
  full="$(read_keys)"
  printf 'not json at all' > "$CLAUDE_ISSUE_SPOOL_DIR/$KEYS_CACHE"
  broken="$(read_keys)"
  case " $broken" in
    *" $OTHER_KEY "*) [ "$broken" = "$full" ] \
        && check "#4478 a keys cache that cannot be read gives the full answer" ok \
        || check "#4478 a keys cache that cannot be read gives the full answer" "got [$broken] wanted [$full]" ;;
    *) check "#4478 a keys cache that cannot be read gives the full answer" "got [$broken], lacking $OTHER_KEY" ;;
  esac
  case "$(last_trace)" in
    "parsed=$(( FOLDERS + 1 )) "*|"parsed=$(( FOLDERS + 2 )) "*) check "#4478 and it reads every file again" ok ;;
    *) check "#4478 and it reads every file again" "trace [$(last_trace)]" ;;
  esac
  # An entry for a file that no longer exists names no key, whatever it says the file held.
  python3 - "$CLAUDE_ISSUE_SPOOL_DIR/$KEYS_CACHE" "$MY_DIR_KEY" <<'PY'
import json, sys
path, mine = sys.argv[1], sys.argv[2]
c = json.load(open(path))
c["files"]["fedcba987654.jsonl"] = {"sig": [1, 2, 3, 4], "stamps": [mine], "cwds": []}
json.dump(c, open(path, "w"))
PY
  gone="$(read_keys)"
  case " $gone" in
    *" fedcba987654 "*) check "#4478 a cached entry for a file that is gone names no key" "keys [$gone]" ;;
    *) check "#4478 a cached entry for a file that is gone names no key" ok ;;
  esac
  grep -v "one of mine kept" "$OTHER_FILE" > "$OTHER_FILE.new" && mv -f "$OTHER_FILE.new" "$OTHER_FILE"
else
  check "#4478 the keys are cached in a file beside the spool" "no cache file in $(ls -a "$CLAUDE_ISSUE_SPOOL_DIR" | grep -v jsonl | tr '\n' ' ')"
fi

# ---------------------------------------------------------------------------
# The open issue list.
# ---------------------------------------------------------------------------
: > "$GH_CALLS"
review > "$WORK/r1.out"
r1_calls="$(gh_calls)"
review > "$WORK/r2.out"
r2_calls="$(gh_calls)"
[ "$r1_calls" = 1 ] && [ "$r2_calls" = 1 ] \
  && check "#4478 a second review inside the cache window reads the open issues from the cache" ok \
  || check "#4478 a second review inside the cache window reads the open issues from the cache" "gh calls after each: $r1_calls $r2_calls"

# An issue filed through the review's own path: gh issue create, then the clear line it wrote. The
# next review must see the new issue, not the cached list.
add_issue 4999 "The widget export drops lib/exporter.py last row"
cl="$(clear_line)"
if [ -n "$cl" ]; then
  bash -c "$cl" >/dev/null 2>&1
  note "lib/exporter.py drops the last row of every widget export"
  : > "$GH_CALLS"
  review > "$WORK/r3.out"
  [ "$(gh_calls)" = 1 ] \
    && check "#4478 after a clear, the next review reads the open issues again" ok \
    || check "#4478 after a clear, the next review reads the open issues again" "gh calls $(gh_calls)"
  grep -q "already #4999" "$(findings_file)" 2>/dev/null \
    && check "#4478 and a finding the newly filed issue covers is marked with it" ok \
    || check "#4478 and a finding the newly filed issue covers is marked with it" "$(grep 'exporter' "$(findings_file)" 2>/dev/null | head -n 2)"
else
  check "#4478 after a clear, the next review reads the open issues again" "the review wrote no clear line"
fi

# A list older than the window is read again.
: > "$GH_CALLS"
CLAUDE_ISSUE_LIST_CACHE_SECONDS=0 review > "$WORK/r4.out"
[ "$(gh_calls)" = 1 ] \
  && check "#4478 an open issue list older than its window is read again" ok \
  || check "#4478 an open issue list older than its window is read again" "gh calls $(gh_calls)"

# A cached list that cannot be read is a full lookup, and the findings still carry their issue.
LIST_DIR="$TMPDIR/claude-issue-lists"
for f in "$LIST_DIR"/*; do [ -f "$f" ] && printf '{"broken' > "$f"; done
: > "$GH_CALLS"
review > "$WORK/r5.out"
[ "$(gh_calls)" = 1 ] \
  && check "#4478 a cached issue list that cannot be read is read from gh" ok \
  || check "#4478 a cached issue list that cannot be read is read from gh" "gh calls $(gh_calls)"
grep -q "already #4999" "$(findings_file)" 2>/dev/null \
  && check "#4478 and the findings still carry the issue that covers them" ok \
  || check "#4478 and the findings still carry the issue that covers them" "no annotation"

# A list dated in the future is stale.
python3 - "$LIST_DIR" <<'PY'
import json, os, sys, time
names = os.listdir(sys.argv[1]) if os.path.isdir(sys.argv[1]) else []
for name in names:
    p = os.path.join(sys.argv[1], name)
    try:
        c = json.load(open(p))
    except Exception:
        continue
    c["fetched"] = time.time() + 3600
    json.dump(c, open(p, "w"))
PY
: > "$GH_CALLS"
review > "$WORK/r6.out"
[ "$(gh_calls)" = 1 ] \
  && check "#4478 a cached issue list dated in the future is read again" ok \
  || check "#4478 a cached issue list dated in the future is read again" "gh calls $(gh_calls)"

# A lookup that failed is never cached: the next review asks gh again.
rm -rf "$LIST_DIR"
: > "$GH_FAIL"
review > "$WORK/r7.out"
grep -q "OPEN ISSUES NOT READ" "$(findings_file)" 2>/dev/null \
  && check "#4478 a failed lookup says the open issues were not read" ok \
  || check "#4478 a failed lookup says the open issues were not read" "findings file has no such line"
rm -f "$GH_FAIL"
: > "$GH_CALLS"
review > "$WORK/r8.out"
[ "$(gh_calls)" = 1 ] && grep -q "already #4999" "$(findings_file)" 2>/dev/null \
  && check "#4478 a failed lookup is not cached, so the next review reads gh" ok \
  || check "#4478 a failed lookup is not cached, so the next review reads gh" "gh calls $(gh_calls)"

# ---------------------------------------------------------------------------
# The time: both caches warm, 600 other projects, gh as slow as the real call (1.5 to 2.2 s measured
# on 2026-12-09).
# ---------------------------------------------------------------------------
. "$DIR/lib/load-average.sh" 2>/dev/null
now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
export GH_DELAY=1.5
review >/dev/null
times=""
for r in 1 2 3; do
  t0="$(now_ms)"
  review >/dev/null
  t1="$(now_ms)"
  times="$times $(( t1 - t0 ))"
  echo "timing: $(tail -n 1 "$TIMING_LOG")"
done
median="$(printf '%s\n' $times | sort -n | sed -n 2p)"
load="$(load_average_one_minute 2>/dev/null)"
echo "timing: three warm reviews took$times ms, median $median ms, one minute load ${load:-unread}"
if [ "$median" -lt "$BUDGET_MS" ]; then
  check "#4478 a review with 600 other projects and warm caches ends in under 3 s" ok
elif [ -n "$load" ] && awk -v l="$load" -v c="$LOAD_CEILING" 'BEGIN { exit !(l > c) }'; then
  printf 'SUITE-PART-UNMEASURED %s\n' "#4478 the 3 s review budget: the median review took $median ms at a one minute load of $load, above the $LOAD_CEILING this budget is judged at"
else
  check "#4478 a review with 600 other projects and warm caches ends in under 3 s" "median $median ms at load ${load:-unread}"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
