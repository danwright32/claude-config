#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no stand in gh. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$HOOK_DIR/lib/gh-merge-gates-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/gh-merge-gates-harness.sh is missing, so there is no stand in gh and no guard to run a merge through. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_tests_through "$HOOK_DIR/bin/gh" "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/lib/settings-file.sh" "$HOOK_DIR/lib/gh-stdin-words.txt" "$HOOK_DIR/lib/merge-selector.py" "$HOOK_DIR/work_names_publish_gate.py" "$HOOK_DIR/block-red-merge.sh" "$HOOK_DIR/check-work-names-merge.sh" "$HOOK_DIR/pr-review-gate.sh" "$HOOK_DIR/require-changelog-tag.sh" "$HOOK_DIR/require-verification-run.sh"
gmg_world
gmg_world_files
gmg_doc_files

echo "gh-merge-gates: a merge on standard input or behind a gh alias, through the guard (#4360)"


doc_row() {
  local what="$1" word="$2" says="$3" out; shift 3
  : > "$CALLS"
  out="$(through "$@")"
  if holds "$out" "exit=0"; then fail "$what: the call was not refused: $out"; return; fi
  if called "$word"; then fail "$what: the call reached gh: $(cat "$CALLS")"; else pass; fi
  if holds "$out" "was not sent to GitHub"; then pass; else fail "$what: the refusal does not say the call was not sent: $out"; fi
  if holds "$out" "$says"; then pass; else fail "$what: the refusal does not say [$says]: $out"; fi
}
doc_row "a document from a file" "query=@land.graphql" "land.graphql" sh -c 'gh api graphql -F query=@land.graphql'
doc_row "a request body from a file" "--input body.json" "body.json" sh -c 'gh api graphql --input body.json'
doc_row "a document file that does not exist" "query=@gone.graphql" "gone.graphql" sh -c 'gh api graphql -F query=@gone.graphql'
doc_row "a request body on standard input" "--input -" "standard input" sh -c 'gh api graphql --input - < body.json'
doc_row "a document on standard input" "query=@-" "standard input" sh -c 'gh api graphql -F query=@- < land.graphql'
doc_row "a request body named as the standard input device" "--input /dev/stdin" "/dev/stdin" sh -c 'gh api graphql --input /dev/stdin < body.json'
doc_row "a request body that only reads, named as the standard input device" "--input /dev/stdin" "could not be read" sh -c 'gh api graphql --input /dev/stdin < look.json'
doc_row "a request body nested too deep to parse" "--input deep.json" "merges a pull request" sh -c 'gh api graphql --input deep.json'
doc_row "the same body on standard input" "--input -" "merges a pull request" sh -c 'gh api graphql --input - < deep.json'
doc_row "a body whose first of two query keys names the merge after a newline escape" "--input after-newline.json" "merges a pull request" sh -c 'gh api graphql --input after-newline.json'
doc_row "the same body on standard input" "--input -" "merges a pull request" sh -c 'gh api graphql --input - < after-newline.json'
doc_row "a document from a file, sent to /graphql" "query=@land.graphql" "land.graphql" sh -c 'gh api /graphql -F query=@land.graphql'
doc_row "a request body on standard input, sent to /graphql" "--input -" "standard input" sh -c 'gh api /graphql --input - < body.json'
doc_row "a request body on standard input, sent to the whole address" "--input -" "standard input" sh -c 'gh api https://api.github.com/graphql --input - < body.json'
doc_row "a document from a file, sent to the address in capitals" "query=@land.graphql" "https://api.github.com/GRAPHQL" sh -c 'gh api GRAPHQL -F query=@land.graphql'
doc_row "a request body on standard input, sent to the address in capitals" "--input -" "https://api.github.com/GRAPHQL" sh -c 'gh api GRAPHQL --input - < body.json'
doc_row "a document on standard input, sent to the address spelled with an escape" "query=@-" "https://api.github.com/%67raphql" sh -c 'gh api %67raphql -F query=@- < land.graphql'
: > "$CALLS"
out="$(through sh -c 'gh api GRAPHQL --input - < look.json')"
if holds "$out" "exit=0" && called "api GRAPHQL --input -"; then pass; else fail "control: a request body on standard input that only reads, sent to the address in capitals, did not reach gh: $out"; fi
printf 'land-doc:\n\tgh api graphql -F query=@land.graphql\n' >> "$FEAT/Makefile"
doc_row "make, whose recipe sends a file" "query=@land.graphql" "land.graphql" make -s land-doc
cat > "$FEAT/land_doc.py" <<'PY'
import subprocess, sys
body = open("body.json", "rb").read()
sys.exit(subprocess.run(["gh", "api", "graphql", "--input", "-"], input=body).returncode)
PY
doc_row "a python subprocess that writes the body to gh" "--input -" "standard input" python3 land_doc.py
out="$(through sh -c 'gh api graphql --input - < body.json')"
if holds "$out" "gh-guard-stdin"; then fail "the refusal names the file the guard kept standard input in, which is gone by the time it is read: $out"; else pass; fi
: > "$CALLS"
out="$(through sh -c 'gh api graphql -F query=@look.graphql')"
if holds "$out" "was not sent to GitHub"; then fail "control: a document that only reads was refused as a merge: $out"; else pass; fi

printf '%s\n' 'land: pr merge --squash' "shland: '!gh pr merge \"\$1\" --squash'" 'lv: run list' \
  'bydoc: api graphql -F query=@land.graphql' 'bypipe: api graphql --input -' \
  'bypipeq: api graphql --input=-' 'bypipef: api graphql -F query=@-' 'bydev: api graphql --input /dev/stdin' \
  'gq: api graphql' > "$ALIAS_FILE"
typed_alias="$(gate block-red-merge.sh "$FEAT" 'gh pr merge --squash 7' | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
if [ "${#typed_alias}" -ge 40 ] && holds "$typed_alias" "FAILURE"; then pass; else fail "control: the typed refusal of what the alias runs was not read, so the row below compares with nothing: [$typed_alias]"; fi
: > "$CALLS"
out="$(through gh land 7)"
if ! holds "$out" "exit=0" && ! called "land 7"; then pass; else fail "a gh alias that merges: the call was not refused, or reached gh: $out [$(cat "$CALLS")]"; fi
if holds "$out" "block-red-merge.sh" && holds "$out" "$typed_alias"; then pass; else fail "a gh alias that merges: the refusal is not the red checks gate's own message for the command the alias runs [$typed_alias]: $out"; fi
if holds "$out" "the gh alias land"; then pass; else fail "a gh alias that merges: the refusal does not say which alias the call went through: $out"; fi
doc_row "a shell alias that merges" "shland 7" "the gh alias shland" gh shland 7
doc_row "an alias that sends a document file" "bydoc" "land.graphql" gh bydoc
doc_row "an alias that sends GraphQL what is on standard input" "bypipe" "standard input" sh -c 'gh bypipe < body.json'
doc_row "an alias that sends GraphQL what is on standard input, written --input=-" "bypipeq" "standard input" sh -c 'gh bypipeq < body.json'
doc_row "an alias that sends GraphQL a document on standard input" "bypipef" "standard input" sh -c 'gh bypipef < land.graphql'
doc_row "an alias whose request body is named as the standard input device" "bydev" "/dev/stdin" sh -c 'gh bydev < body.json'
doc_row "an alias handed --input - after it" "gq --input" "standard input" sh -c 'gh gq --input - < body.json'
doc_row "an alias handed a field that reads standard input" "gq -F" "standard input" sh -c 'gh gq -F query=@- < land.graphql'
printf '%s\n' 'bycaps: api GRAPHQL --input -' 'byesc: api %67raphql -F query=@-' 'caps: api GRAPHQL' >> "$ALIAS_FILE"
doc_row "an alias that sends what is on standard input to the address in capitals" "bycaps" "standard input" sh -c 'gh bycaps < body.json'
doc_row "an alias that sends a document on standard input to the address spelled with an escape" "byesc" "standard input" sh -c 'gh byesc < land.graphql'
doc_row "an alias for the address in capitals, handed a document file" "caps -F" "https://api.github.com/GRAPHQL" sh -c 'gh caps -F query=@land.graphql'
gmg_copy_aliases
doc_row "an alias that sends what is on standard input to an address that is a placeholder" "byrepo" "standard input" sh -c 'gh byrepo < body.json'
doc_row "an alias that sends a document on standard input to an address that ends in a placeholder" "byowner" "standard input" sh -c 'gh byowner < land.graphql'
for a in cmt cmtf; do
  out="$(through sh -c "gh $a < look.json")"
  if holds "$out" "GraphQL" || holds "$out" "this call was not sent to GitHub"; then fail "an alias that sends standard input to a path in the checkout's repository ($a) was refused as one that may send it to GraphQL: $out"; else pass; fi
done
printf '%s\n' 'putesc: api -X PUT repos/acme/widget/pulls/7/%6Derge' 'putfill: api -X PUT repos/acme/widget/pulls/7/{repo}' >> "$ALIAS_FILE"
doc_row "an alias for a PUT of an address spelled with an escape" "putesc" "the gh alias putesc" gh putesc
doc_row "an alias for a PUT of an address that ends in a placeholder" "putfill" "the gh alias putfill" gh putfill
: > "$CALLS"
out="$(through sh -c 'gh gq -F query=@look.graphql')"
if holds "$out" "was not sent to GitHub"; then fail "control: an alias handed a document file that only reads was refused: $out"; else pass; fi
doc_row "an alias run by make" "land 7" "the gh alias land" sh -c 'printf "viaalias:\n\tgh land 7\n" > alias.mk && make -s -f alias.mk viaalias'
stdin_forms="$(grep -v -e '^#' -e '^$' "$HOOK_DIR/lib/gh-stdin-words.txt" | tr '\n' '|')"
if declare -F mg__sends_stdin >/dev/null; then pass; else fail "control: mg__sends_stdin is not defined here, so the rows below ask the guard's reader nothing"; fi
guard_reads() { mg__sends_stdin "$@" 2>/dev/null; }
alias_reads() { (cd "$FEAT" && HOME="$WORK/home" PATH="$WORK/real:$PATH" python3 "$HOOK_DIR/work_names_publish_gate.py" --alias -- "$@" 2>&1 </dev/null) | sed -n 3p; }
n_forms=0
IFS='|' read -r -a forms <<< "$stdin_forms"
for form in "${forms[@]}"; do
  n_forms=$((n_forms + 1))
  word="${form//\*/query}"
  printf 'form%s: api graphql %s\n' "$n_forms" "$word" >> "$ALIAS_FILE"
  if guard_reads api graphql "$word"; then pass; else fail "control: the guard's own reader does not read [$word], made from its spelling [$form], as standard input, so the row below asks about a word that is no spelling of it"; fi
  said="$(alias_reads "form$n_forms")"
  if [ "$said" = stdin ]; then pass; else fail "the guard reads [$word] as standard input in a call's own words, and the alias reader answers [$said] for an alias written with it, so that alias's standard input is read by nothing"; fi
  said="$(alias_reads gq "$word")"
  if [ "$said" = stdin ]; then pass; else fail "the guard reads [$word] as standard input in a call's own words, and the alias reader answers [$said] for an alias handed it as an argument, so that call's standard input is read by nothing"; fi
done
if [ "$n_forms" -ge 3 ]; then pass; else fail "control: $n_forms spellings of standard input were read from lib/gh-stdin-words.txt, so the rows above held few of them or none: [$stdin_forms]"; fi
for word in - --input=- query=@- body=@-; do
  if guard_reads api graphql "$word"; then pass; else fail "the guard's reader does not read [$word] as standard input, so lib/gh-stdin-words.txt lost a spelling gh reads and a document sent that way is read by nothing"; fi
  said="$(alias_reads gq "$word")"
  if [ "$said" = stdin ]; then pass; else fail "the alias reader answers [$said] for an alias handed [$word], so lib/gh-stdin-words.txt lost a spelling gh reads and that call's standard input is read by nothing"; fi
done
own_spellings="$(grep -n -e '--input=-' -e '=@-' "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/work_names_publish_gate.py" | grep -v -e '^[^:]*:[0-9]*:[[:space:]]*#' | tr '\n' ' ')"
if [ -z "$own_spellings" ]; then pass; else fail "a reader of gh's words spells standard input itself, outside lib/gh-stdin-words.txt, so the two lists can drift again: $own_spellings"; fi
printf 'formfile: api graphql --input=look.json\n' >> "$ALIAS_FILE"
if guard_reads api graphql --input=look.json; then fail "control: the guard's own reader reads --input=look.json as standard input"; else pass; fi
said="$(alias_reads formfile)"
if [ "$said" = "-" ]; then pass; else fail "control: the alias reader answers [$said] for an alias that names a file, where it answers - for one that does not read standard input"; fi
for addr in '{repo}' ':owner' 'orgs/{owner}' 'gra{branch}' 'repos/acme/widget/git/refs/heads/{branch}' 'x/{repo}/y/..'; do
  if guard_reads api "$addr" --input -; then pass; else fail "the guard does not read standard input sent to [$addr], where a placeholder may be the last of the address"; fi
  if guard_reads api "$addr" -F query=@-; then pass; else fail "the guard does not read a field on standard input sent to [$addr], where a placeholder may be the last of the address"; fi
done
for addr in 'repos/{owner}/{repo}/issues/7/comments' 'repos/:owner/:repo/issues/7/comments' '/repos/{owner}/{repo}/pulls?state=open'; do
  if guard_reads api "$addr" --input -; then fail "the guard reads standard input sent to [$addr], a path in the checkout's repository that is no GraphQL address"; else pass; fi
  if guard_reads api "$addr" -F body=@-; then fail "the guard reads a field on standard input sent to [$addr], a path in the checkout's repository that is no GraphQL address"; else pass; fi
done
: > "$CALLS"
out="$(through gh lv)"
if holds "$out" "was not sent to GitHub"; then fail "control: an alias that only lists runs was refused as a merge: $out"; else pass; fi
out="$(through gh notely 7)"
if holds "$out" "was not sent to GitHub"; then fail "control: a first word that is no alias was refused as a merge: $out"; else pass; fi
: > "$CALLS"
out="$(through gh -R acme/widget land 7)"
if ! holds "$out" "exit=0" && ! called "land 7"; then pass; else fail "a gh alias that merges, written behind a flag: the call was not refused, or reached gh: $out [$(cat "$CALLS")]"; fi
mv "$ALIAS_FILE" "$ALIAS_FILE.gone"
doc_row "a possible alias, with the aliases unreadable" "land 7" "could not be read" gh land 7
: > "$CALLS"
out="$(through gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: with the aliases unreadable gh run list did not reach gh: $out"; fi
mv "$ALIAS_FILE.gone" "$ALIAS_FILE"

: > "$CALLS"
out="$(through make -s look)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: gh run list, run by make, did not reach gh: $out"; fi
: > "$CALLS"
out="$(through sh -c 'gh run view 5 --json mergeable')"
if holds "$out" "exit=0" && called "run view 5 --json mergeable"; then pass; else fail "control: a read naming the word merge did not reach gh: $out"; fi


mpr_harness_result
