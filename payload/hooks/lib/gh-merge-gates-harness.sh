#!/usr/bin/env bash

gmg_world() {
for tool in jq python3 make; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: $(basename "$0"): $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  }
done
mpr_tests_through "$HOOK_DIR/check-closing-merge.sh" "$HOOK_DIR/design-score-gate.sh" "$HOOK_DIR/lessons-merge-gate.sh"
mpr_make_feat
mpr_gates
git -C "$FEAT" remote set-url origin https://github.com/acme/widget.git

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

GUARDED="$HOOK_DIR/bin:$WORK/real:$PATH"
through() {
  local out rc
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$GUARDED" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
}

gmg_gates_listed() {
  local n_gates
  n_gates="$(printf '%s\n' "$merge_gates" | grep -c .)"
  if [ "$n_gates" -ge 6 ]; then pass; else fail "control: only $n_gates merge gates are listed, so the typed rows below were asked of few gates or none: [$merge_gates]"; fi
}

gmg_world_files() {
printf 'land:\n\tgh pr merge 7 --squash\nlook:\n\tgh run list\n' > "$FEAT/Makefile"
cat > "$FEAT/land.py" <<'PY'
import subprocess, sys
sys.exit(subprocess.run(["gh", "pr", "merge", "7", "--squash"]).returncode)
PY
printf '%s\n' '{"name":"stand-in","version":"1.0.0","private":true,"scripts":{"land":"gh pr merge 7 --squash"}}' > "$FEAT/package.json"
}

gmg_doc_files() {
printf 'mutation { mergePullRequest(input: {pullRequestId: "PR_x"}) { clientMutationId } }\n' > "$FEAT/land.graphql"
printf 'query { repository(owner: "acme", name: "widget") { pullRequest(number: 7) { mergeStateStatus mergeable } } }\n' > "$FEAT/look.graphql"
printf '%s\n' '{"query": "mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"}' > "$FEAT/body.json"
printf '%s\n' '{"query": "query { viewer { login } }"}' > "$FEAT/look.json"
python3 -c 'import sys
land = "{\"query\": \"mutation { mergePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\", \"variables\": "
open(sys.argv[1], "w", encoding="utf-8", errors="strict").write(land + "[" * 400000 + "]" * 400000 + "}")' "$FEAT/deep.json"
printf '%s\n' '{"query": "mutation {\nmergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }", "query": "query { viewer { login } }"}' > "$FEAT/after-newline.json"
}

gmg_copy_aliases() {
printf '%s\n' 'byrepo: api {repo} --input -' 'byowner: api orgs/:owner -F query=@-' \
  'cmt: api repos/{owner}/{repo}/issues/7/comments --input -' 'cmtf: api repos/:owner/:repo/issues/7/comments -F body=@-' >> "$ALIAS_FILE"
}
