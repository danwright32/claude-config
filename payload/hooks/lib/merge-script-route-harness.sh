#!/usr/bin/env bash
MSR_LIB="${BASH_SOURCE[0]%/*}"; [ "$MSR_LIB" != "${BASH_SOURCE[0]}" ] || MSR_LIB=.; MSR_LIB="$(cd "${MSR_LIB:-/}" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-script.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
# The refused sign ins a gate could record are this suite's own, never this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/ledger"
# shellcheck source=merge-target.sh
. "$MSR_LIB/merge-target.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-target.sh did not load, so there is no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

REPO="$WORK/repo"
mkdir -p "$REPO/.git" "$REPO/scripts" "$REPO/sub" "$WORK/bin" "$WORK/elsewhere"
script() {  # $1 = path under the repository, stdin = its text
  cat > "$REPO/$1"; chmod +x "$REPO/$1"
}

# A script that merges: a merge to both questions, untold, with a sentence naming the script route
# and the file. $4 is the session's directory when it is not the repository.
merges() {  # $1 = command, $2 = a word the sentence must hold, $3 = what, $4 = session directory
  local dir="${4:-$REPO}"
  if ! mt_is_pr_merge "$1" "$dir"; then fail "$3: mt_is_pr_merge did not read it as a merge: $1"; return; fi
  if ! mt_runs_merge "$1" "$dir"; then fail "$3: mt_runs_merge did not read it as a merge: $1"; return; fi
  if ! mt_api_merge_untold "$1"; then fail "$3: mt_api_merge_untold let it through as a merge it can name: $1"; return; fi
  if [ "$MT_API_ROUTE" != untold ]; then fail "$3: the route was [$MT_API_ROUTE], not untold: $1"; return; fi
  if ! holds "$MT_API_WHY" "script file"; then fail "$3: the sentence does not name the script route: $MT_API_WHY"; return; fi
  if ! holds "$MT_API_WHY" "$2"; then fail "$3: the sentence does not say [$2]: $MT_API_WHY"; return; fi
  # Every gate asks the first filter before it loads the reader, so a form the filter drops is
  # read by no gate whatever the reader makes of it.
  if sent_on "$1"; then pass; else fail "$3: the first filter drops it, so no gate would read it: $1"; fi
}
# Does the first filter send a payload holding this command on to the reader?
sent_on() {  # $1 = command
  local esc="${1//\\/\\\\}"
  esc="${esc//\"/\\\"}"; esc="${esc//$'\n'/\\n}"; esc="${esc//$'\t'/\\t}"
  ( . "$MSR_LIB/merge-first-words.sh" && mfw_may_merge "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$esc\"}}" )
}
# No merge at all.
nomerge() {  # $1 = command, $2 = what, $3 = session directory
  local dir="${3:-$REPO}"
  if mt_is_pr_merge "$1" "$dir" || mt_runs_merge "$1" "$dir"; then fail "$2: read as a merge ($MT_ROUTE_WHY): $1"; return; fi
  if mt_api_merge_untold "$1"; then fail "$2: refused as a merge nothing can name ($MT_API_WHY): $1"; else pass; fi
}

script_route_result(){
echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
}

msr_long_world(){
LONG="$WORK/long"
mkdir -p "$LONG/bin"
long_py="$(command -v python3)"
printf '#!/bin/sh\necho start >> "%s"\nexec "%s" "$@"\n' "$LONG/starts" "$long_py" > "$LONG/bin/python3"
chmod +x "$LONG/bin/python3"
}
msr_cost_world(){
COST="$WORK/cost"
mkdir -p "$COST/bin"
cost_git="$(command -v git)"
printf '#!/bin/sh\necho "start $*" >> "%s"\nexec "%s" "$@"\n' "$COST/git-starts" "$cost_git" > "$COST/bin/git"
chmod +x "$COST/bin/git"
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=suite GIT_AUTHOR_EMAIL=suite@example.invalid GIT_COMMITTER_NAME=suite GIT_COMMITTER_EMAIL=suite@example.invalid
  git init -q --bare -b main "$COST/remote.git"
  git clone -q "$COST/remote.git" "$COST/repo"
  git -C "$COST/repo" checkout -q -b main
  mkdir -p "$COST/repo/scripts"; printf 'fixture\n' > "$COST/repo/README"
  git -C "$COST/repo" add README && git -C "$COST/repo" commit -q -m base && git -C "$COST/repo" push -q origin main
  git -C "$COST/repo" remote set-head origin main
) >/dev/null 2>&1
}
