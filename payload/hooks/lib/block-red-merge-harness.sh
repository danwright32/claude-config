#!/usr/bin/env bash

BRM_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$(cd "$BRM_LIB/.." && pwd)/block-red-merge.sh"

SLEEP_DIR="$(mktemp -d)"
trap 'rm -rf "$SLEEP_DIR"' EXIT
export MT_SIGNIN_LEDGER_DIR="$SLEEP_DIR/gh-signin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "${BRM_SLEEP_LOG:-/dev/null}"\n' > "$SLEEP_DIR/fake-sleep"
chmod +x "$SLEEP_DIR/fake-sleep"
export BRM_SLEEP="$SLEEP_DIR/fake-sleep"
unset BRM_READ_TRIES BRM_READ_RETRY_SECONDS MWR_DELETE_BRANCH MT_GATE_READ_BUDGET_SECONDS 2>/dev/null || true
export BRM_READ_BUDGET_SECONDS=3600
clock_at() {
  printf 'SECONDS=%s\n' "$1" > "$SLEEP_DIR/clock-$1"; printf '%s' "$SLEEP_DIR/clock-$1"
}
passed=0
failed=0

fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

make_repo() {
  local dir; dir=$(mktemp -d)
  mkdir -p "$dir/repo/.git" "$dir/bin"
  if [ "$1" = "with-ci" ]; then
    mkdir -p "$dir/repo/.github/workflows"
    printf 'name: tests\non:\n  pull_request:\njobs:\n  t:\n    runs-on: ubuntu-latest\n' \
      > "$dir/repo/.github/workflows/tests.yml"
  fi
  if [ "$1" = "with-ci-not-on-prs" ]; then
    mkdir -p "$dir/repo/.github/workflows"
    printf 'name: nightly\non:\n  schedule:\n    - cron: "0 3 * * *"\njobs:\n  t:\n    runs-on: ubuntu-latest\n' \
      > "$dir/repo/.github/workflows/nightly.yml"
  fi
  if [ "$1" = "with-tool" ]; then
    mkdir -p "$dir/repo/tools"
    printf '#!/usr/bin/env python3\n' > "$dir/repo/tools/wait_for_checks.py"
  fi
  if [ "$1" = "with-npm-tool" ]; then
    mkdir -p "$dir/repo/.github/scripts"
    printf '#!/usr/bin/env bash\n' > "$dir/repo/.github/scripts/merge-pr.sh"
  fi
  cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"/compare/"*)
    printf '%s\n' "\$*" >> "\${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "\${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "\${GH_COMPARE_FAILS:-}" ] && [ -s "\$GH_COMPARE_FAILS" ]; then
      head -1 "\$GH_COMPARE_FAILS" >&2; tail -n +2 "\$GH_COMPARE_FAILS" > "\$GH_COMPARE_FAILS.t"; mv "\$GH_COMPARE_FAILS.t" "\$GH_COMPARE_FAILS"; exit 1
    fi
    if [ -n "\${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "\$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*)
    # The workflow runs for the head (#1087): GH_RUNS_JSON, or none; GH_RUNS_FAILS is a file of
    # errors, one spent per call, so a read can fail some number of times and then answer (#1081).
    printf '%s\n' "\$*" >> "\${GH_RUNS_LOG:-/dev/null}"
    if [ -n "\${GH_RUNS_FAILS:-}" ] && [ -s "\$GH_RUNS_FAILS" ]; then
      head -1 "\$GH_RUNS_FAILS" >&2; tail -n +2 "\$GH_RUNS_FAILS" > "\$GH_RUNS_FAILS.t"; mv "\$GH_RUNS_FAILS.t" "\$GH_RUNS_FAILS"; exit 1
    fi
    if [ -n "\${GH_RUNS_JSON:-}" ]; then printf '%s\n' "\$GH_RUNS_JSON"
    else printf '%s\n' '{"total_count":0,"workflow_runs":[]}'; fi
    ;;
  *"pr view"*)
    printf '%s\n' "\$*" >> "\${GH_VIEW_LOG:-/dev/null}"
    if [ -n "\${GH_VIEW_FAILS:-}" ] && [ -s "\$GH_VIEW_FAILS" ]; then
      head -1 "\$GH_VIEW_FAILS" >&2; tail -n +2 "\$GH_VIEW_FAILS" > "\$GH_VIEW_FAILS.t"; mv "\$GH_VIEW_FAILS.t" "\$GH_VIEW_FAILS"; exit 1
    fi
    cat <<'JSON'
$2
JSON
  ;;
esac
EOF
  chmod +x "$dir/bin/gh"
  printf '%s' "$dir"
}

run_hook() {
  printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$1/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$1/repo" && PATH="$1/bin:$PATH" bash "$HOOK")
}

HEAD_SHA='a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
GREEN='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}'
RED='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}'
GREEN_NO_HEAD='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}]}'
NONE_CLEAN='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[],"mergeable":"MERGEABLE"}'
NONE_CONFLICTING='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[],"mergeable":"CONFLICTING"}'
NONE_UNKNOWN='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[],"mergeable":"UNKNOWN"}'

denied() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]]; }

says() {
  local was=0 found
  shopt -q nocasematch && was=1
  shopt -s nocasematch
  [[ "$1" == *"$2"* ]] && found=0 || found=1
  [ "$was" = 1 ] || shopt -u nocasematch
  return "$found"
}

holds() {
  case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac
}

run_hook_above() {
  printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$1" && PATH="$1/bin:$PATH" bash "$HOOK")
}
refused_red() { denied "$1" && holds "$1" "is not green: "; }
T1='2026-09-14T17:20:00Z'
run_json() {
  printf '{"__typename":"CheckRun","workflowName":"%s","name":"%s","status":"%s","conclusion":"%s","startedAt":"%s"}' \
    "$1" "$2" "$3" "$4" "$5"
}
rollup_of() {
  local IFS=,
  printf '{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[%s],"headRefOid":"%s"}' "$*" "$HEAD_SHA"
}
make_two_repos() {  # prints a fixture dir holding repo/ (acme/widget) and other/ (other/repo)
  local dir; dir=$(mktemp -d)
  mkdir -p "$dir/repo" "$dir/other" "$dir/bin" "$dir/prs" "$dir/remote"
  ( cd "$dir/repo" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
  ( cd "$dir/other" && git init -q && git remote add origin "https://github.com/other/repo.git" )
  cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
repo="" prev=""
for a in "$@"; do
  case "$prev" in --repo|-R) repo="$a" ;; esac
  case "$a" in --repo=*) repo="${a#--repo=}" ;; esac
  prev="$a"
done
[ -n "$repo" ] || repo=$(git config --get remote.origin.url 2>/dev/null | sed -E 's#^https://github.com/##; s#[.]git$##')
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    if [ -n "${GH_OFFLINE:-}" ]; then echo "error connecting to api.github.com" >&2; exit 1; fi
    f="$FIXTURE/prs/$(printf '%s' "$repo" | tr / _)"
    if [ -f "$f" ]; then cat "$f"; exit 0; fi
    echo "GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)" >&2
    exit 1 ;;
  # Which pull request a GraphQL merge's node is (claude-config#1181): GH_NODE_JSON, else GitHub's
  # own answer for a node it cannot resolve.
  "api graphql"*)
    printf '%s\n' "$*" >> "${GH_NODE_LOG:-/dev/null}"
    if [ -n "${GH_NODE_FAIL:-}" ]; then printf '%s\n' "$GH_NODE_FAIL" >&2; exit 1; fi
    if [ -n "${GH_NODE_JSON:-}" ]; then printf '%s\n' "$GH_NODE_JSON"; exit 0; fi
    echo "gh: Could not resolve to a node with the global id of 'PR_x'" >&2; exit 1 ;;
  "api "*)
    if [ -n "${GH_API_BROKEN:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    # GH_API_FAILS: a file of errors, one spent per probe, so a probe can fail some number of times
    # and then answer (#1096).
    if [ -n "${GH_API_FAILS:-}" ] && [ -s "$GH_API_FAILS" ]; then
      head -1 "$GH_API_FAILS" >&2; tail -n +2 "$GH_API_FAILS" > "$GH_API_FAILS.t"; mv "$GH_API_FAILS.t" "$GH_API_FAILS"; exit 1
    fi
    for a in "$@"; do
      case "$a" in repos/*)
        if [ -e "$FIXTURE/remote/$a" ]; then echo '{}'; exit 0; fi
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
      esac
    done
    exit 1 ;;
esac
SH
  chmod +x "$dir/bin/gh"
  printf '%s' "$dir"
}
pr_json() {  # $1 = owner/name, $2 = SUCCESS | FAILURE | none
  if [ "$2" = none ]; then
    printf '{"number":7,"baseRefName":"main","statusCheckRollup":[],"mergeable":"MERGEABLE","url":"https://github.com/%s/pull/7","headRefOid":"%s"}' "$1" "$HEAD_SHA"
  else
    printf '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"%s"}],"url":"https://github.com/%s/pull/7","headRefOid":"%s"}' "$2" "$1" "$HEAD_SHA"
  fi
}
two_repos() {  # $1 = other/repo's verdict ; sets dir, FIXTURE and GH_CALL_LOG
  dir=$(make_two_repos)
  FIXTURE="$dir"; GH_CALL_LOG="$dir/gh-calls.log"; export FIXTURE GH_CALL_LOG; : > "$GH_CALL_LOG"
  pr_json other/repo "$1" > "$dir/prs/other_repo"
}
asked_about() {  # $1 = a literal the gh call log must hold
  case "$(cat "$GH_CALL_LOG")" in *"$1"*) return 0 ;; *) return 1 ;; esac
}
PIN="--squash --match-head-commit $HEAD_SHA"
bin_without() {  # $1 = a fixture dir holding bin/gh, $2.. = the tools to leave OUT
  local out="$1/without-$2" t p drop
  mkdir -p "$out"
  for t in bash sh git jq python3 grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm; do
    drop=0
    for p in "${@:2}"; do [ "$t" = "$p" ] && drop=1; done
    [ "$drop" = 1 ] && continue
    p="$(command -v "$t" 2>/dev/null)"
    [ -n "$p" ] && [ "$p" != "$1/bin/$t" ] && ln -s "$p" "$out/$t" 2>/dev/null
  done
  ln -s "$1/bin/gh" "$out/gh" 2>/dev/null
  printf '%s' "$out"
}
NOREAD_OUT=""; NOREAD_RC=0
run_hook_on() {  # $1 = repo dir, $2 = bin dir, $3 = command ; stdout and stderr together, with rc
  NOREAD_OUT="$(printf '{"tool_input":{"command":%s},"cwd":%s}' \
    "$(printf '%s' "$3" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    "$(printf '%s' "$1/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
    | (cd "$1/repo" && PATH="$2" bash "$HOOK" 2>&1))"
  NOREAD_RC=$?
}
BEHIND3='{"status":"diverged","ahead_by":2,"behind_by":3,"base_commit":{"sha":"ffffeeee00001111222233334444555566667777"}}'
sleeps() { grep -c . "$BRM_SLEEP_LOG" 2>/dev/null || true; }
fails_file() {
  local f; f="$(mktemp)"; printf '%s\n' "$@" > "$f"; printf '%s' "$f"
}
TLS='Post "https://api.github.com/graphql": net/http: TLS handshake timeout'
GQL_MUT() {
  printf "gh api graphql -f query='mutation { %s(input: {pullRequestId: \"PR_x\"%s}) { clientMutationId } }'" "$1" "$2"
}
with_branch() {
  printf '%s' "$1" | jq -c --arg b "$2" '. + {headRefName: $b}'
}

brm_result() {
  echo "  $passed passed, $failed failed"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
  [ "$failed" -eq 0 ]
}
