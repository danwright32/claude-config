#!/usr/bin/env bash
set -uo pipefail

GATES=(check-style-guide.sh check-deferrals.sh check-grep-quiet-invert.sh check-doc-issue-refs.sh lessons-advisory.sh)
GATE_WORDS=("style" "deferrals" "quiet inverted grep" "doc issue references" "lessons advisory")
HOOK_SECONDS=(30 30 30 60 30)
ONE_BOUND=unset
RANGES=200
RESULTS=""
SCRATCH=""
MAIN_HOOKS=""
BRANCH_HOOKS=""
REPOS=()

usage() {
  cat <<'USAGE'
Usage: tools/push-gate-reader-count.sh --results <folder> --scratch <folder> [options] <repository folder>...

Asks two copies of the five push hooks that read committed lines (style, deferrals, quiet inverted
grep, doc issue references, lessons advisory) the same pushes, and prints how often they agree. One
copy is main's, the other this checkout's. The pushes are the newest merged ranges on each given
repository's main branch, replayed one at a time in a throwaway clone that borrows the repository's
objects. Nothing is changed in the given repositories, nothing is fetched or pushed, and gh is a
stand in that calls every issue closed.

It prints totals only: no repository's name, no path, no branch and no line of code. The lessons
advisory never refuses a push, so for it "refused" means it said a finding and "allowed" that it
said none. "unread" is a push the compared copy could not read through lib/push-git.sh. A push
either copy ran past its time on is counted apart and is no verdict.

  --results <folder>      Kept. One file of finished ranges for each repository, so a count that
                          was stopped goes on from where it was. It costs hours to make again, so
                          keep it in a session's notes folder, never in a scratch folder.
  --scratch <folder>      Thrown away. The clones, the copy of main's hooks, a throwaway home and
                          temp folder. Rebuilt in minutes, so a scratch folder is the place for it.
  --ranges <number>       How many of the newest merged ranges to ask for each repository (200).
  --main-hooks <folder>   Main's hooks. Left out, they are exported from where this checkout left
                          origin/main.
  --branch-hooks <folder> The hooks to compare with main's. Left out, this checkout's payload/hooks.
  --hook-seconds <number> How long one hook may run. Left out, the time payload/settings.hooks.json
                          gives each (30 seconds, 60 for doc issue references). A hook that runs
                          past it is stopped, as a real push would stop it, and counted apart.

Exit 0 when no push main's hooks refuse is allowed by the other copy, 1 when one is, 2 when the
count could not be made.
USAGE
}

fail() { printf 'push-gate-reader-count: %s\n' "$1" >&2; exit 2; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --results) RESULTS="${2:-}"; shift 2 ;;
    --scratch) SCRATCH="${2:-}"; shift 2 ;;
    --ranges) RANGES="${2:-}"; shift 2 ;;
    --main-hooks) MAIN_HOOKS="${2:-}"; shift 2 ;;
    --branch-hooks) BRANCH_HOOKS="${2:-}"; shift 2 ;;
    --hook-seconds) ONE_BOUND="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    --) shift; while [ "$#" -gt 0 ]; do REPOS+=("$1"); shift; done ;;
    -*) usage >&2; fail "unknown option $1" ;;
    *) REPOS+=("$1"); shift ;;
  esac
done
[ "${#REPOS[@]}" -gt 0 ] || { usage >&2; fail "no repository folder was given"; }
[ -n "$RESULTS" ] && [ -n "$SCRATCH" ] || { usage >&2; fail "--results and --scratch are both needed"; }
case "$RANGES" in ''|*[!0-9]*|0) fail "--ranges takes a whole number above zero" ;; esac
if [ "$ONE_BOUND" != unset ]; then
  case "$ONE_BOUND" in ''|*[!0-9]*) fail "--hook-seconds takes a whole number above zero" ;; esac
  [ "$((10#$ONE_BOUND))" -gt 0 ] || fail "--hook-seconds takes a whole number above zero"
  for index in "${!HOOK_SECONDS[@]}"; do HOOK_SECONDS[$index]="$((10#$ONE_BOUND))"; done
fi
mkdir -p "$RESULTS" "$SCRATCH" || fail "the results or the scratch folder could not be made"
RESULTS="$(cd "$RESULTS" && pwd -P)" || fail "the results folder could not be entered"
SCRATCH="$(cd "$SCRATCH" && pwd -P)" || fail "the scratch folder could not be entered"
case "$SCRATCH" in *'"'*|*'\'*) fail "the scratch folder's path holds a quote or a backslash" ;; esac

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
OWN_REPO="${SELF%/tools}"
REAL_HOME="${HOME:-}"
LESSONS="${LESSONS_FILE:-$REAL_HOME/.claude/LESSONS.md}"
USER_CONFIG="${GIT_CONFIG_GLOBAL:-}"
if [ -z "$USER_CONFIG" ] && [ -f "$REAL_HOME/.gitconfig" ]; then USER_CONFIG="$REAL_HOME/.gitconfig"; fi

. "$OWN_REPO/payload/hooks/lib/bounded-run.sh" 2>/dev/null
declare -F bounded_run >/dev/null || fail "payload/hooks/lib/bounded-run.sh could not be loaded, so no hook could be held to its time"

plain_git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 git "$@"; }

[ -n "$BRANCH_HOOKS" ] || BRANCH_HOOKS="$OWN_REPO/payload/hooks"
if [ -z "$MAIN_HOOKS" ]; then
  left_main="$(plain_git -C "$OWN_REPO" merge-base HEAD refs/remotes/origin/main 2>/dev/null)" \
    || fail "where this checkout left origin/main could not be found, so main's hooks cannot be exported (name them with --main-hooks)"
  rm -rf "$SCRATCH/main"
  mkdir -p "$SCRATCH/main" || fail "a folder for main's hooks could not be made"
  plain_git -C "$OWN_REPO" archive "$left_main" payload/hooks | tar -x -C "$SCRATCH/main" \
    || fail "main's hooks could not be exported"
  MAIN_HOOKS="$SCRATCH/main/payload/hooks"
fi
for gate in "${GATES[@]}"; do
  [ -f "$MAIN_HOOKS/$gate" ] || fail "main's hooks hold no $gate"
  [ -f "$BRANCH_HOOKS/$gate" ] || fail "the hooks to compare hold no $gate"
done

STUBS="$SCRATCH/stand-ins"
mkdir -p "$STUBS" "$SCRATCH/home" || fail "the scratch folder could not be written"
printf '%s\n' '#!/bin/sh' 'printf '"'"'{"state":"CLOSED","title":"a stand in"}\n'"'"'' > "$STUBS/gh"
printf '%s\n' '#!/bin/sh' 'exec bash "$1" < "$2" > "$3" 2> "$4"' > "$SCRATCH/run-hook"
chmod +x "$STUBS/gh" "$SCRATCH/run-hook"

main_ref_of() {
  local repo="$1" ref
  ref="$(plain_git -C "$repo" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)" || ref=""
  if [ -n "$ref" ] && plain_git -C "$repo" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then printf '%s' "$ref"; return 0; fi
  for ref in refs/remotes/origin/main refs/remotes/origin/master refs/heads/main refs/heads/master; do
    if plain_git -C "$repo" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then printf '%s' "$ref"; return 0; fi
  done
  return 1
}

holds_setting() {
  local repo="$1" said common
  [ -z "${GIT_EXTERNAL_DIFF:-}" ] || return 0
  said="$(git -C "$repo" config --get-regexp '^(color\.(ui|diff)|diff\.external|diff\..*\.textconv|core\.bigfilethreshold)$' 2>/dev/null)" || said=""
  case $'\n'"$said" in
    *$'\ncolor.ui always'*|*$'\ncolor.diff always'*|*$'\ndiff.external '*|*.textconv\ *|*$'\ncore.bigfilethreshold '*) return 0 ;;
  esac
  [ -z "$(git -C "$repo" for-each-ref --count=1 refs/replace 2>/dev/null)" ] || return 0
  common="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common=""
  if [ -n "$common" ] && [ -f "$common/info/attributes" ]; then
    if [ "$(LC_ALL=C grep -cE '(^|[[:space:]])(-diff|binary|diff=[^[:space:]]+)([[:space:]]|$)' "$common/info/attributes")" != 0 ]; then return 0; fi
  fi
  return 1
}

hidden_by_rule() {
  HR_REPO="$1" HR_REF="$2" python3 - <<'PY'
import os
import subprocess

repo, ref = os.environ["HR_REPO"], os.environ["HR_REF"]
env = dict(os.environ, GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0")


def git(*words, data=None):
    return subprocess.run(["git", "-C", repo, *words], input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env).stdout


def starts_as_text(path):
    reading = subprocess.Popen(["git", "-C", repo, "cat-file", "blob", ref + ":" + os.fsdecode(path)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
    start = reading.stdout.read(8000)
    reading.stdout.close()
    reading.kill()
    reading.wait()
    return bool(start) and b"\0" not in start


names = git("ls-tree", "-r", "-z", "--name-only", ref)
said = git("check-attr", "--source", ref, "-z", "--stdin", "diff", data=names).split(b"\0")
marked, converted, drivers = 0, 0, {}
for at in range(0, len(said) - 2, 3):
    path, value = said[at], said[at + 2]
    if value == b"unset":
        marked += starts_as_text(path)
    elif value not in (b"unspecified", b"set"):
        if value not in drivers:
            drivers[value] = bool(git("config", "--get", "diff.%s.textconv" % value.decode("utf-8", "replace")).strip())
        converted += drivers[value]
print(marked, converted)
PY
}

verdict_of() {
  local hooks="$1" gate="$2" clone="$3" seconds="$4" tmp="$SCRATCH/tmp" out rc err words verdict
  local -a held=(PATH="$STUBS:$PATH" HOME="$SCRATCH/home" TMPDIR="$tmp" LESSONS_FILE="$LESSONS" GIT_TERMINAL_PROMPT=0 LANG="${LANG:-en_US.UTF-8}")
  [ -z "$USER_CONFIG" ] || held+=(GIT_CONFIG_GLOBAL="$USER_CONFIG")
  rm -rf "$tmp"
  mkdir -p "$tmp" || return 1
  printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$clone" > "$SCRATCH/asked"
  : > "$SCRATCH/out"
  : > "$SCRATCH/said"
  bounded_run "$seconds" env -i "${held[@]}" "$SCRATCH/run-hook" "$hooks/$gate" "$SCRATCH/asked" "$SCRATCH/out" "$SCRATCH/said"
  rc="$BOUNDED_RC"
  if [ "$rc" -eq 124 ]; then printf 'timeout 0'; return 0; fi
  out="$(cat "$SCRATCH/out" 2>/dev/null)"
  err="$(cat "$SCRATCH/said" 2>/dev/null)"
  words="$(printf '%s\n%s' "$out" "$err" | cksum | tr -d ' ')"
  case "$gate" in
    lessons-advisory.sh)
      case "$rc:$out" in
        0:*"LESSONS ADVISORY DID NOT RUN: lessons-advisory.sh could not read "*) verdict=unread ;;
        0:*"LESSONS ADVISORY DID NOT RUN"*) verdict=not-run ;;
        0:*[![:space:]]*) verdict=refuse ;;
        0:*) verdict=allow ;;
        *) verdict=error ;;
      esac ;;
    *)
      case "$rc:$err" in
        2:*"PUSH BLOCKED: $gate could not read "*) verdict=unread ;;
        2:*) verdict=refuse ;;
        0:*) verdict=allow ;;
        *) verdict=error ;;
      esac ;;
  esac
  printf '%s %s' "$verdict" "$words"
}

count_repository() {
  local repo="$1" key="$2" ref clone="$SCRATCH/clone-$2" record="$RESULTS/$2.tsv" list commit parent done_rows index gate main_said branch_said
  ref="$(main_ref_of "$repo")" || { printf 'no-main\n' > "$RESULTS/$key.state"; return 0; }
  list="$(plain_git -C "$repo" rev-list --first-parent -n "$RANGES" "$ref" 2>/dev/null)" || { printf 'no-list\n' > "$RESULTS/$key.state"; return 0; }
  printf '%s\n' "$list" > "$RESULTS/$key.ranges"
  touch "$record"
  rm -rf "$clone"
  plain_git clone -q --shared --no-checkout --no-tags "$repo" "$clone" 2>/dev/null || { printf 'no-clone\n' > "$RESULTS/$key.state"; return 0; }
  {
    plain_git -C "$clone" remote set-url origin https://github.com/example/example.git
    plain_git -C "$clone" config branch.replay.remote origin
    plain_git -C "$clone" config branch.replay.merge refs/heads/main
  } >/dev/null 2>&1
  while IFS= read -r commit; do
    [ -n "$commit" ] || continue
    done_rows="$(LC_ALL=C grep -c "^$commit " "$record")" || done_rows=0
    [ "$done_rows" -lt "${#GATES[@]}" ] || continue
    parent="$(plain_git -C "$clone" rev-parse -q --verify "$commit^1^{commit}" 2>/dev/null)" || continue
    plain_git -C "$clone" update-ref refs/remotes/origin/main "$parent" 2>/dev/null || continue
    plain_git -C "$clone" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main 2>/dev/null || continue
    if ! plain_git -C "$clone" checkout -q -f -B replay "$commit" >/dev/null 2>&1; then
      printf '%s unplaced\n' "$commit" >> "$RESULTS/$key.unplaced"
      continue
    fi
    LC_ALL=C grep -v "^$commit " "$record" > "$record.next" || :
    mv "$record.next" "$record"
    for index in "${!GATES[@]}"; do
      gate="${GATES[$index]}"
      main_said="$(verdict_of "$MAIN_HOOKS" "$gate" "$clone" "${HOOK_SECONDS[$index]}")" || main_said="error 0"
      branch_said="$(verdict_of "$BRANCH_HOOKS" "$gate" "$clone" "${HOOK_SECONDS[$index]}")" || branch_said="error 0"
      printf '%s %s %s %s\n' "$commit" "$index" "$main_said" "$branch_said" >> "$record"
    done
  done <<< "$list"
  rm -rf "$clone"
  printf 'counted\n' > "$RESULTS/$key.state"
}

given=0
unplaced_repos=0
with_setting=0
with_rule=0
with_converter=0
rules_unread=0
KEYS=()
for repo in "${REPOS[@]}"; do
  given=$((given + 1))
  case "$repo" in '~/'*) repo="$REAL_HOME/${repo#\~/}" ;; esac
  if ! top="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null)"; then
    unplaced_repos=$((unplaced_repos + 1))
    continue
  fi
  key="$(printf '%s' "$top" | cksum | tr -d ' ')"
  KEYS+=("$key")
  if holds_setting "$top"; then with_setting=$((with_setting + 1)); fi
  if ref="$(main_ref_of "$top")" && hidden="$(hidden_by_rule "$top" "$ref")"; then
    case "${hidden%% *}" in ''|0) ;; *) with_rule=$((with_rule + 1)) ;; esac
    case "${hidden##* }" in ''|0) ;; *) with_converter=$((with_converter + 1)) ;; esac
  else
    rules_unread=$((rules_unread + 1))
  fi
  count_repository "$top" "$key"
done

SAME=(); WORDS=(); REFUSED=(); ALLOWED=(); UNREAD=(); TIMED=(); OTHER=(); ASKED=()
for index in "${!GATES[@]}"; do
  SAME[$index]=0; WORDS[$index]=0; REFUSED[$index]=0; ALLOWED[$index]=0; UNREAD[$index]=0; TIMED[$index]=0; OTHER[$index]=0; ASKED[$index]=0
done
ranges_asked=0
ranges_unplaced=0
not_counted=0
for key in ${KEYS[@]+"${KEYS[@]}"}; do
  if [ "$(cat "$RESULTS/$key.state" 2>/dev/null)" != counted ]; then not_counted=$((not_counted + 1)); continue; fi
  while IFS= read -r commit; do
    [ -n "$commit" ] || continue
    rows="$(LC_ALL=C grep "^$commit " "$RESULTS/$key.tsv")" || rows=""
    if [ -z "$rows" ]; then
      if [ -f "$RESULTS/$key.unplaced" ] && [ "$(LC_ALL=C grep -c "^$commit " "$RESULTS/$key.unplaced")" != 0 ]; then ranges_unplaced=$((ranges_unplaced + 1)); fi
      continue
    fi
    ranges_asked=$((ranges_asked + 1))
    while read -r _ index main_verdict main_words branch_verdict branch_words; do
      [ -n "${branch_words:-}" ] || continue
      ASKED[$index]=$((ASKED[$index] + 1))
      if [ "$main_verdict" = timeout ] || [ "$branch_verdict" = timeout ]; then TIMED[$index]=$((TIMED[$index] + 1))
      elif [ "$branch_verdict" = unread ]; then UNREAD[$index]=$((UNREAD[$index] + 1))
      elif [ "$main_verdict" = "$branch_verdict" ]; then
        SAME[$index]=$((SAME[$index] + 1))
        [ "$main_words" = "$branch_words" ] || WORDS[$index]=$((WORDS[$index] + 1))
      elif [ "$main_verdict" = allow ] && [ "$branch_verdict" = refuse ]; then REFUSED[$index]=$((REFUSED[$index] + 1))
      elif [ "$main_verdict" = refuse ] && [ "$branch_verdict" = allow ]; then ALLOWED[$index]=$((ALLOWED[$index] + 1))
      else OTHER[$index]=$((OTHER[$index] + 1)); fi
    done <<< "$rows"
  done < "$RESULTS/$key.ranges"
done

total() { local sum=0 value; for value in "$@"; do sum=$((sum + value)); done; printf '%s' "$sum"; }
printf 'repositories given: %s (not a repository: %s, could not be counted: %s)\n' "$given" "$unplaced_repos" "$not_counted"
printf 'checkouts holding a local git setting of #3925 or a replace ref: %s\n' "$with_setting"
printf 'checkouts whose main branch marks a file that starts as text binary by a committed rule: %s\n' "$with_rule"
printf 'checkouts whose main branch sends a file through a converter this Mac has set: %s\n' "$with_converter"
printf 'checkouts whose committed rules could not be read: %s\n' "$rules_unread"
printf 'merged ranges asked: %s (could not be checked out: %s)\n' "$ranges_asked" "$ranges_unplaced"
printf 'pushes asked, one for each range and hook: %s\n' "$(total "${ASKED[@]}")"
printf 'same verdict: %s (of those, said in other words: %s)\n' "$(total "${SAME[@]}")" "$(total "${WORDS[@]}")"
printf 'newly refused: %s\n' "$(total "${REFUSED[@]}")"
printf 'newly allowed: %s\n' "$(total "${ALLOWED[@]}")"
printf 'unread: %s\n' "$(total "${UNREAD[@]}")"
printf 'ran past the time its hook is given: %s\n' "$(total "${TIMED[@]}")"
printf 'differing some other way: %s\n' "$(total "${OTHER[@]}")"
for index in "${!GATES[@]}"; do
  printf '  %s: asked %s, same %s (other words %s), newly refused %s, newly allowed %s, unread %s, out of time %s, other %s\n' \
    "${GATE_WORDS[$index]}" "${ASKED[$index]}" "${SAME[$index]}" "${WORDS[$index]}" "${REFUSED[$index]}" "${ALLOWED[$index]}" "${UNREAD[$index]}" \
    "${TIMED[$index]}" "${OTHER[$index]}"
done
if [ "$(total "${ASKED[@]}")" -eq 0 ]; then
  printf 'push-gate-reader-count: no push was asked, so this is not a count\n' >&2
  exit 2
fi
[ "$(total "${ALLOWED[@]}")" -eq 0 ] || exit 1
exit 0
