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

echo "gh-merge-gates: a merge a program runs is refused by the real gates (#4485)"

MERGE='gh pr merge 7 --squash'
typed="$(gate block-red-merge.sh "$FEAT" "$MERGE")"
if refused "$typed"; then pass; else fail "control: block-red-merge.sh did not refuse the typed merge of a pull request whose checks failed: $typed"; fi
typed_why="$(printf '%s\n' "$typed" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
if [ "${#typed_why}" -ge 40 ]; then pass; else fail "control: the typed refusal's reason was not read, so the rows below compare with nothing: [$typed]"; fi
if holds "$typed_why" "FAILURE"; then pass; else fail "control: the typed refusal is not about the pull request's failed check, so the rows below are not rows of a red pull request: [$typed_why]"; fi

gmg_world_files

red_row() {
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

typed_over="$(gate block-red-merge.sh "$FEAT" "ALLOW_RED_MERGE=1 $MERGE --match-head-commit a1b2c3d4e5f60718293a4b5c6d7e8f9012345678")"
if refused "$typed_over"; then fail "control: block-red-merge.sh refused the typed merge with ALLOW_RED_MERGE=1 in front, so the override rows below would be red for another reason: $typed_over"; else pass; fi
red_row "make, with the override in its environment" env ALLOW_RED_MERGE=1 make -s land
red_row "a python subprocess, with the override in its environment" env ALLOW_RED_MERGE=1 python3 land.py
red_row "a shell that exports the override" bash -c 'export ALLOW_RED_MERGE=1; gh pr merge 7 --squash'
out="$(through env ALLOW_RED_MERGE=1 make -s land)"
if holds "$out" "ALLOW_RED_MERGE" && holds "$out" "left out"; then pass; else fail "the refusal does not say the guard left out the override word it found in the environment: $out"; fi
out="$(through make -s land)"
if holds "$out" "left out"; then fail "control: with no override word in the environment the refusal says one was left out: $out"; else pass; fi

api_row() {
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

echo "gh-merge-gates: no GitHub call the verification skill or its merge gate makes is held for its form (#5317)"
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
if printf '%s\n' "$sites" | jq -e -s 'any(.[]; .runs == "screenshots")' >/dev/null; then pass
else fail "control: the scan did not find screenshots.py's --input line, so it read nothing: $sites"; fi
writes="$(cd "$FEAT" && python3 fedscan.py "$MODES_LIB" "$SCAN_HOOK" writes)"
if holds "$writes" "UNKNOWN"; then fail "screenshots.py sends a body this scan has no row for, so nothing put it through the guard: $writes"; else pass; fi
if [ "$(printf '%s\n' "$writes" | grep -c .)" -ge 6 ]; then pass; else fail "control: the scan found fewer of screenshots.py's writes than the six it knows, so it read them wrongly: $writes"; fi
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


mpr_harness_result
