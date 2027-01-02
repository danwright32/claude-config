#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

export GIT_ALLOW_PROTOCOL=file
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
unset GIT_EXTERNAL_DIFF
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/push-gate-reader-count.sh"
HOOKS="$DIR/../payload/hooks"
GATES=(check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh check-doc-issue-refs.sh lessons-advisory.sh)
WORK="$(mktemp -d "${TMPDIR:-/tmp}/push-gate-reader-count-test.XXXXXXXX")" || exit 1
WORK="$(cd "$WORK" && pwd -P)"
case "${WORK%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;; esac
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1800}"; fi; }
check_not(){ if [[ "$3" == *"$2"* ]]; then bad "$1"; echo "  expected not to contain: $2"; else ok; fi; }
check_eq(){ if [[ "$2" == "$3" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:1800}"; fi; }

quiet_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git "$@"; }
commit_in() {
  local repo="$1" subject="$2"
  quiet_git -C "$repo" add -A >/dev/null 2>&1
  quiet_git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$subject" >/dev/null 2>&1
}
plain_repo() {
  local repo="$1" subject
  shift
  mkdir -p "$repo/app"
  quiet_git -C "$repo" init -q -b main
  printf 'zero\n' > "$repo/app/secretfile.txt"
  commit_in "$repo" zero
  for subject in "$@"; do
    printf '%s\n' "$subject" >> "$repo/app/secretfile.txt"
    commit_in "$repo" "$subject"
  done
}

stand_ins() {
  local dir="$1" gate
  mkdir -p "$dir"
  cat > "$dir/stand-in" <<'STAND'
#!/usr/bin/env bash
dir="$(cd "$(dirname "$0")" && pwd)"
gate="$(basename "$0")"
cwd="$(sed -n 's/.*"cwd":"\([^"]*\)".*/\1/p')"
subject="$(git -C "$cwd" log -1 --format=%s HEAD 2>/dev/null)"
printf '%s %s %s\n' "$gate" "$subject" "$(cat "$cwd/.git/objects/info/alternates" 2>/dev/null)" >> "$dir/asked.log"
behavior="$(awk -v g="$gate" -v s="$subject" '$1 == g && $2 == s { print $3 }' "$dir/rules")"
case "$behavior" in
  refuse) echo "PUSH BLOCKED: a finding" >&2; exit 2 ;;
  reworded) echo "PUSH BLOCKED: the same finding in other words" >&2; exit 2 ;;
  unread) echo "PUSH BLOCKED: $gate could not read the repository, so the commits were not judged" >&2; exit 2 ;;
  say) echo "LESSONS ADVISORY: a finding" ;;
  did-not-read) echo "LESSONS ADVISORY DID NOT RUN: lessons-advisory.sh could not read what the commits change, so this push was not checked" ;;
  did-not-run) echo "LESSONS ADVISORY DID NOT RUN: lessons-advisory.sh found no lessons file" ;;
  words)
    if [ "$gate" = lessons-advisory.sh ]; then cat "$dir/words.$gate.$subject"; exit 0; fi
    cat "$dir/words.$gate.$subject" >&2; exit 2 ;;
  skipped) cat "$dir/skipped.$gate" >&2 ;;
  crash) exit 1 ;;
  lock) rmdir "$TMPDIR" && : > "$TMPDIR" && chmod a-w "${TMPDIR%/*}" ;;
  leftover) kept="$(cat "$dir/work-folder")/kept"; mkdir "$kept" && : > "$kept/file" && chmod a-w "$kept" ;;
  kept-fixed) chmod a-w "$(cat "$dir/results")"/*.tsv ;;
  fixed-*) chmod a-w "${TMPDIR%/*}/${behavior#fixed-}" ;;
  shut-*) chmod 000 "${TMPDIR%/*}/${behavior#shut-}" ;;
  gone-*) rm -f "${TMPDIR%/*}/${behavior#gone-}" ;;
  hang) sleep "$(cat "$dir/hang-seconds")" ;;
esac
exit 0
STAND
  for gate in "${GATES[@]}"; do cp "$dir/stand-in" "$dir/$gate"; chmod +x "$dir/$gate"; done
  : > "$dir/rules"
  : > "$dir/asked.log"
}

M="$WORK/main-hooks"; B="$WORK/branch-hooks"
stand_ins "$M"; stand_ins "$B"
. "$HOOKS/lib/wall-yardstick.sh" || {
  echo "FAIL: $(basename "$0"): lib/wall-yardstick.sh is missing, so the time a stand in is stopped at cannot be fitted to how loaded this machine is. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
STOP_AT="$(wall_deadline 10)"
STOP_SOON="$(wall_deadline 5)"
for copy in "$M" "$B"; do printf '%s\n' "$((STOP_AT * 10))" > "$copy/hang-seconds"; done
run_count() {
  local results="$1"
  shift
  out="$(bash "$TOOL" --results "$results" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" "$@" 2>&1)"; rc=$?
}
snapshot() {
  (cd "$1" && find . | LC_ALL=C sort | cksum)
  quiet_git -C "$1" for-each-ref
  quiet_git -C "$1" config --local --list
  quiet_git -C "$1" rev-parse HEAD
  quiet_git -C "$1" stash list
  cksum "$1/app/secretfile.txt" | cut -d ' ' -f 1,2
}

REPO="$WORK/checkout-named-secretrepo"
plain_repo "$REPO" one two three four
quiet_git -C "$REPO" checkout -q -b secretbranch
printf '%s\n' "check-style-guide.sh two refuse" "check-style-guide.sh three refuse" "check-deferrals.sh two refuse" \
  "check-doc-issue-refs.sh four refuse" "lessons-advisory.sh four did-not-run" > "$M/rules"
printf '%s\n' "check-style-guide.sh two refuse" "check-deferrals.sh two refuse" "check-deferrals.sh three refuse" \
  "check-grep-quiet-invert.sh one unread" "check-grep-quiet-invert.sh three crash" "check-doc-issue-refs.sh four reworded" \
  "lessons-advisory.sh one say" "lessons-advisory.sh two did-not-read" "lessons-advisory.sh four did-not-run" > "$B/rules"
before="$(snapshot "$REPO")"
run_count "$WORK/results-a" "$REPO"
after="$(snapshot "$REPO")"

check_eq "a push main's copy refuses and the other allows ends the count with exit 1" "1" "$rc"
check "every range but the first commit is asked" "merged ranges asked: 4 (could not be placed: 0)" "$out"
check "one push is asked for each range and hook" "pushes asked, one for each range and hook: 20" "$out"
check "the same verdict is counted, and the same verdict in other words within it" "same verdict: 13 (of those, said in other words: 1)" "$out"
check "a push only the compared copy refuses is newly refused" "newly refused: 2" "$out"
check "a push only main's copy refuses is newly allowed" "newly allowed: 1" "$out"
check "a push the compared copy could not read is unread, in a refusing hook and in the advisory" "unread: 2" "$out"
check "a hook that ends another way is counted apart" "differing some other way: 1" "$out"
check "the style hook is counted apart" "  style: asked 4, same 3 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "the deferral hook is counted apart" "  deferrals: asked 4, same 3 (other words 0), newly refused 1, newly allowed 0, unread 0, out of time 0, other 0" "$out"
check "the grep hook is counted apart" "  quiet inverted grep: asked 4, same 2 (other words 0), newly refused 0, newly allowed 0, unread 1, out of time 0, other 1" "$out"
check "the doc hook is counted apart" "  doc issue references: asked 4, same 4 (other words 1), newly refused 0, newly allowed 0, unread 0, out of time 0, other 0" "$out"
check "a push neither copy judged is counted as that" "judged by neither copy: 1" "$out"
check "the advisory is counted apart, and one that did not run for a reason of its own in both copies judged nothing" "  lessons advisory: asked 4, same 1 (other words 0), newly refused 1, newly allowed 0, unread 1, out of time 0, other 0, judged by neither 1" "$out"
check_eq "the count changes nothing in the repository it is given" "$before" "$after"
check_eq "the repository is left on the branch it was on" "secretbranch" "$(quiet_git -C "$REPO" branch --show-current)"

TEMPLATE='repositories given: N (not a repository: N, could not be counted: N)
repositories given a second time and left out: N
checkouts holding a local git setting of #N or a replace ref: N
checkouts whose local git settings could not be read: N
checkouts whose main branch marks a file that starts as text binary by a committed rule: N
checkouts whose main branch sends a file through a converter this Mac has set: N
checkouts whose committed rules could not be read: N
merged ranges asked: N (could not be placed: N)
merged ranges asked again because the hooks, the time they are given or the count itself changed: N
pushes asked, one for each range and hook: N
same verdict: N (of those, said in other words: N)
newly refused: N
newly allowed: N
unread: N
ran past the time its hook is given: N
differing some other way: N
judged by neither copy: N
  style: asked N, same N (other words N), newly refused N, newly allowed N, unread N, out of time N, other N, judged by neither N
  deferrals: asked N, same N (other words N), newly refused N, newly allowed N, unread N, out of time N, other N, judged by neither N
  quiet inverted grep: asked N, same N (other words N), newly refused N, newly allowed N, unread N, out of time N, other N, judged by neither N
  doc issue references: asked N, same N (other words N), newly refused N, newly allowed N, unread N, out of time N, other N, judged by neither N
  lessons advisory: asked N, same N (other words N), newly refused N, newly allowed N, unread N, out of time N, other N, judged by neither N'
check_eq "the count prints its fixed lines and numbers, and nothing else" "$TEMPLATE" "$(sed 's/[0-9][0-9]*/N/g' <<< "$out")"
for word in "$WORK" secretrepo secretbranch secretfile three; do
  check_not "the count prints no name, path, branch or line from the repository ($word)" "$word" "$out"
done
borrowed="$(LC_ALL=C grep -c " $REPO/.git/objects\$" "$B/asked.log")"
check_eq "every push is asked in a clone that borrows the repository's objects" "20" "$borrowed"
check_eq "the clones are gone when the count ends" "" "$(find "$WORK/scratch" -maxdepth 1 -name 'clone-*')"

printf '%s\n' "check-style-guide.sh two refuse" "check-style-guide.sh three refuse" "check-deferrals.sh two refuse" > "$B/rules"
printf '%s\n' "check-style-guide.sh two refuse" "check-style-guide.sh three refuse" > "$M/rules"
run_count "$WORK/results-b" "$REPO"
check_eq "with no push newly allowed the count ends with exit 0" "0" "$rc"
check "and says none was" "newly allowed: 0" "$out"
check "a newly refused push does not fail the count" "newly refused: 1" "$out"

: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 2 "$REPO"
check "a count of fewer ranges asks the newest" "merged ranges asked: 2 " "$out"
check_eq "and asks each hook once for each" "10" "$(wc -l < "$B/asked.log" | tr -d ' ')"
check_eq "and they are the newest two" "2" "$(LC_ALL=C grep -cE '^check-style-guide.sh (four|three) ' "$B/asked.log")"
run_count "$WORK/results-c" --ranges 4 "$REPO"
check "a count taken up again covers every range" "merged ranges asked: 4 " "$out"
check_eq "and asks only the ranges the first run did not finish" "20" "$(wc -l < "$B/asked.log" | tr -d ' ')"
head -n 7 "$WORK/results-c"/*.tsv > "$WORK/cut.tsv"
cp "$WORK/cut.tsv" "$(ls "$WORK/results-c"/*.tsv)"
: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 4 "$REPO"
check "a range a stopped run left half asked is asked again whole" "pushes asked, one for each range and hook: 20" "$out"
check_eq "and only the ranges not finished are asked" "15" "$(wc -l < "$B/asked.log" | tr -d ' ')"
check "and no range is said to be asked again for a changed hook" "asked again because the hooks, the time they are given or the count itself changed: 0" "$out"

: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 4 "$REPO"
check_eq "a finished count run again with both copies of the hooks as they were asks no push" "0" "$(wc -l < "$B/asked.log" | tr -d ' ')"
check "and still counts every range" "pushes asked, one for each range and hook: 20" "$out"
printf '%s\n' ':' >> "$B/check-style-guide.sh"
: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 4 "$REPO"
check "after a hook of the compared copy changes, every range is asked again and the count says how many" "asked again because the hooks, the time they are given or the count itself changed: 4" "$out"
check_eq "and each hook is asked once for each" "20" "$(wc -l < "$B/asked.log" | tr -d ' ')"
check "and no older answer is counted beside the new ones" "pushes asked, one for each range and hook: 20" "$out"
mkdir -p "$M/lib"
printf 'changed\n' > "$M/lib/push-git.sh"
: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 2 "$REPO"
check "after the reader beside main's copy changes, the ranges are asked again" "asked again because the hooks, the time they are given or the count itself changed: 2" "$out"
check_eq "and only the ranges this count covers" "10" "$(wc -l < "$B/asked.log" | tr -d ' ')"
check "and the ranges it does not cover, answered by the older copies, are not counted" "pushes asked, one for each range and hook: 10" "$out"
: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 2 --hook-seconds 45 "$REPO"
check "after the time a hook is given changes, the ranges are asked again" "asked again because the hooks, the time they are given or the count itself changed: 2" "$out"
check_eq "and each hook is asked once for each of them" "10" "$(wc -l < "$B/asked.log" | tr -d ' ')"
: > "$B/asked.log"
run_count "$WORK/results-c" --ranges 2 --hook-seconds 45 "$REPO"
check_eq "and a count run again with that same time asks no push" "0" "$(wc -l < "$B/asked.log" | tr -d ' ')"
rm -rf "$M/lib"

printf '%s\n' "check-deferrals.sh four refuse" "lessons-advisory.sh four say" > "$M/rules"
printf '%s\n' "check-deferrals.sh four crash" "lessons-advisory.sh four did-not-run" > "$B/rules"
run_count "$WORK/results-i" --ranges 1 "$REPO"
check_eq "a push main's copy refuses that the other copy crashes on ends the count with exit 1" "1" "$rc"
check "the crash, and a finding the other copy's advisory did not run to say, are both newly allowed" "newly allowed: 2" "$out"
check "the crash is counted under its hook" "  deferrals: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "and the advisory that did not run under its own" "  lessons advisory: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "and neither is counted as differing some other way" "differing some other way: 0" "$out"

printf '%s\n' "check-deferrals.sh four refuse" "lessons-advisory.sh four say" > "$M/rules"
printf '%s\n' "check-deferrals.sh four unread" "lessons-advisory.sh four did-not-read" > "$B/rules"
run_count "$WORK/results-j" --ranges 1 "$REPO"
check_eq "a finding main's advisory says that the other copy's advisory could not read the push to say ends the count with exit 1" "1" "$rc"
check "that push goes through with the finding lost, so it is newly allowed" "  lessons advisory: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "a refusing hook that could not read the push still refuses it, so it stays unread" "  deferrals: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 1, out of time 0, other 0" "$out"

printf '%s\n' "check-style-guide.sh four unread" "check-deferrals.sh four unread" "check-grep-quiet-invert.sh four unread" \
  "check-doc-issue-refs.sh four unread" "lessons-advisory.sh four did-not-read" > "$M/rules"
printf '%s\n' "check-deferrals.sh four crash" "check-grep-quiet-invert.sh four unread" "check-doc-issue-refs.sh four refuse" > "$B/rules"
run_count "$WORK/results-n" --ranges 1 "$REPO"
check_eq "a push main's copy could not read and so refused, that the other copy lets through, ends the count with exit 1" "1" "$rc"
check "one the other copy allows is newly allowed" "  style: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "one the other copy crashes on is newly allowed" "  deferrals: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "one the other copy could not read either is unread" "  quiet inverted grep: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 1, out of time 0, other 0" "$out"
check "one the other copy refuses for a finding did not get through" "  doc issue references: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 0, other 1" "$out"
check "main's advisory blocks nothing, so one it could not read is not newly allowed" "  lessons advisory: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 0, other 1" "$out"

: > "$M/rules"
: > "$B/rules"
for gate in check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh check-doc-issue-refs.sh; do
  gate_sentence="$(awk '/^unread_refusal\(\) \{/ { on = 1; next } on && /echo "/ { sub(/^[^"]*"/, ""); sub(/" >&2$/, ""); print; exit }' "$HOOKS/$gate")"
  gate_clauses="$(awk '{ at = index($0, "unread_refusal \""); if (at) { said = substr($0, at + 16); sub(/"[^"]*$/, "", said); print said } }' "$HOOKS/$gate")"
  case "$gate_sentence" in *'$1'*) ok ;; *) bad "(control) $gate holds no unread_refusal whose words could be read, so the rows below ask nothing of it: [$gate_sentence]" ;; esac
  check_eq "(control) $gate's own text holds two wordings for commits it could not read: a read that failed, and a reading it could not open" \
    'could not read $1|could not open a reading of the commits (${PG_SAID:-the reader gave no reason})|' "$(printf '%s\n' "$gate_clauses" | tr '\n' '|')"
  nth=0
  for subject in four three; do
    clause="$(printf '%s\n' "$gate_clauses" | awk -v n="$((nth + 1))" 'NR == n')"
    nth=$((nth + 1))
    printf '%s\n' "${gate_sentence/\$1/$clause}" > "$B/words.$gate.$subject"
    printf '%s %s words\n' "$gate" "$subject" >> "$B/rules"
  done
  printf '%s\n' "${gate_sentence/\$1/could not read the repository at /some/checkout}" > "$B/words.$gate.two"
  printf '%s two words\n' "$gate" >> "$B/rules"
done
advisory_notice="$(awk '/^did_not_run\(\) \{/ { on = 1; next } on && /hook_allow_notice "/ { sub(/^.*hook_allow_notice "/, ""); sub(/"[^"]*$/, ""); print; exit }' "$HOOKS/lessons-advisory.sh")"
advisory_clauses="$(awk '{ at = index($0, "did_not_run \""); if (at && (prev ~ /pg_[a-z_]+|push-git\.sh/ || substr($0, 1, at) ~ /pg_[a-z_]+/)) { said = substr($0, at + 13); sub(/"[^"]*$/, "", said); print said } prev = $0 }' "$HOOKS/lessons-advisory.sh")"
check_eq "(control) the advisory's own text holds four notices about a reading of the commits: the reader not loaded, the reading not opened, HEAD and the patch not read" "4" "$(printf '%s\n' "$advisory_clauses" | grep -c .)"
case "$advisory_notice" in *'$1'*) ok ;; *) bad "(control) the advisory's did_not_run notice could not be read from its text: [$advisory_notice]" ;; esac
nth=0
subjects=(one two three four)
while IFS= read -r clause; do
  subject="${subjects[nth]:-}"
  nth=$((nth + 1))
  [ -n "$subject" ] || continue
  printf '{"systemMessage": "%s"}\n' "${advisory_notice/\$1/$clause}" > "$B/words.lessons-advisory.sh.$subject"
  printf 'lessons-advisory.sh %s words\n' "$subject" >> "$B/rules"
done <<CLAUSES
$advisory_clauses
CLAUSES
run_count "$WORK/results-w" --ranges 4 "$REPO"
check "every wording a gate has for a push it could not read, taken from the gate's own text, is counted as unread" "unread: 16" "$out"
check "the advisory's four, the reading it could not open among them" "  lessons advisory: asked 4, same 0 (other words 0), newly refused 0, newly allowed 0, unread 4, out of time 0, other 0" "$out"
check "and none of them is counted as differing some other way" "differing some other way: 0" "$out"
for gate_words in "style" "deferrals" "quiet inverted grep" "doc issue references"; do
  check "#3925 the $gate_words hook's three refusals for a push it could not read (a read that failed, a reading it could not open, and the words main has for that today) are unread" "  $gate_words: asked 4, same 1 (other words 0), newly refused 0, newly allowed 0, unread 3, out of time 0, other 0" "$out"
done
: > "$M/rules"
: > "$B/rules"
for gate in check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh check-doc-issue-refs.sh; do
  for subject in two three four; do
    cp "$B/words.$gate.$subject" "$M/words.$gate.$subject"
    printf '%s %s words\n' "$gate" "$subject" >> "$M/rules"
    printf '%s %s refuse\n' "$gate" "$subject" >> "$B/rules"
  done
done
run_count "$WORK/results-main-words" --ranges 4 "$REPO"
for gate_words in "style" "deferrals" "quiet inverted grep" "doc issue references"; do
  check "#3925 the same three wordings said by main's copy of the $gate_words hook are read as a push it could not read, never as a finding the other copy shares" "  $gate_words: asked 4, same 1 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 0, other 3" "$out"
done
rm -f "$B"/words.* "$M"/words.*

no_match="$(sed -n 's/^\[ -n "\$hit_ids" \] || context="\(.*\) \$gen_line"$/\1/p' "$HOOKS/lessons-advisory.sh")"
check_eq "(control) the advisory's own text holds one sentence for a push where no pattern matched outside generated files" "1" "$(printf '%s\n' "$no_match" | grep -c 'no pattern matched')"
check_eq "(control) and that sentence is the only thing its output can be besides the advice, each the whole of what it says" "2" "$(LC_ALL=C grep -c '^\(\[ -n "\$hit_ids" \] || \)\{0,1\}context="LESSONS CHECK (advisory' "$HOOKS/lessons-advisory.sh")"
check_eq "(control) and no other line of it sets or adds to what it says" "2" "$(LC_ALL=C grep -c 'context+\{0,1\}=' "$HOOKS/lessons-advisory.sh")"
as_advice() {
  printf '%s' "$1" | python3 -c '
import io, sys, json
ctx = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": ctx}}))
'
}
for copy in "$M" "$B"; do
  for subject in one two three four; do
    as_advice "$no_match Skipped as generated (.gitattributes marks them), so their matches raise no lessons: docs/design/picker.html" > "$copy/words.lessons-advisory.sh.$subject"
  done
done
printf '%s\n' "lessons-advisory.sh one say" "lessons-advisory.sh two words" "lessons-advisory.sh three words" > "$M/rules"
printf '%s\n' "lessons-advisory.sh one words" "lessons-advisory.sh two words" "lessons-advisory.sh three say" "lessons-advisory.sh four words" > "$B/rules"
run_count "$WORK/results-no-match" --ranges 4 "$REPO"
check "#3925 the advisory saying that no pattern matched, in the words of its own text, is no finding: a finding main's copy gave that the other copy lost is newly allowed, and one only the other copy gives is newly refused" "  lessons advisory: asked 4, same 2 (other words 1), newly refused 1, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check_eq "#3925 and a finding of the advisory lost that way ends the count with exit 1" "1" "$rc"
rm -f "$B"/words.* "$M"/words.*

printf '%s\n' "check-deferrals.sh four refuse" > "$M/rules"
printf '%s\n' "check-deferrals.sh four hang" "check-grep-quiet-invert.sh four hang" > "$B/rules"
out="$(bash "$TOOL" --results "$WORK/results-t" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --ranges 1 --hook-seconds "$STOP_AT" "$REPO" 2>&1)"; rc=$?
check_eq "a push main's copy refuses in time that the other copy runs past its time on ends the count with exit 1" "1" "$rc"
check "a hook stopped at its time does not block, so that push is newly allowed" "  deferrals: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1, unread 0, out of time 0, other 0" "$out"
check "a push main's copy allows that the other copy runs past its time on is still no verdict" "  quiet inverted grep: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 1, other 0" "$out"

printf '%s\n' "check-style-guide.sh four hang" > "$M/rules"
: > "$B/rules"
out="$(bash "$TOOL" --results "$WORK/results-h" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --ranges 1 --hook-seconds "$STOP_AT" "$REPO" 2>&1)"; rc=$?
check "a hook that runs past the time it is given is stopped and counted apart, not as a verdict" "ran past the time its hook is given: 1" "$out"
check "and the hook it was is named" "  style: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 1, other 0" "$out"
check "and the other hooks are still asked" "same verdict: 4 " "$out"
check_eq "and it does not fail the count" "0" "$rc"
out="$(bash "$TOOL" --results "$WORK/results-h" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --hook-seconds 0 "$REPO" 2>&1)"; rc=$?
check_eq "a time of no seconds is refused" "2" "$rc"
check "and it is refused for the time it was given" "--hook-seconds takes a whole number above zero" "$out"
: > "$M/rules"
check_eq "#3925 no run of this suite holds its stand ins to a time written as a fixed 5 or 10 seconds, which a loaded machine also stops the ones meant to finish at" "0" "$(LC_ALL=C grep -c -E -- '--hook-seconds (5|10) ' "${BASH_SOURCE[0]}")"

run_count "$WORK/results-kept" --ranges 4 "$REPO"
kept_file="$(printf '%s\n' "$WORK/results-kept"/*.tsv)"
kept_before="$(cksum < "$kept_file")"
chmod 000 "$kept_file"
run_count "$WORK/results-kept" --ranges 1 "$REPO"
chmod 644 "$kept_file"
check_eq "#3925 a count that cannot read the answers it kept stops, and is no count" "2" "$rc"
check "#3925 and says that it could not read them" "the answers kept for a repository could not be read" "$out"
check_eq "#3925 and leaves every answer it kept as it was (20 lines before)" "20 $kept_before" "$(wc -l < "$kept_file" | tr -d ' ') $(cksum < "$kept_file")"

printf '%s\n' "check-style-guide.sh four lock" > "$M/rules"
out="$(bash "$TOOL" --results "$WORK/results-lock" --scratch "$WORK/scratch-lock" --main-hooks "$M" --branch-hooks "$B" --ranges 1 "$REPO" 2>&1)"; rc=$?
chmod u+w "$WORK/scratch-lock"
check_eq "(control) the stand in left the folder a hook works in as a file the count cannot replace" "file" "$([ -f "$WORK/scratch-lock/tmp" ] && echo file)"
check "#3925 a count that cannot make the folder a hook works in stops and says so" "the folder a hook works in could not be made" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"
check_eq "#3925 and keeps no answer for a hook it never asked, where it once kept a crash" "0" "$(cat "$WORK/results-lock"/*.tsv 2>/dev/null | LC_ALL=C grep -c ' error ')"
: > "$M/rules"

settings_of() {
  local file="$1" gate seconds entries=""
  shift
  for gate in "${GATES[@]}"; do
    seconds="$1"; shift
    [ "$seconds" = none ] && continue
    entries="$entries${entries:+, }{\"type\": \"command\", \"command\": \"__CLAUDE_HOME__/hooks/$gate\", \"timeout\": $seconds}"
  done
  printf '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [%s]}]}}\n' "$entries" > "$file"
}
settings_of "$WORK/settings-as-shipped.json" 30 30 30 60 30
settings_of "$WORK/settings-longer.json" 30 30 41 60 30
settings_of "$WORK/settings-one-short.json" 30 30 30 none 30
settings_of "$WORK/settings-no-number.json" 30 '"soon"' 30 60 30
: > "$B/asked.log"
run_count "$WORK/results-s" --ranges 2 "$REPO"
: > "$B/asked.log"
run_count "$WORK/results-s" --ranges 2 --hook-settings "$WORK/settings-as-shipped.json" "$REPO"
check_eq "#3925 the time each hook is given is read from payload/settings.hooks.json: a copy of it with the same times asks no push again" "0 0" "$rc $(wc -l < "$B/asked.log" | tr -d ' ')"
run_count "$WORK/results-s" --ranges 2 --hook-settings "$WORK/settings-longer.json" "$REPO"
check "#3925 a time that changes in that file is the time the hooks are held to, so the ranges are asked again" "asked again because the hooks, the time they are given or the count itself changed: 2" "$out"
run_count "$WORK/results-s" --ranges 2 --hook-settings "$WORK/settings-one-short.json" "$REPO"
check_eq "#3925 a file that gives one of the five hooks no time fails the count" "2" "$rc"
check "and the hook is named" "check-doc-issue-refs.sh" "$out"
run_count "$WORK/results-s" --ranges 2 --hook-settings "$WORK/settings-no-number.json" "$REPO"
check_eq "#3925 a time that is no whole number above zero fails the count" "2" "$rc"
check "and that hook is named" "check-deferrals.sh" "$out"
run_count "$WORK/results-s" --ranges 2 --hook-settings "$WORK/no-such-settings.json" "$REPO"
check_eq "#3925 a settings file that is not there fails the count" "2" "$rc"
check "and the file is named, with that it could not be read" "$WORK/no-such-settings.json could not be read" "$out"
printf '{"one": %s, "two": %s}\n' "$(cat "$WORK/settings-as-shipped.json")" "$(cat "$WORK/settings-longer.json")" > "$WORK/settings-two-times.json"
run_count "$WORK/results-s" --ranges 2 --hook-settings "$WORK/settings-two-times.json" "$REPO"
check_eq "#3925 a file that gives a hook two times fails the count" "2" "$rc"
check "and the hook is named with both" "check-grep-quiet-invert.sh no one time that is a whole number of seconds above zero (it gives: 30, 41)" "$out"
said_times="$(bash "$TOOL" --help | tr '\n' ' ' | tr -s ' ' | sed -n 's/.*(\([0-9][0-9]*\) seconds, \([0-9][0-9]*\) for doc issue references).*/\1 \1 \1 \2 \1/p')"
check_eq "#3925 the times this checkout ships are the ones the count's words give" "$said_times" \
  "$(python3 -c 'import json, sys
found = {}
def walk(node):
    if isinstance(node, dict):
        command = node.get("command")
        if isinstance(command, str) and "timeout" in node:
            found[command.rsplit("/", 1)[-1]] = node["timeout"]
        for value in node.values(): walk(value)
    elif isinstance(node, list):
        for value in node: walk(value)
walk(json.load(open(sys.argv[1])))
print(" ".join(str(found.get(gate)) for gate in sys.argv[2:]))' "$DIR/../payload/settings.hooks.json" "${GATES[@]}")"

printf '%s four crash\n' "${GATES[@]}" > "$M/rules"
cp "$M/rules" "$B/rules"
run_count "$WORK/results-crashed" --ranges 1 "$REPO"
check_eq "#3925 a count where every hook of both copies crashed judged no push, and is no count" "2" "$rc"
check "and says so" "no push was judged by both copies, so this is not a count" "$out"
check "and none of those pushes is said to agree" "same verdict: 0 " "$out"
: > "$M/rules"
run_count "$WORK/results-one-crashed" --ranges 1 "$REPO"
check_eq "#3925 a count where one copy crashed on every push the other allows is no count" "2" "$rc"
check "and says so" "no push was judged by both copies, so this is not a count" "$out"
{ printf '%s four unread\n' "${GATES[@]:0:4}"; printf '%s four did-not-read\n' "${GATES[4]}"; } > "$B/rules"
run_count "$WORK/results-one-unread" --ranges 1 "$REPO"
check_eq "#3925 a count where one copy could read none of the pushes is no count" "2" "$rc"
check "and every push is counted unread" "unread: 5" "$out"
printf '%s four crash\n' "${GATES[@]}" > "$M/rules"
printf '%s four did-not-run\n' "${GATES[4]}" > "$B/rules"
printf '%s four crash\n' "${GATES[@]:0:4}" >> "$B/rules"
run_count "$WORK/results-crashed-not-run" --ranges 1 "$REPO"
check_eq "#3925 a push one copy crashed on and the other did not run for was judged by neither, so it is no count" "2" "$rc"
check "and says so" "no push was judged by both copies, so this is not a count" "$out"
printf '%s four crash\n' "${GATES[@]:0:4}" > "$M/rules"
{ printf '%s four crash\n' "${GATES[@]:0:4}"; printf '%s four did-not-run\n' "${GATES[4]}"; } > "$B/rules"
run_count "$WORK/results-allowed-not-run" --ranges 1 "$REPO"
check_eq "#3925 a push main's copy allows that the other copy did not run for is not judged by both, so with no other push judged it is no count" "2" "$rc"
check "and says that no push was judged by both" "no push was judged by both copies, so this is not a count" "$out"
deferrals_skipped="$(sed -n 's/^  hook_allow_notice "\(.*skip.*\)\$1"$/\1/p' "$HOOKS/check-deferrals.sh")"
doc_skipped="$(sed -nE 's/.*(hook_allow_notice|echo) "(note: [^"]*skip[^"]*)".*/\2/p' "$HOOKS/check-doc-issue-refs.sh")"
check_eq "(control) the words each hook skips a push with are read from its own text" "1 yes" \
  "$(grep -c . <<< "$deferrals_skipped") $([ "$(grep -c . <<< "$doc_skipped")" -ge 6 ] && echo yes || echo no)"
printf '%s\n' "check-deferrals.sh four skipped" "check-doc-issue-refs.sh four skipped" > "$M/rules"
cp "$M/rules" "$B/rules"
doc_not_run=0
while IFS= read -r doc_words; do
  for copy in "$M" "$B"; do printf '%s\n' "$doc_words" > "$copy/skipped.check-doc-issue-refs.sh"; printf '%s\n' "$deferrals_skipped" > "$copy/skipped.check-deferrals.sh"; done
  run_count "$WORK/results-doc-skipped-$doc_not_run" --ranges 1 "$REPO"
  case "$out" in *"judged by neither copy: 2"*) doc_not_run=$((doc_not_run+1)) ;; esac
done <<< "$doc_skipped"
check_eq "#3925 each way the doc hook says it skipped a push is counted as not judged" "$(grep -c . <<< "$doc_skipped")" "$doc_not_run"
run_count "$WORK/results-both-skipped" --ranges 1 "$REPO"
check "#3925 a push the deferral hook says it skipped in both copies is never the same verdict" "  deferrals: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 0, other 0" "$out"
check "and neither is one the doc hook says it skipped" "  doc issue references: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 0, other 0" "$out"
check "and both are counted as judged by neither copy" "judged by neither copy: 2" "$out"
printf '%s\n' "check-deferrals.sh four refuse" > "$M/rules"
printf '%s\n' "check-deferrals.sh four skipped" > "$B/rules"
run_count "$WORK/results-refused-skipped" --ranges 1 "$REPO"
check_eq "(control) a push main's copy refuses that the other copy skipped got through, so the count ends with exit 1" "1" "$rc"
rm -f "$M"/skipped.* "$B"/skipped.*
printf '%s four crash\n' "${GATES[@]:0:4}" > "$M/rules"
{ printf '%s four crash\n' "${GATES[@]:0:4}"; printf '%s four hang\n' "${GATES[4]}"; } > "$B/rules"
run_count "$WORK/results-allowed-timeout" --ranges 1 --hook-seconds "$STOP_SOON" "$REPO"
check_eq "#3925 a push main's copy allows that the other copy ran past its time on is not judged by both, so with no other push judged it is no count" "2" "$rc"
check "and says that no push was judged by both, the one out of time counted apart" "no push was judged by both copies, so this is not a count" "$out"
check "the push out of time is the advisory's" "  lessons advisory: asked 1, same 0 (other words 0), newly refused 0, newly allowed 0, unread 0, out of time 1, other 0" "$out"
printf '%s four refuse\n' "${GATES[@]:0:4}" > "$M/rules"
printf '%s four crash\n' "${GATES[@]}" > "$B/rules"
run_count "$WORK/results-let-through" --ranges 1 "$REPO"
check_eq "#3925 a crash that lets through what main refuses ends with exit 1, though no push was judged by both" "1" "$rc"
: > "$M/rules"; : > "$B/rules"

OWN="$WORK/own-checkout"
mkdir -p "$OWN/tools" "$OWN/payload"
cp "$TOOL" "$OWN/tools/"
cp "$HOOKS/../settings.hooks.json" "$OWN/payload/"
cp -R "$M" "$OWN/payload/hooks"
if python3 "$HOOKS/lib/install-hook-libs.py" "$HOOKS/lib" "$OWN/payload/hooks/lib" bounded-run.sh whole-number.sh push-git.sh > /dev/null; then ok
else bad "(control) the libraries the count loads could not be installed in the made up checkout, so the rows below ask nothing of it"; fi
printf '%s\n' "check-style-guide.sh four refuse" > "$OWN/payload/hooks/rules"
quiet_git -C "$OWN" init -q -b main
commit_in "$OWN" "where the branch left main"
left_at="$(quiet_git -C "$OWN" rev-parse HEAD)"
printf '%s\n' "check-deferrals.sh four refuse" > "$OWN/payload/hooks/rules"
commit_in "$OWN" "main moved on with other hooks"
quiet_git -C "$OWN" update-ref refs/remotes/origin/main HEAD
quiet_git -C "$OWN" checkout -q -b own-branch "$left_at"
: > "$OWN/payload/hooks/rules"
commit_in "$OWN" "the branch's own commit"
check_eq "(control) origin/main has moved past where the branch left it" "$left_at 1" \
  "$(quiet_git -C "$OWN" merge-base HEAD refs/remotes/origin/main) $(quiet_git -C "$OWN" rev-list --count "$left_at..refs/remotes/origin/main")"
out="$(bash "$OWN/tools/push-gate-reader-count.sh" --results "$WORK/results-own" --scratch "$WORK/scratch-own" --ranges 1 "$REPO" 2>&1)"; rc=$?
check_eq "#3925 with no --main-hooks, main's hooks are the ones at the commit where the checkout left origin/main, so a push only those refuse ends the count with exit 1" "1" "$rc"
check "and it is newly allowed under the hook that refused where the branch left main" "  style: asked 1, same 0 (other words 0), newly refused 0, newly allowed 1," "$out"
check "and the hooks origin/main holds since then are not asked: what only they refuse is no finding of main's" "  deferrals: asked 1, same 1 (other words 0), newly refused 0, newly allowed 0," "$out"
quiet_git -C "$OWN" update-ref -d refs/remotes/origin/main
out="$(bash "$OWN/tools/push-gate-reader-count.sh" --results "$WORK/results-own" --scratch "$WORK/scratch-own" --ranges 1 "$REPO" 2>&1)"; rc=$?
check_eq "#3925 with no --main-hooks and no origin/main the count is not made" "2" "$rc"
check "and says what could not be found" "where this checkout left origin/main could not be found" "$out"

own_count() {
  out="$(bash "$OWN/tools/push-gate-reader-count.sh" --results "$WORK/results-tool" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --ranges 2 "$REPO" 2>&1)"; rc=$?
}
: > "$B/asked.log"
run_count "$WORK/results-tool" --ranges 2 "$REPO"
check_eq "(control) a first count asks each hook once for each of its two ranges" "0 10" "$rc $(wc -l < "$B/asked.log" | tr -d ' ')"
: > "$B/asked.log"
own_count
check_eq "#3925 a copy of the count with the same text, run on the same results, asks no push again" "0 0" "$rc $(wc -l < "$B/asked.log" | tr -d ' ')"
printf '\n:\n' >> "$OWN/tools/push-gate-reader-count.sh"
: > "$B/asked.log"
own_count
check "#3925 a count whose own text changed keeps no answer its older text gave: the ranges are asked again and it says how many" "asked again because the hooks, the time they are given or the count itself changed: 2" "$out"
check_eq "and each hook is asked once for each of them" "0 10" "$rc $(wc -l < "$B/asked.log" | tr -d ' ')"
: > "$B/asked.log"
own_count
check_eq "and that changed count, run again, asks no push" "0 0" "$rc $(wc -l < "$B/asked.log" | tr -d ' ')"
out="$(cd "$OWN/tools" && bash -s -- --results "$WORK/results-tool" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --ranges 2 "$REPO" < "$OWN/tools/push-gate-reader-count.sh" 2>&1)"; rc=$?
check_eq "#3925 a count that cannot read its own file (its text handed to bash with no file named) is not made" "2" "$rc"
check "and says so in its own words" "push-gate-reader-count: the count's own file could not be read" "$out"

out="$(bash "$TOOL" --results "$WORK/results-o" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --ranges 00 "$REPO" 2>&1)"; rc=$?
check_eq "#3925 --ranges 00 is refused, as 0 is" "2 push-gate-reader-count: --ranges takes a whole number above zero" "$rc $out"

. "$HOOKS/lib/bounded-run.sh"
. "$HOOKS/lib/wall-yardstick.sh"
for option in --results --scratch --ranges --main-hooks --branch-hooks --hook-seconds --hook-settings; do
  bounded_run "$(wall_deadline 10)" bash "$TOOL" --results "$WORK/results-o" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" "$REPO" "$option"
  check_eq "#3925 $option given last with no value ends the count with exit 2, and never waits" "2" "$BOUNDED_RC"
  check "and the option is named" "push-gate-reader-count: $option was given no value" "$BOUNDED_OUT"
done

BROKEN="$WORK/checkout-one-range-lost"
plain_repo "$BROKEN" one two three
lost="$(quiet_git -C "$BROKEN" rev-parse 'HEAD~1:app/secretfile.txt')"
rm -f "$BROKEN/.git/objects/${lost:0:2}/${lost:2}"
: > "$M/rules"; : > "$B/rules"
run_count "$WORK/results-b" "$BROKEN"
check "#3925 a range whose commit cannot be checked out is counted as one that could not be placed, and the rest are asked" "merged ranges asked: 2 (could not be placed: 1)" "$out"
check_eq "and it does not fail the count" "0" "$rc"

NOMAIN="$WORK/checkout-with-no-main"
mkdir -p "$NOMAIN"
quiet_git -C "$NOMAIN" init -q -b trunk
printf 'zero\n' > "$NOMAIN/file.txt"
commit_in "$NOMAIN" zero
printf 'one\n' >> "$NOMAIN/file.txt"
commit_in "$NOMAIN" one
run_count "$WORK/results-no-main" --ranges 1 "$NOMAIN" "$REPO"
check "#3925 a repository with no main or master branch and no origin is counted as one that could not be counted" "repositories given: 2 (not a repository: 0, could not be counted: 1)" "$out"
check "and its ranges are not asked, and those of the repository given after it are" "merged ranges asked: 1 (could not be placed: 0)" "$out"
check "each of them at every hook" "pushes asked, one for each range and hook: ${#GATES[@]}" "$out"

SRC="$WORK/src"
plain_repo "$SRC" one two three four
quiet_git clone -q "$SRC" "$WORK/behind" 2>/dev/null
quiet_git -C "$WORK/behind" reset -q --hard HEAD~2
run_count "$WORK/results-d" "$WORK/behind"
check "the ranges are those of the main branch as origin has it, not of a checkout behind it" "merged ranges asked: 4 " "$out"

ROOT="$WORK/root-only"
plain_repo "$ROOT"
run_count "$WORK/results-e" "$ROOT"
check_eq "a count that asked no push is refused as no count" "2" "$rc"
check "and says so" "no push was asked" "$out"
mkdir -p "$WORK/not-a-repo"
run_count "$WORK/results-f" "$WORK/not-a-repo" "$REPO"
check "a folder that is no repository is counted as one, and the rest are asked" "repositories given: 2 (not a repository: 1, could not be counted: 0)" "$out"
check_eq "and does not fail the count" "0" "$rc"
out="$(bash "$TOOL" --results "$WORK/results-g" --scratch "$WORK/scratch" 2>&1)"; rc=$?
check_eq "no repository folder is refused" "2" "$rc"
check "and says so" "no repository folder was given" "$out"
out="$(bash "$TOOL" --scratch "$WORK/scratch" "$REPO" 2>&1)"; rc=$?
check_eq "no results folder is refused" "2" "$rc"
check "and says so" "--results and --scratch are both needed" "$out"
out="$(bash "$TOOL" --results "$WORK/results-g" --scratch "$WORK/scratch" --ranges 0 "$REPO" 2>&1)"; rc=$?
check_eq "no ranges is refused" "2" "$rc"
check "and says so" "--ranges takes a whole number above zero" "$out"
rm -f "$B/check-deferrals.sh"
run_count "$WORK/results-g" "$REPO"
check_eq "a copy of the hooks with one missing is refused" "2" "$rc"
check "and the missing one is named" "the hooks to compare hold no check-deferrals.sh" "$out"
cp "$B/stand-in" "$B/check-deferrals.sh"; chmod +x "$B/check-deferrals.sh"

settings_line() { run_count "$WORK/results-s-$1" --ranges 1 "$2"; LC_ALL=C grep '^checkouts' <<< "$out"; }
NONE="checkouts holding a local git setting of #3925 or a replace ref: 0"
HELD="checkouts holding a local git setting of #3925 or a replace ref: 1"
bent() { local repo="$WORK/bent-$1"; plain_repo "$repo" one; printf '%s' "$repo"; }
repo="$(bent plain)"
check "a checkout with none of the settings is counted as holding none" "$NONE" "$(settings_line plain "$repo")"
repo="$(bent color)"; quiet_git -C "$repo" config color.ui always
check "color.ui always is counted" "$HELD" "$(settings_line color "$repo")"
repo="$(bent auto)"; quiet_git -C "$repo" config color.ui auto
check "color.ui auto is not" "$NONE" "$(settings_line auto "$repo")"
repo="$(bent external)"; quiet_git -C "$repo" config diff.external /usr/bin/true
check "diff.external is counted" "$HELD" "$(settings_line external "$repo")"
repo="$(bent textconv)"; quiet_git -C "$repo" config diff.words.textconv cat
check "a textconv driver is counted" "$HELD" "$(settings_line textconv "$repo")"
repo="$(bent big)"; quiet_git -C "$repo" config core.bigFileThreshold 1
check "core.bigFileThreshold is counted" "$HELD" "$(settings_line big "$repo")"
repo="$(bent nodiff)"; printf '%s\n' '*.txt -diff' > "$repo/.git/info/attributes"
check "-diff in .git/info/attributes is counted" "$HELD" "$(settings_line nodiff "$repo")"
repo="$(bent replace)"
quiet_git -C "$repo" replace "$(quiet_git -C "$repo" rev-parse HEAD:app/secretfile.txt)" "$(quiet_git -C "$repo" rev-parse HEAD~1:app/secretfile.txt)"
check "a replace ref is counted" "$HELD" "$(settings_line replace "$repo")"
repo="$(bent env)"
check "GIT_EXTERNAL_DIFF in the environment is counted" "$HELD" "$(GIT_EXTERNAL_DIFF=/usr/bin/true settings_line env "$repo")"

run_count "$WORK/results-twice" --ranges 1 "$WORK/bent-color" "$WORK/bent-color/app" "$WORK/bent-color"
check "#3925 a repository given three times, once by a folder inside it, has its pushes counted once" "pushes asked, one for each range and hook: ${#GATES[@]}" "$out"
check "#3925 and its ranges counted once" "merged ranges asked: 1 (could not be placed: 0)" "$out"
check "#3925 and its settings counted once" "$HELD" "$out"
check "#3925 and the count says how many times it was given" "repositories given: 3 (not a repository: 0, could not be counted: 0)" "$out"
check "#3925 and how many of those it left out" "repositories given a second time and left out: 2" "$out"
run_count "$WORK/results-not-twice" --ranges 1 "$WORK/bent-color" "$WORK/bent-auto"
check "#3925 (control) two repositories given once each are both counted" "pushes asked, one for each range and hook: $((${#GATES[@]} * 2))" "$out"
check "#3925 (control) and none is left out" "repositories given a second time and left out: 0" "$out"

MARKED="checkouts whose main branch marks a file that starts as text binary by a committed rule: 1"
UNMARKED="checkouts whose main branch marks a file that starts as text binary by a committed rule: 0"
CONVERTED="checkouts whose main branch sends a file through a converter this Mac has set: 1"
UNCONVERTED="checkouts whose main branch sends a file through a converter this Mac has set: 0"
repo="$WORK/rule-text"; plain_repo "$repo"; printf '%s\n' 'app/secretfile.txt binary' > "$repo/.gitattributes"; commit_in "$repo" one
said="$(settings_line rule-text "$repo")"
check "a committed rule that marks a text file binary is counted" "$MARKED" "$said"
check "and is not counted as a converter" "$UNCONVERTED" "$said"
repo="$WORK/rule-image"; plain_repo "$repo"; printf 'a\0b\n' > "$repo/app/picture.png"; printf '%s\n' '*.png binary' > "$repo/.gitattributes"; commit_in "$repo" one
check "a committed rule on a file that holds a null byte hides no text, and is not counted" "$UNMARKED" "$(settings_line rule-image "$repo")"
repo="$WORK/rule-converter"; plain_repo "$repo"; printf '%s\n' '*.txt diff=words' > "$repo/.gitattributes"; commit_in "$repo" one
check "a committed converter this Mac has no program for is not counted" "$UNCONVERTED" "$(settings_line rule-converter-unset "$repo")"
quiet_git -C "$repo" config diff.words.textconv cat
check "a committed converter this Mac has a program for is counted" "$CONVERTED" "$(settings_line rule-converter "$repo")"
repo="$WORK/rule-local"; plain_repo "$repo" one; printf '%s\n' '*.txt binary' > "$repo/.git/info/attributes"
said="$(settings_line rule-local "$repo")"
check "a rule only this checkout holds is not counted as a committed one" "$UNMARKED" "$said"
check "and is counted as a local setting" "$HELD" "$said"
repo="$WORK/rule-masked"; plain_repo "$repo"; printf '%s\n' 'app/secretfile.txt binary' > "$repo/.gitattributes"; commit_in "$repo" one
printf '%s\n' 'app/secretfile.txt diff' > "$repo/.git/info/attributes"
check "a committed rule is counted where a rule of this checkout would hide it" "$MARKED" "$(settings_line rule-masked "$repo")"
UNREAD_RULES="checkouts whose committed rules could not be read: 1"
mkdir -p "$WORK/failing-git"
printf '%s\n' '#!/bin/sh' 'for word in "$@"; do [ "$word" != check-attr ] || exit 128; done' "exec \"$(command -v git)\" \"\$@\"" > "$WORK/failing-git/git"
chmod +x "$WORK/failing-git/git"
said="$(PATH="$WORK/failing-git:$PATH" settings_line rule-unread "$WORK/rule-text")"
check "committed rules git failed to read are said as not read" "$UNREAD_RULES" "$said"
check "with every rule read, none is said as not read" "checkouts whose committed rules could not be read: 0" "$(settings_line rule-read "$WORK/rule-text")"

SPOILED="$WORK/spoiled-git"
mkdir -p "$SPOILED"
cat > "$SPOILED/git" <<'SPOILED_GIT'
#!/bin/sh
here="${0%/*}"
while IFS= read -r want; do
  found=0
  for word in "$@"; do [ "$word" != "$want" ] || found=1; done
  [ "$found" -eq 1 ] || exec "$(cat "$here/real")" "$@"
done < "$here/words"
exit 128
SPOILED_GIT
chmod +x "$SPOILED/git"
command -v git > "$SPOILED/real"
spoiled_count() {
  local results="$1"
  shift
  out="$(PATH="$SPOILED:$PATH" bash "$TOOL" --results "$results" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" "$@" 2>&1)"; rc=$?
}
lines_of() { cat "$@" 2>/dev/null | wc -l | tr -d ' '; }
: > "$M/rules"; : > "$B/rules"
two_id="$(quiet_git -C "$REPO" rev-parse main~2)"
three_id="$(quiet_git -C "$REPO" rev-parse main~1)"

printf '%s\n' update-ref "$two_id" > "$SPOILED/words"
spoiled_count "$WORK/results-no-ref" --ranges 4 "$REPO"
check_eq "#3925 a range whose commit before it could not be set as what origin holds is written down as one that could not be placed" "1" "$(lines_of "$WORK/results-no-ref"/*.unplaced)"
check "#3925 and the count says so, and asks the rest" "merged ranges asked: 3 (could not be placed: 1)" "$out"
check_eq "#3925 and it does not fail the count" "0" "$rc"
printf '%s\n' symbolic-ref refs/remotes/origin/main > "$SPOILED/words"
spoiled_count "$WORK/results-no-head" --ranges 4 "$REPO"
check_eq "#3925 a range origin's main branch could not be named for is written down as one that could not be placed" "4" "$(lines_of "$WORK/results-no-head"/*.unplaced)"
check "#3925 and the count says so" "merged ranges asked: 0 (could not be placed: 4)" "$out"
printf '%s\n' rev-parse "$three_id^1^{commit}" > "$SPOILED/words"
spoiled_count "$WORK/results-no-parent" --ranges 4 "$REPO"
check_eq "#3925 a range whose commit before it could not be read is written down as one that could not be placed" "1" "$(lines_of "$WORK/results-no-parent"/*.unplaced)"
check "#3925 and the count says so, and asks the rest" "merged ranges asked: 3 (could not be placed: 1)" "$out"
kept_name="${kept_file##*/}"
mkdir -p "$WORK/results-no-note/${kept_name%.tsv}.unplaced"
printf '%s\n' update-ref "$two_id" > "$SPOILED/words"
spoiled_count "$WORK/results-no-note" --ranges 4 "$REPO"
check "#3925 a count that cannot write down a range it could not place stops and says so" "a range that could not be placed could not be written down" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"

for setup in "config branch.replay.merge" "remote set-url"; do
  printf '%s\n' "${setup% *}" "${setup#* }" > "$SPOILED/words"
  spoiled_count "$WORK/results-no-${setup#* }" --ranges 1 "$REPO"
  check "#3925 a repository whose throwaway clone could not be set up (${setup#* }) is one that could not be counted" "repositories given: 1 (not a repository: 0, could not be counted: 1)" "$out"
  check_eq "#3925 and no hook is asked in a clone left half set up (${setup#* })" "0" "$(lines_of "$WORK/results-no-${setup#* }"/*.tsv)"
done

printf '%s\n' for-each-ref refs/replace > "$SPOILED/words"
spoiled_count "$WORK/results-no-settings" --ranges 1 "$REPO"
check "#3925 a checkout whose local git settings could not be read is said as that, and not as one holding none" "checkouts whose local git settings could not be read: 1" "$out"
run_count "$WORK/results-settings-read" --ranges 1 "$REPO"
check "#3925 with every setting read, none is said as not read" "checkouts whose local git settings could not be read: 0" "$out"

for made in "run-hook|the program that starts a hook could not be written" "stand-ins/gh|the stand in for gh could not be written"; do
  name="${made%%|*}"; name="${name##*/}"
  mkdir -p "$WORK/scratch-pre-$name/${made%%|*}"
  out="$(bash "$TOOL" --results "$WORK/results-pre-$name" --scratch "$WORK/scratch-pre-$name" --main-hooks "$M" --branch-hooks "$B" --ranges 1 "$REPO" 2>&1)"; rc=$?
  check "#3925 a count that cannot write what it runs a hook with ($name) stops and says so" "${made#*|}" "$out"
  check_eq "#3925 and it stops as no count ($name)" "2" "$rc"
  check_eq "#3925 and keeps no answer ($name)" "0" "$(lines_of "$WORK/results-pre-$name"/*.tsv)"
done

for spoiled in "leftover|the folder a hook works in could not be made afresh" "fixed-asked|the request handed to a hook could not be written" \
  "fixed-out|the file a hook answers in could not be emptied" "fixed-said|the file a hook's other words go to could not be emptied" \
  "shut-out|what a hook answered could not be read" "shut-said|what a hook said beside its answer could not be read" \
  "gone-run-hook|a hook could not be started" "kept-fixed|an answer could not be added to those kept for a repository"; do
  behavior="${spoiled%%|*}"
  printf '%s\n' "check-style-guide.sh four $behavior" > "$M/rules"
  printf '%s\n' "$WORK/results-$behavior" > "$M/results"
  printf '%s\n' "$WORK/scratch-$behavior/tmp" > "$M/work-folder"
  out="$(bash "$TOOL" --results "$WORK/results-$behavior" --scratch "$WORK/scratch-$behavior" --main-hooks "$M" --branch-hooks "$B" --ranges 1 "$REPO" 2>&1)"; rc=$?
  chmod -R u+w "$WORK/scratch-$behavior" "$WORK/results-$behavior"
  check "#3925 a count whose own step failed ($behavior) stops and says which" "${spoiled#*|}" "$out"
  check_eq "#3925 and it stops as no count ($behavior)" "2" "$rc"
  check_eq "#3925 and keeps no answer it did not get ($behavior)" "0" "$(lines_of "$WORK/results-$behavior"/*.tsv)"
done
: > "$M/rules"

mkdir -p "$WORK/no-sum"
cat > "$WORK/no-sum/cksum" <<'NO_SUM'
#!/bin/sh
[ "$#" -eq 0 ] || exec /usr/bin/cksum "$@"
said="$(cat)"
case "$said" in *"no sum for this"*) exit 1 ;; esac
printf '%s' "$said" | /usr/bin/cksum
NO_SUM
chmod +x "$WORK/no-sum/cksum"
printf '%s\n' "check-style-guide.sh four words" > "$M/rules"
printf 'PUSH BLOCKED: no sum for this\n' > "$M/words.check-style-guide.sh.four"
out="$(PATH="$WORK/no-sum:$PATH" bash "$TOOL" --results "$WORK/results-no-sum" --scratch "$WORK/scratch" --main-hooks "$M" --branch-hooks "$B" --ranges 1 "$REPO" 2>&1)"; rc=$?
check "#3925 a count that cannot sum what a hook said stops and says so" "what a hook said could not be summed" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"
check_eq "#3925 and keeps no answer with its sum missing" "0" "$(lines_of "$WORK/results-no-sum"/*.tsv)"
: > "$M/rules"

run_count "$WORK/results-cut-row" --ranges 1 "$REPO"
cut_file="$(printf '%s\n' "$WORK/results-cut-row"/*.tsv)"
awk 'NR == 1 { print $1, $2, $3, $5, $6, $7; next } { print }' "$cut_file" > "$WORK/cut-row.tsv"
cp "$WORK/cut-row.tsv" "$cut_file"
run_count "$WORK/results-cut-row" --ranges 1 "$REPO"
check "#3925 a kept answer that is not in the form the count writes stops the count, where it was once left out of the totals" "an answer kept for a repository is not in the form the count writes" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"

run_count "$WORK/results-state" --ranges 1 "$REPO"
state_file="$(printf '%s\n' "$WORK/results-state"/*.state)"
rm -f "$state_file"; mkdir "$state_file"
run_count "$WORK/results-state" --ranges 1 "$REPO"
check "#3925 a count that cannot write down what became of a repository stops and says so" "what became of a repository could not be written down" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"

run_count "$WORK/results-list" --ranges 2 "$REPO"
list_file="$(printf '%s\n' "$WORK/results-list"/*.ranges)"
chmod a-w "$list_file"
run_count "$WORK/results-list" --ranges 4 "$REPO"
check "#3925 a count that cannot write the list of a repository's ranges stops, where it once counted an older list" "the list of a repository's ranges could not be written" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"
chmod 200 "$list_file"
run_count "$WORK/results-list" --ranges 4 "$REPO"
chmod 644 "$list_file"
check "#3925 a count that cannot read the list of a repository's ranges back stops, where it once left them all out" "the list of a repository's ranges could not be read" "$out"
check_eq "#3925 and it stops as no count" "2" "$rc"

EM="$(printf '\342\200\224')"
REAL="$WORK/real"
plain_repo "$REAL" clean
printf 'const label = "please wait %s loading";\n' "$EM" > "$REAL/app/copy.ts"
commit_in "$REAL" dash
printf 'const hidden = "please wait %s loading";\n' "$EM" > "$REAL/app/hidden.ts"
printf '%s\n' 'app/hidden.ts binary' > "$REAL/.gitattributes"
commit_in "$REAL" hidden
out="$(LESSONS_FILE="$WORK/no-lessons.md" bash "$TOOL" --results "$WORK/results-real" --scratch "$WORK/scratch" --main-hooks "$HOOKS" --branch-hooks "$HOOKS" "$REAL" 2>&1)"; rc=$?
check_eq "the real hooks asked against themselves end the count with exit 0" "0" "$rc"
check "and agree on every push" "same verdict: 15 (of those, said in other words: 0)" "$out"
style_refusals="$(LC_ALL=C grep -c '^[0-9a-f]* 0 refuse [0-9]* refuse [0-9]* [0-9]*$' "$WORK/results-real"/*.tsv)"
check_eq "the real style hook judges each replayed push: it refuses the one with a dash and the one whose dash a committed rule marks binary, and allows the clean one" "2" "$style_refusals"
check_eq "and the replay reads no push as unread" "0" "$(LC_ALL=C grep -c ' unread ' "$WORK/results-real"/*.tsv)"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
