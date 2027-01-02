#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPOOL_LIB="$DIR/lib/issue-spool.sh"

pass=0
fail=0
check() {
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

TMPROOT="$(mktemp -d)"
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-issue-spool-hands-off: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT
TMPROOT="$(cd "$TMPROOT" && pwd -P)"
export CLAUDE_TRANSCRIPT_ROOT="$TMPROOT/transcripts"
export TMPDIR="$TMPROOT/tmp"
mkdir -p "$TMPDIR" "$CLAUDE_TRANSCRIPT_ROOT/-proj"
unset CLAUDE_CODE_SESSION_ID

PROJ="$TMPROOT/project"
mkdir -p "$PROJ"
TESTER="$CLAUDE_TRANSCRIPT_ROOT/-proj/tester-z.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"a turn"}}' > "$TESTER"
printf '%s\n' '{"type":"user","message":{"content":"a turn"}}' > "$CLAUDE_TRANSCRIPT_ROOT/-proj/live-y.jsonl"

spool() {
  local home="$1" dir="$2" suite="$3" marked="$4"
  shift 4
  env -u CLAUDE_SUITE_RUN_ID -u CLAUDE_DETACHED_RUN -u CLAUDE_ISSUE_SPOOL_READ_KEYS \
    HOME="$home" CLAUDE_ISSUE_SPOOL_DIR="$dir" \
    ${suite:+CLAUDE_SUITE_RUN_ID="$suite"} ${marked:+CLAUDE_DETACHED_RUN="$marked"} \
    bash "$SPOOL_LIB" "$@"
}

snap() {
  local d
  for d in "$@"; do
    [ -d "$d" ] || { echo "absent $d"; continue; }
    ( cd "$d" && find . | LC_ALL=C sort && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum 2>/dev/null )
  done
}

plant() {
  local home="$1" root="$2" stamps="$3" key file now
  mkdir -p "$home" "$stamps/claude-issue-lists"
  printf '[]\n' > "$stamps/claude-issue-lists/issues-abc.json"
  spool "$home" "$root" "" "" note "$PROJ" "a note no session holds" "planter" >/dev/null 2>&1 || return 1
  key="$(spool "$home" "$root" "" "" key "$PROJ" 2>/dev/null)" || return 1
  file="${root:-$home/.claude-issue-spool}/$key.jsonl"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  {
    printf '{"ts":"%s","status":"found","agent":"a","cwd":"%s","findings":["a note of a session that ended"],"session":"ended-x","project":"%s"}\n' "$now" "$PROJ" "$key"
    printf '{"ts":"%s","status":"found","agent":"a","cwd":"%s","findings":["a note a live session holds"],"session":"live-y","project":"%s"}\n' "$now" "$PROJ" "$key"
    printf '{"ts":"%s","status":"error","agent":"a","cwd":"%s","error":"a fault of its own kind","project":"%s"}\n' "$now" "$PROJ" "$key"
    printf '{"ts":"%s","status":"unparsed","agent":"a","cwd":"%s","raw":"words nobody could parse","project":"%s"}\n' "$now" "$PROJ" "$key"
  } >> "$file"
  mkdir -p "${file%/*}/ended" && : > "${file%/*}/ended/ended-x"
  printf 'issue-spool seen v1\n%s\n' "live-y 0123456789ab" > "$stamps/${LEDGERS}abc.seen"
  mkdir -p "${file%/*}/seen"
  printf 'issue-spool seen v1\n%s\n' "spent-w ba9876543210" > "${file%/*}/seen/${LEDGERS}old.seen"
  touch -t 202601010000 "${file%/*}/seen/${LEDGERS}old.seen"
  spool "$home" "$root" "" "" pending "$PROJ" "$TESTER" "$stamps/review.stamp" >/dev/null 2>&1
  [ -s "$stamps/review.stamp" ]
}

LEDGERS="claude-issue-findings-"
FHOME="$TMPROOT/home"
REAL="$FHOME/.claude-issue-spool"
STAMPS="$TMPROOT/stamps"
if ! plant "$FHOME" "" "$STAMPS"; then
  planted="$(ls -la "$REAL" "$STAMPS" 2>&1)"
  check "the fixture spool was planted" "planting failed: ${planted:0:1500}"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 1
fi

KEY="$(spool "$FHOME" "" "" "" key "$PROJ")"
ARCHIVE_NAME="$KEY.filed.jsonl"

control() {
  local name="$1" home="$TMPROOT/control-$1" stamps="$TMPROOT/control-stamps-$1" before after rc
  shift
  plant "$home" "" "$stamps" || { check "control: the $name fixture was planted" "planting failed"; return; }
  before="$(snap "$home" "$stamps")"
  spool "$home" "" "" "" "$@" >/dev/null 2>&1; rc=$?
  after="$(snap "$home" "$stamps")"
  [ "$rc" -eq 0 ] && [ "$before" != "$after" ] \
    && check "control: with no mark, $name changes the spool" ok \
    || check "control: with no mark, $name changes the spool" "rc=$rc changed=$([ "$before" != "$after" ] && echo yes || echo no)"
}
control clear clear "$PROJ" "$TESTER"
control clear-with-stamp clear "$PROJ" "$TESTER" "$TMPROOT/control-stamps-clear-with-stamp/review.stamp"
control file-errors file-errors "$PROJ" "$TESTER"
control file-muted file-muted "$PROJ" "$TESTER"
control muted-sent muted-sent "$PROJ"
control keep-ledgers keep-ledgers "$TMPROOT/control-stamps-keep-ledgers" "$LEDGERS"
[ -s "$TMPROOT/control-keep-ledgers/.claude-issue-spool/seen/${LEDGERS}abc.seen" ] \
  && check "control: an unmarked keep-ledgers keeps the seen marks beside the spool" ok \
  || check "control: an unmarked keep-ledgers keeps the seen marks beside the spool" "no kept ledger"
control sweep-stamps sweep-stamps "$TMPROOT/control-stamps-sweep-stamps" "$LEDGERS"
[ ! -e "$TMPROOT/control-sweep-stamps/.claude-issue-spool/seen/${LEDGERS}old.seen" ] \
  && check "control: an unmarked sweep-stamps removes a spent seen ledger from the spool" ok \
  || check "control: an unmarked sweep-stamps removes a spent seen ledger from the spool" "the spent ledger is still there"
CH="$TMPROOT/control-clear-with-stamp/.claude-issue-spool"
filed="$(cat "$CH/$ARCHIVE_NAME" 2>&1)"
case "$filed" in
  *'a note of a session that ended'*) check "control: an unmarked clear files an ended session's note" ok ;;
  *) check "control: an unmarked clear files an ended session's note" "archive: ${filed:0:600}" ;;
esac
held="$(grep -s 'a note a live session holds' "$CH/$KEY.jsonl")"
case "$held" in
  *tester-z*) check "control: an unmarked clear marks a live session's note as seen" ok ;;
  *) check "control: an unmarked clear marks a live session's note as seen" "pending: ${held:0:600}" ;;
esac

refused() {
  local who="$1" suite="$2" marked="$3" name="$4" names="$5" home="${HOME_AS:-$FHOME}" dir="${DIR_AS:-}" before after out rc moved
  shift 5
  before="$(snap "$FHOME" "$STAMPS")"
  out="$(spool "$home" "$dir" "$suite" "$marked" "$@" 2>&1 >/dev/null)"; rc=$?
  after="$(snap "$FHOME" "$STAMPS")"
  [ "$rc" -eq 3 ] && check "$who: $name exits 3" ok || check "$who: $name exits 3" "rc=$rc said=$out"
  moved="$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after"))"
  [ "$before" = "$after" ] && check "$who: $name leaves the spool, the filed copies and the seen marks as they were" ok \
    || check "$who: $name leaves the spool, the filed copies and the seen marks as they were" "${moved:0:800}"
  case "$out" in *"$names"*) check "$who: $name says why" ok ;; *) check "$who: $name says why" "said: $out" ;; esac
  case "$out" in *"still pending"*) check "$who: $name says the notes are still pending" ok ;; *) check "$who: $name says the notes are still pending" "said: $out" ;; esac
}
settles() {
  local who="$1" suite="$2" marked="$3" names="$4"
  refused "$who" "$suite" "$marked" clear "$names" clear "$PROJ" "$TESTER"
  refused "$who" "$suite" "$marked" "clear with a stamp" "$names" clear "$PROJ" "$TESTER" "$STAMPS/review.stamp"
  refused "$who" "$suite" "$marked" file-errors "$names" file-errors "$PROJ" "$TESTER"
  refused "$who" "$suite" "$marked" file-muted "$names" file-muted "$PROJ" "$TESTER"
  refused "$who" "$suite" "$marked" muted-sent "$names" muted-sent "$PROJ"
  refused "$who" "$suite" "$marked" keep-ledgers "$names" keep-ledgers "$STAMPS" "$LEDGERS"
  refused "$who" "$suite" "$marked" sweep-stamps "$names" sweep-stamps "$STAMPS" "$LEDGERS"
}
settles "a marked session" "" 1 CLAUDE_DETACHED_RUN
settles "a suite" suite-x "" "CLAUDE_SUITE_RUN_ID=suite-x"
settles "a marked session under a suite" suite-x 1 "CLAUDE_SUITE_RUN_ID=suite-x"

ln -s "$REAL" "$TMPROOT/spool-link"
ln -s "$FHOME" "$TMPROOT/home-link"
DIR_AS="$TMPROOT/spool-link" settles "a marked session, the real spool behind a link" "" 1 CLAUDE_DETACHED_RUN
DIR_AS="$TMPROOT/spool-link" settles "a suite, the real spool behind a link" suite-x "" "CLAUDE_SUITE_RUN_ID=suite-x"
HOME_AS="$TMPROOT/home-link" DIR_AS="$REAL" settles "a marked session, its home behind a link" "" 1 CLAUDE_DETACHED_RUN
out="$(spool "$FHOME" "$TMPROOT/spool-link" suite-x "" note "$PROJ" "a suite's note through a link" "suite" 2>&1)"; rc=$?
[ "$rc" -eq 3 ] && ! grep -rqs "a suite's note through a link" "$REAL" \
  && check "a suite: a note into the real spool behind a link is refused" ok \
  || check "a suite: a note into the real spool behind a link is refused" "rc=$rc said=$out"
out="$(spool "$FHOME" "$TMPROOT/spool-link" suite-x "" mark-ended via-link 2>&1)"; rc=$?
[ "$rc" -eq 3 ] && [ ! -e "$REAL/ended/via-link" ] \
  && check "a suite: an ended mark in the real spool behind a link is refused" ok \
  || check "a suite: an ended mark in the real spool behind a link is refused" "rc=$rc said=$out"

out="$(spool "$FHOME" "" suite-x "" note "$PROJ" "a plain note of a suite" "suite" 2>&1)"; rc=$?
[ "$rc" -eq 3 ] && ! grep -rqs "a plain note of a suite" "$REAL" && case "$out" in *refusing*) true ;; *) false ;; esac \
  && check "a suite: a note into the real spool is refused" ok \
  || check "a suite: a note into the real spool is refused" "rc=$rc said=$out"
out="$(spool "$FHOME" "" suite-x "" mark-ended suite-end 2>&1)"; rc=$?
[ "$rc" -eq 3 ] && [ ! -e "$REAL/ended/suite-end" ] \
  && check "a suite: an ended mark in the real spool is refused" ok \
  || check "a suite: an ended mark in the real spool is refused" "rc=$rc said=$out"

out="$(spool "$FHOME" "" "" 1 note "$PROJ" "a headless job's finding" "job" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "a marked session: note exits 0" ok || check "a marked session: note exits 0" "rc=$rc said=$out"
shown="$(spool "$FHOME" "" "" "" pending "$PROJ" "$TESTER" 2>/dev/null)"
case "$shown" in *"a headless job's finding"*) check "a marked session: its note is pending for the next review" ok ;;
  *) check "a marked session: its note is pending for the next review" "pending showed: ${shown:0:600}" ;; esac
out="$(spool "$FHOME" "" "" 1 mark-ended marked-end 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ -e "$REAL/ended/marked-end" ] \
  && check "a marked session: its own ended mark is written" ok \
  || check "a marked session: its own ended mark is written" "rc=$rc said=$out"

EH="$TMPROOT/empty-mark"
plant "$EH" "" "$TMPROOT/empty-mark-stamps" || check "the empty mark fixture was planted" "planting failed"
env -u CLAUDE_SUITE_RUN_ID HOME="$EH" CLAUDE_ISSUE_SPOOL_DIR="" CLAUDE_DETACHED_RUN="" bash "$SPOOL_LIB" clear "$PROJ" "$TESTER" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 0 ] && [ -s "$EH/.claude-issue-spool/$ARCHIVE_NAME" ] \
  && check "an empty CLAUDE_DETACHED_RUN is no mark: the clear files" ok \
  || check "an empty CLAUDE_DETACHED_RUN is no mark: the clear files" "rc=$rc"

own() {
  local who="$1" suite="$2" marked="$3" name="$4" root="$TMPROOT/own-$5" rc out
  shift 5
  plant "$FHOME" "$root" "$TMPROOT/own-stamps-${root##*/}" || { check "$who: the fixture for $name was planted" "planting failed"; return; }
  out="$(spool "$FHOME" "$root" "$suite" "$marked" "$@" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] && check "$who: $name in a spool folder of its own exits 0" ok \
    || check "$who: $name in a spool folder of its own exits 0" "rc=$rc said=$out"
}
n=0
for who in marked suite; do
  case "$who" in marked) s=""; m=1 ;; *) s=suite-x; m="" ;; esac
  n=$((n + 1)); own "$who" "$s" "$m" clear "$n" clear "$PROJ" "$TESTER"
  [ -s "$TMPROOT/own-$n/$ARCHIVE_NAME" ] && check "$who: that clear filed" ok || check "$who: that clear filed" "no archive in $TMPROOT/own-$n"
  n=$((n + 1)); own "$who" "$s" "$m" file-errors "$n" file-errors "$PROJ" "$TESTER"
  grep -qs 'a fault of its own kind' "$TMPROOT/own-$n/$ARCHIVE_NAME" && check "$who: that file-errors filed" ok || check "$who: that file-errors filed" "no such record in the archive"
  n=$((n + 1)); own "$who" "$s" "$m" file-muted "$n" file-muted "$PROJ" "$TESTER"
  grep -qs 'words nobody could parse' "$TMPROOT/own-$n/$ARCHIVE_NAME" && check "$who: that file-muted filed" ok || check "$who: that file-muted filed" "no such record in the archive"
  n=$((n + 1)); own "$who" "$s" "$m" muted-sent "$n" muted-sent "$PROJ"
  [ -n "$(find "$TMPROOT/own-$n/muted" -name '*.stamp' 2>/dev/null)" ] && check "$who: that muted-sent wrote its stamp" ok || check "$who: that muted-sent wrote its stamp" "no stamp under $TMPROOT/own-$n/muted"
  n=$((n + 1)); own "$who" "$s" "$m" note "$n" note "$PROJ" "a note in a spool of its own" "own"
  n=$((n + 1)); own "$who" "$s" "$m" keep-ledgers "$n" keep-ledgers "$TMPROOT/own-stamps-own-$n" "$LEDGERS"
  [ -s "$TMPROOT/own-$n/seen/${LEDGERS}abc.seen" ] && check "$who: that keep-ledgers kept the marks" ok || check "$who: that keep-ledgers kept the marks" "no kept ledger under $TMPROOT/own-$n/seen"
  n=$((n + 1)); own "$who" "$s" "$m" sweep-stamps "$n" sweep-stamps "$TMPROOT/own-stamps-own-$n" "$LEDGERS"
  [ ! -e "$TMPROOT/own-$n/seen/${LEDGERS}old.seen" ] && check "$who: that sweep-stamps removed the spent ledger" ok || check "$who: that sweep-stamps removed the spent ledger" "it is still under $TMPROOT/own-$n/seen"
done

CACHE="$REAL/read-keys-cache.json"
rm -f "$CACHE"
spool "$FHOME" "$TMPROOT/spool-link" suite-x "" pending "$PROJ" "$TESTER" >/dev/null 2>&1
[ ! -e "$CACHE" ] && check "a suite: a read of the real spool behind a link writes no cache of its keys there" ok \
  || check "a suite: a read of the real spool behind a link writes no cache of its keys there" "the cache was written"
HOME_AS_LINK="$TMPROOT/home-link"
spool "$HOME_AS_LINK" "$REAL" suite-x "" pending "$PROJ" "$TESTER" >/dev/null 2>&1
[ ! -e "$CACHE" ] && check "a suite: a read of the real spool, its home behind a link, writes no cache of its keys there" ok \
  || check "a suite: a read of the real spool, its home behind a link, writes no cache of its keys there" "the cache was written"
spool "$FHOME" "$TMPROOT/spool-link" "" "" pending "$PROJ" "$TESTER" >/dev/null 2>&1
[ -s "$CACHE" ] && check "control: the same read with no suite writes the cache" ok \
  || check "control: the same read with no suite writes the cache" "no cache at $CACHE"

mkdir -p "$TMPROOT/only-bash" "$TMPROOT/sem-own"
ln -s /bin/bash "$TMPROOT/only-bash/bash"
sem() {
  local home="$1" dir="$2" suite="$3" path="${4:-$PATH}"
  env -u CLAUDE_SUITE_RUN_ID -u CLAUDE_DETACHED_RUN HOME="$home" CLAUDE_ISSUE_SPOOL_DIR="$dir" PATH="$path" \
    ${suite:+CLAUDE_SUITE_RUN_ID="$suite"} SEM_LIB="$DIR/lib/spool-end-marker.sh" \
    /bin/bash -c '. "$SEM_LIB" && sem_paths && printf "%s|%s" "$SEM_SPOOL_FILE" "$SEM_TMP_FILE"'
}
sem_none() {
  local name="$1" got
  shift
  got="$(sem "$@" 2>&1)"
  [ "$got" = "|" ] && check "the session end marker: $name, so no marker is placed or taken" ok \
    || check "the session end marker: $name, so no marker is placed or taken" "paths: $got"
}
sem_some() {
  local name="$1" want="$2" got
  shift 2
  got="$(sem "$@" 2>&1)"
  case "$got" in "$want/session-end-failed|"?*) check "the session end marker: $name, so the marker has its place" ok ;;
    *) check "the session end marker: $name, so the marker has its place" "paths: $got" ;; esac
}
sem_none "a suite with the spool left at its real place" "$FHOME" "" suite-x
sem_none "a suite with the real spool behind a link" "$FHOME" "$TMPROOT/spool-link" suite-x
sem_none "a suite with the real spool named through a home behind a link" "$TMPROOT/home-link" "$REAL" suite-x
sem_none "a suite with a spool not made yet and no python3 to follow links" "$FHOME" "$TMPROOT/sem-unmade" suite-x "$TMPROOT/only-bash"
sem_none "a suite with the real spool behind a link and no python3" "$FHOME" "$TMPROOT/spool-link" suite-x "$TMPROOT/only-bash"
sem_some "a suite with a spool of its own and no python3" "$TMPROOT/sem-own" "$FHOME" "$TMPROOT/sem-own" suite-x "$TMPROOT/only-bash"
sem_some "a suite with a spool of its own" "$TMPROOT/sem-own" "$FHOME" "$TMPROOT/sem-own" suite-x
sem_some "no suite, the real spool behind a link" "$TMPROOT/spool-link" "$FHOME" "$TMPROOT/spool-link" ""
sem_some "no suite, the spool at its real place" "$REAL" "$FHOME" "" ""

mkdir -p "$TMPROOT/no-python"
unresolved_clear() {
  /usr/bin/env -u CLAUDE_SUITE_RUN_ID PATH="$TMPROOT/no-python" HOME="$FHOME" CLAUDE_ISSUE_SPOOL_DIR="$1" CLAUDE_DETACHED_RUN=1 /bin/bash "$SPOOL_LIB" clear "$PROJ" "$TESTER" 2>&1 >/dev/null
}
out="$(unresolved_clear "$TMPROOT/spool-unmade")"; rc=$?
[ "$rc" -eq 3 ] && [ ! -e "$TMPROOT/spool-unmade" ] && case "$out" in *"could not be told"*"still pending"*) true ;; *) false ;; esac \
  && check "a marked session: with a spool not made yet and no python3 to follow links, a clear is refused, and says it could not tell" ok \
  || check "a marked session: with a spool not made yet and no python3 to follow links, a clear is refused, and says it could not tell" "rc=$rc said=$out"
before="$(snap "$REAL")"
out="$(unresolved_clear "$TMPROOT/spool-link")"; rc=$?
after="$(snap "$REAL")"
[ "$rc" -eq 3 ] && [ "$before" = "$after" ] && case "$out" in *"the real spool"*"still pending"*) true ;; *) false ;; esac \
  && check "a marked session: the real spool behind a link is told with no python3, and a clear is refused" ok \
  || check "a marked session: the real spool behind a link is told with no python3, and a clear is refused" "rc=$rc said=$out"
plant "$FHOME" "$TMPROOT/own-no-python" "$TMPROOT/own-stamps-no-python" || check "the fixture for a spool of its own with no python3 was planted" "planting failed"
out="$(unresolved_clear "$TMPROOT/own-no-python")"; rc=$?
case "$rc|$out" in 3\|*|*"could not be told"*|*"refusing to"*) check "a marked session: a spool of its own is told from the real one with no python3" "rc=$rc said=$out" ;;
  *) check "a marked session: a spool of its own is told from the real one with no python3" ok ;; esac

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
