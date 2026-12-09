#!/usr/bin/env bash
# The end of turn issue review with 600 other projects' spool files and transcript folders
# (claude-config#4478): the spool keys and the open issue list are cached between reviews, never at
# the cost of a finding or an issue, and a review with both caches warm ends in under 3 seconds.
#
# The cases on the caches assert counts (files parsed, gh calls), which do not depend on how busy
# the Mac is. The one timing case judges the review against 3 seconds only where the one minute load
# is at most LOAD_CEILING; on a busier Mac the time is reported as not measured, never as a failure
# (L411).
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
# These cases judge which list and which keys a review reads, not whether it fits its limit, so the
# open issue lookup is not cut short by the limit's deadline on a busy Mac.
export CLAUDE_ISSUE_REVIEW_LIMIT=600
TIMING_LOG="$TMPDIR/claude-issue-review-timing.log"

FOLDERS=600
# Warm reviews took about 1 s at load 15 to 64 and about 2.5 s at load 165 to 197 (measured on
# 2026-12-09, 600 folders), so 3 s is judged
# only up to here, where it holds with room to spare.
LOAD_CEILING=100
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
                                 "cwd": "/nonexistent/project-%03d" % i,
                                 "findings": ["project %d finding %d about lib/thing%d.py" % (i, j, j)],
                                 "session": sess, "project": sha12("/nonexistent/project-%03d" % i)}) + "\n")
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
OTHER_FILE="$(ls "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl)"; OTHER_FILE="${OTHER_FILE%%$'\n'*}"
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
# A checkout holding its own list answers with it, as gh answers for the repository it runs in.
if [ -f "$PWD/.gh-issues.json" ]; then cat "$PWD/.gh-issues.json"; else cat "$GH_ISSUES"; fi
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
findings_file() { local f; f="$(ls "$TMPDIR"/claude-issue-findings-*.me-session-0000.txt 2>/dev/null)"; printf '%s' "${f%%$'\n'*}"; }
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

# A file changed in place at the same length, as a tool rewriting one record's stamp would: its inode
# and size stay as they were and only its times move, and the change is still seen.
inplace() { # inplace <from key> <to key>: swap the first stamp naming <from> for <to>, in place
  python3 - "$OTHER_FILE" "$1" "$2" <<'PY'
import os, sys
path, old, new = sys.argv[1], sys.argv[2].encode(), sys.argv[3].encode()
with open(path, "r+b") as fh:
    data = fh.read()
    at = data.find(b'"project": "' + old + b'"')
    if at < 0 or len(old) != len(new):
        sys.exit(1)
    fh.seek(at + len(b'"project": "'))
    fh.write(new)
PY
}
OTHER_PROJ_KEY="$(python3 -c 'import json, sys; print(json.loads(open(sys.argv[1]).readline())["project"])' "$OTHER_FILE")"
read_keys >/dev/null
ip_before="$(ls -i "$OTHER_FILE" | awk '{ print $1 }') $(wc -c < "$OTHER_FILE" | tr -d ' ')"
if inplace "$OTHER_PROJ_KEY" "$MY_DIR_KEY"; then
  ip_after="$(ls -i "$OTHER_FILE" | awk '{ print $1 }') $(wc -c < "$OTHER_FILE" | tr -d ' ')"
  inplace_keys="$(read_keys)"
  if [ "$ip_before" != "$ip_after" ]; then
    check "#4478 a stamp changed in place at the same length is read at once" "the fixture moved the file's inode or size ($ip_before then $ip_after), so this is not the case under test"
  else
    case " $inplace_keys" in
      *" $OTHER_KEY "*) check "#4478 a stamp changed in place at the same length is read at once" ok ;;
      *) check "#4478 a stamp changed in place at the same length is read at once" "keys [$inplace_keys] lack $OTHER_KEY" ;;
    esac
  fi
  inplace "$MY_DIR_KEY" "$OTHER_PROJ_KEY"
  case " $(read_keys)" in
    *" $OTHER_KEY "*) check "#4478 and changed back in place, it is no longer read" "still read" ;;
    *) check "#4478 and changed back in place, it is no longer read" ok ;;
  esac
else
  check "#4478 a stamp changed in place at the same length is read at once" "the fixture could not rewrite $OTHER_FILE in place"
fi

# A cache that cannot be read is a full read, never an empty answer: with a record of this project's
# in another project's file, the full answer names that file too.
KEYS_CACHE="$(ls -a "$CLAUDE_ISSUE_SPOOL_DIR" | grep -i 'cache')"; KEYS_CACHE="${KEYS_CACHE%%$'\n'*}"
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
    || check "#4478 and a finding the newly filed issue covers is marked with it" "$(grep -m 2 'exporter' "$(findings_file)" 2>/dev/null)"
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

# Two checkouts whose repositories hold different issues on the same subject: each review is marked
# from its own checkout's list, and a list kept for one is never served to the other.
TWO_LISTS="$WORK/two-lists"
CA="$WORK/checkout-a"; CB="$WORK/checkout-b"
mkdir -p "$CA" "$CB" "$TWO_LISTS"
git -C "$CA" init -q 2>/dev/null
git -C "$CB" init -q 2>/dev/null
printf '%s' '[{"number": 7001, "title": "lib/alpha.py loses the alpha cache entry on rename", "body": "lib/alpha.py"}]' > "$CA/.gh-issues.json"
printf '%s' '[{"number": 7002, "title": "lib/alpha.py loses the alpha cache entry on rename", "body": "lib/alpha.py"}]' > "$CB/.gh-issues.json"
two_finding="FINDING (scale-suite): lib/alpha.py loses the alpha cache entry on rename"
match_in() { # match_in <checkout>: the finding as the review's matcher marks it there
  printf '%s\n' "$two_finding" | CLAUDE_ISSUE_LIST_CACHE_DIR="$TWO_LISTS" GH_DELAY=0 \
    python3 "$DIR/lib/match-open-issues.py" "$1" 2>/dev/null
}
: > "$GH_CALLS"
two_a1="$(match_in "$CA")"
two_b="$(match_in "$CB")"
two_a2="$(match_in "$CA")"
case "$two_a1|$two_b|$two_a2" in
  *"#7001"*"|"*"#7002"*"|"*"#7001"*) check "#4478 each checkout's findings are marked from its own kept issue list" ok ;;
  *) check "#4478 each checkout's findings are marked from its own kept issue list" "a [$two_a1] b [$two_b] a again [$two_a2]" ;;
esac
case "$two_b" in
  *"#7001"*) check "#4478 one checkout's kept list is never served to another" "b was marked [$two_b]" ;;
  *) check "#4478 one checkout's kept list is never served to another" ok ;;
esac
[ "$(gh_calls)" = 2 ] \
  && check "#4478 and the first checkout's second look is served from its own kept list" ok \
  || check "#4478 and the first checkout's second look is served from its own kept list" "gh calls $(gh_calls)"

# The review's sweep removes kept issue lists and half written cache copies once they are older than
# the ownership window, and leaves fresh ones, the keys cache itself and anything not its own.
SW="$WORK/sweep"; SW_SPOOL="$WORK/sweep-spool"
mkdir -p "$SW/claude-issue-lists" "$SW_SPOOL"
for f in "$SW/claude-issue-lists/issues-0123456789abcdef.json" "$SW/claude-issue-lists/issues-0123456789abcdef.json.77.tmp" \
  "$SW/claude-issue-lists/issues-fedcba9876543210.json" "$SW/claude-issue-lists/notes.json" \
  "$SW_SPOOL/read-keys-cache.json.88.tmp" "$SW_SPOOL/read-keys-cache.json"; do
  printf '{}' > "$f"
done
python3 - "$SW" "$SW_SPOOL" <<'PY'
import os, sys, time
old = time.time() - 8 * 86400
for p in ("claude-issue-lists/issues-0123456789abcdef.json", "claude-issue-lists/issues-0123456789abcdef.json.77.tmp",
          "claude-issue-lists/notes.json"):
    os.utime(os.path.join(sys.argv[1], p), (old, old))
for p in ("read-keys-cache.json.88.tmp", "read-keys-cache.json"):
    os.utime(os.path.join(sys.argv[2], p), (old, old))
PY
sw_said="$(CLAUDE_ISSUE_SPOOL_DIR="$SW_SPOOL" bash "$LIB" sweep-stamps "$SW" "claude-issue-findings-" 2>&1)"
sw_left="$(ls "$SW/claude-issue-lists" "$SW_SPOOL" | tr '\n' ' ')"
{ [ ! -e "$SW/claude-issue-lists/issues-0123456789abcdef.json" ] && [ ! -e "$SW/claude-issue-lists/issues-0123456789abcdef.json.77.tmp" ] \
    && [ ! -e "$SW_SPOOL/read-keys-cache.json.88.tmp" ]; } \
  && check "#4478 the sweep removes old kept issue lists and half written cache copies" ok \
  || check "#4478 the sweep removes old kept issue lists and half written cache copies" "left [$sw_left] said [$sw_said]"
{ [ -f "$SW/claude-issue-lists/issues-fedcba9876543210.json" ] && [ -f "$SW/claude-issue-lists/notes.json" ] \
    && [ -f "$SW_SPOOL/read-keys-cache.json" ]; } \
  && check "#4478 and leaves a fresh list, the keys cache and files not its own" ok \
  || check "#4478 and leaves a fresh list, the keys cache and files not its own" "left [$sw_left]"
case "$sw_said" in
  *"removed 3 "*) check "#4478 and says how many it removed" ok ;;
  *) check "#4478 and says how many it removed" "said [$sw_said]" ;;
esac

# ---------------------------------------------------------------------------
# The time: both caches warm, 600 other projects, and a gh stand in about as slow as the real call.
# The hard checks are the counts: no spool file parsed and no gh call while nothing changed.
# ---------------------------------------------------------------------------
. "$DIR/lib/load-average.sh" 2>/dev/null
now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
export GH_DELAY=1.5
review >/dev/null
load_before="$(load_average_one_minute 2>/dev/null)"
: > "$GH_CALLS"
: > "$KEYS_TRACE"
times=""
for r in 1 2 3; do
  t0="$(now_ms)"
  review >/dev/null
  t1="$(now_ms)"
  times="$times $(( t1 - t0 ))"
  echo "timing: $(tail -n 1 "$TIMING_LOG")"
done
load_after="$(load_average_one_minute 2>/dev/null)"
[ "$(gh_calls)" = 0 ] \
  && check "#4478 three warm reviews with 600 other projects make no gh call" ok \
  || check "#4478 three warm reviews with 600 other projects make no gh call" "gh calls $(gh_calls)"
# Each review rewrites this project's own file as it settles (file-errors), so the next review parses
# that one file again; none of the 600 others is parsed.
warm_most="$(awk '{ sub(/^parsed=/, "", $1); if ($1 + 0 > n) n = $1 + 0 } END { print n + 0 }' "$KEYS_TRACE" 2>/dev/null)"
warm_reads="$(grep -c . "$KEYS_TRACE" 2>/dev/null || true)"
[ "${warm_reads:-0}" -ge 3 ] && [ "$warm_most" -le 1 ] \
  && check "#4478 three warm reviews with 600 other projects parse none of the other projects' files" ok \
  || check "#4478 three warm reviews with 600 other projects parse none of the other projects' files" "key reads ${warm_reads:-0}, most files parsed by one read $warm_most: $(tr '\n' ';' < "$KEYS_TRACE")"
median="$(printf '%s\n' $times | sort -n | sed -n 2p)"
# The busier of the two readings decides whether the time can be judged here.
load="$(printf '%s\n%s\n' "$load_before" "$load_after" | sort -n | tail -n 1)"
echo "timing: three warm reviews took$times ms, median $median ms, one minute load ${load_before:-unread} then ${load_after:-unread}"
if [ -z "$load_before" ] || [ -z "$load_after" ]; then
  printf 'SUITE-PART-UNMEASURED %s\n' "#4478 the 3 s review budget: the load average could not be read, so the median of $median ms cannot be judged"
elif awk -v l="$load" -v c="$LOAD_CEILING" 'BEGIN { exit !(l > c) }'; then
  printf 'SUITE-PART-UNMEASURED %s\n' "#4478 the 3 s review budget: the median review took $median ms at a one minute load of $load, above the $LOAD_CEILING this budget is judged at"
elif [ "$median" -lt "$BUDGET_MS" ]; then
  check "#4478 a review with 600 other projects and warm caches ends in under 3 s" ok
else
  check "#4478 a review with 600 other projects and warm caches ends in under 3 s" "median $median ms at load $load"
fi

# A spool folder that cannot be listed is a failure read-keys reports, never "nothing pending".
UL_SPOOL="$WORK/unlistable-spool"
mkdir -p "$UL_SPOOL"
: > "$UL_SPOOL/other.jsonl"
chmod 000 "$UL_SPOOL"
ul_rc=0
ul_listable=no
ls "$UL_SPOOL" > /dev/null 2>&1 && ul_listable=yes
CLAUDE_ISSUE_SPOOL_DIR="$UL_SPOOL" bash "$LIB" read-keys "$PROJ" "$TRANSCRIPT" > "$WORK/ul.out" 2> "$WORK/ul.err" || ul_rc=$?
chmod 755 "$UL_SPOOL"
if [ "$ul_listable" = yes ]; then
  # Run as root, or on a filesystem that ignores the mode, the folder can still be listed.
  printf 'SUITE-PART-UNMEASURED %s\n' "#4478 read-keys on a spool that cannot be listed: chmod 000 did not stop this user listing it"
elif [ "$ul_rc" -ne 0 ]; then
  check "#4478 read-keys fails when the spool folder cannot be listed" ok
else
  check "#4478 read-keys fails when the spool folder cannot be listed" "exit 0, said: $(cat "$WORK/ul.err" 2>/dev/null)"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
