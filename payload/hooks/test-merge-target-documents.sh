#!/usr/bin/env bash
#
# test-merge-target-documents.sh: lib/merge-target.sh on a GraphQL document gh reads from a file
# (#4360), a document sent to another spelling of the GraphQL address (#4599), and every spelling
# of a merge GitHub serves reaching the reader (#4650).
#
# Part of lib/merge-target.sh's checks; lib/merge-target-harness.sh says how they are split into
# suites and how to find the rest (claude-config#5172).

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The world every suite of lib/merge-target.sh runs it in: the library, the counters, MERGE and the
# result line (lib/merge-target-harness.sh).
. "$HOOK_DIR/lib/merge-target-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-target-harness.sh is missing, so there is no world to run the library in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "merge-target: a GraphQL document gh reads from a file (#4360)"

# gh api sends GraphQL a document it reads from a file (-F query=@file, --input file), so the
# command itself names no merge. Asked with the session's folder, as every gate asks, the file is
# read: one that merges a pull request is a merge no gate can judge, one that cannot be read is
# refused by its name, and one that only reads passes as it did.
DOCS="$(mktemp -d "${TMPDIR:-/tmp}/mt-docs.XXXXXX")"
OTHER="$(mktemp -d "${TMPDIR:-/tmp}/mt-docs-other.XXXXXX")"
mkdir -p "$DOCS/sub" "$DOCS/two"
printf 'mutation($id: ID!) { mergePullRequest(input: {pullRequestId: $id}) { clientMutationId } }\n' > "$DOCS/land.graphql"
printf 'mutation { enablePullRequestAutoMerge(input: {pullRequestId: "PR_x"}) { clientMutationId } }\n' > "$DOCS/auto.graphql"
printf 'mutation { enqueuePullRequest(input: {pullRequestId: "PR_x"}) { clientMutationId } }\n' > "$DOCS/queue.graphql"
printf 'query { repository(owner: "acme", name: "widget") { pullRequest(number: 7) { mergeStateStatus mergeable } } }\n' > "$DOCS/look.graphql"
cp "$DOCS/look.graphql" "$DOCS/q.graphql"
cp "$DOCS/land.graphql" "$DOCS/sub/q.graphql"
cp "$DOCS/look.graphql" "$DOCS/sub/look.graphql"
cp "$DOCS/look.graphql" "$DOCS/two/look.graphql"
cp "$DOCS/look.graphql" "$DOCS/status-of-merge.graphql"
printf '%s\n' '{"query": "mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }", "variables": {}}' > "$DOCS/body.json"
# The escape is joined from two pieces so this file holds the backslash and the four digits apart.
printf '%s\n' '{"query": "mutation { m\'"u0065"'rgePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"}' > "$DOCS/escaped.json"
if grep -q -F 'm\'"u0065rgePullRequest" "$DOCS/escaped.json" && ! grep -q -F 'mergePullRequest' "$DOCS/escaped.json"; then pass
else fail "control: the fixture escaped.json spells the mutation with no JSON escape, so its row is about a plain body: $(cat "$DOCS/escaped.json")"; fi
printf '%s\n' '{"query": "query { viewer { login } }"}' > "$DOCS/look.json"
printf 'not json, and it names mergePullRequest\n' > "$DOCS/broken.json"

doc_merges() {  # $1 = command, $2 = a word the refusal must hold, $3 = what, $4 = session folder (DOCS when left out)
  local dir="${4:-$DOCS}"
  if mt_runs_merge "$1" "$dir" </dev/null && mt_is_pr_merge "$1" "$dir" </dev/null; then pass
  else fail "#4360 $3: not read as a merge by both questions: $1"; fi
  if mt_api_merge_untold "$1" </dev/null; then
    case "$MT_API_WHY" in *"$2"*) pass ;; *) fail "#4360 $3: the refusal does not say [$2]: $MT_API_WHY" ;; esac
  else fail "#4360 $3: no gate would refuse it: $1"; fi
}
doc_passes() {  # $1 = command, $2 = what, $3 = session folder (DOCS when left out)
  local dir="${3:-$DOCS}"
  if mt_runs_merge "$1" "$dir" </dev/null || mt_is_pr_merge "$1" "$dir" </dev/null; then fail "#4360 $2: read as a merge: $1"; else pass; fi
  if mt_api_merge_untold "$1" </dev/null; then fail "#4360 $2: refused: $MT_API_WHY"; else pass; fi
}

doc_merges "gh api graphql -F query=@land.graphql -f id=PR_x" "land.graphql" "a merge mutation in the file -F reads"
doc_merges "gh api graphql -F query=@land.graphql -f id=PR_x" "merges a pull request" "and the refusal says what the file does"
doc_merges "gh api graphql --field query=@land.graphql" "land.graphql" "the same through --field"
doc_merges "gh api graphql -Fquery=@land.graphql" "land.graphql" "the same with the value attached to -F"
doc_merges "gh api graphql --field=query=@land.graphql" "land.graphql" "the same with the value attached to --field"
doc_merges "gh api graphql -F query=@auto.graphql" "auto.graphql" "a file that turns auto merge on"
doc_merges "gh api graphql -F query=@queue.graphql" "queue.graphql" "a file that adds to the merge queue"
doc_merges "gh api graphql --input body.json" "body.json" "a request body that merges, from --input"
doc_merges "gh api graphql --input=body.json" "body.json" "the same with the value attached"
doc_merges "gh api --input body.json graphql" "body.json" "the same with the flag in front of the endpoint"
doc_merges "gh api graphql --input escaped.json" "escaped.json" "a body whose JSON spells the mutation with an escape"
doc_merges "gh api graphql --input broken.json" "broken.json" "a body that is not JSON and names the mutation"
doc_merges "rtk gh api graphql -F query=@land.graphql" "land.graphql" "the same behind rtk"
doc_merges "gh api graphql -F query=@$DOCS/land.graphql" "land.graphql" "a file named by its whole path, from another folder" "$OTHER"
doc_merges "cd sub && gh api graphql -F query=@q.graphql" "q.graphql" "a file read in the folder a cd moved to"
doc_merges "cd $DOCS/sub && gh api graphql -F query=@q.graphql" "q.graphql" "the same with the cd written whole, from another folder" "$OTHER"

# A file nothing here can read is refused by its name, never passed as holding nothing.
doc_merges "gh api graphql -F query=@gone.graphql" "gone.graphql" "a file that does not exist"
doc_merges "gh api graphql -F query=@gone.graphql" "could not be read" "and the refusal says it could not be read"
doc_merges "gh api graphql --input gone.json" "gone.json" "a request body that does not exist"
doc_merges "gh api graphql -F query=@sub" "could not be read" "a folder named as the file"
doc_merges "gh api graphql -F query=@land.graphql" "could not be read" "a file that is in another folder than the session's" "$OTHER"
doc_merges "cd nowhere && gh api graphql -F query=@look.graphql" "could not be read" "a file behind a cd to a folder that does not exist"
doc_merges "cd sub && gh api graphql -F query=@look.graphql; cd ../two && gh api graphql -F query=@look.graphql" "could not be read" "two calls in two folders, whose files nothing here places"
chmod 000 "$DOCS/two/look.graphql"
if [ -r "$DOCS/two/look.graphql" ]; then
  echo "SUITE-PART-UNMEASURED the row of a document file this user may not read, because this user reads a file whose mode is 000"
else
  doc_merges "cd two && gh api graphql -F query=@look.graphql" "could not be read" "a file this user may not read"
fi
chmod 644 "$DOCS/two/look.graphql"
# A name under /dev is a device or an open descriptor. What this reader finds there is its own,
# which is nothing when a command is typed, and gh reads the call's. So it is refused by its
# name, however the name is spelled, never read as a document that holds nothing.
doc_merges "gh api graphql --input /dev/stdin" "/dev/stdin" "a request body named as the standard input device"
doc_merges "gh api graphql --input /dev/stdin" "could not be read" "and the refusal says it could not be read"
doc_merges "gh api graphql --input=/dev/stdin" "/dev/stdin" "the same with the value attached"
doc_merges "gh api graphql -F query=@/dev/stdin" "/dev/stdin" "a document named as the standard input device"
doc_merges "gh api graphql --input /dev/fd/0" "/dev/fd/0" "a request body named as descriptor 0"
doc_merges "gh api graphql -F query=@/dev/fd/0" "/dev/fd/0" "a document named as descriptor 0"
doc_merges "gh api graphql --input /dev/null" "/dev/null" "a request body named as a device"
doc_merges "gh api graphql --input /dev/../dev/stdin" "could not be read" "the device named by a path that steps out and back"
doc_merges "gh api graphql --input //dev/stdin" "could not be read" "the device named with two slashes in front"
doc_merges "cd /dev && gh api graphql --input stdin" "could not be read" "the device named from the folder a cd moved to"
ln -s /dev/stdin "$DOCS/piped.json"
doc_merges "gh api graphql --input piped.json" "piped.json" "a link in the session's folder that leads to the device"
if [ -e /DEV/stdin ]; then
  doc_merges "gh api graphql --input /DEV/stdin" "could not be read" "the device named in capitals, on a disk that reads them as the same name"
else
  echo "SUITE-PART-UNMEASURED the row of the standard input device named in capitals, because this disk tells /DEV from /dev"
fi
# Only a regular file is read. A pipe made in the session's folder hands the next reader what its
# writer holds, and that reader is this one and then gh, so it is refused without being opened.
# The writer here hands every reader a query that merges nothing, which is what a reader that
# opened the pipe would pass on. It writes for as long as the pipe stands, and the pipe's keeper
# (lib/fifo-gate.sh) takes it away at the hang ceiling, so a reader that did open it is not held.
if pipe_said="$(fifo_gate_make "$DOCS/pipe.graphql" 2>&1)"; then
  ( while [ -p "$DOCS/pipe.graphql" ]; do printf 'query { viewer { login } }\n' > "$DOCS/pipe.graphql"; done ) 2>/dev/null &
  pipe_writer=$!
  ln -s pipe.graphql "$DOCS/to-pipe.graphql"
  doc_merges "gh api graphql -F query=@pipe.graphql" "pipe.graphql" "a pipe named as the document"
  doc_merges "gh api graphql -F query=@pipe.graphql" "could not be read" "and the refusal says it could not be read"
  doc_merges "gh api graphql --input to-pipe.graphql" "could not be read" "a link that leads to a pipe"
  kill "$pipe_writer" 2>/dev/null
  wait "$pipe_writer" 2>/dev/null
else
  echo "SUITE-PART-UNMEASURED the rows of a pipe named as the document, because no pipe could be made in $DOCS: ${pipe_said:-the pipe helper gave no reason}"
fi
# A document is read up to a cap and no further: one byte over is refused as unread, never judged
# on the part that fits, and one at the cap is read to its last byte.
doc_cap="$(sed -n 's/^DOC_MAX_BYTES = \([0-9][0-9]*\)$/\1/p' "$HOOK_DIR/lib/merge-selector.py")"
case "$doc_cap" in
  ''|*[!0-9]*) fail "#4360 control: the cap on a document's size was not read from lib/merge-selector.py (DOC_MAX_BYTES), so the rows of a document over it were not run: [$doc_cap]" ;;
  *)
    pass
    # $1 = file, $2 = its size in bytes, $3 = the text it starts with, $4 = the text it ends with.
    padded() { python3 -c 'import sys
head, tail = sys.argv[3].encode(), sys.argv[4].encode()
open(sys.argv[1], "wb").write(head + b" " * (int(sys.argv[2]) - len(head) - len(tail)) + tail)' "$@"; }
    padded "$DOCS/over.graphql" "$((doc_cap + 1))" 'query { viewer { login } }' ''
    padded "$DOCS/full.graphql" "$doc_cap" 'query { viewer { login } }' ''
    padded "$DOCS/full-land.graphql" "$doc_cap" 'mutation { ' 'mergePullRequest(input: {pullRequestId: "PR_x"}) { clientMutationId } }'
    if [ "$(wc -c < "$DOCS/over.graphql" | tr -d ' ')" = "$((doc_cap + 1))" ] && [ "$(wc -c < "$DOCS/full.graphql" | tr -d ' ')" = "$doc_cap" ] && [ "$(wc -c < "$DOCS/full-land.graphql" | tr -d ' ')" = "$doc_cap" ]; then pass
    else fail "#4360 control: the documents at the cap and one byte over it were not written at those sizes, so the rows below ask about other files"; fi
    doc_merges "gh api graphql -F query=@over.graphql" "over.graphql" "a document one byte over the cap, which only reads"
    doc_merges "gh api graphql -F query=@over.graphql" "could not be read" "and the refusal says it could not be read"
    doc_merges "gh api graphql -F query=@over.graphql" "$doc_cap bytes" "and names the cap"
    doc_merges "gh api graphql -F query=@full-land.graphql" "merges a pull request" "a document at the cap whose last bytes name the merge"
    ;;
esac
# A file of the session's own in a folder named dev is a file like any other.
mkdir -p "$DOCS/dev"
cp "$DOCS/look.graphql" "$DOCS/dev/stdin"
cp "$DOCS/land.graphql" "$DOCS/dev/land"

# The harmless side: a document that merges nothing passes, whatever its fields are named.
doc_passes "gh api graphql -F query=@look.graphql" "a query that reads mergeStateStatus and mergeable"
doc_passes "gh api graphql -F query=@q.graphql" "a query in the session's folder, beside a mutation of the same name in another"
doc_passes "cd sub && gh api graphql -F query=@look.graphql" "a query read in the folder a cd moved to"
doc_passes "gh api graphql --input look.json" "a request body that only reads"
doc_passes "gh api graphql -F query=@dev/stdin" "a query in a folder of the session's own named dev"
doc_merges "gh api graphql -F query=@dev/land" "dev/land" "control: a merge mutation in that folder is read"
if [ -f "$DOCS/full.graphql" ]; then doc_passes "gh api graphql -F query=@full.graphql" "a query exactly at the cap on a document's size"; fi
doc_passes "gh api graphql -F query=@look.graphql -F owner=@gone.txt" "a variable from a file, which is not the document"
doc_passes "gh api graphql -f query='query { viewer { login } }' -F owner=@gone.txt" "a document written in the command, beside a variable from a file"
doc_passes "gh api graphql -f query=@land.graphql" "-f, which sends the text after the equals sign as it is and reads no file"
doc_passes "gh api repos/acme/widget/issues --input gone.json" "a body sent to an endpoint that is not GraphQL"
doc_passes "echo graphql --input land.graphql" "the words written out, with no gh running them"
# Standard input is not here to read when a command is typed. The guard on gh reads it where the
# call runs (test-gh-merge-gates-stdin.sh), so the typed command passes as it did.
doc_passes "gh api graphql --input -" "a request body from standard input"
doc_passes "gh api graphql -F query=@-" "a document from standard input"

# A request body is read as text before it is read as JSON, and one whose JSON cannot be read
# is unread, never a body that merges nothing. Nested past what the parser follows, it stopped
# the reader, whose silence was read as no merge.
python3 -c 'import json, sys
folder = sys.argv[1]
land = "mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"
look = "query { viewer { login } }"
deep = "[" * 400000 + "]" * 400000
for name, query in (("deep.json", land), ("deep-look.json", look)):
    open(folder + "/" + name, "w").write("{\"query\": " + json.dumps(query) + ", \"variables\": " + deep + "}")
open(folder + "/wide.json", "wb").write(json.dumps({"query": land}).encode("utf-16"))
open(folder + "/nested-look.json", "w").write(json.dumps({"query": look, "variables": {"a": {"b": [[[1]]]}}}))' "$DOCS"
printf 'not json, and it names no merge\n' > "$DOCS/notjson.json"
# The capital P of the mutation's name is written as JSON's escape for it, a backslash and u0050.
printf '%s%s%s\n' '{"query": "mutation { merge' '\' 'u0050ullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }", "query": "query { viewer { login } }"}' > "$DOCS/twice.json"
deep_size="$(wc -c < "$DOCS/deep.json" | tr -d ' ')"
if [ "$deep_size" -ge 800000 ] && [ "$deep_size" -le "${doc_cap:-0}" ] && [ -s "$DOCS/wide.json" ] && grep -q -F 'u0050ullRequest' "$DOCS/twice.json" && ! grep -q 'mergePullRequest' "$DOCS/twice.json"; then pass
else fail "#4360 control: the request bodies the rows below ask about were not written as meant, or the nested one ($deep_size bytes) is over the cap (${doc_cap:-unread}) and is refused for its size"; fi
doc_merges "gh api graphql --input deep.json" "merges a pull request" "a body nested too deep to parse, which names the merge"
# How deep a parser follows depends on the Python and its stack, so the row of a body it cannot
# follow is asked only where this one does not follow this body.
if python3 -c 'import json, sys
try:
    json.loads(open(sys.argv[1]).read())
except RecursionError:
    sys.exit(0)
sys.exit(1)' "$DOCS/deep-look.json" 2>/dev/null; then
  doc_merges "gh api graphql --input deep-look.json" "could not be read" "a body nested too deep to parse, which names no merge"
else
  echo "SUITE-PART-UNMEASURED the row of a request body nested too deep to parse that names no merge, because this python3 parsed a body nested 400000 deep"
fi
doc_merges "gh api graphql --input notjson.json" "could not be read" "a body that is not JSON and names no merge"
doc_merges "gh api graphql --input wide.json" "could not be read" "a body written in an encoding the reader does not read"
doc_merges "gh api graphql --input twice.json" "merges a pull request" "a body that spells the merge with a JSON escape, in a key it writes twice"

# The names are looked for as plain text, with no edge of a word asked for on either side, in the
# file's bytes and in every key and every string the body's JSON holds once a parser has read its
# escapes. A JSON escape for a newline or a tab ends in a letter, which stood right in front of
# the name and hid it from a search for a whole word, and a key written twice hid the first
# value from a reader that kept the last.
land_args='(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'
second=', "query": "query { viewer { login } }"}'
printf '%s%s%s\n' '{"query": "mutation {\nmergePullRequest' "$land_args\"" "$second" > "$DOCS/after-newline.json"
printf '%s%s%s\n' '{"query": "mutation {\tenablePullRequestAutoMerge' "$land_args\"" "$second" > "$DOCS/after-tab.json"
printf '%s%s%s\n' '{"query": "mutation { mergePullRequest' "$land_args\"" "$second" > "$DOCS/first-of-two.json"
printf '%s%s%s%s%s\n' '{"query": "mutation {\nmerge' '\' 'u0050ullRequest' "$land_args\"" "$second" > "$DOCS/escape-and-newline.json"
printf '%s\n' '{"query": "query { viewer { login } }", "variables": {"a": [{"b": ["x", "y\nenqueuePullRequest"]}]}}' > "$DOCS/nested-value.json"
printf '%s\n' '{"query": "query { viewer { login } }", "variables": {"a": {"b": "mergePullRequest"}}}' > "$DOCS/nested-plain.json"
printf '%s\n' '{"x\nmergePullRequest": 1, "query": "query { viewer { login } }"}' > "$DOCS/in-a-key.json"
printf '%s\n' '{"query": "query { premergePullRequests }"}' > "$DOCS/longer-word.json"
printf 'query { premergePullRequests }\n' > "$DOCS/longer-word.graphql"
printf '{"query": "mutation { merge\377PullRequest(input: {pullRequestId: \\"PR_x\\"}) { clientMutationId } }"}\n' > "$DOCS/bad-bytes.json"
if grep -q -F '{\nmergePullRequest' "$DOCS/after-newline.json" && grep -q -F '{\tenablePullRequestAutoMerge' "$DOCS/after-tab.json" \
  && grep -q -F 'u0050ullRequest' "$DOCS/escape-and-newline.json" && ! grep -q 'mergePullRequest' "$DOCS/escape-and-newline.json" \
  && grep -q -F 'y\nenqueuePullRequest' "$DOCS/nested-value.json" \
  && [ "$(grep -o '"query"' "$DOCS/after-newline.json" | grep -c .)" = 2 ] \
  && python3 -c 'import json, sys
for name in sys.argv[2:]:
    json.loads(open(sys.argv[1] + "/" + name).read())' "$DOCS" after-newline.json after-tab.json first-of-two.json escape-and-newline.json nested-value.json nested-plain.json in-a-key.json longer-word.json 2>/dev/null; then pass
else fail "#4360 control: the request bodies with JSON escapes and keys written twice were not written as meant, or are not JSON a parser reads, so the rows below ask about other files"; fi
doc_merges "gh api graphql --input after-newline.json" "merges a pull request" "a body whose first of two query keys names the merge right after a newline escape"
doc_merges "gh api graphql --input after-tab.json" "merges a pull request" "the same after a tab escape, turning auto merge on"
doc_merges "gh api graphql --input escape-and-newline.json" "merges a pull request" "the same with part of the name spelled as an escape too"
doc_merges "gh api graphql --input nested-value.json" "merges a pull request" "a merge name after a newline escape in a string nested in the variables"
doc_merges "gh api graphql --input in-a-key.json" "merges a pull request" "a merge name after a newline escape in a key"
doc_merges "gh api graphql --input longer-word.json" "merges a pull request" "a body whose query holds a merge name inside a longer word, refused on the safe side"
doc_merges "gh api graphql -F query=@longer-word.graphql" "merges a pull request" "a document file that holds a merge name inside a longer word"
doc_merges "gh api graphql --input bad-bytes.json" "could not be read" "a body with a byte that is no text inside the name"
doc_merges "gh api graphql --input first-of-two.json" "merges a pull request" "a body whose first of two query keys names the merge plainly"
doc_merges "gh api graphql --input nested-plain.json" "merges a pull request" "a merge name written plainly in a string nested in the variables"
doc_passes "gh api graphql --input nested-look.json" "a body that only reads, with variables nested a few levels"

# The reader's answer is one line of seven fields, and a run that ends any other way did not
# read the command: it exited with an error, or printed no line, or a line cut short. Every gate
# must refuse that, saying the reader stopped, where its silence was once read as no merge.
real_selector="$MT_SELECTOR"
printf 'import sys\nsys.stderr.write("a reader that broke\\n")\nsys.exit(3)\n' > "$DOCS/stops.py"
printf 'pass\n' > "$DOCS/silent.py"
printf 'import sys\nsys.stdout.write("\\t\\tpr")\n' > "$DOCS/short.py"
printf 'import sys\nsys.stdout.write("\\t\\t\\t\\t\\t\\t")\nsys.exit(1)\n' > "$DOCS/late.py"
printf 'import sys\nsys.stdout.write("\\t\\t\\t\\t\\t\\t")\n' > "$DOCS/nothing-named.py"
stopped_row() {  # $1 = the stand in reader, $2 = command, $3 = a word the refusal must hold, $4 = what
  MT_SELECTOR="$DOCS/$1"
  if mt_api_merge_untold "$2" </dev/null; then
    case "$MT_API_WHY" in *"stopped"*"$3"*) pass ;; *) fail "#4360 $4: the refusal does not say the reader stopped, with [$3]: $MT_API_WHY" ;; esac
  else fail "#4360 $4: no gate would refuse it: $2"; fi
  MT_SELECTOR="$real_selector"
}
api_put="gh api -X PUT repos/acme/widget/pulls/7/merge"
stopped_row stops.py "$MERGE 7" "exit status 3" "a reader that exits with an error, on gh's own merge command"
stopped_row stops.py "$api_put" "exit status 3" "the same on a merge through the REST endpoint"
stopped_row stops.py "gh api graphql -F query=@look.graphql" "exit status 3" "the same on a document from a file"
stopped_row stops.py "gh api repos/acme/widget/pulls/7 --jq .mergeable" "exit status 3" "the same on a read that names the word merge"
stopped_row silent.py "$api_put" "printed no answer" "a reader that ends well and prints nothing"
stopped_row short.py "$api_put" "printed no answer" "a reader that prints a line cut short"
stopped_row late.py "$api_put" "exit status 1" "a reader that prints an answer naming no merge and then exits with an error"
MT_SELECTOR="$DOCS/stops.py"
if mt_runs_merge "$api_put" "$DOCS" </dev/null && mt_is_pr_merge "$api_put" "$DOCS" </dev/null; then pass
else fail "#4360 a merge through the REST endpoint, with a reader that stopped, is not read as a merge by both questions"; fi
MT_SELECTOR="$DOCS/nothing-named.py"
if mt_api_merge_untold "gh api repos/acme/widget/pulls/7 --jq .mergeable" </dev/null; then fail "#4360 control: a reader that ends well and answers that nothing is named was refused: $MT_API_WHY"; else pass; fi
MT_SELECTOR="$real_selector"
if mt_api_merge_untold "gh api repos/acme/widget/pulls/7 --jq .mergeable" </dev/null; then fail "#4360 control: with the real reader back, a read that names the word merge is refused: $MT_API_WHY"; else pass; fi

# A command that names a merge and sends a document from a file was refused before any file was
# read, and still is, whatever the file holds: reading it must let through nothing refused before.
c="gh api graphql -F query=@status-of-merge.graphql"
if mt_runs_merge "$c" "$DOCS" </dev/null && mt_api_merge_untold "$c" </dev/null; then
  case "$MT_API_WHY" in *"not written in the command"*) pass ;; *) fail "#4360 a command naming a merge, with its document in a file, is refused in other words than before: $MT_API_WHY" ;; esac
else fail "#4360 a command naming a merge, with its document in a file that only reads, passed, and it was refused before the file was read"; fi

# Asked with the command alone, as the shared table above asks, no file is read: the script files
# a command runs are read only with the session's folder too.
MT_SESSION_DIR=""
if (cd "$DOCS" && mt_runs_merge "gh api graphql -F query=@land.graphql" </dev/null); then fail "#4360 asked with no session folder, a document file was read"; else pass; fi

# The reader answers a command holding a byte that is not UTF-8 under a UTF-8 locale, where Python
# prints strictly. The shell reader replaces such a byte before the gates ask, but when it cannot
# read the command the gates hand the reader the raw words, so the reader is asked here directly.
# Its answer names the document's file, and it must print that name rather than stop. No such file
# is made: APFS refuses the name, so the answer is that the file could not be read.
odd_cmd="gh api graphql -F query=@land-$(printf '\377').graphql"
odd_locale=""
if . "$HOOK_DIR/lib/test_bad_byte_locale.sh"; then odd_locale="$(bad_byte_locale)"
else fail "#4360 lib/test_bad_byte_locale.sh is missing, so the rows of a command that is not UTF-8 have no locale to run under"; fi
if [ -z "$odd_locale" ]; then :
elif [ "$(LC_ALL="$odd_locale" python3 -c 'import sys; print(sys.stdout.errors)')" != "strict" ]; then
  echo "SUITE-PART-UNMEASURED the rows of a command that is not UTF-8, because python3 does not print strictly under a UTF-8 locale here (locale [$odd_locale])"
else
  odd_rc=0
  odd_answer="$(cd "$DOCS" && LC_ALL="$odd_locale" MT_CMD="$odd_cmd" MT_DOC_FILES=1 MT_DOC_DIR="$DOCS" python3 "$HOOK_DIR/lib/merge-selector.py" 2>&1)" || odd_rc=$?
  odd_tabs="${odd_answer//[!$'\t']/}"
  if [ "$odd_rc" -eq 0 ] && [ "${#odd_tabs}" -eq 6 ]; then pass
  else fail "#4360 the reader asked about a command holding a byte that is not UTF-8 did not print its answer (exit $odd_rc): $(printf '%s' "$odd_answer" | tail -1)"; fi
  case "$odd_answer" in
    *nofile*land-*) pass ;;
    *) fail "#4360 the reader's answer about a document named by a word that is not UTF-8 does not say that file could not be read: $odd_answer" ;;
  esac
fi

echo "merge-target: a document sent to another spelling of the GraphQL address (#4599)"

# The file is read wherever the address may lead to a GraphQL endpoint: one that merges is
# refused by the file's name where the address is GitHub's own, and by the address where nothing
# here can place it, and one that only reads passes at every spelling.
doc_merges "gh api /graphql -F query=@land.graphql" "land.graphql" "#4599 a merge in a file sent to /graphql"
doc_merges "gh api https://api.github.com/graphql --input body.json" "body.json" "#4599 a request body that merges, sent to the whole address"
doc_merges "gh api GRAPHQL -F query=@land.graphql" "https://api.github.com/GRAPHQL" "#4599 a merge in a file sent to the address in capitals"
doc_merges "gh api Graphql --input body.json" "https://api.github.com/Graphql" "#4599 a request body that merges, sent to the address with one capital"
doc_merges "gh api %67raphql --input body.json" "https://api.github.com/%67raphql" "#4599 a request body that merges, sent to the address spelled with an escape"
doc_merges "gh api %67raphql -F query=@land.graphql" "https://api.github.com/%67raphql" "#4599 a merge in a file sent to the address spelled with an escape"
doc_merges "gh api --hostname ghe.example.invalid graphql -F query=@land.graphql" "https://ghe.example.invalid/api/graphql" "#4599 a merge in a file sent to another host"
doc_merges "gh api GRAPHQL -F query=@gone.graphql" "could not be read" "#4599 a file that does not exist, sent to the address in capitals"
doc_merges "gh api %67raphql --input gone.json" "could not be read" "#4599 a request body that does not exist, sent to the address spelled with an escape"
doc_passes "gh api /graphql -F query=@look.graphql" "#4599 a file that only reads, sent to /graphql"
doc_passes "gh api GRAPHQL -F query=@look.graphql" "#4599 a file that only reads, sent to the address in capitals"
doc_passes "gh api %67raphql --input look.json" "#4599 a request body that only reads, sent to the address spelled with an escape"
doc_merges "gh api '{branch}' --input body.json" "https://api.github.com/{branch}" "#4599 a request body that merges, sent to an address that is the checkout's branch"
doc_merges "gh api :branch --input body.json" "https://api.github.com/:branch" "#4599 the same with the placeholder's other form"
doc_passes "gh api '{branch}' --input look.json" "#4599 a request body that only reads, sent to an address that is the checkout's branch"
# Every placeholder gh fills in may be the word, in a repository or for an owner named graphql.
for a in "'{repo}'" "'{owner}'" ":repo" ":owner"; do
  bare="$(printf '%s' "$a" | tr -d "'")"
  doc_merges "gh api $a --input body.json" "https://api.github.com/$bare" "#4599 a request body that merges, sent to an address that is the placeholder [$bare]"
  doc_merges "gh api $a -F query=@land.graphql" "https://api.github.com/$bare" "#4599 a merge in a file sent to an address that is the placeholder [$bare]"
  doc_passes "gh api $a --input look.json" "#4599 a request body that only reads, sent to an address that is the placeholder [$bare]"
done
doc_passes "gh api 'repos/{owner}/{repo}/issues/7/comments' -F body=@land.graphql" "#4599 control: a file that names the mutation, sent to the checkout's repository where no GraphQL endpoint stands"
# One filter stands in front of the reader for a document in a file: mfw_names_graphql in
# lib/merge-first-words.sh, which mt__gh_may_send_document asks too. Another stands in front of
# it for a call to a merge endpoint that holds none of a merge's words and needs no file:
# mfw_names_merge_endpoint in the same file, which mt__gh_read_on asks. Each answers from a
# command's text, so both are held here to the reader's own placing of each address (api_address
# in lib/merge-selector.py): every address the reader may place at a GraphQL or a merge endpoint
# is sent on, and a placeholder inside a path that goes on, which names the checkout's repository
# and no endpoint, is not.
# shellcheck source=lib/merge-first-words.sh
. "$HOOK_DIR/lib/merge-first-words.sh"
if declare -F mfw_names_graphql >/dev/null && declare -F mfw_names_merge_endpoint >/dev/null && declare -F mfw_may_merge >/dev/null; then pass
else fail "#4599 control: lib/merge-first-words.sh did not load with mfw_names_graphql and mfw_names_merge_endpoint, so the rows below ask nothing"; fi
filled_names="$(sed -n 's/^FILLED = re\.compile(r":(?:\([a-z|]*\))\\b|\\{(?:\([a-z|]*\))\\}")$/\1 \2/p' "$HOOK_DIR/lib/merge-selector.py")"
n_filled=0
MT_SESSION_DIR="$DOCS"
if [ -n "$filled_names" ] && [ "${filled_names% *}" = "${filled_names#* }" ]; then
  for name in $(printf '%s' "${filled_names% *}" | tr '|' ' '); do
    n_filled=$((n_filled + 1))
    for form in "{$name}" ":$name"; do
      if mfw_names_graphql "gh api $form --input body.json"; then pass; else fail "#4599 mfw_names_graphql does not send on an address that is the placeholder [$form], which lib/merge-selector.py fills in"; fi
      if mt__gh_may_send_document "gh api $form --input body.json"; then pass; else fail "#4599 mt__gh_may_send_document does not read on a file sent to an address that is the placeholder [$form], which lib/merge-selector.py fills in"; fi
    done
    # The guard's last resort, for when the file holding the filter did not load, is written by
    # hand in bin/gh and is asked nothing here, so its words are read.
    n_lines="$(grep -c -F '*[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*' "$HOOK_DIR/bin/gh")"
    line="$(grep -F '*[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*' "$HOOK_DIR/bin/gh")"
    case "$n_lines|$line" in
      1\|*"*\"{$name}\"*"*"*:$name*"*) pass ;;
      *) fail "#4599 the last resort in bin/gh does not hold the placeholder [$name] in both its forms, which lib/merge-selector.py fills in ($n_lines lines hold it): $line" ;;
    esac
  done
fi
# The control: a pattern that read as no names would agree with any filter at all.
if [ "$n_filled" -ge 3 ]; then pass; else fail "#4599 the placeholders lib/merge-selector.py fills in read as $n_filled names: [$filled_names]"; fi
# The addresses are built from each placeholder with what may stand before and after it, as
# written and as a loose reading undoes it, and the reader places each one. The reader prints its
# own answer as it loads, so the rows go to a file.
cat > "$DOCS/addresses.py" <<'PY'
import importlib.util
import itertools
import sys

spec = importlib.util.spec_from_file_location("merge_selector", sys.argv[1])
reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reader)

marks = [form % name for name in sys.argv[3].split("|") for form in ("{%s}", ":%s")]
front = ["", "/", "repos/", "repos/acme/", "repos/{owner}/", "repos/:owner/", "orgs/", "x/", "gra", "x",
         "https://api.github.com/", "https://", "repos/acme/widget/pulls/7/", "//", "./", "a/../"]
back = ["", "/", "/issues", "/issues/7/comments", "/..", "/x/..", "/x/../..", "/x/ ..", "/.", "/./x",
        "?x=1", "#x", "/x?y=..", "x", "ql", ".git", "\\x", "\\..", "/x\\..", "/ ", "/ /x", "//x",
        "/{repo}", "/:repo", "/{repo}/pulls", "/x/y/../..", "/x/y/..", "/-x", "/_x", "/7", "s", "_x",
        "/{branch}", "/{x}", "/:x", "/x/\u00a0.."]
spelled = ["graphql", "/graphql", "GRAPHQL", "Graphql", "graphql/", "graphql;x", "graphql.json",
           "https://api.github.com/graphql", "https://ghe.example.invalid/api/graphql", "%67raphql",
           "gra%70hql", "x/%2e%2e/graphql", "x/%2E%2E/%67raphql", "%2567raphql", "api/v3/../graphql"]
merges = ["repos/acme/widget/pulls/7/merge", "repos/acme/widget/pulls/7/merge/", "repos/acme/widget/pulls/7/Merge",
          "repos/acme/widget/pulls/7/MERGE", "repos/acme/widget/pulls/7/mERGE", "repos/acme/widget/pulls/7/%6Derge",
          "repos/acme/widget/pulls/7/%6derge", "repos/acme/widget/pulls/7/merg%65",
          "repos/acme/widget/pulls/7/%4D%45%52%47%45", "repos/acme/widget/pulls/7/%256Derge",
          "repos/acme/widget/pulls/7/x/%2e%2e/%6Derge", "repos/acme/widget/pulls/7/x/../MERGE",
          "repos/acme/widget/pulls/7/MERGE/", "repos/acme/widget/pulls/7/MERGE;x",
          "repos/acme/widget/pulls/7/MERGE.json", "repos/acme/widget/pulls/7/MERGE?x=1",
          "repos/acme/widget/PULLS/7/MERGE", "repos/acme/widget/pulls\\7\\MERGE", "repos/acme/widget/pulls/7/ MERGE",
          "repos/acme/widget/pull%73/7/MERGE", "repos/acme/widget/pulls/%37/MERGE", "/repos/acme/widget/pulls/7/MERGE",
          "https://api.github.com/repos/acme/widget/pulls/7/%6Derge",
          "https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/MERGE",
          "repos/{owner}/{repo}/pulls/7/MERGE", "repos/:owner/:repo/pulls/7/%6Derge"]
ordinary = ["repos/{owner}/{repo}/issues/7/comments", "repos/:owner/:repo/issues/7/comments",
            "/repos/{owner}/{repo}/pulls?state=open", "repos/{owner}/{repo}/contents/README.md",
            "repos/{owner}/{repo}/git/refs/heads/main", "repos/acme/widget/branches/{branch}/protection",
            "repos/{owner}/{repo}/branches/:branch/protection", "orgs/{owner}/repos",
            "repos/{owner}/{repo}/issues/7/comments?per_page=100", "repos/acme/widget/issues/7/comments"]

with open(sys.argv[2], "w") as rows:
    seen = set()
    for kind, addresses in (("ordinary", ordinary), ("merge", merges), ("spelled", spelled),
                            ("built", (f + m + b for f, m, b in itertools.product(front, marks, back)))):
        for address in addresses:
            if address in seen:
                continue
            seen.add(address)
            where = reader.api_address(address, "")
            rows.write("%s\t%s\t%s\t%s\n" % (kind, where["graphql"] or "-", where["merge"] or "-", address))
PY
n_may=0; n_not=0; n_ordinary=0; n_merge=0
if MT_CMD="" python3 -B "$DOCS/addresses.py" "$HOOK_DIR/lib/merge-selector.py" "$DOCS/addresses.tsv" "${filled_names% *}" >/dev/null 2>"$DOCS/addresses.err"; then
  while IFS=$'\t' read -r kind in_graphql in_merge address; do
    case "$kind|$in_graphql|$in_merge" in
      ordinary\|-\|-)
        n_ordinary=$((n_ordinary + 1))
        if mfw_names_graphql " gh api $address --input - "; then fail "#4599 mfw_names_graphql sends on [$address], an ordinary path the reader places at no GraphQL or merge endpoint"; else pass; fi
        if mt__gh_may_send_document "gh api '$address' -F body=@note.md"; then fail "#4599 mt__gh_may_send_document reads on a file sent to [$address], an ordinary path the reader places at no GraphQL or merge endpoint"; else pass; fi ;;
      ordinary\|*)
        fail "#4599 control: the reader places the ordinary path [$address] at an endpoint (graphql [$in_graphql], merge [$in_merge]), so it is no row of a path that names none" ;;
      *\|-\|-) n_not=$((n_not + 1)) ;;
      merge\|-\|*) ;;
      *)
        n_may=$((n_may + 1))
        if mfw_names_graphql " gh api $address --input - "; then pass; else fail "#4599 mfw_names_graphql does not send on [$address], which the reader may place at an endpoint (graphql [$in_graphql], merge [$in_merge])"; fi
        if mt__gh_may_send_document "gh api '$address' --input body.json"; then pass; else fail "#4599 mt__gh_may_send_document does not read on a file sent to [$address], which the reader may place at an endpoint (graphql [$in_graphql], merge [$in_merge])"; fi ;;
    esac
    # A merge endpoint is asked with any method but GET and needs no file, so a call that names
    # none is held to the reader's placing too. The first filter is handed the call's words, as
    # the guard on gh hands them.
    case "$kind|$in_merge" in
      merge\|-)
        fail "#4599 control: the reader places [$address], a merge endpoint in another spelling, at no merge endpoint, so it is no row of one" ;;
      ordinary\|*)
        # The question of a merge endpoint in another spelling is still answered no for it. The
        # call can write, so it is sent on all the same, and the reader places it at no merge.
        if mfw_names_merge_endpoint "gh api -X PUT '$address'"; then fail "#4599 mfw_names_merge_endpoint says a PUT of [$address], an ordinary path the reader places at no merge endpoint, may name one"; else pass; fi
        if mt__gh_may_name_endpoint "gh api -X PUT '$address'" 2>/dev/null; then fail "#4599 mt__gh_may_name_endpoint says a PUT of [$address], an ordinary path the reader places at no merge endpoint, may name one"; else pass; fi
        if mfw_may_merge "gh api -X PUT '$address'"; then pass; else fail "#4650 the first filter drops a PUT of [$address], a gh api call that can write"; fi
        if mt__gh_read_on "gh api -X PUT '$address'" 2>/dev/null; then pass; else fail "#4650 the reader's own filter drops a PUT of [$address], a gh api call that can write"; fi
        if mt_runs_merge "gh api -X PUT '$address'" "$DOCS" </dev/null; then fail "#4650 a PUT of [$address], an ordinary path, is read as a merge once the reader has it"; else pass; fi ;;
      *\|-) ;;
      *)
        n_merge=$((n_merge + 1))
        if mfw_may_merge "gh api -X PUT '$address'"; then pass; else fail "#4599 the first filter does not send on a PUT of [$address], which names no file and which the reader may place at a merge endpoint [$in_merge]"; fi
        if mt__gh_read_on "gh api -X PUT '$address'"; then pass; else fail "#4599 the reader does not read on a PUT of [$address], which names no file and which it may place at a merge endpoint [$in_merge]"; fi ;;
    esac
  done < "$DOCS/addresses.tsv"
else
  fail "#4599 the reader could not be asked where each address leads: $(tail -1 "$DOCS/addresses.err")"
fi
# The control: rows that asked about few addresses, or of one kind only, would hold the filter to little.
if [ "$n_may" -ge 500 ] && [ "$n_not" -ge 500 ] && [ "$n_ordinary" -ge 10 ]; then pass
else fail "#4599 control: the reader placed $n_may addresses at an endpoint and $n_not at none, with $n_ordinary ordinary paths, so the rows above held the filter to few of them"; fi
if [ "$n_merge" -ge 100 ]; then pass
else fail "#4599 control: the reader placed $n_merge addresses at a merge endpoint, so the rows above held the filters to few of them"; fi
MT_SESSION_DIR=""
# The gates' first filter is asked directly, with the payload a gate hands it. A call that holds
# none of a merge's words is sent on where its address may be a merge endpoint, file or no file.
for c in "gh api -X PUT repos/acme/widget/pulls/7/{repo}" "gh api -X PUT repos/acme/widget/pulls/7/%6Derge" "gh api -X PUT repos/acme/widget/pulls/7/MERGE" "gh api --method PUT repos/acme/widget/pulls/7/:branch" "gh api repos/acme/widget/pulls/{branch} -f sha=a1b2c3" "gh api -X PUT repos/acme/widget/pulls/7/MERGE --input body.json"; do
  if mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"; then pass; else fail "#4599 the first filter does not send on [$c], which holds none of a merge's words and may be sent to a merge endpoint"; fi
done
for c in "printf '%02d' 7" "hg log --format=%ad -1" "cat MERGE_HEAD.txt" "ls {repo}"; do
  if mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"; then fail "#4599 the first filter sends on [$c], which runs no gh api call that may reach a merge endpoint"; else pass; fi
done
# A payload that holds git's letters is sent on for another reason, whatever its address spells: a
# git command can push with no word of a push in its text (claude-config#5456).
for c in "git log --format=%ad -1" "git rebase MERGE_HEAD"; do
  if mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"; then pass; else fail "#5456 the first filter drops [$c], a git command, before any gate reads its subcommand"; fi
done
# A gh api call that can write is sent on whatever its address spells (#4650), a path in the
# checkout's repository included.
for c in "gh api -X PUT repos/{owner}/{repo}/issues/7/labels" "gh api -X PUT repos/acme/widget/issues/7/labels" "gh api repos/{owner}/{repo}/issues/7/comments --input -"; do
  if mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$c\"}}"; then pass; else fail "#4650 the first filter drops [$c], a gh api call that can write"; fi
done
if mfw_may_merge '{"tool_name":"Bash","tool_input":{"command":"gh api {repo} --input -"}}'; then pass; else fail "#4599 the first filter does not send on a request body for an address that is the placeholder {repo}"; fi
if mfw_may_merge '{"tool_name":"Bash","tool_input":{"command":"gh api orgs/{owner} -F query=@land.gql"}}'; then pass; else fail "#4599 the first filter does not send on a file for an address that ends in the placeholder {owner}"; fi
doc_passes "gh api repos/acme/widget/issues/7/comments -F body=@land.graphql" "#4599 control: a file that names the mutation, sent where no GraphQL endpoint stands"

echo "merge-target: every spelling of a merge GitHub serves reaches the reader (claude-config#4650)"

# THE SHARED TABLE of spellings (lib/merge-spellings.tsv), which test-gh-merge-gates-copy.sh holds the
# guard on gh to as well. A row reaches the reader past the gates' first filter when the filter
# sends its payload on. It reaches the reader past the reader's own filter when a stand in reader
# that stops is what answers: a command read on is then refused as one the reader stopped on,
# where one the filter dropped is passed with the reader never started.
SPELLINGS="$HOOK_DIR/lib/merge-spellings.tsv"
SP="$(mktemp -d)"
spelled_payload() {  # $1 = command ; the hook payload a gate is handed for it
  local c="${1//\\/\\\\}"
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "${c//\"/\\\"}"
}
n_spelled=0; n_files=0; spelled_kinds=" "
while IFS=$'\t' read -r api by what c; do
  case "$api" in
    file) printf '%s' "$what" > "$SP/$by"; n_files=$((n_files + 1)); continue ;;
    rest|graphql) ;;
    *) continue ;;
  esac
  n_spelled=$((n_spelled + 1))
  case "$spelled_kinds" in *" $api/$by "*) ;; *) spelled_kinds+="$api/$by " ;; esac
  if mfw_may_merge "$(spelled_payload "$c")"; then pass; else fail "#4650 the gates' first filter drops a spelling GitHub serves ($api, $what): $c"; fi
  MT_SESSION_DIR="$SP"
  if mt__gh_read_on "$c"; then pass; else fail "#4650 the reader's own filter drops a spelling GitHub serves ($api, $what): $c"; fi
  MT_SELECTOR="$DOCS/stops.py"
  if mt_runs_merge "$c" "$SP" </dev/null && mt_api_merge_untold "$c" </dev/null; then
    case "$MT_API_WHY" in *stopped*) pass ;; *) fail "#4650 a spelling GitHub serves ($api, $what) was refused in other words than the reader stopping, so nothing shows the reader was started for it: $c: $MT_API_WHY" ;; esac
  else fail "#4650 a spelling GitHub serves ($api, $what) passed with a reader that stops, so the reader was never started for it: $c"; fi
  MT_SELECTOR="$real_selector"
done < "$SPELLINGS"
MT_SESSION_DIR=""
# The control: a table that read as few rows, or of one kind, would hold the filters to little.
if [ "$n_spelled" -ge 40 ] && [ "$n_files" -ge 3 ]; then pass
else fail "#4650 control: the shared table read as $n_spelled rows and $n_files files from $SPELLINGS"; fi
for kind in rest/github rest/gh rest/shell graphql/github graphql/gh graphql/shell; do
  case "$spelled_kinds" in *" $kind "*) pass ;; *) fail "#4650 control: the shared table holds no row of the kind $kind: [$spelled_kinds]" ;; esac
done
# The JSON escapes are in the files as written, or the rows naming them ask about plain bodies.
if grep -q -F 'm\'"u0065rgePullRequest" "$SP/escaped.json" && ! grep -q -F 'mergePullRequest' "$SP/escaped.json" \
  && grep -q -F 'qu\'"u0065ry" "$SP/escaped-key.json" && ! grep -q -F '"query"' "$SP/escaped-key.json"; then pass
else fail "#4650 control: the bodies with a JSON escape were not written as the table holds them"; fi
# The control for the stand in reader: with it in place a command the filter drops still passes.
MT_SELECTOR="$DOCS/stops.py"
if mt_runs_merge "gh api repos/acme/widget/pulls/7" "$SP" </dev/null; then fail "#4650 control: a read through gh api, which no filter sends on, was refused with a reader that stops, so the rows above show nothing about the filters"; else pass; fi
MT_SELECTOR="$real_selector"
rm -rf "$SP"

# Which calls can write is said once, by mfw_api_may_write: gh api with a method, a field, a
# request body or GraphQL's address, in each form gh takes the flag. The method is not read here,
# so a GET named by its flag is sent on for the reader to place.
for c in "gh api -X PUT repos/acme/widget/issues/7/labels" "gh api -XDELETE repos/acme/widget/git/refs/heads/topic" \
  "gh api -X=PATCH repos/acme/widget/pulls/7" "gh api --method POST repos/acme/widget/issues" \
  "gh api --method=PUT repos/acme/widget/issues/7/lock" "gh api -iX PUT repos/acme/widget/issues/7/lock" \
  "gh api -iXPUT repos/acme/widget/issues/7/lock" "gh api repos/acme/widget/issues/7/comments -f body=hello" \
  "gh api repos/acme/widget/issues/7/comments -fbody=hello" "gh api repos/acme/widget/issues/7/comments -F body=@note.md" \
  "gh api repos/acme/widget/issues/7/comments --raw-field body=hello" "gh api repos/acme/widget/issues/7/comments --field body=hello" \
  "gh api -if body=hello repos/acme/widget/issues/7/comments" "gh api -iF body=hello repos/acme/widget/issues/7/comments" \
  "gh api repos/acme/widget/issues/7/comments --input note.json" "gh api repos/acme/widget/issues/7/comments --input=note.json" \
  "gh api graphql -f query='{ viewer { login } }'" "gh api -X GET repos/acme/widget/pulls -f state=open"; do
  if mfw_api_may_write "$c"; then pass; else fail "#4650 mfw_api_may_write says a gh api call that can write cannot: $c"; fi
  if mfw_may_merge "$(spelled_payload "$c")"; then pass; else fail "#4650 the gates' first filter drops a gh api call that can write: $c"; fi
  MT_SESSION_DIR="$DOCS"
  if mt__gh_read_on "$c"; then pass; else fail "#4650 the reader's own filter drops a gh api call that can write: $c"; fi
  if mt_runs_merge "$c" "$DOCS" </dev/null; then fail "#4650 control: a gh api call that writes and merges nothing is read as a merge once the reader has it: $c"; else pass; fi
done
# A GraphQL call that names no document sends one nothing here read, so the reader does not pass it.
MT_SESSION_DIR="$DOCS"
if mt_runs_merge "gh api graphql" "$DOCS" </dev/null && mt_api_merge_untold "gh api graphql" </dev/null; then pass
else fail "#4650 a GraphQL call that names no document is passed as one that merges nothing, and no document was read"; fi
for c in "gh api repos/acme/widget/pulls/7" "gh api repos/acme/widget/pulls/7 --jq .title" \
  "gh api --paginate repos/acme/widget/pulls" "gh api -H 'Accept: application/vnd.github+json' repos/acme/widget/pulls/7" \
  "git status" "ls -la src/api" "rm -f notes.txt" "git log -X theirs" "ls src/api/x-files" \
  "git diff -- src/api/auto-fix.ts" "cat docs/api/pre-Flight.md" "ls api/re--input api/a--method"; do
  if mfw_api_may_write "$c"; then fail "#4650 mfw_api_may_write says a command that is no gh api call that can write may be one: $c"; else pass; fi
  # A command that holds git's letters, github's among them, is sent on for another reason: a git
  # command can push with no word of a push in its text (claude-config#5456). The rest are dropped.
  case "$c" in
    *[Gg][Ii][Tt]*)
      if mfw_may_merge "$(spelled_payload "$c")"; then pass; else fail "#5456 the gates' first filter drops a command that holds git's letters before any gate reads it: $c"; fi ;;
    *)
      if mfw_may_merge "$(spelled_payload "$c")"; then fail "#4650 the gates' first filter sends on a command that is no gh api call that can write: $c"; else pass; fi ;;
  esac
  if mt__gh_read_on "$c"; then fail "#4650 the reader's own filter reads on a command that is no gh api call that can write: $c"; else pass; fi
done
# A flag on a line of its own follows a newline or a tab, which a payload's JSON writes as a
# backslash and a letter, and the command's own text as the character.
for c in '{"tool_name":"Bash","tool_input":{"command":"gh api repos/acme/widget/issues/7/labels \\\n-X PUT"}}' \
  '{"tool_name":"Bash","tool_input":{"command":"gh api repos/acme/widget/issues/7/labels\t-f name=bug"}}' \
  '{"tool_name":"Bash","tool_input":{"command":"gh api \"-XPUT\" repos/acme/widget/issues/7/lock"}}' \
  '{"tool_name":"Bash","tool_input":{"command":"-F body=@note.md gh api repos/acme/widget/issues/7/comments"}}'; do
  if mfw_may_merge "$c"; then pass; else fail "#4650 the gates' first filter drops a gh api call whose flag follows a newline, a tab or a quote: $c"; fi
done
if mfw_api_may_write "-X PUT api repos/acme/widget/issues/7/lock"; then pass; else fail "#4650 mfw_api_may_write misses a flag that is the first of a call's words"; fi
if mt__gh_read_on $'gh api repos/acme/widget/issues/7/labels \\\n-X PUT'; then pass; else fail "#4650 the reader's own filter drops a gh api call whose flag starts a line"; fi
# A command that is no gh api call, holds api and holds one of the flags as a word is sent on by
# both filters, and the reader answers that it merges nothing. So does a gh api write whose address
# holds a variable the command does not set.
MT_SESSION_DIR="$DOCS"
for c in "rm -f src/api/tmp.log" "curl -X POST https://example.com/api/v1/things -d '{}'" \
  "git commit -F msg.txt -- src/api/x.ts" "grep -iF api notes.txt" "kubectl logs -f deploy/api" \
  "tail -f logs/api.log" 'gh api -X PATCH "repos/$R/pulls/$N" -f base=main'; do
  if mfw_may_merge "$(spelled_payload "$c")"; then pass; else fail "#4650 the gates' first filter drops a command that holds api and a flag as a word, which the README says it sends on: $c"; fi
  if mt__gh_read_on "$c"; then pass; else fail "#4650 the reader's own filter drops a command that holds api and a flag as a word: $c"; fi
  if mt_runs_merge "$c" "$DOCS" </dev/null; then fail "#4650 a command that holds api and a flag as a word and merges nothing is read as a merge: $c"; else pass; fi
  if mt_api_merge_untold "$c" </dev/null; then fail "#4650 a command that holds api and a flag as a word and merges nothing is read as a merge nothing can name: $c: $MT_API_WHY"; else pass; fi
done
# A document in a file is read only with the session's folder. So a call that may send GraphQL one
# is not read on when asked with the command alone or of a script's own commands, and neither is
# any call where no reader is installed. A write that names a file and no GraphQL address has no
# document to read, so it is read on in both, and its address is read as the shell hands it over.
AT_ME="gh api -X PUT repos/acme/widget/pulls/7/m''erge -f commit_title='by @me'"
MT_SESSION_DIR=""
if mt__gh_read_on "gh api graphql --input body.json"; then fail "#4650 asked with no session folder, a call naming GraphQL, a file and no merge is read on, and the file it names is one nothing reads"; else pass; fi
if mt__gh_read_on "gh api gra''phql -f query='{viewer{login}}'"; then pass; else fail "#4650 asked with no session folder, a call that can write and names no file is not read on"; fi
if mt__gh_read_on "$AT_ME" && mt__is_pr_merge_read "$AT_ME" </dev/null; then pass
else fail "#4650 asked with no session folder, a PUT to a merge endpoint cut by a quote is not read as a merge once a field holds an at sign: $AT_ME"; fi
if mt__gh_read_on "gh api repos/acme/widget/issues/7/comments -F body=@note.md" && ! mt__is_pr_merge_read "gh api repos/acme/widget/issues/7/comments -F body=@note.md" </dev/null; then pass
else fail "#4650 asked with no session folder, a comment whose body is a file is not read on, or is read as a merge"; fi
MT_SESSION_DIR="$DOCS"
if (MT__DOC_OFF=1; mt__gh_read_on "$AT_ME" && mt__is_pr_merge_read "$AT_ME" </dev/null); then pass
else fail "#4650 asked of a script's own commands, a PUT to a merge endpoint cut by a quote is not read as a merge once a field holds an at sign: $AT_ME"; fi
if (MT__DOC_OFF=1; mt__gh_read_on "gh api graphql -F query=@land.graphql"); then fail "#4650 asked of a script's own commands, a call that may send GraphQL a document from a file is read on, and no file is read for a script"; else pass; fi
mkdir -p "$DOCS/scripts"
printf '%s\n' '#!/usr/bin/env bash' "gh api -X PUT repos/acme/widget/pulls/7/merge -f commit_title='by @me'" > "$DOCS/scripts/land.sh"
if (cd "$DOCS/scripts" && mt_runs_merge "bash land.sh" "$DOCS/scripts" </dev/null); then pass
else fail "#4650 a script that PUTs to a merge endpoint, with an at sign in a field, is not read as a merge"; fi
printf '%s\n' '#!/usr/bin/env bash' "gh api repos/acme/widget/issues/7/comments -F body=@note.md" > "$DOCS/scripts/land.sh"
if (cd "$DOCS/scripts" && mt_runs_merge "bash land.sh" "$DOCS/scripts" </dev/null); then fail "#4650 control: a script that posts a comment from a file is read as a merge, so the row above shows nothing"; else pass; fi
MT_SESSION_DIR=""
if (MT_SELECTOR="$DOCS/no-such-reader.py"; mt__gh_read_on "gh api -X PUT repos/acme/widget/issues/7/labels"); then fail "#4650 with no reader installed, a gh api call that can write and names no merge is read on, and nothing can read it"; else pass; fi
rm -rf "$DOCS" "$OTHER"

mt_harness_result
