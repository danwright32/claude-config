#!/usr/bin/env bash
# Tests that the guard on gh (bin/gh) asks the merge gates before a merge a program runs
# (claude-config#4485).
#
# Run: bash ~/.claude/hooks/test-gh-merge-gates.sh
#
# The merge gates read a Bash command. A gh that make, python, npm or a Monitor's shell starts is
# found at bin/gh, first on a session's PATH, and no gate is handed it. This suite holds:
#   1. The real gates, asked through the guard, in the world of lib/merge-push-route-harness.sh,
#      whose stand in gh answers that pull request 7's checks failed: a merge run by make, by a
#      python subprocess, by an npm script and by a shell loop is refused with the red checks
#      gate's own words, the same it gives the hook, and never reaches gh, with or without the
#      gate's override word in the program's environment. A read reaches gh.
#   2. A copy of the guard and its libraries beside stand in gates, for what the real gates cannot
#      be made to do in a throwaway world: an allowed merge reaches gh with its arguments, its
#      standard input and its exit code; each way a gate refuses (a deny, an ask, an exit code,
#      a deny beside other output) stops it; a gate that ran out of its own time is asked again;
#      the gate is handed the call as a typed command, with the words that say what the merge is
#      about taken from the environment and no override word, in the command or in the gate's own
#      environment; and a guard that cannot ask (no gate listed, a library gone) refuses a merge
#      and still runs everything else.
#   3. Every word the real gates read from a command's text is sorted: an override, which the
#      guard leaves out, or a word about the merge, which it writes.
#   4. The rule for which hooks are merge gates is written in lib/merge-gates.sh and nowhere else
#      in the hooks, the suites or the tools, and the harness fails a suite when that library
#      did not load.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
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
for tool in jq python3 make; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: $(basename "$0"): $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  }
done
mpr_make_feat
mpr_gates
# The stand in gh answers about acme/widget's pull request 7, so the checkout the merges run in
# names that repository as its remote, and the red checks gate reads the pull request's checks.
git -C "$FEAT" remote set-url origin https://github.com/acme/widget.git

# The gh the guard finds past itself: it records each call, saves what a merge read on standard
# input, exits FAKE_MERGE_RC for a merge, and answers every read as the harness's stand in does.
# It lists the aliases in ALIAS_FILE as gh alias list prints them, failing as gh does when that
# file is gone, and a GraphQL call whose document is in a file or on standard input is recorded
# as sent, with what standard input held saved.
mkdir -p "$WORK/real"
CALLS="$WORK/gh-calls"; STDIN_SEEN="$WORK/gh-stdin"; ALIAS_FILE="$WORK/aliases"
cat > "$WORK/real/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALLS"
case "\$*" in
  "alias list")
    [ -f "$ALIAS_FILE" ] || { echo "failed to read the config file" >&2; exit 1; }
    cat "$ALIAS_FILE"; exit 0 ;;
  *"pr merge"*|*"/merge"*|*mergePullRequest*)
    case " \$* " in *" - "*|*" -") cat > "$STDIN_SEEN" ;; esac
    echo "the stand in gh merged: \$*"
    exit "\${FAKE_MERGE_RC:-0}" ;;
  "repo view acme/widget --json"*)
    # The work names guard asks whether the repository is public before it lets a write through,
    # and reads the work repository list to check the text the write publishes.
    if [ -f "$WORK/repo-view.json" ]; then cat "$WORK/repo-view.json"; exit 0; fi ;;
  *"contents/repos.json")
    if [ -f "$WORK/work-list.json" ]; then cat "$WORK/work-list.json"; exit 0; fi ;;
  *"api graphql"*"@"*|*"api graphql"*"--input"*)
    case " \$* " in *" - "*|*"=@- "*) cat > "$STDIN_SEEN" ;; esac
    echo "the stand in gh sent a document: \$*"
    exit 0 ;;
esac
exec "$WORK/bin/gh" "\$@"
EOF
chmod +x "$WORK/real/gh"
called() { grep -q -F -e "$1" "$CALLS" 2>/dev/null; }

# ---- 1. the real gates, through the guard ----
echo "gh-merge-gates: a merge a program runs is refused by the real gates (#4485)"

GUARDED="$HOOK_DIR/bin:$WORK/real:$PATH"
through() {  # a command and its words, run in FEAT with the guard first on PATH ; prints its output, then exit=<code>
  local out rc
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$GUARDED" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}

# What the red checks gate tells the hook about this merge, typed: the guard must say the same.
MERGE='gh pr merge 7 --squash'
typed="$(gate block-red-merge.sh "$FEAT" "$MERGE")"
if refused "$typed"; then pass; else fail "control: block-red-merge.sh did not refuse the typed merge of a pull request whose checks failed: $typed"; fi
typed_why="$(printf '%s\n' "$typed" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
if [ "${#typed_why}" -ge 40 ]; then pass; else fail "control: the typed refusal's reason was not read, so the rows below compare with nothing: [$typed]"; fi
if holds "$typed_why" "FAILURE"; then pass; else fail "control: the typed refusal is not about the pull request's failed check, so the rows below are not rows of a red pull request: [$typed_why]"; fi

printf 'land:\n\tgh pr merge 7 --squash\nlook:\n\tgh run list\n' > "$FEAT/Makefile"
cat > "$FEAT/land.py" <<'PY'
import subprocess, sys
sys.exit(subprocess.run(["gh", "pr", "merge", "7", "--squash"]).returncode)
PY
printf '%s\n' '{"name":"stand-in","version":"1.0.0","private":true,"scripts":{"land":"gh pr merge 7 --squash"}}' > "$FEAT/package.json"

red_row() {  # $1 = what runs the merge, the rest = the command
  local what="$1" out; shift
  : > "$CALLS"
  out="$(through "$@")"
  if holds "$out" "exit=0"; then fail "$what: the merge was not refused: $out"; return; fi
  if called "pr merge 7"; then fail "$what: the merge reached gh: $(cat "$CALLS")"; return; fi
  if holds "$out" "block-red-merge.sh"; then pass; else fail "$what: the refusal does not name the gate that refused: $out"; fi
  if holds "$out" "$typed_why"; then pass; else fail "$what: the refusal is not the red checks gate's own message [$typed_why]: $out"; fi
}
red_row "make" make -s land
red_row "a python subprocess" python3 land.py
if command -v npm >/dev/null 2>&1; then
  red_row "an npm script" npm run --silent land  # row-may-skip: a machine with no npm runs the else branch
else
  echo "SUITE-PART-UNMEASURED the row of a merge run by an npm script, because npm is not on PATH"
fi
red_row "a Monitor's shell loop" bash -c 'until gh pr merge 7 --squash; do echo "not merged yet"; break; done; gh pr merge 7 --squash'
red_row "a shell handed the command" sh -c 'gh pr merge 7 --squash'

# An override word in the environment is no override to the guard. Typed in front of the merge,
# where the hook reads it, the same word is one to the gate, which is what makes these rows about
# the guard leaving it out. The typed merge pins the stand in's head, because that word lifts the
# rules about the checks and not the commit pin (claude-config#4867).
typed_over="$(gate block-red-merge.sh "$FEAT" "ALLOW_RED_MERGE=1 $MERGE --match-head-commit a1b2c3d4e5f60718293a4b5c6d7e8f9012345678")"
if refused "$typed_over"; then fail "control: block-red-merge.sh refused the typed merge with ALLOW_RED_MERGE=1 in front, so the override rows below would be red for another reason: $typed_over"; else pass; fi
red_row "make, with the override in its environment" env ALLOW_RED_MERGE=1 make -s land
red_row "a python subprocess, with the override in its environment" env ALLOW_RED_MERGE=1 python3 land.py
red_row "a shell that exports the override" bash -c 'export ALLOW_RED_MERGE=1; gh pr merge 7 --squash'
out="$(through env ALLOW_RED_MERGE=1 make -s land)"
if holds "$out" "ALLOW_RED_MERGE" && holds "$out" "left out"; then pass; else fail "the refusal does not say the guard left out the override word it found in the environment: $out"; fi
out="$(through make -s land)"
if holds "$out" "left out"; then fail "control: with no override word in the environment the refusal says one was left out: $out"; else pass; fi

# The GitHub API through gh, which every gate reads as a merge too.
api_row() {  # $1 = what, $2 = a word the call holds, the rest = the command
  local what="$1" word="$2" out; shift 2
  : > "$CALLS"
  out="$(through "$@")"
  if holds "$out" "exit=0"; then fail "$what: the merge was not refused: $out"; return; fi
  if called "$word"; then fail "$what: the merge reached gh: $(cat "$CALLS")"; else pass; fi
  if holds "$out" "this merge was not sent to GitHub"; then pass; else fail "$what: the refusal does not say the merge was not sent: $out"; fi
}
api_row "gh's flags in front of pr merge" "merge 7" sh -c 'gh -R acme/widget pr merge 7 --squash'
api_row "gh's flags between pr and merge" "merge 7" sh -c 'gh pr -R acme/widget merge 7 --squash'
api_row "the REST merge endpoint" "pulls/7/merge" sh -c 'gh api -X PUT repos/acme/widget/pulls/7/merge'
api_row "a GraphQL merge" "mergePullRequest" sh -c 'gh api graphql -f query="mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"'
# gh sends the call wherever its address leads, so every other spelling of GitHub's GraphQL
# address, and every address nothing here can place, is a merge to the guard as the bare word is
# (#4599). test-merge-target-address.sh holds each spelling to where the real gh sends it.
GQL_DOC='-f query="mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"'
for addr in /graphql https://api.github.com/graphql "'graphql?x=1'" "--hostname github.com /graphql" \
  graphql/ GRAPHQL /GRAPHQL Graphql https://api.github.com/GRAPHQL //graphql ./graphql %67raphql \
  http://api.github.com/graphql "--hostname ghe.example.invalid graphql" "--hostname ghe.example.invalid /graphql" \
  "'{branch}'" ":branch"; do
  api_row "a GraphQL merge sent to [$addr]" "mergePullRequest" sh -c "gh api $addr $GQL_DOC"
done
for addr in "'repos/acme/widget/pulls/7/merge?x=1'" repos/acme/widget/pulls/7/./merge \
  repos/acme/widget/pulls/7/x/../merge repos/acme/widget/pulls/7/Merge REPOS/acme/widget/pulls/7/merge \
  repos/acme/widget/pull%73/7/merge; do
  api_row "the REST merge endpoint written [$addr]" "/7/" sh -c "gh api -X PUT $addr"
done
# The same endpoint in a call that holds none of a merge's words: the word in other capitals,
# with an escape in it, or left for the checkout to fill in.
for addr in repos/acme/widget/pulls/7/MERGE repos/acme/widget/pulls/7/%6Derge "'repos/acme/widget/pulls/7/{repo}'" \
  repos/acme/widget/pulls/7/:branch; do
  api_row "a PUT of [$addr], which holds none of a merge's words" "/7/" sh -c "gh api -X PUT $addr"
done
out="$(through sh -c 'gh api repos/acme/widget/pulls/7/%6Derge')"
if holds "$out" "was not sent to GitHub"; then fail "control: a GET of an address that may be a merge endpoint was refused as a merge: $out"; else pass; fi
: > "$CALLS"
out="$(through sh -c 'gh api /graphql -f query="query { repository(owner: \"acme\", name: \"widget\") { pullRequest(number: 7) { mergeable } } }"')"
if holds "$out" "was not sent to GitHub"; then fail "control: a read sent to /graphql was refused as a merge: $out"; else pass; fi
out="$(through sh -c 'gh api GRAPHQL -f query="query { repository(owner: \"acme\", name: \"widget\") { pullRequest(number: 7) { mergeable } } }"')"
if holds "$out" "was not sent to GitHub"; then fail "control: a read sent to an address nothing places was refused as a merge: $out"; else pass; fi

# The verification merge check's file mode read, built by merge_check.py itself as need() sends it
# (claude-config#5308), for files whose paths hold a merge's words, quotes, a space, a newline and
# gh's own placeholders: the guard reads its document on the command line and lets it through. The
# same read with its document in a file, as it was sent before, is held, so the row measures the
# form and not a guard that lets every read by.
cat > "$FEAT/modes.py" <<'PY'
import json, os, subprocess, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import merge_check as mc
paths = ["payload/skills/verification-guides/scripts/merge_check.py", "merge", "src/merge it/it's \"quoted\".ts",
         "src/mutation {mergePullRequest}.ts", "src/$(x)/{owner}/@x.ts", "src/new\nline.ts", "pr merge 7"]
body = mc._modes_request("acme/widget", {(c * 40, p) for c in "12" for p in paths})
if sys.argv[2] == "file":
    with open("modes.ask", "w", encoding="utf-8", errors="strict") as f:
        json.dump(body, f)
    args = ["api", "graphql", "--input", "modes.ask"]
else:
    calls = mc._modes_calls("acme/widget", {(c * 40, p) for c in "12" for p in paths})
    if len(calls) != 1 or calls[0] != mc._modes_args(body):
        sys.exit("merge_check.py built %d calls, not the one asked for" % len(calls))
    args = calls[0]
sys.exit(subprocess.run(["gh"] + args).returncode)
PY
MODES_LIB="$HOOK_DIR/../skills/verification-guides/scripts"
: > "$CALLS"
out="$(through python3 modes.py "$MODES_LIB" inline)"
if holds "$out" "exit=0" && ! holds "$out" "was not sent to GitHub"; then pass; else fail "the merge check's file mode read, its document on the command line, was held by the guard: $out"; fi
if called "api graphql -f query=query(" && ! called "--input"; then pass; else fail "the merge check's file mode read did not reach gh with its document on the command line: $(cat "$CALLS")"; fi
: > "$CALLS"
out="$(through python3 modes.py "$MODES_LIB" file)"
if holds "$out" "was not sent to GitHub" && ! called "--input"; then pass; else fail "control: the file mode read with its document in a file was not held, so the row above measures nothing: $out"; fi

# ---- every call of the verification skill sent from a file or standard input (#5317) ----
echo "gh-merge-gates: no GitHub call the verification skill or its merge gate makes is held for its form (#5317)"
# The guard cannot read what gh takes from a file or from standard input, so it may hold such a call
# as a possible merge, and a held read of the merge check leaves the judge refusing. This scan reads
# the skill's scripts and the hook that gathers the merge check's answers for the three ways gh
# takes what it sends from elsewhere (a body by --input, a field's value by =@, a pull request's or
# an issue's text by --body-file), and runs each call it finds through the real guard as the code
# builds it. A line it finds and has no way to run fails the scan, so a new such call is put
# through the guard on the day it is written.
cat > "$FEAT/fedscan.py" <<'PY'
import base64, json, os, re, sys
sys.dont_write_bytecode = True
lib, hook, mode = sys.argv[1], sys.argv[2], sys.argv[3]
sys.path.insert(0, lib)
FED = re.compile(r"--input\b|=@|--body-file\b")
# Each line found that this scan can run, by its file and its text, and what runs it.
KNOWN = {("screenshots.py", 'args = ["api", "--method", method, path, "--input", "-"]'): "screenshots"}
# screenshots.py's calls of _api: a read names its address alone, a write names its method too.
ADDR = r'"([^"]+)"\s*%\s*(?:\([^)]*\)|[\w.]+)'
READ = re.compile(r"_api\(gh,\s*" + ADDR + r"\s*\)")
WRITE = re.compile(r"_api\(gh,\s*" + ADDR + r'\s*,\s*"([A-Z]+)"')
SHA = "a" * 40
# A body for each write, of the shape screenshots.py sends. The pull request's text holds a merge's
# words, as a real description often does.
BODIES = {
    ("repos/%s/git/blobs", "POST"): {"content": base64.b64encode(b"\x89PNG\r\n\x1a\n" + bytes(range(256))).decode("ascii"),
                                     "encoding": "base64"},
    ("repos/%s/git/trees", "POST"): {"tree": [{"path": "pr-7/%s/list.png" % SHA, "mode": "100644", "type": "blob", "sha": SHA}],
                                     "base_tree": SHA},
    ("repos/%s/git/commits", "POST"): {"message": "Pictures for pull request 7", "tree": SHA, "parents": [SHA]},
    ("repos/%s/git/refs/heads/%s", "PATCH"): {"sha": SHA, "force": False},
    ("repos/%s/git/refs", "POST"): {"ref": "refs/heads/pr-screenshots", "sha": SHA},
    ("repos/%s/pulls/%d", "PATCH"): {"body": "Merge it once the run passes: gh pr merge 7 --squash.\n"},
}
if mode == "sites":
    names = sorted(n for n in os.listdir(lib) if not n.startswith("test") and n.endswith((".py", ".sh", ".mjs")))
    for path in [os.path.join(lib, n) for n in names] + [hook]:
        with open(path, encoding="utf-8", errors="strict") as f:
            for n, line in enumerate(f, 1):
                if FED.search(line):
                    key = (os.path.basename(path), line.strip())
                    print(json.dumps({"at": "%s:%d" % (key[0], n), "text": key[1], "runs": KNOWN.get(key)}))
elif mode == "writes":
    with open(os.path.join(lib, "screenshots.py"), encoding="utf-8", errors="strict") as f:
        text = f.read()
    for m in re.finditer(r"(?<!def )_api\(gh,", text):
        if READ.match(text, m.start()):
            continue
        w = WRITE.match(text, m.start())
        key = (w.group(1), w.group(2)) if w else None
        print("\t".join(key) if key in BODIES else "UNKNOWN\t" + text[m.start():m.start() + 120].replace("\n", " "))
else:
    import screenshots as s
    template, method = sys.argv[4], sys.argv[5]
    fill = iter(["acme/widget", s.BRANCH])
    address = re.sub(r"%[sd]", lambda m: next(fill) if m.group(0) == "%s" else "7", template)
    runner = s._gh_exact if "/pulls/" in template else s._gh
    rc, out, err = s._api(runner, address, method, BODIES[(template, method)])
    sys.stdout.write(out + err)
    sys.exit(rc)
PY
SCAN_HOOK="$HOOK_DIR/require-verification-run.sh"
sites="$(cd "$FEAT" && python3 fedscan.py "$MODES_LIB" "$SCAN_HOOK" sites)" || fail "the scan of the verification skill could not read its files: $sites"
unrun="$(printf '%s\n' "$sites" | jq -r 'select(.runs == null) | "\(.at): \(.text)"')"
if [ -z "$unrun" ]; then pass; else fail "these calls send what gh reads from a file or standard input, which the guard on gh cannot read. Send it on the command line (-f name=value), as merge_check.py's _modes_args does, or add the call to this scan and run it through the guard: $unrun"; fi
# The scan must have found the one line it knows, or it read nothing and its pass above is empty.
if printf '%s\n' "$sites" | jq -e -s 'any(.[]; .runs == "screenshots")' >/dev/null; then pass
else fail "control: the scan did not find screenshots.py's --input line, so it read nothing: $sites"; fi
writes="$(cd "$FEAT" && python3 fedscan.py "$MODES_LIB" "$SCAN_HOOK" writes)"
if holds "$writes" "UNKNOWN"; then fail "screenshots.py sends a body this scan has no row for, so nothing put it through the guard: $writes"; else pass; fi
if [ "$(printf '%s\n' "$writes" | grep -c .)" -ge 6 ]; then pass; else fail "control: the scan found fewer of screenshots.py's writes than the six it knows, so it read them wrongly: $writes"; fi
# A public repository, the case where the work names guard reads every word a write sends, with an
# invented work repository list and project list for it to check them against. The guard reads the
# project list it is named only under the hooks' test marker.
printf '%s\n' '{"nameWithOwner":"acme/widget","visibility":"PUBLIC"}' > "$WORK/repo-view.json"
printf '%s\n' '{"repos":[{"owner":"example-works","name":"example-ledger"}]}' > "$WORK/work-list.json"
printf '## Projects\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Exampleledger`: an invented project\n\n## Writing Style\n' > "$WORK/projects.md"
while IFS=$'\t' read -r template method; do
  [ -n "$template" ] && [ "$template" != UNKNOWN ] || continue
  : > "$CALLS"
  out="$(through env HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_LIST="$WORK/projects.md" \
    python3 fedscan.py "$MODES_LIB" "$SCAN_HOOK" send "$template" "$method")"
  if called "--method $method repos/acme/widget/"; then pass
  else fail "screenshots.py's $method of $template, its body on standard input, was held by the guard on gh: $out"; fi
done <<WRITES
$writes
WRITES
rm -f "$WORK/repo-view.json" "$WORK/work-list.json"

# ---- a merge the call's own words do not name (#4360) ----
echo "gh-merge-gates: a merge in a file, on standard input or behind a gh alias is refused (#4360)"

# gh api sends GraphQL a document it reads from a file or from standard input, and a gh alias
# runs whatever it expands to, so none of these calls names a merge. The reader reads the file,
# the guard keeps standard input and hands the gates what it held, and an alias is judged as the
# command it runs.
printf 'mutation { mergePullRequest(input: {pullRequestId: "PR_x"}) { clientMutationId } }\n' > "$FEAT/land.graphql"
printf 'query { repository(owner: "acme", name: "widget") { pullRequest(number: 7) { mergeStateStatus mergeable } } }\n' > "$FEAT/look.graphql"
printf '%s\n' '{"query": "mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"}' > "$FEAT/body.json"
printf '%s\n' '{"query": "query { viewer { login } }"}' > "$FEAT/look.json"
# A body nested past what the reader's JSON parser follows, which stopped the reader.
python3 -c 'import sys
land = "{\"query\": \"mutation { mergePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\", \"variables\": "
open(sys.argv[1], "w").write(land + "[" * 400000 + "]" * 400000 + "}")' "$FEAT/deep.json"
if [ "$(wc -c < "$FEAT/deep.json" | tr -d ' ')" -ge 800000 ] && grep -q mergePullRequest "$FEAT/deep.json"; then pass; else fail "control: the deeply nested request body was not written, so the rows that send it ask about another file"; fi

# A body whose first of two query keys names the merge right after JSON's escape for a newline.
printf '%s\n' '{"query": "mutation {\nmergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }", "query": "query { viewer { login } }"}' > "$FEAT/after-newline.json"
if grep -q -F '{\nmergePullRequest' "$FEAT/after-newline.json" && [ "$(grep -o '"query"' "$FEAT/after-newline.json" | grep -c .)" = 2 ]; then pass; else fail "control: the body with a newline escape and a key written twice was not written as meant, so the rows that send it ask about another file"; fi

# Typed, where the hook reads the command: every merge gate refuses a file that merges and a file
# it cannot read, and none refuses a file that only reads.
n_gates="$(printf '%s\n' "$merge_gates" | grep -c .)"
if [ "$n_gates" -ge 6 ]; then pass; else fail "control: only $n_gates merge gates are listed, so the typed rows below were asked of few gates or none: [$merge_gates]"; fi
for g in $merge_gates; do
  for c in 'gh api graphql -F query=@land.graphql' 'gh api graphql --input body.json' 'gh api graphql -F query=@gone.graphql' 'gh api graphql --input gone.json'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], whose merge is in a file or whose file cannot be read: $out"; fi
  done
  # A document named as the standard input device is the call's when it runs and the gate's own
  # here, where it holds nothing: unread, never a document that merges nothing.
  for c in 'gh api graphql --input /dev/stdin' 'gh api graphql -F query=@/dev/fd/0'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], whose document is named as the standard input device: $out"; fi
  done
  out="$(gate "$g" "$FEAT" 'gh api graphql --input deep.json')"
  if refused "$out"; then pass; else fail "$g did not refuse the typed call [gh api graphql --input deep.json], whose body merges a pull request and is nested too deep to parse: $out"; fi
  out="$(gate "$g" "$FEAT" 'gh api graphql --input after-newline.json')"
  if refused "$out"; then pass; else fail "$g did not refuse the typed call [gh api graphql --input after-newline.json], whose first of two query keys names the merge after a newline escape: $out"; fi
  for c in 'gh api graphql -F query=@look.graphql' 'gh api graphql --input look.json'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then fail "$g refused the typed call [$c], whose file only reads: $out"; else pass; fi
  done
  # The same at another spelling of the address (#4599): GitHub's own GraphQL address written
  # another way, and an address nothing here can place, in capitals or spelled with an escape.
  for c in 'gh api /graphql -F query=@land.graphql' 'gh api https://api.github.com/graphql --input body.json' \
    'gh api GRAPHQL -F query=@land.graphql' 'gh api %67raphql --input body.json' 'gh api GRAPHQL -F query=@gone.graphql' \
    "gh api '{branch}' --input body.json" "gh api '{repo}' -F query=@land.graphql" "gh api '{owner}' --input body.json" \
    'gh api :repo --input body.json' 'gh api :owner -F query=@land.graphql'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], whose merge is in a file or whose file cannot be read: $out"; fi
  done
  for c in "gh api GRAPHQL -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'" \
    "gh api graphql/ -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'" \
    "gh api --hostname ghe.example.invalid graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'" \
    'gh api -X PUT repos/acme/widget/pulls/7/./merge'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], which merges at an address nothing here can place: $out"; fi
  done
  for c in 'gh api /graphql -F query=@look.graphql' 'gh api GRAPHQL --input look.json' 'gh api %67raphql -F query=@look.graphql' \
    "gh api '{repo}' --input look.json" "gh api 'repos/{owner}/{repo}/issues/7/comments' -F body=@land.graphql"; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then fail "$g refused the typed call [$c], whose file only reads: $out"; else pass; fi
  done
done
out="$(gate block-red-merge.sh "$FEAT" 'gh api GRAPHQL -F query=@land.graphql')"
if holds "$out" "https://api.github.com/GRAPHQL" && holds "$out" "nothing here can place"; then pass; else fail "the typed refusal does not name the address gh would ask and say nothing here can place it: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" 'gh api graphql -F query=@land.graphql')"
if holds "$out" "land.graphql" && holds "$out" "merges a pull request"; then pass; else fail "the typed refusal does not name the file and say it merges a pull request: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" 'gh api graphql -F query=@gone.graphql')"
if holds "$out" "gone.graphql" && holds "$out" "could not be read"; then pass; else fail "the typed refusal does not name the file that could not be read: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" 'gh api graphql --input /dev/stdin')"
if holds "$out" "/dev/stdin" && holds "$out" "could not be read"; then pass; else fail "the typed refusal does not name the standard input device as what could not be read: $out"; fi

# A pair of braces can make a merge's words in a command whose text holds none
# (claude-config#5243). bash and zsh make of each braced command below the plain one beside it,
# and a gate that refuses the plain one must refuse the braced one. The design score gate refuses
# no merge in this world, so its judge here is a stand in that fails when asked about a merge.
printf 'import sys\nsys.exit(3 if "--merge" in sys.argv else 0)\n' > "$WORK/judge-refuses-merges.py"
BUILT=(
  'gh pr merge --subject=xge 7 --squash|gh pr {mer,--subject=x}ge 7 --squash'
  'gh pr merge merge 7 --squash|gh pr mer{ge,ge} 7 --squash'
  'gh api -X PUT repos/acme/widget/pulls/7/merge -Hx:ge|gh api -X PUT {repos/acme/widget/pulls/7/mer,-Hx:}ge'
  'npm run merge merge|npm run mer{ge,ge}'
  'git -cx.y=push push origin HEAD:main|git {-cx.y=pu,pu}sh origin HEAD:main'
  'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge https://api.github.com/repos/acme/widget/pulls/7/merge|curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/mer{ge,ge}'
)
for row in "${BUILT[@]}"; do
  plain="${row%%|*}"; braced="${row#*|}"
  case "$braced" in *merge*|*Merge*|*push*) fail "control: the braced command [$braced] holds a word the gates' text tests look for, so it does not test a pair that makes one" ;; *) pass ;; esac
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    made="$("$sh" -c "echo $braced")"
    if [ "$made" = "$plain" ]; then pass; else fail "#5243 control: $sh makes [$made] of [$braced], not [$plain]"; fi
  done
done
export DESIGN_SCORE_GATE_PY="$WORK/judge-refuses-merges.py"
twos5178=0
for g in $merge_gates; do
  judged=0
  for row in "${BUILT[@]}"; do
    plain="${row%%|*}"; braced="${row#*|}"
    refused "$(gate "$g" "$FEAT" "$plain")" || continue
    judged=$((judged + 1))
    out="$(gate "$g" "$FEAT" "$braced")"
    if refused "$out"; then pass; else fail "#5243 $g refuses [$plain] and did not refuse [$braced], which the shells make into it: $out"; fi
  done
  if [ "$judged" -ge 3 ]; then pass; else fail "#5243 control: $g refused only $judged of the plain merges, so its rows above were asked of few commands or none"; fi
  for c in 'gh pr vi{ew,ew} 7' 'mkdir -p a/{b,c}' 'gh issue list --label {a,b}' 'npm run te{st,st}' \
    'git {status,-s}' 'git pu{ll,ll} origin main' 'git diff main -- src/{a,b}.ts'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then fail "#5243 control: $g refused [$c], whose braces make no merge: $out"; else pass; fi
  done
  # A command holding a pair still has its GraphQL document read from the file.
  out="$(gate "$g" "$FEAT" 'gh api graphql -F query=@land.graphql -Hx:{a,b}')"
  if refused "$out"; then pass; else fail "#5243 $g did not refuse a call holding a pair whose document, in a file, merges: $out"; fi
  out="$(gate "$g" "$FEAT" 'gh api graphql -F query=@look.graphql -Hx:{a,b}')"
  if refused "$out"; then fail "#5243 control: $g refused a call holding a pair whose document only reads: $out"; else pass; fi
  # A command typed with a pair and the command the shells make of it are one merge, so a gate
  # that refuses it says why that merge is refused, never that the command merges two.
  for c in 'git {-cx.y=pu,pu}sh origin HEAD:main' 'git push origin feature:m{ai,xx}n' 'gh pr mer{ge,ge} 7 --squash'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if holds "$out" "more than one pull request"; then fail "#5178 $g counts [$c], one merge, as two: $out"; else pass; fi
  done
  # Two merges are still two where one of them holds a pair: one the reader writes out, and one
  # in quotes, which no shell expands and no later command is the making of.
  for row in 'gh pr merge 7 --squash; gh pr merge merge 8 --squash|gh pr merge 7 --squash; gh pr mer{ge,ge} 8 --squash' \
    'gh pr merge merge 7 --squash; gh pr merge 8 --squash|gh pr mer{ge,ge} 7 --squash; gh pr merge 8 --squash' \
    'gh pr merge 7 --squash --subject "a,b"; gh pr merge 8 --squash|gh pr merge 7 --squash --subject "{a,b}"; gh pr merge 8 --squash'; do
    plain="${row%%|*}"; braced="${row#*|}"
    holds "$(gate "$g" "$FEAT" "$plain")" "more than one pull request" || continue
    twos5178=$((twos5178 + 1))
    out="$(gate "$g" "$FEAT" "$braced")"
    if holds "$out" "more than one pull request"; then pass; else fail "#5178 $g refuses [$plain] as two merges and not [$braced]: $out"; fi
  done
done
if [ "$twos5178" -ge 9 ]; then pass; else fail "#5178 control: the gates refused only $twos5178 of the plain commands as two merges, so the rows for two merges were asked of few commands or none"; fi
unset DESIGN_SCORE_GATE_PY
# The pair the first filter and the reader's own test look for is the one the shells expand, a
# list the shared reader writes out or a range it marks as one it cannot (a range makes a word
# as a list does: `git pus{h..h}`, claude-config#5456), and no brace of a payload's own JSON or
# of an ordinary program is one.
if declare -F bp_holds_pair >/dev/null; then
  for c in 'gh pr mer{ge,ge} 7' 'cp notes.txt{,.bak}' '{"tool_name":"Bash","tool_input":{"command":"git {-cx.y=pu,pu}sh origin main"}}' \
    'git pus{h..h} origin main' 'echo {1..3}' '{"tool_name":"Bash","tool_input":{"command":"{g..g}it pus{h..h} origin main"}}'; do
    if bp_holds_pair "$c"; then pass; else fail "#5243 bp_holds_pair finds no pair in [$c]"; fi
  done
  for c in '{"tool_name":"Bash","tool_input":{"command":"ls -la"},"cwd":"/x"}' "awk '{print \$1, \$2}' notes.txt" \
    "python3 -c 'd = {\"a\": 1, \"b\": 2}'" 'echo {1 .. 3}' 'echo ../{x}' 'git stash show stash@{0}' "jq '{a: .x, b: .y}' f.json"; do
    if bp_holds_pair "$c"; then fail "#5243 control: bp_holds_pair finds a pair in [$c], which holds none the shells expand"; else pass; fi
  done
else
  fail "#5243 lib/merge-first-words.sh brings no bp_holds_pair, the one test for a pair of braces that can make a merge's words"
fi

# Through the guard, where a program runs the call.
doc_row() {  # $1 = what, $2 = words of the call that must not reach gh, $3 = a word the refusal must hold, the rest = the command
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
# Another spelling of the address (#4599): standard input is kept and read wherever the address
# may lead to a GraphQL endpoint.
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
# The harmless side, with the real reader: a file that only reads is no merge to the guard.
: > "$CALLS"
out="$(through sh -c 'gh api graphql -F query=@look.graphql')"
if holds "$out" "was not sent to GitHub"; then fail "control: a document that only reads was refused as a merge: $out"; else pass; fi

# gh aliases, as gh alias list prints them.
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
# gh runs an alias with the call's arguments after it, so the spelling may stand in the call.
doc_row "an alias handed --input - after it" "gq --input" "standard input" sh -c 'gh gq --input - < body.json'
doc_row "an alias handed a field that reads standard input" "gq -F" "standard input" sh -c 'gh gq -F query=@- < land.graphql'
# An alias whose address is another spelling of the GraphQL address (#4599) is read the same way.
printf '%s\n' 'bycaps: api GRAPHQL --input -' 'byesc: api %67raphql -F query=@-' 'caps: api GRAPHQL' >> "$ALIAS_FILE"
doc_row "an alias that sends what is on standard input to the address in capitals" "bycaps" "standard input" sh -c 'gh bycaps < body.json'
doc_row "an alias that sends a document on standard input to the address spelled with an escape" "byesc" "standard input" sh -c 'gh byesc < land.graphql'
doc_row "an alias for the address in capitals, handed a document file" "caps -F" "https://api.github.com/GRAPHQL" sh -c 'gh caps -F query=@land.graphql'
# A placeholder gh fills in may be the word where it can stand last in the address, so an alias
# that sends standard input there is refused. Inside a path that goes on it names the checkout's
# repository and no GraphQL address, and the guard on a merge does not refuse that alias. The
# work names judge is asked next, about a checkout this world's gh cannot describe, so the rows
# of such an alias reaching gh are in part 2, beside a stand in judge.
printf '%s\n' 'byrepo: api {repo} --input -' 'byowner: api orgs/:owner -F query=@-' \
  'cmt: api repos/{owner}/{repo}/issues/7/comments --input -' 'cmtf: api repos/:owner/:repo/issues/7/comments -F body=@-' >> "$ALIAS_FILE"
doc_row "an alias that sends what is on standard input to an address that is a placeholder" "byrepo" "standard input" sh -c 'gh byrepo < body.json'
doc_row "an alias that sends a document on standard input to an address that ends in a placeholder" "byowner" "standard input" sh -c 'gh byowner < land.graphql'
for a in cmt cmtf; do
  out="$(through sh -c "gh $a < look.json")"
  if holds "$out" "GraphQL" || holds "$out" "this call was not sent to GitHub"; then fail "an alias that sends standard input to a path in the checkout's repository ($a) was refused as one that may send it to GraphQL: $out"; else pass; fi
done
# An alias for a PUT that holds none of a merge's words is judged as the call it runs.
printf '%s\n' 'putesc: api -X PUT repos/acme/widget/pulls/7/%6Derge' 'putfill: api -X PUT repos/acme/widget/pulls/7/{repo}' >> "$ALIAS_FILE"
doc_row "an alias for a PUT of an address spelled with an escape" "putesc" "the gh alias putesc" gh putesc
doc_row "an alias for a PUT of an address that ends in a placeholder" "putfill" "the gh alias putfill" gh putfill
: > "$CALLS"
out="$(through sh -c 'gh gq -F query=@look.graphql')"
if holds "$out" "was not sent to GitHub"; then fail "control: an alias handed a document file that only reads was refused: $out"; else pass; fi
doc_row "an alias run by make" "land 7" "the gh alias land" sh -c 'printf "viaalias:\n\tgh land 7\n" > alias.mk && make -s -f alias.mk viaalias'
# Each spelling of standard input the guard reads in a call's own words (mg__sends_stdin) must be
# one the alias reader answers stdin for, or an alias written with it sends GraphQL a document
# nothing read. Both take their spellings from lib/gh-stdin-words.txt (claude-config#4606), so
# each one written there is asked of both here, and so is each one this suite knows gh reads.
stdin_forms="$(grep -v -e '^#' -e '^$' "$HOOK_DIR/lib/gh-stdin-words.txt" | tr '\n' '|')"
# The harness loaded lib/merge-gates.sh, so the guard's reader is asked as the guard asks it.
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
# The spellings gh reads as standard input, written here and not taken from the list: one that
# leaves the list is a call or an alias whose standard input nothing reads, in both readers.
for word in - --input=- query=@- body=@-; do
  if guard_reads api graphql "$word"; then pass; else fail "the guard's reader does not read [$word] as standard input, so lib/gh-stdin-words.txt lost a spelling gh reads and a document sent that way is read by nothing"; fi
  said="$(alias_reads gq "$word")"
  if [ "$said" = stdin ]; then pass; else fail "the alias reader answers [$said] for an alias handed [$word], so lib/gh-stdin-words.txt lost a spelling gh reads and that call's standard input is read by nothing"; fi
done
# Neither reader keeps a spelling of its own: the list is the only place one is written.
own_spellings="$(grep -n -e '--input=-' -e '=@-' "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/work_names_publish_gate.py" | grep -v -e '^[^:]*:[0-9]*:[[:space:]]*#' | tr '\n' ' ')"
if [ -z "$own_spellings" ]; then pass; else fail "a reader of gh's words spells standard input itself, outside lib/gh-stdin-words.txt, so the two lists can drift again: $own_spellings"; fi
printf 'formfile: api graphql --input=look.json\n' >> "$ALIAS_FILE"
if guard_reads api graphql --input=look.json; then fail "control: the guard's own reader reads --input=look.json as standard input"; else pass; fi
said="$(alias_reads formfile)"
if [ "$said" = "-" ]; then pass; else fail "control: the alias reader answers [$said] for an alias that names a file, where it answers - for one that does not read standard input"; fi
# Standard input is kept only for an address that may be GraphQL's: a placeholder that can stand
# last in the address, and never one inside a path that goes on, which names a repository.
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
# An alias written behind a flag is not read by the merge question. The work names judge refuses
# one whatever it runs, which is what keeps this merge from gh, so the row holds the two together.
: > "$CALLS"
out="$(through gh -R acme/widget land 7)"
if ! holds "$out" "exit=0" && ! called "land 7"; then pass; else fail "a gh alias that merges, written behind a flag: the call was not refused, or reached gh: $out [$(cat "$CALLS")]"; fi
# With the aliases unreadable, a first word that is not one of gh's own may be an alias that
# merges, so it is refused, and gh's own commands run as before.
mv "$ALIAS_FILE" "$ALIAS_FILE.gone"
doc_row "a possible alias, with the aliases unreadable" "land 7" "could not be read" gh land 7
: > "$CALLS"
out="$(through gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: with the aliases unreadable gh run list did not reach gh: $out"; fi
mv "$ALIAS_FILE.gone" "$ALIAS_FILE"

# The harmless side: a call that is no merge reaches gh, whether or not it names one.
: > "$CALLS"
out="$(through make -s look)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: gh run list, run by make, did not reach gh: $out"; fi
: > "$CALLS"
out="$(through sh -c 'gh run view 5 --json mergeable')"
if holds "$out" "exit=0" && called "run view 5 --json mergeable"; then pass; else fail "control: a read naming the word merge did not reach gh: $out"; fi

# ---- 2. a copy of the guard beside stand in gates ----
echo "gh-merge-gates: what the guard does with each answer a gate can give (#4485)"

TREE="$WORK/tree"; T_HOOKS="$TREE/hooks"
mkdir -p "$T_HOOKS/bin"
cp "$HOOK_DIR/bin/gh" "$T_HOOKS/bin/gh"
cp -RL "$HOOK_DIR/lib" "$T_HOOKS/lib"
# The work names judge is another suite's: this stands in for it, running gh as the real one does
# for a call it clears.
cat > "$T_HOOKS/work_names_publish_gate.py" <<'PY'
import os, sys
real = sys.argv[sys.argv.index("--gh") + 1]
os.execv(real, [real] + sys.argv[sys.argv.index("--") + 1:])
PY
ASKED="$TREE/asked"; mkdir -p "$ASKED"
stand_gate() {  # $1 = the gate's file name, $2 = what it does once it has recorded the payload
  cat > "$T_HOOKS/$1" <<EOF
#!/usr/bin/env bash
# A stand in merge gate. It is listed as one because its file names mt_runs_merge.
cat >> "$ASKED/$1"
$2
EOF
}
DENY='{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"the stand in gate says no"}}'
stand_gate allows.sh 'exit 0'
stand_gate allows-too.sh 'exit 0'
stand_gate denies.sh "printf '%s\n' '$DENY'; exit 0"
stand_gate exits-two.sh 'echo "the stand in gate refuses on stderr" >&2; exit 2'
stand_gate asks.sh "printf '%s\n' '$DENY' | sed 's/\"deny\"/\"ask\"/'; exit 0"
stand_gate denies-noisily.sh "echo 'a warning beside the answer' >&2; printf '%s\n' '$DENY'; exit 0"
stand_gate allows-and-says.sh "printf '%s\n' '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"additionalContext\":\"the stand in gate wants this read\"}}'; exit 0"
stand_gate merges.sh 'gh pr merge 8 --squash 2>&1 | grep -q "a gate only reads" && exit 0; echo "the merge a gate ran was not refused" >&2; exit 2'
# Not a merge gate: it is in the hooks block and its file asks the reader nothing.
printf '#!/usr/bin/env bash\ncat >> "%s/not-a-gate.sh"\necho "a hook that is no merge gate was asked" >&2\nexit 2\n' "$ASKED" > "$T_HOOKS/not-a-gate.sh"

. "$HOOK_DIR/lib/settings-file.sh"
T_SETTINGS="$TREE/$(basename "$(hook_settings_file "$HOOK_DIR/..")")"
tree_gates() {  # the gate files the scratch hooks block registers on Bash
  rm -f "$ASKED"/*
  : > "$CALLS"; rm -f "$STDIN_SEEN"
  printf '%s\n' "$@" | jq -R . | jq -s '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[.[] | {type:"command",command:("__CLAUDE_HOME__/hooks/" + .)}]},{matcher:"Write",hooks:[{type:"command",command:"__CLAUDE_HOME__/hooks/exits-two.sh"}]}]}}' > "$T_SETTINGS"
}
T_GUARDED="$T_HOOKS/bin:$WORK/real:$PATH"
copy() {  # gh and its arguments, run in FEAT through the copy of the guard ; prints its output, then exit=<code>
  local out rc
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$T_GUARDED" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
# The same with nothing in the environment but the assignments named in front of gh and its words.
copy_bare() {
  (cd "$FEAT" && env -i HOME="$WORK/home" PATH="$T_GUARDED" "$@" >/dev/null 2>&1)
}
asked() { [ -s "$ASKED/$1" ]; }

tree_gates allows.sh not-a-gate.sh allows-too.sh
out="$(FAKE_MERGE_RC=7 copy gh pr merge 7 --squash --subject "it's two words")"
if called "pr merge 7 --squash --subject it's two words"; then pass; else fail "an allowed merge did not reach gh with its arguments: $out [$(cat "$CALLS")]"; fi
if holds "$out" "exit=7"; then pass; else fail "an allowed merge did not come back with gh's own exit code 7: $out"; fi
if holds "$out" "the stand in gh merged"; then pass; else fail "an allowed merge did not come back with gh's own output: $out"; fi
if asked allows.sh && asked allows-too.sh; then pass; else fail "an allowed merge was not put to every merge gate listed: $(ls "$ASKED")"; fi
if asked not-a-gate.sh; then fail "a hook whose file asks the reader nothing was asked as a merge gate"; else pass; fi
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null)"
case "$seen" in *"gh pr merge 7 --squash --subject 'it'\\''s two words'") pass ;; *) fail "the gate was not handed the merge as a typed command: [$seen]" ;; esac
if [ "$(jq -r '.cwd' "$ASKED/allows.sh" 2>/dev/null)" = "$FEAT" ] && [ "$(jq -r '.tool_name' "$ASKED/allows.sh" 2>/dev/null)" = Bash ]; then pass
else fail "the gate's payload does not name Bash and the folder the merge runs in: $(cat "$ASKED/allows.sh")"; fi

tree_gates allows.sh
out="$(printf 'a body on standard input' | copy gh pr merge 7 --squash --body-file -)"
if [ "$(cat "$STDIN_SEEN" 2>/dev/null)" = "a body on standard input" ]; then pass; else fail "an allowed merge's standard input did not reach gh: [$(cat "$STDIN_SEEN" 2>/dev/null)] $out"; fi

stop_row() {  # $1 = what, $2 = a word the refusal must hold, the rest = the gates listed
  local what="$1" word="$2" out; shift 2
  tree_gates "$@"
  out="$(copy gh pr merge 7 --squash)"
  if holds "$out" "exit=0"; then fail "$what: the merge was not refused: $out"; return; fi
  if called "pr merge"; then fail "$what: the merge reached gh: $(cat "$CALLS")"; return; fi
  if holds "$out" "$word"; then pass; else fail "$what: the refusal does not say [$word]: $out"; fi
}
stop_row "a gate that denies" "the stand in gate says no" allows.sh denies.sh
stop_row "a gate that denies, named" "denies.sh" allows.sh denies.sh
stop_row "a gate that exits 2" "the stand in gate refuses on stderr" exits-two.sh allows.sh
stop_row "a gate that asks, with nobody to ask" "the stand in gate says no" asks.sh
stop_row "a gate that denies beside other output" "the stand in gate says no" denies-noisily.sh
stop_row "no merge gate listed" "found no merge gate to ask" not-a-gate.sh
tree_gates allows.sh
rm -f "$T_SETTINGS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "found no merge gate to ask"; then pass; else fail "no settings file beside the hooks: the merge was not refused for it: $out"; fi

# A merge a gate runs while it is being asked is refused where it stands, so asking never asks again.
tree_gates merges.sh
out="$(copy gh pr merge 7 --squash)"
if called "pr merge 8"; then fail "a merge a gate ran itself reached gh: $(cat "$CALLS")"; else pass; fi
if called "pr merge 7 --squash" && holds "$out" "exit=0"; then pass; else fail "the gate that ran a merge was told it was refused and allowed the call, and the call did not run: $out"; fi

tree_gates allows-and-says.sh
out="$(copy gh pr merge 7 --squash)"
if called "pr merge 7 --squash" && holds "$out" "the stand in gate wants this read"; then pass; else fail "what an allowing gate wanted read was not said, or the merge did not run: $out"; fi

# A gate that ran out of its own time decided nothing, so it is asked again, as the merge helper
# asks it again. The sentence is the one a real gate builds, read from its source.
spent="$(sed -n 's/^BUDGET_SPENT="\(.*\)"$/\1/p' "$HOOK_DIR/check-work-names-merge.sh")"; spent="${spent//\$READ_DEADLINE/15}"
if holds "$spent" "seconds was spent"; then pass; else fail "control: check-work-names-merge.sh no longer says in BUDGET_SPENT that its read budget was spent, so the rows below ask about a sentence no gate writes: [$spent]"; fi
jq -nc --arg r "Refusing to merge PR #7: $spent." '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' > "$TREE/spent.json"
stand_gate out-of-time-once.sh "[ -e '$TREE/once.done' ] && exit 0; : > '$TREE/once.done'; cat '$TREE/spent.json'; exit 0"
stand_gate out-of-time.sh "cat '$TREE/spent.json'; exit 0"
asks() { grep -o '"hook_event_name"' "$ASKED/$1" 2>/dev/null | wc -l | tr -d ' '; }
# A sleep that records what it was asked for and returns at once, so no row waits for real.
mkdir -p "$TREE/sleepbin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s/slept"\n' "$TREE" > "$TREE/sleepbin/sleep"
chmod +x "$TREE/sleepbin/sleep"
copy_waits() {  # as copy, with the recording sleep first on PATH
  local out rc
  rm -f "$TREE/slept" "$TREE/once.done"
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$T_HOOKS/bin:$TREE/sleepbin:$WORK/real:$PATH" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}

tree_gates allows.sh out-of-time-once.sh
out="$(copy_waits gh pr merge 7 --squash)"
if called "pr merge 7 --squash" && holds "$out" "exit=0"; then pass; else fail "a gate that ran out of time once and then allowed: the merge did not run: $out"; fi
if [ "$(asks out-of-time-once.sh)" = 2 ]; then pass; else fail "a gate that ran out of time once was asked $(asks out-of-time-once.sh) times, not 2"; fi
if holds "$out" "ran out of its own time"; then pass; else fail "asking a gate again was not said: $out"; fi
if [ "$(cat "$TREE/slept" 2>/dev/null)" = 30 ]; then pass; else fail "the wait before asking again was not one of 30 seconds: [$(cat "$TREE/slept" 2>/dev/null)]"; fi

tree_gates out-of-time.sh
out="$(copy_waits gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge"; then pass; else fail "a gate that never has the time: the merge was not refused: $out"; fi
if [ "$(asks out-of-time.sh)" = 4 ]; then pass; else fail "a gate that never has the time was asked $(asks out-of-time.sh) times, not 4"; fi
if holds "$out" "on each of 4 asks" && holds "$out" "seconds was spent"; then pass; else fail "the refusal does not say how many asks the gate had, or what it said: $out"; fi

tree_gates out-of-time.sh
out="$(MG_GATE_TIMEOUT_TRIES=2 MG_GATE_TIMEOUT_RETRY_SECONDS=7 copy_waits gh pr merge 7 --squash)"
if [ "$(asks out-of-time.sh)" = 2 ] && [ "$(cat "$TREE/slept" 2>/dev/null)" = 7 ]; then pass; else fail "with 2 tries 7 seconds apart set, the gate was asked $(asks out-of-time.sh) times and the waits were [$(cat "$TREE/slept" 2>/dev/null)]"; fi

# A refusal that is a decision is not asked again.
tree_gates denies.sh
out="$(copy_waits gh pr merge 7 --squash)"
if [ "$(asks denies.sh)" = 1 ] && [ ! -e "$TREE/slept" ]; then pass; else fail "a gate that decided no was asked $(asks denies.sh) times, or waited on: $out"; fi

# The words that say which pull request and which review a typed merge is about are written in
# front of the merge from the environment. An override word (ALLOW_*, SKIP_*) is not: a gate is
# handed none, in the command it reads or in its own environment. A word of the merge helper's
# (MWR_*) is never written into the command either.
stand_gate records-env.sh "env > \"$TREE/gate-env\"; exit 0"
tree_gates allows.sh records-env.sh
rm -f "$TREE/gate-env"
copy_bare ALLOW_RED_MERGE=1 SKIP_PR_REVIEW=1 MWR_DELETE_BRANCH=1 PR_REVIEW_READ='a key' GH_REPO=acme/widget UNRELATED=1 gh pr merge 7 --squash
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null)"
case "$seen" in *" gh pr merge 7 --squash") pass ;; *) fail "the words from the environment do not stand in front of the merge: [$seen]" ;; esac
for word in "PR_REVIEW_READ='a key' " "GH_REPO=acme/widget "; do
  if holds "$seen" "$word"; then pass; else fail "the gate was not handed [$word] from the environment: [$seen]"; fi
done
for word in ALLOW_RED_MERGE SKIP_PR_REVIEW MWR_DELETE_BRANCH; do
  if holds "$seen" "$word"; then fail "the word $word in the environment was written into the command a gate reads: [$seen]"; else pass; fi
done
for word in ALLOW_RED_MERGE SKIP_PR_REVIEW; do
  if grep -q -e "^$word=" "$TREE/gate-env" 2>/dev/null; then fail "the override word $word was left in the environment a gate runs in"; else pass; fi
done
if grep -q -e "^UNRELATED=1" "$TREE/gate-env" 2>/dev/null && grep -q -e "^MG_ASKING=1" "$TREE/gate-env" 2>/dev/null; then pass
else fail "control: the gate's environment was not recorded, or lost a variable that is no override, so the rows above read a file that says nothing: [$(tr '\n' ' ' < "$TREE/gate-env" 2>/dev/null)]"; fi
if called "pr merge 7 --squash"; then pass; else fail "a merge every gate allowed did not reach gh because an override word was in the environment: [$(cat "$CALLS")]"; fi
if holds "$seen" "UNRELATED"; then fail "a variable no gate reads was written into the command: [$seen]"; else pass; fi
copy_bare gh pr merge 7 --squash
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null | tail -1)"
if [ "$seen" = "gh pr merge 7 --squash" ]; then pass; else fail "control: with none of those words in the environment the command is not the bare merge: [$seen]"; fi

# A refusal goes to the program's stderr, which a program may log, so it names the words taken from
# the environment and never prints what they hold.
copy_bare_out() { (cd "$FEAT" && env -i HOME="$WORK/home" PATH="$T_GUARDED" "$@" 2>&1); }
tree_gates denies.sh
out="$(copy_bare_out PR_REVIEW_READ=held-back-value ALLOW_RED_MERGE=1 gh pr merge 7 --squash)"
if holds "$out" "the stand in gate says no" && holds "$out" "PR_REVIEW_READ" && holds "$out" "gh pr merge 7 --squash"; then pass
else fail "the refusal does not say how the call was read, with the names of the words taken from the environment: $out"; fi
if holds "$out" "held-back-value"; then fail "the refusal prints what a variable from the environment holds: $out"; else pass; fi
seen="$(jq -r '.tool_input.command' "$ASKED/denies.sh" 2>/dev/null)"
if holds "$seen" "PR_REVIEW_READ=held-back-value "; then pass; else fail "control: the gate itself was not handed the variable's value, so the row above is about a value nothing carried: [$seen]"; fi

# No merge: no gate is asked, and gh runs.
tree_gates exits-two.sh
out="$(copy gh pr view 7 --json mergeable)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable"; then pass; else fail "a read naming the word merge did not reach gh: $out"; fi
if asked exits-two.sh; then fail "a read naming the word merge was put to a merge gate"; else pass; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "gh run list did not reach gh: $out"; fi

# A GraphQL document in a file or on standard input that merges nothing (#4360): no gate is asked,
# and gh runs with its arguments and with standard input byte for byte as it was, although the
# guard read it first.
tree_gates exits-two.sh
out="$(copy gh api graphql -F query=@look.graphql)"
if holds "$out" "exit=0" && called "api graphql -F query=@look.graphql"; then pass; else fail "a document file that only reads did not reach gh: $out"; fi
out="$(copy gh api graphql --input look.json)"
if holds "$out" "exit=0" && called "api graphql --input look.json"; then pass; else fail "a request body file that only reads did not reach gh: $out"; fi
if asked exits-two.sh; then fail "a document that only reads was put to a merge gate"; else pass; fi
printf '{"query": "query { viewer { login } }"}\n\000\001 and bytes no text holds, with no newline at the end' > "$TREE/sent"
if [ "$(wc -c < "$TREE/sent" | tr -d ' ')" -ge 60 ]; then pass; else fail "control: the bytes to send on standard input were not written: $(wc -c < "$TREE/sent")"; fi
# A request body is JSON, so the bytes sent as one are JSON a parser reads: a tab, a carriage
# return, text of more than one byte a character, and spaces at the end with no newline.
printf '{"query":\t"query { viewer { login } }",\r\n "variables": {"note": "caf\303\251 \342\234\223"}}  ' > "$TREE/sent.json"
if python3 -c 'import json, sys; json.loads(open(sys.argv[1], "rb").read().decode("utf-8"))' "$TREE/sent.json" 2>/dev/null && [ "$(tail -c 1 "$TREE/sent.json")" = " " ]; then pass; else fail "control: the request body to send on standard input is not JSON ending in a space, so the rows below send something else"; fi
for form in "--input -" "-F query=@-"; do
  sent="$TREE/sent"
  [ "$form" = "--input -" ] && sent="$TREE/sent.json"
  tree_gates exits-two.sh
  # shellcheck disable=SC2086 # the form is two words by design
  out="$(copy gh api graphql $form < "$sent")"
  if holds "$out" "exit=0" && called "api graphql $form"; then pass; else fail "standard input that only reads ($form) did not reach gh: $out"; fi
  if cmp -s "$sent" "$STDIN_SEEN"; then pass; else fail "standard input ($form) did not reach gh byte for byte as it was sent: $(wc -c < "$STDIN_SEEN" 2>/dev/null) bytes of $(wc -c < "$sent")"; fi
  if asked exits-two.sh; then fail "standard input that only reads ($form) was put to a merge gate"; else pass; fi
done
# A request body that is not JSON is one the reader did not read, so it is put to the gates.
tree_gates denies.sh
out="$(copy gh api graphql --input - < "$TREE/sent")"
if ! holds "$out" "exit=0" && ! called "api graphql --input -" && asked denies.sh; then pass; else fail "a request body on standard input that is not JSON was not put to the gates, or reached gh: $out"; fi
# One that merges is put to the gates as a call naming a file that holds what standard input
# held, and when every gate allows it gh runs with the call as it was made and the same bytes.
mkdir -p "$TREE/tmp"
tree_gates allows.sh
out="$(TMPDIR="$TREE/tmp" copy gh api graphql --input - < "$FEAT/body.json")"
if holds "$out" "exit=0" && called "api graphql --input -"; then pass; else fail "a merge on standard input that every gate allowed did not reach gh as it was made: $out [$(cat "$CALLS")]"; fi
if cmp -s "$FEAT/body.json" "$STDIN_SEEN"; then pass; else fail "a merge on standard input that every gate allowed did not reach gh with the bytes it was sent"; fi
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null)"
case "$seen" in
  "gh api graphql --input $TREE/tmp/"*) pass ;;
  *) fail "the gate was not handed the call with a file in the place of standard input: [$seen]" ;;
esac
if [ -z "$(ls -A "$TREE/tmp")" ]; then pass; else fail "the file the guard kept standard input in was left behind: $(ls -A "$TREE/tmp")"; fi
tree_gates denies.sh
out="$(TMPDIR="$TREE/tmp" copy gh api graphql --input - < "$FEAT/body.json")"
if ! holds "$out" "exit=0" && ! called "api graphql --input -" && [ -z "$(ls -A "$TREE/tmp")" ]; then pass; else fail "a merge on standard input that a gate refused reached gh, or left the kept file behind: $out [$(ls -A "$TREE/tmp")]"; fi
# Standard input the guard cannot keep is refused, saying so: it is not a call with nothing on it.
tree_gates allows.sh
out="$(TMPDIR="$TREE/no-such-folder" copy gh api graphql --input - < "$FEAT/look.json")"
if ! holds "$out" "exit=0" && ! called "api graphql --input -"; then pass; else fail "standard input the guard could not keep: the call was not refused: $out"; fi
if holds "$out" "could not keep" && holds "$out" "standard input"; then pass; else fail "standard input the guard could not keep: the refusal does not say so: $out"; fi
# A call that reads standard input and sends GraphQL nothing is not read, so it waits on nothing.
tree_gates exits-two.sh
out="$(copy gh pr view 7 --json mergeable --template - < /dev/null)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable --template -"; then pass; else fail "control: a read with a - among its words did not reach gh: $out"; fi
# Neither is one sent to a path in the checkout's repository, where a placeholder names the
# repository and no GraphQL address: it runs where standard input could not have been kept.
for form in "--input -" "-F body=@-"; do
  tree_gates exits-two.sh
  # shellcheck disable=SC2086 # the form is two words by design
  out="$(TMPDIR="$TREE/no-such-folder" copy gh api 'repos/{owner}/{repo}/issues/7/comments' $form < "$FEAT/look.json")"
  if ! holds "$out" "was not sent to GitHub" && called "api repos/{owner}/{repo}/issues/7/comments $form" && ! asked exits-two.sh; then pass
  else fail "a call that sends standard input ($form) to a path in the checkout's repository had it kept, or was put to a gate, or did not reach gh: $out [$(cat "$CALLS")]"; fi
done
# The same call to an address that is the placeholder may reach GraphQL, so there it is kept.
tree_gates allows.sh
out="$(TMPDIR="$TREE/no-such-folder" copy gh api '{repo}' --input - < "$FEAT/look.json")"
if ! holds "$out" "exit=0" && ! called "api {repo}" && holds "$out" "could not keep"; then pass; else fail "standard input sent to an address that is a placeholder, where the guard could not keep it: the call was not refused for it: $out"; fi
# An alias for a path in the checkout's repository runs as the call does, and one for an address
# that is a placeholder is refused. The stand in judge reads no alias, so the real reader is asked
# for these rows and the stand in is put back after them.
cp "$T_HOOKS/work_names_publish_gate.py" "$T_HOOKS/work_names_publish_gate.py.kept"
cat > "$T_HOOKS/work_names_publish_gate.py" <<PY
import os, sys
if "--alias" in sys.argv:
    os.execv(sys.executable, [sys.executable, "$HOOK_DIR/work_names_publish_gate.py"] + sys.argv[1:])
real = sys.argv[sys.argv.index("--gh") + 1]
os.execv(real, [real] + sys.argv[sys.argv.index("--") + 1:])
PY
for a in cmt cmtf; do
  tree_gates exits-two.sh
  out="$(TMPDIR="$TREE/no-such-folder" copy sh -c "gh $a < look.json")"
  if ! holds "$out" "was not sent to GitHub" && called "$a" && ! asked exits-two.sh; then pass
  else fail "an alias that sends standard input to a path in the checkout's repository ($a) was refused, or was put to a gate, or did not reach gh: $out [$(cat "$CALLS")]"; fi
done
tree_gates allows.sh
out="$(copy sh -c 'gh byrepo < look.json')"
if ! holds "$out" "exit=0" && ! called "byrepo" && holds "$out" "the gh alias byrepo" && holds "$out" "standard input"; then pass
else fail "an alias that sends standard input to an address that is a placeholder was not refused beside the stand in judge: $out [$(cat "$CALLS")]"; fi
mv "$T_HOOKS/work_names_publish_gate.py.kept" "$T_HOOKS/work_names_publish_gate.py"

# A guard that cannot ask refuses a merge, and still runs what is no merge.
tree_gates allows.sh
mv "$T_HOOKS/lib/merge-target.sh" "$T_HOOKS/lib/merge-target.sh.gone"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with the reader gone a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "with the reader gone gh run list did not reach gh: $out"; fi
# A read that names the word merge and holds neither `merge` nor `api` as an argument of its own
# is answered without the reader, so it runs with the reader gone too.
out="$(copy gh pr view 7 --json mergeable)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable"; then pass; else fail "a read naming the word merge needed the reader, which is gone: $out"; fi
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if ! holds "$out" "exit=0" && holds "$out" "could not load"; then pass; else fail "with the reader gone a gh api call naming the word merge was not refused as unread: $out"; fi
mv "$T_HOOKS/lib/merge-target.sh.gone" "$T_HOOKS/lib/merge-target.sh"
# The list of the ways a call is told to read standard input (claude-config#4606). With no list
# to read, a call that may send GraphQL what is on standard input is refused for the list, in
# every spelling, and a call with no word that could be a spelling of it still runs.
stdin_list_refused() {  # $1 = what is wrong with the list
  local form
  for form in "--input -" "--input=-" "-F query=@-"; do
    : > "$CALLS"
    out="$(copy sh -c "gh api graphql $form < look.json")"
    if ! holds "$out" "exit=0" && ! called "api graphql" && holds "$out" "was not sent to GitHub" && holds "$out" "lib/gh-stdin-words.txt"; then pass
    else fail "with $1, a call that may send GraphQL standard input ($form) was not refused for the list: $out [$(cat "$CALLS")]"; fi
  done
  : > "$CALLS"
  out="$(copy sh -c 'gh api graphql -F query=@look.graphql')"
  if holds "$out" "exit=0" && called "api graphql -F query=@look.graphql"; then pass
  else fail "with $1, a call with no word that could tell gh to read standard input did not reach gh: $out"; fi
}
: > "$CALLS"
out="$(copy sh -c 'gh api graphql --input=- < look.json')"
if holds "$out" "exit=0" && called "api graphql --input=-"; then pass; else fail "control: with the list of standard input spellings in place, a document on standard input that only reads did not reach gh: $out"; fi
mv "$T_HOOKS/lib/gh-stdin-words.txt" "$T_HOOKS/lib/gh-stdin-words.txt.gone"
stdin_list_refused "the list of standard input spellings gone"
printf '# no spelling\n\n' > "$T_HOOKS/lib/gh-stdin-words.txt"
stdin_list_refused "a list of standard input spellings that holds none"
printf '%s\n' '-' '--input=-' '*=@-' '--input' > "$T_HOOKS/lib/gh-stdin-words.txt"
stdin_list_refused "a list holding a spelling that does not end in a dash"
mv "$T_HOOKS/lib/gh-stdin-words.txt.gone" "$T_HOOKS/lib/gh-stdin-words.txt"
mv "$T_HOOKS/lib/merge-gates.sh" "$T_HOOKS/lib/merge-gates.sh.gone"
: > "$CALLS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "with lib/merge-gates.sh gone gh run list did not reach gh: $out"; fi
# A GraphQL document from a file or standard input names no merge and may hold one (#4360), so
# with nothing to read it the call is refused too.
for form in "-F query=@look.graphql" "--input look.json" "--input -"; do
  : > "$CALLS"
  # shellcheck disable=SC2086 # the form is two words by design
  out="$(copy gh api graphql $form < /dev/null)"
  if ! holds "$out" "exit=0" && ! called "api graphql" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a GraphQL document from a file or standard input ($form) was not refused for it: $out"; fi
done
# The same at another spelling of the GraphQL address (#4599).
for addr in /graphql GRAPHQL Graphql %67raphql '{branch}' :branch '{repo}' :repo '{owner}' :owner; do
  for form in "-F query=@look.graphql" "--input -"; do
    : > "$CALLS"
    # shellcheck disable=SC2086 # the form is two words by design
    out="$(copy gh api "$addr" $form < /dev/null)"
    if ! holds "$out" "exit=0" && ! called "api $addr" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a document from a file or standard input ($form) sent to [$addr] was not refused for it: $out"; fi
  done
done
# Which addresses may be GraphQL's or a merge endpoint's is still asked of lib/merge-first-words.sh,
# which loads without the file that is gone, so a read of a path in the checkout's repository runs.
# With that file gone as well nothing says, and every placeholder may be the word.
: > "$CALLS"
out="$(copy gh api 'repos/{owner}/{repo}/issues/7/comments' < /dev/null)"
if ! holds "$out" "could not load" && called "api repos/{owner}/{repo}/issues/7/comments"; then pass; else fail "with lib/merge-gates.sh gone a read of a path in the checkout's repository was refused as one that may be a merge: $out"; fi
# A gh api call that can write is refused whatever its address spells (#4650): with nothing to
# read it, a method, a field, a request body or GraphQL's address is all the call shows. Each
# form is one mfw_api_may_write answers for, which is what the guard asks while that file loads.
WRITE_FORMS=("-X PUT repos/acme/widget/issues/7/labels" "-XDELETE repos/acme/widget/git/refs/heads/topic"
  "-X=PATCH repos/acme/widget/pulls/7" "--method POST repos/acme/widget/issues" "--method=PUT repos/acme/widget/issues/7/lock"
  "-iX PUT repos/acme/widget/issues/7/lock" "-iXPUT repos/acme/widget/issues/7/lock"
  "repos/acme/widget/issues/7/comments -f body=hello" "repos/acme/widget/issues/7/comments -fbody=hello"
  "repos/acme/widget/issues/7/comments -F body=hello" "repos/acme/widget/issues/7/comments --raw-field body=hello"
  "repos/acme/widget/issues/7/comments --field body=hello" "-if body=hello repos/acme/widget/issues/7/comments"
  "-iF body=hello repos/acme/widget/issues/7/comments" "repos/acme/widget/issues/7/comments --input look.json"
  "repos/acme/widget/issues/7/comments --input=look.json" "repos/{owner}/{repo}/issues/7/comments --input -"
  "repos/{owner}/{repo}/issues/7/comments -F body=@look.json" "graphql -f query={viewer{login}}")
READ_FORMS=("repos/acme/widget/pulls/7" "repos/acme/widget/pulls/7 --jq .title" "--paginate repos/acme/widget/pulls")
# The merge helper shows a person only the start of a refused call's answer, so the remedy has to
# stand inside that start. How much it shows is read from the helper, the shortest cut it makes of
# a call's answer.
HELPER_SHOWS="$(sed -n -e 's/.*\${out:0:\([0-9][0-9]*\)}.*/\1/p' -e 's/.*\${del:0:\([0-9][0-9]*\)}.*/\1/p' "$HOOK_DIR/lib/merge-when-ready.sh" | sort -n | head -n 1)"
case "$HELPER_SHOWS" in
  ''|*[!0-9]*) fail "control: lib/merge-when-ready.sh no longer cuts a refused call's answer to a length this suite can read, so nothing shows the remedy is inside what it shows: [$HELPER_SHOWS]"; HELPER_SHOWS=0 ;;
  *) pass ;;
esac
writes_refused() {  # $1 = the state the guard is in, in words
  local form out
  for form in "-X PATCH repos/acme/widget/pulls/7 -f base=main" "-X DELETE repos/acme/widget/git/refs/heads/topic"; do
    # shellcheck disable=SC2086 # the form is the call's words by design
    out="$(copy gh api $form < /dev/null)"
    if holds "${out:0:$HELPER_SHOWS}" "Reinstall the hooks"; then pass
    else fail "#4650 $1 the merge helper's own write ($form) is refused in words whose first $HELPER_SHOWS characters, all the helper shows, do not say to reinstall the hooks: ${out:0:$HELPER_SHOWS}"; fi
  done
  for form in "${WRITE_FORMS[@]}"; do
    : > "$CALLS"
    # shellcheck disable=SC2086 # the form is the call's words by design
    out="$(copy gh api $form < /dev/null)"
    if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && holds "$out" "could not load" && holds "$out" "can write"; then pass
    else fail "#4650 $1 a gh api call that can write and names no merge ($form) was not refused as one nothing read: $out [$(cat "$CALLS")]"; fi
  done
  for form in "${READ_FORMS[@]}"; do
    : > "$CALLS"
    # shellcheck disable=SC2086 # the form is the call's words by design
    out="$(copy gh api $form < /dev/null)"
    if ! holds "$out" "could not load" && called "api $form"; then pass
    else fail "#4650 control: $1 a gh api call that only reads ($form) was refused, or did not reach gh: $out"; fi
  done
}
. "$HOOK_DIR/lib/merge-first-words.sh"
for form in "${WRITE_FORMS[@]}"; do
  if mfw_api_may_write "gh api $form"; then pass; else fail "#4650 control: mfw_api_may_write does not say [gh api $form] can write, so the guard's last resort is held to a form the filter itself drops"; fi
done
writes_refused "with lib/merge-gates.sh gone"
# The shared table of spellings (lib/merge-spellings.tsv), which test-merge-target-documents.sh holds the
# gates' first filter and the reader's own to as well. Each row is run as a session types it, by
# a shell in a folder holding the files the table names, through the copy of the guard.
SPELLED="$WORK/spelled"; mkdir -p "$SPELLED"
SPELLED_ROWS=(); SPELLED_WHAT=()
while IFS=$'\t' read -r api by what c; do
  case "$api" in
    file) printf '%s' "$what" > "$SPELLED/$by" ;;
    rest|graphql) SPELLED_ROWS+=("$c"); SPELLED_WHAT+=("$api, $what") ;;
  esac
done < "$HOOK_DIR/lib/merge-spellings.tsv"
if [ "${#SPELLED_ROWS[@]}" -ge 40 ] && [ -s "$SPELLED/body.json" ] && [ -s "$SPELLED/land.graphql" ]; then pass
else fail "#4650 control: the shared table read as ${#SPELLED_ROWS[@]} rows from $HOOK_DIR/lib/merge-spellings.tsv, or its files were not written"; fi
spelled() {  # $1 = a row's command ; prints its output, then exit=<code>
  local out rc
  out="$(cd "$SPELLED" && HOME="$WORK/home" PATH="$T_GUARDED" bash -c "$1" 2>&1 < /dev/null)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
spelled_refused() {  # $1 = the state the guard is in, in words
  local k=0 out
  while [ "$k" -lt "${#SPELLED_ROWS[@]}" ]; do
    : > "$CALLS"
    out="$(spelled "${SPELLED_ROWS[$k]}")"
    if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && holds "$out" "could not load"; then pass
    else fail "#4650 $1 a spelling GitHub serves (${SPELLED_WHAT[$k]}) was not refused as one nothing read: ${SPELLED_ROWS[$k]}: $out [$(cat "$CALLS")]"; fi
    k=$((k + 1))
  done
}
spelled_refused "with lib/merge-gates.sh gone"
# A pull request's merge endpoint in another spelling holds none of a merge's words and needs no
# file, so a gh api call whose address may be one is refused too, and a path that goes on runs.
MERGE_ADDRS=(repos/acme/widget/pulls/7/MERGE repos/acme/widget/pulls/7/%6Derge 'repos/acme/widget/pulls/7/{repo}' repos/acme/widget/pulls/7/:branch)
for addr in "${MERGE_ADDRS[@]}"; do
  : > "$CALLS"
  out="$(copy gh api -X PUT "$addr")"
  if ! holds "$out" "exit=0" && ! called "api -X PUT" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a PUT of [$addr], which may be a merge endpoint, was not refused for it: $out"; fi
done
mv "$T_HOOKS/lib/merge-first-words.sh" "$T_HOOKS/lib/merge-first-words.sh.gone"
for addr in "${MERGE_ADDRS[@]}"; do
  : > "$CALLS"
  out="$(copy gh api -X PUT "$addr")"
  if ! holds "$out" "exit=0" && ! called "api -X PUT" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh and lib/merge-first-words.sh gone a PUT of [$addr], which may be a merge endpoint, was not refused as unread: $out"; fi
done
writes_refused "with lib/merge-gates.sh and lib/merge-first-words.sh gone"
spelled_refused "with lib/merge-gates.sh and lib/merge-first-words.sh gone"
: > "$CALLS"
out="$(copy gh api 'repos/{owner}/{repo}/issues/7/comments' --input - < /dev/null)"
if ! holds "$out" "exit=0" && ! called "api repos" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh and lib/merge-first-words.sh gone, a call naming a placeholder and standard input was not refused as unread: $out"; fi
: > "$CALLS"
out="$(copy gh api '{repo}' --input - < /dev/null)"
if ! holds "$out" "exit=0" && ! called "api {repo}" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh and lib/merge-first-words.sh gone, standard input sent to an address that is a placeholder was not refused as unread: $out"; fi
mv "$T_HOOKS/lib/merge-first-words.sh.gone" "$T_HOOKS/lib/merge-first-words.sh"
mv "$T_HOOKS/lib/merge-gates.sh.gone" "$T_HOOKS/lib/merge-gates.sh"
# An install caught half way holds this guard beside a lib/merge-first-words.sh that cannot say
# which addresses may be GraphQL's. A guard that cannot ask that has not loaded.
mv "$T_HOOKS/lib/merge-first-words.sh" "$T_HOOKS/lib/merge-first-words.sh.kept"
printf '%s\n' 'mfw_may_merge() { case "$1" in *merge*|*Merge*|*enqueuePullRequest*|*push*|*graphql*) return 0 ;; esac; return 1; }' > "$T_HOOKS/lib/merge-first-words.sh"
for addr in graphql /graphql GRAPHQL %67raphql; do
  : > "$CALLS"
  out="$(copy gh api "$addr" --input - < /dev/null)"
  if ! holds "$out" "exit=0" && ! called "api $addr" && holds "$out" "could not load"; then pass; else fail "with a lib/merge-first-words.sh that cannot name a GraphQL address, a request body on standard input sent to [$addr] was not refused for it: $out"; fi
done
: > "$CALLS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with a lib/merge-first-words.sh that cannot name a GraphQL address, a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: with a lib/merge-first-words.sh that cannot name a GraphQL address, gh run list did not reach gh: $out"; fi
# The same for a copy that names a GraphQL address and cannot say which addresses may be a
# merge endpoint.
printf '%s\n' 'mfw_names_graphql() { case "$1" in *[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*|*%[0-9A-Fa-f][0-9A-Fa-f]*) return 0 ;; esac; return 1; }' >> "$T_HOOKS/lib/merge-first-words.sh"
for addr in repos/acme/widget/pulls/7/MERGE repos/acme/widget/pulls/7/%6Derge 'repos/acme/widget/pulls/7/{repo}'; do
  : > "$CALLS"
  out="$(copy gh api -X PUT "$addr")"
  if ! holds "$out" "exit=0" && ! called "api -X PUT" && holds "$out" "could not load"; then pass; else fail "with a lib/merge-first-words.sh that cannot name a merge endpoint in another spelling, a PUT of [$addr] was not refused for it: $out"; fi
done
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: with a lib/merge-first-words.sh that cannot name a merge endpoint in another spelling, gh run list did not reach gh: $out"; fi
# The same for a copy that names both addresses and cannot say which calls can write (#4650).
printf '%s\n' 'mfw_names_merge_endpoint() { case "$1" in *api*[Mm][Ee][Rr][Gg][Ee]*) return 0 ;; esac; return 1; }' >> "$T_HOOKS/lib/merge-first-words.sh"
writes_refused "with a lib/merge-first-words.sh that cannot say which calls can write,"
mv "$T_HOOKS/lib/merge-first-words.sh.kept" "$T_HOOKS/lib/merge-first-words.sh"

# A reader that stops answers nothing, and a call nothing read is put to the gates as a merge,
# never run as one that merges nothing (#4360).
mv "$T_HOOKS/lib/merge-selector.py" "$T_HOOKS/lib/merge-selector.py.kept"
printf 'import sys\nsys.exit(3)\n' > "$T_HOOKS/lib/merge-selector.py"
tree_gates denies.sh
: > "$CALLS"
out="$(copy gh api -X PUT repos/acme/widget/pulls/7/merge)"
if ! holds "$out" "exit=0" && ! called "pulls/7/merge" && asked denies.sh; then pass; else fail "with a reader that stops, a merge through the REST endpoint was not put to the gates, or reached gh: $out [$(cat "$CALLS")]"; fi
tree_gates denies.sh
: > "$CALLS"
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if ! holds "$out" "exit=0" && asked denies.sh; then pass; else fail "with a reader that stops, a gh api call that names the word merge was run unread: $out"; fi
# Each spelling in the shared table reaches the reader through the guard (#4650): with a reader
# that stops, a call the guard read on is put to the gates, where one its filter dropped runs.
k=0
while [ "$k" -lt "${#SPELLED_ROWS[@]}" ]; do
  tree_gates denies.sh
  out="$(spelled "${SPELLED_ROWS[$k]}")"
  if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && asked denies.sh; then pass
  else fail "#4650 with a reader that stops, a spelling GitHub serves (${SPELLED_WHAT[$k]}) was not put to the gates, or reached gh: ${SPELLED_ROWS[$k]}: $out [$(cat "$CALLS")]"; fi
  k=$((k + 1))
done
tree_gates denies.sh
out="$(spelled 'gh api repos/acme/widget/pulls/7')"
if holds "$out" "exit=0" && ! asked denies.sh && called "api repos/acme/widget/pulls/7"; then pass
else fail "#4650 control: with a reader that stops, a read through gh api, which no filter sends on, was put to a gate or did not reach gh, so the rows above show nothing about the filter: $out"; fi
mv "$T_HOOKS/lib/merge-selector.py.kept" "$T_HOOKS/lib/merge-selector.py"
tree_gates exits-two.sh
: > "$CALLS"
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if holds "$out" "exit=0" && ! asked exits-two.sh; then pass; else fail "control: with the reader back, a gh api call that names the word merge and merges nothing did not run, or was put to a gate: $out"; fi
# The same rows with the reader that ships: it is handed the words the shell made, so each row is
# a merge to it, is put to the gates and never reaches gh.
k=0
while [ "$k" -lt "${#SPELLED_ROWS[@]}" ]; do
  tree_gates denies.sh
  out="$(spelled "${SPELLED_ROWS[$k]}")"
  if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && asked denies.sh; then pass
  else fail "#4650 with the reader that ships, a spelling GitHub serves (${SPELLED_WHAT[$k]}) was not put to the gates as a merge, or reached gh: ${SPELLED_ROWS[$k]}: $out [$(cat "$CALLS")]"; fi
  k=$((k + 1))
done
tree_gates denies.sh
out="$(spelled 'gh api -X DELETE repos/acme/widget/git/refs/heads/topic')"
if holds "$out" "exit=0" && ! asked denies.sh && called "api -X DELETE repos/acme/widget/git/refs/heads/topic"; then pass
else fail "#4650 control: with the reader that ships, a gh api write that merges nothing was put to a gate or did not reach gh, so the rows above show nothing about what the reader names a merge: $out"; fi

# gh's own commands, as the guard lists them to skip the alias reader (#4360): each must be one
# the alias reader itself holds as gh's own, or a word gh lets an alias take would never be asked
# about. The commands every session runs must be among them, or each would start the reader.
own="$(bash -c '. "$1" && printf "%s" "$MG_GH_OWN"' _ "$HOOK_DIR/lib/merge-gates.sh" 2>&1)"
# Read from the words written in the reader's source, which are fewer than it holds once loaded:
# it adds each group's other names, and a word the guard lists must be among the written ones.
builtin_words="$(sed -n '/^BUILTIN = frozenset("""/,/""".split())/p' "$HOOK_DIR/work_names_publish_gate.py" | sed -e 's/^BUILTIN = frozenset("""//' -e 's/""".split()).*$//' | tr '\n' ' ')"
if [ "$(printf '%s\n' $builtin_words | grep -c .)" -ge 30 ] && holds " $builtin_words " " pr " && holds " $builtin_words " " api "; then pass
else fail "control: the alias reader's list of gh's own commands was not read, so the rows below compare with nothing: [$builtin_words]"; fi
n_own=0
for w in $own; do
  n_own=$((n_own + 1))
  if holds " $builtin_words " " $w "; then pass; else fail "the guard lists [$w] as one of gh's own commands, and the alias reader (BUILTIN in work_names_publish_gate.py) does not, so an alias of that name would never be read"; fi
done
if [ "$n_own" -ge 30 ]; then pass; else fail "control: the guard's list of gh's own commands holds $n_own words, so the rows above held few of them: [$own]"; fi
for w in pr issue api repo run release; do
  if holds " $own " " $w "; then pass; else fail "the guard's list of gh's own commands lacks [$w], so every such call would start the alias reader"; fi
done

# ---- 3. the words the real gates read from a command ----
echo "gh-merge-gates: every word a real gate reads from a command's text is written there (#4485)"

# Listed from the gates' own sources and the reader's: a glob of a case that names NAME=, and the
# lessons review's read key, which is read by the assignments in front of the merge.
listed="$merge_gates"
if holds "$listed" "block-red-merge.sh" && holds "$listed" "pr-review-gate.sh" && holds "$listed" "require-changelog-tag.sh"; then pass
else fail "control: the list of merge gates, lib/merge-gates.sh's, lacks the red checks, review or changelog gate: [$listed]"; fi
words="$( { printf '%s\n' "$listed" | sed "s#^#$HOOK_DIR/#"; printf '%s\n' "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh"; } \
  | while IFS= read -r f; do [ -f "$f" ] && grep -o -E '\*[A-Z][A-Z0-9_]+=' "$f"; done | tr -d '*=' | sort -u; echo PR_REVIEW_READ )"
word_count="$(printf '%s\n' "$words" | grep -c .)"
if [ "$word_count" -ge 9 ] && holds "$words" "ALLOW_RED_MERGE" && holds "$words" "SKIP_PR_REVIEW"; then pass
else fail "control: only $word_count words were read from the gates' sources, or the known ones are missing: [$words]"; fi
# Each is either an override, which the guard leaves out, or a word that says what the merge is
# about, which it writes. A word a gate starts reading that is neither kind fails here, so it is
# sorted by somebody and never carried or dropped by default.
overrides=0
for name in $words; do
  text="$(env -i PATH="$PATH" "$name=1" bash -c '. "$1" && mg_gh_text pr merge 7 && printf "%s|%s" "$MG_TEXT" "$MG_IGNORED"' _ "$HOOK_DIR/lib/merge-gates.sh" 2>&1)"
  case "$name" in
    ALLOW_*|SKIP_*)
      overrides=$((overrides + 1))
      if [ "$text" = "gh pr merge 7|$name" ]; then pass; else fail "$name is an override word a gate reads from a command's text, and the guard did not leave it out and name it as left out: [$text]"; fi ;;
    PR_REVIEW_READ|GIT_DIR|GIT_WORK_TREE)
      if [ "$text" = "$name=1 gh pr merge 7|" ]; then pass; else fail "a gate reads $name= from a command's text, and the guard does not write it there from the environment: [$text]"; fi ;;
    *) fail "a gate reads $name= from a command's text, and this suite does not say whether it is an override the guard leaves out or a word it writes: [$text]" ;;
  esac
done
if [ "$overrides" -ge 6 ]; then pass; else fail "control: only $overrides override words were found among the words the gates read, so the rows above held few of them: [$words]"; fi
# The merge helper's words are left in a gate's environment, which is right only while none of
# them is an override there. MWR_DELETE_BRANCH adds a flag to a hint. MWR_LINE_DIR says where the
# merge line keeps its state, which block-red-merge.sh reads only under HOOK_TESTS_RUNNING=1, so a
# suite can keep it out of the real folder; taking it away would send that suite's gate there.
helper_words="$(printf '%s\n' "$listed" | sed "s#^#$HOOK_DIR/#" | while IFS= read -r f; do [ -f "$f" ] && grep -o -E '\$\{?MWR_[A-Z0-9_]+' "$f"; done | tr -d '${' | sort -u | tr '\n' ' ')"
if [ "$helper_words" = "MWR_DELETE_BRANCH MWR_LINE_DIR " ]; then pass
else fail "the merge gates' own files read these words of the merge helper from the environment: [$helper_words]. Only MWR_DELETE_BRANCH and MWR_LINE_DIR are known here, so decide whether each new one is an override the guard must take out of a gate's environment (mg__override_name in lib/merge-gates.sh)"; fi

echo "gh-merge-gates: the rule for which hooks are merge gates is written once (#4485)"

# A suite that lists the gates through the harness loops over the list, so a library that did not
# load must fail the suite: an empty list would ask every row of no gate and pass.
mkdir -p "$WORK/nolib/hooks"
cp -RL "$HOOK_DIR/lib" "$WORK/nolib/hooks/lib"
rm -f "$WORK/nolib/hooks/lib/merge-gates.sh"
printf '%s "%s" && mpr_gates; echo "failed=$failed gates=[$merge_gates]"\n' . "$WORK/nolib/hooks/lib/merge-push-route-harness.sh" > "$WORK/nolib/lists-gates.sh"
out="$(HOOK_DIR="$WORK/nolib/hooks" bash "$WORK/nolib/lists-gates.sh" 2>&1)"
if holds "$out" "lib/merge-gates.sh did not load" && holds "$out" "gates=[]" && ! holds "$out" "failed=0"; then pass
else fail "with lib/merge-gates.sh gone the harness did not fail the suite that lists the gates through it: $out"; fi

# The rule is a grep of a hook's file for the reader's two names. A second copy of it lists the
# gates its own way, and a gate one listing knows and another does not is a gate one route skips.
# The folders read are this suite's own and, in the repository, the suites and tools beside it.
listing_rule='grep.*mt_(runs_merge|is_pr_merge).*mt_(runs_merge|is_pr_merge)'
scan_in=("$HOOK_DIR")
scan_root="$(bash "$HOOK_DIR/lib/checkout-root.sh" "$HOOK_DIR/.." 2>/dev/null || true)"
if [ -n "$scan_root" ]; then
  for d in "$scan_root/tests" "$scan_root/tools"; do [ -d "$d" ] && scan_in+=("$d"); done
else
  echo "SUITE-PART-UNMEASURED the suites and tools beside the payload, scanned for a second copy of the merge gate rule, because $HOOK_DIR/.. is not the payload of a claude-config checkout"
fi
writers="$(grep -r -I -n -E "$listing_rule" "${scan_in[@]}" 2>/dev/null | grep -v -E '^[^:]*:[0-9]+:[[:space:]]*#' | cut -d: -f1 | sort -u)"
if holds "$writers" "$HOOK_DIR/lib/merge-gates.sh"; then pass
else fail "control: the scan for the rule did not find it in lib/merge-gates.sh, where it is written, so it would find no copy either: [$writers]"; fi
copies="$(printf '%s\n' "$writers" | grep -v -x -F "$HOOK_DIR/lib/merge-gates.sh")"
if [ -z "$copies" ]; then pass
else fail "the rule for which hooks are merge gates is written again outside lib/merge-gates.sh. List the gates with mg_gate_files from that file instead: $(printf '%s' "$copies" | tr '\n' ' ')"; fi

mpr_harness_result
